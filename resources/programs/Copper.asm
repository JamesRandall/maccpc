; Copper: colour bars, a scroller and a tune, for the Amstrad CPC.
; Written for MacCPC, and free to use and change.
;
; The firmware's switched off, and the whole frame's timed by hand: 312
; lines of 64 microseconds. The Gate Array's told a new colour on every
; line, and changes from mode 1 to mode 0 on the way down.

ga      equ &7f00               ; the Gate Array

        org &8000
        run start

start:  di
        ld hl,&c9fb             ; ei, ret: our interrupts do nothing
        ld (&38),hl
        ld bc,ga+&8d            ; ROMs out, mode 1
        out (c),c
        call clear
        call logo
        ld hl,tune
        ld (tuneat),hl
        ei
        ld a,20                 ; let the interrupts settle, as one taken late
settle: halt                    ; puts off the next
        dec a
        jr nz,settle
        ld b,&f5                ; wait for a frame to start
ended:  in a,(c)
        rra
        jr c,ended              ; (not this one, which has begun)
vsync:  in a,(c)
        rra
        jr nc,vsync
        halt                    ; line 2

; -------------------------------------------------------------- each frame
; The Gate Array interrupts every 52 lines: 2, 54, 106, 158, 210 and 262
; lines after a frame starts. The picture's top is at about 36, the
; screen's at 72, and the scroller's at 240 to 255.
frame:  halt                    ; line 54
        di
        ld bc,ga+&8d            ; mode 1 at the top
        out (c),c
        ds 15                   ; to the right-hand edge

; Lines are 64 microseconds: this loop takes exactly that, and changes the
; border and pen 0 on each.
        ld hl,colours
        ld d,158                ; (until just after the interrupt at 210)
line:   ld c,&10                ; 2  the border
        ld a,(hl)               ; 2
        out (c),c               ; 4
        out (c),a               ; 4
        ld c,0                  ; 2  pen 0
        out (c),c               ; 4
        out (c),a               ; 4
        inc hl                  ; 2
        ld a,7                  ; 2
wait1:  dec a                   ; 1
        jr nz,wait1             ; 3, or 2 at the end: 27 in all
        ds 7                    ; 7
        dec d                   ; 1
        jr nz,line              ; 3: 64
        ld a,&54                ; black again
        ld c,&10
        out (c),c
        out (c),a
        ld c,0
        out (c),c
        out (c),a
        ld c,&8c                ; and mode 0 for the scroller
        out (c),c
        ei                      ; (at once: taken late, it would put off the next)
        call music
        call bars
        halt                    ; line 262: the scroller's been drawn
        call scroll             ; so it can be moved, before it's drawn again
        jr frame

; ------------------------------------------------------- the colours of lines
; Three bars go up and down on sine waves; where they cross, the last is in front.
bars:   ld hl,colours           ; all black
        ld de,colours+1
        ld bc,159
        ld (hl),&54
        ldir
        ld a,(phase)
        add a,2
        ld (phase),a
        ld de,red
        call bar
        ld a,(phase)
        add a,40
        ld de,green
        call bar
        ld a,(phase)
        add a,80
        ld de,blue
bar:    push de
        ld l,a
        ld h,sines/256
        ld a,(hl)
        ld e,a
        ld d,0
        ld hl,colours
        add hl,de
        ex de,hl
        pop hl
        ld bc,15
        ldir
        ret

;           the Gate Array's numbers for the colours, dark to bright and back
red:    db &5c,&5c,&4c,&4c,&4e,&4e,&4a,&43,&4a,&4e,&4e,&4c,&4c,&5c,&5c
green:  db &56,&56,&52,&52,&5a,&5a,&59,&43,&59,&5a,&5a,&52,&52,&56,&56
blue:   db &44,&44,&55,&55,&57,&57,&5b,&4b,&5b,&57,&57,&55,&55,&44,&44

; ------------------------------------------------------------- the big letters
; “CPC” in pen 1, from blocks of 8 by 8 pixels in mode 1.
logo:   ld ix,letters
        ld hl,&c000+80*5+16
        ld c,7                  ; rows of blocks
lrow:   push hl
        ld b,3                  ; bytes of pattern
lbyte:  ld a,(ix)
        inc ix
        push bc
        ld b,8
lbit:   rla
        jr nc,lskip
        push hl
        push af
        ld a,8
lfill:  ld (hl),&f0             ; four pixels of pen 1
        inc hl
        ld (hl),&f0
        dec hl
        ld d,a
        ld a,h
        add a,8
        ld h,a
        ld a,d
        dec a
        jr nz,lfill
        pop af
        pop hl
lskip:  inc hl
        inc hl
        djnz lbit
        pop bc
        djnz lbyte
        pop hl
        ld de,80
        add hl,de
        dec c
        jr nz,lrow
        ret
letters: db %00111100,%11111100,%01111000
        db %01100110,%01100110,%11001100
        db %11000000,%01100110,%11000000
        db %11000000,%01111100,%11000000
        db %11000000,%01100000,%11000000
        db %01100110,%01100000,%11001100
        db %00111100,%11110000,%01111000

clear:  ld hl,&c000
        ld de,&c001
        ld bc,&3fff
        ld (hl),0
        ldir
        ld hl,pens
        ld bc,ga
        xor a
cpen:   out (c),a
        ld e,(hl)
        out (c),e
        inc hl
        inc a
        cp 16
        jr nz,cpen
        ld c,&10
        out (c),c
        ld c,&54
        out (c),c
; The OS ROM's characters are copied where they can be read with it switched out.
        ld bc,ga+&89            ; the lower ROM in
        out (c),c
        ld hl,&3900
        ld de,font
        ld bc,&300
        ldir
        ld bc,ga+&8d
        out (c),c
        ret
pens:   db &54,&4b,&4a,&4e,&4c,&5c,&58,&55,&57,&5b,&53,&52,&5a,&59,&43,&47

; ---------------------------------------------------------------- the scroller
; Characters a byte to a pixel and twice as tall, 64 bytes of the screen's 80
; across, move a byte to the left each frame. LDI is quicker than LDIR.
scrow   equ 21
sleft   equ &c000+80*scrow+8
scroll: ld hl,sleft+1           ; every line along by one
        ld a,16
sline:  push hl
        ld d,h
        ld e,l
        dec de
        repeat 63
        ldi
        rend
        pop hl
        ld de,&800              ; the line below's 2K on
        add hl,de
        jr nc,sinrow
        ld de,&c050             ; or in the next row of characters
        add hl,de
sinrow: dec a
        jp nz,sline

        ld a,(column)           ; the next column of the letter
        dec a
        jp p,same
        ld hl,(textat)
        ld a,(hl)
        or a
        jr nz,letter
        ld hl,text
        ld a,(hl)
letter: inc hl
        ld (textat),hl
        sub 32
        ld l,a
        ld h,0
        add hl,hl
        add hl,hl
        add hl,hl
        ld de,font
        add hl,de
        ld (shape),hl
        ld a,7
same:   ld (column),a
        ld b,a                  ; that bit of each line
        inc b
        ld c,0
        scf
smask:  rl c
        djnz smask
        ld hl,(shape)
        ld de,sleft+63
        ld b,8
        ld ix,shades
sput:   ld a,(hl)
        and c
        ld a,0
        jr z,sblank
        ld a,(ix)
sblank: inc ix
        inc hl
        ld (de),a               ; twice, for twice as tall
        push af
        ld a,d
        add a,8
        ld d,a
        pop af
        ld (de),a
        ld a,d
        add a,8
        ld d,a
        ld a,b                  ; half way, on to the row below
        cp 5
        jr nz,snext
        ld de,sleft+80+63
snext:  djnz sput
        ret
shades: db &c0,&0c,&cc,&30,&f0,&3c,&fc,&03  ; pens 1 to 8, two pixels each

; ------------------------------------------------------------------- the tune
; Three voices, a row every eight frames: notes are numbers into the table,
; 0 for the last one to go on, 255 to go round again.
music:  ld hl,volume+2          ; the notes die away
        ld b,3
fade:   ld a,(hl)
        or a
        jr z,quiet
        ld a,(beat)
        and 1
        jr z,quiet
        dec (hl)
quiet:  dec hl
        djnz fade
        ld a,(beat)
        dec a
        jp p,nobeat
        ld hl,(tuneat)
        ld a,(hl)
        inc a
        jr nz,row
        ld hl,tune
row:    ld de,periods
        ld bc,volume
        ld a,3
voice:  push af
        ld a,(hl)
        inc hl
        or a
        jr z,hold
        push hl
        push bc
        add a,a
        ld l,a
        ld h,0
        ld bc,notes-2
        add hl,bc
        ldi
        ldi
        pop bc
        pop hl
        ld a,13
        ld (bc),a
        dec de
        dec de
hold:   inc de
        inc de
        inc bc
        pop af
        dec a
        jr nz,voice
        ld (tuneat),hl
        ld a,7
nobeat: ld (beat),a
        ld hl,periods           ; all of it to the sound chip
        ld c,0
psgs:   ld a,(hl)
        inc hl
        call psg
        inc c
        ld a,c
        cp 11
        jr nz,psgs
        ret
; Register C of the sound chip is A.
psg:    ld b,&f4
        out (c),c
        ld de,&f6c0
        push bc
        ld b,d
        out (c),e
        ld e,0
        out (c),e
        ld b,&f4
        out (c),a
        ld b,d
        ld e,&80
        out (c),e
        ld e,0
        out (c),e
        pop bc
        ret
; What goes in registers 0 to 10.
periods: dw 1,1,1
        db 0,%00111000
volume: db 0,0,0

;       periods for C3 up, by semitones: 62500 divided by the frequency
notes:  dw 478,451,426,402,379,358,338,319,301,284,268,253
        dw 239,225,213,201,190,179,169,159,150,142,134,127
        dw 119,113,106,100,95,89,84,80,75,71,67,63

;       A minor, F, C and G: a bass, an arpeggio and a tune over them
tune:   db 10,13,29, 0,17,0, 0,22,0, 0,17,0, 10,25,27, 0,22,0, 0,17,25, 0,13,0
        db 6,13,22, 0,18,0, 0,22,0, 0,18,0, 6,25,25, 0,22,0, 0,18,0, 0,13,0
        db 1,13,29, 0,17,0, 0,20,0, 0,17,0, 1,25,32, 0,20,0, 0,17,29, 0,13,0
        db 8,12,27, 0,15,0, 0,20,0, 0,15,0, 8,24,24, 0,20,0, 0,15,25, 0,12,27
        db 255

text:   db "THIS IS AN AMSTRAD CPC 464, RUNNING ON A MAC.   THE BARS ARE A NEW COLOUR ON EVERY LINE OF THE PICTURE, "
        db "THE TOP HALF'S IN MODE 1 WITH FOUR COLOURS, AND THIS IS MODE 0 WITH SIXTEEN...   "
        db "OPEN THE DEBUGGER TO SEE HOW IT'S DONE: THE SOURCE IS IN THE GAME LIBRARY.        ",0

textat: dw text
tuneat: dw tune
shape:  dw 0
column: db 0
phase:  db 0
beat:   db 0

        align 256
;       where a bar is: a sine from 0 to 134, 128 steps, twice
sines:
        db 67,70,74,77,80,83,86,90,93,96,99,101,104,107,110,112
        db 114,117,119,121,123,124,126,128,129,130,131,132,133,133,134,134
        db 134,134,134,133,133,132,131,130,129,128,126,124,123,121,119,117
        db 114,112,110,107,104,101,99,96,93,90,86,83,80,77,74,70
        db 67,64,60,57,54,51,48,44,41,38,35,33,30,27,24,22
        db 20,17,15,13,11,10,8,6,5,4,3,2,1,1,0,0
        db 0,0,0,1,1,2,3,4,5,6,8,10,11,13,15,17
        db 20,22,24,27,30,33,35,38,41,44,48,51,54,57,60,64
        db 67,70,74,77,80,83,86,90,93,96,99,101,104,107,110,112
        db 114,117,119,121,123,124,126,128,129,130,131,132,133,133,134,134
        db 134,134,134,133,133,132,131,130,129,128,126,124,123,121,119,117
        db 114,112,110,107,104,101,99,96,93,90,86,83,80,77,74,70
        db 67,64,60,57,54,51,48,44,41,38,35,33,30,27,24,22
        db 20,17,15,13,11,10,8,6,5,4,3,2,1,1,0,0
        db 0,0,0,1,1,2,3,4,5,6,8,10,11,13,15,17
        db 20,22,24,27,30,33,35,38,41,44,48,51,54,57,60,64

colours: ds 160
font:   ds &300
