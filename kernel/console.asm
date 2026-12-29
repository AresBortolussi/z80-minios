puts:
        ld a,(hl)
        or a
        ret z
        call ROM_PUTC
        inc hl
        jr puts

newline:
        ld a,13
        call ROM_PUTC
        ld a,10
        jp ROM_PUTC

key:
        in a,(UART_LSR)
        and 1
        ret

get_args:
        ld hl,(v+VARS.args)
        or a
        ret

upper:
        cp 'a'
        ret c
        cp 'z'+1
        ret nc
        sub 32
        ret

; Advance HL to the first byte that is not a space and return it in A.
skip_spaces:
        ld a,(hl)
        cp ' '
        ret nz
        inc hl
        jr skip_spaces

; HL = buffer, B = size including the terminator. Returns B = length.
; Ctrl-C returns E_BREAK. LF is ignored, so CR and CR LF both work.
getline:
        ld a,b
        or a
        jr z,.bad
        dec b
        ld c,b                  ; C = free characters, B = capacity
.next:
        call ROM_GETC
        jr c,.next
        cp 13
        jr z,.end
        cp 3
        jr z,.break
        cp 8
        jr z,.rubout
        cp 127
        jr z,.rubout
        cp 32
        jr c,.next
        inc c
        dec c
        jr z,.bell
        ld (hl),a
        inc hl
        dec c
        call ROM_PUTC
        jr .next
.bell:
        ld a,7
        call ROM_PUTC
        jr .next
.rubout:
        ld a,c
        cp b
        jr z,.next
        inc c
        dec hl
        push hl
        ld hl,erase
        call puts
        pop hl
        jr .next
.end:
        ld (hl),0
        ld a,b
        sub c
        ld b,a
        call newline
        or a
        ret
.break:
        ld (hl),0
        call newline
        ld a,E_BREAK
        scf
        ret
.bad:
        ld a,E_SIZE
        scf
        ret
erase:  db 8,32,8,0

putdec:
        ld de,0
        ; fall through
; Print the 32-bit number DEHL without padding.
putdec32:
        xor a
; Print DEHL in at least eight columns when A is nonzero.
putnumber:
        push ix
        ld (v+VARS.padded),a
        ld (v+VARS.number),hl
        ld (v+VARS.number+2),de
        ld ix,powers
        ld c,0                  ; becomes nonzero after the first digit
.digit:
        ld b,'0'-1
.subtract:
        inc b
        ld hl,(v+VARS.number)
        ld e,(ix+0)
        ld d,(ix+1)
        or a
        sbc hl,de
        push hl
        ld hl,(v+VARS.number+2)
        ld e,(ix+2)
        ld d,(ix+3)
        sbc hl,de
        pop de
        jr c,.emit
        ld (v+VARS.number),de
        ld (v+VARS.number+2),hl
        jr .subtract
.emit:
        ld a,(ix+0)             ; the units digit is always printed
        dec a
        jr z,.show
        ld a,b
        cp '0'
        jr nz,.show
        ld a,c
        or a
        ld a,b
        jr nz,.show
        ld a,(v+VARS.padded)
        or a
        jr z,.skip
        ld a,' '
        jr .put
.show:
        ld c,1
        ld a,b
.put:
        call ROM_PUTC
.skip:
        ld a,(ix+0)
        dec a
        jr z,.end
        ld de,4
        add ix,de
        jr .digit
.end:
        pop ix
        or a
        ret
powers: dd 10000000,1000000,100000,10000,1000,100,10,1

; Read a decimal 16-bit number at HL. Returns it in DE; carry if invalid.
number:
        ld de,0
        ld b,0
.digit:
        ld a,(hl)
        sub '0'
        jr c,.end
        cp 10
        jr nc,.end
        push hl
        ld h,d
        ld l,e
        add hl,hl
        jr c,.overflow
        add hl,hl
        jr c,.overflow
        add hl,de
        jr c,.overflow
        add hl,hl
        jr c,.overflow
        ld e,a
        ld d,0
        add hl,de
        jr c,.overflow
        ex de,hl
        pop hl
        inc hl
        inc b
        jr .digit
.end:
        ld a,(hl)
        or a
        jr z,.terminated
        cp ' '
        jr nz,.bad
.terminated:
        ld a,b
        or a
        ret nz
.bad:
        ld a,E_SIZE
        scf
        ret
.overflow:
        pop hl
        jr .bad

; A = error code. Prints it and returns with carry clear.
report:
        push af
        ld hl,error_text
        call puts
        pop af
        ld b,a
        ld hl,messages
.find:
        dec b
        jr z,.print
.skip:
        ld a,(hl)
        inc hl
        or a
        jr nz,.skip
        jr .find
.print:
        call puts
        call newline
        or a
        ret
error_text: db "Error: ",0
messages:
        db "no volume, use FORMAT",0
        db "card not responding or failed",0
        db "file not found",0
        db "name already in use",0
        db "no space",0
        db "directory full",0
        db "invalid name",0
        db "checksum mismatch",0
        db "file not open or already open",0
        db "invalid size or number",0
        db "interrupted",0
        db "transfer failed",0
