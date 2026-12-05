# citydata.py - the town, its pictures and the tables for city.asm
#
#   python citydata.py      writes city.inc
#
# The board's memory is 2048 bytes; zx3d_city.v's header has the layout.
# The town is 32x32 cells and joins up with itself at the edges.
import math, os, random

PAVE, GRASS, ROAD, ZEBRA, JUNCTION, PLAZA, ROOF, SHOP, FLAT, OFFICE, TOWER, BRICK = range(12)
SWAP, FLIP = 8, 4               # in a cell's type, for ROAD and ZEBRA
NOSHOP = 4                      # in a house's type


def town():
    """32 rows of cells: type << 4 | height"""
    rnd = random.Random(12)
    g = [[0] * 32 for _ in range(32)]

    def ground(x, y, pic, bits=0):
        # junction and plaza hide behind pavement and grass with SWAP
        t = {JUNCTION: 8, PLAZA: 9}.get(pic, pic | bits)
        g[y & 31][x & 31] = t << 4

    def house(x, y, w, d, h, pic, bits=0):
        for j in range(d):
            for i in range(w):
                g[y + j][x + i] = (pic - FLAT | bits) << 4 | h

    for y in range(32):
        for x in range(32):
            rx, ry = x % 8, y % 8
            if rx < 2 and ry < 2:
                ground(x, y, JUNCTION)
            elif rx < 2:            # north to south; v runs along it
                ground(x, y, ZEBRA if ry in (2, 7) else ROAD, FLIP * rx)
            elif ry < 2:
                ground(x, y, ZEBRA if rx in (2, 7) else ROAD, SWAP | FLIP * ry)
            else:
                ground(x, y, PAVE)
    for by in range(4):
        for bx in range(4):
            X, Y = bx * 8 + 3, by * 8 + 3
            kind = {(1, 1): 'park', (2, 2): 'tower', (0, 2): 'plaza', (3, 0): 'low'}.get((bx, by), 'mixed')
            if kind == 'park':
                for y in range(Y, Y + 4):
                    for x in range(X, X + 4):
                        ground(x, y, GRASS)
            elif kind == 'plaza':
                for y in range(Y - 1, Y + 5):
                    for x in range(X - 1, X + 5):
                        ground(x, y, PLAZA)
                house(X + 1, Y + 1, 2, 2, 7, OFFICE)
            elif kind == 'tower':
                house(X, Y, 4, 4, 3, TOWER)
                house(X + 1, Y + 1, 2, 2, 14, TOWER, NOSHOP)
            else:
                for oy in (0, 2):
                    for ox in (0, 2):
                        h = rnd.choice((1, 2, 2, 3)) if kind == 'low' else rnd.choice((3, 4, 5, 6, 7, 9))
                        house(X + ox, Y + oy, 2, 2, h, rnd.choice((FLAT, OFFICE, BRICK, BRICK)))
    return g


def pictures():
    """p[n][u][v], 0-3. Ground: u across, v along. Walls: v from below."""
    rnd = random.Random(3)
    p = [[[0] * 16 for _ in range(16)] for _ in range(12)]
    for u in range(16):
        for v in range(16):
            p[PAVE][u][v] = 1 if u % 8 == 0 or v % 8 == 0 else 2
            p[GRASS][u][v] = rnd.choice((0, 0, 1, 1, 2))
            # u = 0 is the kerb and u = 15 the middle of the street
            p[ROAD][u][v] = 3 if u == 1 or u == 15 and v < 8 else 0
            p[ZEBRA][u][v] = 3 if 3 <= v <= 12 and u % 4 in (1, 2) else 0
            p[JUNCTION][u][v] = 0
            p[PLAZA][u][v] = 2 if (u // 4 + v // 4) & 1 else 1
            p[ROOF][u][v] = 1 if 4 <= u <= 7 and 6 <= v <= 11 else 2
            # 3 in a window is light, and goes out where nobody is in
            p[SHOP][u][v] = 0 if v < 2 or u in (0, 15) else 3 if v < 11 and u != 8 else 1 if v < 13 else 2
            p[FLAT][u][v] = 3 if 2 <= u % 8 <= 5 and 4 <= v <= 12 else 2 if v == 0 else 1
            p[OFFICE][u][v] = 3 if 4 <= v <= 11 and u % 8 else 1
            p[TOWER][u][v] = 3 if 2 <= v <= 14 and u % 4 else 0
            p[BRICK][u][v] = 3 if 2 <= u % 8 <= 5 and 5 <= v <= 12 else \
                1 if 1 <= u % 8 <= 6 and 4 <= v <= 13 else 2
    return p


def memory():
    m = bytearray(2048)
    for y, r in enumerate(town()):
        for x, c in enumerate(r):
            m[y * 32 + x] = c
    for n, t in enumerate(pictures()):
        for u in range(16):
            for v in range(16):
                m[1024 + n * 64 + u * 4 + v // 4] |= t[u][v] << 2 * (v & 3)
    # 2^15 / (e + 1/2): how far the ground is, by lines below the horizon
    for e in range(128):
        r = min(65535, (1 << 16) // (2 * e + 1))
        m[1792 + 2 * e] = r & 255
        m[1793 + 2 * e] = r >> 8
    return m


def sine():
    """1024 to the turn, and a quarter more for the cosine"""
    return [round(127 * math.sin(i * math.pi / 512)) for i in range(1280)]


# Things that stand in the town, 64 to a cell: x to the right, z forward, y up
# from the road; the lists for the board have y down.
#
# There is no depth buffer. The body of a car is a convex tube, the cabin
# stands on it and is drawn after it, and everything else is a decal, drawn
# after the face it lies on and turned away together with it.
UP = (0, 1, 0)


class Model(list):
    """Groups of (shade, three corners) in drawing order, clockwise from
    outside. A group is what one side of the thing shows."""

    def group(self):
        self.append([])

    def face(self, shade, p, n):
        for k in range(2, len(p)):
            t = (p[0], p[k - 1], p[k])
            e1 = [t[1][i] - t[0][i] for i in range(3)]
            e2 = [t[2][i] - t[0][i] for i in range(3)]
            x = (e1[1] * e2[2] - e1[2] * e2[1], e1[2] * e2[0] - e1[0] * e2[2], e1[0] * e2[1] - e1[1] * e2[0])
            # y is up here and down on the screen, hence which way round
            self[-1].append((shade, t if sum(a * b for a, b in zip(x, n)) > 0 else (t[0], t[2], t[1])))

    def both(self, shade, p, n):        # the same on the left and the right
        for s in (-1, 1):
            self.face(shade, [(s * x, y, z) for x, y, z in p], (s * n[0], n[1], n[2]))

    def side(self, shade, s, *p):
        self.face(shade, [(s * x, y, z) for x, y, z in p], (s, 0, 0))

    def rear(self, shade, x0, y0, x1, y1, z):
        self.face(shade, ((x0, y0, z), (x1, y0, z), (x1, y1, z), (x0, y1, z)), (0, 0, -1))

    def nose(self, shade, x0, y0, x1, y1, z):
        self.face(shade, ((x0, y0, z), (x1, y0, z), (x1, y1, z), (x0, y1, z)), (0, 0, 1))


def car():
    """Ours, a big German saloon"""
    m = Model()
    group, face, both = m.group, m.face, m.both

    def rear(shade, x0, y0, x1, y1, z=-36):
        m.rear(shade, x0, y0, x1, y1, z)

    def nose(shade, x0, y0, x1, y1, z=36):
        m.nose(shade, x0, y0, x1, y1, z)

    group()                                     # the shadow
    face(0, ((-16, 0, -37), (16, 0, -37), (18, 0, 0), (16, 0, 37), (-16, 0, 37), (-18, 0, 0)), UP)

    group()                                     # boot and bonnet
    face(15, ((-11, 16, -35), (11, 16, -35), (13, 17, -31), (13, 17, -18), (-13, 17, -18), (-13, 17, -31)), UP)
    face(15, ((-13, 17, 10), (13, 17, 10), (12, 14, 31), (10, 13, 35), (-10, 13, 35), (-12, 14, 31)), UP)
    both(12, ((13, 10, 36), (16, 10, 31), (12, 14, 31), (10, 13, 35)), (1, 0, 1))
    both(6, ((8, 17, 12), (9, 17, 12), (6, 13, 34), (5, 13, 34)), UP)

    for s in (-1, 1):                           # the sides
        group()

        def side(shade, *p):
            m.side(shade, s, *p)
        side(10, (16, 10, -32), (16, 10, 31), (12, 14, 31), (13, 17, 10), (13, 17, -31))
        group()                                 # seen less: it does not lean in
        side(5, (15, 4, -32), (15, 4, 31), (16, 10, 31), (16, 10, -32))
        side(16, (16, 10, -32), (16, 10, 31), (16, 11, 31), (16, 11, -32))
        for z in (-6, 9):                       # doors
            side(2, (16, 5, z), (16, 5, z + 1), (14, 16, z + 1), (14, 16, z))
        for z in (-22, 22):
            side(0, *[(16, y, z + x) for x, y in ((-7, 3), (-7, 8), (-4, 12), (4, 12), (7, 8), (7, 3), (3, 0), (-3, 0))])
            side(13, *[(16, y, z + x) for x, y in ((-3, 6), (0, 9), (3, 6), (0, 3))])

    group()                                     # the back
    both(8, ((12, 4, -36), (15, 4, -32), (16, 10, -32), (13, 10, -36)), (1, 0, -1))
    both(12, ((13, 10, -36), (16, 10, -32), (13, 17, -31), (11, 16, -35)), (1, 0, -1))
    rear(5, -12, 4, 12, 6)
    rear(9, -13, 6, 13, 10)
    face(12, ((-13, 10, -36), (13, 10, -36), (11, 16, -35), (-11, 16, -35)), (0, 0, -1))
    rear(2, -13, 10, 13, 10)
    rear(2, -6, 11, 6, 14)
    rear(16, -4, 11, 4, 13)
    group()
    both(BRAKE, ((7, 11, -36), (13, 11, -36), (12, 14, -36), (7, 14, -36)), (0, 0, -1))
    both(BRAKE, ((13, 11, -36), (16, 11, -32), (15, 14, -32), (12, 14, -36)), (1, 0, -1))

    group()                                     # the front
    both(8, ((12, 4, 36), (15, 4, 31), (16, 10, 31), (13, 10, 36)), (1, 0, 1))
    nose(5, -12, 4, 12, 6)
    nose(9, -13, 6, 13, 9)
    face(8, ((-13, 9, 36), (13, 9, 36), (10, 13, 35), (-10, 13, 35)), (0, 0, 1))
    both(2, ((6, 9, 36), (13, 9, 36), (11, 13, 35), (6, 13, 35)), (0, 0, 1))
    both(16, ((8, 10, 36), (12, 10, 36), (11, 12, 36), (8, 12, 36)), (0, 0, 1))
    nose(16, -6, 7, 6, 13)
    nose(1, -5, 8, -1, 12)
    nose(1, 1, 8, 5, 12)
    nose(16, 0, 13, 1, 16, 35)              # and the star on it

    group()                                     # the mirrors
    both(13, ((15, 16, 8), (18, 16, 8), (18, 19, 8), (15, 19, 8)), (0, 0, -1))

    for s in (-1, 1):                           # the cabin
        group()

        def side(shade, *p):
            m.side(shade, s, *p)
        side(12, (13, 17, -22), (13, 17, 13), (10, 24, 2), (10, 24, -13))
        side(0, (13, 18, -14), (13, 18, -4), (11, 23, -4), (11, 23, -11))
        side(0, (13, 18, -3), (13, 18, 10), (11, 23, 2), (11, 23, -3))
    group()
    face(12, ((-13, 17, -22), (13, 17, -22), (10, 24, -13), (-10, 24, -13)), (0, 0, -1))
    face(0, ((-11, 18, -21), (11, 18, -21), (8, 23, -14), (-8, 23, -14)), (0, 0, -1))
    face(4, ((-8, 18, -21), (-4, 18, -21), (0, 23, -14), (-3, 23, -14)), (0, 0, -1))
    group()
    face(12, ((-13, 17, 13), (13, 17, 13), (10, 24, 2), (-10, 24, 2)), (0, 0, 1))
    face(0, ((-11, 18, 12), (11, 18, 12), (8, 23, 3), (-8, 23, 3)), (0, 0, 1))
    group()
    face(16, ((-10, 24, -13), (10, 24, -13), (10, 24, 2), (-10, 24, 2)), UP)
    face(10, ((-6, 24, -7), (6, 24, -7), (6, 24, 0), (-6, 24, 0)), UP)
    return m


def saloon(top, side, low):
    """The others' cars: the same with a third of the faces"""
    m = Model()
    m.group()
    m.face(0, ((-17, 0, -36), (17, 0, -36), (17, 0, 36), (-17, 0, 36)), UP)
    m.group()
    m.face(top, ((-13, 16, -35), (13, 16, -35), (13, 16, -20), (-13, 16, -20)), UP)
    m.face(top, ((-13, 16, 12), (13, 16, 12), (12, 13, 34), (-12, 13, 34)), UP)
    for s in (-1, 1):
        m.group()
        m.side(side, s, (15, 4, -35), (15, 4, 34), (12, 13, 34), (13, 16, 12), (13, 16, -35))
        for z in (-22, 22):
            m.side(0, s, (15, 0, z - 5), (15, 0, z + 5), (15, 7, z + 6), (15, 11, z), (15, 7, z - 6))
            m.side(12, s, (15, 3, z), (15, 5, z + 3), (15, 8, z), (15, 5, z - 3))
    m.group()
    m.rear(low, -15, 4, 15, 9, -35)
    m.face(top, ((-15, 9, -35), (15, 9, -35), (13, 16, -35), (-13, 16, -35)), (0, 0, -1))
    m.rear(16, -4, 10, 4, 12, -35)
    m.group()
    m.both(BRAKE, ((7, 10, -35), (14, 10, -35), (13, 14, -35), (7, 14, -35)), (0, 0, -1))
    m.group()
    m.nose(low, -15, 4, 15, 8, 34)
    m.nose(2, -14, 8, 14, 13, 34)
    m.both(16, ((7, 8, 34), (14, 8, 34), (13, 12, 34), (7, 12, 34)), (0, 0, 1))
    for s in (-1, 1):
        m.group()
        m.side(side, s, (13, 16, -23), (13, 16, 14), (10, 24, 2), (10, 24, -13))
        m.side(0, s, (13, 17, -17), (13, 17, 10), (10, 23, 2), (10, 23, -11))
    m.group()
    m.face(top, ((-13, 16, -23), (13, 16, -23), (10, 24, -13), (-10, 24, -13)), (0, 0, -1))
    m.face(0, ((-11, 17, -22), (11, 17, -22), (8, 23, -14), (-8, 23, -14)), (0, 0, -1))
    m.group()
    m.face(top, ((-13, 16, 14), (13, 16, 14), (10, 24, 2), (-10, 24, 2)), (0, 0, 1))
    m.face(0, ((-11, 17, 13), (11, 17, 13), (8, 23, 3), (-8, 23, 3)), (0, 0, 1))
    m.group()
    m.face(top, ((-10, 24, -13), (10, 24, -13), (10, 24, 2), (-10, 24, 2)), UP)
    return m


def van():
    m = Model()
    m.group()
    m.face(0, ((-18, 0, -38), (18, 0, -38), (18, 0, 38), (-18, 0, 38)), UP)
    for s in (-1, 1):
        m.group()
        m.side(12, s, (16, 4, -37), (16, 4, 37), (16, 18, 37), (15, 34, 24), (15, 34, -37))
        m.side(5, s, (16, 4, -37), (16, 4, 37), (16, 9, 37), (16, 9, -37))
        m.side(0, s, (16, 19, 14), (16, 19, 33), (15, 30, 25), (15, 30, 14))
        for z in (-22, 22):
            m.side(0, s, (16, 0, z - 5), (16, 0, z + 5), (16, 7, z + 6), (16, 12, z), (16, 7, z - 6))
    m.group()
    m.rear(13, -16, 4, 16, 34, -37)
    m.rear(5, -16, 4, 16, 8, -37)
    m.rear(0, -13, 19, 13, 30, -37)
    m.rear(13, -1, 8, 1, 34, -37)
    m.rear(16, -5, 10, 5, 13, -37)
    m.group()
    m.both(BRAKE, ((11, 9, -37), (15, 9, -37), (15, 16, -37), (11, 16, -37)), (0, 0, -1))
    m.group()
    m.nose(12, -16, 4, 16, 18, 37)
    m.nose(2, -15, 8, 15, 13, 37)
    m.both(16, ((9, 8, 37), (15, 8, 37), (15, 13, 37), (9, 13, 37)), (0, 0, 1))
    m.group()
    m.face(13, ((-16, 18, 37), (16, 18, 37), (15, 34, 24), (-15, 34, 24)), (0, 1, 1))
    m.face(0, ((-14, 19, 36), (14, 19, 36), (13, 31, 26), (-13, 31, 26)), (0, 1, 1))
    m.group()
    m.face(16, ((-15, 34, -37), (15, 34, -37), (15, 34, 24), (-15, 34, 24)), UP)
    return m


def man(coat, legs, pose):
    """Flat, and always turned to us. Poses 0 and 1 are steps, 2 is down."""
    m = Model()
    m.group()
    B = (0, 0, -1)
    if pose == 2:
        m.rear(0, -15, 0, 14, 8, 0)
        m.rear(legs, -14, 1, -2, 4, 0)
        m.rear(coat, -3, 1, 8, 6, 0)
        m.rear(15, 9, 2, 13, 6, 0)
        return m
    m.rear(0, -5, 11, 5, 28, 0)
    if pose:
        m.rear(0, -3, 0, 3, 12, 0)
        m.rear(legs, -1, 0, 1, 12, 0)
    else:
        m.face(0, ((-7, 0, 0), (7, 0, 0), (3, 12, 0), (-3, 12, 0)), B)
        m.both(legs, ((4, 0, 0), (6, 0, 0), (1, 12, 0)), B)
    m.rear(coat, -4, 12, 4, 22, 0)
    m.rear(15, -2, 23, 2, 27, 0)
    return m


BRAKE = 17                      # a lamp: 3, or 16 with the brakes on
RED = 128                       # for the board, and in ours alone: far away it
                                # would be all of the car


def cameras():
    """How we look at the car: 12 heights, and each from four distances for
    when there is a house behind us. Eye, horizon, distance and the y to add."""
    out = []
    for n in range(12):
        eye, hz = 12 + n, round(38 - 1.8 * n)
        far = 64 * (192 * eye / 16 / (122 - hz) + 0.52)
        for cut in (1, 0.82, 0.65, 0.5):
            d = min(255, round(far * cut))
            out.append((eye, hz, d, round(eye * 4 + (hz - 64) * d / 192)))
    return out


def matrix(b, hz, s=sine()):
    """The car turned by b, 1024 to the turn, for a camera with that horizon"""
    sn, cs = s[b & 1023], s[(b & 1023) + 256]
    return [cs * 3 >> 2, 0, sn * 3 >> 2, sn * (64 - hz) >> 8, 96, -(cs * (64 - hz) >> 8), -sn >> 1, 0, cs >> 1]


# Where traffic is looked at from: the same four, near, middling and far, from
# the street, from over the roofs and from the air
OTHERS = [(eye, 30, d, eye * 4 + (30 - 64) * d // 192) for eye in (12, 23, 60, 250) for d in (80, 130, 255, 700)]


def seen(groups, ours=True):
    """For each group the angles, 256 to the turn, at which any camera sees
    a face of it: first and how many. The program sends nothing else.
    Not rounded to pixels: that turns specks of hidden faces towards us."""
    pts = sorted({p for g in groups for _, t in g for p in t})
    num = {p: i for i, p in enumerate(pts)}
    tris = [[[num[p] for p in t] for _, t in g] for g in groups]
    on = [set() for _ in groups]
    for b in range(0, 1024, 1 if ours else 4):
        for eye, hz, d, up in cameras() if ours else OTHERS:
            m = matrix(b, hz)
            q = []
            for x, y, z in pts:
                r = [(m[i] * x + m[i + 1] * (up - y) + m[i + 2] * z) / 64 for i in (0, 3, 6)]
                q.append((r[0] * 128 / (r[2] + d), r[1] * 128 / (r[2] + d)))
            for n, g in enumerate(tris):
                if b >> 2 not in on[n] and any((q[j][0] - q[i][0]) * (q[k][1] - q[i][1]) > 1 +
                                               (q[j][1] - q[i][1]) * (q[k][0] - q[i][0]) for i, j, k in g):
                    on[n].add(b >> 2)
    out = []
    for s in on:                        # all but the widest gap
        gap = max((next((k for k in range(256) if (a + k) % 256 in s), 256), a) for a in range(256))
        out.append(((gap[1] + gap[0]) % 256, 256 - gap[0]) if gap[0] else (0, 256))
    return out


def blocks(name, m, ours=False):
    """What the program has of a model: the triangles, and two tables of its
    sides, with the lamps out and lit. A side is the first bearing it can be
    seen at, how many more, where its triangles are and how many."""
    data, rows = [], ([], [])
    at = 0
    angles = [(0, 256)] if len(m) == 1 else seen(m, ours)
    for g, (first, many) in zip(m, angles):
        lamp = g[0][0] == BRAKE
        for k in range(2):
            rows[k].append((first, many - 1, at + 10 * len(g) * (lamp and k), len(g)))
        for shade in (3, 16) if lamp else (None,):
            for s, t in g:
                data += [s if shade is None else shade | (RED if ours else 0)] + [c for x, y, z in t for c in (x, -y, z)]
                at += 10
    text = '%s_t:\n' % name + defb(data)
    for k in range(2):
        text += '%s_%d:\n' % (name, k)
        for first, many, a, n in rows[k]:
            text += '\tdefb %d,%d\n\tdefw %s_t+%d\n\tdefb %d\n' % (first, many, name, a, n)
        text += '\tdefb 0,0,0,0,0\n'
    return text


def defb(b):
    return ''.join('\tdefb ' + ','.join('%d' % (x & 255) for x in b[i:i + 16]) + '\n' for i in range(0, len(b), 16))


def models():
    """name, model; in the order of the program's table of kinds"""
    return [('kown', car()), ('kdark', saloon(8, 5, 3)), ('klight', saloon(15, 10, 6)), ('kvan', van()),
            ('kman0', man(12, 6, 0)), ('kman1', man(12, 6, 1)), ('kman2', man(12, 6, 2)),
            ('kman3', man(6, 12, 0)), ('kman4', man(6, 12, 1)), ('kman5', man(6, 12, 2))]


def tangents():
    """For the 64 directions round each of the four: the tangent, 127 = 1, and
    the secant less 1, 128 = 1"""
    out = []
    for i in range(64):
        a = (i - 31.5) * math.pi / 128
        out += [round(127 * math.tan(a)), round(128 * (1 / math.cos(a) - 1))]
    return out


def objects():
    """Eight cars and eight men to start with, 16 bytes each, see traffic.asm"""
    out = []

    def put(x, y, d, kind):
        x, y = round(x * 2048), round(y * 2048)
        out.extend([x & 255, x >> 8, y & 255, y >> 8, d, 0, d * 64, kind, 64 if kind < 8 else 0, 0, 255, 0, 1, 0, 0, 0])

    # east at 1.5 of the street, south at 0.5, west at 0.5, north at 1.5
    for x, y, d, kind in ((9.5, 11.5, 3, 1), (8.5, 5, 1, 2), (12, 8.5, 2, 3), (5, 9.5, 0, 2),
                          (16.5, 12, 1, 1), (13, 1.5, 0, 3), (17.5, 5, 3, 2), (6, 0.5, 2, 1)):
        put(x, y, d, kind)
    # along the houses at 2.5 and 7.5
    for x, y, d, kind in ((10.5, 12, 3, 8), (7.5, 11, 1, 11), (10.5, 5, 1, 11), (7.5, 4, 3, 8),
                          (13, 7.5, 0, 8), (4, 10.5, 2, 11), (12, 10.5, 2, 11), (15.5, 6, 1, 8)):
        put(x, y, d, kind)
    return out


if __name__ == '__main__':
    os.chdir(os.path.dirname(os.path.abspath(__file__)))
    text = {n: blocks(n, m, n == 'kown') for n, m in models()}
    with open('city.inc', 'w', newline='\n') as f:
        f.write('; written by citydata.py, do not edit\n')
        for name, b in (('cmem', memory()), ('sine', sine()), ('cams', sum(map(list, cameras()), []))):
            f.write('%s:\n' % name + defb(b))
        for n, m in models():
            f.write(text[n])
        f.write('tans:\n' + defb(tangents()))
    with open('squares.inc', 'w', newline='\n') as f:
        f.write('; written by citydata.py, do not edit\n')
        sq = [(n - 256) ** 2 // 4 for n in range(512)]
        f.write(defb(sq) + defb([x >> 8 for x in sq]))
    with open('objs.inc', 'w', newline='\n') as f:
        f.write('; written by citydata.py, do not edit\n' + defb(objects()))
