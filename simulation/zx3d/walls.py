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
    """posx, posy are 5.8 fixed point; 128 rows of 256 shades."""
    out = [[0] * 256 for _ in range(128)]
    pos = (posx, posy)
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
    return out


def dither(p):
    return [[1 if p[y][x] > BAYER[y & 3][x & 3] else 0 for x in range(256)] for y in range(128)]


def cases():
    rnd = random.Random(5)
    for n in range(24):
        if n % 4 == 3:              # a random maze, textures and all
            mem = bytearray(rnd.randrange(256) for _ in range(1024))
            if n == 23:             # and one with no walls at all
                mem[:512] = bytes(512)
            for k in range(512):
                if rnd.random() < 0.8:
                    mem[k] &= 0x77
        else:
            mem = mazedata.memory()
        s = mazedata.sine()
        a = rnd.randrange(256) if n > 4 else n * 64 & 255
        d = (s[a + 64 & 255], s[a]) if n % 8 != 6 else \
            (rnd.randint(-128, 127), rnd.randint(-128, 127))
        yield mem, rnd.randrange(32 * 256), rnd.randrange(32 * 256), d[0], d[1]


def gen():
    with open('walls.txt', 'w') as f:
        for mem, x, y, dx, dy in cases():
            f.write('10c\n000\n000\n' + ''.join('0%02x\n' % b for b in mem))
            f.write('103\n200\n10d\n' + ''.join('0%02x\n' % (b & 255) for b in
                    (x, x >> 8, y, y >> 8, dx, dy)) + '200\n300\n')


def check():
    got = [int(x, 16) for x in open('fb_walls.txt')]
    bad = n = 0
    for mem, x, y, dx, dy in cases():
        p = dither(render(mem, x, y, dx, dy))
        e = 0
        for k in range(4096):
            w = sum(p[k >> 5][(k & 31) * 8 + i] << 7 - i for i in range(8))
            if len(got) <= n * 4096 + k or got[n * 4096 + k] != w:
                e += 1
        if e:
            print('case %d (%d,%d dir %d,%d): %d bytes differ' % (n, x, y, dx, dy, e))
        bad += e
        n += 1
    print('WALLS %d pictures, %d bytes differ: %s' % (n, bad, 'FAIL' if bad else 'PASS'))
    sys.exit(bad != 0)


def screen():
    """maze.asm's first frames: the door at 7,3 open, the position it left
    in the last attributes, and the window it copied up."""
    scr = [int(x, 16) for x in open('screen.txt')]
    x0, x1, y0, y1, dx, dy = scr[0x1AFA:0x1B00]
    s8 = lambda v: v - 256 if v > 127 else v
    mem = mazedata.memory()
    mem[3 * 16 + 3] ^= 0x80
    p = dither(render(mem, x1 * 256 + x0, y1 * 256 + y0, s8(dx), s8(dy)))
    bad = 0
    for y in range(128):
        for c in range(32):
            w = sum(p[y][c * 8 + i] << 7 - i for i in range(8))
            bad += w != scr[(y & 0xC0) << 5 | (y & 7) << 8 | (y & 0x38) << 2 | c]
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
        p = dither(render(mazedata.memory(), int(x * 256), int(y * 256), s[a + 64 & 255], s[a]))
        q = Image.new('L', (256, 128))
        q.putdata([255 * v for r in p for v in r])
        im.paste(q.resize((512, 256), 0), (n % 2 * 520 + 4, n // 2 * 264 + 4))
    im.save('view.png')


if __name__ == '__main__':
    globals()[sys.argv[1]]()
