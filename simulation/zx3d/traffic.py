# traffic.py - the town's cars and people for thousands of pictures
#
#   traffic.py run SEED [PICTURES [TICKS]]     SEED from 100 on also flies
#   traffic.py look OUT.png PICTURE...         some of that run's, by the models
#
# city.asm's own routines run on z80.c, a small Z80 without contention whose
# T-states are T80se's, and the cars must stay on the road, out of each other
# and on the move while we are. ModelSim needs minutes for what takes a second here.
import os, random, re, subprocess, sys
S = os.path.dirname(os.path.abspath(__file__)).replace('\\', '/')
R = S + '/../..'
W = S + '/work_traffic'
sys.dont_write_bytecode = True
sys.path[:0] = [R + '/testapp/zx3d', S]


def run(seed=6, n=300, step=1):
    s = open(R + '/testapp/zx3d/city.asm').read()
    i = s.index("        call paging")
    j = s.index("hwwait: in a")
    s = s[:i] + '''        di
        ld hl,$c000
        ld (ptr),hl
        ld hl,%d
        push hl
        call move
mvl:    ld hl,(ptr)
        ld a,(hl)
        ld (held),a
        inc hl
        ld a,(hl)
        ld (held2),a
        inc hl
        ld (ptr),hl
        ld a,1
        ld (simmark),a
        ld a,C_CITY
        out (P_CMD),a
        ld hl,posx
        ld bc,8*256+P_DATA
        otir
        call scene
        ld a,2
        ld (simmark),a
        call traffic
        ld a,3
        ld (simmark),a
        call move
        ld a,4
        ld (simmark),a
        call draw
        xor a
        ld (simmark),a
        ld hl,(ticks)
        ld de,%d
        add hl,de
        ld (ticks),hl
        pop hl
        dec hl
        push hl
        ld a,h
        or l
        jp nz,mvl
        ld a,1
        ld (simdone),a
        jr $
ptr:    dw 0
''' % (n, step) + s[j:]
    os.makedirs(W, exist_ok=True)
    os.chdir(W)
    open('mv.asm', 'w').write(s)
    for f in ('city.inc', 'objs.inc', 'squares.inc', 'traffic.asm', 'scene.asm', 'stuck.asm'):
        open(f, 'w').write(open(R + '/testapp/zx3d/' + f).read())
    subprocess.check_call([R + '/tools/pasmo.exe', '--equ', 'SIM=1', '--bin', 'mv.asm', 'sim.bin', 'sim.sym'])
    sym = dict(re.findall(r'(?m)^(\w+)\s+EQU\s+0([0-9A-F]{4})H', open('sim.sym').read()))
    m = bytearray(65536)
    b = open('sim.bin', 'rb').read()
    m[0:3] = bytes([0xC3, 0, 0x80])
    m[0x8000:0x8000 + len(b)] = b
    r = random.Random(seed)
    k = [(1, 0)] * 60
    while len(k) < n:
        k += [(r.choice([1, 1, 5, 9, 1, 9, 5, 2, 0]) | r.choice([0, 0, 0, 64, 128]), r.choice([0, 0, 0, 0, 1]))] * r.randint(8, 35)
    if seed >= 100:             # flying too
        for a in range(n // 3, n):
            k[a] = (k[a][0], 0)
        k[n // 3] = (1, 2)
    for a, (x, y) in enumerate(k[:n]):
        m[0xC000 + 2 * a & 0xFFFF:(0xC000 + 2 * a & 0xFFFF) + 2] = bytes((x, y))
    open('mem.bin', 'wb').write(m)
    subprocess.check_call(['gcc', '-O2', '-o', 'z80.exe', S + '/z80.c'])
    print(subprocess.run([W + '/z80.exe'] + [str(int(sym[a], 16)) for a in ('simmark', 'simdone', 'objs', 'carpos', 'head', 'speed', 'acc', 'nsee')],
                         stdout=subprocess.PIPE, text=True).stdout.strip())
    check()


def check():
    import citydata as c
    g = c.town()
    rows = [list(map(int, l.split())) for l in open(W + '/st.txt')]
    tm = list(zip(*[r[1:5] for r in rows]))
    print('T: ' + '; '.join('%s mean %d worst %d' % (n, sum(t) / len(t), max(t)) for n, t in zip(('scene', 'traffic', 'move', 'draw'), tm)))
    off = walk = near = 0
    still = [0] * 16; longest = [0] * 16
    for r in rows:
        ob = [r[14 + 16 * k:30 + 16 * k] for k in range(16)]
        P = []
        for k, o in enumerate(ob):
            x, y = (o[0] + 256 * o[1]) / 2048, (o[2] + 256 * o[3]) / 2048
            cell = g[int(y) & 31][int(x) & 31]
            if k < 8:
                P.append((x, y, o))
                still[k] = still[k] + (r[11] != 0) if o[8] == 0 else 0; longest[k] = max(longest[k], still[k])
                if not (x % 8 < 2 or y % 8 < 2) or cell & 15:
                    off += 1
                    if off < 6:
                        print('car off the road', r[0], k, x, y, o)
            else:
                ok = min(abs(x % 8 - 2.5), abs(x % 8 - 7.5)) < .02 or min(abs(y % 8 - 2.5), abs(y % 8 - 7.5)) < .02
                if not ok or cell & 15:
                    walk += 1
                    if walk < 6:
                        print('man off the pavement', r[0], k, x, y, o)
        for i in range(8):
            for j in range(i):
                dx, dy = ((P[i][q] - P[j][q] + 8) % 16 - 8 for q in (0, 1))
                if max(abs(dx), abs(dy)) < .9 and min(abs(dx), abs(dy)) < .4:
                    near += 1
                    if near < 6:
                        print('two in one place', r[0], i, j, P[i], P[j])
    see = [r[13] for r in rows]
    print('cars off', off, 'men off', walk, 'on top of each other', near, 'longest stop while we drive', longest[:8],
          'seen mean %.1f most %d' % (sum(see) / len(see), max(see)), 'accidents', rows[-1][12])
    bad = off or walk or near or max(longest[:8]) > 1000
    print('traffic:', 'FAIL' if bad else 'PASS')
    sys.exit(bool(bad))


def frames():
    out = []
    for l in open(W + '/io.txt'):
        p, d = l.split()
        p, d = int(p), int(d, 16)
        if p and d == 13:
            out.append([])
        if out:
            out[-1].append((p, d))
    return out


def look(name, which):
    import replay
    from PIL import Image
    m = bytearray(65536)
    m[0x8000:0xC000] = bytes(int(x, 16) for x in open(W + '/mem.txt'))
    fr = frames()
    im = Image.new('RGB', (2 * 520, (len(which) + 1) // 2 * 264), (90, 90, 90))
    for n, k in enumerate(which):
        fb, log, at = replay.replay(fr[k], m)
        print(k, log)
        im.paste(replay.paint(fb, at), (n % 2 * 520 + 4, n // 2 * 264 + 4))
    im.save(name)


if __name__ == '__main__':
    if sys.argv[1] == 'run':
        run(*map(int, sys.argv[2:]))
    elif sys.argv[1] == 'check':
        check()
    else:
        out = os.path.abspath(sys.argv[2])
        look(out, list(map(int, sys.argv[3:])))
