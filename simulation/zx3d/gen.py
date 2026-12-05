# gen.py - inputs and checks for the zx3d benches
#
#   python gen.py mem       mem.hex (48K ROM + sim.bin), cont_block.vh, marks.vh
#   python gen.py screen    screen.txt -> screen.pgm
#   python gen.py prims     prims.txt: random scenes for tb_core
#   python gen.py check     compare tb_core's fb.txt with the model below
#
# The model is written from the description in zx3d.v's header, with
# exact integers and no state machine, so that it fails differently.
import os, random, re, sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.normpath(os.path.join(HERE, '..', '..'))
os.chdir(HERE)


def mem():
    L = open(os.path.join(ROOT, 'source', 'ep4spectrum.v'), encoding='utf-8').read().split('\n')
    s = [i for i, l in enumerate(L) if l.strip().startswith('wire cont_page =')][0]
    e = [i for i, l in enumerate(L) if 'reg  ula_io_held' in l][0]
    while L[e].strip() != 'end':
        e += 1
    open('cont_block.vh', 'w').write('\n'.join(L[s:e + 1]) + '\n')
    m = bytearray(65536)
    for line in open(os.path.join(ROOT, 'source', '48.hex')):
        line = line.strip()
        if line.startswith(':'):
            b = bytes.fromhex(line[1:])
            if b[3] == 0:
                a = b[1] << 8 | b[2]
                m[a:a + b[0]] = b[4:4 + b[0]]
    m[0:3] = bytes([0xC3, 0x00, 0x80])
    p = open('sim.bin', 'rb').read()
    m[0x8000:0x8000 + len(p)] = p
    open('mem.hex', 'w').write('\n'.join('%02x' % x for x in m) + '\n')
    sym = open('sim.sym').read()
    with open('marks.vh', 'w') as f:
        for n in ('simmark', 'simdone'):
            f.write("`define %s 16'h%s\n" % (n.upper(), re.search(
                r'(?m)^%s\s+EQU\s+0([0-9A-F]{4})H' % n, sym).group(1)))


def screen():
    s = [int(x, 16) for x in open('screen.txt')]
    px = bytearray()
    for y in range(192):
        for x in range(256):
            b = s[(y & 0xC0) << 5 | (y & 7) << 8 | (y & 0x38) << 2 | x >> 3]
            px.append(255 if b >> (7 - (x & 7)) & 1 else 0)
    open('screen.pgm', 'wb').write(b'P5 256 192 255\n' + px)


# ---- the model ----

BAYER = [[0, 8, 2, 10], [12, 4, 14, 6], [3, 11, 1, 9], [15, 7, 13, 5]]


def place(m, v):
    """PLACE: the offset and the distance it leaves behind"""
    r = [sum(m[3 * i + j] * v[j] for j in range(3)) >> 6 for i in range(3)]
    return (r[0], r[1]), r[2] & 0x7FF


def project(m, d, v, off=(0, 0)):
    r = [sum(m[3 * i + j] * v[j] for j in range(3)) >> 6 for i in range(3)]
    r = [r[0] + off[0], r[1] + off[1], r[2]]
    zc = r[2] + d
    if zc <= 0:
        return None
    q = [abs(c) * 128 // zc for c in r[:2]]
    if max(q) > 255:
        return None
    return (128 + (q[0] if r[0] >= 0 else -q[0]),
            64 + (q[1] if r[1] >= 0 else -q[1]))


def line(fb, a, b):
    (x, y), (x1, y1) = a, b
    dx, dy = abs(x1 - x), abs(y1 - y)
    sx, sy = (1 if x1 >= x else -1), (1 if y1 >= y else -1)
    maj, mnr = max(dx, dy), min(dx, dy)
    err = maj // 2
    for _ in range(maj + 1):
        if 0 <= x < 256 and 0 <= y < 128:
            fb[y][x] = 1
        err -= mnr
        both = err < 0
        if both:
            err += maj
        if dx >= dy or both:
            x += sx
        if dx < dy or both:
            y += sy


def tri(fb, p, shade, both, at=None, ink=0):
    """at: the 32x128 strips, as in zx3d.v. Bit 7 of the shade is for a lamp"""
    lamp, shade = shade >> 7, shade & 31
    a, b, c = p
    area = (b[0] - a[0]) * (c[1] - a[1]) - (b[1] - a[1]) * (c[0] - a[0])
    if area == 0 or (area < 0 and not both):
        return
    s = 1 if area > 0 else -1
    for y in range(max(0, min(q[1] for q in p)), min(127, max(q[1] for q in p)) + 1):
        for x in range(max(0, min(q[0] for q in p)), min(255, max(q[0] for q in p)) + 1):
            if all(s * ((v[0] - u[0]) * (y - u[1]) - (v[1] - u[1]) * (x - u[0])) >= 0
                   for u, v in ((a, b), (b, c), (c, a))):
                fb[y][x] = 1 if shade > BAYER[y & 3][x & 3] else 0
                n = y * 32 + (x >> 3)
                if shade and lamp and x & 7 == 2:
                    at[n] = at[n] & 0x8F | 0x20
                if shade and ink and not lamp and x & 7 == 1:
                    at[n] = at[n] & 0x87 | ink << 4 | 8
                if shade and ink and not lamp and x & 7 == 6:
                    at[n] = at[n] & 0x0F | ink << 4 | 0x80


SCENES, PRIMS = int(os.environ.get('SCENES', 40)), 12
LISTS = 24                      # more scenes, of triangles read by DMA


def scenes():
    """(kind, matrix, distance, shade, vertices) lists, seeded."""
    rnd = random.Random(3)
    for s in range(SCENES):
        big = s & 1                     # odd scenes run well off the window
        for _ in range(PRIMS):
            kind = rnd.choice((9, 10, 11))
            lim = 127 if big else 60
            m = [rnd.randint(-128, 127) if big else rnd.randint(-64, 64) for _ in range(9)]
            yield s, kind, m, rnd.randint(60, 255), rnd.randint(0, 16) | rnd.randrange(8) << 5, \
                [[rnd.randint(-lim, lim) for _ in range(3)] for _ in range(2 if kind == 9 else 3)]


def lists():
    """(PLACE's matrix, place, matrix, address, [(shade, three vertices)])"""
    rnd = random.Random(5)
    at = 0x8000
    for s in range(LISTS):
        m = [rnd.randint(-64, 64) for _ in range(9)]
        while True:
            c = [rnd.randint(-100, 100) for _ in range(9)]
            at3 = [rnd.randint(-1000, 1000) for _ in range(3)]
            off, d = place(c, at3)
            if max(map(abs, off)) < min(2000, 2 * d) and 90 < d < 1200 and sum(c[6 + i] * at3[i] for i in range(3)) >> 6 == d:
                break
        if s % 4 == 0:
            m = [x >> 2 for x in m]
        t = [(rnd.randint(0, 16) | rnd.choice((0, 0, 128)), [[rnd.randint(-60, 60) for _ in range(3)] for _ in range(3)])
             for _ in range(rnd.choice((1, 2, 7, 30, 60)))]
        yield c, at3, m, at, t
        at += 10 * len(t) + rnd.randrange(300)


def prims():
    """One bus write per line: 1dd = command port, 0dd = data port, 2xx =
    wait for busy, 3xx = read the whole frame buffer out."""
    with open('prims.txt', 'w') as f:
        cur = -1
        for s, kind, m, d, sh, vs in scenes():
            if s != cur:
                if cur >= 0:
                    f.write('300\n')
                f.write('103\n200\n')
                cur = s
            f.write('101\n' + ''.join('0%02x\n' % (x & 255) for x in m + [d]))
            f.write('102\n0%02x\n' % sh)
            f.write('1%02x\n' % kind)
            for v in vs:
                f.write(''.join('0%02x\n' % (x & 255) for x in v) + '200\n')
        f.write('300\n')
        g = open('list.txt', 'w')
        for c, p3, m, at, ts in lists():
            f.write('103\n200\n101\n' + ''.join('0%02x\n' % (x & 255) for x in c + [0]))
            f.write('105\n' + ''.join('0%02x\n0%02x\n' % (x & 255, x >> 8 & 255) for x in p3) + '200\n')
            f.write('101\n' + ''.join('0%02x\n' % (x & 255) for x in m))
            f.write('10e\n0%02x\n0%02x\n0%02x\n200\n300\n' % (at & 255, at >> 8, len(ts)))
            g.write('@%04x\n' % at + ''.join('%02x\n' % (x & 255) for sh, vs in ts for x in [sh] + sum(vs, [])))
        g.close()


def check():
    got = [int(x, 16) for x in open('fb.txt')]
    assert len(got) == (SCENES + LISTS) * 4096, 'short fb.txt: %d bytes' % len(got)
    fbs = [[[0] * 256 for _ in range(128)] for _ in range(SCENES + LISTS)]
    drawn = rejected = 0
    ats, ink = [], 0
    for s, kind, m, d, sh, vs in scenes():
        if len(ats) == s:           # CLEAR comes before SHADE
            ats.append([ink] * 4096)
        ink = sh >> 5
        p = [project(m, d, v) for v in vs]
        if None in p:
            rejected += 1
            continue
        drawn += 1
        if kind == 9:
            line(fbs[s], *p)
        else:
            tri(fbs[s], p, sh & 31, kind == 11, ats[s], ink)
    for s, (c, p3, m, at, ts) in enumerate(lists()):
        off, d = place(c, p3)
        ats.append([ink] * 4096)
        for sh, vs in ts:
            p = [project(m, d, v, off) for v in vs]
            if None in p:
                rejected += 1
            else:
                drawn += 1
                tri(fbs[SCENES + s], p, sh, False, ats[SCENES + s], ink)
    bad = lit = 0
    for s in range(SCENES + LISTS):
        for y in range(128):
            for c in range(32):
                w = sum(fbs[s][y][c * 8 + i] << (7 - i) for i in range(8))
                lit += bin(w).count('1')
                g = got[s * 4096 + y * 32 + c]
                if g != w:
                    bad += 1
                    if bad < 6:
                        print('scene %d line %d column %d: got %02x want %02x' % (s, y, c, g, w))
    was = [int(x, 16) for x in open('at.txt')]
    assert len(was) == 4096 * len(ats)
    cells = sum(a != b for a, b in zip(was, sum(ats, [])))
    print('%d strips of %d colours, %d differ: %s' % (len(was), len(set(was)), cells, 'FAIL' if cells else 'PASS'))
    bad += cells
    print('%d primitives drawn, %d rejected, %d pixels lit, %d bytes differ: %s'
          % (drawn, rejected, lit, bad, 'FAIL' if bad else 'PASS'))
    sys.exit(bad != 0)


if __name__ == '__main__':
    globals()[sys.argv[1]]()
