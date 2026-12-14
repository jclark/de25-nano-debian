"""Check the driver and AXI/video pin trace from bus.cpp."""
import argparse
import sys
from itertools import zip_longest


def plane(origin, offset, pitch):
    # Linear XRGB8888 at source coordinates (2, 1).
    return origin + offset + pitch + 8, pitch


def frame_reads(w, h, base, pitch):
    for y in range(h):
        row = base + y*pitch
        yield from range(row & ~31, row + 4*w, 32)


def byte_at(addr):
    return (addr ^ (addr >> 7) ^ (addr >> 15) ^ (addr >> 23)) & 255


def sample(x, y, w, h, flags, base, pitch):
    active = x < w and y < h
    # Vertical sync changes on the leading horizontal sync edge.
    line = y + (x >= w+9)
    hs = (w+9 <= x < w+16) == bool(flags & 2)
    vs = (h+2 <= line < h+5) == bool(flags & 1)
    a = base + y*pitch + 4*x
    rgb = sum(byte_at(a+i) << (8*i) for i in range(3)) if active else 0
    return active, hs, vs, rgb


def driver_actions(w, h, flags, debug, old, new, khz, delay):
    def update(base, pitch):
        return [('W', 0x104, pitch), ('W', 0x10c, pitch),
                ('W', 0x108, h-1), ('W', 0x100, base)]

    install = [('W', 0x18, debug)] if debug else []
    done = [('R', 0x1c, 1), ('W', 0x14, 1)] if debug else []
    vblank = [('R', 0x1c, 4), ('V', 0), ('W', 0x14, 4)]
    probe = [('R', 0, 0x1cdc), ('W', 0x18, 0), ('W', 0x14, 0xffffffff)] + install
    mode = [('W', 0x110, 0xf10),
            ('W', 0x208, h-1), ('W', 0x204, 3), ('W', 0x20c, 1), ('W', 0x200, 2),
            ('W', 0x218, w-1), ('W', 0x214, 15), ('W', 0x21c, 8), ('W', 0x210, 6),
            ('W', 0x220, 12+flags), ('W', 0x240, 24), ('W', 0x244, 0x810),
            ('W', 0x248, 0x808), ('W', 0x24c, 0x800), ('C', khz * 1000), ('W', 0x230, 1)]
    arm = [('R', 0x18, debug), ('W', 0x18, debug | 4), ('A', 0)]
    flip = vblank + update(*new) if delay else update(*new) + vblank
    stop = [('R', 0x18, debug | 4), ('W', 0x18, debug), ('W', 0x230, 0), ('W', 0x18, 0)]
    return (probe + [('R', 0x230, 0)] + update(*old) + mode + done +
            arm + flip + done + vblank + done + stop)


def check(w, h, flags, khz, delay):
    old = plane(0x1000, 20, 4*w+16)
    new = plane(0x120000, 12, 4*w+28)
    # Preempting the driver after arming the event leaves the old buffer
    # selected for one more frame. The third DMA starts before shutdown.
    planes = [old, old if delay else new, new]
    frames = [list(frame_reads(w, h, *p)) for p in planes]
    period = (w+32)*(h+9)
    blank_start = h*(w+32)
    actions = []
    debug = None
    pixels = reads = replies = blanks = 0
    irq = False

    def require(ok, message):
        if not ok:
            sys.exit(f"trace line {line_no}, pixel clock {pixels}: {message}")

    line_no = 0
    for line_no, line in enumerate(sys.stdin, 1):
        kind, *fields = line.split()
        args = tuple(map(int, fields))
        if kind == 'G':
            require(debug is None and args in [(0,), (11,)], "bad debug mask")
            debug, = args
        elif kind == 'I':
            require(not irq and args == (pixels,), "unexpected interrupt")
            irq = True
        elif kind == 'D':
            addr, n, size, burst = args
            require(size == 5 and burst == 1 and addr % 32 == 0 and 1 <= n <= 16
                    and addr % 4096 + 32*n <= 4096, f"bad AXI burst {args}")
            for a in range(addr, addr + 32*n, 32):
                require(reads < len(frames[blanks]), "extra DMA beat")
                want = frames[blanks][reads]
                require(a == want, f"DMA beat {reads} got {a:#x}, expected {want:#x}")
                reads += 1
        elif kind == 'B':
            require(not args and replies < reads, "unexpected memory response")
            replies += 1
        elif kind == 'P':
            y, x = divmod(pixels % period, w+32)
            require(pixels < 2*period, "extra pixel clock")
            want = sample(x, y, w, h, flags, *planes[pixels // period])
            require(args == want, f"pixel ({x},{y}) got {args}, expected {want}")
            pixels += 1
        else:
            if kind == 'R' and args[0] == 0:
                args = (0, args[1] >> 16)  # Probe accepts any hardware revision.
            elif kind == 'R' and args[0] == 0x1c:
                require(irq, "unsolicited interrupt status read")
                irq = False
                if args[1] & 1:
                    require(replies == len(frames[blanks]), "premature DMA_END")
            elif kind == 'W' and args == (0x100, new[0]):
                in_blank = blank_start <= pixels < period
                in_active = 0 < pixels < blank_start
                require(in_blank if delay else in_active, "FB_BASE outside the expected flip interval")
            elif kind == 'V':
                require(blanks < 2 and blanks*period + blank_start <= pixels < (blanks+1)*period,
                        "vblank outside vertical blanking")
                require(replies == len(frames[blanks]), "incomplete DMA at vblank")
                blanks += 1
                reads = replies = 0
            actions.append((kind, *args))

    require(debug is not None and pixels == 2*period and blanks == 2 and not irq
            and replies == len(frames[-1]), "incomplete trace")
    expected = driver_actions(w, h, flags, debug, old, new, khz, delay)
    for i, (got, want) in enumerate(zip_longest(actions, expected)):
        if got != want:
            sys.exit(f"driver action {i} got {got}, expected {want}")
    if delay:
        print("Reproduced vblank before FB_BASE with another frame from the old buffer")
    else:
        print(f"PASS HDLCD {w}x{h} {khz} kHz polarity {flags:02b}, {len(actions)} driver actions, "
              f"{pixels} clocks, {sum(map(len, frames))} beats")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("width", type=int)
    parser.add_argument("height", type=int)
    parser.add_argument("flags", type=int, choices=range(4))
    parser.add_argument("khz", type=int, choices=[148500, 74250])
    parser.add_argument("delay", nargs="?", choices=["delay"])
    args = parser.parse_args()
    check(args.width, args.height, args.flags, args.khz, args.delay)
