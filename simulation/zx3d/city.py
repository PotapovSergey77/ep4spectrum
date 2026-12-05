# city.py - a model of the CITY command, for tb_core and for looking at
#
#   python city.py gen     city.txt: random memories and cameras
#   python city.py check   compare tb_core's fb_city.txt with the model
#   python city.py screen  the program's window against the model
#   python city.py view    a few places in the town -> city_view.png
#
# Written from the description in zx3d_city.v's header: exact integers,
# whole columns at a time, no state machine.
import os, random, sys

HERE = os.path.dirname(os.path.abspath(__file__))
os.chdir(HERE)
sys.path.insert(0, os.path.join(HERE, '..', '..', 'testapp', 'zx3d'))
sys.dont_write_bytecode = True
import citydata, gen as prims

BAYER = [[0, 8, 2, 10], [12, 4, 14, 6], [3, 11, 1, 9], [15, 7, 13, 5]]
LEVEL = (2, 6, 9, 15)
SKY = 15


def render(mem, x, y, dx, dy, h, hz, hide=None):
    """x, y 5.8 and h 4.4 fixed point; 128 rows of 256 shades. With hide
    only the houses nearer than that, and None elsewhere."""
    out = [[None] * 256 for _ in range(128)]
    mat = render.mat = [[None] * 256 for _ in range(128)]    # which picture

    def texel(n, u, v):
        return mem[1024 + n * 64 + u * 4 + (v >> 2)] >> 2 * (v & 3) & 3

    def lit(cx, cy, k, s, u):
        a = (cx * 5 + (s & 7) * 3 + (u >> 3)) & 7
        b = (cy * 3 + (s & 7) + 4 * k) & 7
        return (a ^ b) * 5 + (a & b) & 4

    steps = 0
    for i in range(256):
        r = (192 * dx - dy * (i - 128), 192 * dy + dx * (i - 128))
        step = [min((1 << 25) // abs(c), 0x1FFFF) if c else 0x1FFFF for c in r]
        cell = [x >> 8, y >> 8]
        side = [(f if c < 0 else 256 - f) * d >> 8 for f, c, d in zip((x & 255, y & 255), r, step)]
        t = k = z0 = 0
        c = mem[cell[1] * 32 + cell[0]]
        ground, row = None, 127
        while row >= 0:
            z1, kind, u = c & 15, c >> 4, 0
            far = t > 0x7FFF or hide is not None and t >> 8 >= hide
            if k is not None and not far:
                u = ((t * r[1 - k] >> 17) + (y if k == 0 else x) & 255) >> 4
            z = (h << 14) - ((2 * (row - hz) + 1) * t >> 1)
            while row >= 0:
                s = z >> 18
                if far:
                    if hide is not None:
                        break
                    out[row][i], mat[row][i] = 16, SKY
                elif s < z0:
                    # the top of the cell just left: street or roof
                    e = row - hz & 127
                    rec = mem[1792 + 2 * e] | mem[1793 + 2 * e] << 8
                    d = (rec * (h - z0 * 16 & 255) >> 1) & 0xFFFF
                    uu = ((r[0] * d >> 17) + x & 255) >> 4
                    vv = ((r[1] * d >> 17) + y & 255) >> 4
                    g, zz = ground
                    if hide is not None and not zz:
                        row -= 1
                        z += t
                        continue
                    if zz:
                        n = citydata.ROOF
                    else:
                        n = (4 if g & 8 and not g & 2 else 0) | g & 3
                        if g & 2:
                            if g & 8:
                                uu, vv = vv, uu
                            if g & 4:
                                uu ^= 15
                    out[row][i], mat[row][i] = max(0, LEVEL[texel(n, uu, vv)] - (d >> 13)), n
                elif s < z1:
                    v = z >> 14 & 15
                    n = citydata.SHOP if s == 0 and not kind & 4 else 8 | kind & 3
                    q = texel(n, u, v)
                    if n != citydata.SHOP and q == 3 and not lit(cell[0], cell[1], k, s, u):
                        q = 0
                    if s + 1 == z1 and v == 15:
                        q = 3
                    out[row][i], mat[row][i] = max(0, LEVEL[q] - (t >> 13) - 2 * k), n
                else:
                    break
                row -= 1
                z += t
            if far:
                break
            z0, ground = z1, (kind, z1)
            k = 1 if side[1] < side[0] else 0
            t = side[k]
            side[k] += step[k]
            cell[k] = cell[k] + (-1 if r[k] < 0 else 1) & 31
            c = mem[cell[1] * 32 + cell[0]]
            steps += 1
    render.steps = steps
    return out


# Green, red, blue by picture; bit 3 for sky
INK = {citydata.GRASS: 4, citydata.SHOP: 6, citydata.FLAT: 3, citydata.TOWER: 5, citydata.BRICK: 2, SKY: 15}


def colour(at, mat):
    """The strips' colours after CITY or HIDE has drawn that"""
    for n in range(4096):
        r = mat[n >> 5][n % 32 * 8:n % 32 * 8 + 8]
        if r[0] is not None:
            at[n] = at[n] & 0xF8 | INK.get(r[0], 7) & 7
        if r[1] is not None:
            at[n] &= 0x87
        if r[6] is not None:
            at[n] &= 0x0F
        if SKY in r:
            at[n] = at[n] & 0xF8 | 1


def cover(fb, over):
    """HIDE: what it draws, on top"""
    for y in range(128):
        for x in range(256):
            if over[y][x] is not None:
                fb[y][x] = 1 if over[y][x] > BAYER[y & 3][x & 3] else 0


CLEARED, SHEETS = 1, 6          # colours
# What stands for a car in the HIDE cases: most of the window
SHEET = ([64, 0, 0, 0, 64, 0, 0, 0, 64], 64, [[-127, -127, 0], [127, -127, 0], [0, 127, 0]])


def dither(p):
    return [[1 if p[y][x] > BAYER[y & 3][x & 3] else 0 for x in range(256)] for y in range(128)]


def cases():
    rnd = random.Random(9)
    s = citydata.sine()[::4]
    for n in range(28):
        mem = citydata.memory()
        if n % 4 == 3:              # random cells and pictures, the table stays
            for k in range(1792):
                mem[k] = rnd.randrange(256)
                if k < 1024 and rnd.random() < 0.6:
                    mem[k] &= 0xF0
        a = n * 64 & 255 if n < 4 else rnd.randrange(256)
        d = (s[a + 64 & 255], s[a]) if n % 8 != 6 else (rnd.randint(-128, 127), rnd.randint(-128, 127))
        x, y = rnd.randrange(8192), rnd.randrange(8192)
        if n % 3:                   # in a street
            x = rnd.randrange(4) * 2048 + rnd.randrange(512)
        h = rnd.choice((8, 13, 20, 40, 100, 200, 255))
        yield mem, x, y, d[0], d[1], h, rnd.randrange(128) if n % 5 == 4 else max(4, 50 - h // 4)


def limit(x, y):
    return (x * 5 + y) % 70 + 3


def gen():
    with open('city.txt', 'w') as f:
        for mem, x, y, dx, dy, h, hz in cases():
            f.write('102\n0%02x\n103\n200\n10c\n000\n000\n' % (CLEARED << 5) + ''.join('0%02x\n' % b for b in mem))
            f.write('10d\n' + ''.join('0%02x\n' % (b & 255) for b in
                    (x, x >> 8, y, y >> 8, dx, dy, h, hz)) + '200\n300\n')
            m, d, v = SHEET
            f.write('101\n' + ''.join('0%02x\n' % (b & 255) for b in m + [d]) + '102\n0%02x\n10a\n' % (SHEETS << 5 | 7))
            f.write(''.join('0%02x\n' % (b & 255) for b in sum(v, [])) + '200\n')
            f.write('10f\n0%02x\n200\n300\n' % limit(x, y))


def check():
    got = [int(x, 16) for x in open('fb_city.txt')]
    was = [int(x, 16) for x in open('at_city.txt')]
    bad = n = 0
    for c in cases():
        p = dither(render(*c))
        at = [CLEARED] * 4096
        colour(at, render.mat)
        e = 0
        for part in (0, 1):
            if part:
                q = [prims.project(*SHEET[:2], v) for v in SHEET[2]]
                prims.tri(p, q, 7, False, at, SHEETS)
                cover(p, render(*c, hide=limit(c[1], c[2])))
                colour(at, render.mat)
            e += sum(a != b for a, b in zip(at, was[(2 * n + part) * 4096:][:4096]))
            for k in range(4096):
                w = sum(p[k >> 5][(k & 31) * 8 + i] << 7 - i for i in range(8))
                g = (2 * n + part) * 4096 + k
                e += len(got) <= g or got[g] != w
        if e:
            print('case %d %s: %d bytes differ' % (n, c[1:], e))
        bad += e
        n += 1
    assert len(was) == 8192 * n
    print('CITY %d pictures, %d bytes differ: %s' % (n, bad, 'FAIL' if bad else 'PASS'))
    sys.exit(bad != 0)


def screen():
    """All the pictures of city.asm's run against what its commands ask for"""
    import replay
    io, scr, pics, mem = [], [], [], bytearray(65536)
    end = []
    for l in open('town_log.txt'):
        p, d = int(l[0]), int(l[2:], 16)
        if p < 2:
            io.append((p, d))
        elif p == 2:
            scr.append(d)
            if len(scr) == 8192:
                pics.append((io, scr))
                io, scr = [], []
        else:
            end.append(d)
    mem[0x8000:0xC000] = bytes(end)
    bad = 0
    for n, (io, scr) in enumerate(pics):
        at = max(k for k, v in enumerate(io) if v == (1, 13) and io[k - 1] == (1, 3))
        p, log, cells = replay.replay(io[at:], mem)
        e = sum(a != b for a, b in zip(cells, scr[4096:]))
        for k in range(4096):
            y, b = k >> 5, k & 31
            w = sum(p[y][b * 8 + i] << 7 - i for i in range(8))
            e += w != scr[(y & 0xC0) << 5 | (y & 7) << 8 | (y & 0x38) << 2 | b]
        things = [v for v in log if not isinstance(v, str)]
        print('picture %d: %d things, %d triangles, %d HIDE: %d bytes differ' %
              (n, len(things), sum(v[2] for v in things), len(log) - len(things), e))
        bad += e
    print('town:', 'FAIL' if bad or not pics else 'PASS')
    sys.exit(bad != 0 or not pics)


def view():
    import replay
    from PIL import Image
    s = citydata.sine()[::4]
    mem = citydata.memory()
    shots = [(9.5, 16.0, 192, 13, 50), (9.3, 17.0, 194, 38, 34), (4.0, 9.35, 0, 12, 50), (27.5, 28.5, 158, 184, 6),
             (13, 22.5, 32, 14, 50), (2.5, 17.5, 30, 14, 40), (17, 13.5, 64, 20, 50), (30.5, 2.5, 80, 120, 20)]
    im = Image.new('RGB', (2 * 520, 4 * 264), (90, 90, 90))
    for n, (x, y, a, h, hz) in enumerate(shots):
        p = dither(render(mem, int(x * 256), int(y * 256), s[a + 64 & 255], s[a], h, hz))
        print(n, 'steps', render.steps, 'a column %.1f' % (render.steps / 256))
        at = [0] * 4096
        colour(at, render.mat)
        im.paste(replay.paint(p, at), (n % 2 * 520 + 4, n // 2 * 264 + 4))
    im.save('city_view.png')


if __name__ == '__main__':
    globals()[sys.argv[1]]()
