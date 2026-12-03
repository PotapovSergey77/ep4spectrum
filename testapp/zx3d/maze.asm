; maze.asm - walk about a maze drawn by the ZX3D accelerator
;
; Copyright (c) 2026 Sergey Potapov (potapov.sergey.77@gmail.com)
;
; Runs on a 48K or a 128K with a board of version 4 or later. The board
; holds the map and the pictures; a frame costs the Z80 six bytes for where
; it stands, four for each thing that could be seen, the gun as triangles,
; and six more to have the picture copied up at the interrupt. Everything
; else here is the game's own business: keys, walls that do not let you
; through, doors, guards on their rounds, the map in the corner.
;
; Find the cups. The board says what is under the sight, so a shot needs no
; reckoning here at all.
;
;   Q A or 7 6   forward, back       O P or 5 8   turn
;   Z X          step aside          SPACE        open or shut a door
;   M or ENTER   fire
;
; Build:  python mazedata.py
;         pasmo --tapbas maze.asm maze.tap

P_DATA  equ $67
P_CMD   equ $6f

C_IDENT equ 0
C_MATR  equ 1
C_SHADE equ 2
C_CLEAR equ 3
C_CYC   equ 6
C_BLIT  equ 7
C_LINES equ 9
C_TRIS2 equ 11
C_WMEM  equ 12
C_WALLS equ 13

IMTAB   equ $b100
IMJP    equ $b2b2

MARGIN  equ 64                  ; nearest to a wall, 256 = one cell

SPRITES equ $0780               ; the board's list of them

; A thing is eight bytes: x, y, picture, which way it goes, two spare
CUP     equ 0
GUARD   equ 3                   ; and 4, the other foot
BODY    equ 5
GONE    equ 7                   ; picked up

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
        ld a,7
rdy1:   otir
        dec a
        jr nz,rdy1
        ld b,$80
        otir
        ld a,C_MATR             ; straight on, a unit a pixel: for the gun
        out (P_CMD),a
        ld hl,unit
        ld b,10
        otir
        ld hl,order
        xor a
rdy2:   ld (hl),a
        inc hl
        inc a
        cp NENT
        jr nz,rdy2
        call score
        call things_            ; both halves
        call things_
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
        call fire
        call marker             ; on again, where we are now
        call sendlist
        ld a,C_CLEAR            ; only to zero the board's clock
        out (P_CMD),a
        call hwwait
        ld a,C_WALLS
        out (P_CMD),a
        ld hl,posx
        ld bc,6*256+P_DATA
        otir
        call things_            ; for the next picture, while it draws
        call hud
        call hwwait
        in a,(P_DATA)           ; still WALLS: what is under the sight
        ld (sight),a
        call gun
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
        ld a,(sight)
        ld ($5af9),a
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
        cp 4                    ; carry: older
        ld de,t_old
        jr c,prb2
        ret
prb2:   ex de,hl
        scf
        ret

;---------------------------------------------------------------------
; Keys: bit 0 forward, 1 back, 2 left, 3 right, 4 and 5 aside, 6 SPACE,
; 7 fire
;---------------------------------------------------------------------
keys:
        if defined SIM
        ld a,(frames)           ; SPACE, then forward and to the right
        or a
        ld e,$40
        jr z,key1
        ld e,$89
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
        db $7f,$04,$80          ; M
        db $bf,$01,$80          ; ENTER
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

; SPACE and fire count once a press
        ld hl,washeld
        ld a,(held)
        ld b,a
        xor (hl)
        and b
        ld (hl),b
        ld (pressed),a
        bit 6,a
        ret z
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
        call guarded            ; nor on theirs
        jr nc,mov3
        call cell               ; but they do not hold one shut
        and 8
        ret z
mov3:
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

; Carry if a guard is in the cell C,B or next to it. Keeps BC.
guarded:
        ld ix,things
        ld hl,NENT*256+GUARD
grd1:   ld a,(ix+4)
        cp l
        jr c,grd2
        cp BODY+1
        jr nc,grd2
        ld a,(ix+1)
        sub c
        inc a
        cp 3
        jr nc,grd2
        ld a,(ix+3)
        sub b
        inc a
        cp 3
        ret c
grd2:   ld de,8
        add ix,de
        dec h
        jr nz,grd1
        or a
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
        and 9
        jr nz,tgx1
        ld b,d
        call cell
        and 9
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
        and 9
        jr nz,tgy1
        ld c,d
        call cell
        and 9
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
; The things: the guards take a step, the cups
; are picked up, and the list is put in order for the board, the furthest
; first. Last time's order is nearly right, so an insertion sort is quick.
; All of it would be most of a frame, so it is done in two: one call moves
; them, the next sorts them.
;---------------------------------------------------------------------
things_:
        ld hl,half
        ld a,(hl)
        xor 1
        ld (hl),a
        jp z,sortem
        ld ix,things
        ld hl,keyof
        ld b,NENT
thg1:   push bc
        push hl
        ld a,(ix+4)
        cp CUP
        call z,cup
        ld a,(ix+4)
        sub GUARD
        cp 2
        call c,step
; How far: the longer way and half the shorter, 8 a cell
        ld l,(ix+0)
        ld h,(ix+1)
        ld de,(posx)
        call away
        ld c,a
        ld l,(ix+2)
        ld h,(ix+3)
        ld de,(posy)
        call away
        cp c
        jr nc,thg2
        ld b,a
        ld a,c
        ld c,b
thg2:   srl c
        add a,c
        jr nc,thg3
        ld a,255
thg3:   pop hl
        ld (hl),a
        inc hl
        ld de,8
        add ix,de
        pop bc
        djnz thg1
        ret

sortem: ld hl,order+1           ; sort, the greatest first
        ld b,NENT-1
srt1:   push bc
        push hl
        ld c,(hl)               ; C = this one, D = its distance
        call keyc
        ld d,a
srt2:   dec hl
        push bc
        ld c,(hl)
        call keyc
        ld a,c
        pop bc
        jr nc,srt3              ; it is as far or further: stays
        inc hl
        ld (hl),a
        dec hl
        ld a,l
        cp order and 255
        jr nz,srt2
        dec hl
srt3:   inc hl
        ld (hl),c
        pop hl
        inc hl
        pop bc
        djnz srt1

        ld hl,order             ; and the list as the board wants it
        ld de,list
        ld iy,names
        ld b,NENT
lst1:   push bc
        ld c,(hl)
        inc hl
        push hl
        ld l,c
        ld h,0
        add hl,hl
        add hl,hl
        add hl,hl
        ld a,c
        ld bc,things
        add hl,bc
        ld c,a
        push hl
        inc hl
        inc hl
        inc hl
        inc hl
        ld a,(hl)
        pop hl
        cp GONE
        jr z,lst2
        ld (iy+0),c
        inc iy
        rrca
        rrca
        rrca
        ld c,a
        ld a,(hl)               ; x
        ld (de),a
        inc hl
        inc de
        ld a,(hl)
        or 128
        ld (de),a
        inc hl
        inc de
        ld a,(hl)               ; y
        ld (de),a
        inc hl
        inc de
        ld a,(hl)
        or c
        ld (de),a
        inc de
lst2:   pop hl
        pop bc
        djnz lst1
        xor a                   ; the end
        ld (de),a
        inc de
        ld (de),a
        ret

; The distance of C against D: carry if it is nearer, A = the distance
keyc:   push hl
        ld h,keyof/256
        ld l,c
        ld a,(hl)
        pop hl
        cp d
        ret

; A = |HL - DE| in eighths of a cell
away:   or a
        sbc hl,de
        jr nc,awy1
        ex de,hl
        ld hl,0
        or a
        sbc hl,de
awy1:   add hl,hl
        add hl,hl
        add hl,hl
        ld a,h
        ret

; Carry if the thing at IX is within 5/8 of a cell of us along both
touch:  ld l,(ix+0)
        ld h,(ix+1)
        ld de,(posx)
        call away
        cp 5
        ret nc
        ld l,(ix+2)
        ld h,(ix+3)
        ld de,(posy)
        call away
        cp 5
        ret

cup:    call touch
        ret nc
        ld (ix+4),GONE
        ld hl,cups
        inc (hl)
        jp score

; A guard: along its way until the middle of a cell, where it looks whether
; the next one is free and now and then changes its mind
step:   ld a,(ticks)
        rrca
        rrca
        rrca
        and 1
        add a,GUARD
        ld (ix+4),a
        call touch              ; it does not walk through us
        ret c
        ld a,(ix+0)
        and (ix+2)
        cp 128                  ; both 128 only in the middle
        jr nz,stp2
        ld a,(ix+0)
        or (ix+2)
        cp 128
        jr nz,stp2
        call random
        and 15
        jr z,stp1
        ld a,(ix+5)
        call toward
        ld a,(ix+1)
        add a,e
        ld c,a
        ld a,(ix+3)
        add a,d
        ld b,a
        call cell
        and 9
        jr z,stp2
stp1:   call random
        and 3
        ld (ix+5),a
        ret
stp2:   ld a,(ix+5)
        call toward
        ld a,e                  ; eight in two frames: under a cell a second
        call eight
        ld l,(ix+0)
        ld h,(ix+1)
        add hl,bc
        ld (ix+0),l
        ld (ix+1),h
        ld a,d
        call eight
        ld l,(ix+2)
        ld h,(ix+3)
        add hl,bc
        ld (ix+2),l
        ld (ix+3),h
        ret

; BC = A * 8
eight:  add a,a
        add a,a
        add a,a
        ld c,a
        rla
        sbc a,a
        ld b,a
        ret

; E, D = one step in direction A: east, south, west, north
toward: ld hl,ways
        add a,a
        add a,l
        ld l,a
        jr nc,twd1
        inc h
twd1:   ld e,(hl)
        inc hl
        ld d,(hl)
        ret
ways:   db 1,0,0,1,-1,0,0,-1

random: ld hl,(seed)            ; xorshift, 7 9 8
        ld a,h
        rra
        ld a,l
        rra
        xor h
        ld h,a
        ld a,l
        rra
        ld a,h
        rra
        xor l
        ld l,a
        xor h
        ld h,a
        ld (seed),hl
        ret

; The list to the board, and whose the numbers in it are
sendlist:
        ld a,C_WMEM
        out (P_CMD),a
        ld a,SPRITES and 255
        out (P_DATA),a
        ld a,SPRITES/256
        out (P_DATA),a
        ld hl,list
        ld bc,256*(NENT*4+2)+P_DATA
        otir
        if defined SIM
        ld hl,list              ; for the bench as well
        ld de,$5a00
        ld bc,128
        ldir
        endif
        ld hl,names
        ld de,shown
        ld bc,NENT
        ldir
        ret

;---------------------------------------------------------------------
; The gun. The last picture had a thing under the sight or it had not.
;---------------------------------------------------------------------
fire:   ld hl,flash
        ld a,(hl)
        or a
        jr z,fir1
        dec (hl)
        ret
fir1:   ld a,(pressed)
        rla
        ret nc
        ld (hl),6
        ld a,(sight)
        bit 7,a
        ret z
        and 31
        ld hl,shown
        add a,l
        ld l,a
        ld l,(hl)
        ld h,0
        add hl,hl
        add hl,hl
        add hl,hl
        ld de,things+4
        add hl,de
        ld a,(hl)
        cp GUARD
        jr z,fir2
        cp GUARD+1
        ret nz
fir2:   ld (hl),BODY
        ld hl,guards
        dec (hl)
; How many cups and how many guards
score:  push ix
        push bc
        ld a,(cups)
        ld de,$5020+12
        call num2
        ld a,(guards)
        ld de,$5040+12
        call num2
        pop bc
        pop ix
        ret

; Triangles over the finished picture, then the sight
gun:    ld a,(held)             ; it sways as we go
        and $33
        ld a,0
        jr z,gun1
        ld a,(ticks)
        rrca
        rrca
        and 7
        cp 4
        jr c,gun1
        cpl                     ; 0 1 2 3 3 2 1 0
        and 7
gun1:   ld d,a
        ld hl,gunfire
        ld a,(flash)
        cp 4
        jr nc,gun2
        ld hl,gunidle
        or a
        jr z,gun2
        dec d                   ; and kicks
        dec d
        dec d
gun2:   ld a,(hl)               ; a shade, then x and y three times
        inc hl
        cp 255
        jr z,gun5
        ld e,a
        ld a,C_SHADE
        out (P_CMD),a
        ld a,e
        out (P_DATA),a
        ld a,C_TRIS2
        out (P_CMD),a
        ld b,3
gun3:   ld a,(hl)
        inc hl
        out (P_DATA),a
        ld a,(hl)
        inc hl
        add a,d
        out (P_DATA),a
        xor a
        out (P_DATA),a
        call hwwait
        djnz gun3
        jr gun2
gun5:   ld a,C_LINES
        out (P_CMD),a
        ld hl,cross
        ld b,8
gun6:   ld a,(hl)
        inc hl
        out (P_DATA),a
        ld a,(hl)
        inc hl
        out (P_DATA),a
        xor a
        out (P_DATA),a
        call hwwait
        djnz gun6
        ret

unit:   db 64,0,0,0,64,0,0,0,64,128
cross:  db -6,0,-3,0, 3,0,6,0, 0,-6,0,-3, 0,3,0,6
gunfire: db 16, 0,12, 5,40, -5,40      ; the flash, and on into the gun
        db 16, -16,24, 3,32, -3,40
        db 16, 16,24, 3,40, -3,32
gunidle: db 0, -9,38, 9,38, -14,72      ; a black edge
        db 0, 9,38, 14,72, -14,72
        db 11, -7,40, 0,40, -11,72      ; the barrel's two sides
        db 11, 0,40, 0,72, -11,72
        db 6, 0,40, 7,40, 11,72
        db 6, 0,40, 11,72, 0,72
        db 0, -3,42, 3,42, 0,50         ; the sight's notch
        db 255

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
        ld de,$5060+12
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
        ld de,$5080+12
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
        dw $5021
        db "CUPS         /",'0'+NCUPS,0
        dw $5041
        db "GUARDS",0
        dw $5061
        db "PICTURES/S",0
        dw $5081
        db "BOARD, MS",0
        dw $50a1
        db "Q A  WALK     O P  TURN",0
        dw $50c1
        db "Z X  ASIDE  SPACE  DOOR",0
        dw $50e1
        db "M    FIRE",0
        dw 0

t_none: db "NO ZX3D BOARD ON 103,111",0
t_old:  db "THIS BOARD IS TOO OLD: NEEDS 4",0
ident:  db "Z3D"
blitall: db 0,31,0,127,0,$41

ticks:  dw 0
lasttk: dw 0
clocks: ds 3
frames: db 0
held:   db 0
washeld: db 0
pressed: db 0
sight:  db 0                    ; the board's answer: bit 7, a number
flash:  db 0
half:   db 0                    ; of the work on the things
cups:   db 0
guards: db NGUARD
seed:   dw $a5c3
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

        org $9b00               ; each inside its page
keyof:  ds 32                   ; how far each thing is
order:  ds 32                   ; their numbers, the furthest first
names:  ds 32                   ; the same without what is gone
shown:  ds 32                   ; and as of the picture on its way
list:   ds 130

        end start
