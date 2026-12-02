# mazedata.py - the map, the textures and the sine table for maze.asm
#
#   python mazedata.py      writes maze.inc
#
# The board's wall memory is 1024 bytes: 32x32 cells of four bits, then
# four textures of 16x16 texels of four bits. A cell is 0 when empty and
# 8 + texture when solid. The left neighbour is the low half of a byte,
# the upper texel likewise; textures are stored by column.
import math, os, random

# # brick   S stone   D door   B banner on stone   @ the start, facing east
MAP = """
################################
#......#.......S.......S.......#
#......#.......S.......S.......#
#......D.......D.......D.......#
#......#.......S.......S...##..#
#......#...S...S.......S...##..#
###D####.......SSSSDSSSS.......#
#......#.......S.......S.......#
#......#.......S.......S.......#
#.@....####D####.......SSSSDSSSS
#..............#..S.S..S.......S
#..............#.......S.......S
#...B......B...D.......D...B...S
#..............#.......S.......S
#..............#..S.S..S.......S
#...B......B...#.......S.......S
#..............#.......SSSDSSSSS
#..............SSSSDSSSS.......#
####D###########.......#.......#
S......S.......#.......#.#.#.#.#
S......S.......#..#.#..#.......#
S..BB..D.......D.......D.......#
S..BB..S.......#..#.#..#.#.#.#.#
S......S...S...#.......#.......#
S......S.......#.......#.......#
SSSDSSSS.......####D####.......#
S......S.......S.......####D####
S......SSSSDSSSS.......S.......S
S......................S..B.B..S
S..S.S.S.S.S...........D.......S
S......................S..B.B..S
SSSSSSSSSSSSSSSSSSSSSSSSSSSSSSSS
""".split()

CELL = {'.': 0, '@': 0, '#': 8, 'S': 9, 'D': 10, 'B': 11}
START = [(r.index('@'), y) for y, r in enumerate(MAP) if '@' in r][0]


def textures():
    """Four textures as t[n][v][u], 0 black to 15 white."""
    rnd = random.Random(1)
    brick = [[0] * 16 for _ in range(16)]
    stone = [[0] * 16 for _ in range(16)]
    door = [[0] * 16 for _ in range(16)]
    ban = [[0] * 16 for _ in range(16)]
    tone = {}
    for v in range(16):
        for u in range(16):
            # bricks 8x4 with a dark joint
            row = v // 4
            bu = (u + 4 * (row & 1)) % 16
            t = tone.setdefault((row, bu // 8), rnd.randint(10, 13))
            brick[v][u] = 2 if v % 4 == 3 or bu % 8 == 7 else t
            # blocks 8x8, light above and to the left, dark below
            row = v // 8
            bu = (u + 4 * (row & 1)) % 16
            e = v % 8
            stone[v][u] = 1 if e == 7 or bu % 8 == 7 else \
                15 if e == 0 or bu % 8 == 0 else 8
            # boards, two crossbars and a handle
            door[v][u] = 0 if u in (0, 15) or v == 0 else \
                14 if v in (3, 4, 12, 13) else 3 if u % 4 == 3 else 8
            # a banner with a diamond
            d = abs(2 * u - 15) + abs(2 * v - 15)
            ban[v][u] = stone[v][u] if not (2 <= u <= 13 and 1 <= v <= 14) \
                else 0 if u in (2, 13) or v in (1, 14) \
                else 15 if d <= 4 else 0 if d <= 8 else 15 if d <= 12 else 6
    for v in (7, 8):
        door[v][12] = 15
        door[v][13] = 0
    return [brick, stone, door, ban]


def memory():
    m = bytearray(1024)
    for y in range(32):
        for x in range(32):
            m[y * 16 + x // 2] |= CELL[MAP[y][x]] << 4 * (x & 1)
    for n, t in enumerate(textures()):
        for u in range(16):
            for v in range(16):
                m[512 + n * 128 + u * 8 + v // 2] |= t[v][u] << 4 * (v & 1)
    return m


def sine():
    return [round(127 * math.sin(i * math.pi / 128)) for i in range(256)]


if __name__ == '__main__':
    assert len(MAP) == 32 and all(len(r) == 32 for r in MAP)
    os.chdir(os.path.dirname(os.path.abspath(__file__)))

    def db(name, b):
        f.write('%s:\n' % name)
        for i in range(0, len(b), 16):
            f.write('\tdefb ' + ','.join('%d' % (x & 255) for x in b[i:i + 16]) + '\n')

    with open('maze.inc', 'w', newline='\n') as f:
        f.write('; written by mazedata.py, do not edit\n')
        f.write('STARTX\tequ %d\nSTARTY\tequ %d\n' % START)
        m = memory()
        db('wmem', m)
        db('sine', sine())
