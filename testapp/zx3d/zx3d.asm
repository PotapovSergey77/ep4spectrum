; zx3d.asm - test of the ZX3D accelerator
;
; Copyright (c) 2026 Sergey Potapov (potapov.sergey.77@gmail.com)
;
; Runs on a 48K or a 128K. Three things, in order:
;
;   1. is the board there (IDENT)
;   2. does it get the right answers - the same vertices and the same
;      wireframe cube are done by the Z80 and by the board, and compared
;      number for number and byte for byte; then the board copies its own
;      picture to the screen by DMA, and that is compared as well
;   3. how much faster is it - both are timed against the 50Hz interrupt
;
; and then the solid cube turns until SPACE is pressed, which starts over.
; Where the board can do DMA that copy starts at the interrupt and keeps
; ahead of the beam: one picture a frame, with no tearing.
; With no board fitted the CPU's own figures are still measured.
;
; The comparison is fair where it can be: the CPU draws into a buffer and
; copies it up with unrolled LDI, the board's picture comes up with
; unrolled INI, and those cost the same 16 T-states a byte. The DMA column
; is the same cube with the copy done by the board.
;
; Build:  pasmo --tapbas zx3d.asm zx3d.tap

P_DATA  equ $67
P_CMD   equ $6f

C_IDENT equ 0
C_MATR  equ 1
C_SHADE equ 2
C_CLEAR equ 3
C_READ  equ 4
C_RES   equ 5
C_CYC   equ 6
C_BLIT  equ 7
C_POINT equ 8
C_LINES equ 9
C_TRIS  equ 10

DIST    equ 176                 ; viewer to the cube's centre

; Work areas, all page aligned
QST     equ $a000               ; n*n/4: low bytes 512, high bytes 512
SINE    equ $a400               ; 256 bytes, signed, 64 = 1.0
BUF     equ $a800               ; 128x128 pixels, 16 bytes a line
IMTAB   equ $b100
IMJP    equ $b2b2

; The bench shortens the runs; real hardware needs them long enough for
; a 50Hz clock to measure.
        if defined SIM
NMATH   equ 2
NFRAME  equ 2
NVCPU   equ 1
NVHW    equ 1
NCUBE   equ 4
        else
NMATH   equ 8                   ; matrices, 32 vertices each
NFRAME  equ 16                  ; cube frames compared
NVCPU   equ 4                   ; vertices timed, in 256s
NVHW    equ 32
NCUBE   equ 64                  ; cubes timed
        endif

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
        call mktabs
        ei

again:  ld hl,0
        ld (angles),hl
        ld hl,$1234
        ld (seed),hl
        call screen
        call probe
        call nc,checks
        call speeds

; Turn the cube until SPACE
demo:   ld a,(present)
        or a
        ld hl,cpucube
        jr z,demo1
        ld a,(hasdma)
        or a
        jr z,demo0
        ld hl,dmasync
        ld (copier),hl
demo0:  ld hl,hwsolid
demo1:  call callhl
        if defined SIM
        ld a,1
        ld (simdone),a
        endif
        ld a,$7f
        in a,($fe)
        rra
        jr c,demo
        jr again

callhl: jp (hl)

isr:    push hl
        ld hl,(ticks)
        inc hl
        ld (ticks),hl
        pop hl
        ei
        ret

;---------------------------------------------------------------------
; 1. Is it there?  Carry set if not.
;---------------------------------------------------------------------
probe:  ld de,$5000+13
        ld hl,inicopy
        ld (copier),hl
        xor a
        ld (present),a
        ld (hasdma),a
        ld a,C_IDENT
        out (P_CMD),a
        ld hl,ident
        ld b,3
probe1: in a,(P_DATA)
        cp (hl)
        jr nz,absent
        inc hl
        djnz probe1
        in a,(P_DATA)           ; version
        push af
        ld a,1
        ld (present),a
        ld hl,t_found
        call print
        pop af
        cp 2                    ; DMA came with version 2
        push af
        sbc a,a
        inc a
        ld (hasdma),a
        pop af
        add a,'0'
        call prchr
        or a
        ret
absent: ld hl,t_none
        call print
        scf
        ret

;---------------------------------------------------------------------
; 2. Are its answers right?
;---------------------------------------------------------------------
checks: ld de,$5000+32*1
        ld hl,t_math
        call print
        push de                 ; where the verdict goes
        call ckmath
        pop de
        call verdict
        ld de,$5000+32*2
        ld hl,t_rast
        call print
        push de
        call ckrast
        pop de
        call verdict
        ld a,(hasdma)
        or a
        ret z
        ld de,$5000+32*3
        ld hl,t_dma
        call print
        push de
        call ckdma
        pop de
        ; fall through

; HL = number of mismatches
verdict:
        ld a,h
        or l
        jr z,allok
        xor a
        call prnum
        ld hl,t_bad
        jp print
allok:  ld hl,t_ok
        jp print

; Random vertices through both, sx, sy and depth compared
ckmath: ld hl,0
        ld (errs),hl
        ld b,NMATH
ckm1:   push bc
        call random
        ld (angles),hl
        call matrix
        call hwmatr
        ld b,32
ckm2:   push bc
        ld hl,vtx               ; x,y,z in -45..45, so that the CPU's
        ld b,3                  ; eight-bit figures cannot overflow
ckm3:   push hl
ckm4:   call random
        ld a,h
        and 127
        cp 91
        jr nc,ckm4
        pop hl
        add a,128-45
        ld (hl),a
        inc hl
        djnz ckm3
        ld ix,bmat
        ld iy,vtx
        call xform              ; D,E = screen, A = depth
        ld (want+2),a
        ld a,d
        add a,64                ; buffer to window
        ld (want),a
        ld a,e
        ld (want+1),a
        call hwpoint
        ld hl,want
        ld b,3
ckm5:   in a,(P_DATA)
        cp (hl)
        jr nz,ckmbad
        inc hl
        djnz ckm5
        jr ckm6
ckmbad: ld hl,(errs)
        inc hl
        ld (errs),hl
ckm6:   pop bc
        djnz ckm2
        pop bc
        djnz ckm1
        ld hl,(errs)
        ret

; The wireframe cube, drawn by both and compared byte for byte
ckrast: ld hl,0
        ld (errs),hl
        ld (angles),hl
        ld b,NFRAME
ckr1:   push bc
        call cpudraw
        call cpucopy            ; so the picture being checked is seen
        call hwmatr
        call hwdraw
        call hwread
        ld hl,BUF
        ld bc,2048
ckr2:   in a,(P_DATA)
        xor (hl)
        jr z,ckr3
        push hl
        ld hl,(errs)
        inc hl
        ld (errs),hl
        pop hl
ckr3:   inc hl
        dec bc
        ld a,b
        or c
        jr nz,ckr2
        ld hl,(angles)          ; big steps: cover many slopes
        ld de,$1d0b
        add hl,de
        ld (angles),hl
        pop bc
        djnz ckr1
        ld hl,(errs)
        ret

; The whole 256x128 window by DMA, at once and at the interrupt by turns,
; and the screen against what the port says
ckdma:  ld hl,0
        ld (errs),hl
        ld b,NFRAME
ckd1:   push bc
        call matrix
        call hwmatr
        call hwdraw
        call hwwait
        ld a,C_BLIT
        out (P_CMD),a
        ld hl,blitall
        ld bc,$0500+P_DATA
        otir
        pop bc
        push bc
        ld a,b
        and 1
        or $40
        out (P_DATA),a          ; starts here
        call hwwait
        ld a,C_READ
        out (P_CMD),a
        xor a
        out (P_DATA),a
        ld a,31
        out (P_DATA),a
        ld hl,$4000
ckd2:   ld b,32
ckd3:   in a,(P_DATA)
        cp (hl)
        jr z,ckd4
        push hl
        ld hl,(errs)
        inc hl
        ld (errs),hl
        pop hl
ckd4:   inc l
        djnz ckd3
        ld a,l                  ; back along the line and one down
        sub 32
        ld l,a
        inc h
        ld a,h
        and 7
        jr nz,ckd2
        ld a,l
        add a,32
        ld l,a
        jr c,ckd5
        ld a,h
        sub 8
        ld h,a
ckd5:   ld a,h
        cp $50
        jr nz,ckd2
        ld hl,(angles)
        ld de,$1d0b
        add hl,de
        ld (angles),hl
        pop bc
        djnz ckd1
        ld hl,(errs)
        ret

;---------------------------------------------------------------------
; 3. How fast is it?
;---------------------------------------------------------------------
speeds: ld de,$5000+32*4
        ld hl,t_head
        call print

        ld de,$5000+32*5
        ld hl,t_vtx
        call print
        ld hl,cpuvtx            ; vertices a second
        ld b,NVCPU
        call timed
        ld a,NVCPU*50/256       ; vertices * 50, over the ticks
        ld hl,256*(NVCPU*50 and 255)
        call rate
        call prnum
        ld a,(present)
        or a
        jr z,spd1
        ld de,$5000+32*5+18
        ld hl,hwvtx
        ld b,NVHW
        call timed
        ld a,NVHW*50/256
        ld hl,256*(NVHW*50 and 255)
        call rate
        call prnum

spd1:   ld de,$5000+32*6
        ld hl,t_cube
        call print
        ld hl,0
        ld (angles),hl
        ld hl,cpucube           ; frames a second, times ten
        ld b,NCUBE
        call timed
        xor a
        ld hl,NCUBE*500
        call rate
        call prdec1
        ld a,(present)
        or a
        ret z
        ld de,$5000+32*6+18
        ld hl,hwcube
        call cubes
        ld de,$5000+32*7
        ld hl,t_solid
        call print
        ld de,$5000+32*7+18
        ld hl,hwsolid
        call cubes
        ld a,(hasdma)
        or a
        ret z
        ld hl,dmacopy           ; and both again with the board copying
        ld (copier),hl
        ld de,$5000+32*6+24
        ld hl,hwcube
        call cubes
        ld de,$5000+32*7+24
        ld hl,hwsolid
        ; fall through

; Time NCUBE cubes drawn by HL and print them a second at DE
cubes:  push hl
        ld hl,0
        ld (angles),hl
        pop hl
        ld b,NCUBE
        call timed
        xor a
        ld hl,NCUBE*500
        call rate
        jp prdec1

; Call HL B times and leave the 50Hz ticks it took in BC. DE is kept.
timed:  push de
        ld (tjob+1),hl
        ei
        halt
        ld hl,0
        ld (ticks),hl
        ld a,1
        ld (simmark),a          ; a mark for the bench
timed1: push bc
tjob:   call 0
        pop bc
        djnz timed1
        ld bc,(ticks)
        xor a
        ld (simmark),a
        ld a,b
        or c
        jr nz,timed2
        inc c
timed2: pop de
        ret

; A:HL / BC -> A:HL
rate:   push de
        ex de,hl
        ld hl,0
        ld (rtop),a
        ld a,24
rate1:  push af
        sla e
        rl d
        ld a,(rtop)
        rla
        ld (rtop),a
        adc hl,hl
        jr c,rate2
        or a
        sbc hl,bc
        jr nc,rate3
        add hl,bc
        jr rate4
rate2:  or a
        sbc hl,bc
rate3:  inc e
rate4:  pop af
        dec a
        jr nz,rate1
        ex de,hl
        ld a,(rtop)
        pop de
        ret

; Print HL as a number with one decimal place
prdec1: ld (prval),hl
        push de
        ld bc,10
        xor a
        call rate               ; HL = whole, remainder is lost
        pop de
        push hl
        call prnum0
        pop hl
        push de
        ex de,hl                ; remainder = number - 10 * whole
        ld h,d
        ld l,e
        add hl,hl
        add hl,hl
        add hl,de
        add hl,hl
        ex de,hl
        ld hl,(prval)
        or a
        sbc hl,de
        ld a,l
        add a,'0'
        pop de
        push af
        ld a,'.'
        call prchr
        pop af
        jp prchr

;---------------------------------------------------------------------
; The board's side
;---------------------------------------------------------------------
hwwait: in a,(P_CMD)
        rlca
        jr c,hwwait
        ret

; Send the matrix. Nothing is drawing when this is called.
hwmatr: call hwwait
        ld a,C_MATR
        out (P_CMD),a
        ld hl,smat
        ld bc,$0900+P_DATA
        otir
        ld a,DIST
        out (P_DATA),a
        ret

; One vertex, biased, from vtx; leaves the result ready to read
hwpoint:
        ld a,C_POINT
        out (P_CMD),a
        ld hl,vtx
        ld b,3
hwp1:   ld a,(hl)
        sub 128
        out (P_DATA),a
        inc hl
        djnz hwp1
        call hwwait
        ld a,C_RES
        out (P_CMD),a
        ret

; The twelve edges into an empty frame buffer
hwdraw: ld a,C_CLEAR
        out (P_CMD),a
        call hwwait
        ld a,C_LINES
        out (P_CMD),a
        ld hl,hwlines
        ld de,12
        ld c,P_DATA
hwd1:   outi
        outi
        outi
        outi
        outi
        outi
hwd2:   in a,(P_CMD)
        rlca
        jr c,hwd2
        dec e
        jr nz,hwd1
        ret

; Point the read port at the middle 16 columns
hwread: call hwwait
        ld a,C_READ
        out (P_CMD),a
        ld a,8
        out (P_DATA),a
        ld a,23
        out (P_DATA),a
        ret

hwcube: call matrix
        call hwmatr
        call hwdraw
        call copy
        jp turn

hwsolid:
        call matrix
        call hwmatr
        ld a,C_CLEAR
        out (P_CMD),a
        ld hl,hwfaces
        ld e,6
hws1:   call hwwait
        ld a,C_SHADE
        out (P_CMD),a
        ld c,P_DATA
        outi
        ld a,C_TRIS
        out (P_CMD),a
        ld d,2
hws2:   outi
        outi
        outi
        outi
        outi
        outi
        outi
        outi
        outi
hws3:   in a,(P_CMD)
        rlca
        jr c,hws3
        dec d
        jr nz,hws2
        dec e
        jr nz,hws1
        call copy
        jp turn

; The finished picture to the screen, whichever way is chosen
copy:   ld hl,(copier)
        jp (hl)
inicopy:
        call hwread
        jp hwcopy
dmasync:
        ld e,$41                ; from the next interrupt
        jr dma1
dmacopy:
        ld e,$40                ; now
dma1:   call hwwait
        ld a,C_BLIT
        out (P_CMD),a
        ld hl,blitmid
        ld bc,$0500+P_DATA
        otir
        ld a,e
        out (P_DATA),a
        ret

; 256 vertices there and back
hwvtx:  call hwwait
        ld de,256
hwv1:   ld hl,hwlines
        ld a,C_POINT
        out (P_CMD),a
        ld c,P_DATA
        outi
        outi
        outi
hwv2:   in a,(P_CMD)
        rlca
        jr c,hwv2
        ld a,C_RES
        out (P_CMD),a
        ld hl,want
        ini
        ini
        dec de
        ld a,d
        or e
        jr nz,hwv1
        ret

;---------------------------------------------------------------------
; The CPU's side
;---------------------------------------------------------------------
cpuvtx: ld b,0
cpuv1:  push bc
        ld ix,bmat
        ld iy,cubev
        call xform
        pop bc
        djnz cpuv1
        ret

cpucube:
        call cpudraw
        call cpucopy
        ; fall through

turn:   ld hl,(angles)
        ld de,$0302
        add hl,de
        ld (angles),hl
        ret

; Rotate, project and draw the cube into BUF
cpudraw:
        call matrix
        ld (svsp),sp            ; clear by PUSH. An interrupt here puts
        ld sp,BUF+2048          ; its return address below SP, where the
        ld de,0                 ; next PUSH or the slack under BUF takes it
        ld b,64
cpd1:   push de
        push de
        push de
        push de
        push de
        push de
        push de
        push de
        push de
        push de
        push de
        push de
        push de
        push de
        push de
        push de
        djnz cpd1
        ld sp,(svsp)

        ld ix,bmat
        ld iy,cubev
        ld hl,scr
        ld b,8
cpd2:   push bc
        push hl
        call xform
        pop hl
        ld (hl),d
        inc hl
        ld (hl),e
        inc hl
        ld bc,3
        add iy,bc
        pop bc
        djnz cpd2

        ld hl,edges
        ld b,12
cpd3:   push bc
        ld a,(hl)
        inc hl
        ld e,(hl)
        inc hl
        push hl
        ld hl,scr
        add a,l
        ld l,a
        ld b,(hl)
        inc l
        ld c,(hl)
        ld a,e
        ld hl,scr
        add a,l
        ld l,a
        ld d,(hl)
        inc l
        ld e,(hl)
        call line
        pop hl
        pop bc
        djnz cpd3
        ret

; The rotation, from the two angles:
;
;      cb   sa*sb   ca*sb
;       0      ca     -sa
;     -sb   sa*cb   ca*cb
;
; smat gets it signed, for the board, and bmat biased, for our multiply
matrix: ld hl,(angles)          ; L = a, H = b
        ld e,h
        ld h,SINE/256
        ld a,(hl)
        ld (sa),a
        ld a,l
        add a,64
        ld l,a
        ld a,(hl)
        ld (ca),a
        ld l,e
        ld a,(hl)
        ld (sb),a
        ld a,l
        add a,64
        ld l,a
        ld a,(hl)
        ld (cb_),a
        ld (smat),a
        xor a
        ld (smat+3),a
        ld a,(ca)
        ld (smat+4),a
        ld a,(sa)
        neg
        ld (smat+5),a
        ld a,(sb)
        neg
        ld (smat+6),a
        ld bc,(sa)              ; C = sa, B = ca
        ld a,(sb)
        call smul
        ld (smat+1),a
        ld bc,(sa)
        ld c,b
        ld a,(sb)
        call smul
        ld (smat+2),a
        ld bc,(sa)
        ld a,(cb_)
        call smul
        ld (smat+7),a
        ld bc,(sa)
        ld c,b
        ld a,(cb_)
        call smul
        ld (smat+8),a
        ld hl,smat
        ld de,bmat
        ld b,9
mtx1:   ld a,(hl)
        xor 128
        ld (de),a
        inc hl
        inc de
        djnz mtx1
        ret

; A * C, both signed, 64 = 1.0
smul:   xor 128
        ld b,a
        ld a,c
        xor 128
        ld c,a
        ld a,b
        call mul
        add hl,hl
        add hl,hl
        ld a,h
        ret

; HL = (A-128) * (C-128), by quarter squares:
;     a*b = ((a+b)^2)/4 - ((a-b)^2)/4
; The table holds (i-256)^2/4 for i = 0..511, and both the biased sum and
; the biased difference plus 256 are indexes into it as they stand.
mul:    ld b,a
        sub c
        ld l,a
        ld a,QST/256+1
        sbc a,0
        ld h,a
        ld e,(hl)
        inc h
        inc h
        ld d,(hl)
        ld a,b
        add a,c
        ld l,a
        ld a,QST/256
        adc a,0
        ld h,a
        ld a,(hl)
        inc h
        inc h
        ld h,(hl)
        ld l,a
        or a
        sbc hl,de
        ret

; Rotate and project the vertex at IY (biased) by the matrix at IX
; (biased). D,E = screen x,y in the 128x128 buffer, A = depth.
row     macro k
        ld c,(ix+k)
        ld a,(iy+0)
        call mul
        push hl
        ld c,(ix+k+1)
        ld a,(iy+1)
        call mul
        pop de
        add hl,de
        push hl
        ld c,(ix+k+2)
        ld a,(iy+2)
        call mul
        pop de
        add hl,de
        add hl,hl               ; >> 6 is << 2 and take the high byte
        add hl,hl
        endm

xform:  row 6
        ld a,h
        add a,DIST
        ld (depth),a
        row 0
        ld a,h
        ld (tmpx),a
        row 3
        ld a,(depth)
        ld c,a
        ld a,h
        call proj
        ld e,a
        ld a,(tmpx)
        call proj
        ld d,a
        ld a,c
        ret

; A = 64 + A*128/C, A signed, rounding towards zero. Keeps C and E.
proj:   ld h,a
        or a
        jp p,proj1
        neg
proj1:  ld l,0
        srl a
        rr l                    ; A:L = |A| * 128
        ld b,8
proj2:  sla l
        rla
        jr c,proj3
        cp c
        jr c,proj4
proj3:  sub c
        inc l
proj4:  djnz proj2
        ld a,l
        bit 7,h
        jr z,proj5
        neg
proj5:  add a,64
        ret

; Line from B,C to D,E in BUF. Bresenham, the same steps in the same
; order as the board takes them, which is what lets the two be compared.
line:   ld a,c                  ; address = BUF + y*16 + x/8
        rrca
        rrca
        rrca
        rrca
        ld h,a
        and $f0
        ld l,a
        ld a,h
        and $0f
        add a,BUF/256
        ld h,a
        ld a,b
        rrca
        rrca
        rrca
        and $0f
        or l
        ld l,a
        push hl

        ld a,d                  ; |dx| in D, and which way
        sub b
        ld hl,$2309             ; inc hl / rrc c
        jr nc,line1
        neg
        ld hl,$2b01             ; dec hl / rlc c
line1:  ld d,a
        ld a,l
        ld (lnx1+1),a
        ld (lny1+1),a
        ld a,h
        ld (lnx2),a
        ld (lny2),a

        ld a,e                  ; |dy| in E
        sub c
        ld hl,$0010
        jr nc,line2
        neg
        ld hl,$fff0
line2:  ld e,a
        ld a,l
        ld (lnx3+1),a
        ld (lny3+1),a
        ld a,h
        ld (lnx4+1),a
        ld (lny4+1),a

        ld a,b                  ; mask for x
        and 7
        ld b,a
        ld a,$80
        jr z,line4
line3:  rrca
        djnz line3
line4:  ld c,a
        pop hl

        ld a,d
        cp e
        jr c,lsteep

        ld b,a                  ; x major: D = major, E = minor
        inc b
        srl a
        ex af,af'
lnx:    ld a,(hl)
        or c
        ld (hl),a
lnx1:   rrc c
        jr nc,lnx5
lnx2:   inc hl
lnx5:   ex af,af'
        sub e
        jr nc,lnx6
        add a,d
        ex af,af'
        ld a,l
lnx3:   add a,16
        ld l,a
        ld a,h
lnx4:   adc a,0
        ld h,a
        djnz lnx
        ret
lnx6:   ex af,af'
        djnz lnx
        ret

lsteep: ld a,e                  ; y major: E = major, D = minor
        ld b,a
        inc b
        srl a
        ex af,af'
lny:    ld a,(hl)
        or c
        ld (hl),a
        ld a,l
lny3:   add a,16
        ld l,a
        ld a,h
lny4:   adc a,0
        ld h,a
        ex af,af'
        sub d
        jr nc,lny6
        add a,e
        ex af,af'
lny1:   rrc c
        jr nc,lny5
lny2:   inc hl
lny5:   djnz lny
        ret
lny6:   ex af,af'
        djnz lny
        ret

;---------------------------------------------------------------------
; Getting a 128x128 picture onto the screen
;---------------------------------------------------------------------
ldi16   macro
        ldi
        ldi
        ldi
        ldi
        ldi
        ldi
        ldi
        ldi
        ldi
        ldi
        ldi
        ldi
        ldi
        ldi
        ldi
        ldi
        ld a,e
        sub 16
        ld e,a
        inc d
        endm

ini16   macro
        ini
        ini
        ini
        ini
        ini
        ini
        ini
        ini
        ini
        ini
        ini
        ini
        ini
        ini
        ini
        ini
        ld a,l
        sub 16
        ld l,a
        inc h
        endm

cpucopy:
        ld hl,BUF
        ld de,$4008
        ld a,16
cpc1:   ex af,af'
        ldi16
        ldi16
        ldi16
        ldi16
        ldi16
        ldi16
        ldi16
        ldi16
        ld a,e                  ; next character row
        add a,32
        ld e,a
        jr c,cpc2
        ld a,d
        sub 8
        ld d,a
cpc2:   ex af,af'
        dec a
        jp nz,cpc1
        ret

hwcopy: ld hl,$4008
        ld c,P_DATA
        ld a,16
hwc1:   ex af,af'
        ini16
        ini16
        ini16
        ini16
        ini16
        ini16
        ini16
        ini16
        ld a,l
        add a,32
        ld l,a
        jr c,hwc2
        ld a,h
        sub 8
        ld h,a
hwc2:   ex af,af'
        dec a
        jp nz,hwc1
        ret

;---------------------------------------------------------------------
; Odds and ends
;---------------------------------------------------------------------
screen: ld hl,$4000
        ld de,$4001
        ld bc,6143
        ld (hl),0
        ldir
        ld hl,$5800
        ld de,$5801
        ld bc,767
        ld (hl),$47
        ldir
        xor a
        out ($fe),a
        ld hl,$5a00             ; title row
        ld b,32
scr1:   ld (hl),$4f
        inc l
        djnz scr1
        ld hl,$5a80             ; table header
        ld b,32
scr2:   ld (hl),$45
        inc l
        djnz scr2
        ld de,$5000
        ld hl,t_title
        jp print

; BLIT: columns, lines of the picture, screen line
blitall: db 0,31,0,127,0
blitmid: db 8,23,0,127,0

; HL = 16-bit xorshift
random: ld hl,(seed)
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

mktabs: ld hl,QST               ; (i-256)^2/4, i = 0..511
        ld de,256
mkt1:   push hl
        push de
        ld h,d                  ; HL = DE*DE
        ld l,e
        ld b,h
        ld c,l
        call sq
        ld b,h
        ld c,l
        pop de
        pop hl
        ld (hl),c
        inc h
        inc h
        ld (hl),b
        dec h
        dec h
        inc hl
        dec de                  ; 256 down to -255; the square is even
        ld a,h
        cp QST/256+2
        jr nz,mkt1

        ld hl,SINE              ; four quarters out of one
        ld de,qsin
        ld b,64
mks1:   ld a,(de)
        ld (hl),a
        set 7,l
        neg
        ld (hl),a
        res 7,l
        inc de
        inc l
        djnz mks1
        ld b,64
mks2:   ld a,(de)
        ld (hl),a
        set 7,l
        neg
        ld (hl),a
        res 7,l
        dec de
        inc l
        djnz mks2
        ret

; HL = BC*BC/4 for |BC| <= 256
sq:     bit 7,b
        jr z,sq1
        xor a
        sub c
        ld c,a
        sbc a,a
        sub b
        ld b,a
sq1:    ld a,b
        or a
        jr z,sq2
        ld hl,16384             ; 256*256/4
        ret
sq2:    ld hl,0
        ld d,0
        ld e,c
        ld a,c
        ld b,8
sq3:    add hl,hl
        rla
        jr nc,sq4
        add hl,de
sq4:    djnz sq3
        srl h
        rr l
        srl h
        rr l
        ret

; Print the string at HL, ending in 0, at screen address DE
print:  ld a,(hl)
        or a
        ret z
        call prchr
        inc hl
        jr print

; A at DE, DE moves on
prchr:  push hl
        push de
        push bc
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
        pop bc
        pop de
        pop hl
        inc e
        ret

; HL in decimal, one character narrower, for prdec1
prnum0: ld (prtmp),hl
        ld a,(digits)
        push af
        ld a,4
        ld (digits),a
        xor a
        ld hl,(prtmp)
        call prnum
        pop af
        ld (digits),a
        ret

; A:HL in decimal, right aligned in six places (or as many as digits says)
prnum:  push de
        ld (rtop),a
        ld de,prbuf+6
        ld b,6
prn1:   push bc
        push de
        ld a,(rtop)
        ld bc,10
        call rate10
        pop de
        pop bc
        dec de
        add a,'0'
        ld (de),a
        djnz prn1
        ld b,5                  ; leading zeros off
        ld hl,prbuf
prn2:   ld a,(hl)
        cp '0'
        jr nz,prn3
        ld (hl),' '
        inc hl
        djnz prn2
prn3:   pop de
        ld a,(digits)
        ld b,a
        neg
        add a,(prbuf+6) and 255
        ld l,a
        ld h,prbuf/256
prn4:   ld a,(hl)
        call prchr
        inc hl
        djnz prn4
        ret

; A:HL / 10 -> rtop:HL, remainder in A
rate10: ld (rtop),a
        ld b,24
        xor a
rt1:    add hl,hl
        ld c,a
        ld a,(rtop)
        rla
        ld (rtop),a
        ld a,c
        rla
        cp 10
        jr c,rt2
        sub 10
        inc l
rt2:    djnz rt1
        ret

;---------------------------------------------------------------------
t_title: db "ZX3D TEST 2  ",0
t_found: db "BOARD VERSION ",0
t_none:  db "NOT FOUND 103,111",0
t_math:  db "MATHS     ",0
t_rast:  db "DRAWING   ",0
t_dma:   db "DMA COPY  ",0
t_ok:    db "SAME AS THE CPU",0
t_bad:   db " DIFFERENCES",0
t_head:  db "               CPU  ZX3D   DMA",0
t_vtx:   db "VERTICES/S  ",0
t_cube:  db "WIRE CUBE/S ",0
t_solid: db "SOLID CUBE/S      ",0
ident:   db "Z3D"

        include "tables.inc"

ticks:  dw 0
angles: dw 0
seed:   dw 0
errs:   dw 0
copier: dw 0
svsp:   dw 0
prval:  dw 0
prtmp:  dw 0
present: db 0
hasdma: db 0
digits: db 6
depth:  db 0
tmpx:   db 0
rtop:   db 0
sa:     db 0                    ; sa, ca together: loaded as a pair
ca:     db 0
sb:     db 0
cb_:    db 0
simmark: db 0
simdone: db 0
want:   ds 3
vtx:    ds 3
smat:   ds 9
bmat:   ds 9
        ds 16-($ and 15)            ; these two are indexed by L alone
scr:    ds 16
prbuf:  ds 16

        end start
