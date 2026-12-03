# walls.py - a model of the WALLS command, for tb_walls and for looking at
#
#   python walls.py gen     walls.txt: random memories and positions
#   python walls.py check   compare tb_walls' fb_walls.txt with the model
#   python walls.py screen  the maze program's window against the model
#   python walls.py view    a few places in the maze -> view.png
#
# Written from the description in zx3d_walls.v's header: exact integers,
# whole columns at a time, no state machine.
import os, random, sys

HERE = os.path.dirname(os.path.abspath(__file__))
os.chdir(HERE)
sys.path.insert(0, os.path.join(HERE, '..', '..', 'testapp', 'zx3d'))
import mazedata

BAYER = [[0, 8, 2, 10], [12, 4, 14, 6], [3, 11, 1, 9], [15, 7, 13, 5]]


def render(mem, posx, posy, dx, dy):
    """posx, posy are 5.8 fixed point; 128 rows of 256 shades, and the sprite in the middle."""
    out = [[0] * 256 for _ in range(128)]
    pos = (posx, posy)
    aim = 0
    for i in range(256):
        r = (192 * dx - dy * (i - 128), 192 * dy + dx * (i - 128))
        delta = [min((1 << 25) // abs(c), 0x1FFFF) if c else 0x1FFFF for c in r]
        cell = [p >> 8 for p in pos]
        side = []
        for k in (0, 1):
            f = pos[k] & 255
            side.append((f if r[k] < 0 else 256 - f) * delta[k] >> 8)
        while True:
            k = 1 if side[1] < side[0] else 0
            t = side[k]
            side[k] += delta[k]
            cell[k] = cell[k] + (-1 if r[k] < 0 else 1) & 31
            c = mem[cell[1] * 16 + cell[0] // 2] >> 4 * (cell[0] & 1) & 15
            if c & 8 or t > 0xFFFF:
                break
        t = min(t, 0xFFFF)
        u = ((t * r[1 - k] >> 17) + pos[1 - k] & 255) >> 4
        vacc = 131072 - 64 * t + (t >> 1)
        for y in range(128):
            if 0 <= vacc < 262144:
                v = vacc >> 14
                s = mem[512 + (c & 3) * 128 + u * 8 + v // 2] >> 4 * (v & 1) & 15
                s = max(0, s - (t >> 12) - 2 * k)
            else:
                s = (y - 64) >> 3 if y >= 64 else 0
            out[y][i] = s
            vacc += t
        for n in range(32):
            e = mem[0x780 + 4 * n:0x784 + 4 * n]
            if not e[1] & 128:
                break
            ex = (e[1] & 31) * 256 + e[0] - posx
            ey = (e[3] & 31) * 256 + e[2] - posy
            ts = (ex * dx + ey * dy >> 5) * 43 >> 5
            h = ts * (i - 128) - 8 * (ey * dx - ex * dy) + 131072
            if not 256 <= ts < t or not 0 <= h < 262144:
                continue
            for y in range(128):
                v = 131072 - 64 * ts + (ts >> 1) + ts * y >> 14
                if 0 <= v < 16:
                    s = mem[0x400 + (e[3] >> 5) * 128 + (h >> 14) * 8 + v // 2] >> 4 * (v & 1) & 15
                    if s:
                        out[y][i] = 0 if s == 1 else max(0, s - (ts >> 12))
                        if (i, y) == (128, 64):
                            aim = 128 + n
    return out, aim


def dither(p):
    return [[1 if p[y][x] > BAYER[y & 3][x & 3] else 0 for x in range(256)] for y in range(128)]


def cases():
    rnd = random.Random(5)
    for n in range(24):
        if n % 4 == 3:              # a random maze, textures and all
            mem = bytearray(rnd.randrange(256) for _ in range(2048))
            if n == 23:             # and one with no walls at all
                mem[:512] = bytes(512)
            for k in range(512):
                if rnd.random() < 0.8:
                    mem[k] &= 0x77
            if n == 19:             # a full list
                mem[0x781::4] = bytes(b | 128 for b in mem[0x781::4])
        else:
            mem = mazedata.memory()
        s = mazedata.sine()
        a = rnd.randrange(256) if n > 4 else n * 64 & 255
        d = (s[a + 64 & 255], s[a]) if n % 8 != 6 else \
            (rnd.randint(-128, 127), rnd.randint(-128, 127))
        x, y = rnd.randrange(32 * 256), rnd.randrange(32 * 256)
        if n % 4 == 1 or n in (19, 23):     # a crowd in front of us
            for k in range(32 if n == 19 else 1 + n):
                f, g = rnd.uniform(0.1, 6), rnd.uniform(-3, 3)
                if k % 5 == 4:
                    g = 0
                ex = int(x + 2 * (f * d[0] - g * d[1])) & 0x1FFF
                ey = int(y + 2 * (f * d[1] + g * d[0])) & 0x1FFF
                mem[0x780 + 4 * k:0x784 + 4 * k] = bytes(
                    (ex & 255, 128 | ex >> 8, ey & 255, rnd.randrange(7) << 5 | ey >> 8))
        yield mem, x, y, d[0], d[1]


def gen():
    with open('walls.txt', 'w') as f:
        for mem, x, y, dx, dy in cases():
            f.write('10c\n000\n000\n' + ''.join('0%02x\n' % b for b in mem))
            f.write('103\n200\n10d\n' + ''.join('0%02x\n' % (b & 255) for b in
                    (x, x >> 8, y, y >> 8, dx, dy)) + '200\n400\n300\n')


def check():
    got = [int(x, 16) for x in open('fb_walls.txt')]
    aims = [int(l.split()[2]) for l in open('walls_log.txt') if l.startswith('# aim')]
    bad = n = seen = 0
    for mem, x, y, dx, dy in cases():
        p, aim = render(mem, x, y, dx, dy)
        p = dither(p)
        e = 0
        if aims[n] != aim:
            print('case %d: aim %d, want %d' % (n, aims[n], aim))
            bad += 1
        seen += aim > 0
        for k in range(4096):
            w = sum(p[k >> 5][(k & 31) * 8 + i] << 7 - i for i in range(8))
            if len(got) <= n * 4096 + k or got[n * 4096 + k] != w:
                e += 1
        if e:
            print('case %d (%d,%d dir %d,%d): %d bytes differ' % (n, x, y, dx, dy, e))
        bad += e
        n += 1
    print('WALLS %d pictures, %d with a sprite in the middle, %d differences: %s' % (n, seen, bad, 'FAIL' if bad else 'PASS'))
    sys.exit(bad != 0)


def screen():
    """maze.asm's first frames: the door at 7,3 open, the position it left
    in the last attributes, the list of sprites before that, and the window
    it copied up. The gun and the sight are not compared: the triangles and
    lines have a bench of their own."""
    scr = [int(x, 16) for x in open('screen.txt')]
    x0, x1, y0, y1, dx, dy = scr[0x1AFA:0x1B00]
    s8 = lambda v: v - 256 if v > 127 else v
    mem = mazedata.memory()
    mem[3 * 16 + 3] ^= 0x80
    mem[0x780:] = bytes(scr[0x1A00:0x1A80])
    p, aim = render(mem, x1 * 256 + x0, y1 * 256 + y0, s8(dx), s8(dy))
    p = dither(p)
    bad = 0
    for y in range(128):
        for c in range(32):
            w = sum(p[y][c * 8 + i] << 7 - i for i in range(8))
            bad += (y < 8 or not 13 <= c <= 18) and w != scr[(y & 0xC0) << 5 | (y & 7) << 8 | (y & 0x38) << 2 | c]
    if aim != scr[0x1AF9]:
        print('aim: got %d want %d' % (scr[0x1AF9], aim))
        bad += 1
    print('MAZE at %.2f,%.2f facing %d,%d: %d bytes differ: %s' % (x1 + x0 / 256,
          y1 + y0 / 256, s8(dx), s8(dy), bad, 'FAIL' if bad else 'PASS'))
    sys.exit(bad != 0)


def view():
    from PIL import Image
    s = mazedata.sine()
    shots = [(2.5, 9.5, 0), (5.0, 13.5, 8), (13.5, 10.5, 110), (19.5, 9.5, 64),
             (4, 4, 0), (25.5, 20.0, 40), (6.2, 12.5, 128), (12, 28.5, 200)]
    im = Image.new('L', (2 * 520, 4 * 264), 90)
    for n, (x, y, a) in enumerate(shots):
        p = dither(render(mazedata.memory(), int(x * 256), int(y * 256), s[a + 64 & 255], s[a])[0])
        q = Image.new('L', (256, 128))
        q.putdata([255 * v for r in p for v in r])
        im.paste(q.resize((512, 256), 0), (n % 2 * 520 + 4, n // 2 * 264 + 4))
    im.save('view.png')


if __name__ == '__main__':
    globals()[sys.argv[1]]()
