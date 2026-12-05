; scene.asm - drawing the cars and the people; a part of city.asm
;
; Copyright (c) 2026 Sergey Potapov (potapov.sergey.77@gmail.com)

MAXSEE  equ 12                  ; drawn at once, ours included

; Between the interrupt table and its jump, nothing at first
dirmat  equ IMTAB+257           ; the matrices of the cars going each way
order   equ dirmat+4*9          ; what is drawn, the farthest first
ents    equ $5b00               ; nobody needs BASIC's variables any more

; What is to be drawn, 24 bytes, in the order draw wants them
ECAM    equ 0                   ; the matrix for PLACE,
EPOS    equ 2                   ; and the place
EMP     equ 8                   ; the thing's own matrix
ETAB    equ 10                  ; its sides
EBEAR   equ 12                  ; its bearing, 256 to the turn
ECLEAR  equ 13                  ; bit 0: nothing can stand in front of it;
                                ; its colour in the high three
EMAT    equ 14                  ; its matrix, if nobody else has the same

;---------------------------------------------------------------------
; What can be seen from here, and what the board has to be told. This is done
; while it draws the town: nothing goes out yet.
;---------------------------------------------------------------------
scene:  xor a
        ld (nsee),a
        ld (dmok),a
        ld (looked),a
        ld hl,ents
        ld (entp),hl
        ld hl,looks
        inc (hl)
        ld a,(horizon)
        sub 64
        ld (hz64),a
        ld a,(flying)
        or a
        ld hl,(look)
        jr z,scn1
        ld hl,(flyang)
scn1:   ld (vang),hl
        ld a,h                  ; the nearest of the four directions, and the
        add a,32                ; tangent and the secant of what is left
        ld l,a
        rlca
        rlca
        and 3
        ld (axis),a
        ld a,l
        and 63
        add a,a
        ld l,a
        ld h,0
        ld de,tans
        add hl,de
        ld a,(hl)
        ld (tan),a
        inc hl
        ld a,(hl)
        ld (sec),a
        ld hl,dirx              ; the greater part of our direction
        ld a,(axis)
        rra
        jr nc,scn1a
        inc hl
scn1a:  ld a,(hl)
        call abs_
        ld (major),a
        call eyemat

        ld a,(flying)
        or a
        jr nz,scn2
        call ours
        jr scn3
scn2:   ld hl,(carpos)          ; from the air we are like anybody else
        ld (self+OX),hl
        ld hl,(carpos+2)
        ld (self+OY),hl
        ld hl,(head)
        ld (self+OHEAD),hl
        ld ix,self
        call see
scn3:   ld ix,objs
        ld b,NOBJ
scn4:   push bc
        call see
        pop bc
        ld de,16
        add ix,de
        djnz scn4
        ld a,(looked)           ; all have been looked at: start again
        or a
        ret nz
        ld (next),a
        ret

; One thing, by eighths of a cell. D = how far it is along the nearest of the
; four directions, E = how far to the right of that.
see:    ld hl,camx+1
        ld a,(ix+OX+1)
        sub (hl)
        ld d,a
        ld hl,camy+1
        ld a,(ix+OY+1)
        sub (hl)
        ld e,a
        ld a,(axis)
        rra
        jr nc,see1
        ld h,d
        ld d,e
        ld l,a
        xor a
        sub h
        ld e,a
        ld a,l
see1:   rra
        jr nc,see2
        xor a
        sub d
        ld d,a
        xor a
        sub e
        ld e,a
; Left behind, or too far aside: 16 cells nearer. From -5.5 to 10.5 in front
; and 8 either way, with a bit to spare.
see2:   ld a,d
        add a,44
        ld a,(axis)
        jp m,see3
        ld a,e
        call abs_
        cp 67
        ld a,(axis)
        jr c,see4
        inc a
see3:   call across
        jp unseen
see4:   bit 7,d
        jp nz,unseen

; In front of the eye it is D + E*tan, aside E - D*tan, both by the secant;
; the window is two thirds either way
        ld a,(tan)
        ld c,a
        ld a,e
        push de
        call mul
        pop de
        add hl,hl
        ld a,h
        add a,d
        cp 6
        jp c,unseen
        cp 96                   ; or less than nothing
        jp nc,unseen
        ld (key),a
        ld a,(tan)
        ld c,a
        ld a,d
        push de
        call mul
        pop de
        add hl,hl
        ld a,e
        sub h
        jp pe,unseen
        call abs_
        ld b,a
        ld a,(key)
        ld c,a
        srl c
        srl c
        sub c
        add a,9
        cp b
        jp c,unseen
        ld a,(ix+OKIND)         ; a man seven cells off is not much
        cp 8
        jr c,see4b
        ld a,(key)
        cp 56
        jp nc,unseen
see4b:  ld a,(nsee)
        cp MAXSEE
        ret nc

; Is it behind a house? One of those in the window is looked at a picture.
        ld a,(flying)
        or a
        jr nz,see5
        ld a,(looked)
        or a
        jr nz,see4a
        ld a,(next)
        ld b,a
        ld a,ixl
        cp b
        jr c,see4a
        add a,16
        ld (next),a
        ld a,1
        ld (looked),a
        call sight
see4a:  ld a,(ix+OSEE)
        or a
        ret z

; It will be drawn. Where it is, in 64ths of a cell, the low 11 bits.
see5:   ld de,(entp)
        ld (entry),de
        ld hl,cmat
        ex de,hl
        ld (hl),e
        inc hl
        ld (hl),d
        inc hl
        ex de,hl
        ld l,(ix+OX)
        ld h,(ix+OX+1)
        ld bc,(camx)
        call rel
        ld l,(ix+OY)
        ld h,(ix+OY+1)
        ld bc,(camy)
        call rel
        ld hl,(height)
        ex de,hl
        ld (hl),e
        inc hl
        ld (hl),d
        inc hl                  ; at EMP
        ld a,(ix+OKIND)
        cp 8
        jr nc,see8
        push hl
        ld a,(ix+OKIND)         ; a car. At less than full speed its lamps
        add a,a                 ; are lit.
        ld b,a
        ld a,(ix+OSP)
        cp FULL
        ld a,b
        adc a,0
        ld (model),a
        ld a,(vang+1)
        ld b,a
        ld a,(ix+OHEAD+1)
        sub b
        ld (bear),a
        ld a,ixh                ; in a turn, or ourselves: its own matrix
        cp objs/256
        jr nz,see7
        ld a,(ix+OSTATE)
        or a
        jr nz,see7
        ld a,(ix+ODIR)          ; or one for all that go this way
        ld c,a
        ld b,a
        add a,a
        add a,a
        add a,a
        add a,c
        ld hl,dirmat
        add a,l
        ld l,a
        jr nc,see6
        inc h
see6:   inc b
        xor a
        scf
see6a:  rla
        djnz see6a
        ld b,a
        ld a,(dmok)             ; is there one yet?
        ld c,a
        and b
        jr nz,see6b
        ld a,c
        or b
        ld (dmok),a
        push hl
        push hl
        pop iy
        call headed
        pop hl
see6b:  ex de,hl
        pop hl
        ld (hl),e
        inc hl
        ld (hl),d
        jr see9
see7:   ld hl,(entry)
        ld de,EMAT
        add hl,de
        push hl
        push hl
        pop iy
        call headed
        pop de
        pop hl
        ld (hl),e
        inc hl
        ld (hl),d
        jr see9

see8:   ld de,mman              ; a man, always turned to us
        ld (hl),e
        inc hl
        ld (hl),d
        ld b,2                  ; lying, or in one of two steps
        ld a,(ix+OSTATE)
        or a
        jr nz,see8a
        ld a,(looks)
        add a,ixl
        rra
        rra
        rra
        and 1
        ld b,a
see8a:  ld a,(ix+OKIND)
        add a,b
        ld (model),a
        xor a
        ld (bear),a
see9:   inc hl                  ; at ETAB
        ex de,hl
        ld a,(model)
        ld l,a
        ld h,0
        add hl,hl
        ld bc,kinds
        add hl,bc
        ldi
        ldi
        ex de,hl
        ld a,(bear)
        ld (hl),a
        inc hl
        ld a,ixh
        cp objs/256
        ld a,$e0                ; we are white
        jr nz,see10
        ld a,ixl
        rrca
        rrca
        rrca
        rrca
        add a,inks & 255
        ld e,a
        ld d,inks/256
        ld a,(de)
see10:  ld (hl),a
        ld a,(flying)
        or a
        jr nz,enter
        ld a,(ix+OSEE)
        cp 3
        jr nz,enter
        inc (hl)

; The entry goes into the list at the distance key, the farthest first
enter:  ld hl,(entry)
        ex de,hl
        ld hl,24
        add hl,de
        ld (entp),hl
        ld hl,nsee
        ld c,(hl)
        inc (hl)
        ld hl,order
        ld a,c
        or a
        jr z,ent4
        add a,a                 ; three bytes: where it is, its distance
        add a,c
        add a,l
        ld l,a
        jr nc,ent1
        inc h
ent1:   push de
        ld b,c
        ld a,(key)
ent2:   dec hl
        cp (hl)
        jr c,ent3               ; that is farther, so we go after it
        push bc
        ld d,h
        ld e,l
        inc de
        inc de
        inc de
        ldd
        ldd
        ldd
        inc hl
        pop bc
        djnz ent2
        pop de
        jr ent4
ent3:   inc hl
        pop de
ent4:   ld (hl),e
        inc hl
        ld (hl),d
        inc hl
        ld a,(key)
        ld (hl),a
        ret

unseen: ld (ix+OSEE),5          ; it may come out half hidden
        ret

; (HL - BC) / 32 at DE, the low 11 bits in two bytes
rel:    or a
        sbc hl,bc
        ld a,h
        add hl,hl
        add hl,hl
        add hl,hl
        ex de,hl
        ld (hl),d
        inc hl
        rlca
        rlca
        rlca
        ld (hl),a
        inc hl
        ex de,hl
        ret

; The matrix at IY of the car at IX
headed: ld l,(ix+OHEAD)
        ld h,(ix+OHEAD+1)
        ld de,(vang)
        or a
        sbc hl,de
; The matrix at IY of something turned by HL against us: widened by a half, as
; the town's lens is that much longer than the triangles', and sloped to the
; town's horizon
turned: call getdir             ; D = cosine, E = sine
        ld a,d
        ld (cs),a
        ld a,e
        ld (sn),a
        ld (iy+1),0
        ld (iy+4),96
        ld (iy+7),0
        ld a,(sn)
        call three4
        ld (iy+2),a
        ld a,(cs)
        call three4
        ld (iy+0),a
        ld a,(sn)
        call half
        neg
        ld (iy+6),a
        ld a,(cs)
        call half
        ld (iy+8),a
        ld a,(hz64)
        neg
        ld c,a
        ld a,(sn)
        call mul
        ld (iy+3),h
        ld a,(hz64)
        ld c,a
        ld a,(cs)
        call mul
        ld (iy+5),h
        ret

; The matrix that turns a place in the town into one before the eye
eyemat: ld iy,cmat
        ld a,(diry)
        call three4
        neg
        ld (iy+0),a
        ld a,(dirx)
        call three4
        ld (iy+1),a
        ld a,(hz64)
        ld c,a
        ld a,(dirx)
        call mul
        ld (iy+3),h
        ld a,(hz64)
        ld c,a
        ld a,(diry)
        call mul
        ld (iy+4),h
        ld a,(dirx)
        call half
        ld (iy+6),a
        ld a,(diry)
        call half
        ld (iy+7),a
        ld a,(eye)              ; four to a 16th of a storey
        ld l,a
        ld h,0
        add hl,hl
        add hl,hl
        ld (height),hl
        ret

; A / 2 and A * 3 / 4, signed, to the nearest
half:   sra a
        adc a,0
        ret
three4: ld l,a
        rla
        sbc a,a
        ld h,a
        ld d,h
        ld e,l
        add hl,hl
        add hl,de
        inc hl
        inc hl
        sra h
        rr l
        sra h
        rr l
        ld a,l
        ret

; Our own car, from the camera that goes with it: right in front of us, so
; that it does not shake against the window
ours:   ld hl,(entp)
        ld (entry),hl
        ld de,idmat
        ld (hl),e
        inc hl
        ld (hl),d
        inc hl
        ld (hl),0
        inc hl
        ld (hl),0
        inc hl
        ex de,hl
        ld a,(up)               ; by three halves
        ld l,a
        rla
        sbc a,a
        ld h,a
        ld b,h
        ld c,l
        sra b
        rr c
        add hl,bc
        ex de,hl
        ld (hl),e
        inc hl
        ld a,d
        ld (hl),a
        inc hl
        ld a,(dist)
        ld (hl),a
        inc hl
        ld (hl),0
        inc hl                  ; at EMP
        ex de,hl
        ld hl,(entry)
        ld bc,EMAT
        add hl,bc
        push hl
        pop iy
        ex de,hl
        ld (hl),e
        inc hl
        ld (hl),d
        inc hl                  ; at ETAB
        ld de,kown_0
        ld a,(lamps)
        or a
        jr z,our1
        ld de,kown_1
our1:   ld (hl),e
        inc hl
        ld (hl),d
        inc hl
        ex de,hl
        ld hl,(head)
        ld bc,(vang)
        or a
        sbc hl,bc
        ld a,h
        ld (de),a
        inc de
        ld a,$e0                ; we go round corners before the camera does
        ld (de),a
        call turned
        ld a,(dist)             ; in eighths of a cell, by the secant
        rrca
        rrca
        rrca
        and 31
        push af
        ld c,a
        ld a,(sec)
        call mul
        add hl,hl
        pop af
        add a,h
        ld (key),a
        jp enter

; Are its sides in sight of us? 4, 8 or 16 steps along the line over the map.
sight:  ld bc,$0302
        ld a,(key)
        cp 24
        jr c,sgt0
        ld bc,$0703
        cp 48
        jr c,sgt0
        ld bc,$0f04
sgt0:   ld (steps),bc
        ld a,(ix+OKIND)         ; 1650 or 500 to either side of it: more than
        cp 8                    ; it has, as it is not looked at every time
        ld c,13
        jr c,sgt1
        ld c,4
sgt1:   push bc
        ld a,(diry)
        neg
        call mul
        ld (reachx),hl
        pop bc
        ld a,(dirx)
        call mul
        ld (reachy),hl
        ld (ix+OSEE),0
        call line
        jr c,sgt2
        set 0,(ix+OSEE)
sgt2:   ld hl,0
        ld de,(reachx)
        or a
        sbc hl,de
        ld (reachx),hl
        ld hl,0
        ld de,(reachy)
        or a
        sbc hl,de
        ld (reachy),hl
        call line
        ret c
        set 1,(ix+OSEE)
        ret

; Carry if there is a house between us and the place reach from its middle
line:   ld l,(ix+OX)
        ld h,(ix+OX+1)
        ld de,(reachx)
        add hl,de
        ld de,(camx)
        or a
        sbc hl,de
        ld a,(steps)
        ld b,a
        call shift
        push hl
        ld l,(ix+OY)
        ld h,(ix+OY+1)
        ld de,(reachy)
        add hl,de
        ld de,(camy)
        or a
        sbc hl,de
        ld a,(steps)
        ld b,a
        call shift
        ex de,hl
        ld hl,(camy)
        exx
        pop de
        ld hl,(camx)
        ld a,(steps+1)
        ld b,a
lin3:   add hl,de
        ld a,h
        rrca
        rrca
        rrca
        and 31
        ld c,a
        exx
        add hl,de
        ld a,h
        exx
        push hl
        ld l,a
        add a,a
        add a,a
        and $e0
        or c
        ld c,a
        ld a,l
        rlca
        rlca
        and 3
        add a,cmem/256
        ld h,a
        ld l,c
        ld a,(hl)
        pop hl
        and 15
        jr nz,lin4
        djnz lin3
        ret                     ; no carry since the AND
lin4:   scf
        ret

;---------------------------------------------------------------------
; Draw them, the farthest first. After one that may be partly behind a house
; the houses in front of it are drawn once more, but those at about the
; same distance share that.
;---------------------------------------------------------------------
draw:   ld a,(nsee)
        or a
        ret z
        ld b,a
        ld hl,order
        xor a
        ld (due),a
drw1:   push bc
        ld e,(hl)
        inc hl
        ld d,(hl)
        inc hl
        ld a,(hl)               ; the distance
        inc hl
        push hl
        ld (key),a
        ld b,a
        ld a,(due)
        or a
        jr z,drw2
        sub 3
        jr c,drw2
        cp b
        call nc,hide
drw2:   ex de,hl
        ld e,(hl)
        inc hl
        ld d,(hl)
        inc hl
        push hl
        ex de,hl
        call hwwait
        ld a,C_MATR
        out (P_CMD),a
        ld bc,10*256+P_DATA
        otir
        pop hl
        ld a,C_PLACE
        out (P_CMD),a
        ld b,6
        otir
        ld e,(hl)
        inc hl
        ld d,(hl)
        inc hl
        ld a,C_MATR             ; PLACE is long done
        out (P_CMD),a
        ex de,hl
        ld b,9
        otir
        ex de,hl
        ld e,(hl)
        inc hl
        ld d,(hl)
        inc hl
        ld a,(hl)
        ld (bear),a
        inc hl
        ld a,C_SHADE            ; its colour
        out (P_CMD),a
        ld a,(hl)
        out (P_DATA),a
        ex de,hl
        rra
        jr c,drw3
        ld a,(key)
        ld (due),a
drw3:   call sides
        pop hl
        pop bc
        djnz drw1
        ld a,(due)
        or a
        ret z
; The houses nearer than due: eighths of a cell by the secant, which a product
; with the greater part of our direction takes out again; HIDE has 5.4 to a
; cell. Keeps DE.
hide:   push de
        ld a,(major)
        ld c,a
        ld a,(due)
        call mul
        ld a,h
        srl a
        srl a
        ld l,a
        srl a
        add a,l
        add a,h
        ld c,a
        call hwwait
        ld a,C_HIDE
        out (P_CMD),a
        ld a,c
        out (P_DATA),a
        xor a
        ld (due),a
        call work               ; the Z80 has nothing else to do
        pop de
        ret

; The sides of it that are turned to us, from the table at HL. Each is the
; first bearing it can be seen at and how many more, then what LIST wants.
sides:  ld a,(bear)
        sub (hl)
        inc hl
        ld b,a
        ld a,(hl)
        inc hl
        ld e,(hl)
        inc hl
        ld d,(hl)
        inc hl
        ld c,(hl)
        inc hl
        inc c
        dec c
        ret z
        cp b
        jr c,sides
        call hwwait
        ld a,C_LIST
        out (P_CMD),a
        ld a,e
        out (P_DATA),a
        ld a,d
        out (P_DATA),a
        ld a,c
        out (P_DATA),a          ; and it takes the bus
        jr sides

;---------------------------------------------------------------------
; HL = A * C, both signed: ((A+C)^2 - (A-C)^2) / 4, from a table. A byte of
; -128 is as good as any.
;---------------------------------------------------------------------
mul:    xor 128
        ld b,a
        ld a,c
        xor 128
        ld e,a
        add a,b
        ld l,a
        ld a,squares/256
        adc a,0
        ld h,a
        ld a,b
        sub e
        ld e,a
        ld a,squares/256+1
        sbc a,0
        ld d,a
        ld a,(de)
        ld c,a
        ld a,(hl)
        sub c
        ld b,a
        inc h
        inc h
        inc d
        inc d
        ld a,(de)
        ld c,a
        ld a,(hl)
        sbc a,c
        ld h,a
        ld l,b
        ret

vang:   dw 0                    ; where we look
axis:   db 0                    ; the nearest of 0 east to 3 north
tan:    db 0                    ; of the rest, 127 = 1
major:  db 0
sec:    db 0                    ; less 1, 128 = 1
hz64:   db 0                    ; the horizon, from the middle
height: dw 0                    ; the eye, 64 to a cell
looks:  db 0                    ; counts pictures
looked: db 0                    ; sight has been called for this one
next:   db 0                    ; from which object on it may be
steps:  dw 0                    ; its shift, and how many less one
reachx: dw 0
reachy: dw 0
key:    db 0                    ; the distance
due:    db 0                    ; the last one drawn wants HIDE
bear:   db 0
model:  db 0
cs:     db 0
sn:     db 0
dmok:   db 0                    ; which of dirmat are good
cmat:   db 0,0,0, 0,0,96, 0,0,0, 0      ; for PLACE
idmat:  db 64,0,0, 0,64,0, 0,0,64, 0
mman:   db 96,0,0, 0,96,0, 0,0,0
nsee:   db 0
entry:  dw 0
entp:   dw 0
self:   ds 16                   ; ourselves as one of them, from the air
