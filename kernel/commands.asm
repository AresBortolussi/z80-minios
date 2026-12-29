cmd_ver:
        ld hl,banner
        call puts
        or a
        ret

cmd_help:
        ld hl,help_text
        call puts
        or a
        ret
help_text:
        db "DIR              list files",13,10
        db "TYPE name        show a file",13,10
        db "COPY from to     copy a file",13,10
        db "REN old new      rename",13,10
        db "DEL name         delete",13,10
        db "RECV name [size] receive, XMODEM-CRC",13,10
        db "SEND name        send, XMODEM-CRC",13,10
        db "CHECK            verify every file",13,10
        db "FORMAT           erase the volume",13,10
        db "VER, ROM         version, ROM prompt",13,10
        db "name [text]      run NAME.COM",13,10,0

cmd_rom:
        jp ROM_PROMPT           ; the shell cleared the ROM upload flag

cmd_dir:
        call need_volume
        ret c
        ld ix,directory+HEAD
        ld b,SLOTS
        ld c,0
.entry:
        ld a,(ix+ENTRY.used)
        or a
        jr z,.next
        inc c
        push bc
        call print_name
        call entry_length
        ld a,1
        call putnumber
        call newline
        pop bc
.next:
        ld de,ENTRY
        add ix,de
        djnz .entry
        ld l,c
        ld h,b
        call putdec
        ld hl,files_text
        call puts
        call largest_free
        srl h                   ; sectors to KiB
        rr l
        call putdec
        ld hl,free_text
        call puts
        or a
        ret
files_text: db " files, ",0
free_text:  db " KiB in the largest free area",13,10,0

; IX = entry. Prints the name in thirteen columns.
print_name:
        push ix
        pop hl
        ld b,12
.character:
        ld a,(hl)
        or a
        jr nz,.show
        ld a,' '
.show:
        call ROM_PUTC
        inc hl
        djnz .character
        ld a,' '
        jp ROM_PUTC

cmd_type:
        call file_open
        ret c
.next:
        ld hl,chunk
        ld bc,128
        call file_read
        ret c
        ld a,b
        or c
        jr z,.end
        ld b,c
        ld hl,chunk
.byte:
        ld a,(hl)
        call ROM_PUTC
        inc hl
        djnz .byte
        call interrupted
        jr nc,.next
        ret
.end:
        call newline
        or a
        ret

; Carry and E_BREAK when Ctrl-C is waiting. Other input is discarded.
interrupted:
        call key
        ret z
        call ROM_GETC
        cp 3
        jr z,.break
        or a
        ret
.break:
        ld a,E_BREAK
        scf
        ret

cmd_del:
        jp file_delete

; HL = arguments: returns HL = first, DE = second.
two_names:
        push hl
.skip:
        ld a,(hl)
        or a
        jr z,.end
        cp ' '
        jr z,.end
        inc hl
        jr .skip
.end:
        call skip_spaces
        ex de,hl
        pop hl
        ret

cmd_ren:
        call two_names
        jp file_rename

cmd_copy:
        call two_names
        push de
        call file_open
        pop hl
        ret c
        call file_create
        ret c
.next:
        ld hl,chunk
        ld bc,128
        call file_read
        ret c                   ; the shell discards the unfinished copy
        ld a,b
        or c
        jp z,file_close
        ld hl,chunk
        call file_write
        ret c
        jr .next

; Read every file; the reader compares each content with its checksum.
cmd_check:
        call need_volume
        ret c
        ld ix,directory+HEAD
        ld b,SLOTS
        ld c,0                  ; damaged files
.entry:
        push bc
        ld a,(ix+ENTRY.used)
        or a
        jr z,.next
        call open_entry
.read:
        ld hl,chunk
        ld bc,128
        call file_read
        jr c,.damaged
        ld a,b
        or c
        jr nz,.read
        jr .next
.damaged:
        push af
        call print_name
        pop af
        call report
        pop bc
        inc c
        push bc
.next:
        pop bc
        ld de,ENTRY
        add ix,de
        djnz .entry
        ld l,c
        ld h,0
        call putdec
        ld hl,damaged_text
        call puts
        or a
        ret
damaged_text: db " damaged files",13,10,0

cmd_format:
        call disk_identify
        ret c
        ld hl,(v+VARS.capacity)
        ld de,DATA_FIRST+1
        or a
        sbc hl,de
        ld a,E_SIZE
        ret c
        ld hl,format_text
        call puts
        ld hl,line
        ld b,4
        call getline
        ret c
        ld hl,line
        ld de,yes_text
        ld b,4
.compare:
        ld a,(de)
        cp (hl)
        jr nz,.kept
        inc hl
        inc de
        djnz .compare
        ld hl,directory
        ld de,directory+1
        ld bc,2047
        ld (hl),0
        ldir
        ld hl,volume_magic
        ld de,directory
        ld bc,4
        ldir
        ld hl,(v+VARS.capacity)
        ld (directory+HEAD.total),hl
        call commit             ; generation 1, then 2: both banks are replaced
        ret c
        call commit
        ret c
        jp mount
.kept:
        ld hl,kept_text
        call puts
        or a
        ret
format_text: db "All files will be lost. Type YES to continue: ",0
yes_text:    db "YES",0
kept_text:   db "Nothing changed.",13,10,0
