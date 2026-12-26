; hardware registers
PPU_CTRL = $2000
PPU_MASK = $2001
PPU_STATUS = $2002
PPU_SCROLL = $2005
PPU_ADDR = $2006
PPU_DATA = $2007

OAM_ADDR = $2003
OAM_DMA = $4014

APU_DMC = $4010
APU_FRAME_COUNTER = $4017

KB_CTRL = $4016
KB_DATA = $4017

; memory locations
OAM_BUFFER = $0200 ; OAM buffer address in RAM

; segments
.segment "HEADER"
    .byte "NES", $1a ; identification string
    .byte 1 ; size of PRG-ROM in 16K units
    .byte 1 ; size of CHR-ROM in 8K units

    .byte %00000000 ; lower nibble of mapper, mirroring, battery, trainer
    .byte %00000000 ; upper nibble of mapper, VS/Playchoice, NES 2.0

    .byte 0 ; PRG-RAM size
    .byte 0 ; TV system (0 = NTSC, 1 = PAL)
    .byte 0 ; TV system, PRG-RAM presence, bus conflicts

    .res 5 ; padding

.segment "ZEROPAGE"
    temp: .res 1 ; temporary variable, used for various purposes

    pressed_key: .res 1 ; currently pressed key as ASCII
    keys: .res 9 ; current keyboard state for each row
    prev_keys: .res 9 ; previous keyboard state for each row

.segment "CODE"
    ; interrupt handlers
    on_reset:
        sei ; disable interrupts
        cld ; disable decimal mode

        ; initalize stack pointer
        ldx #$ff ; stack address
        txs ; transfer value to stack pointer

        ; disable NMI, rendering, and DMC IRQs
        lda #0 ; value to send to appropriate registers

        sta PPU_CTRL ; send value to PPU control register
        sta PPU_MASK ; send value to PPU mask register
        sta APU_DMC ; send value to APU DMC

        ; disable APU IRQs
        lda #%01000000 ; mode 0 (4-step), IRQ inhibit flag enabled
        sta APU_FRAME_COUNTER ; send value to APU frame counter

        bit PPU_STATUS ; clear vblank flag
        jsr wait_for_vblank ; wait for vblank to ensure PPU is ready

        ; clear internal RAM
        ldx #0 ; offset for RAM

        clear_memory:
            lda #0 ; value to clear RAM with

            sta $0000, x ; zero page
            sta $0100, x ; stack page
            ;sta $0200, x
            sta $0300, x
            sta $0400, x
            sta $0500, x
            sta $0600, x
            sta $0700, x

            lda #$ff ; needed to not display garbage
            sta OAM_BUFFER, x ; OAM buffer

            inx ; increment offset
            bne clear_memory ; loop if not done

        jsr wait_for_vblank ; wait for vblank again

        ; clear background data in PPU memory
        lda PPU_STATUS ; reset address latch

        lda #$20 ; high byte of background data address
        sta PPU_ADDR ; send value to PPU address register

        lda #$00 ; low byte of address
        sta PPU_ADDR ; send value to PPU address register

        ldx #4 ; number of pages
        ldy #0 ; byte counter

        clear_background:
            sta PPU_DATA ; send value to PPU data register

            iny ; increment counter
            bne clear_background ; loop if not done

            dex ; decrement number of pages
            bne clear_background ; loop if not done

        ; copy palette data to PPU
        lda PPU_STATUS ; reset address latch

        lda #$3f ; high byte of palette data address in PPU memory
        sta PPU_ADDR ; send value to PPU address register

        lda #$00 ; low byte of address
        sta PPU_ADDR ; send value to PPU address register

        ldx #0 ; offset for palette data

        copy_palettes:
            lda palette_data, x ; load byte of palette data
            sta PPU_DATA ; send value to PPU data register

            inx ; increment offset

            cpx #32 ; check if all bytes of palette data have been sent
            bne copy_palettes ; loop if not done

        ; reset scroll position
        lda #0 ; value for horizontal and vertical scroll

        sta PPU_SCROLL ; send value to PPU scroll register (horizontal)
        sta PPU_SCROLL ; send value to PPU scroll register (vertical)

        cli ; enable interrupts

        ; set up NMI
        lda #%10110000 ; enable NMI on vblank, 8x16 sprite size, $1000 as background pattern table address
        sta PPU_CTRL ; send value to PPU control register

        ; show sprites and background
        lda #%00011110 ; enable background and sprite rendering, show both in leftmost 8 pixels
        sta PPU_MASK ; send value to PPU mask register

        jmp * ; loop forever

    on_vblank:
        pha ; push accumulator onto stack

        jsr read_keyboard ; read keyboard state into matrix
        jsr keys_to_ascii ; convert keyboard matrix to ASCII code

        ; show pressed key on screen
        lda PPU_STATUS ; reset address latch

        lda #$20 ; high byte of background data address
        sta PPU_ADDR ; send value to PPU address register

        lda #$20 ; low byte of address
        sta PPU_ADDR ; send value to PPU address register

        lda pressed_key ; load currently pressed key into accumulator
        sta PPU_DATA ; send value to PPU data register

        ; reset scroll position
        lda #0 ; value for horizontal and vertical scroll

        sta PPU_SCROLL ; send value to PPU scroll register (horizontal)
        sta PPU_SCROLL ; send value to PPU scroll register (vertical)

        ; copy OAM buffer to PPU
        lda #0 ; OAM destination address
        sta OAM_ADDR ; send value to OAM address register

        lda #>OAM_BUFFER ; page number
        sta OAM_DMA ; send value to OAM DMA register

        pla ; pull accumulator from stack
        rti ; return from interrupt

    ; subroutines
    wait_for_vblank:
        bit PPU_STATUS ; read PPU status register
        bpl wait_for_vblank ; loop until vblank flag is set

        rts ; return from subroutine

    wait_50_cycles:
        nop ; do nothing
        ldy #7 ; 7 iterations (2 (DEY) + 3 (BNE) = 5 cycles per iteration) 

        wait_50_cycles_loop:
            dey ; decrement counter
            bne wait_50_cycles_loop ; loop if not done

        rts ; return from subroutine

    read_keyboard:
        ; enable and reset keyboard matrix
        lda #%00000101 ; row 0, column 0
        sta KB_CTRL ; send value to keyboard control register

        ; wait 4 cycles for keyboard to stabilize
        .repeat 2
            nop ; do nothing
        .endrep

        ldx #0 ; row counter

        read_keyboard_loop:
            lda #%00000100 ; next row, column 0
            sta KB_CTRL ; send value to keyboard control register

            jsr wait_50_cycles ; wait for keyboard to stabilize

            ; read first column data
            lda KB_DATA ; read keyboard data register

            .repeat 3 ; shift left by 3 bits
                asl ; arithmetic shift left
            .endrep

            and #$f0 ; mask out lower nibble
            sta keys, x ; store value in keyboard matrix

            ; select second column
            lda #%00000110 ; current row, column 1
            sta KB_CTRL ; send value to keyboard control register

            jsr wait_50_cycles ; wait for keyboard to stabilize

            ; read second column data
            lda KB_DATA ; read keyboard data register

            lsr ; shift right by 1 bit
            and #$0f ; mask out upper nibble

            ora keys, x ; combine with first column data

            eor #$ff ; invert bits
            sta keys, x ; store value in keyboard matrix

            inx ; increment row counter

            cpx #9 ; check if all rows have been read
            bne read_keyboard_loop ; loop if not done

        ; copy current keyboard state to previous keyboard state
        ldx #0 ; row counter

        read_keyboard_copy:
            lda keys, x ; load current keyboard state
            sta prev_keys, x ; store in previous keyboard state

            inx ; increment row counter

            cpx #9 ; check if all rows have been copied
            bne read_keyboard_copy ; loop if not done

        rts ; return from subroutine

    keys_to_ascii:
        ldx #0 ; row counter

        keys_to_ascii_row:
            lda keys, x ; load keyboard state in row
            beq keys_to_ascii_row_end ; skip if no keys pressed

            ldy #8 ; bit counter

            keys_to_ascii_bit:
                lsr ; shift right to check next bit
                bcc keys_to_ascii_bit_end ; jump if pressed key not found

                cpx #0 ; check if row is 0
                bne :+ ; if not, skip to next check

                cpy #7 ; check if bit is 7 (RSHIFT key)
                beq keys_to_ascii_bit_end ; go to end of loop if it is
            :
                cpx #7 ; check if row is 7
                bne :+ ; if not, skip to next check

                cpy #8 ; check if bit is 8 (LSHIFT key)
                beq keys_to_ascii_bit_end ; go to end of loop if it is
            :
                jmp keys_to_ascii_found ; jump if pressed key found

                keys_to_ascii_bit_end:
                    dey ; decrement bit counter
                    bne keys_to_ascii_bit ; loop if not done

            keys_to_ascii_row_end:
                inx ; increment row counter

                cpx #9 ; check if all rows have been checked
                bne keys_to_ascii_row ; loop if not done

        keys_to_ascii_found:
            txa ; transfer row number to accumulator

            .repeat 3 ; multiply row number by 8
                asl ; arithmetic shift left
            .endrep

            sta temp ; store result in temporary variable

            tya ; transfer bit number to accumulator
            clc ; clear carry flag
            adc temp ; add row offset to bit number

            tay ; transfer result to Y register
            dey ; decrement Y by 1 to adjust for 0-based indexing

            lda keys ; load keyboard state in row 0
            and #%00000010 ; mask RSHIFT key bit
            bne keys_to_ascii_shifted ; jump if key is pressed

            lda keys + 7 ; load keyboard state in row 7
            and #%00000001 ; mask LSHIFT key bit
            bne keys_to_ascii_shifted ; jump if key is pressed

            lda ascii_lookup, y ; load ASCII code from lookup table
            jmp keys_to_ascii_store ; skip to storing pressed key

            keys_to_ascii_shifted:
                lda ascii_lookup_shift, y ; load ASCII code from shifted lookup table

            keys_to_ascii_store:
                sta pressed_key ; store inside pressed key variable

        rts ; return from subroutine

.segment "RODATA"
    ; lookup tables for converting keyboard matrix to ASCII
    ascii_lookup:
        .byte $5d, $5b, $0a, $00, $00, $a5, $00, $00 ; ']', '[', RETURN, F8, STOP, '¥', RSHIFT, KANA
        .byte $3b, $3a, $40, $00, $5e, $2d, $2f, $5f ; ';', ':', '@', F7, '^', '-', '/', '_'
        .byte $6b, $6c, $6f, $00, $30, $70, $2c, $2e ; 'k', 'l', 'o', F6, '0', 'p', ',', '.'
        .byte $6a, $75, $69, $00, $38, $39, $6e, $6d ; 'j', 'u', 'i', F5, '8', '9', 'n', 'm'
        .byte $68, $67, $79, $00, $36, $37, $76, $62 ; 'h', 'g', 'y', F4, '6', '7', 'v', 'b'
        .byte $64, $72, $74, $00, $34, $35, $63, $66 ; 'd', 'r', 't', F3, '4', '5', 'c', 'f'
        .byte $61, $73, $77, $00, $33, $65, $7a, $78 ; 'a', 's', 'w', F2, '3', 'e', 'z', 'x'
        .byte $00, $71, $1b, $00, $32, $31, $00, $00 ; CTR, 'q', ESC, F1, '2', '1', GRPH, LSHIFT
        .byte $00, $00, $00, $00, $00, $08, $20, $00 ; LEFT, RIGHT, UP, CLR HOME, INS, DEL, SPACE, DOWN

    ascii_lookup_shift:
        .byte $5d, $5b, $0a, $00, $00, $a5, $00, $00 ; ']', '[', RETURN, F8, STOP, '¥', RSHIFT, KANA
        .byte $2b, $2a, $40, $00, $5e, $3d, $3f, $5f ; '+', '*', '@', F7, '^', '=', '?', '_'
        .byte $4b, $4c, $4f, $00, $30, $50, $3c, $3e ; 'K', 'L', 'O', F6, '0', 'P', '<', '>'
        .byte $4a, $55, $49, $00, $28, $29, $4e, $4d ; 'J', 'U', 'I', F5, '(', ')', 'N', 'M'
        .byte $48, $47, $59, $00, $26, $27, $56, $42 ; 'H', 'G', 'Y', F4, '&', ''', 'V', 'B'
        .byte $44, $52, $54, $00, $24, $25, $43, $46 ; 'D', 'R', 'T', F3, '$', '%', 'C', 'F'
        .byte $41, $53, $57, $00, $23, $45, $5a, $58 ; 'A', 'S', 'W', F2, '#', 'E', 'Z', 'X'
        .byte $00, $51, $1b, $00, $22, $21, $00, $00 ; CTR, 'Q', ESC, F1, '"', '!', GRPH, LSHIFT
        .byte $00, $00, $00, $00, $00, $08, $20, $00 ; LEFT, RIGHT, UP, CLR HOME, INS, DEL, SPACE, DOWN

    ; PPU palette data
    palette_data:
        ; background
        .byte $00, $30, $00, $00
        .byte $00, $00, $00, $00
        .byte $00, $00, $00, $00
        .byte $00, $00, $00, $00

        ; sprites
        .byte $0f, $00, $00, $00 ; index 0 used as backdrop color
        .byte $00, $00, $00, $00
        .byte $00, $00, $00, $00
        .byte $00, $00, $00, $00

.segment "VECTORS"
    .word on_vblank ; NMI handler address
    .word on_reset ; reset handler address
    .res 2 ; padding for IRQ handler address

.segment "CHARS"
    .incbin "tiles.chr" ; sprite and background tile data