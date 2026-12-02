; maze.asm - walk about a maze drawn by the ZX3D accelerator
;
; Copyright (c) 2026 Sergey Potapov (potapov.sergey.77@gmail.com)
;
; Runs on a 48K or a 128K with a board of version 3 or later. The board
; holds the map and the textures; a frame costs the Z80 six bytes for where
; it stands and six more to have the picture copied up at the interrupt.
; Everything else here is the game's own business: keys, walls that do not
; let you through, doors, the map in the corner.
;
;   Q A or 7 6   forward, back       O P or 5 8   turn
;   Z X          step aside          SPACE        open or shut a door
;
; Build:  python mazedata.py
;         pasmo --tapbas maze.asm maze.tap

P_DATA  equ $67
P_CMD   equ $6f

C_IDENT equ 0
C_CLEAR equ 3
C_CYC   equ 6
C_BLIT  equ 7
C_WMEM  equ 12
C_WALLS equ 13

IMTAB   equ $b100
IMJP    equ $b2b2

MARGIN  equ 64                  ; nearest to a wall, 256 = one cell

        org $8000

start:  di
        ld sp,$bffe
        ld hl,IMTAB             ; own interrupt: only counts frames
        ld de,IMTAB+1
        ld bc,256
        ld (hl),IMJP/256
        ldir
        ld a,$c3
        ld (IMJP),a
        ld hl,isr
        ld (IMJP+1),hl
        ld a,IMTAB/256
        ld i,a
        im 2
        ei
        call screen
        call probe
        jr nc,ready
        ld de,$4000
        call print
stop:   halt
        jr stop

ready:  ld a,C_WMEM             ; the map and the textures
        out (P_CMD),a
        xor a
        out (P_DATA),a
        out (P_DATA),a
        ld hl,wmem
        ld bc,P_DATA            ; 256 bytes a pass
        ld a,4
rdy1:   otir
        dec a
        jr nz,rdy1
        call drawmap
        call aim
        call marker
        ld hl,(ticks)
        ld (lasttk),hl

;---------------------------------------------------------------------
; A frame. The copy starts at the interrupt and keeps ahead of the beam,
; so the rest of the frame is for moving and for the next picture.
;---------------------------------------------------------------------
frame:  call hwwait
        call marker             ; off
        call keys
        call move
        call marker             ; on again, where we are now
        ld a,C_CLEAR            ; only to zero the board's clock
        out (P_CMD),a
        call hwwait
        ld a,C_WALLS
        out (P_CMD),a
        ld hl,posx
        ld bc,6*256+P_DATA
        otir
        call hud
        call hwwait
        ld a,C_CYC
        out (P_CMD),a
        in a,(P_DATA)
        ld (clocks),a
        in a,(P_DATA)
        ld (clocks+1),a
        in a,(P_DATA)
        ld (clocks+2),a
        ld a,C_BLIT
        out (P_CMD),a
        ld hl,blitall
        ld bc,6*256+P_DATA
        otir
        ld hl,frames
        inc (hl)
        if defined SIM
        ld a,(hl)
        cp 4
        jr nz,frame
        call hwwait
        ld hl,posx              ; for the bench: what is on the screen
        ld de,$5afa
        ld bc,6
        ldir
        ld a,1
        ld (simdone),a
        endif
        jr frame

hwwait: in a,(P_CMD)
        rla
        jr c,hwwait
        ret

isr:    push hl
        ld hl,(ticks)
        inc hl
        ld (ticks),hl
        pop hl
        ei
        ret

;---------------------------------------------------------------------
; Is it there, and new enough?  Carry set if not, HL = what to say.
;---------------------------------------------------------------------
probe:  ld a,C_IDENT
        out (P_CMD),a
        ld hl,ident
        ld b,3
prb1:   in a,(P_DATA)
        cp (hl)
        ld de,t_none
        jr nz,prb2
        inc hl
        djnz prb1
        in a,(P_DATA)
        cp 3                    ; carry: older
        ld de,t_old
        jr c,prb2
        ret
prb2:   ex de,hl
        scf
        ret

;---------------------------------------------------------------------
; Keys: bit 0 forward, 1 back, 2 left, 3 right, 4 and 5 aside, 6 SPACE
;---------------------------------------------------------------------
keys:
        if defined SIM
        ld a,(frames)           ; SPACE, then forward and to the right
        or a
        ld e,$40
        jr z,key1
        ld e,9
key1:
        else
        ld hl,keytab
        ld e,0
key1:   ld a,(hl)
        or a
        jr z,key3
        inc hl
        in a,($fe)
        and (hl)                ; a pressed key reads 0
        inc hl
        jr nz,key2
        ld a,e
        or (hl)
        ld e,a
key2:   inc hl
        jr key1
key3:
        endif
        ld a,e
        ld (held),a
        ret

keytab: db $fb,$01,$01          ; Q
        db $ef,$08,$01          ; 7
        db $fd,$01,$02          ; A
        db $ef,$10,$02          ; 6
        db $df,$02,$04          ; O
        db $f7,$10,$04          ; 5
        db $df,$01,$08          ; P
        db $ef,$04,$08          ; 8
        db $fe,$02,$10          ; Z
        db $fe,$04,$20          ; X
        db $7f,$01,$40          ; SPACE
        db 0

;---------------------------------------------------------------------
; Turn, walk, open doors
;---------------------------------------------------------------------
move:   ld a,(held)
        ld c,a
        ld a,(angle)
        bit 2,c
        jr z,mov1
        sub 2
mov1:   bit 3,c
        jr z,mov2
        add a,2
mov2:   ld (angle),a
        call aim

        ld hl,0                 ; HL, DE: the way to go, 127 = full speed
        ld d,h
        ld e,l
        ld a,(held)
        ld c,a
        rr c
        call c,ahead
        rr c
        call c,back
        rr c
        rr c
        rr c
        call c,left
        rr c
        call c,right
        push de
        call speed
        call trygo_x
        pop hl
        call speed
        call trygo_y

; SPACE, once a press
        ld hl,washeld
        ld a,(held)
        ld b,(hl)
        ld (hl),a
        bit 6,a
        ret z
        bit 6,b
        ret nz
; The cell one step ahead: a door there changes between 10 and 2
        ld a,(dirx)
        ld hl,(posx)
        call reach
        ld c,h
        ld a,(diry)
        ld hl,(posy)
        call reach
        ld b,h
        call cell
        and 7
        cp 2
        ret nz
        call inway              ; not on our own feet
        ret z
        call celladr
        ld a,(hl)
        xor e
        ld (hl),a
        ld e,a
        ld a,C_WMEM             ; the board keeps its own copy
        out (P_CMD),a
        ld a,l
        out (P_DATA),a
        ld a,h
        sub wmem/256
        out (P_DATA),a
        ld a,e
        out (P_DATA),a
        ld de,$8040
        jp mapxor

; HL += A * 2, A signed: a cell's width when A = 127
reach:  ld e,a
        rla
        sbc a,a
        ld d,a
        add hl,de
        add hl,de
        ret

; Z if any corner of us is in the cell C,B
inway:  ld hl,(posx)
        call span
        ld a,d
        cp c
        jr z,inw1
        ld a,h
        cp c
        ret nz
inw1:   ld hl,(posy)
        call span
        ld a,d
        cp b
        ret z
        ld a,h
        cp b
        ret

; H and D: the cells either side of us
span:   ld de,-MARGIN
        ex de,hl
        add hl,de               ; HL = low side
        ex de,hl                ; DE = low side, HL = position
        push bc
        ld bc,MARGIN
        add hl,bc
        pop bc
        ret

; The direction from the angle
aim:    ld a,(angle)
        ld h,sine/256
        ld l,a
        ld a,(hl)
        ld (diry),a
        ld a,l
        add a,64
        ld l,a
        ld a,(hl)
        ld (dirx),a
        ret

; (HL,DE) += the direction, or a turn of it. C is kept.
ahead:  ld a,(dirx)
        call addhl
        ld a,(diry)
        jr addde
back:   ld a,(dirx)
        neg
        call addhl
        ld a,(diry)
        neg
        jr addde
left:   ld a,(diry)
        call addhl
        ld a,(dirx)
        neg
        jr addde
right:  ld a,(diry)
        neg
        call addhl
        ld a,(dirx)
addde:  ex de,hl
        call addhl
        ex de,hl
        ret
addhl:  push de
        ld e,a
        rla
        sbc a,a
        ld d,a
        add hl,de
        pop de
        ret

; HL = (HL * 3 + 8) / 16: 24 at most, not quite five cells a second
speed:  ld d,h
        ld e,l
        add hl,hl
        add hl,de
        ld de,8
        add hl,de
        ld b,4
spe1:   sra h
        rr l
        djnz spe1
        ret

; Go HL along x unless one of the two leading corners is in a wall
trygo_x:
        ld a,h
        or l
        ret z
        call lead
        ld c,h                  ; the column we would touch
        push de
        ld hl,(posy)
        call span
        ld b,h
        call cell
        and 8
        jr nz,tgx1
        ld b,d
        call cell
        and 8
        jr nz,tgx1
        pop hl
        ld (posx),hl
        ret
tgx1:   pop hl
        ret

trygo_y:
        ld a,h
        or l
        ret z
        ld de,(posy)
        call lead2
        ld b,h
        push de
        ld hl,(posx)
        call span
        ld c,h
        call cell
        and 8
        jr nz,tgy1
        ld c,d
        call cell
        and 8
        jr nz,tgy1
        pop hl
        ld (posy),hl
        ret
tgy1:   pop hl
        ret

; DE = where HL takes us, HL = the edge of us that gets there first
lead:   ld de,(posx)
lead2:  ld a,h
        add hl,de
        ld d,h
        ld e,l
        rla
        ld bc,MARGIN
        jr nc,lea1
        ld bc,-MARGIN
lea1:   add hl,bc
        ret

; A = the cell at column C, row B. Keeps BC, DE.
cell:   push de
        call celladr
        ld a,(hl)
        bit 7,e
        pop de
        jr z,cel1
        rrca
        rrca
        rrca
        rrca
cel1:   and 15
        ret

; HL = the byte with that cell, E = its bit 3 there. Keeps BC, D.
celladr:
        ld a,b                  ; row * 16 + column / 2
        rlca
        rlca
        rlca
        rlca
        ld l,a
        and 1
        add a,wmem/256
        ld h,a
        ld a,l
        and $f0
        ld l,a
        ld a,c
        rra
        and 15
        or l
        ld l,a
        ld e,$08
        bit 0,c
        ret z
        ld e,$80
        ret

;---------------------------------------------------------------------
; The map, two pixels a cell, at the bottom right. Everything is XORed,
; so that the marker and the doors can come and go.
;---------------------------------------------------------------------
drawmap:
        ld b,31
drm1:   ld c,31
drm2:   call cell
        ld de,0
        cp 8
        jr c,drm3
        ld de,$c0c0
        cp 10
        jr nz,drm3
        ld de,$8040
drm3:   call mapxor
        dec c
        jp p,drm2
        dec b
        jp p,drm1
        ret

; XOR D above E, in their top two bits, into the cell C,B. Keeps BC.
mapxor: ld a,c
        and 3
        jr z,mpx2
mpx1:   srl d
        srl d
        srl e
        srl e
        dec a
        jr nz,mpx1
mpx2:   ld a,b                  ; line = row * 2
        and 3
        add a,a
        add a,$50
        ld h,a
        ld a,b
        rlca
        rlca
        rlca
        and $e0
        ld l,a
        ld a,c
        rrca
        rrca
        and 7
        add a,24
        or l
        ld l,a
        ld a,(hl)
        xor d
        ld (hl),a
        inc h
        ld a,(hl)
        xor e
        ld (hl),a
        ret

; Ourselves: a block of four, a dot in front, and the square in yellow.
; Twice in the same place leaves nothing.
marker: ld hl,(posx)
        add hl,hl
        ld c,h
        ld hl,(posy)
        add hl,hl
        ld b,h
        call dot
        ld a,h                  ; the attribute of that square
        rrca
        rrca
        rrca
        and 3
        or $58
        ld h,a
        ld a,(hl)
        xor $42                 ; $04 and $46
        ld (hl),a
        inc c
        call dot
        inc b
        call dot
        dec c
        call dot
        dec b
        ld a,(dirx)
        call front
        add a,c
        ld c,a
        ld a,(diry)
        call front
        add a,b
        ld b,a
; XOR one pixel of the map, C across and B down
dot:    ld a,b
        and 7
        or $50
        ld h,a
        ld a,b
        add a,a
        add a,a
        and $e0
        ld l,a
        ld a,c
        rrca
        rrca
        rrca
        and 7
        add a,24
        or l
        ld l,a
        ld a,c
        and 7
        ld de,bits
        add a,e
        ld e,a
        jr nc,dot1
        inc d
dot1:   ld a,(de)
        xor (hl)
        ld (hl),a
        ret
bits:   db 128,64,32,16,8,4,2,1

; A = (A * 3 + 64) / 128
front:  ld l,a
        rla
        sbc a,a
        ld h,a
        ld d,h
        ld e,l
        add hl,hl
        add hl,de
        ld de,64
        add hl,de
        add hl,hl
        ld a,h
        ret

;---------------------------------------------------------------------
; Twice a second or so: pictures a second, and the board's time for one
;---------------------------------------------------------------------
hud:    ld hl,(ticks)
        ld de,(lasttk)
        or a
        sbc hl,de
        ld a,l
        cp 50
        ret c
        add hl,de
        ld (lasttk),hl
        ld hl,frames
        ld a,(hl)
        ld (hl),0
        ld de,$5040+12
        call num2

        ld a,(clocks+2)         ; tenths of a millisecond: 2800 clocks
        ld hl,(clocks)
        ld bc,4096              ; CLEAR's own
        or a
        sbc hl,bc
        sbc a,0
        ld bc,2800
        ld e,-1
hud1:   inc e
        or a
        sbc hl,bc
        sbc a,0
        jr nc,hud1
        ld a,e
        ld b,'0'-1
hud2:   inc b
        sub 10
        jr nc,hud2
        add a,10+'0'
        push af
        ld a,b
        ld de,$5060+12
        call prchr
        ld a,'.'
        call prchr
        pop af
        jp prchr

; A as two digits
num2:   ld b,'0'-1
nm1:    inc b
        sub 10
        jr nc,nm1
        add a,10+'0'
        push af
        ld a,b
        call prchr
        pop af
prchr:  push de                 ; a character at DE, which moves on
        ld l,a
        ld h,0
        add hl,hl
        add hl,hl
        add hl,hl
        ld bc,$3c00
        add hl,bc
        ld b,8
prc1:   ld a,(hl)
        ld (de),a
        inc hl
        inc d
        djnz prc1
        pop de
        inc e
        ret
print:  ld a,(hl)
        or a
        ret z
        inc hl
        push hl
        call prchr
        pop hl
        jr print

screen: xor a
        out ($fe),a
        ld hl,$4000
        ld de,$4001
        ld bc,6143
        ld (hl),a
        ldir
        inc hl                  ; attributes: the window
        inc de
        ld (hl),$47
        ld bc,511
        ldir
        inc hl                  ; and what is under it
        inc de
        ld (hl),$45
        ld bc,255
        ldir
        ld hl,$5a18             ; the map
        ld de,24
        ld c,8
scr1:   ld b,8
scr2:   ld (hl),$04
        inc hl
        djnz scr2
        add hl,de
        dec c
        jr nz,scr1
        ld hl,labels
scr3:   ld e,(hl)
        inc hl
        ld d,(hl)
        inc hl
        ld a,d
        or a
        ret z
        call print
        inc hl
        jr scr3

labels: dw $5001
        db "ZX3D MAZE",0
        dw $5041
        db "PICTURES/S",0
        dw $5061
        db "BOARD, MS",0
        dw $50a1
        db "Q A  WALK     O P  TURN",0
        dw $50c1
        db "Z X  ASIDE  SPACE  DOOR",0
        dw 0

t_none: db "NO ZX3D BOARD ON 103,111",0
t_old:  db "THIS BOARD IS TOO OLD: NEEDS 3",0
ident:  db "Z3D"
blitall: db 0,31,0,127,0,$41

ticks:  dw 0
lasttk: dw 0
clocks: ds 3
frames: db 0
held:   db 0
washeld: db 0
simdone: db 0
simmark: db 0

; In the order WALLS takes them
        if defined SIM
posx:   dw $0640                ; by the first door
posy:   dw $0380
        else
posx:   dw STARTX*256+128
posy:   dw STARTY*256+128
        endif
dirx:   db 127
diry:   db 0
angle:  db 0

        org $9000
        include "maze.inc"

        end start
