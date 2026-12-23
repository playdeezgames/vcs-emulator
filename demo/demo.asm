; The cartridge the emulator starts with. Original work for this project.
; A title drawn with an asymmetric playfield, then a walled field: the left joystick moves the face, fire beeps.

VSYNC = $00
VBLANK = $01
WSYNC = $02
COLUP0 = $06
COLUPF = $08
COLUBK = $09
CTRLPF = $0A
REFP0 = $0B
PF0 = $0D
PF1 = $0E
PF2 = $0F
RESP0 = $10
AUDC0 = $15
AUDF0 = $17
AUDV0 = $19
GRP0 = $1B
HMP0 = $20
HMOVE = $2A
CXCLR = $2C
CXP0FB = $02
INPT4 = $0C
SWCHA = $0280
SWCHB = $0282
INTIM = $0284
TIM64T = $0296

px = $80            ; 0 is the left edge
py = $81            ; lines above the bottom of the field
oldx = $82
oldy = $83
tick = $84
shape = $85         ; GRP0 for the next line
edge = $86          ; PF0 for the next line
inner = $87         ; PF1 and PF2

FIELD = 132

.org $F000
start:
	sei
	cld
	ldx #0
	txa
clear:
	sta $00,x
	inx
	bne clear
	dex
	txs
	jsr home

frame:
	lda #2
	sta VBLANK
	sta VSYNC
	sta WSYNC
	sta WSYNC
	sta WSYNC
	lda #0
	sta VSYNC
	lda #43         ; 37 lines of vertical blank
	sta TIM64T
	inc tick

	lda SWCHB       ; RESET puts the face back
	lsr
	bcs no_reset
	jsr home
no_reset:
	bit CXP0FB      ; touched the wall last frame: go back
	bpl free
	lda oldx
	sta px
	lda oldy
	sta py
free:
	sta CXCLR
	lda px
	sta oldx
	lda py
	sta oldy
	lda SWCHA
	asl
	bcs not_right
	inc px
	ldx #0
	stx REFP0
not_right:
	asl
	bcs not_left
	dec px
	ldx #8
	stx REFP0
not_left:
	asl
	bcs not_down
	dec py
not_down:
	asl
	bcs not_up
	inc py
not_up:
	ldx #$1E        ; yellow
	ldy #0
	bit INPT4
	bmi quiet
	lda tick        ; fire: flash and warble
	ora #$0E
	eor tick
	tax
	ldy #8
	lda tick
	and #7
	adc #8
	sta AUDF0
	lda #4
	sta AUDC0
quiet:
	sty AUDV0
	stx COLUP0

	lda px          ; coarse position: 15 clocks a loop, then HMOVE for the rest
	clc
	adc #0
	sta WSYNC
	sec
divide:
	sbc #15
	bcs divide
	eor #7
	asl
	asl
	asl
	asl
	sta HMP0
	sta RESP0
	sta WSYNC
	sta HMOVE

	lda #$0E
	sta COLUPF
	lda #0
	sta CTRLPF
	sta GRP0
	sta shape
wait_top:
	lda INTIM
	bne wait_top
	sta WSYNC
	sta VBLANK

; 56 lines of title
	ldy #55
	ldx #6
title:
	sta WSYNC
	sty COLUBK      ; 3
	lda PF0L,x      ; 7   X still holds the last line's row
	sta PF0         ; 10
	lda PF1L,x
	sta PF1         ; 17
	lda PF2L,x
	sta PF2         ; 24
	lda PF0R,x
	sta PF0         ; 31
	nop
	nop
	lda PF1R,x
	sta PF1         ; 42
	nop
	nop
	lda PF2R,x
	sta PF2         ; 53
	dey
	tya
	lsr
	lsr
	lsr
	tax
	tya
	bpl title       ; 68

; the field: a wall, a hollow middle with two posts, a wall
	sta WSYNC
	lda #0
	sta PF0
	sta PF1
	sta PF2
	sta COLUBK
	lda #1
	sta CTRLPF      ; mirrored
	lda #$C6
	sta COLUPF
	ldy #FIELD
	ldx #$FF
	stx edge
	stx inner
field:
	sta WSYNC
	lda shape
	sta GRP0        ; 6
	lda edge
	sta PF0         ; 12, before 22
	lda inner
	sta PF1         ; 18, before 28
	sta PF2         ; 21
	ldx #$FF        ; the wall on the next line
	cpy #9
	bcc wall
	cpy #FIELD-6
	bcs wall
	ldx #0
wall:
	stx inner
	txa
	ora #$10
	sta edge
	tya             ; is the face on the next line?
	clc
	sbc py
	cmp #14
	bcs empty
	tax
	lda FACE,x
	jmp keep
empty:
	lda #0
keep:
	sta shape
	dey
	bne field

	sta WSYNC
	lda #2
	sta VBLANK
	lda #0
	sta PF0
	sta PF1
	sta PF2
	sta GRP0
	lda #40         ; 30 lines of overscan
	sta TIM64T
wait_bottom:
	lda INTIM
	bne wait_bottom
	jmp frame

home:
	lda #76
	sta px
	sta oldx
	lda #60
	sta py
	sta oldy
	rts

.org $FF00
FACE:
	.byte %00111100
	.byte %01111110
	.byte %01000010
	.byte %11011011
	.byte %10111101
	.byte %11111111
	.byte %11111111
	.byte %11110111
	.byte %11110111
	.byte %11011011
	.byte %11011011
	.byte %01111110
	.byte %01111110
	.byte %00111100

; The title, made by tools/gen_title.py
PF0L: .byte $00, $80, $00, $00, $80, $00, $00
PF1L: .byte $00, $C8, $28, $CE, $09, $EE, $00
PF2L: .byte $00, $9E, $42, $42, $42, $82, $00
PF0R: .byte $00, $90, $A0, $A0, $A0, $90, $00
PF1R: .byte $00, $29, $4A, $CE, $29, $CE, $00
PF2R: .byte $00, $0A, $00, $0A, $0A, $0A, $00

.org $FFFC
	.word start, start
