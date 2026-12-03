# zx48_card.py - draws zx48_card.svg: the ZX3D card on a 48K's edge connector
#
#   python zx48_card.py
import os
os.chdir(os.path.dirname(os.path.abspath(__file__)))
W, H = 1500, 1490
o = []
INK, DIM = '#1b2430', '#5c6b7a'
C = {'in': '#1769aa', 'out': '#c0392b', 'bi': '#7b3fa0', 'pwr': '#2e7d32', 'ctl': '#b26a00'}


def t(x, y, s, size=15, anchor='start', fill=INK, w='400', mono=False):
    f = "Consolas,'DejaVu Sans Mono',monospace" if mono else "'Segoe UI',Arial,sans-serif"
    s = s.replace('&', '&amp;').replace('<', '&lt;')
    o.append(f'<text x="{x}" y="{y}" font-size="{size}" font-family="{f}" text-anchor="{anchor}" fill="{fill}" font-weight="{w}">{s}</text>')


def box(x, y, w, h, fill='#fff', stroke=INK, sw=2, r=6):
    o.append(f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="{r}" fill="{fill}" stroke="{stroke}" stroke-width="{sw}"/>')


def line(x1, y, x2, kind, both=False, back=False, sw=2.5, dash=''):
    m = f'marker-end="url(#a{kind})"'
    s = f'marker-start="url(#b{kind})"'
    a = f'{m} {s}' if both else (s if back else m)
    o.append(f'<line x1="{x1}" y1="{y}" x2="{x2}" y2="{y}" stroke="{C[kind]}" stroke-width="{sw}" {a} {dash}/>')


def path(d, kind, arrow=True):
    m = f'marker-end="url(#a{kind})"' if arrow else ''
    o.append(f'<path d="{d}" fill="none" stroke="{C[kind]}" stroke-width="2" stroke-dasharray="6 4" {m}/>')


o.append(f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {W} {H}" width="{W}" height="{H}"><defs>')
for k, c in C.items():
    o.append(f'<marker id="a{k}" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="5" markerHeight="5" orient="auto"><path d="M0 0L10 5L0 10z" fill="{c}"/></marker>')
    o.append(f'<marker id="b{k}" viewBox="0 0 10 10" refX="1" refY="5" markerWidth="5" markerHeight="5" orient="auto"><path d="M10 0L0 5L10 10z" fill="{c}"/></marker>')
o.append(f'</defs><rect width="{W}" height="{H}" fill="#f7f8fa"/>')

t(40, 46, 'ZX3D: подключение к краевому разъёму ZX Spectrum 48K', 27, w='600')
t(40, 74, 'Номер у сигнала — контакт разъёма. A — верхняя сторона платы (детали), B — нижняя. Контакта 5 нет, там ключ.', 15, fill=DIM)
x = 40
for k, s in (('in', 'вход: Спектрум → ПЛИС'), ('out', 'выход: ПЛИС → Спектрум'), ('bi', 'в обе стороны'),
             ('ctl', 'управление буферами'), ('pwr', 'питание')):
    line(x, 98, x + 40, k, both=(k == 'bi'))
    t(x + 50, 103, s, 14)
    x += 270 if k != 'bi' else 215

SX, SW = 40, 400        # connector
BX, BW = 640, 260       # buffers
FX, FW = 1160, 300      # FPGA
TOP, BOT = 150, 1040
box(SX, TOP, SW, BOT - TOP, '#fff7e6')
t(SX + SW / 2, TOP + 28, 'Краевой разъём 48K, 5 В', 18, 'middle', w='600')
box(FX, TOP, FW, BOT - TOP, '#e9f2fb')
t(FX + FW / 2, TOP + 28, 'ПЛИС, банки 3.3 В', 18, 'middle', w='600')
t(BX + BW / 2, TOP + 28, 'Буферы, питание 3.3 В', 18, 'middle', w='600')

PIN = {'D0': '6A', 'D1': '7A', 'D2': '8A', 'D3': '11A', 'D4': '12A', 'D5': '10A', 'D6': '9A', 'D7': '3A',
       'A0': '9B', 'A1': '10B', 'A2': '11B', 'A3': '12B', 'A4': '24B', 'A5': '23B', 'A6': '22B', 'A7': '21B',
       'A8': '26A', 'A9': '27B', 'A10': '27A', 'A11': '28B', 'A12': '2B', 'A13': '2A', 'A14': '1B', 'A15': '1A'}


def pins(y, names):
    for r in (0, 1):
        for i, n in enumerate(names[r * 4:r * 4 + 4]):
            px = SX + 18 + i * 95
            t(px, y + r * 25, n, 15, w='600', mono=True)
            t(px + 36, y + r * 25, PIN[n], 14, fill=DIM, mono=True)


def buf(y, h, ref, part, lines):
    box(BX, y, BW, h)
    t(BX + 14, y + 25, ref, 17, w='600')
    t(BX + BW - 14, y + 25, part, 16, 'end', mono=True)
    for i, s in enumerate(lines):
        t(BX + 14, y + 50 + i * 22, s, 14, mono=True, fill=DIM)


# U1 data
y = 200
buf(y, 122, 'U1', '74LVC245A', ['сторона A: Спектрум', 'DIR = D_OUT_n', '/OE = GND'])
pins(y + 50, ['D%d' % i for i in range(8)])
line(SX + SW + 4, y + 52, BX - 4, 'bi', both=True)
line(BX + BW + 4, y + 52, FX - 4, 'bi', both=True)
t(FX + 14, y + 57, 'D[7:0]', 16, w='600', mono=True)
line(BX + BW + 4, y + 96, FX - 4, 'ctl', back=True)
t(FX + 14, y + 101, 'D_OUT_n', 16, w='600', mono=True)
t(FX + FW - 14, y + 101, '0 = на шину', 13, 'end', DIM)

# U2 low address
y = 346
buf(y, 122, 'U2', '74LVC245A', ['сторона A: Спектрум', 'DIR = OWN_n', '/OE = GND'])
pins(y + 50, ['A%d' % i for i in range(8)])
line(SX + SW + 4, y + 52, BX - 4, 'bi', both=True)
line(BX + BW + 4, y + 52, FX - 4, 'bi', both=True)
t(FX + 14, y + 57, 'A[7:0]', 16, w='600', mono=True)
# U3 high address
y = 492
buf(y, 122, 'U3', '74LVC245A', ['сторона A: Спектрум', 'DIR = GND', '/OE = OWN_n'])
pins(y + 50, ['A%d' % i for i in range(8, 16)])
line(SX + SW + 4, y + 52, BX - 4, 'out', back=True)
line(BX + BW + 4, y + 52, FX - 4, 'out', back=True)
t(FX + 14, y + 57, 'A[15:8]', 16, w='600', mono=True)
# U4 strobes out
y = 638
buf(y, 146, 'U4', '74LVC125A', ['четыре /OE = OWN_n', 'вход /RD   = 3.3 В', 'вход /IORQ = 3.3 В'])
for i, (n, p) in enumerate((('/MREQ', '16A'), ('/WR', '19A'), ('/RD', '18A'), ('/IORQ', '17A'))):
    yy = y + 26 + i * 32
    t(SX + SW - 160, yy + 5, n, 15, w='600', mono=True)
    t(SX + SW - 60, yy + 5, p, 14, fill=DIM, mono=True)
    line(SX + SW + 4, yy, BX - 4, 'out', back=True)
    if i < 2:
        line(BX + BW + 4, yy, FX - 4, 'out', back=True)
        t(FX + 14, yy + 5, ('MREQ_n', 'WR_OUT_n')[i], 16, w='600', mono=True)
t(SX + 18, y + 52, 'строб записи при DMA', 13, fill=DIM)
t(SX + 18, y + 116, 'держим в 1 при DMA', 13, fill=DIM)
# OWN_n fan-out
yo = y + 116
o.append(f'<circle cx="{BX+BW+70}" cy="{yo}" r="4" fill="{C["ctl"]}"/>')
line(BX + BW + 4, yo, FX - 4, 'ctl', back=True)
t(FX + 14, yo + 5, 'OWN_n', 16, w='600', mono=True)
t(FX + FW - 14, yo + 5, '0 = шина наша', 13, 'end', DIM)
for yy in (346 + 96, 492 + 96):
    path(f'M{BX+BW+70} {yy} H{BX+BW+5}', 'ctl')
path(f'M{BX+BW+70} {yo} V{346+96}', 'ctl', arrow=False)
t(BX + BW + 80, 520 + 60, 'OWN_n → U2, U3, U4', 13, fill=C['ctl'])
# U5 inputs
y = 808
buf(y, 146, 'U5', '74LVC245A', ['сторона A: Спектрум', 'DIR = 3.3 В', '/OE = GND'])
S = [('/IORQ', '17A'), ('/RD', '18A'), ('/WR', '19A'), ('/M1', '24A'),
     ('/INT', '13A'), ('/BUSACK', '26B'), ('CK', '8B'), ('/RESET', '20B')]
for i, (n, p) in enumerate(S):
    px, py = SX + 18 + (i % 2) * 195, y + 32 + (i // 2) * 30
    t(px, py, n, 15, w='600', mono=True)
    t(px + 90, py, p, 14, fill=DIM, mono=True)
line(SX + SW + 4, y + 72, BX - 4, 'in')
t((SX + SW + BX) / 2, y + 62, '8 линий', 13, 'middle', DIM)
line(BX + BW + 4, y + 72, FX - 4, 'in')
for i, n in enumerate(('IORQ_n  RD_n  WR_n  M1_n', 'INT_n  BUSACK_n', 'ZCLK  RESET_n')):
    t(FX + 14, y + 52 + i * 25, n, 15, w='600', mono=True)
# U6
y = 974
box(BX, y, BW, 50)
t(BX + 14, y + 31, 'U6', 17, w='600')
t(BX + BW - 14, y + 31, '74LVC1G07', 16, 'end', mono=True)
t(SX + SW - 160, y + 31, '/BUSRQ', 15, w='600', mono=True)
t(SX + SW - 60, y + 31, '19B', 14, fill=DIM, mono=True)
line(SX + SW + 4, y + 26, BX - 4, 'out', back=True)
line(BX + BW + 4, y + 26, FX - 4, 'out', back=True)
t((SX + SW + BX) / 2, y + 16, 'открытый сток', 13, 'middle', DIM)
t(FX + 14, y + 31, 'BUSRQ_n', 16, w='600', mono=True)

# bottom panels
PY, PH = 1070, 380
box(40, PY, 460, PH)
t(60, PY + 32, 'Питание', 18, w='600')
L = [('GND', '6B, 7B, 14B', 'все три соединить с общим'), ('+9 В', '4B', 'на импульсный преобразователь'),
     ]
t(60, PY + 64, 'GND', 15, w='600', mono=True); t(130, PY + 64, '6B 7B 14B', 14, fill=DIM, mono=True)
t(240, PY + 64, 'соединить все три', 14)
t(60, PY + 90, '+9 В', 15, w='600', mono=True); t(130, PY + 90, '4B', 14, fill=DIM, mono=True)
t(240, PY + 90, 'на DC-DC со входом до 20 В', 14)
for i, (bx, w, s1, s2) in enumerate(((60, 90, '+9 В', '4B'), (195, 110, 'DC-DC', '→ 5 В, 1 А'), (350, 130, 'плата ПЛИС', '→ 3.3 В'))):
    box(bx, PY + 115, w, 58, '#edf7ee', C['pwr'])
    t(bx + w / 2, PY + 140, s1, 15, 'middle', w='600')
    t(bx + w / 2, PY + 161, s2, 13, 'middle', DIM)
line(154, PY + 144, 191, 'pwr'); line(309, PY + 144, 346, 'pwr')
for i, s in enumerate(('U1–U6 питаются от 3.3 В, у каждой 100 нФ рядом', 'с выводом питания и 10 мкФ на всю группу.',
                       'Для первых опытов вместо DC-DC возьмите', 'отдельный блок 5 В: линия 4B не подключена,',
                       'земли соединены.', '', '+5 В (3B) с разъёма не брать: стабилизатор', 'компьютера и так нагружен.')):
    t(60, PY + 204 + i * 21, s, 14)

box(520, PY, 460, PH)
t(540, PY + 32, 'Подтяжки', 18, w='600')
R = [('OWN_n', '10 кОм → 3.3 В'), ('D_OUT_n', '10 кОм → 3.3 В'), ('BUSRQ_n', '10 кОм → 3.3 В, вход U6'),
     ('/BUSRQ', '4.7 кОм → +5 В (3B)'), ('/MREQ /WR', '10 кОм → +5 В (3B)'), ('/RD /IORQ', '10 кОм → +5 В (3B)')]
for i, (a, b) in enumerate(R):
    t(540, PY + 64 + i * 25, a, 15, w='600', mono=True)
    t(670, PY + 64 + i * 25, b, 14)
for i, s in enumerate(('Первые три держат карту отключённой от шины,', 'пока ПЛИС не загрузила прошивку.',
                       'Остальные держат линии в 1, пока шина', 'переходит от процессора к карте и обратно.',
                       'Их ток — единственное, что берётся с 3B.')):
    t(540, PY + 232 + i * 21, s, 14)

box(1000, PY, 460, PH, '#fdf0ee', C['out'])
t(1020, PY + 32, 'Не подключать', 18, w='600')
N = [('-5 В', '20A'), ('+12 В', '22A'), ('12 В ~', '23A'), ('/ROMCS', '25B'), ('/IORQGE', '13B'), ('/WAIT', '21A'), ('/NMI', '14A'),
     ('/HALT', '15A'), ('/RFSH', '25A'), ('VIDEO Y V U', '15B–18B')]
for i, (a, b) in enumerate(N):
    px, py = 1020 + (i % 2) * 210, PY + 64 + (i // 2) * 25
    t(px, py, a, 15, w='600', mono=True)
    t(px + 125 if i % 2 else px + 90, py, b, 14, fill=DIM, mono=True)
for i, s in enumerate(('-5, +12 и 12 В ~ сожгут буферы при замыкании:', 'эти контакты на ответной части лучше удалить.',
                       'На соседних 3B и 4B — +5 и +9 В.', '', 'Нумерация: если смотреть на компьютер сзади,',
                       'контакт 1 справа. Ключ (5) ближе к нему.', 'До первого включения прозвоните 6B, 7B, 14B', 'на землю, а 3B и 4B проверьте вольтметром.')):
    t(1020, PY + 206 + i * 21, s, 14)
o.append('</svg>')
open('zx48_card.svg', 'w', encoding='utf-8', newline='\n').write('\n'.join(o))
