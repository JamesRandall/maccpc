; Meteors: a game for the Amstrad CPC.
; Written for MacCPC, and free to use and change.
;
; Left and right with the cursor keys or a joystick, and SPACE, COPY or the
; fire button to shoot. Blue crystals are worth more. It uses the firmware
; for keys, words, colours and sounds, and draws its own sprites with XOR,
; so that drawing one twice takes it away again.

TXT_OUTPUT        equ &bb5a
TXT_SET_CURSOR    equ &bb75
TXT_SET_PEN       equ &bb90
KM_TEST_KEY       equ &bb1e
SCR_SET_MODE      equ &bc0e
SCR_SET_INK       equ &bc32
SCR_SET_BORDER    equ &bc38
SOUND_QUEUE       equ &bcaa
SOUND_AMPL_ENVELOPE equ &bcbc
MC_WAIT_FLYBACK   equ &bd19

NROCKS  equ 6
NSHOTS  equ 3
SHIPY   equ 182
SIZE    equ 5                   ; bytes to a rock or a shot: state, x, y, speed, picture

        org &4000
        run start

start:  xor a
        call SCR_SET_MODE
        ld bc,0
        call SCR_SET_BORDER
        ld hl,inks
        ld b,16
        xor a
ink:    push af
        push bc
        push hl
        ld b,(hl)
        ld c,b
        call SCR_SET_INK
        pop hl
        pop bc
        pop af
        inc hl
        inc a
        djnz ink
        ld a,1
        ld hl,fade
        call SOUND_AMPL_ENVELOPE

title:  ld a,12
        call TXT_OUTPUT
        call stars
        ld hl,titles
        call print
        call showbest
let_go: call fire               ; (the last game's shots don't start another)
        jr nz,let_go
again:  call MC_WAIT_FLYBACK
        ld hl,seed
        inc (hl)
        call fire
        jr z,again

; ------------------------------------------------------------------ a new game
        ld a,12
        call TXT_OUTPUT
        call stars
        ld hl,things
        ld de,things+1
        ld bc,SIZE*(NROCKS+NSHOTS)-1
        ld (hl),0
        ldir
        ld hl,0
        ld (score),hl
        ld a,3
        ld (lives),a
        ld a,38
        ld (shipx),a
        xor a
        ld (safe),a
        ld (wait),a
        ld hl,panel
        call print
        call showscore
        call showlives
        call drawship

game:   call MC_WAIT_FLYBACK
        call moveship
        call shoot
        call moveshots
        call moverocks
        ld a,(lives)
        or a
        jr nz,game

        ld hl,(best)            ; a new best?
        ld de,(score)
        or a
        sbc hl,de
        jr nc,over
        ld (best),de
over:   ld hl,overs
        call print
        ld b,150
pause:  push bc
        call MC_WAIT_FLYBACK
        pop bc
        djnz pause
        jp title

; -------------------------------------------------------------------- the ship
moveship:
        ld a,8                  ; the left cursor key
        call KM_TEST_KEY
        jr nz,left
        ld a,74                 ; or joystick
        call KM_TEST_KEY
        jr nz,left
        ld a,1
        call KM_TEST_KEY
        jr nz,right
        ld a,75
        call KM_TEST_KEY
        ret z
right:  ld a,(shipx)
        cp 76
        ret z
        ld b,1
        jr go
left:   ld a,(shipx)
        or a
        ret z
        ld b,-1
go:     push bc
        call drawship
        pop bc
        ld a,(shipx)
        add a,b
        ld (shipx),a
drawship:
        ld a,(shipx)
        ld b,a
        ld c,SHIPY
        ld de,ship
        jp sprite

; Not zero if a fire button's down.
fire:   ld a,47                 ; SPACE
        call KM_TEST_KEY
        ret nz
        ld a,9                  ; COPY
        call KM_TEST_KEY
        ret nz
        ld a,76
        call KM_TEST_KEY
        ret nz
        ld a,77
        jp KM_TEST_KEY

; -------------------------------------------------------------------- shooting
shoot:  ld hl,wait
        ld a,(hl)
        or a
        jr z,ready
        dec (hl)
        ret
ready:  call fire
        ret z
        ld ix,shots
        ld b,NSHOTS
        ld de,SIZE
find:   ld a,(ix)
        or a
        jr z,found
        add ix,de
        djnz find
        ret
found:  ld (ix),1
        ld a,(shipx)
        inc a
        ld (ix+1),a
        ld (ix+2),SHIPY-8
        ld a,10
        ld (wait),a
        ld hl,pew
        call sound
        jp drawshot

moveshots:
        ld ix,shots
        ld b,NSHOTS
mshot:  push bc
        ld a,(ix)
        or a
        jr z,nshot
        call drawshot
        ld a,(ix+2)
        sub 5
        ld (ix+2),a
        cp 18
        jr nc,ashot
        ld (ix),0
        jr nshot
ashot:  call drawshot
nshot:  ld de,SIZE
        add ix,de
        pop bc
        djnz mshot
        ret

; A shot's two bytes wide and six lines tall.
drawshot:
        ld b,(ix+1)
        ld c,(ix+2)
        call where
        ld b,6
dshot:  ld a,(hl)
        xor &10                 ; pen 4's right pixel, then its left
        ld (hl),a
        inc hl
        ld a,(hl)
        xor &20
        ld (hl),a
        dec hl
        call below
        djnz dshot
        ret

; ------------------------------------------------------------------- the rocks
moverocks:
        ld ix,things
        ld b,NROCKS
mrock:  push bc
        ld a,(ix)
        or a
        jr z,newrock
        dec a
        jr nz,going
        call drawrock           ; it's falling
        ld a,(ix+2)
        add a,(ix+3)
        ld (ix+2),a
        cp 184
        jr nc,gone
        call drawrock
        call hitshot
        call hitship
        jr nrock
gone:   ld (ix),0
        jr nrock
going:  dec a                   ; it's blowing up
        jr z,blown
        dec (ix)
        jr nrock
blown:  call drawrock
        ld (ix),0
        jr nrock
newrock:
        call random             ; one now and then, and more often as the score goes up
        ld b,a
        ld a,(score+1)
        inc a
        add a,a
        cp 12
        jr c,often
        ld a,12
often:  cp b
        jr c,nrock
        call random
        and 63
        add a,6
        ld (ix+1),a
        ld (ix+2),18
        call random
        and 1
        inc a
        ld b,a
        ld a,(score+1)          ; faster, every 256 points
        cp 3
        jr c,fast
        ld a,3
fast:   add a,b
        ld (ix+3),a
        call random
        and 7
        ld (ix+4),a             ; 0's a crystal
        ld (ix),1
        call drawrock
nrock:  ld de,SIZE
        add ix,de
        pop bc
        dec b
        jp nz,mrock
        ld hl,safe
        ld a,(hl)
        or a
        ret z
        dec (hl)
        ret

drawrock:
        ld b,(ix+1)
        ld c,(ix+2)
        ld a,(ix)
        dec a
        ld de,bang
        jp nz,sprite
        ld a,(ix+4)
        or a
        ld de,gem
        jp z,sprite
        ld de,rock
        jp sprite

; Has a shot hit this rock?
hitshot:
        ld iy,shots
        ld b,NSHOTS
hshot:  ld a,(iy)
        or a
        jr z,hnext
        ld a,(iy+1)             ; within the rock's four bytes…
        inc a
        sub (ix+1)
        cp 5
        jr nc,hnext
        ld a,(iy+2)             ; …and its sixteen lines
        add a,5
        sub (ix+2)
        cp 21
        jr nc,hnext
        ld (iy),0
        push ix                 ; take away the shot
        push iy
        pop ix
        call drawshot
        pop ix
        ld de,5
        ld a,(ix+4)
        or a
        jr nz,points
        ld de,25
points: ld hl,(score)
        add hl,de
        ld (score),hl
        call explode
        ld hl,boom
        call sound
        jp showscore
hnext:  ld de,SIZE
        add iy,de
        djnz hshot
        ret

explode:
        call drawrock
        ld (ix),12
        jp drawrock

; Has this rock hit the ship?
hitship:
        ld a,(ix)
        dec a
        ret nz
        ld a,(safe)
        or a
        ret nz
        ld a,(ix+2)
        cp SHIPY-13
        ret c
        ld a,(shipx)
        add a,3
        sub (ix+1)
        cp 7
        ret nc
        call explode
        ld a,100                ; two seconds before the next can
        ld (safe),a
        ld hl,lives
        dec (hl)
        ld hl,crash
        call sound
        jp showlives

; (The firmware uses IX in making a sound.)
sound:  push ix
        call SOUND_QUEUE
        pop ix
        ret

; ----------------------------------------------------------------- the screen
; Draws the picture at DE, four bytes by sixteen lines, at byte B, line C.
sprite: push de
        call where
        pop de
        ld b,16
sline:  repeat 3
        ld a,(de)
        xor (hl)
        ld (hl),a
        inc de
        inc hl
        rend
        ld a,(de)
        xor (hl)
        ld (hl),a
        inc de
        dec hl
        dec hl
        dec hl
        call below
        djnz sline
        ret

; HL becomes the address of byte B of line C.
where:  ld a,c
        and %11111000           ; 80 bytes to each 8 lines, so 10 times this
        ld l,a
        ld h,0
        add hl,hl
        ld d,h
        ld e,l
        add hl,hl
        add hl,hl
        add hl,de
        ld a,c
        and 7                   ; and 2K for each line in the 8
        add a,a
        add a,a
        add a,a
        add a,&c0
        add a,h
        ld h,a
        ld a,l
        add a,b
        ld l,a
        ret nc
        inc h
        ret

; HL goes to the line below.
below:  ld a,h
        add a,8
        ld h,a
        ret nc
        ld a,l
        add a,&50
        ld l,a
        ld a,h
        adc a,&c0
        ld h,a
        ret

stars:  ld b,40
star:   push bc
        call random
        and 127
        cp 80
        jr c,starx
        sub 60
starx:  ld b,a
        call random
        and 127
        add a,30
        ld c,a
        call where
        call random
        and &88
        or &08
        ld (hl),a
        pop bc
        djnz star
        ret

random: push hl
        ld hl,(seed)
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
        pop hl
        ret

print:  ld a,(hl)
        inc hl
        cp 255
        ret z
        call TXT_OUTPUT
        jr print

showscore:
        ld hl,&0701
        ld de,(score)
        jr number
showbest:
        ld hl,&0c12
        ld de,(best)
; Prints DE, in five figures, with the cursor at HL.
number: push de
        call TXT_SET_CURSOR
        ld a,1
        call TXT_SET_PEN
        pop hl
        ld de,tens
        ld b,5
figure: push bc
        ld a,(de)
        ld c,a
        inc de
        ld a,(de)
        ld b,a
        inc de
        ld a,"0"-1
count:  inc a
        or a
        sbc hl,bc
        jr nc,count
        add hl,bc
        call TXT_OUTPUT
        pop bc
        djnz figure
        ret
tens:   dw 10000,1000,100,10,1

showlives:
        ld hl,&1301
        call TXT_SET_CURSOR
        ld a,5
        call TXT_SET_PEN
        ld a,(lives)
        add a,"0"
        jp TXT_OUTPUT

; 31,x,y puts the cursor there; 15,n is a pen; 255's the end.
titles: db 31,7,6,15,4,"METEORS"
        db 31,2,11,15,1,"left, right, SPACE"
        db 31,3,13,15,9,"crystals are 25"
        db 31,7,18,15,2,"best",31,3,22,15,5,"SPACE to start",255
panel:  db 31,1,1,15,2,"score",31,13,1,15,2,"ships",255
overs:  db 31,6,12,15,5,"GAME OVER",255

inks:   db 0,26,20,2,24,15,3,16,1,11,20,26,9,18,13,6

;       a volume envelope: 15 steps down by 1, each of 2/100 of a second
fade:   db 1,15,-1,2
;       channel (and 128 to interrupt it), envelopes, period, noise, volume, time
pew:    db 129,1,0
        dw 60
        db 0,12
        dw 0
boom:   db 130,1,0
        dw 0
        db 12,15
        dw 0
crash:  db 132,1,0
        dw 900
        db 31,15
        dw 0

;       pictures, in mode 0: two pixels to a byte
ship:   db &00,&40,&80,&00 ; ...11...
        db &00,&40,&80,&00 ; ...11...
        db &00,&40,&80,&00 ; ...11...
        db &00,&84,&48,&00 ; ..1221..
        db &00,&84,&48,&00 ; ..1221..
        db &00,&84,&48,&00 ; ..1221..
        db &00,&c0,&c0,&00 ; ..1111..
        db &40,&c0,&c0,&80 ; .111111.
        db &40,&c4,&c8,&80 ; .113311.
        db &40,&c4,&c8,&80 ; .113311.
        db &c0,&c0,&c0,&c0 ; 11111111
        db &c0,&c0,&c0,&c0 ; 11111111
        db &80,&c0,&c0,&40 ; 1.1111.1
        db &80,&30,&30,&40 ; 1.4444.1
        db &00,&50,&a0,&00 ; ...55...
        db &00,&10,&00,&00 ; ...4....
rock:   db &00,&3c,&3c,&00 ; ..6666..
        db &14,&fc,&bc,&28 ; .677766.
        db &14,&fc,&3c,&28 ; .677666.
        db &7c,&bc,&3c,&3c ; 67766666
        db &7c,&3c,&3c,&16 ; 67666686
        db &3c,&3c,&29,&3c ; 66666866
        db &3c,&3c,&16,&3c ; 66668666
        db &3c,&3c,&3c,&3c ; 66666666
        db &3c,&16,&3c,&3c ; 66866666
        db &29,&3c,&3c,&bc ; 68666676
        db &3c,&3c,&7c,&bc ; 66666776
        db &3c,&3c,&3c,&3c ; 66666666
        db &01,&3c,&3c,&28 ; .866666.
        db &14,&3c,&3c,&02 ; .666668.
        db &00,&3c,&3c,&00 ; ..6666..
        db &00,&14,&28,&00 ; ...66...
gem:    db &00,&41,&82,&00 ; ...99...
        db &00,&c3,&c3,&00 ; ..9999..
        db &00,&87,&c3,&00 ; ..9a99..
        db &41,&87,&4b,&82 ; .99aa99.
        db &41,&0f,&0f,&82 ; .9aaaa9.
        db &c3,&0f,&0f,&c3 ; 99aaaa99
        db &c3,&4f,&8f,&c3 ; 99abba99
        db &87,&4f,&8f,&4b ; 9aabbaa9
        db &87,&4f,&8f,&4b ; 9aabbaa9
        db &c3,&4f,&8f,&c3 ; 99abba99
        db &c3,&0f,&0f,&c3 ; 99aaaa99
        db &41,&0f,&0f,&82 ; .9aaaa9.
        db &41,&87,&4b,&82 ; .99aa99.
        db &00,&c3,&c3,&00 ; ..9999..
        db &00,&c3,&c3,&00 ; ..9999..
        db &00,&41,&82,&00 ; ...99...
bang:   db &20,&50,&00,&10 ; 4..5...4
        db &10,&00,&00,&20 ; .4....4.
        db &00,&a0,&50,&00 ; ..5..5..
        db &a0,&10,&20,&50 ; 5..44..5
        db &00,&10,&20,&00 ; ...44...
        db &10,&50,&a0,&20 ; .4.55.4.
        db &00,&f0,&f0,&00 ; ..5555..
        db &30,&f0,&f0,&30 ; 44555544
        db &30,&f0,&f0,&30 ; 44555544
        db &00,&f0,&f0,&00 ; ..5555..
        db &10,&50,&a0,&20 ; .4.55.4.
        db &00,&10,&20,&00 ; ...44...
        db &a0,&10,&20,&50 ; 5..44..5
        db &00,&a0,&50,&00 ; ..5..5..
        db &10,&00,&00,&20 ; .4....4.
        db &20,&00,&a0,&10 ; 4...5..4

seed:   dw &1234
best:   dw 0
score:  dw 0
lives:  db 0
shipx:  db 0
safe:   db 0                    ; frames until the ship can be hit again
wait:   db 0                    ; and until it can fire again
things: ds SIZE*NROCKS
shots:  ds SIZE*NSHOTS
