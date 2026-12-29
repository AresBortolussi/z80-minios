; ED name: a line editor. The whole text stays in memory; W saves it in one step,
; so an interrupted save leaves the previous version on the card.
        include "../include/minios.inc"
        org APP_BASE

LINE        equ 80
TEXT_LIMIT  equ APP_TOP-1       ; one byte is kept for the terminating zero

start:
        call OS_ARGS
        ld de,file
        ld b,12
.name:
        ld a,(hl)
        or a
        jr z,.named
        cp ' '
        jr z,.named
        ld (de),a
        inc hl
        inc de
        djnz .name
        ld a,(hl)               ; a longer name would silently become another file
        or a
        jr z,.named
        cp ' '
        jr nz,.usage
.named:
        xor a
        ld (de),a
        ld a,(file)
        or a
        jr nz,.open
.usage:
        ld hl,usage_text
        jp OS_PUTS
.open:
        ld hl,text
        ld (text_end),hl
        ld hl,file
        call OS_OPEN
        jr nc,.load
        cp E_NOTFOUND
        jr z,.ready
        cp E_NAME
        jr z,.usage
.unreadable:
        ld hl,unreadable_text
        jp OS_PUTS
.load:
        ld hl,text
        ld bc,TEXT_LIMIT-text
        call OS_READ
        jr c,.unreadable
        ld hl,text
        add hl,bc
        ld (text_end),hl
        ld hl,buffer            ; anything left does not fit
        ld bc,1
        call OS_READ
        jr c,.unreadable
        ld a,b
        or c
        jr z,.ready
        ld hl,large_text
        jp OS_PUTS
.ready:
        call terminate
        call count
        ld hl,help_text
        call OS_PUTS

command:
        ld hl,prompt_text
        call OS_PUTS
        ld hl,buffer
        ld b,LINE
        call OS_GETLINE
        jr c,command
        ld hl,buffer
        ld a,(hl)
        inc hl
        and $df
        jr z,command
        cp 'L'
        jp z,list
        cp 'A'
        jp z,append
        cp 'I'
        jp z,insert_at
        cp 'D'
        jp z,delete
        cp 'W'
        jp z,write
        cp 'Q'
        jr z,quit
        ld hl,help_text
        call OS_PUTS
        jr command

quit:
        ld a,(changed)
        or a
        ret z
        ld hl,discard_text
        call OS_PUTS
        ld hl,buffer
        ld b,3
        call OS_GETLINE
        jr c,command
        ld a,(buffer)
        and $df
        cp 'Y'
        ret z
        jr command

; ---- text ------------------------------------------------------------------

terminate:                      ; add a line end if the last line lacks one
        ld hl,(text_end)
        ld de,text
        or a
        sbc hl,de
        ret z
        add hl,de
        dec hl
        ld a,(hl)
        cp 10
        ret z
        inc hl
        ld de,TEXT_LIMIT
        or a
        sbc hl,de
        ret nc
        add hl,de
        ld (hl),10
        inc hl
        ld (text_end),hl
        ret

count:                          ; HL = number of lines
        ld de,text
        ld hl,0
.next:
        push hl
        ld hl,(text_end)
        or a
        sbc hl,de
        pop hl
        jr z,.end
        ld a,(de)
        inc de
        cp 10
        jr nz,.next
        inc hl
        jr .next
.end:
        ld (lines),hl
        ret

; DE = line number from 1. HL = its first byte; carry when there is no such line.
locate:
        ld a,d
        or e
        scf
        ret z
        ld hl,(lines)
        or a
        sbc hl,de
        ret c
        ld hl,text
.skip:
        dec de
        ld a,d
        or e
        ret z
.byte:
        ld a,(hl)
        inc hl
        cp 10
        jr nz,.byte
        jr .skip

; Read a number at HL into DE. Carry if there is none or it is too large.
number:
        ld a,(hl)
        cp ' '
        jr nz,.start
        inc hl
        jr number
.start:
        ld de,0
        ld b,0
.digit:
        ld a,(hl)
        sub '0'
        jr c,.end
        cp 10
        jr nc,.end
        ld c,a
        ld a,d
        cp 24                   ; 6143 * 10 + 9 still fits in 16 bits
        ccf
        ret c
        push hl
        ld h,d
        ld l,e
        add hl,hl
        add hl,hl
        add hl,de
        add hl,hl
        ld e,c
        ld d,0
        add hl,de
        ex de,hl
        pop hl
        inc hl
        inc b
        jr .digit
.end:
        ld a,b
        or a
        ret nz
        scf
        ret

list:
        call number
        jr nc,.from
        ld de,1
.from:
        ld (line_number),de
        call locate
        jp c,.none
        ld b,20                 ; one screen at a time
.line:
        push bc
        push hl
        ld hl,(line_number)
        call OS_PUTDEC
        ld a,' '
        call OS_PUTC
        pop hl
.byte:
        ld a,(hl)
        inc hl
        cp 10
        jr z,.end
        cp 13
        jr z,.byte
        call OS_PUTC
        jr .byte
.end:
        push hl
        call newline
        ld hl,(line_number)
        inc hl
        ld (line_number),hl
        pop hl
        pop bc
        ld de,(text_end)
        or a
        sbc hl,de
        jp z,command
        add hl,de
        djnz .line
        jp command
.none:
        ld hl,(lines)
        ld a,h
        or l
        jp nz,bad_line
        ld hl,empty_text
        jp message

append:
        ld hl,(text_end)
        jr enter
insert_at:
        call number
        jp c,bad_line
        call locate
        jp c,bad_line
; Insert typed lines at HL until a line holding only a dot.
enter:
        ld (position),hl
.next:
        ld a,':'
        call OS_PUTC
        ld hl,buffer
        ld b,LINE
        call OS_GETLINE
        jp c,command
        ld a,b
        dec a
        jr nz,.store
        ld a,(buffer)
        cp '.'
        jp z,command
.store:
        ld c,b                  ; BC = length plus line end
        ld b,0
        ld hl,buffer
        add hl,bc
        ld (hl),10
        inc bc
        ld hl,(text_end)
        add hl,bc
        ld de,TEXT_LIMIT+1
        or a
        sbc hl,de
        jr nc,.full
        push bc
        ld hl,(text_end)        ; open a gap of BC bytes at the position
        ld de,(position)
        push hl
        or a
        sbc hl,de
        ld b,h
        ld c,l                  ; bytes to move
        pop hl
        pop de                  ; DE = gap
        push de
        push hl
        add hl,de
        ld (text_end),hl
        ex de,hl
        pop hl
        ld a,b
        or c
        jr z,.gap
        dec hl
        dec de
        lddr
.gap:
        pop bc
        ld hl,buffer
        ld de,(position)
        ldir
        ld (position),de
        ld hl,(lines)
        inc hl
        ld (lines),hl
        ld a,1
        ld (changed),a
        jr .next
.full:
        ld hl,full_text
message:
        call OS_PUTS
        jp command
bad_line:
        ld hl,line_text
        jp message

delete:
        call number
        jp c,bad_line
        call locate
        jp c,bad_line
        ld d,h
        ld e,l                  ; DE = start of the line, HL = start of the next
.byte:
        ld a,(hl)
        inc hl
        cp 10
        jr nz,.byte
        push hl
        push de
        ex de,hl
        ld hl,(text_end)
        or a
        sbc hl,de
        ld b,h
        ld c,l
        pop de
        pop hl
        ld a,b
        or c
        jr z,.moved
        ldir
.moved:
        ld (text_end),de
        ld hl,(lines)
        dec hl
        ld (lines),hl
        ld a,1
        ld (changed),a
        jp command

write:
        ld hl,file
        call OS_CREATE
        jr c,.failed
        ld hl,(text_end)
        ld de,text
        or a
        sbc hl,de
        ld b,h
        ld c,l
        ex de,hl
        call OS_WRITE
        jr c,.failed
        call OS_CLOSE
        jr c,.failed
        xor a
        ld (changed),a
        ld hl,saved_text
        jp message
.failed:
        ld l,a
        ld h,0
        push hl
        ld hl,failed_text
        call OS_PUTS
        pop hl
        call OS_PUTDEC
        call newline
        jp command

newline:
        ld hl,newline_text
        jp OS_PUTS

usage_text:      db "Usage: ED name",13,10,0
unreadable_text: db "The file cannot be read",13,10,0
large_text:      db "The file is too large",13,10,0
help_text:       db "L [n] list | A append | I n insert | D n delete | W write | Q quit",13,10
                 db "A and I end with a line holding only a dot.",13,10,0
prompt_text:     db "ed> ",0
discard_text:    db "Discard changes? Y/N ",0
empty_text:      db "Empty",13,10,0
full_text:       db "Memory full",13,10,0
line_text:       db "No such line",13,10,0
saved_text:      db "Saved"
newline_text:    db 13,10,0
failed_text:     db "Not saved, error ",0

changed:     db 0
lines:       dw 0
line_number: dw 0
position:    dw 0
text_end:    dw 0
file:        ds 13
buffer:      ds LINE+1
text:
