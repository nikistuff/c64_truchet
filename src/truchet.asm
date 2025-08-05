;*****************************************************************************
; Author: Niki Steenkamp
;
; Date: August 2025
; 
; Description: Program to display various Truchet tile patterns using four basic
;              triangle symbols.  Then animate the pattern by transistioning 
;              symbols smoothly one symbol to the next.
;              Uses custom characters to create 8-step transisiton
;              fro one symbol to the next.
;              Inspired by YT video from 8BitShowAndTell:   
;              youtu.be/MVQJykMJSH0?si=Zu_SdLf9F5Ktn6YU
;
;****************************************************************************


*   = $0801
    .word (+), 10 ;pointer, line number
    .null $9e, format("%4d", start) ;will be sys (start)
+   .word 0 ;basic line end

.enc "screen"

    ; Define various constants used
    SCREEN = $0400
    COLMAP = $d800
    MENU_OFS = 24*40
    
    COL_BLACK = 0
    COL_WHITE = 1
    COL_RED   = 2
    COL_YELLOW = 7 
    COL_LBLUE = 14
    
    R6510 = $0001
    
    ; Zero page temporary registers
    zp_tmp0 = $fb
    zp_tmp1 = $fc
    zp_tmp2 = $fd
    zp_tmp3 = $fe
    zp_tmp4 = $ff
    
    IRQ_VEC = $0314
    
    
    ; VIC registers
    VIC_SCROLY = $d011
    VIC_RASTER = $d012
    VIC_MCTRL = $d018
    VIC_IRQ = $d019
    VIC_IRQMSK = $d01a
    VIC_BORDER = $d020
    VIC_BGCOL1 = $d021
    
    
    K_SCNKEY = $ff9f
    K_GETIN  = $ffe4
    
    ; CIA1 registers
    CIA1_ICR = $DC0D
    
    ROM_CHAR = $D000
    RAM_CHAR = $2000
    ; Use character 64 as our first custom character
    CHAR_OFS = 64
    
    ; Define location of character data for each transition
    CT_BL2BR = RAM_CHAR+96*8
    CT_BR2TR = RAM_CHAR+96*8+8*8
    CT_TR2TL = RAM_CHAR+96*8+16*8
    CT_TL2BL = RAM_CHAR+96*8+24*8
    
    
;*****************************************************************************
; Store global variables here.
;*****************************************************************************
    
; Current mode
MODE_B = 0
MODE_F = 1
MODE_P = 2
MODE_A = 3
MODE_M = 4

cur_mode .byte MODE_P

; Indicate the number to display in the number field
; A value if 255 indicates that no number should be shown
num_to_display .byte 0

; Bckground and foregroudn colours
bg_colour .byte 0
fg_colour .byte 0

; Current pattern number
cur_pattern .byte 0

; Store the raster line where the menu starts here.  This
; differs between PAL and NTSC.  The value is set when initializing
; raster interrupt, based on the value stored by the Kernel at
; address $02A6
raster_menu .byte 0

; Set to 1 to enable continuous animation
cont_anim .byte 0 
; Set to 1 to perform a single step
single_step .byte 0
; Set to 1 to quite program
quit    .byte 0


    
start:  
    ; Initialize variables
    ; This is not tpically needed if the program is run once, since all variables
    ; are pre-initialized in the compiled binary, but if we quite the program and run 
    ; it again, we need to re- initialize some critical variables.
    lda #0
    sta step_cnt
    sta quit
    sta cur_pattern
    sta cont_anim
    sta num_to_display
    ; Default mode is pattern select mode
    lda #MODE_P
    sta cur_mode
    ; Deafault background is black
    lda #COL_BLACK
    sta bg_colour
    sta VIC_BORDER
    sta VIC_BGCOL1
    ; Default foreground is white
    lda #COL_WHITE
    sta fg_colour
    
    ; Default speed is 4
    lda #4
    sta delay_cnt
    sta anim_speed
    
    
    ; Copy chracters to RAM
    jsr copy_char_to_ram
    
    ; Tell VIC to get characters from RAM_CHAR ($2000/
    lda VIC_MCTRL
    and #~$0e
    ora #$08
    sta VIC_MCTRL
    
    ; Draw the initial pattern
    jsr set_pattern
    
    ; Install the custom IRQ
    jsr install_irq
    
    ; Now we wait until the RUN/STOP key is pressed
    ; See if a key is pressed
main_loop:

    jsr handle_menu
    lda quit
    beq main_loop

    ; Clear the screen 
    ldx #$00
clear_loop:
    lda #$20            ; space
    sta SCREEN,x        ; Write to screen memory (first 256 bytes)
    sta SCREEN+$100,x   ; Next 256 bytes
    sta SCREEN+$200,x   ; Next 256
    sta SCREEN+$300-24,x    ; Last 256-24 (streen is only 1000 bytes
    inx
    bne clear_loop    

    jsr restore_irq
    ; Tell VIC to get characters from the usual place in ROM ($1000)
    lda VIC_MCTRL
    and #~$0e
    ora #$04
    sta VIC_MCTRL
    
    rts
    

;******************************************************************************    
; Fill the screen with a repeating pattern
; Each pattern is described by a small structure indicating the width and
; height of the pattern, followed by the pattern data.
; The pattern is then repeated over the full screen width and and the first 
; 24 lines. of the screen.
;******************************************************************************    
draw_pattern .proc
        jmp start
        ; Define variable in the current procedure scope to prevent name clashes
line_cnt .byte 0
char_cnt .byte 0
h_cnt    .byte 0
v_cnt    .byte 0
ofs_temp .byte 0
    
start:    
    ; Assume A is loaded with the pattern number.  The pattern number is used
    ; to lookup the start address of the pattern using the pattern address table.
    
    ; First lookup the start address of the pattern structure.
    ; This address will be placed in zp zp_tmp2/zp_tmp3
    ; Multiply A by 2 since each address consists of two bytes
    asl 
    tax
    lda pattern_addr_tbl, X
    sta zp_tmp2
    lda pattern_addr_tbl+1,X
    sta zp_tmp3
   
    ; Setup pointer to screen memory in zp_tmp0 and zp_tmp1
    lda #<SCREEN
    sta zp_tmp0
    lda #>SCREEN
    sta zp_tmp1

    ; Start with line_cnt = v_cnt = 0
    lda #0
    sta line_cnt
    sta v_cnt
    
line_loop:
    ; Repeat for one line
    lda #0
    sta char_cnt
    sta h_cnt
    ; Pre-calculate the offset from the start of the pattern table
    ; due to the lines already drawn
    ldx v_cnt
    ; Get the number of characters per line in the pattern
    ldy #0
    lda (zp_tmp2), Y
    ; Multiple X by A and return result in A
    jsr small_mult
    ; Save this so that it can be used for each character
    sta ofs_temp
    
char_loop:  
    ; Get offset due to vertical lines already done
    lda ofs_temp
    ; We now need to add the h_cnt
    clc
    adc h_cnt
    ; Lastly add the offset of the two header bytes
    adc #$02
    ; A is now the offset from the start of the pattern structure.
    tay
    ; Get the character
    lda (zp_tmp2), Y
    ; Add the offset for the character code
    adc #CHAR_OFS
    ; Get the offset from the start of the line on SCREEN
    ldy char_cnt
    ; Write the pattern character to screen memory
    sta (zp_tmp0), Y

    ; Increment the h_cnt, wrap when reaching the horisontal size of the pattern
    inc h_cnt
    ; Load horizontal size of the pattern
    ldy #0
    lda (zp_tmp2), Y
    cmp h_cnt
    bne skip1
    ; Zero h_cnt
    lda #0
    sta h_cnt
skip1:
    ; Increment character counter.  Have we reached the end of the line?
    inc char_cnt
    lda #40
    cmp char_cnt
    bne char_loop           ; If not, go back and do next character.
    ; We reached the end of the line.  
    ; Increment v_cnt and wrap if needed
    inc v_cnt
    ; Load vertical size of the pattern
    ldy #1
    lda (zp_tmp2), Y
    cmp v_cnt
    bne skip2
    ; Zero v_cnt
    lda #0
    sta v_cnt
skip2:
    ; Add 40 to the screen pointer
    lda #40
    clc
    adc zp_tmp0
    sta zp_tmp0
    lda #00
    adc zp_tmp1
    sta zp_tmp1
    ; Increment the line counter and see if we are done with the image
    inc line_cnt
    lda #24         ; Stop before line 24
    cmp line_cnt
    bne line_loop
    
    jsr update_fg_col
    
    ; Lastly, restore the four characters used in the patterns
    ; (characters 64-67) to the first symbol of each transition
    ldx #$07
loop:
    lda CT_BL2BR,x
    sta RAM_CHAR+CHAR_OFS*8,x
    lda CT_BR2TR,x
    sta RAM_CHAR+CHAR_OFS*8+8,x
    lda CT_TR2TL,x
    sta RAM_CHAR+CHAR_OFS*8+16,x
    lda CT_TL2BL,x
    sta RAM_CHAR+CHAR_OFS*8+24,x
    dex
    bpl loop
    
    ; Lastly lastly, reset the symbol mapping table
    lda #BL
    sta symbol_tbl
    lda #BR
    sta symbol_tbl+1
    lda #TR
    sta symbol_tbl+2
    lda #TL
    sta symbol_tbl+3
    
    rts
    .endproc
    
    
;******************************************************************************    
; Update the foreground colour of the pattern.
;******************************************************************************    
update_fg_col .proc
    ; Fill colour memory
    lda #<COLMAP
    sta zp_tmp0
    lda #>COLMAP
    sta zp_tmp1
    ; Do 24-1 lines max
    lda #24
    sta zp_tmp2
    
col_line_loop:
    ; Repeat for one line
    ldy #0
    ; Get colour
    lda fg_colour
col_loop:    
    ; Store in colour memory
    sta (zp_tmp0), y
    iny
    cpy #40
    bne col_loop
    ; We have reached the end of the line
    ; Add 40 to the pointer
    lda #40
    clc
    adc zp_tmp0
    sta zp_tmp0
    lda #00
    adc zp_tmp1
    sta zp_tmp1
    ; Do another line?
    dec zp_tmp2
    bne col_line_loop
    rts
    .endproc

    
;******************************************************************************    
; Implement a multiplier by iteratively adding A to itself X times.
; This is efficient enough for the small values used here.
;******************************************************************************    
small_mult .proc 
    ; Store A in a temporary variable
    sta zp_tmp4
    lda #0          ; A is our sum.  Start at 0
    cpx #0
go_again:
    bne do_add
    ; Done - result is in A
    rts
do_add:
    clc         ; Ignore all carries
    adc zp_tmp4 ; Add temp variable to our accumulator
    dex
    jmp go_again 
    .endproc
    
    
   
;******************************************************************************    
; Copy the ROM character set to the RAM
;******************************************************************************    
copy_char_to_ram .proc
    ; First disable interrupts while we do this.
    sei
    ; Now enable the CHARGEN 
    lda R6510
    and #~$04
    sta R6510
    ; Use Indirect-Indexed mode
    ; Source in zp_tmp0:zp_tmp1, dest in zp_tmp2:zp_tmp3
    lda #$00
    sta zp_tmp0
    sta zp_tmp2
    lda #>ROM_CHAR
    sta zp_tmp1
    lda #>RAM_CHAR
    sta zp_tmp3
    ldx #$09
out_loop:    
    ldy #$00
in_loop:
   lda (zp_tmp0),Y       ; Load byte from Source
    sta (zp_tmp2),Y      ; Write byte to destination
    iny
    bne in_loop        ; Repeat for all 256 bytes in a page.
    dex
    beq done           ; we are done
    ; Adjust the high bytes of the zero page addresses
    inc zp_tmp1
    inc zp_tmp3
    jmp out_loop
done:
    ; Hide CHARROM again
    lda R6510
    ora #$04
    sta R6510
    
    ; Copy the custom characters to the RAM character set.  
    ; Use offset 96-127
    ; Copy 64*4 = 256 bytes
    ldx #$00
loop:
    lda custom_char_data,x
    sta CT_BL2BR,x
    inx
    bne loop
    
    ; re-enable interrupts
    cli
    rts
    .endproc
    
    
;******************************************************************************    
; Install the VIC interrupt that we will use to time and
; syncrhonise the transitions to.
;******************************************************************************    
old_irq_vec:
    .word 0

install_irq .proc
    ; Disable interrupt from the CIA (normal timer interrupt)
    lda #$7F
    sta CIA1_ICR
    ; Make sure all interrupts are disabled
    sei
    ; Store old vector (just to be nice)
    lda IRQ_VEC
    sta old_irq_vec
    lda IRQ_VEC+1
    sta old_irq_vec+1
    ; Install new interrupt
    lda #<custom_irq
    sta IRQ_VEC
    lda #>custom_irq
    sta IRQ_VEC+1
    ; See if this is a PAL or NTSC VIC
    ; For PAL menu line starts at raster 250 - 8 (end of screen - one row)
    ldx #250-8
    lda $02A6
    bne skip_ntsc 
    ; Flag is 0, so it is NTSC
    dex
skip_ntsc:
    stx raster_menu
    txa
    ; Set the raster line interrupt
    sta VIC_RASTER
    lda VIC_SCROLY
    and #$7f            ; Clear upper bit
    sta VIC_SCROLY
    ; Start at raster zone 0 (start of menu)
    lda #0
    sta raster_zone
    ; Enable raster interrupt on VIC
    lda #$81
    sta VIC_IRQMSK
    cli
    rts
    .endproc
    
restore_irq .proc
    ; Disable raster interrupt in VIC
    lda #$80
    sta VIC_IRQMSK  
    ; Disable interrupts
    sei
    ; Restore interrupt vector
    lda old_irq_vec
    sta IRQ_VEC
    lda old_irq_vec+1
    sta IRQ_VEC+1
    ; Enable CIA interrupts again
    lda #$81
    sta CIA1_ICR
    cli
    rts
    .endproc
    
    
    
;******************************************************************************    
; Raster interrupt. 
; We toggle between two raster locations.  
; The first is either line 250-8 (PAL) or line 249-8 (NTSC).  This is the line
; where the menu text starts.  At this point eh background is set to black
; and the animation (if needed) us performed.  The next interrupt is then 
; set at line 49, which is just before the active screen area.  The Background
; is set back to the selected colour and the interruot is reset for the 
; line where the menu starts.  
;******************************************************************************    
raster_zone .byte 0
anim_speed  .byte 0
delay_cnt   .byte 0

    ; This is my custom interrupt.  
custom_irq .proc
    ; Note that the ROM interrupt has already saved the register and 
    ; pushed the status.
    ; read VIC IRQ register
    lda VIC_IRQ
    sta VIC_IRQ         ; Acknowlege any interrupt
    and #$01            ; Raster interrupt?
    bne raster_int
    ; Not a raster interrupt.  Must be a timer interrupt so 
    ; go off and do that.
    jmp (old_irq_vec)

raster_int:
    lda #0
    cmp raster_zone
    bne raster_zone_1
    ; This is rater zone 1
    ; Change background colour to black
    lda #COL_BLACK
    sta VIC_BGCOL1
    ; Set next raster interrupt at line 49 - just before the active image
    lda #49            ; Lower 8 bits
    sta VIC_RASTER
    lda #$01
    sta raster_zone

    ; Now also possibly run the animation
    lda cont_anim
    bne auto_anim
    ; We are in manual mode.  See if a manual command was reveived
    ldx single_step
    beq skip            ; No, so just skip
    ; Single step commanded.  
    dec single_step
    jmp do_transition
auto_anim: 
    lda anim_speed   
    dec delay_cnt
    bne skip            
    sta delay_cnt       ; Restore delay_cnt to anim_speed
do_transition:
    jsr do_transitions
skip:

    jmp raster_end
    
raster_zone_1:
    ; We are in raster zone 1
    ; Restore background colour
    lda bg_colour
    sta VIC_BGCOL1
    ; Set next raster interrupt at line where menu starts
    lda raster_menu            ; Lower 8 bits
    sta VIC_RASTER
    lda #$00
    sta raster_zone
    ; Call Kernel routine to scan keyboard.
    jsr K_SCNKEY  
   
raster_end:   
    
;int_end:
    pla
    tay
    pla
    tax
    pla
    rti
    .endproc
    

;******************************************************************************    
; This function performs the animation transistion of the symbols.
; It is called by the raster interrupt.
;******************************************************************************    
 
; The transistions work as follows:
; We have four symbols that we use to build the patterns with.  These are
; 45 degree triangles in the bottom left, bottom rightm top right and top left.
; These are numbered as follows: BL=0, BR=1, TR=2, TL = 3
; We map these four symbols to four characters.  The characters we use are 
; characters 64 to 67.  By default, we load the patterns for the the four
; symbols into the four characters (1:1). 
; (BL, BR, TR or TL)
; We also keep a mapping of symbols to chracters in the symbol_tbl.
; Initialy this mapping is setup to map BL to character 64, BR to 65,
; TR to 66 and TL to 67
; During an animation, we transition from one symbol to the next 
; in 8 steps using a sequence of custom character patterns:
; CT_BL2BR: BL to BR-1
; CT_BR2TR: BR to TR-1
; CT_TR2TL: TR to TL-1
; CT_TL2BL: TC to BL-1
; We simply copy the correct pattern to the patterns of character 64-67 - 
; instantly changing all chracters on the screen.  Once we reach the 8th step,
; we rotate the mapping of symbols to character which is held in the symbol_tbl
; table.  The transition is now complete and can go on to the next sequence.

     
; Define symbol lookup table.  All patterns are made with four characters.
; The index into the table is te character number, and 
; the contents is the symbol to use.
; We use zero-page location for this.
symbol_tbl = $03        ; Symbol table zp03 to zp06
        

; Define a lookup table containing the offsets from the start of the transitions (CT_BL2BR)
; for each symbol.  This can be calculate (it is simply the symbol * 64), but I think the 
; table lookup is simpler and more efficient)
char_ofs_tbl:
    .byte 0
    .byte 8*8
    .byte 2*8*8
    .byte 3*8*8

char_cnt    .byte 0
 
 
; Use the following Zero-pagge addresses for temporary storage
zp_ram_char_lo = $61   
zp_ram_char_hi = $62  
zp_temp = $63 

; Current step counter in the animation
step_cnt    .byte 0

  
do_transitions .proc
      
    ; Store high byte of RAM_CHAR into ZP.
    ; We will calculate the low byte below and store it a bit later.
    lda #>RAM_CHAR+CHAR_OFS*8
    sta zp_ram_char_hi
    
    ; Repeat for all four characters.  Count from 0 to 3
    lda #$00
    sta char_cnt

char_loop:    
    lda char_cnt
    tax 
    ; Multiply character by 8 to get the offset from the 
    ; start of RAM_CHAR
    asl
    asl
    asl
    sta zp_ram_char_lo
    ; Now lookup the current symbol for this character from symbol_tbl.  
    ldy symbol_tbl,x
    ; Next lookup the offset from RAM_CHAR where this symbol is located
    lda char_ofs_tbl,y
    ; Store this temporarily in zp
    sta zp_temp
    ; Get the transition step number
    lda step_cnt
    ; Multiply by 8 since there are 8 bytes per character
    asl
    asl
    asl
    adc zp_temp     ; Add offset.  A now contains the offset where the next transition character 
                    ; starts
    tax
    ; Now we need to copy 8 bytes from CT_BL2BR+X to address located in ZTEMP0 + Y
    ldy #$00
inner_loop:    
    lda CT_BL2BR,x
    sta (zp_ram_char_lo),y
    inx
    iny
    cpy #$08
    bne inner_loop
    ; Now do next character
    ldx char_cnt
    inx
    stx char_cnt
    cpx #$04
    bne char_loop
    
    ; See if we are done with the transition
    ldx step_cnt
    inx
    stx step_cnt
    cpx #$08
    bne done
    ; Adjust the four symbols by adding one to each, and wrap after the fourth symbol
    ldx symbol_tbl
    inx
    txa
    and #$03            ; Wrap 4 back to 0
    sta symbol_tbl
    ldx symbol_tbl+1
    inx
    txa
    and #$03
    sta symbol_tbl+1
    ldx symbol_tbl+2
    inx
    txa
    and #$03
    sta symbol_tbl+2
    ldx symbol_tbl+3
    inx
    txa
    and #$03
    sta symbol_tbl+3

    ; Reset the step counter
    lda #$00
    sta step_cnt
    
done:
    rts
    .endproc
    
; Define the menu string
; The '@' character marks where the number should be inserted
menu_str .text "[b] [f] [p] [a] [m]   [<] @  [>]     [q]"
         .byte 255

; Define a small lookup table that contains the 
; start and end index of each mode within the 
; menu text string.
; Used to highlight each mode as it is selected.
mode_highlight_tbl: .byte 0,3     ; Index 0 for MODE_B
                    .byte 4,7     ; Index 4 for MODE_F
                    .byte 8,11     ; Index 8 for MODE_P
                    .byte 12,15    ; Index 12 for MODE_A
                    .byte 16,19    ; Index 16 for MODE_M
 
    
    
;******************************************************************************  
; Draws the menu bar at the bottom.
; also inserts the number to display between yhr '<' an '>'.
; The bar is drawn every time the animation raster interrput occurs.
;******************************************************************************  
draw_menu .proc
    ; The menu is always drawn at the bottom of the screen, with yellow text on black background
    ldx #0
repeat:
    lda menu_str,x          ; Read character from string
    cmp #255                ; End of string?
    beq done
    ; See if the character needs to be inverted
    pha
    lda cur_mode            ; Get current mode
    asl                     ; Multiply by 2
    tay                     ; Use this as index (y)
    txa                     ; Get current position in string into A
    ; Test if current index is less than highlight start for current mode
    cmp mode_highlight_tbl,y
    bcc no_invert
    ; If not, see if current position is larger or equal to end of highlight
    cmp mode_highlight_tbl+1,y
    bcs no_invert
    ; We need to invert
    pla
    ora #$80        ; Set msb, so inverted character
    jmp cont
no_invert:
    pla
cont:
    ; See if the character is the number field
    bne display_char
    ; We have reached the number field 
    lda num_to_display
    cmp #255
    bne do_number
    ; No number to display.
    ; Print a space
    lda #$20
    jmp display_char
do_number:
    ; display the number between < and >
    ; Divide number by 10
    jsr div_by_10
    ; Get remainder
    lda zp_tmp0
    clc
    adc #$30        ; Convert to correct screen code
    ; display least significant digit (right-most digit)
    sta SCREEN+MENU_OFS+1,x
    lda #COL_YELLOW
    sta COLMAP+MENU_OFS+1,x
    ; Get previous quotient, and repeat
    lda zp_tmp1
    jsr div_by_10
    lda zp_tmp0
    bne skip1       ; If digit is 0, supress it 
    lda #$f0        ; Adding $30 will give $20 (space)
skip1:
    clc
    adc #$30
    ; display most significant digit
    sta SCREEN+MENU_OFS,x
    lda #COL_YELLOW
    sta COLMAP+MENU_OFS,x
    
    ; We did two characters
    inx
    inx
    jmp repeat
    
display_char:   
    sta SCREEN+MENU_OFS,x
    lda #COL_YELLOW
    sta COLMAP+MENU_OFS,x
    inx
    jmp repeat 
    
done:
    rts
    .endproc

    
    
; Divide an 8 bit number by 10 and return quotient and remainder.
; Used to display number.
; Number is passed in A.
; Quotient is in zp_tmp1, remainder in zp_tmp0
div_by_10 .proc
    ; save x
    sta zp_tmp0
    txa
    pha
    ; Prepare by shifting the first four bits
    ; (since 10 > 7)
    ; Do 4 more bits
    ldx #4
    lda #0
    sta zp_tmp1
    asl zp_tmp0
    rol 
    asl zp_tmp0
    rol 
    asl zp_tmp0
    rol 
repeat:    
    asl zp_tmp0
    rol 
    ; See if we can subtract 10 without going negative.
    cmp #10
    bmi skip
    ; 10 goes in.  Subtact it
    sbc #10
skip:    
    ; Shift carry into quotient
    ; C will be set if 10 was subtracted without borrow.  C will be cleared if not.
    rol zp_tmp1
    dex
    bpl repeat
    ; We are done. 
    sta zp_tmp0
    ; Quotient is in zp_tmp1, remainder is in zp_tmp0
    ; Restore x
    pla
    tax  
    rts
    .endproc
    
    
    
    
;******************************************************************************  
; Handles the menu.  Inculde keypresses, mode changes and value increments /
; decrements.
;******************************************************************************      
handle_menu .proc
    jsr draw_menu
    ; See if there is another character avaiable
    jsr K_GETIN
    bne has_key
    ; No key, so exit
    jmp end
has_key:
    cmp #81     ; ASCII for 'Q'
    bne check_b
    ; Q was pressed.  Set quit flag.
    lda #1
    sta quit
    jmp end

check_b:
    cmp #66     ; ASCII for 'B'
    bne check_f
    ; User pressed 'B'
    ; Activate Background mode
    lda #MODE_B
    sta cur_mode
    lda bg_colour
    sta num_to_display
    jmp end
    
check_f:
    cmp #70     ; ASCII for 'F'
    bne check_p
    ; User pressed 'F'
    ; Activate Foreground mode
    lda #MODE_F
    sta cur_mode
    lda fg_colour
    sta num_to_display
    jmp end
    
check_p:
    cmp #80     ; ASCII for 'P'
    bne check_a
    ; User pressed 'P'
    ; Activate Pattern mode
    lda #MODE_P
    sta cur_mode    
    lda cur_pattern
    sta num_to_display
    jmp end

check_a:
    cmp #65     ; ASCII for 'A'
    bne check_m
    ; User pressed 'A'
    ; Activate Animation mode
    lda #MODE_A
    sta cur_mode
    ; Set animation speed to 4
    lda #1
    sta cont_anim
    lda anim_speed
    sta num_to_display
    jmp end

check_m:
    cmp #77     ; ASCII for 'M'
    bne check_lt
    ; User pressed 'M'
    ; Activate Animation mode
    lda #MODE_M
    sta cur_mode
    ; In manual mode, stop the animation
    lda #0
    sta cont_anim
    lda #$ff            ; Do not display a number
    sta num_to_display
    jmp end

check_lt:
    cmp #44     ; ASCII for ','  ('<')
    bne check_gt
    ; User pressed '<'
    ; Decrement someting - depends on mode
    lda cur_mode
    cmp #MODE_B
    bne lt_check_mode_f
    ; Decrement background colour, wrap to 15 below 0
    dec bg_colour
    bpl lt_set_bg_col
    lda #15
    sta bg_colour
lt_set_bg_col:
    lda bg_colour
    sta VIC_BGCOL1
    sta VIC_BORDER
    sta num_to_display
    jmp end
    
lt_check_mode_f:
    cmp #MODE_F
    bne lt_check_mode_p
    ; Decrement the foreground colour, wrap to 15 if less than 0
    dec fg_colour
    bpl lt_set_fg_col
    lda #15
    sta fg_colour
lt_set_fg_col:
    jsr update_fg_col
    lda fg_colour
    sta num_to_display
    jmp end
    
lt_check_mode_p:    
    cmp #MODE_P
    bne lt_check_mode_a
    ; Decrement the pattern
    dec cur_pattern
    bpl lt_skip_p_wrap
    lda #TOT_PATTERNS-1
    sta cur_pattern
lt_skip_p_wrap:
    ; Now set the new pattern
    jsr set_pattern
    lda cur_pattern
    sta num_to_display
    jmp end
    
lt_check_mode_a:
    cmp #MODE_A
    bne lt_check_mode_m
    ; Decrement the animation speed.
    ; We do this in multiples of 2
    lda anim_speed
    asl
    cmp #$80
    bne lt_inc_anim_skip
    ; Value reached 128, wrap around to 1
    lda #1
lt_inc_anim_skip:
    sta anim_speed
    sta delay_cnt
    sta num_to_display
    jmp end

    
lt_check_mode_m:
    cmp #MODE_M
    bne done
    

done:    
    jmp end


check_gt:
    cmp #46     ; ASCII for '.' ('>')
    bne done
    ; User pressed '>'
    ; Increment someting - depends on mode
    lda cur_mode
    cmp #MODE_B
    bne gt_check_mode_f
    ; Increment background colour, wrap to 0 from 15
    inc bg_colour
    lda #15
    cmp bg_colour
    bpl gt_set_bg_col
    lda #0
    sta bg_colour
gt_set_bg_col:
    lda bg_colour
    sta VIC_BGCOL1
    sta VIC_BORDER
    sta num_to_display
    jmp end
    
gt_check_mode_f:
    cmp #MODE_F
    bne gt_check_mode_p
    ; Inrement the foreground colour, wrap to 0 from 15
    inc fg_colour
    lda #15
    cmp fg_colour 
    bpl gt_set_fg_col
    lda #0
    sta fg_colour
gt_set_fg_col:
    jsr update_fg_col
    lda fg_colour
    sta num_to_display
    jmp end
    
gt_check_mode_p:  
    cmp #MODE_P
    bne gt_check_mode_a
    ; Increment the pattern
    inc cur_pattern
    lda #TOT_PATTERNS-1
    cmp cur_pattern
    bpl gt_skip_p_wrap
    lda #0
    sta cur_pattern
gt_skip_p_wrap:
    ; Now set the pattern
    jsr set_pattern
    lda cur_pattern
    sta num_to_display
    jmp end
    
gt_check_mode_a:
    cmp #MODE_A
    bne gt_check_mode_m
    ; Increment the animation speed
    ; We do this in multiples of 2
    lda anim_speed
    lsr 
    bne gt_dec_anim_skip
    ; Value reached 0, wrap around to 64
    lda #64
gt_dec_anim_skip:
    sta anim_speed
    sta delay_cnt
    sta num_to_display
    jmp end
    
gt_check_mode_m:
    cmp #MODE_M
    bne end
    ; Advance animation by a single step
    lda #1
    sta single_step
    
    jmp end
   
end:
    rts
    .endproc


; Set the pattern.
set_pattern .proc
    ; Disable interrupts to prevent changes while we draw the pattern.
    sei
    lda cur_pattern
    jsr draw_pattern
    ; Variables associated with eh animation
    lda #0
    sta step_cnt
    cli
    rts
    .endproc
    
;******************************************************************************  

    ; Define custom character data.  The data consists of four transitions,
    ; where each trasition is 8 characters long.
    ; That is 8*8 = 64 bytes per transition
    
custom_char_data:
    ;Bottom Left to Bottom right
   .byte $80,$C0,$E0,$F0,$F8,$FC,$FE,$FF,$00,$80,$C0,$E0,$F8,$FC,$FE,$FF
   .byte $00,$00,$80,$E0,$F8,$FE,$FF,$FF,$00,$00,$00,$C0,$FC,$FF,$FF,$FF
   .byte $00,$00,$00,$00,$FF,$FF,$FF,$FF,$00,$00,$00,$03,$3F,$FF,$FF,$FF
   .byte $00,$00,$01,$07,$1F,$7F,$FF,$FF,$00,$01,$03,$07,$1F,$3F,$7F,$FF
    ; Bottom right to top right
   .byte $01,$03,$07,$0F,$1F,$3F,$7F,$FF,$01,$03,$07,$0F,$0F,$1F,$3F,$7F
   .byte $03,$07,$07,$0F,$0F,$1F,$1F,$3F,$07,$07,$0F,$0F,$0F,$0F,$1F,$1F
   .byte $0F,$0F,$0F,$0F,$0F,$0F,$0F,$0F,$1F,$1F,$0F,$0F,$0F,$0F,$07,$07
   .byte $3F,$1F,$1F,$0F,$0F,$07,$07,$03,$7F,$3F,$1F,$0F,$0F,$07,$03,$01
    ; Top right to top left
   .byte $FF,$7F,$3F,$1F,$0F,$07,$03,$01,$FF,$7F,$3F,$1F,$07,$03,$01,$00
   .byte $FF,$FF,$7F,$1F,$07,$01,$00,$00,$FF,$FF,$FF,$3F,$03,$00,$00,$00
   .byte $FF,$FF,$FF,$FF,$00,$00,$00,$00,$FF,$FF,$FF,$FC,$C0,$00,$00,$00
   .byte $FF,$FF,$FE,$F8,$E0,$80,$00,$00,$FF,$FE,$FC,$F8,$E0,$C0,$80,$00
    ; Top left to bottom left
   .byte $FF,$FE,$FC,$F8,$F0,$E0,$C0,$80,$FE,$FC,$F8,$F0,$F0,$E0,$C0,$80
   .byte $FC,$F8,$F8,$F0,$F0,$E0,$E0,$C0,$F8,$F8,$F0,$F0,$F0,$F0,$E0,$E0
   .byte $F0,$F0,$F0,$F0,$F0,$F0,$F0,$F0,$E0,$E0,$F0,$F0,$F0,$F0,$F8,$F8
   .byte $C0,$E0,$E0,$F0,$F0,$F8,$F8,$FC,$80,$C0,$E0,$F0,$F0,$F8,$FC,$FE
    
; Use character 64-67 for four unique triangle symbols
BL = 0
BR = 1
TR = 2
TL = 3
    
    
; Patterns are spcified as follows:
; ByteOfs   Value
;  0         HNum: Number of horizontal characters
;  1         VNum: Number of vertical lines
;  2-2+HNum*VNum : Data: Pattern data

ptrn_cnt := 0

pattern_A:      ;0
    .byte 1
    .byte 1
    .byte BL

ptrn_cnt += 1

pattern_B:      ;1
    .byte 1
    .byte 2
    .byte BL
    .byte TR

ptrn_cnt += 1

pattern_C:      ;2
    .byte 2
    .byte 2
    .byte BL, TR    ; 0 2
    .byte TR, BL    ; 2 0

ptrn_cnt += 1

pattern_D:      ;3
    .byte 2
    .byte 2
    .byte TL, BL    ; 3 0
    .byte TR, BR    ; 2 1

ptrn_cnt += 1

pattern_E:      ;4
    .byte 4
    .byte 4
    .byte TL, TR, BR, BL   
    .byte TR, TL, BL, BR   
    .byte BR, BL, TL, TR
    .byte BL, BR, TR, TL

ptrn_cnt += 1

pattern_F:      ; 5 (Same as D effectively)
    .byte 2
    .byte 2
    .byte TL, TR    ; 3 2
    .byte BL, BR    ; 0 1

ptrn_cnt += 1

pattern_G:      ; 6
    .byte 4
    .byte 4
    .byte BL, TR, BL, TR
    .byte TR, BL, TR, BL
    .byte TR, BL, TR, BL
    .byte BL, TR, BL, TR 

ptrn_cnt += 1

pattern_H:      ; 7
    .byte 4
    .byte 4
    .byte TL, BR, BR, TL
    .byte BR, TL, BR, BR
    .byte BR, BR, TL, BR
    .byte TL, BR, BR, TL

ptrn_cnt += 1

pattern_L:      ; 8
    .byte 4
    .byte 4
    .byte BR, BL, BR, BL
    .byte TR, BR, BL, TL
    .byte BR, TR, TL, BL
    .byte TR, TL, TR, TL

ptrn_cnt += 1

pattern_N:      ; 9  (Same as E)
    .byte 4
    .byte 4
    .byte TL, BL, BR, TR
    .byte TR, BR, BL, TL
    .byte BR, TR, TL, BL
    .byte BL, TL, TR, BR

ptrn_cnt += 1

pattern_O:      ; 10
    .byte 4
    .byte 4
    .byte BR, BL, TL, TR
    .byte TL, TR, BR, BL
    .byte BR, BL, TL, TR
    .byte TL, TR, BR, BL

ptrn_cnt += 1

pattern_P1:     ; 11
    .byte 2
    .byte 2
    .byte BL, BR    ; 0 1
    .byte TR, TL    ; 2 3

ptrn_cnt += 1

pattern_P2:     ; 12
    .byte 2
    .byte 2
    .byte TL, BR   
    .byte BL, TR   

ptrn_cnt += 1

pattern_Q:      ; 13
    .byte 4
    .byte 4
    .byte BR, BR, BL, BL
    .byte TL, TL, TR, TR
    .byte BL, BL, BR, BR
    .byte TR, TR, TL, TL

ptrn_cnt += 1



pattern_U:      ; 14
    .byte 4
    .byte 4
    .byte TL, BR, BL, TR
    .byte BR, BL, TR, TL
    .byte BL, TR, TL, BR
    .byte TR, TL, BR, BL

ptrn_cnt += 1



pattern_X:      ; 14
    .byte 6
    .byte 6
    .byte TR, BL, BR, BL, BL, TR
    .byte TR, TL, TR, TR, BL, BL
    .byte BR, BL, BL, TR, TR, BL
    .byte TR, TR, BL, BL, TR, TL
    .byte BL, TR, TR, BL, BR, BL
    .byte BL, Bl, TR, TL, TR, TR

ptrn_cnt += 1

pattern_Y:      ; 14
    .byte 4
    .byte 4
    .byte TL, BR, BL, TR 
    .byte BR, TL, TR, BL
    .byte TR, BL, BR, TL
    .byte BL, TR, TL, BR

ptrn_cnt += 1


pattern_1:
    .byte 8
    .byte 8
    .byte TL, BR, TL, BR, BL, TR, BL, TR
    .byte BR, TL, BR, TL, TR, BL, TR, BL
    .byte TL, BR, TL, BR, BL, TR, BL, TR
    .byte BR, TL, BR, TL, TR, BL, TR, BL
    .byte TR, BL, TR, BL, BR, TL, BR, TL
    .byte BL, TR, BL, TR, TL, BR, TL, BR
    .byte TR, BL, TR, BL, BR, TL, BR, TL
    .byte BL, TR, BL, TR, TL, BR, TL, BR

ptrn_cnt += 1


pattern_2:
    .byte 6
    .byte 6
    .byte BR, BL, TR, TL, BR, BL
    .byte BL, TR, BL, BR, TL, BR
    .byte TR, BL, TL, TR, BR, TL
    .byte BR, TL, BL, BR, TR, BL
    .byte TL, BR, TL, TR, BL, TR
    .byte TR, TL, BR, BL, TR, TL

ptrn_cnt += 1


pattern_7:
    .byte 10
    .byte 10
    .byte BL, TR, BL, BL, TR, TL, BR, BR, TL, BR
    .byte TR, BL, TR, BL, BL, BR, BR, TL, BR, TL
    .byte BL, TR, BL, TR, BL, BR, TL, BR, TL, BR
    .byte BL, BL, TR, BL, TR, TL, BR, TL, BR, BR
    .byte TR, BL, BL, TR, BL, BR, TL, BR, BR, TL  
    .byte BR, TL, TL, BR, TL, TR, BL, TR, TR, BL
    .byte TL, TL, BR, TL, BR, BL, TR, BL, TR, TR
    .byte TL, BR, TL, BR, TL, TR, BL, TR, BL, TR
    .byte BR, TL, BR, TL, TL, TR, TR, BL, TR, BL
    .byte TL, BR, TL, TL, BR, BL, TR, TR, BL, TR
    
ptrn_cnt += 1

TOT_PATTERNS = ptrn_cnt


    
pattern_addr_tbl:
    .word pattern_A
    .word pattern_B
    .word pattern_C
    .word pattern_D
    .word pattern_E
    .word pattern_F
    .word pattern_G
    .word pattern_H
    .word pattern_L
    .word pattern_N
    .word pattern_O
    .word pattern_P1
    .word pattern_P2
    .word pattern_Q
    .word pattern_U
    .word pattern_X
    .word pattern_Y
    .word pattern_1
    .word pattern_2
    .word pattern_7



    
