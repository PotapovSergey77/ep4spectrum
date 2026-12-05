; stuck.asm - a car that cannot go on; a part of city.asm
;
; Copyright (c) 2026 Sergey Potapov (potapov.sergey.77@gmail.com)
;
; We may stand in its way for as long as we like, and the others behind it
; would fill the town. After 150 pictures it goes back the other way, if we are
; not looking and there is room. Its junction stays its own: it is either in it
; or a street away, where it gives it up.
stands: ld a,(ix+OWAIT)
        inc a
        ret z
        ld (ix+OWAIT),a
        cp 150
        ret c
        ld a,(ix+OSEE)
        or a
        jr z,stn1
        and 4
        ret z
stn1:   ld c,(ix+OX+1)          ; the other lane: 4 and 12 eighths
        ld b,(ix+OY+1)
        ld a,(ix+ODIR)
        rra
        jr c,stn2
        ld a,b
        xor 8
        ld b,a
        jr stn3
stn2:   ld a,c
        xor 8
        ld c,a
stn3:   ld hl,objs+OX+1
        ld e,NCAR
stn4:   ld a,(hl)               ; nobody within a cell and a half of it
        inc l
        inc l
        sub c
        add a,12
        and 127
        cp 25
        jr nc,stn5
        ld a,(hl)
        sub b
        add a,12
        and 127
        cp 25
        jr nc,stn5
        ld a,l                  ; but itself
        sub OY+1
        cp ixl
        ret nz
stn5:   ld a,l
        add a,16-2
        ld l,a
        dec e
        jr nz,stn4
        ld (ix+OX+1),c
        ld (ix+OY+1),b
        ld a,(ix+ODIR)
        xor 2
        ld (ix+ODIR),a
        rrca
        rrca
        ld (ix+OHEAD+1),a
        xor a
        ld (ix+OTURN),a
        ld (ix+OWAIT),a
        ld (ix+OBLK),a
        ret

; The models, by what a thing is
kinds:  dw kown_0,kown_1,kdark_0,kdark_1,klight_0,klight_1,kvan_0,kvan_1
        dw kman0_0,kman1_0,kman2_0,kman3_0,kman4_0,kman5_0
