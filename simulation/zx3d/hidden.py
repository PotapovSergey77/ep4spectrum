# hidden.py - how well the town's houses hide what is behind them
#
#   hidden.py [STEP [FIRST [LAST]]]    every STEPth picture of traffic.py's run
#
# Each picture is drawn twice by the models: as the program asks, and with HIDE
# after every single thing, at its exact distance. What is left is a thing seen
# through a house, or cut off without one.
import math, sys
import city, citydata, replay, traffic
import gen as prims

s8, s11 = replay.s8, replay.s11


def split(io):
    at = 0
    while at < len(io):
        end = at + 1
        while end < len(io) and not io[end][0]:
            end += 1
        yield io[at][1], [d for _, d in io[at + 1:end]]
        at = end


def both(io, mem, town):
    """Lists of (depth in cells, pixels through a house, how wide, pixels cut)"""
    cam, fb, things, m, dist, off = None, None, [], None, 0, (0, 0)
    for c, p in split(io):
        if c == 1:
            m = [s8(v) for v in p[:9]]
            if len(p) == 10:
                dist, off = p[9], (0, 0)
        elif c == 5:
            off, dist = prims.place(m, [s11(p[i] | p[i + 1] << 8) for i in (0, 2, 4)])
            things.append([dist, set(), None])
        elif c == 13:
            cam = (p[0] | p[1] << 8, p[2] | p[3] << 8, s8(p[4]), s8(p[5]), p[6], p[7])
        elif c == 14:
            a = p[0] | p[1] << 8
            t = [[None] * 256 for _ in range(128)]
            for _ in range(p[2]):
                v = [s8(x) for x in mem[a + 1:a + 10]]
                q = [prims.project(m, dist, v[i:i + 3], off) for i in (0, 3, 6)]
                if None not in q:
                    for sh in (0, 16):      # whatever it writes, black or white
                        fb = [[2] * 256 for _ in range(128)]
                        prims.tri(fb, q, sh, False)
                        things[-1][1].update((x, y) for y in range(128) for x in range(256) if fb[y][x] != 2)
                a += 10
        elif c == 15:
            for t in things:
                if t[2] is None:
                    t[2] = []
                t[2].append(p[0])
    out = []
    for dist, pix, hides in things:
        if not pix:
            continue
        def cover(h):
            o = city.render(town, *cam, hide=h)
            return {(x, y) for x, y in pix if o[y][x] is not None}
        right = cover(round(dist * 5.375 / 64))
        got = cover(max(hides)) if hides else set()
        thr, cut = right - got, got - right
        out.append((dist / 64, hides, round(dist * 5.375 / 64, 1), len(pix), len(thr), len({x for x, _ in thr}), len(cut), len({x for x, _ in cut})))
    return out


if __name__ == '__main__':
    step, first, last = (list(map(int, sys.argv[1:])) + [20, 0, 100000][len(sys.argv) - 1:])[:3]
    mem = bytearray(65536)
    mem[0x8000:0xC000] = bytes(int(x, 16) for x in open(traffic.W + '/mem.txt'))
    town = citydata.memory()
    n = bad = wide = 0
    for k, fr in list(enumerate(traffic.frames()))[first:last:step]:
        for t in both(fr, mem, town):
            n += 1
            if t[5] > 1 or t[7] > 1:
                bad += 1
                print(k, 'depth %.2f HIDE %s ought %.1f, %d pixels: %d through a house, %d wide; %d cut, %d wide' % t)
    print(n, 'things,', bad, 'wrong by more than a column')
