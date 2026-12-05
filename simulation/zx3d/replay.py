# replay.py - what the board ought to have drawn, from what it was told
#
# city.asm's commands for one picture, as (port bit 3, byte), go through the
# models in gen.py and city.py. LIST reads mem, 64K of it.
import city, citydata
import gen as prims

s8 = lambda v: v - 256 if v > 127 else v
s11 = lambda v: (v & 0x7FF) - ((v & 0x400) << 1)


def replay(io, mem):
    """The picture, a line about each thing in it and the strips' colours"""
    town = citydata.memory()
    fb, log, at = None, [], 0
    cam = m = None
    dist, off = 0, (0, 0)
    ink, cells = 0, [0] * 4096
    while at < len(io):
        port, c = io[at]
        assert port, 'a byte of nothing at %d' % at
        end = at + 1
        while end < len(io) and not io[end][0]:
            end += 1
        p = [d for _, d in io[at + 1:end]]
        at = end
        if c == 1:
            assert len(p) in (9, 10), p
            m = [s8(v) for v in p[:9]]
            if len(p) == 10:
                dist, off = p[9], (0, 0)
        elif c == 2:
            ink = p[0] >> 5
        elif c == 5:
            assert len(p) == 6 and not dist, (p, dist)
            off, dist = prims.place(m, [s11(p[i] | p[i + 1] << 8) for i in (0, 2, 4)])
            log.append([dist, off, 0, 0])
        elif c == 13:
            cam = (p[0] | p[1] << 8, p[2] | p[3] << 8, s8(p[4]), s8(p[5]), p[6], p[7])
            fb = city.dither(city.render(town, *cam))
            city.colour(cells, city.render.mat)
        elif c == 14:
            a = p[0] | p[1] << 8
            for _ in range(p[2]):
                v = [s8(x) for x in mem[a + 1:a + 10]]
                q = [prims.project(m, dist, v[i:i + 3], off) for i in (0, 3, 6)]
                if None in q:
                    log[-1][3] += 1
                else:
                    prims.tri(fb, q, mem[a], False, cells, ink)
                a += 10
            log[-1][2] += p[2]
        elif c == 15:
            city.cover(fb, city.render(town, *cam, hide=p[0]))
            city.colour(cells, city.render.mat)
            log.append('HIDE %d' % p[0])
        else:
            assert c in (3, 6, 7), 'command %d' % c
    return fb, log, cells


# Mixed: two attributes in turn, bright and ink
CARS = {1: (0x02, 0x41), 3: (0x05, 0x43), 4: (0x07, 0x44), 5: (0x04, 0x05), 6: (0x06, 0x44)}
TOWN = {2: (0x04, 0x42), 3: (0x04, 0x43), 5: (0x05, 0x07), 6: (0x06, 0x07)}


def shown(s, turn, mix=14, alt=0):
    """The attribute BEAM gives a strip, in two turns. mix is its byte's bits 3-1"""
    c, t = s >> 4 & 7, s & 7
    whole = c and s & 0x88 == 0x88
    cc = CARS[c][turn if whole else alt] if mix & 8 and c in CARS else 0x40 | c
    if t == 1:
        tc = 0x47 if turn and mix & 4 else 0x45
    elif mix & 4 and t in TOWN:
        tc = TOWN[t][turn]
    else:
        tc = t if mix & 2 else 0x40 | t
    if whole or c and s & 0x88 and mix & 8 and not turn:
        return cc
    return tc


def paint(fb, at, mix=14):
    """As the Spectrum shows it, 512 wide, the two turns added up"""
    from PIL import Image
    im = Image.new('RGB', (256, 128))

    def level(c, b):
        return (c >> b & 1) * (1 if c & 0x40 else 0.62)
    col = [tuple(round(255 * (sum(level(shown(s, t, mix, a), b) for t in (0, 1) for a in (0, 1)) / 4) ** (1 / 2.2)) for b in (1, 2, 0)) for s in at]
    im.putdata([col[y * 32 + (x >> 3)] if fb[y][x] else (0, 0, 0) for y in range(128) for x in range(256)])
    return im.resize((512, 256), 0)
