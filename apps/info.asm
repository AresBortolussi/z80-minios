; INFO [name]: shows the system version, or the size of a file.
        include "../include/minios.inc"
        org APP_BASE
        call OS_ARGS
        ld a,(hl)
        or a
        jr nz,file_size
        ld hl,(OS_MAGIC)        ; "MO"
        ld de,'M'+'O'*256
        or a
        sbc hl,de
        ret nz
        ld hl,version_text
        call OS_PUTS
        ld a,(OS_MAGIC+4)
        ld l,a
        ld h,0
        call OS_PUTDEC
        ld a,'.'
        call OS_PUTC
        ld a,(OS_MAGIC+5)
        ld l,a
        ld h,0
        call OS_PUTDEC
        jr newline

file_size:
        call OS_STAT
        jr c,missing
        ld a,d
        or e
        jr nz,large
        call OS_PUTDEC
        ld hl,bytes_text
        jp OS_PUTS
large:
        ld hl,large_text
        jp OS_PUTS
missing:
        ld hl,missing_text
        jp OS_PUTS
newline:
        ld hl,newline_text
        jp OS_PUTS

version_text: db "MiniOS interface ",0
bytes_text:   db " bytes"
newline_text: db 13,10,0
large_text:   db "64 KiB or more",13,10,0
missing_text: db "File not available",13,10,0
