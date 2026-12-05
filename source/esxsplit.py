# esxsplit.py - esxmmc.hex as the four memories of rom_esxdos.v
#
#   python esxsplit.py      in this directory, after the image has changed
img = bytearray(8192)
for l in open('esxmmc.hex'):
    b = bytes.fromhex(l.strip()[1:])
    assert not sum(b) & 255
    if b[3] == 0:
        a = b[1] << 8 | b[2]
        assert a + b[0] <= 8192
        img[a:a + b[0]] = b[4:4 + b[0]]
for name, low, width in ('town', 0, 3), ('sky', 3, 1), ('ink', 4, 3), ('wide', 7, 1):
    with open('esxmmc_%s.mif' % name, 'w', newline='\n') as f:
        f.write('WIDTH=%d;\nDEPTH=8192;\nADDRESS_RADIX=HEX;\nDATA_RADIX=HEX;\nCONTENT BEGIN\n' % width)
        for a in range(0, 8192, 16):
            f.write('%04X: %s;\n' % (a, ' '.join('%X' % (v >> low & (1 << width) - 1) for v in img[a:a + 16])))
        f.write('END;\n')
open('../rom/esxmmc.rom', 'rb').read()[:8192] == img or print('not the same as rom/esxmmc.rom')
