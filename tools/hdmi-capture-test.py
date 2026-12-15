#!/usr/bin/env python3
# Checks the DE25-Nano's HDMI output pixel by pixel, with a USB HDMI capture device.
# Runs on the machine the capture device is plugged into, and reaches the board by ssh.
#
#   hdmi-capture-test.py BOARD check        both test pictures at the clock delay in use
#   hdmi-capture-test.py BOARD sweep        the same at each of the transmitter's 8 clock delays
#   hdmi-capture-test.py BOARD soak [SECS]  a still picture, every captured frame compared (default 60 s)
#   options: --device /dev/videoN (default /dev/video0), --frames N for each check (default 5),
#            --size 1280x720 or 1920x1080 (default), matching the active framebuffer,
#            --load: during soak, keep the board's memory busy (see LOAD below)
#
# BOARD is what ssh takes (a host, or user@host); that user needs sudo without a password, and
# the board needs i2c-tools for sweep. Here: python3, v4l2-ctl (v4l-utils), and read/write
# access to the capture device.
#
# Written for the MacroSilicon MS2109 (USB ID 534d:2109). It is not a lossless device, but it is
# exactly repeatable, so what it should give for a known picture can be computed:
#   - at brightness 0, contrast 128, saturation 128 its luma for a grey is the grey's value;
#   - luma then goes through a horizontal sharpening filter, predict() below, with black
#     outside the picture; nothing is done vertically;
#   - colour comes out as YCbCr 4:2:2, so one bit of one colour changes luma by less than one
#     step. The first picture ("cal") finds, for each of the 24 data wires, colours where
#     that one bit does change the luma: a wire with none is reported.
# At 1080p raw frames come at 5 a second, so 1 frame in 12 of the board's 60 is seen.
# When nothing is capturing, the device turns its HDMI input off and then shows colour bars
# for the first frames: SKIP frames are thrown away at the start of every capture.
import argparse, random, subprocess, sys, time
from contextlib import contextmanager
from queue import Empty, Queue
from threading import Thread

SKIP = 5

def set_size(size):
    global W, H, FRAME, BW, BH, NX, NY
    W, H = map(int, size.split('x'))
    FRAME = W * H * 2                 # YUYV
    # Fit 32 pairs per wire plus the 256 greys at either size.
    BW, BH = (20 if W == 1280 else 40), 20
    NX, NY = W // BW, H // BH


COEF = (0.299, 0.587, 0.114)
WIRES = [(ch, bit) for ch in range(3) for bit in range(8)]
DELAYS = ['-1.2', '-0.8', '-0.4', '0', '+0.4', '+0.8', '+1.2', '+1.6']    # ns, register 0xBA bits 7:5

# Run on the board by soak --load: three processes copying 48 MB over and over, and this one
# writing the frame buffer's own contents back into it, so the picture does not change.
LOAD = r'''
import mmap, os, sys, time
end = time.time() + float(sys.argv[1])
for i in range(3):
    if os.fork() == 0:
        a = bytearray(os.urandom(1 << 20) * 48)
        while time.time() < end: a = bytearray(bytes(a))
        os._exit(0)
f = open('/dev/fb0', 'r+b'); m = mmap.mmap(f.fileno(), int(sys.argv[2])); n = 0
while time.time() < end: m[:] = m[:]; n += 1
for i in range(3): os.wait()
print(n)
'''

def name(w): return 'RGB'[w[0]] + str(w[1])
def mask(w): return 1 << (w[1] + 16 - 8 * w[0])
def px(c): return c.to_bytes(4, 'little')                                  # x8r8g8b8

def predict(yq):
    """The luma the capture device gives for one row whose luma before its filter is yq."""
    o = bytearray(W)
    for x in range(W):
        c = yq[x]; p = yq[x - 1] if x else 0; n = yq[x + 1] if x < W - 1 else 0
        v = (128 * c + 29 * (2 * c - p - n) + 16) >> 7
        o[x] = 0 if v < 0 else 255 if v > 255 else v
    return bytes(o)

class Board:
    def __init__(self, host): self.host = host; self.bus = None; self.blink = None
    def run(self, cmd, data=None):
        r = subprocess.run(['ssh', '-o', 'BatchMode=yes', self.host, cmd], input=data, capture_output=True)
        if r.returncode: sys.exit('on the board, "%s" failed: %s' % (cmd, r.stderr.decode().strip()))
        return r.stdout.decode().strip()
    def wait_unplug(self):
        # DRM polls every ten seconds. On a quick restart, "enabled" can
        # still refer to the previous capture. Let it see the unplug first.
        self.run('test -e /sys/firmware/devicetree/base/soc@0/hdlcd@20010400 || exit 0; '
                 'for i in $(seq 1 15); do '
                 'grep -qsx enabled /sys/class/drm/card*-HDMI-A-*/enabled || exit 0; '
                 'sleep 1; done')
    def save(self):
        # DRM keeps fb0 across unplug. Wait for polling to enable the output again.
        self.run('for i in $(seq 1 20); do '
                 'if test -e /dev/fb0 && { test ! -e /sys/firmware/devicetree/base/soc@0/hdlcd@20010400 '
                 '|| grep -qsx enabled /sys/class/drm/card*-HDMI-A-*/enabled; }; then exit 0; fi; '
                 'sleep 1; done; echo "no active HDMI frame buffer after 20 seconds" >&2; exit 1')
        layout = self.run('cd /sys/class/graphics/fb0 && cat virtual_size stride bits_per_pixel')
        if layout.split() != [f'{W},{H}', str(W * 4), '32']:
            sys.exit(f'Need a packed {W}x{H} XRGB8888 framebuffer. Got size, stride and depth {layout.split()}')
        self.blink = self.run('cat /sys/class/graphics/fbcon/cursor_blink')
        self.saved = self.run('mktemp -d /var/tmp/hdmi-capture.XXXXXXXX') + '/fb'
        self.run('sudo -n head -c %d /dev/fb0 > %s && echo 0 | sudo -n tee /sys/class/graphics/fbcon/cursor_blink'
                 % (W * H * 4, self.saved))
    def restore(self):
        try:
            self.run('sudo -n cp %s /dev/fb0 && rm -f %s && rmdir %s'
                     % (self.saved, self.saved, self.saved.rsplit('/', 1)[0]))
        finally:
            self.run('echo %s | sudo -n tee /sys/class/graphics/fbcon/cursor_blink' % self.blink)
    def show(self, pic): self.run('sudo -n tee /dev/fb0 >/dev/null', pic)
    def delay(self, val=None):
        # The transmitter is on the SoC's I2C0 controller; bus numbers are given out in the
        # order the controllers start, so look it up.
        if self.bus is None:
            self.bus = self.run('ls -d /sys/bus/platform/devices/10c02800.i2c/i2c-*').rsplit('-', 1)[1]
        if val is not None: self.run('sudo -n i2cset -y %s 0x39 0xba 0x%02x' % (self.bus, val))
        return int(self.run('sudo -n i2cget -y %s 0x39 0xba' % self.bus), 16)

def setup(dev):
    r = subprocess.run(['v4l2-ctl', '-d', dev, '--set-fmt-video=width=%d,height=%d,pixelformat=YUYV' % (W, H),
                        '--set-ctrl=brightness=0,contrast=128,saturation=128,hue=0'], capture_output=True, text=True)
    if r.returncode: sys.exit('cannot set up %s: %s' % (dev, (r.stderr or r.stdout).strip()))

@contextmanager
def capture(dev):
    # Closing the MS2109 between pictures looks like unplugging the monitor.
    # Drain it continuously, keeping at most one frame while the board draws.
    pending = Queue(maxsize=1)
    cmd = ['v4l2-ctl', '-d', dev, '--stream-mmap', '--stream-to=-']
    p = subprocess.Popen(cmd, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
    def drain():
        while True:
            data = p.stdout.read(FRAME)
            if not pending.full():
                pending.put(data)
            if len(data) < FRAME:
                return
    reader = Thread(target=drain, daemon=True)
    reader.start()
    try:
        yield pending
    finally:
        p.terminate()
        p.wait()
        reader.join()
        p.stdout.close()

def frames(stream, count=None, secs=None):
    start = None
    i = 0
    while count is None or i < SKIP + count:
        try:
            data = stream.get(timeout=5)
        except Empty:
            sys.exit('capture timed out')
        if len(data) != FRAME:
            sys.exit('capture ended early')
        i += 1
        if i <= SKIP:
            continue
        if start is None:
            start = time.monotonic()
        yield data
        if secs and time.monotonic() - start >= secs:
            return

def calibrate(board, stream):
    """Find, for each wire, three colours where that wire's bit changes the captured luma."""
    rnd = random.Random(7); blocks = []; cands = {}
    def y(c): return COEF[0] * (c >> 16 & 255) + COEF[1] * (c >> 8 & 255) + COEF[2] * (c & 255) + 0.125
    for w in WIRES:
        m = mask(w); step = COEF[w[0]] * (1 << w[1])
        pool = [c for c in (rnd.getrandbits(24) & ~m for _ in range(6000)) if 12 < y(c) < 230]
        # a low bit moves luma by less than one step: take colours just below a whole number
        if step < 1.5: pool.sort(key=lambda c: abs(y(c) % 1 + step - (1 + step / 2)))
        cands[w] = list(dict.fromkeys(pool))[:32]
        for c in cands[w]: blocks += [c, c | m]
    g0 = len(blocks); blocks += [v * 0x010101 for v in range(256)]
    blocks += [0] * (NX * NY - len(blocks))
    pic = b''.join(b''.join(px(blocks[by * NX + bx]) * BW for bx in range(NX)) * BH for by in range(NY))
    board.show(pic)
    fs = list(frames(stream, 2))
    if len(fs) < 2: sys.exit('no frames from the capture device')
    if fs[0] != fs[1]: sys.exit('two captures of a still picture differ: the output is not stable, or this device has noise')
    f = fs[1]
    def block(i):
        x0, y0 = i % NX * BW, i // NX * BH
        ys = set(f[((y0 + dy) * W + x0 + dx) * 2] for dy in (2, 10, 17) for dx in range(3, BW - 3))
        o = ((y0 + 10) * W + x0 + BW // 2) * 2
        return (f[o] if len(ys) == 1 else None), f[o + 1], f[o + 3]
    got = [block(i) for i in range(len(blocks))]
    ragged = sum(1 for g in got if g[0] is None)
    greys = sum(1 for v in range(256) if got[g0 + v] != (v, 128, 128))
    if ragged or greys:
        sys.exit('calibration failed: %d of %d flat blocks not flat, %d of 256 greys not read as themselves.\n'
                 'Either the HDMI output is bad at this setting, or the capture device is not behaving as an MS2109.'
                 % (ragged, len(blocks), greys))
    chosen = {}
    for wi, w in enumerate(WIRES):
        ok = [(c, got[wi * 64 + 2 * k][0], got[wi * 64 + 2 * k + 1][0]) for k, c in enumerate(cands[w])]
        ok = [t for t in ok if t[1] != t[2]]
        if len(ok) < 3: sys.exit('wire %s: the bit changes the captured luma in only %d of 32 colours (stuck or shorted?)' % (name(w), len(ok)))
        chosen[w] = [ok[0], ok[len(ok) // 2], ok[-1]]
    return chosen

def pictures(chosen):
    """wire: 24 equal bands, one wire toggling at random on every pixel; grey: random grey on every pixel."""
    rnd = random.Random(11); wire = bytearray(); wpred = bytearray(); grey = bytearray(); gpred = bytearray()
    for w in WIRES:
        for c, y0, y1 in chosen[w]:
            two = (px(c), px(c | mask(w)))
            for r in range(H // 24 // 3):
                bits = rnd.getrandbits(W); b = [bits >> x & 1 for x in range(W)]
                wire += b''.join(two[k] for k in b); wpred += predict(bytes(y1 if k else y0 for k in b))
    for r in range(H):
        g = rnd.randbytes(W); grey += b''.join(bytes((v, v, v, 0)) for v in g); gpred += predict(g)
    return bytes(wire), bytes(wpred), bytes(grey), bytes(gpred)

def wrong(frame, pred, bands=1):
    """Pixels whose luma is not as predicted, for each band."""
    per = [0] * bands; y = frame[0::2]
    if y != pred:
        for r in range(H):
            a = y[r * W:(r + 1) * W]; b = pred[r * W:(r + 1) * W]
            if a != b: per[r * bands // H] += sum(1 for i in range(W) if a[i] != b[i])
    return per

def describe(frame, pred):
    """What is wrong with a frame. The video block shows black from where it ran out of data."""
    y = frame[0::2]
    r = next((r for r in range(H) if y[r * W:(r + 1) * W] != pred[r * W:(r + 1) * W]), None)
    if r is None: return 'luma right, colour in a grey picture'
    if not any(y[(r + 1) * W:]): return 'right down to row %d, black below: the video block ran out of data' % r
    return '%d wrong pixels, the first in row %d' % (wrong(frame, pred)[0], r)

def check(board, stream, pics, n):
    wire, wpred, grey, gpred = pics
    board.show(wire); per = [0] * 24; nw = 0
    for f in frames(stream, n):
        per = [a + b for a, b in zip(per, wrong(f, wpred, 24))]; nw += 1
    board.show(grey); g = 0; ng = 0; tinted = 0
    for f in frames(stream, n):
        g += wrong(f, gpred)[0]; ng += 1; tinted += f[1::2] != b'\x80' * (W * H)
    if not nw or not ng: sys.exit('no frames from the capture device')
    bad = ' '.join('%s:%d' % (name(w), e) for w, e in zip(WIRES, per) if e)
    return sum(per), g, tinted, ('one wire at a time: %d wrong of %d pixels%s; all wires together: %d wrong of %d%s'
            % (sum(per), nw * W * H, ' (%s)' % bad if bad else '', g, ng * W * H,
               ', %d frames with colour in a grey picture' % tinted if tinted else ''))

ap = argparse.ArgumentParser(usage='%(prog)s [--device DEV] [--frames N] [--size WxH] BOARD {check,sweep,soak} [SECS]')
ap.add_argument('board'); ap.add_argument('mode', choices=['check', 'sweep', 'soak'])
ap.add_argument('secs', nargs='?', type=float, default=60)
ap.add_argument('--device', default='/dev/video0'); ap.add_argument('--frames', type=int, default=5)
ap.add_argument('--size', choices=['1920x1080', '1280x720'], default='1920x1080')
ap.add_argument('--load', action='store_true')
a = ap.parse_args()
set_size(a.size)
board = Board(a.board); setup(a.device); failed = False
if a.mode == 'sweep' and board.run('test ! -e /sys/firmware/devicetree/base/soc@0/hdlcd@20010400 || echo hdlcd'):
    sys.exit('HDLCD uses the kernel driver. Set adi,clock-delay in the overlay for each test boot.')
board.wait_unplug()
with capture(a.device) as stream:
    board.save()
    load = None
    try:
        # The MS2109 can still show its own pattern for over a second
        # after DRM reports the output enabled on reconnect.
        time.sleep(2)
        print('calibrating: finding test colours for the 24 data wires', flush=True)
        pics = pictures(calibrate(board, stream))
        if a.mode == 'check':
            w, g, t, text = check(board, stream, pics, a.frames); print(text); failed = bool(w or g or t)
        elif a.mode == 'sweep':
            was = board.delay(); print('clock delay register 0xBA is 0x%02x (%s ns)' % (was, DELAYS[was >> 5]), flush=True)
            try:
                for n in range(8):
                    board.delay(n << 5 | was & 0x1f); time.sleep(0.3)
                    w, g, t, text = check(board, stream, pics, a.frames)
                    print('%4s ns%s  %s' % (DELAYS[n], ' (in use)' if n == was >> 5 else '', text), flush=True)
                    if n == was >> 5: failed = bool(w or g or t)
            finally:
                print('clock delay register back to 0x%02x' % board.delay(was))
        else:
            board.show(pics[2]); n = bad = 0; first = []
            if a.load:
                # it stops by itself, a few seconds after the capture: it must not outlive this
                # program, or it would write the test picture back over the restored console
                load = subprocess.Popen(['ssh', '-o', 'BatchMode=yes', a.board, 'sudo -n python3 - %d %d' % (a.secs + 4, W * H * 4)],
                                        stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
                load.stdin.write(LOAD); load.stdin.close(); time.sleep(2)
            t0 = time.time()
            for f in frames(stream, secs=a.secs):
                n += 1
                if f[0::2] != pics[3] or f[1::2] != b'\x80' * (W * H):
                    bad += 1
                    if len(first) < 10: first.append('frame %d: %s' % (n, describe(f, pics[3])))
            took = time.time() - t0
            if load:
                out = load.stdout.read().strip(); load.wait()
                if load.returncode or not out.isdigit(): sys.exit('the load on the board failed')
                print('load: the frame buffer rewritten %.0f times a second, and 3 processes copying memory' % (int(out) / (a.secs + 4)))
            print('soak: %d frames in %.0f s, %d not as predicted' % (n, took, bad))
            for s in first: print('  ' + s)
            failed = bool(bad) or not n
    finally:
        if load:
            load.wait()  # Even if capture failed, wait for the last write to /dev/fb0.
        board.restore()
sys.exit(1 if failed else 0)
