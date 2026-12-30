; Z80 MiniOS kernel. Loaded by the ROM from LBA 1 to 8000h.
        include "../include/minios.inc"

ROM_PROMPT  equ $0008
ROM_GETC    equ $000b
ROM_PUTC    equ $000e
UART_DATA   equ $80
UART_LSR    equ $85

; Work area. F000h belongs to the ROM: nonzero means "a program was uploaded".
ROM_LOADED  equ $f000
line        equ $f010           ; 80-byte command line
LINE_SIZE   equ 80
vars        equ $f060
chunk       equ $f100           ; 128-byte copy and transfer block
rbuf        equ $f200           ; sector being read
wbuf        equ $f400           ; sector being written
region_list equ $f600           ; 64 pairs of 16-bit first/end sectors
directory   equ $9800           ; 2 KiB copy of the current directory
KERNEL_END  equ $9800

        struct VARS
args        dw 0
ident       db 0                ; card identified since boot
flush       db 0                ; card implements FLUSH CACHE
capacity    dw 0                ; usable sectors, at most 65535
volume      db 0                ; 0 when mounted, otherwise the error
name        ds 12
name2       ds 12
r_open      db 0
r_first     dw 0
r_next      dw 0
r_sectors   dw 0                ; still to be read from the card
r_tail      dw 0                ; valid bytes in the last sector
r_ptr       dw 0
r_avail     dw 0                ; unread bytes in rbuf
r_crc       dw 0
r_want      dw 0
r_end       dw 0
w_open      db 0
w_name      ds 12
w_first     dw 0
w_next      dw 0
w_end       dw 0
w_pos       dw 0
w_crc       dw 0
w_source    dw 0
best        dw 0
best_at     dw 0
regions     db 0
number      ds 4
padded      db 0
x_block     db 0
x_tries     db 0
x_left      dw 0
x_exact     db 0
gen         ds 4
        ends
v       equ vars
        assert vars + VARS <= chunk

        org $8000
        jp cold
        db "MOS1",1,1
        defs $8010-$,0
        jp finished             ; EXIT
        jp ROM_GETC
        jp ROM_PUTC
        jp puts
        jp key
        jp getline
        jp putdec
        jp get_args
        jp file_open
        jp file_read
        jp file_create
        jp file_write
        jp file_close
        jp file_abort
        jp file_delete
        jp file_rename
        jp file_entry
        jp file_stat
        jp bank_get
        jp bank_put
        jp bank_probe

cold:
        di
        ld sp,0
        ld hl,vars
        ld de,vars+1
        ld bc,VARS-1
        ld (hl),0
        ldir
        ld hl,banner
        call puts
        call mount
        call c,report
        jr prompt

; A program returned, called EXIT or could not be started.
finished:
prompt:
        ld sp,0
        xor a
        ld (ROM_LOADED),a
        ld (v+VARS.r_open),a
        ld (v+VARS.w_open),a
        ld hl,prompt_text
        call puts
        ld hl,line
        ld b,LINE_SIZE
        call getline
        jr c,prompt
        ld hl,line
        call skip_spaces
        or a
        jr z,prompt
        push hl
        ld ix,commands
.search:
        pop de
        push de
        ld l,(ix+0)
        ld h,(ix+1)
        ld a,h
        or l
        jr z,.program
.compare:
        ld a,(hl)
        or a
        jr z,.end_of_word
        ld a,(de)
        call upper
        cp (hl)
        jr nz,.advance
        inc hl
        inc de
        jr .compare
.end_of_word:                   ; the typed word must end here as well
        ld a,(de)
        or a
        jr z,.found
        cp ' '
        jr z,.found
.advance:
        ld bc,4
        add ix,bc
        jr .search
.found:
        pop bc
        ex de,hl
        call skip_spaces
        ld (v+VARS.args),hl
        ld e,(ix+2)
        ld d,(ix+3)
        push hl
        call remount            ; never trust a directory a program could reach
        pop hl
        ld bc,.done
        push bc
        push de
        ret                     ; HL = arguments
.done:
        call c,report
        jr prompt
.program:
        pop hl
        call run
        call c,report
        jp prompt

commands:
        dw word_dir, cmd_dir, word_type, cmd_type, word_del, cmd_del
        dw word_ren, cmd_ren, word_copy, cmd_copy, word_recv, cmd_recv
        dw word_send, cmd_send, word_check, cmd_check, word_format, cmd_format
        dw word_ver, cmd_ver, word_help, cmd_help, word_query, cmd_help
        dw word_rom, cmd_rom, 0
word_dir:    db "DIR",0
word_type:   db "TYPE",0
word_del:    db "DEL",0
word_ren:    db "REN",0
word_copy:   db "COPY",0
word_recv:   db "RECV",0
word_send:   db "SEND",0
word_check:  db "CHECK",0
word_format: db "FORMAT",0
word_ver:    db "VER",0
word_help:   db "HELP",0
word_query:  db "?",0
word_rom:    db "ROM",0

; HL = program name. ".COM" is added when the name has no extension.
run:
        push hl
        call remount
        pop hl
        ld de,chunk
        ld b,9                  ; eight characters, then room to stop
        ld c,0
.copy:
        ld a,(hl)
        or a
        jr z,.named
        cp ' '
        jr z,.named
        cp '.'
        jr nz,.keep
        ld c,1
        ld b,5
.keep:
        ld (de),a
        inc hl
        inc de
        djnz .copy
        ld a,E_NAME
        scf
        ret
.named:
        call skip_spaces
        ld (v+VARS.args),hl
        ld a,c
        or a
        jr nz,.terminate
        ld hl,extension
        ld bc,4
        ldir
.terminate:
        xor a
        ld (de),a
        ld hl,chunk
        call file_open
        jr nc,.opened
        cp E_NOTFOUND
        scf
        ret nz
        ld hl,unknown
        call puts
        or a
        ret
.opened:
        ld hl,(v+VARS.r_sectors)
        ld a,h
        or l
        jr z,.size
        ld de,1+(APP_TOP-APP_BASE)/512
        or a
        sbc hl,de
        jr nc,.size
        ld hl,APP_BASE
        ld bc,APP_TOP-APP_BASE
        call file_read
        ret c
        xor a
        ld (v+VARS.r_open),a
        ld sp,APP_STACK
        ld hl,finished
        push hl
        ld hl,(v+VARS.args)
        jp APP_BASE
.size:
        ld a,E_SIZE
        scf
        ret

; ---------------------------------------------------------------------------
; Banked RAM expansion (optional, revision B hardware; see HARDWARE.md).
; A write-only latch at port BANK_PORT maps one 32 KiB RAM bank over the
; 0000h-7FFFh window when bit 7 is set, or the boot EEPROM when it is clear.
; The ROM console routines live in that window, so the kernel only pages a
; bank in for the duration of a copy, with interrupts off, and never calls
; a ROM routine while a bank is mapped.
; ---------------------------------------------------------------------------
BANK_PORT   equ $60
BANK_MAP    equ $80             ; bit 7: 1 = banked RAM, 0 = EEPROM
BANK_COUNT  equ 16              ; 32 KiB banks for a 512 KiB expansion SRAM

; OS_BGET: copy BC bytes from bank A, offset DE, into fixed RAM at HL.
bank_get:
        call bank_range_ok
        ret c
        jr z,bank_nothing
        ex de,hl               ; HL = bank offset (source), DE = fixed (dest)
        or BANK_MAP
        out (BANK_PORT),a
        ldir
        xor a
        out (BANK_PORT),a
        or a
        ret

; OS_BPUT: copy BC bytes from fixed RAM at HL into bank A, offset DE.
bank_put:
        call bank_range_ok
        ret c
        jr z,bank_nothing
        or BANK_MAP
        out (BANK_PORT),a
        ldir                   ; (HL) fixed -> (DE) bank window
        xor a
        out (BANK_PORT),a
        or a
        ret

bank_nothing:                   ; LDIR would take a length of 0 as 65536
        xor a
        ret

; Carry clear when DE (offset) + BC (length) <= 8000h, else carry set, A=E_SIZE.
; Zero is set when the length is 0.
bank_range_ok:
        push hl
        ld hl,$8000
        or a
        sbc hl,de
        jr c,.bad
        or a
        sbc hl,bc
        jr c,.bad
        ld h,a                  ; keep the bank number
        ld a,b
        or c                    ; clears carry; zero when there is nothing to do
        ld a,h
        pop hl
        ret
.bad:
        pop hl
        ld a,E_SIZE
        scf
        ret

; OS_BANKS: return A = number of banks that respond (0 if no expansion).
; Writes a two-byte signature to bank 0 and restores it; non-destructive.
bank_probe:
        ld a,BANK_MAP          ; map bank 0
        out (BANK_PORT),a
        ld a,($0000)
        ld c,a                 ; save original byte
        ld a,$a5
        ld ($0000),a
        ld a,($0000)
        cp $a5
        jr nz,.none
        ld a,$5a
        ld ($0000),a
        ld a,($0000)
        cp $5a
        jr nz,.none
        ld a,c
        ld ($0000),a           ; restore
        xor a
        out (BANK_PORT),a
        ld a,BANK_COUNT
        ret
.none:
        ld a,c
        ld ($0000),a
        xor a
        out (BANK_PORT),a
        xor a                  ; 0 banks
        ret

        include "console.asm"
        include "ata.asm"
        include "fs.asm"
        include "commands.asm"
        include "xmodem.asm"

banner:
        db "Z80 MiniOS 1.1 / CF",13,10,0
prompt_text:
        db "os> ",0
extension:
        db ".COM"
unknown:
        db "Unknown command. HELP lists them.",13,10,0
kernel_last:
        assert $ <= KERNEL_END
        display "Kernel bytes: ",/D,$-$8000," of ",/D,KERNEL_END-$8000
