; traffic.asm - the other cars and the people; a part of city.asm
;
; Copyright (c) 2026 Sergey Potapov (potapov.sergey.77@gmail.com)
;
; Streets are two cells wide and repeat every eight, 2048 units to a cell.
; The town is 32 cells, so a place taken modulo 65536 is always right, and
; one moved by 16 cells is in a street just the same. That is how eight cars
; are always about us: whatever is left behind turns up 16 cells further on.
; To the cars a place and the one 16 cells from it are the same, so nobody is
; there when they turn up.

NCAR    equ 8
NMAN    equ 8
NOBJ    equ NCAR+NMAN

; An object, 16 bytes
OX      equ 0                   ; where
OY      equ 2
ODIR    equ 4                   ; 0 east, 1 south, 2 west, 3 north
OHEAD   equ 5                   ; 16 bits a turn
OKIND   equ 7                   ; a car 0-3, a man 8 or 11: see kinds
OSP     equ 8                   ; units a frame
OTURN   equ 9                   ; at the junction: 0 on, 1 right, 2 left
OJ      equ 10                  ; the junction that is its own, or $FF
OBLK    equ 11                  ; somebody is in front
OSEE    equ 12                  ; bits 0 and 1: its two ends are in sight
OTIM    equ 13                  ; frames to stand, or to lie
OSTATE  equ 14                  ; a car in a turn; a man lying down
OWAIT   equ 15                  ; pictures it has stood for

FULL    equ 64                  ; a car's speed
WALK    equ 14                  ; and a man's

;---------------------------------------------------------------------
; The frames since the last picture in everybody's life
;---------------------------------------------------------------------
traffic:
        call cars1
        call cars2
        jp people

cars1:  ld hl,(ticks)
        ld de,(tlast)
        ld (tlast),hl
        or a
        sbc hl,de
        ld a,l
        cp 5
        jr c,trf1
        ld a,4
trf1:   ld (todo),a
        ld (dt),a
        ld ix,objs
        jr trf1a
cars2:  ld ix,objs+NCAR/2*16
trf1a:  ld a,(dt)
        or a
        ret z
        ld b,NCAR/2
trf2:   push bc
        call caract
        pop bc
        ld de,16
        add ix,de
        djnz trf2
        ret
people: ld hl,mdt               ; every other picture
        ld a,(dt)
        or a
        ret z
        add a,(hl)
        ld (hl),a
        ld c,a
        ld a,(looks)
        rra
        jp c,ahead
        ld (hl),0
        ld a,c
        ld (dt),a
        ld ix,objs+NCAR*16
        ld b,NMAN
trf3:   push bc
        call manact
        pop bc
        ld de,16
        add ix,de
        djnz trf3
        jp ahead

abs_:   or a
        ret p
        neg
        ret

; Move the thing by 16 cells: along y if A is odd
across: rra
        jr c,acr1
        ld a,(ix+OX+1)
        xor $80
        ld (ix+OX+1),a
        ret
acr1:   ld a,(ix+OY+1)
        xor $80
        ld (ix+OY+1),a
        ret

;---------------------------------------------------------------------
; A car
;---------------------------------------------------------------------
caract: ld a,(ix+OTIM)
        or a
        jr z,car_1
        ld hl,dt
        sub (hl)
        jr nc,car_0
        xor a
car_0:  ld (ix+OTIM),a
        ld (ix+OSP),0
        ret
car_1:  ld a,(ix+OSTATE)
        or a
        jp nz,turning

        call progress           ; HL = 0-8 cells from the junction behind
        ld c,FULL               ; what speed we would like
        ld a,(ix+OJ)
        inc a
        jr nz,car_3
        ld a,h                  ; the next is nobody's yet
        cp 46
        jr c,car_6
        call claim
        ld c,0
        jr c,car_6
        ld c,FULL
        jr car_6
car_3:  ld a,h
        cp 21
        jr c,car_4
        cp 40
        jr nc,car_4
        ld (ix+OJ),$ff          ; well past it
        jr car_6
car_4:  ld b,(ix+OTURN)
        dec b
        jr nz,car_5
        cp 62                   ; right: from 7.75 cells
        jr c,car_6
        jr car_7
car_5:  dec b
        jr nz,car_6
        cp 2                    ; left: from a quarter on
        jr c,car_6
        cp 8
        jr nc,car_6
car_7:  ld (ix+OSTATE),1
        ld (ix+OSP),FULL
        jp turning

car_6:  ld a,(ix+OBLK)
        or a
        jr z,car_8
        ld c,0
car_8:  ld a,(dt)
        add a,a
        ld b,a                  ; two faster or slower a frame
        ld a,(ix+OSP)
        cp c
        jr z,car_11
        jr c,car_9
        sub b
        jr c,car_10
        cp c
        jr nc,car_11
        jr car_10
car_9:  add a,b
        cp c
        jr c,car_11
car_10: ld a,c
car_11: ld (ix+OSP),a
        or a
        jp z,stands
        ld (ix+OWAIT),0
        ld e,a
        ld d,0
        ld a,(dt)
        ld b,a
        ld hl,0
car_12: add hl,de
        djnz car_12
; HL on in its direction
go:     ld a,(ix+ODIR)
        bit 1,a
        jr z,go1
        ex de,hl
        ld hl,0
        or a
        sbc hl,de
go1:    rra
        jr c,go2
        ld e,(ix+OX)
        ld d,(ix+OX+1)
        add hl,de
        ld (ix+OX),l
        ld (ix+OX+1),h
        ret
go2:    ld e,(ix+OY)
        ld d,(ix+OY+1)
        add hl,de
        ld (ix+OY),l
        ld (ix+OY+1),h
        ret

; HL = how far it is along its street from the junction behind it, whose own
; two cells count: 0 to 8 cells. North and west are mirrored.
progress:
        ld a,(ix+ODIR)
        rra
        jr c,prg1
        ld l,(ix+OX)
        ld h,(ix+OX+1)
        jr prg2
prg1:   ld l,(ix+OY)
        ld h,(ix+OY+1)
prg2:   rra
        jr nc,prg3
        ex de,hl
        ld hl,4096
        or a
        sbc hl,de
prg3:   ld a,h
        and $3f
        ld h,a
        ret

; The junction in front, and a way out of it: carry if it is somebody's, or if
; there is no room there. Another time it may want to go another way.
claim:  ld a,(ix+OX+1)
        and $c0
        ld c,a
        ld a,(ix+OY+1)
        and $c0
        ld b,a
        ld a,(ix+ODIR)
        or a
        jr nz,clm1
        ld a,c
        add a,64
        ld c,a
        jr clm2
clm1:   dec a
        jr nz,clm2
        ld a,b
        add a,64
        ld b,a
clm2:   ld a,b                  ; one of four
        rlca
        xor c
        and $80
        xor c
        ld e,a
        ld hl,objs+OJ
        ld a,NCAR
clm3:   ex af,af'
        ld a,(hl)
        cp e
        scf
        ret z
        ld a,l
        add a,16
        ld l,a
        ex af,af'
        dec a
        jr nz,clm3
        push de
        call rnd
        and 3
        jr z,clm4
        dec a                   ; on, on, right, left
clm4:   ld (ix+OTURN),a
        call wayout               ; three cells from its edge
        ld a,(hl)
        add a,c
        ld c,a
        inc hl
        ld a,(hl)
        add a,b
        ld b,a
        ld e,NCAR
        call anyone
        pop de
        ret c
        ld (ix+OJ),e
        ret

; Where its turn leads: D = the direction, HL = the place in the junction
; where that street begins
wayout: ld d,(ix+ODIR)
        ld a,(ix+OTURN)
        or a
        jr z,ext1
        inc d
        dec a
        jr z,ext1
        dec d
        dec d
ext1:   ld a,d
        and 3
        ld (lookd),a
        add a,a
        ld hl,exits
        add a,l
        ld l,a
        ret nc
        inc h
        ret
exits:  db 21,12, 4,21, -5,4, 12,-5

; Round a corner. A quarter takes 37.7 frames to the right, 62.8 to the left.
turning:
        ld a,(ix+OBLK)
        dec a
        ld (ix+OSP),a
        ret z
        ld (ix+OSP),FULL
        ld l,(ix+OHEAD)
        ld h,(ix+OHEAD+1)
        ld a,(dt)
        ld b,a
        ld de,435
        ld a,(ix+OTURN)
        dec a
        jr z,trn1
        ld de,-261
trn1:   add hl,de
        djnz trn1
        ld (ix+OHEAD),l
        ld (ix+OHEAD+1),h
        call getdir             ; half of it is 64 a frame
        sra d
        sra e
        push de
        ld a,d
        call times
        ld e,(ix+OX)
        ld d,(ix+OX+1)
        add hl,de
        ld (ix+OX),l
        ld (ix+OX+1),h
        pop de
        ld a,e
        call times
        ld e,(ix+OY)
        ld d,(ix+OY+1)
        add hl,de
        ld (ix+OY),l
        ld (ix+OY+1),h
        ld b,(ix+ODIR)          ; round?
        ld c,(ix+OHEAD+1)
        ld a,(ix+OTURN)
        dec a
        jr nz,trn2
        inc b
        ld a,b
        rrca
        rrca
        and $c0
        sub c                   ; what is left to turn
        jr trn3
trn2:   dec b
        ld a,b
        rrca
        rrca
        and $c0
        ld d,a
        ld a,c
        sub d
trn3:   jr z,trn4
        ret p
trn4:   ld a,b
        and 3
        ld (ix+ODIR),a
        ld b,a
        rrca
        rrca
        ld (ix+OHEAD+1),a
        ld (ix+OHEAD),0
        ld (ix+OSTATE),0
        ld (ix+OTURN),0
; Onto the middle of the lane: 1.5 going east or north, 0.5 south or west
        ld a,b
        ld d,12
        or a
        jr z,trn6
        cp 3
        jr z,trn5
        ld d,4
        rra
        jr nc,trn6
trn5:   ld a,(ix+OX+1)
        and $c0
        or d
        ld (ix+OX+1),a
        ld (ix+OX),0
        ret
trn6:   ld a,(ix+OY+1)
        and $c0
        or d
        ld (ix+OY+1),a
        ld (ix+OY),0
        ret

; HL = A * dt, A signed
times:  ld l,a
        rla
        sbc a,a
        ld h,a
        ld d,a
        ld e,l
        ld a,(dt)
        dec a
        ret z
        ld b,a
tms1:   add hl,de
        djnz tms1
        ret

; One car a picture looks what is in front of it: 2.4 cells, its own lane
ahead:  ld a,(watch)
        inc a
        and NCAR-1
        ld (watch),a
        add a,a
        add a,a
        add a,a
        add a,a
        ld e,a
        ld d,0
        ld ix,objs
        add ix,de
        ld c,(ix+OX+1)
        ld b,(ix+OY+1)
        ld (ix+OBLK),0
        ld a,(ix+ODIR)
        ld (lookd),a
        ld a,(ix+OSTATE)
        or a
        jr z,ahd2
        call wayout               ; in a turn it looks along the new street
        ld a,(lookd)
        rra
        jr c,ahd1
        inc hl
        ld a,b
        add a,16
        and $c0
        add a,(hl)
        ld b,a
        jr ahd2
ahd1:   ld a,c
        add a,16
        and $c0
        add a,(hl)
        ld c,a
ahd2:   ld e,NOBJ
        call anyone
        ret nc
        ld (ix+OBLK),1
        ret

; Carry if we or one of the first E stand in front of C,B
anyone:   ld a,(carpos+1)
        ld h,a
        ld a,(carpos+3)
        ld l,a
        ld a,e
        call infront
        ret c
        ld hl,objs+OX+1
scn_1:  push hl
        ld d,(hl)
        inc l
        inc l
        ld l,(hl)
        ld h,d
        call infront
        pop hl
        ret c
        ld de,16
        add hl,de
        dec a
        jr nz,scn_1
        ret

; Carry if H,L is in front of C,B, all in eighths of a cell. Keeps A.
infront:
        ex af,af'
        ld a,h
        sub c
        ld d,a
        ld a,l
        sub b
        ld e,a
        ld a,(lookd)
        rra
        jr nc,inf1
        ld h,d
        ld d,e
        ld e,h
inf1:   rra                     ; D along, E across
        ld a,d
        jr nc,inf2
        neg
inf2:   dec a
        and 127
        cp 19
        jr nc,inf3
        ld a,e
        add a,3
        and 127
        cp 7
inf3:   rla                     ; the carry through the exchange
        ld d,a
        ex af,af'
        rr d
        ret

;---------------------------------------------------------------------
; A man: round the houses, or on over the crossing
;---------------------------------------------------------------------
manact: ld a,(ix+OTIM)
        or a
        jr z,man_2
        ld hl,dt
        sub (hl)
        jr c,man_1
        ld (ix+OTIM),a
        ret nz
man_1:  ld (ix+OTIM),0
        ld (ix+OSTATE),0
        ret
man_2:  call manpos
        push hl
        ld a,(dt)
        ld b,a
        ld hl,0
        ld de,WALK
man_3:  add hl,de
        djnz man_3
        call go
        call manpos
        pop de
; Over a corner, at 2.5 or 7.5 cells? DE before, HL now
        ld a,h
        sub 18
        cp 5
        jr c,man_3a
        sub 40
        cp 5
        ret nc
man_3a:
        ld bc,5120
        call over
        jr c,man_4
        ld bc,15360
        call over
        ret nc
man_4:  call rnd
        rra
        ret nc                  ; straight on
        ld b,a
        ld a,(ix+ODIR)          ; to the corner itself
        rra
        jr c,man_5
        ld a,(ix+OX+1)
        call corner
        ld (ix+OX+1),a
        ld (ix+OX),0
        jr man_6
man_5:  ld a,(ix+OY+1)
        call corner
        ld (ix+OY+1),a
        ld (ix+OY),0
man_6:  ld a,b
        and 2
        dec a                   ; 1 or -1
        add a,(ix+ODIR)
        and 3
        ld (ix+ODIR),a
        ld hl,1                 ; off the corner, or it would be crossed again
        jp go

; A = the high byte of a place near a corner: the corner's
corner: ld d,a
        and $3f
        cp 40
        ld e,20
        jr c,cor1
        ld e,60
cor1:   ld a,d
        and $c0
        or e
        ret

; HL = where it is along its way, by 8 cells
manpos: ld a,(ix+ODIR)
        rra
        jr c,mnp1
        ld l,(ix+OX)
        ld a,(ix+OX+1)
        jr mnp2
mnp1:   ld l,(ix+OY)
        ld a,(ix+OY+1)
mnp2:   and $3f
        ld h,a
        ret

; Carry if BC lies between DE and HL. Keeps them.
over:   push hl
        or a
        sbc hl,bc
        ld a,h
        ld h,d
        ld l,e
        or a
        sbc hl,bc
        xor h
        pop hl
        rla                     ; the signs differ
        ret nc
        ld a,h                  ; and not because it went round
        sub d
        add a,16
        cp 32
        ret

; A = something or other. Keeps BC, DE.
rnd:    ld hl,(seed)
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

;---------------------------------------------------------------------
; What have we run into? The margin and the limit are our car's.
;---------------------------------------------------------------------
bump:   ld ix,objs
        ld b,NOBJ
bmp1:   ld a,(carpos+1)
        sub (ix+OX+1)
        add a,7
        cp 15
        jr nc,bmp2
        ld a,(carpos+3)
        sub (ix+OY+1)
        add a,7
        cp 15
        jr nc,bmp2
        push bc
        call touch
        pop bc
bmp2:   ld de,16
        add ix,de
        djnz bmp1
        ret

touch:  ld a,(ix+OKIND)
        cp 8
        jr c,tch1
        ld a,(ix+OSTATE)        ; a man. Down already?
        or a
        ret nz
        ld bc,820
        ld de,820
        call depths
        ret nc
        ld (ix+OSTATE),1
        ld (ix+OTIM),150
        jp accident
tch1:   ld bc,1720              ; a car: its half and ours, along and across
        ld de,1085
        ld a,(ix+ODIR)
        rra
        jr nc,tch2
        push bc
        ld b,d
        ld c,e
        pop de
tch2:   ld a,(ix+OSTATE)
        or a
        jr z,tch3
        ld bc,1400
        ld de,1400
tch3:   call depths             ; BC, DE = how deep we are in it
        ret nc
        ld h,b
        ld l,c
        or a
        sbc hl,de
        jr nc,tch4              ; out the shorter way
        ld hl,0
        ld (velx),hl
        ld h,b
        ld l,c
        ld a,(sidex)
        call outward
        push ix
        ld ix,carpos
        call gox
        pop ix
        jr tch5
tch4:   ld hl,0
        ld (vely),hl
        ex de,hl
        ld a,(sidey)
        call outward
        push ix
        ld ix,carpos
        call goy
        pop ix
tch5:   ld a,(ix+OTIM)
        ld (ix+OTIM),60         ; it stands there for a while
        ld (ix+OSP),0
        or a
        ret nz
        ld a,(speed)
        call abs_
        cp 6
        ret c
        call crash
accident:
        ld hl,acc
        ld a,(hl)
        inc a
        cp 100
        ret z
        ld (hl),a
        ld a,2
        ld (dirty),a
        ret

; HL, at most a quarter of a cell of it, with the sign of A
outward:
        ld bc,512
        or a
        sbc hl,bc
        jr c,otw1
        ld hl,0
otw1:   add hl,bc
        rla
        ret nc
        ex de,hl
        ld hl,0
        or a
        sbc hl,de
        ret

; BC and DE less how far we are from its middle, along x and y, and which
; side of it. Carry if there is something left of both.
depths: push de
        ld hl,(carpos)
        ld e,(ix+OX)
        ld d,(ix+OX+1)
        or a
        sbc hl,de
        ld a,h
        ld (sidex),a
        call abshl
        ld d,b
        ld e,c
        ex de,hl
        or a
        sbc hl,de
        ld b,h
        ld c,l
        pop de
        ccf
        ret nc
        push de
        ld hl,(carpos+2)
        ld e,(ix+OY)
        ld d,(ix+OY+1)
        or a
        sbc hl,de
        ld a,h
        ld (sidey),a
        call abshl
        pop de
        ex de,hl
        or a
        sbc hl,de
        ex de,hl
        ccf
        ret

abshl:  bit 7,h
        ret z
        ld a,l
        cpl
        ld l,a
        ld a,h
        cpl
        ld h,a
        inc hl
        ret

tlast:  dw 0
dt:     db 0
mdt:    db 0
watch:  db 0
lookd:  db 0                    ; which way
seed:   dw 12345
acc:    db 0                    ; accidents
sidex:  db 0
sidey:  db 0
