#!/usr/bin/env python3
# Checks the HDMI output of an HDLCD core bit for bit, with a capture device that gives
# uncompressed 24-bit RGB. For the MS2109, which does not, see hdmi-capture-test.py.
#
#   hdmi-exact-test.py BOARD CAPTURE modes         a random picture in every mode, all pixels compared
#   hdmi-exact-test.py BOARD CAPTURE patterns      1080p60: each data wire alone, all wires together, black, white
#   hdmi-exact-test.py BOARD CAPTURE switch        1080p60 again after each of the other modes
#   hdmi-exact-test.py BOARD CAPTURE flip [SECS]   a new buffer on every frame at each rate
#   hdmi-exact-test.py BOARD CAPTURE soak [SECS]   1080p60, every captured frame compared
#   options: --device /dev/videoN on CAPTURE (default /dev/video0)
#            --load: keep the board's memory busy during flip and soak
#
# BOARD and CAPTURE are what ssh takes, for the board and for the machine with the capture
# device. Both need python3. On BOARD the user needs sudo without a password; on CAPTURE,
# access to the capture device. Nothing is installed on either.
#
# Written for a MacroSilicon USB 3 device (USB ID 345f:2132) on a USB 3 port. At its default
# controls its BGR frames are the pixels sent, with no filter, scaling or colour conversion, so
# a frame is either identical to the picture or wrong. Both sides make the pictures from the
# same seed. Every pixel is random, so all 24 data wires toggle independently.
#
# The board side sets modes and flips buffers through DRM. The console comes back at the end.
import argparse, base64, json, subprocess, sys, time

# clock, then display, sync start, sync end and total for each direction (CTA-861), rate
def h(hz, clock, a, b, c): return ('1080p%d' % hz, [clock, 1920, a, b, c, 0, 1080, 1084, 1089, 1125, 0, hz])
def l(hz, clock, a, b, c): return ('720p%d' % hz, [clock, 1280, a, b, c, 0, 720, 725, 730, 750, 0, hz])
MODES = dict([
    h(60, 148500, 2008, 2052, 2200), h(50, 148500, 2448, 2492, 2640), h(48, 148500, 2558, 2602, 2750),
    h(30, 74250, 2008, 2052, 2200), h(25, 74250, 2448, 2492, 2640), h(24, 74250, 2558, 2602, 2750),
    l(120, 148500, 1390, 1430, 1650), l(100, 148500, 1720, 1760, 1980),
    l(60, 74250, 1390, 1430, 1650), l(50, 74250, 1720, 1760, 1980),
    l(30, 74250, 3040, 3080, 3300), l(25, 74250, 3700, 3740, 3960)])
# The capture device rescales these timings: colours and layout are right, single pixels are blended.
RESCALED = ['1080p48', '1080p24', '720p100']
K = 5                                   # buffers in the flip test

PICTURE = r'''
import random
def picture(w, h, seed):
    r = random.Random(seed)
    if seed < 100: return r.randbytes(w * h * 3)
    two = (bytes(3), b'\xff' * 3)
    if seed == 100: return b''.join((two[y % 2] + two[1 - y % 2]) * (w // 2) for y in range(h))   # every pixel, every wire
    noise = lambda a, b: b''.join(b if x == '1' else a for x in format(r.getrandbits(w), '0%db' % w))
    if seed == 101: return b''.join(noise(*two) for y in range(h))                                # all wires together, at random
    if seed == 102:                                                                                # one wire at a time, the rest low, then high
        o = []
        for y in range(h):
            i = y * 48 // h; bit = 1 << i % 24; rest = 0xffffff & ~bit if i >= 24 else 0
            o.append(noise(rest.to_bytes(3, 'little'), (rest | bit).to_bytes(3, 'little')))
        return b''.join(o)
    return two[seed - 103] * (w * h)                                                               # 103 black, 104 white
'''

BOARD = PICTURE + r'''
import array, fcntl, json, mmap, os, select, struct, sys, time
from pathlib import Path
fmt = {0xa0: '4Q8I', 0xa1: 'Q7II10H3I32s', 0xa2: 'Q7II10H3I32s', 0xa7: '4Q12I', 0xae: '7I', 0xaf: 'I',
       0xb0: '4IQ', 0xb2: '6IQ', 0xb3: 'IIQ', 0xb4: 'I'}
def op(n, *v):
    size = struct.calcsize(fmt[n]); buf = bytearray(size)
    if v: struct.pack_into(fmt[n], buf, 0, *v)
    fcntl.ioctl(f, 0xc0006400 | size << 16 | n, buf, True)
    return struct.unpack(fmt[n], buf)
card = next(p for p in Path('/sys/class/drm').glob('card[0-9]') if (p / 'device/driver').resolve().name == 'hdlcd')
f = open('/dev/dri/' + card.name, 'r+b', buffering=0)
res = list(op(0xa0)); ids = array.array('I', [0]); conn = array.array('I', [0])
res[4] = res[7] = 0; res[1] = ids.buffer_info()[0]; res[2] = conn.buffer_info()[0]; op(0xa0, *res)
crtc = ids[0]
def query(): return op(0xa1, 0, 0, crtc, *[0] * 19, b'')
def connector():
    info = list(op(0xa7, *[0] * 8, conn[0], *[0] * 7)); store = array.array('B', [0]) * (68 * max(info[4], 1))
    info[1] = store.buffer_info()[0]; info[5] = info[6] = 0; r = op(0xa7, *info)
    return r[11], ['%dx%d@%d/%d' % (m[1], m[6], m[11], m[0]) for m in struct.iter_unpack('I10H3I32s', store)][:r[4]]
end = time.time() + 20
while connector()[0] != 1 and time.time() < end: time.sleep(.5)
status, advertised = connector(); old = query()
def count():
    d = next(Path('/sys/kernel/debug/dri').glob('[0-9]*/clocks')).parent
    return ' '.join((d / 'interrupt_count').read_text().split())
fbs = {}
def buffers(w, h, n, base):
    """n buffers with the pictures of seeds from base on. Odd ones have a word of padding on each row."""
    drop()
    for s in range(n):
        *_, handle, pitch, size = op(0xb2, h, w + s % 2, 32, 0, 0, 0, 0); pitch = 4 * (w + s % 2)
        m = mmap.mmap(f.fileno(), size, offset=op(0xb3, handle, 0, 0)[2])
        d = picture(w, h, base + s); x = bytearray(b'\xff') * (w * h * 4)
        for k in range(3): x[k::4] = d[k::3]
        if s % 2: x = b''.join(x[y * w * 4:(y + 1) * w * 4] + b'\xff' * 4 for y in range(h))
        m[:len(x)] = bytes(x)
        fbs[s] = op(0xae, 0, w, h, pitch, 32, 24, handle)[0], handle, m, len(x)
def drop():
    for fb, handle, m, n in fbs.values(): m.close(); op(0xaf, fb); op(0xb4, handle)
    fbs.clear()
def setmode(fb, m): op(0xa2, conn.buffer_info()[0], 1, crtc, fb, 0, 0, 0, 1, *m)
def flips(n, k, secs):
    os.sched_setscheduler(0, os.SCHED_FIFO, os.sched_param(10))
    seen = []; stop = time.time() + secs; i = 0
    while time.time() < stop:
        op(0xb0, crtc, fbs[i % k][0], 1, 0, i)
        if not select.select([f], [], [], 2)[0]: raise SystemExit('timeout on page flip')
        ev = struct.unpack('IIQ4I', os.read(f.fileno(), 32)); seen.append((ev[5], ev[3] * 1000000 + ev[4])); i += 1
    os.sched_setscheduler(0, os.SCHED_OTHER, os.sched_param(0))
    a, b = seen[0], seen[-1]
    return dict(flips=len(seen), missed=b[0] - a[0] - len(seen) + 1, rate=1e6 * (b[0] - a[0]) / (b[1] - a[1]))
def rewrite(s, secs):
    """Write the displayed buffer's own contents back into it: the picture does not change."""
    m, n = fbs[s][2:]; d = m[:n]; stop = time.time() + secs; i = 0
    while time.time() < stop: m[:n] = d; i += 1
    return i / secs
def load(secs):
    for i in range(3):
        if os.fork() == 0:
            stop = time.time() + secs; a = bytearray(os.urandom(1 << 20) * 48)
            while time.time() < stop: a = bytearray(bytes(a))
            os._exit(0)
def say(x): print(json.dumps(x), flush=True)
say(dict(status=status, advertised=advertised, now=old[8:12] + old[13:17], count=count()))
try:
    for line in sys.stdin:
        c = json.loads(line); r = {}
        if c[0] == 'mode':
            m = c[1]; buffers(m[1], m[6], c[2], c[3])
            setmode(fbs[0][0], m + [5, 0x40, b'test'])
            r = dict(clocks=next(Path('/sys/kernel/debug/dri').glob('[0-9]*/clocks')).read_text().split())
        elif c[0] == 'show': op(0xb0, crtc, fbs[c[1]][0], 1, 0, 0); select.select([f], [], [], 2); os.read(f.fileno(), 32)
        elif c[0] == 'flips': r = flips(0, c[1], c[2])
        elif c[0] == 'rewrite': r = rewrite(c[1], c[2])
        elif c[0] == 'load': load(c[1])
        elif c[0] == 'count': r = count()
        say(r)
finally:
    setmode(old[3], old[8:]) if old[7] else None
    drop()
'''

CAPTURE = PICTURE + r'''
import collections, fcntl, json, mmap, os, select, struct, sys, time
def ioc(d, n, s): return d << 30 | s << 16 | ord('V') << 8 | n
def say(x): print(json.dumps(x), flush=True)
class Stream:
    def __init__(self, dev, w, h, fps):
        self.w, self.h = w, h; self.fd = os.open(dev, os.O_RDWR)
        b = bytearray(208); struct.pack_into('<I', b, 0, 1)
        struct.pack_into('<IIII', b, 8, w, h, int.from_bytes(b'BGR3', 'little'), 1); fcntl.ioctl(self.fd, ioc(3, 5, 208), b)
        gw, gh, gf, _, bpl, self.size = struct.unpack_from('<IIIIII', b, 8)
        if (gw, gh, gf, bpl) != (w, h, int.from_bytes(b'BGR3', 'little'), w * 3): raise SystemExit('the device will not give %dx%d BGR' % (w, h))
        b = bytearray(204); struct.pack_into('<IIIII', b, 0, 1, 0, 0, 1, fps); fcntl.ioctl(self.fd, ioc(3, 22, 204), b)
        self.fps = struct.unpack_from('<II', b, 12)
        b = bytearray(struct.pack('<IIII', 8, 1, 1, 0).ljust(20, b'\0')); fcntl.ioctl(self.fd, ioc(3, 8, 20), b)
        self.maps = []
        for i in range(struct.unpack_from('<I', b)[0]):
            q = self.buf(i, 9); self.maps.append(mmap.mmap(self.fd, struct.unpack_from('<I', q, 72)[0], offset=struct.unpack_from('<I', q, 64)[0])); self.buf(i, 15)
        fcntl.ioctl(self.fd, ioc(1, 18, 4), struct.pack('<i', 1))
    def buf(self, i, nr):
        q = bytearray(88); struct.pack_into('<II', q, 0, i, 1); struct.pack_into('<I', q, 60, 1); fcntl.ioctl(self.fd, ioc(3, nr, 88), q); return q
    def frame(self):
        """The next frame: its bytes (None if the device marked it bad or short) and sequence number."""
        if not select.select([self.fd], [], [], 5)[0]: return None, None
        q = self.buf(0, 17); i, _, used, flags = struct.unpack_from('<IIII', q); seq = struct.unpack_from('<I', q, 56)[0]
        d = self.maps[i][:used] if used == self.size and not flags & 0x40 else None
        self.buf(i, 15); return d, seq
    def close(self):
        fcntl.ioctl(self.fd, ioc(1, 19, 4), struct.pack('<i', 1))
        for m in self.maps: m.close()
        os.close(self.fd)
def describe(d, pics, w, h):
    """What a wrong frame is: rows of two pictures (torn), or wrong pixels, and in which bits."""
    if not any(d): return dict(kind='black')
    row = lambda b, y: b[y * w * 3:(y + 1) * w * 3]
    who = [next((i for i, p in enumerate(pics) if row(p, y) == row(d, y)), -1) for y in range(h)]
    runs = [who[0]] + [b for a, b in zip(who, who[1:]) if a != b]
    r = dict(kind='mixed', runs=runs[:8], bad_rows=who.count(-1), first_bad_row=who.index(-1) if -1 in who else None)
    best = max(range(len(pics)), key=lambda i: sum(a == b for a, b in zip(d[::9973], pics[i][::9973]))); p = pics[best]
    pix = lambda b: [b[k:k + 3] for k in range(0, len(b), 3)]
    wrong = 0; bits = collections.Counter(); sample = []
    for y in range(h):
        if row(d, y) == row(p, y): continue
        for x, (a, b) in enumerate(zip(pix(row(d, y)), pix(row(p, y)))):
            if a != b:
                wrong += 1
                if wrong <= 5: sample.append((x, y, b.hex(), a.hex()))
                for ch in range(3):
                    for bit in range(8):
                        if (a[ch] ^ b[ch]) >> bit & 1: bits['BGR'[ch] + str(bit)] += 1
    r.update(nearest=best, wrong_pixels=wrong, bits=dict(bits), sample=sample); return r
s = None; pics = []; w = h = 0
for line in sys.stdin:
    c = json.loads(line); r = {}
    if c[0] == 'open':
        if s: s.close()
        _, dev, w, h, fps = c; s = Stream(dev, w, h, fps); r = dict(fps=s.fps, buffers=len(s.maps))
    elif c[0] == 'pics': pics = [picture(w, h, c[2] + i) for i in range(c[1])]
    elif c[0] == 'wait':                                    # until picture c[1] has come five times running
        t0 = time.time(); n = run = 0
        while time.time() < t0 + c[2] and run < 5:
            d, _ = s.frame(); n += 1; run = run + 1 if d == pics[c[1]] else 0
        r = dict(ok=run == 5, frames=n, secs=round(time.time() - t0, 2))
        if run < 5: r['last'] = describe(d, pics, w, h) if d else None
    elif c[0] == 'compare':                                 # for c[1] seconds: which picture each frame is
        for i in range(8): s.frame()                        # what the queue held
        t0 = time.time(); which = []; seqs = []; bad = []; none = 0
        while time.time() < t0 + c[1]:
            d, q = s.frame()
            if d is None: none += 1; continue
            order = pics if not which or which[-1] < 0 else None
            i = -1
            for j in (range(len(pics)) if order else [(which[-1] + k) % len(pics) for k in (1, 0, 2, 3, 4) if k < max(len(pics), 2)]):
                if d == pics[j]: i = j; break
            which.append(i); seqs.append(q)
            if i < 0 and len(bad) < 3: bad.append((len(which), d))
        took = time.time() - t0; k = len(pics)
        steps = collections.Counter((b - a) % k for a, b in zip(which, which[1:]) if a >= 0 and b >= 0)
        r = dict(frames=len(which), secs=round(took, 2), wrong=which.count(-1), unusable=none, lost=seqs[-1] - seqs[0] + 1 - len(seqs) if seqs else 0,
                 steps={str(a): b for a, b in sorted(steps.items())}, shown=sorted(set(which)),
                 bad=[(n, describe(d, pics, w, h)) for n, d in bad])
    say(r)
'''

class Agent:
    def __init__(self, host, code, sudo=''):
        self.host = host
        cmd = "%s python3 -uc 'import base64;exec(base64.b64decode(\"%s\").decode())'" % (sudo, base64.b64encode(code.encode()).decode())
        self.p = subprocess.Popen(['ssh', '-o', 'BatchMode=yes', host, cmd], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
    def send(self, *c): self.p.stdin.write(json.dumps(c) + '\n'); self.p.stdin.flush()
    def get(self):
        line = self.p.stdout.readline()
        if not line: sys.exit('%s: the test program stopped' % self.host)
        return json.loads(line)
    def do(self, *c): self.send(*c); return self.get()
    def close(self): self.p.stdin.close(); self.p.wait(30)

ap = argparse.ArgumentParser(); ap.add_argument('board'); ap.add_argument('capture')
ap.add_argument('test', choices=['modes', 'patterns', 'flip', 'soak', 'switch']); ap.add_argument('secs', nargs='?', type=float, default=10)
ap.add_argument('--device', default='/dev/video0'); ap.add_argument('--load', action='store_true')
ap.add_argument('--only', help='the modes to test, separated by commas')
a = ap.parse_args(); failed = []

def result(name, ok, text):
    print('%-4s %-8s %s' % ('ok' if ok else 'BAD', name, text), flush=True)
    if not ok: failed.append(name)

cap = Agent(a.capture, CAPTURE); cap.do('open', a.device, 1920, 1080, 60)
board = Agent(a.board, BOARD, 'sudo -n'); first = board.get()
print('connector %s, active timing %s' % ({1: 'connected', 2: 'disconnected'}.get(first['status'], first['status']), first['now']))
print('modes offered:', ' '.join(first['advertised'])); print('counters before:', first['count'], flush=True)
try:
    default = {'modes': [m for m in MODES if m not in RESCALED], 'patterns': ['1080p60'],
               'switch': [x for m in MODES if m not in RESCALED + ['1080p60'] for x in (m, '1080p60')],
               'flip': ['1080p60', '1080p50', '1080p30', '1080p25', '720p60', '720p50', '720p30', '720p25'], 'soak': ['1080p60']}
    for name in a.only.split(',') if a.only else default[a.test]:
        m = MODES[name]; w, high, hz = m[1], m[6], m[11]; n = {'modes': 2, 'patterns': 5, 'flip': K, 'soak': 1, 'switch': 1}[a.test]; base = 100 if a.test == 'patterns' else 0
        fps = min((r for r in (25, 30, 50, 60, 120) if r >= hz), default=60) if w == 1280 else min(r for r in (25, 30, 50, 60) if r >= hz)
        clocks = board.do('mode', m, n, base)['clocks']
        cap.do('open', a.device, w, high, fps); cap.do('pics', n, base)
        got = cap.do('wait', 0, 15)
        if not got['ok']:
            result(name, False, 'picture 0 not seen exactly in 15 s: %s' % json.dumps(got)); continue
        if a.test in ('modes', 'patterns'):
            total = 0; good = True; text = []
            for i in range(n):
                board.do('show', i); cap.do('wait', i, 5); r = cap.do('compare', 2)
                good &= r['wrong'] == 0 and r['shown'] == [i] and r['frames'] > 0; total += r['frames']
                if r['bad']: text.append(json.dumps(r['bad'][0]))
            result(name, good, '%d frames, %d pixels compared, clock %s Hz %s' % (total, total * w * high, clocks[-1], ' '.join(text)))
        elif a.test == 'switch':
            r = cap.do('compare', 1)
            result(name, r['wrong'] == 0 and r['frames'] > 0, 'exact %.1f s after the change, %d frames, %d wrong' % (got['secs'], r['frames'], r['wrong']))
        elif a.test == 'flip':
            if a.load: board.do('load', a.secs + 4)
            board.send('flips', K, a.secs + 3); time.sleep(1); r = cap.do('compare', a.secs); b = board.get()
            # With the CPUs swamped by --load, the kernel's flip call itself can take over a frame.
            good = r['wrong'] == 0 and (a.load or b['missed'] == 0) and abs(b['rate'] - hz) < .1 and r['shown'] == list(range(K))
            result(name, good, 'flips %d at %.4f Hz, %d missed; captured %d, %d wrong, %d lost by the capture device, steps %s %s'
                   % (b['flips'], b['rate'], b['missed'], r['frames'], r['wrong'], r['lost'], r['steps'], json.dumps(r['bad']) if r['bad'] else ''))
        else:
            if a.load: board.do('load', a.secs + 4)
            if a.load: board.send('rewrite', 0, a.secs + 3)
            r = cap.do('compare', a.secs); rate = board.get() if a.load else 0
            result(name, r['wrong'] == 0 and r['frames'] > 0, '%d frames in %s s, %d wrong, %d lost by the capture device%s %s'
                   % (r['frames'], r['secs'], r['wrong'], r['lost'], ', buffer rewritten %.1f times a second beside 3 copying processes' % rate if a.load else '',
                      json.dumps(r['bad']) if r['bad'] else ''))
    print('counters after:', board.do('count'))
finally:
    board.close(); cap.close()
print('all passed' if not failed else 'FAILED: ' + ' '.join(failed)); sys.exit(bool(failed))
