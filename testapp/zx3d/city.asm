; city.asm - drive about a town drawn by the ZX3D accelerator
;
; Copyright (c) 2026 Sergey Potapov (potapov.sergey.77@gmail.com)
;
; For a 128K with a board of version 16. The board holds the town, and a picture
; of it costs the Z80 eight bytes for where the eye is. The cars and the
; people are lists of triangles in our memory, which the board reads by
; itself; HIDE then puts the houses back that stand in front of them.
;
;   city.asm     the machine, our own car, the camera
;   traffic.asm  everybody else
;   scene.asm    who can be seen, and drawing them
;
; The 128K has two screens, in banks 5 and 7. Each picture goes to the one
; that is not being shown, at any moment it is ready, and they change places
; at the interrupt: no tearing however long a picture takes. Where there is
; no paging, on a 48K or after 48 BASIC has locked it, there is one screen
; and the copy starts at the interrupt instead.
;
;   Q A or 7 6   faster, brake and back      O P or 5 8   steer
;   SPACE        handbrake                   K M          camera up, down
;   V            fly, and back to the car; then Z X go aside
;   C            the colours: quiet and mixed; quiet; bright
;
; Build:  python citydata.py
;         pasmo --tapbas city.asm city.tap

P_DATA  equ $67
P_CMD   equ $6f

C_IDENT equ 0
C_MATR  equ 1
C_SHADE equ 2
C_CLEAR equ 3
C_PLACE equ 5
C_CYC   equ 6
C_BLIT  equ 7
C_WMEM  equ 12
C_CITY  equ 13
C_LIST  equ 14
C_HIDE  equ 15

IMTAB   equ $bd00
IMJP    equ $bebe

CARM    equ 72                  ; nearest to a wall, 256 = one cell: the car,
CAMM    equ 20                  ; the camera behind it,
FLYM    equ 40                  ; and flying
LOWEST  equ 12                  ; the eye, 16 = one storey
HIGHEST equ 250
BANK7   equ $17                 ; $7FFD: bank 7 at $C000, the 48K's ROM
SCR7    equ $08                 ; and its screen shown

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
        call paging
        ei
        call screen
        call probe
        jr nc,ready
        xor a
        ld (hidden),a           ; on the screen that shows
        ld de,$4000
        call print
stop:   halt
        jr stop

ready:  ld a,C_WMEM             ; the town, its pictures, the table
        out (P_CMD),a
        xor a
        out (P_DATA),a
        out (P_DATA),a
        ld hl,cmem
        ld bc,P_DATA            ; 256 bytes a pass
        ld a,8
rdy1:   otir
        dec a
        jr nz,rdy1
        call drawmap
        ld a,(banks)
        or a
        jr z,rdy2
        ld hl,$4000             ; the second screen starts the same
        ld de,$c000
        ld bc,6912
        ldir
rdy2:   ld hl,(ticks)
        ld (lasttk),hl

;---------------------------------------------------------------------
; A picture. While the board draws the town the Z80 has the time to work out
; what stands in it, and where everybody is in the next one while it draws the
; houses that hide them: see hide.
;---------------------------------------------------------------------
        call keys
        call move
        ld a,C_CLEAR            ; the cells' colours and the board's clock
        out (P_CMD),a
frame:
        if defined SIM
        ld a,1                  ; the bench times a picture's work
        ld (simmark),a
        endif
        call hwwait             ; for CLEAR
        ld a,C_CITY
        out (P_CMD),a
        ld hl,posx
        ld bc,8*256+P_DATA
        otir
        call hud                ; on the hidden screen, while it draws
        call scene
        xor a                   ; the rest while it draws houses once more
        ld (chore),a
        call hwwait
        call draw
rest:   call work
        jr c,rest
        call hwwait
        ld a,C_CYC
        out (P_CMD),a
        ld hl,clocks
        ld bc,3*256+P_DATA
        inir

        ld a,(banks)
        or a
        call nz,blit
        if defined SIM
        xor a
        ld (simmark),a
        endif
        halt
        ld a,(banks)
        or a
        jr z,frm3
        ld a,(hidden)           ; two screens: change them over
        xor $80
        ld (hidden),a
        ld a,BANK7+SCR7         ; bank 5 is to be written, so 7 is shown
        jr z,frm2
        ld a,BANK7
frm2:   ld bc,$7ffd
        out (c),a
frm3:   ld a,C_CYC              ; and from now on these colours on that one
        out (P_CMD),a
        ld a,(mixed)
        ld hl,hidden
        xor (hl)
        ld hl,banks
        xor (hl)
        or $41
        out (P_DATA),a
        ld a,(hl)
        or a
        call z,blit             ; one screen: in front of the beam
        ld a,C_CLEAR            ; the other colours, and the board's clock
        out (P_CMD),a
        ld hl,frames
        inc (hl)
        if defined SIM
        ld a,(hl)
        cp 12
        jp nz,frame
        ld a,1
        ld (simdone),a
        endif
        jp frame

; Copy the picture to the hidden screen, or the one there is
blit:   ld a,C_BLIT
        out (P_CMD),a
        ld hl,blitall
        ld bc,5*256+P_DATA
        otir
        ld a,(hidden)
        or $40
        out (P_DATA),a
hwwait: in a,(P_CMD)
        rla
        jr c,hwwait
        ret

; The next of the things to do before the next picture, or no carry. What has
; been prepared for draw is not touched by any.
work:   ld a,(chore)
        cp 4
        ret nc
        inc a
        ld (chore),a
        dec a
        jr z,wrk1
        dec a
        jr z,wrk2
        dec a
        jr z,wrk3
        call keys
        call move
        jr wrk4
wrk1:   call cars1
        jr wrk4
wrk2:   call cars2
        jr wrk4
wrk3:   call people
wrk4:   scf
        ret

isr:    push hl
        ld hl,(ticks)
        inc hl
        ld (ticks),hl
        pop hl
        ei
        ret

; Does $7FFD page? Bank 7 stays at $C000 for good if it does.
paging: ld bc,$7ffd
        ld hl,$c000
        ld a,BANK7
        out (c),a
        ld (hl),$aa
        ld a,$10
        out (c),a
        ld (hl),$55
        ld a,BANK7
        out (c),a
        ld a,(hl)
        cp $aa
        ld a,0
        jr nz,pag1
        ld a,$80
pag1:   ld (banks),a
        ld (hidden),a           ; bit 7 of the hidden screen's addresses
        ret

; Is it there, and is it the town?  Carry set if not, HL = what to say.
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
        cp 16                   ; carry: older
        ld de,t_old
        jr c,prb2
        ret
prb2:   ex de,hl
        scf
        ret

;---------------------------------------------------------------------
; Keys: bit 0 faster, 1 slower, 2 left, 3 right, 4 and 5 aside, 6 up,
; 7 down; and in the second byte 0 the handbrake, 1 fly, 2 colours
;---------------------------------------------------------------------
keys:
        if defined SIM
        ld hl,$0005             ; faster and left, then the handbrake too
        ld a,(frames)
        cp 3
        jr c,key0
        inc h
key0:   ld (held),hl
        else
        ld hl,keytab
        call scan
        ld (held),a
        ld hl,keytab2
        call scan
        ld (held2),a
        endif
        ret

scan:   ld e,0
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
key3:   ld a,e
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
        db $bf,$04,$40          ; K
        db $7f,$04,$80          ; M
        db 0
keytab2: db $7f,$01,$01         ; SPACE
        db $fe,$10,$02          ; V
        db $fe,$08,$04          ; C
        db 0

;---------------------------------------------------------------------
; Driving, or flying: V changes over
;---------------------------------------------------------------------
move:   ld hl,washeld
        ld a,(held2)
        ld b,a
        xor (hl)
        and b
        ld (hl),b
        bit 2,a
        jr z,mov0
        ld hl,mixed
        ld b,a
        ld a,(hl)
        or a                    ; 14, 2, 0
        ld a,14
        jr z,mova
        ld a,(hl)
        cp 14
        ld a,2
        jr z,mova
        xor a
mova:
        ld (hl),a
        ld a,b
mov0:   and 2
        jr z,mov1
        ld a,(flying)
        xor 1
        ld (flying),a
        jr z,mov1
        ld hl,(camx)            ; take off from where the camera was
        ld (flyx),hl
        ld hl,(camy)
        ld (flyy),hl
        ld hl,(look)
        ld (flyang),hl
        xor a
        ld (flyspd),a
mov1:   ld a,(flying)
        or a
        ld hl,fly
        jr nz,mov2
        ld hl,drive
mov2:   ld (how+1),hl
; A step for every frame since the last picture, so that it is as fast at 25
; pictures a second as at 50
        ld a,(todo)
        cp 4
        jr c,mov3
        ld a,3
mov3:   or a
        jr z,mov5
mov4:   push af
how:    call drive
        pop af
        dec a
        jr nz,mov4
mov5:   ld a,(flying)
        or a
        ret nz
        jp chase

;---------------------------------------------------------------------
; The car. Places are 16 bits for the whole town, 2048 to a cell, and
; angles 16 bits for the turn, so that both join up by themselves.
;---------------------------------------------------------------------
drive:  ld hl,steptk
        inc (hl)
        ld e,(hl)
        ld a,(held)
        ld c,a
        xor a
        ld (lamps),a
        ld a,(speed)            ; -20 to 62
        bit 0,c
        jr z,drv2
        bit 7,a
        jr nz,drv1
        cp 62
        jr nc,drv6
        bit 0,e                 ; a step every other frame
        jr z,drv6
drv1:   inc a
        jr drv6
drv2:   bit 1,c
        jr z,drv4
        or a
        jr z,drv3
        jp m,drv3
        ld b,a                  ; going forward: the brakes
        ld a,1
        ld (lamps),a
        ld a,b
        sub 2
        jr nc,drv6
        xor a
        jr drv6
drv3:   cp -20
        jr z,drv6
        bit 0,e
        jr z,drv6
        dec a
        jr drv6
drv4:   or a                    ; rolling to a stop
        jr z,drv6
        ld b,a
        ld a,e
        and 3
        ld a,b
        jr nz,drv6
        bit 7,a
        jr nz,drv1
        dec a
drv6:   ld (speed),a

        ld a,(held2)            ; the handbrake
        rra
        ld a,2                  ; how fast the wheels have their way
        jr nc,drv8
        ld a,1
        ld (lamps),a
        ld a,(speed)
        or a
        jr z,drv7
        jp m,drv7
        bit 0,e
        jr z,drv7
        dec a
        ld (speed),a
drv7:   ld a,5
drv8:   ld (grip),a

        ld a,(steer)            ; the wheel, -24 to 24
        bit 2,c
        jr z,drv9
        cp -24
        jr z,drv12
        sub 4
        jr drv12
drv9:   bit 3,c
        jr z,drv10
        cp 24
        jr z,drv12
        add a,4
        jr drv12
drv10:  or a
        jr z,drv12
        jp m,drv11
        sub 4
        jr drv12
drv11:  add a,4
drv12:  ld (steer),a

        ld b,a                  ; it turns us as fast as we go, to a point
        ld a,(speed)
        bit 7,a
        jr z,drv13
        neg
        ld c,a
        xor a
        sub b                   ; backwards the other way
        ld b,a
        ld a,c
drv13:  cp 20
        jr c,drv14
        ld a,20
drv14:  ld c,a
        ld a,b
        call mul
        ld a,(grip)
        cp 5
        jr nz,drv15
        ld d,h                  ; half as much again in a skid
        ld e,l
        sra d
        rr e
        add hl,de
drv15:  ld de,(head)
        add hl,de
        ld (head),hl

        call getdir             ; D across, E down: where the nose points
        ld a,d
        ld (headx),a
        ld a,e
        ld (heady),a
        ld hl,(velx)
        ld a,(headx)
        call pull
        ld (velx),hl
        ld hl,(vely)
        ld a,(heady)
        call pull
        ld (vely),hl

        ld hl,CARM*8
        ld (marg),hl
        ld a,1                  ; any house at all
        ld (limit),a
        ld ix,carpos
        ld hl,(velx)
        call scale
        call gox
        jr nc,drv16
        ld hl,0
        ld (velx),hl
        call crash
drv16:  ld hl,(vely)
        call scale
        call goy
        jr nc,drv17
        ld hl,0
        ld (vely),hl
        call crash
drv17:  ld hl,(head)            ; the camera comes round after the car
        ld de,(look)
        or a
        sbc hl,de
        ld b,3
        call shift
        add hl,de
        ld (look),hl
        ld a,(steptk)           ; K and M: from higher or lower
        and 3
        ret nz
        ld a,(held)
        ld c,a
        ld a,(camn)
        bit 6,c
        jr z,drv18
        cp 11
        jr z,drv18
        inc a
drv18:  bit 7,c
        jr z,drv18a
        or a
        jr z,drv18a
        dec a
drv18a: ld (camn),a
        ret

; After the steps: what we have hit, and where the camera is
chase:  call bump
        ld hl,(look)
        call getdir
        ld a,d
        ld (dirx),a
        ld a,e
        ld (diry),a

; It stands behind us, nearer if there is a house in the way, and goes back
; slowly when there is not
        ld hl,CAMM*8
        ld (marg),hl
        xor a
drv20:  ld (try),a
        call place
        jr nc,drv21
        ld a,(try)
        inc a
        cp 4
        jr nz,drv20
        dec a
        ld (try),a
drv21:  ld a,(try)
        ld hl,cut
        cp (hl)
        jr z,drv23
        jr nc,drv23             ; nearer: at once
        ld hl,wait
        dec (hl)
        jr z,drv22
        ld a,(cut)
        call place
        jr drv24
drv22:  ld (hl),6
        ld a,(cut)
        dec a
        ld (cut),a
        call place
        jr drv24
drv23:  ld (hl),a
        ld a,10
        ld (wait),a
drv24:  ld hl,(carpos)          ; and the marker is the car
        ld a,h
        ld (mapx),a
        ld hl,(carpos+2)
        ld a,h
        ld (mapy),a
        ld a,(headx)
        ld (mapdx),a
        ld a,(heady)
        ld (mapdy),a
        jp sendpos

; Stopped by a wall: half the speed is gone
crash:  ld a,(speed)
        sra a
        ld (speed),a
        ret

; HL goes some of the way to A * speed
pull:   push hl
        ld e,a
        ld a,(speed)
        ld c,a
        ld a,e
        call mul
        pop de
        or a
        sbc hl,de
        ld a,(grip)
        ld b,a
        call shift
        add hl,de
        ret

; The camera by place A of the four at this height. Carry: in a house.
place:  ld b,a
        ld a,(camn)
        add a,a
        add a,a
        add a,b                 ; 48 places of 4 bytes
        add a,a
        ld l,a
        ld h,0
        add hl,hl
        ld de,cams
        add hl,de
        ld a,(hl)
        ld (eye),a
        sub 4
        ld (limit),a
        inc hl
        ld a,(hl)
        ld (horizon),a
        inc hl
        ld a,(hl)
        ld (dist),a
        ld c,a
        inc hl
        ld a,(hl)
        ld (up),a
        ld a,(dirx)
        call umul
        ld b,2
        call shift
        ex de,hl
        ld hl,(carpos)
        or a
        sbc hl,de
        ld (camx),hl
        ld a,(dist)
        ld c,a
        ld a,(diry)
        call umul
        ld b,2
        call shift
        ex de,hl
        ld hl,(carpos+2)
        or a
        sbc hl,de
        ld (camy),hl
        ld ix,camx
        jp here

; What the board is to be told: where the eye is, 256 to a cell
sendpos:
        ld hl,(camx)
        call down3
        ld (posx),hl
        ld hl,(camy)
        call down3
        ld (posy),hl
        ret
down3:  ld b,3
dwn1:   srl h
        rr l
        djnz dwn1
        ret

;---------------------------------------------------------------------
; Flying, through anything but a house
;---------------------------------------------------------------------
fly:    ld a,(held)
        ld c,a
        ld hl,(flyang)
        ld de,512
        bit 3,c
        jr z,fly1
        add hl,de
fly1:   bit 2,c
        jr z,fly2
        or a
        sbc hl,de
fly2:   ld (flyang),hl
        call getdir
        ld a,d
        ld (dirx),a
        ld (mapdx),a
        ld a,e
        ld (diry),a
        ld (mapdy),a

        ld a,(flyspd)           ; -32 to 64, and it dies away by itself
        bit 0,c
        jr z,fly3
        cp 64
        jr z,fly6
        add a,2
        jr fly6
fly3:   bit 1,c
        jr z,fly4
        cp -32
        jr z,fly6
        sub 2
        jr fly6
fly4:   or a
        jr z,fly6
        jp m,fly5
        sub 2
        jr fly6
fly5:   add a,2
fly6:   ld (flyspd),a

        ld hl,FLYM*8
        ld (marg),hl
        ld ix,flyx
        ld a,(eye)              ; up and down, but not into a roof
        bit 6,c
        jr z,fly7
        cp HIGHEST
        jr nc,fly7
        add a,2
fly7:   bit 7,c
        jr z,fly9
        sub 2
        cp LOWEST
        jr c,fly8
        ld b,a
        sub 4
        ld (limit),a
        push bc
        call here
        pop bc
        ld a,b
        jr nc,fly9
fly8:   ld a,(eye)
fly9:   ld (eye),a
        sub 4
        ld (limit),a
        ld a,(eye)              ; the higher, the more we look down
        rrca
        rrca
        and 63
        ld b,a
        ld a,50
        sub b
        jr c,fly10
        cp 5
        jr nc,fly11
fly10:  ld a,5
fly11:  ld (horizon),a

        ld a,(flyspd)
        ld c,a
        ld a,(dirx)
        call mul
        call scale
        push hl
        ld a,(flyspd)
        ld c,a
        ld a,(diry)
        call mul
        call scale
        ex de,hl                ; DE along y
        pop hl                  ; HL along x
        ld a,(held)
        and $30
        jr z,fly13
        cp $30
        jr z,fly13
        cp $20                  ; X: to the right is (-y, x)
        ld a,(dirx)
        ld b,a
        ld a,(diry)
        jr z,fly12
        neg
        ld c,a
        ld a,b
        neg
        ld b,a
        ld a,c
fly12:  neg                     ; A along x, B along y
        push bc
        call addsx
        pop bc
        ex de,hl
        ld a,b
        call addsx
        ex de,hl
fly13:  push de
        call gox
        call c,halt_
        pop hl
        call goy
        call c,halt_
        ld hl,(flyx)
        ld (camx),hl
        ld a,h
        ld (mapx),a
        ld hl,(flyy)
        ld (camy),hl
        ld a,h
        ld (mapy),a
        jp sendpos
halt_:  xor a
        ld (flyspd),a
        ret

; HL += A, signed
addsx:  ld c,a
        rla
        sbc a,a
        ld b,a
        add hl,bc
        ret

;---------------------------------------------------------------------
; Sums
;---------------------------------------------------------------------
; D, E = the direction along x and y of the angle HL, 127 = 1.0. Keeps BC, HL
getdir: push hl
        ld a,h                  ; the top ten bits
        ld h,0
        add hl,hl
        add hl,hl
        ld l,h
        ld h,a
        ld d,a
        rlca
        rlca
        and 3
        ld h,a
        ld a,d
        add a,a
        add a,a
        or l
        ld l,a
        ld de,sine
        add hl,de
        ld e,(hl)
        inc h                   ; a quarter of a turn on
        ld d,(hl)
        pop hl
        ret

; HL = A * C, A signed and C not
umul:   ld e,a
        rla
        sbc a,a
        ld d,a
        ld hl,0
        ld b,8
uml1:   srl c
        jr nc,uml2
        add hl,de
uml2:   ex de,hl
        add hl,hl
        ex de,hl
        djnz uml1
        ret

; HL / 32 to the nearest, or what is left of a stop would creep, and
; HL / 2^B, rounding down. Keep DE.
scale:  ld bc,16
        add hl,bc
        ld b,5
shift:  sra h
        rr l
        djnz shift
        ret

;---------------------------------------------------------------------
; Houses. IX = a place: x and y. The margin is round it, the limit what
; height stops it.
;---------------------------------------------------------------------
; Carry if any corner is in a house
here:   ld l,(ix+0)
        ld h,(ix+1)
        call span
        ld c,h
        ld e,d
        ld l,(ix+2)
        ld h,(ix+3)
        call span               ; H, D rows, C, E columns
        ld b,h
        call cell
        ret c
        ld b,d
        call cell
        ret c
        ld c,e
        call cell
        ret c
        ld b,h
        jp cell

; H and D: the cells either side of HL. Keeps BC, E.
span:   push bc
        ld bc,(marg)
        push hl
        or a
        sbc hl,bc
        ld a,h
        rrca
        rrca
        rrca
        and 31
        ld d,a
        pop hl
        add hl,bc
        ld a,h
        rrca
        rrca
        rrca
        and 31
        ld h,a
        pop bc
        ret

; Go HL along x unless one of the two leading corners is in a house: carry
gox:    ld a,h
        or l
        ret z
        ld e,(ix+0)
        ld d,(ix+1)
        call lead
        ld c,a                  ; the column we would touch
        push de
        ld l,(ix+2)
        ld h,(ix+3)
        call span
        ld b,h
        call cell
        jr c,gox1
        ld b,d
        call cell
        jr c,gox1
        pop hl
        ld (ix+0),l
        ld (ix+1),h
        ret
gox1:   pop hl
        ret

goy:    ld a,h
        or l
        ret z
        ld e,(ix+2)
        ld d,(ix+3)
        call lead
        ld b,a
        push de
        ld l,(ix+0)
        ld h,(ix+1)
        call span
        ld c,h
        call cell
        jr c,gox1
        ld c,d
        call cell
        jr c,gox1
        pop hl
        ld (ix+2),l
        ld (ix+3),h
        ret

; DE = where HL takes us from DE, A = the cell our edge gets to first
lead:   ld a,h
        add hl,de
        ld d,h
        ld e,l
        ld bc,(marg)
        rla
        jr c,lea1
        add hl,bc
        jr lea2
lea1:   or a
        sbc hl,bc
lea2:   ld a,h
        rrca
        rrca
        rrca
        and 31
        ret

; Carry if the cell at column C, row B reaches the limit. Keeps the rest.
cell:   push hl
        call celladr
        ld a,(hl)
        add a,a
        add a,a
        add a,a
        add a,a
        ld hl,limit
        cp (hl)
        ccf
        pop hl
        ret

; HL = the cell at column C, row B
celladr:
        ld a,b                  ; row * 32 + column
        rrca
        rrca
        rrca
        ld l,a
        and 3
        add a,cmem/256
        ld h,a
        ld a,c
        xor l
        and 31
        xor l
        ld l,a
        ret

;---------------------------------------------------------------------
; The map, two pixels a cell: high houses full, low ones hatched
;---------------------------------------------------------------------
drawmap:
        ld b,31
drm1:   ld c,31
drm2:   call celladr
        ld a,(hl)
        and 15
        ld de,0
        jr z,drm3
        ld de,$8040
        cp 5
        jr c,drm3
        ld de,$c0c0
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

;---------------------------------------------------------------------
; What is under the window, on the hidden screen: ourselves on the map, and
; the figures. Each screen remembers where its own marker is.
;---------------------------------------------------------------------
hud:    ld a,(hidden)
        rlca
        ld hl,mark5
        jr nc,hud1
        ld hl,mark7
hud1:   push hl
        ld hl,newmark
        ld a,(mapx)
        rrca
        rrca
        and 63
        ld (hl),a
        ld c,a
        inc hl
        ld a,(mapy)
        rrca
        rrca
        and 63
        ld (hl),a
        ld b,a
        inc hl
        ld a,(mapdx)            ; and a dot in front
        call front
        add a,c
        and 63
        ld (hl),a
        inc hl
        ld a,(mapdy)
        call front
        add a,b
        and 63
        ld (hl),a
        pop hl
        push hl
        ld de,newmark           ; often it is where it was
        ld b,4
hud1c:  ld a,(de)
        cp (hl)
        jr nz,hud1d
        inc hl
        inc de
        djnz hud1c
        jr hud1e
hud1d:  pop hl
        push hl
        ld a,(hl)
        inc a
        call nz,marker          ; off; $FF is for not there yet
        pop de
        push de
        ld hl,newmark
        ld bc,4
        ldir
        pop hl
        push hl
        call marker
hud1e:  pop hl
        inc hl
        inc hl
        inc hl
        inc hl                  ; the speed that this screen shows

        ld a,(speed)            ; two to the unit: 6 cells a second is 124
        bit 7,a
        jr z,hud1a
        neg
hud1a:  add a,a
        cp (hl)
        jr z,hud1f
        ld (hl),a
        ld de,$5080+11
        ld b,'0'
        cp 100
        jr c,hud1b
        sub 100
        inc b
hud1b:  push af
        ld a,b
        call prchr
        pop af
        call num2

hud1f:  call count              ; the figures, for both screens in turn
        ld a,(dirty)
        or a
        ret z
        dec a
        ld (dirty),a
        ld a,(fps)
        ld de,$5040+12
        call num2
        ld a,(acc)
        ld de,$5021+11
        call num2
        ld a,(msec)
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
        call prchr
        ret

; Once a second: pictures a second, and the board's time for the last one
count:  ld hl,(ticks)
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
        ld (fps),a
        ld a,2
        ld (dirty),a
        ld a,(clocks+2)         ; tenths of a millisecond: 2800 clocks
        ld hl,(clocks)
        ld bc,4096              ; CLEAR's own
        or a
        sbc hl,bc
        sbc a,0
        ld bc,2800
        ld e,-1
cnt1:   inc e
        or a
        sbc hl,bc
        sbc a,0
        jr nc,cnt1
        ld a,e
        ld (msec),a
        ret

; XOR the marker whose four bytes are at HL: a block of four and the dot
marker: ld c,(hl)
        inc hl
        ld b,(hl)
        inc hl
        push hl
        call dot
        inc c
        call dot
        inc b
        call dot
        dec c
        call dot
        pop hl
        ld c,(hl)
        inc hl
        ld b,(hl)
; XOR one pixel of the map, C across and B down, joined at the edges
dot:    ld a,(hidden)
        ld h,a
        ld a,b
        and 7
        or $50
        or h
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

; A = (A * 3 + 64) / 128. Keeps BC, HL.
front:  push hl
        ld l,a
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
        pop hl
        ret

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
        ld a,(hidden)
        or d
        ld d,a
        ld h,0
        add hl,hl
        add hl,hl
        add hl,hl
        ld bc,$3c00
        add hl,bc
        rept 8
        ld a,(hl)
        ld (de),a
        inc l
        inc d
        endm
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

; The first screen, drawn before there is a hidden one
screen: ld a,(hidden)
        push af
        xor a
        ld (hidden),a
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
scr2:   ld (hl),$46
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
        jr z,scr4
        call print
        inc hl
        jr scr3
scr4:   ld a,(banks)
        or a
        ld hl,t_two
        jr nz,scr5
        ld hl,t_one
scr5:   ld de,$5001+10
        call print
        pop af
        ld (hidden),a
        ret

labels: dw $5001
        db "ZX3D CITY",0
        dw $5021
        db "ACCIDENTS",0
        dw $5041
        db "PICTURES/S",0
        dw $5061
        db "BOARD, MS",0
        dw $5081
        db "KM/H",0
        dw $50a1
        db "Q A SPEED O P STEER",0
        dw $50c1
        db "K M CAMERA SPACE SKID",0
        dw $50e1
        db "V FLY, THEN Z X ASIDE",0
        dw 0
ident:  db "Z3D"
blitall: db 0,31,0,127,0

ticks:  dw 0
lasttk: dw 0
chore:  db 4
todo:   db 1                    ; steps of driving for this picture
steptk: db 0                    ; and all there have been
clocks: ds 3
frames: db 0
banks:  db 0                    ; $80 if there are two screens
hidden: db 0                    ; $80 if the hidden one is at $C000
mark5:  db $ff,0,0,0,$ff
mark7:  db $ff,0,0,0,$ff
newmark: ds 4
dirty:  db 0
fps:    db 0
msec:   db 0
held:   db 0
held2:  db 0
washeld: db 0
mixed:  db 14                   ; bits 3-1 for BEAM
flying: db 0
limit:  db 0                    ; what reaches this stops us
marg:   dw 0
        if defined SIM
speed:  db 40
        else
speed:  db 0
        endif
steer:  db 0
grip:   db 0
head:   dw $c000                ; north
look:   dw $c000                ; the camera's
velx:   dw 0
vely:   dw 0
headx:  db 0
heady:  db 0
carpos: dw 9*2048+1024,14*2048
camx:   dw 0                    ; together, as a place
camy:   dw 0
camn:   db 3
try:    db 0
cut:    db 0
wait:   db 1
flyx:   dw 0                    ; together too
flyy:   dw 0
flyang: dw 0
flyspd: db 0
mapx:   db 0
mapy:   db 0
mapdx:  db 0
mapdy:  db 0
dist:   db 0                    ; from the camera to our car, 64 to a cell,
up:     db 0                    ; and how far below it
lamps:  db 0                    ; the brakes are on
simdone: db 0
simmark: db 0

; In the order CITY takes them
posx:   dw 0
posy:   dw 0
dirx:   db 0
diry:   db 0
eye:    db 0
horizon: db 0

        include "traffic.asm"
        include "scene.asm"

        ds $9600-$              ; an error if the code has grown past it
        include "city.inc"
        include "stuck.asm"

        ds $b800-$              ; in one page
objs:
        include "objs.inc"

        ds $b900-$              ; (n - 256)^2 / 4
squares:
        include "squares.inc"

        ds $be50-$              ; past the interrupt table, dirmat and order
t_two:  db "128K",0
t_one:  db "48K",0
t_none: db "NO ZX3D BOARD ON 103,111",0
t_old:  db "THIS BOARD IS TOO OLD: NEEDS 16",0

; In the high three bits, the colour of each of objs: in one page
inks:   db $60,$a0,$20,$80,$c0,$60,$a0,$80
        db $e0,$e0,$e0,$e0,$e0,$e0,$e0,$e0
        ds $bebe-$              ; an error if it has reached the jump

        end start
