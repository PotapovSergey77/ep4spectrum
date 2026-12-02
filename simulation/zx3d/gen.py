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


def project(m, d, v):
    r = [sum(m[3 * i + j] * v[j] for j in range(3)) >> 6 for i in range(3)]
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


def tri(fb, p, shade, both):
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


SCENES, PRIMS = 40, 12


def scenes():
    """(kind, matrix, distance, shade, vertices) lists, seeded."""
    rnd = random.Random(3)
    for s in range(SCENES):
        big = s & 1                     # odd scenes run well off the window
        for _ in range(PRIMS):
            kind = rnd.choice((9, 10, 11))
            lim = 127 if big else 60
            m = [rnd.randint(-128, 127) if big else rnd.randint(-64, 64) for _ in range(9)]
            yield s, kind, m, rnd.randint(60, 255), rnd.randint(0, 16), \
                [[rnd.randint(-lim, lim) for _ in range(3)] for _ in range(2 if kind == 9 else 3)]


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


def check():
    got = [int(x, 16) for x in open('fb.txt')]
    assert len(got) == SCENES * 4096, 'short fb.txt: %d bytes' % len(got)
    fbs = [[[0] * 256 for _ in range(128)] for _ in range(SCENES)]
    drawn = rejected = 0
    for s, kind, m, d, sh, vs in scenes():
        p = [project(m, d, v) for v in vs]
        if None in p:
            rejected += 1
            continue
        drawn += 1
        if kind == 9:
            line(fbs[s], *p)
        else:
            tri(fbs[s], p, sh, kind == 11)
    bad = lit = 0
    for s in range(SCENES):
        for y in range(128):
            for c in range(32):
                w = sum(fbs[s][y][c * 8 + i] << (7 - i) for i in range(8))
                lit += bin(w).count('1')
                g = got[s * 4096 + y * 32 + c]
                if g != w:
                    bad += 1
                    if bad < 6:
                        print('scene %d line %d column %d: got %02x want %02x' % (s, y, c, g, w))
    print('%d primitives drawn, %d rejected, %d pixels lit, %d bytes differ: %s'
          % (drawn, rejected, lit, bad, 'FAIL' if bad else 'PASS'))
    sys.exit(bad != 0)


globals()[sys.argv[1]]()
