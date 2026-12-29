; MiniFS 1. The format is described in docs/FILESYSTEM.md.
BANK_FIRST  equ 32              ; two directory banks of four sectors
DATA_FIRST  equ 40
SLOTS       equ 63

        struct HEAD             ; first 32 bytes of the directory
magic       ds 4
generation  dd 0
total       dw 0                ; sectors in the volume, counted from LBA 0
crc         dw 0                ; CRC-16 of the 2 KiB with this field zero
unused      ds 20
        ends
        struct ENTRY
name        ds 12
used        db 0
unused      db 0
first       dw 0
sectors     dw 0
tail        dw 0                ; bytes used in the last sector, 0 when empty
crc         dw 0                ; CRC-16 of the content
spare       ds 10
        ends
        assert HEAD == 32 && ENTRY == 32

; Update CRC-16/CCITT in HL with BC bytes at DE (BC > 0). Advances DE.
crc_block:
        ld a,(de)
        inc de
        push bc
        xor h
        ld b,a
        rrca
        rrca
        rrca
        rrca
        and $0f
        xor b
        ld b,a                  ; x = byte ^ high, folded by four bits
        rrca
        rrca
        rrca
        ld c,a                  ; x rotated right by three
        ld a,b
        rlca
        rlca
        rlca
        rlca
        and $f0
        xor l
        ld h,a
        ld a,c
        and $1f
        xor h
        ld h,a
        ld a,c
        and $e0
        xor b
        ld l,a
        pop bc
        dec bc
        ld a,b
        or c
        jr nz,crc_block
        ret

; ---- directory -------------------------------------------------------------

remount:
        xor a
        ld (v+VARS.r_open),a
        ld (v+VARS.w_open),a
        push de
        call mount
        pop de
        ret

; Load the newest valid directory. Carry and E_NOFS/E_IO if there is none.
mount:
        call .load
        jr c,.failed
        xor a
.failed:
        ld (v+VARS.volume),a
        ret
.load:
        call disk_identify
        ret c
        ld a,BANK_FIRST
        call load_bank
        ld b,0                  ; B = 0: bank A unusable
        jr c,.second
        ld hl,directory+HEAD.generation
        ld de,v+VARS.gen
        ld bc,4
        ldir
        ld b,1
.second:
        push bc
        push af
        ld a,BANK_FIRST+4
        call load_bank
        jr c,.only_first
        pop af
        pop bc
        djnz .mounted           ; B was 0: bank B is the only one
        ld hl,directory+HEAD.generation+3
        ld de,v+VARS.gen+3
        ld b,4
.compare:
        ld a,(de)
        cp (hl)
        jr c,.mounted           ; bank B is newer
        jr nz,.first
        dec hl
        dec de
        djnz .compare
.first:
        ld a,BANK_FIRST
        call load_bank
        ret c
.mounted:
        or a
        ret
.only_first:
        ld c,a                  ; error of bank B
        pop af
        ld e,a                  ; error of bank A
        pop af
        dec a                   ; A was saved from B
        jr z,.first
        ld a,e                  ; report an I/O error rather than "no volume"
        cp E_IO
        scf
        ret z
        ld a,c
        scf
        ret

; A = first sector of the bank.
load_bank:
        ld l,a
        ld h,0
        ld de,directory
        ld b,4
.sector:
        push bc
        push hl
        push de
        call disk_read
        pop de
        pop hl
        pop bc
        ret c
        inc hl
        inc d
        inc d
        djnz .sector
        ld hl,directory
        ld de,volume_magic
        ld b,4
.magic:
        ld a,(de)
        cp (hl)
        jr nz,.invalid
        inc hl
        inc de
        djnz .magic
        ld hl,(directory+HEAD.crc)
        push hl
        call directory_crc
        pop de
        ld (directory+HEAD.crc),de
        or a
        sbc hl,de
        jr nz,.invalid
        ld hl,(directory+HEAD.total)
        ld de,DATA_FIRST+1
        or a
        sbc hl,de
        jr c,.invalid
        ld hl,(v+VARS.capacity) ; a volume larger than the card is not ours
        ld de,(directory+HEAD.total)
        or a
        sbc hl,de
        ret nc
.invalid:
        ld a,E_NOFS
        scf
        ret
volume_magic: db "MFS1"

; Leaves the CRC field at zero and returns the checksum in HL.
directory_crc:
        ld hl,0
        ld (directory+HEAD.crc),hl
        dec hl
        ld de,directory
        ld bc,2048
        jp crc_block

; Write the directory as the next generation, in the bank not in use.
; Until its last sector is valid the previous generation stays current.
commit:
        ld hl,directory+HEAD.generation
        ld b,4
.increment:
        inc (hl)
        jr nz,.numbered
        inc hl
        djnz .increment
.numbered:
        call directory_crc
        ld (directory+HEAD.crc),hl
        ld a,(directory+HEAD.generation)
        and 1
        rlca
        rlca
        add a,BANK_FIRST
        ld l,a
        ld h,0
        ld de,directory
        ld b,4
.sector:
        push bc
        push hl
        push de
        call disk_write
        pop de
        pop hl
        pop bc
        jr c,.failed
        inc hl
        inc d
        inc d
        djnz .sector
        call disk_flush
        ret nc
.failed:                        ; return to what the card really holds
        call mount
        ld a,E_IO
        scf
        ret

need_volume:
        ld a,(v+VARS.volume)
        or a
        ret z
        scf
        ret

; HL = text, DE = 12-byte destination. Accepts letters, digits, - _ and dots
; (not first). Stops at a space or zero; HL then points there.
parse_name:
        ld b,12
        ld a,(hl)
        cp '.'
        jr z,.bad
.next:
        ld a,(hl)
        or a
        jr z,.pad
        cp ' '
        jr z,.pad
        call upper
        cp '-'
        jr z,.good
        cp '.'
        jr z,.good
        cp '_'
        jr z,.good
        cp '0'
        jr c,.bad
        cp '9'+1
        jr c,.good
        cp 'A'
        jr c,.bad
        cp 'Z'+1
        jr nc,.bad
.good:
        inc b
        dec b
        jr z,.bad               ; a thirteenth character
        ld (de),a
        inc de
        inc hl
        dec b
        jr .next
.pad:
        ld a,b
        cp 12
        jr z,.bad
        or a
        ret z
        xor a
.zero:
        ld (de),a
        inc de
        djnz .zero
        ret
.bad:
        ld a,E_NAME
        scf
        ret

; DE = 12-byte name. Returns IX = entry, or carry and E_NOTFOUND.
find:
        ld ix,directory+HEAD
        ld b,SLOTS
.entry:
        push bc
        ld a,(ix+ENTRY.used)
        or a
        jr z,.next
        push ix
        pop hl
        push de
        ld b,12
.compare:
        ld a,(de)
        cp (hl)
        jr nz,.differs
        inc hl
        inc de
        djnz .compare
        pop de
        pop bc
        or a
        ret
.differs:
        pop de
.next:
        ld bc,ENTRY
        add ix,bc
        pop bc
        djnz .entry
        ld a,E_NOTFOUND
        scf
        ret

; IX = first free slot, or carry and E_DIRFULL.
find_free:
        ld ix,directory+HEAD
        ld b,SLOTS
        ld de,ENTRY
.entry:
        ld a,(ix+ENTRY.used)
        or a
        ret z
        add ix,de
        djnz .entry
        ld a,E_DIRFULL
        scf
        ret

; Find the largest free run. HL = sectors, best_at = first sector.
; The file being read counts as used even after it has been replaced.
largest_free:
        push ix
        ld iy,region_list
        ld c,0
        ld ix,directory+HEAD
        ld b,SLOTS
.collect:
        ld a,(ix+ENTRY.used)
        or a
        jr z,.skip
        ld e,(ix+ENTRY.first)
        ld d,(ix+ENTRY.first+1)
        ld l,(ix+ENTRY.sectors)
        ld h,(ix+ENTRY.sectors+1)
        add hl,de
        call .add
.skip:
        ld de,ENTRY
        add ix,de
        djnz .collect
        ld a,(v+VARS.r_open)
        or a
        jr z,.collected
        ld de,(v+VARS.r_first)
        ld hl,(v+VARS.r_end)
        call .add
.collected:
        ld a,c
        ld (v+VARS.regions),a
        ld hl,0
        ld (v+VARS.best),hl
        ld de,DATA_FIRST
        call .gap
        ld a,(v+VARS.regions)
        or a
        jr z,.done
        ld b,a
        ld ix,region_list
.candidates:
        ld e,(ix+2)
        ld d,(ix+3)
        push bc
        call .gap
        pop bc
        ld de,4
        add ix,de
        djnz .candidates
.done:
        pop ix
        ld hl,(v+VARS.best)
        or a
        ret

.add:                           ; DE = first, HL = end; empty files take no space
        or a
        sbc hl,de
        ret z
        add hl,de
        ld (iy+0),e
        ld (iy+1),d
        ld (iy+2),l
        ld (iy+3),h
        push de
        ld de,4
        add iy,de
        pop de
        inc c
        ret

.gap:                           ; DE = candidate first sector
        ld bc,(directory+HEAD.total)
        ld iy,region_list
        ld a,(v+VARS.regions)
        or a
        jr z,.measure
.region:
        push af
        ld l,(iy+2)             ; regions that end at or before DE do not matter
        ld h,(iy+3)
        or a
        sbc hl,de
        jr c,.next
        jr z,.next
        ld l,(iy+0)
        ld h,(iy+1)
        or a
        sbc hl,de
        jr z,.inside
        jr c,.inside
        add hl,de               ; a later region limits the run
        or a
        sbc hl,bc
        jr nc,.next
        add hl,bc
        ld b,h
        ld c,l
.next:
        push de
        ld de,4
        add iy,de
        pop de
        pop af
        dec a
        jr nz,.region
.measure:
        ld h,b
        ld l,c
        or a
        sbc hl,de
        ret c
        push de
        ld de,(v+VARS.best)
        or a
        sbc hl,de
        jr c,.smaller
        jr z,.smaller
        add hl,de
        ld (v+VARS.best),hl
        pop de
        ld (v+VARS.best_at),de
        ret
.smaller:
        pop de
        ret
.inside:
        pop af
        ret

; ---- reading ---------------------------------------------------------------

file_open:
        push ix
        call .open
        pop ix
        ret
.open:
        call need_volume
        ret c
        xor a                   ; one reader: opening replaces the previous one
        ld (v+VARS.r_open),a
        ld de,v+VARS.name
        call parse_name
        ret c
        ld de,v+VARS.name
        call find
        ret c
; IX = entry to read.
open_entry:
        ld l,(ix+ENTRY.first)
        ld h,(ix+ENTRY.first+1)
        ld (v+VARS.r_first),hl
        ld (v+VARS.r_next),hl
        ld e,(ix+ENTRY.sectors)
        ld d,(ix+ENTRY.sectors+1)
        ld (v+VARS.r_sectors),de
        add hl,de
        ld (v+VARS.r_end),hl
        ld l,(ix+ENTRY.tail)
        ld h,(ix+ENTRY.tail+1)
        ld (v+VARS.r_tail),hl
        ld l,(ix+ENTRY.crc)
        ld h,(ix+ENTRY.crc+1)
        ld (v+VARS.r_want),hl
        ld hl,$ffff
        ld (v+VARS.r_crc),hl
        inc hl
        ld (v+VARS.r_avail),hl
        ld a,1
        ld (v+VARS.r_open),a
        or a
        ret
bad_state:
        ld a,E_STATE
        scf
        ret

; HL = buffer, BC = size. Returns BC = bytes stored; 0 ends and closes the file.
; The final sector is delivered only after the content matched its checksum.
file_read:
        ld a,(v+VARS.r_open)
        or a
        jr z,bad_state
        ld a,b
        or c
        ret z
        push hl                 ; start of the buffer, to count at the end
        ex de,hl                ; DE = destination
.more:
        ld a,b
        or c
        jr z,.done
        ld hl,(v+VARS.r_avail)
        ld a,h
        or l
        jr nz,.copy
        ld hl,(v+VARS.r_sectors)
        ld a,h
        or l
        jr z,.done
        push bc
        push de
        call read_sector
        pop de
        pop bc
        jr nc,.more
        pop hl
        push af
        xor a
        ld (v+VARS.r_open),a
        pop af
        ld bc,0
        ret
.copy:                          ; HL = available, BC = wanted
        push bc
        or a
        sbc hl,bc
        add hl,bc
        jr nc,.limited
        ld b,h
        ld c,l
.limited:                       ; BC = bytes to move now
        push bc
        ld hl,(v+VARS.r_ptr)
        ldir
        ld (v+VARS.r_ptr),hl
        pop bc
        ld hl,(v+VARS.r_avail)
        or a
        sbc hl,bc
        ld (v+VARS.r_avail),hl
        pop hl
        or a
        sbc hl,bc
        ld b,h
        ld c,l
        jr .more
.done:
        pop hl
        ex de,hl
        or a
        sbc hl,de
        ld b,h
        ld c,l
        ld a,b
        or c
        ret nz
        ld (v+VARS.r_open),a    ; end of file
        ret

read_sector:
        ld hl,(v+VARS.r_next)
        push hl
        inc hl
        ld (v+VARS.r_next),hl
        pop hl
        ld de,rbuf
        call disk_read
        ret c
        ld bc,512
        ld hl,(v+VARS.r_sectors)
        dec hl
        ld (v+VARS.r_sectors),hl
        ld a,h
        or l
        push af
        jr nz,.full
        ld bc,(v+VARS.r_tail)
.full:
        ld (v+VARS.r_avail),bc
        ld de,rbuf
        ld (v+VARS.r_ptr),de
        ld hl,(v+VARS.r_crc)
        call crc_block
        ld (v+VARS.r_crc),hl
        pop af
        ret nz
        ld de,(v+VARS.r_want)
        or a
        sbc hl,de
        ret z
        ld a,E_CRC
        scf
        ret

; ---- writing ---------------------------------------------------------------

file_create:
        push ix
        push iy
        call .create
        pop iy
        pop ix
        ret
.create:
        call need_volume
        ret c
        ld a,(v+VARS.w_open)
        or a
        jp nz,bad_state
        ld de,v+VARS.w_name
        call parse_name
        ret c
        ld de,v+VARS.w_name
        call find
        call c,find_free
        ret c
        call largest_free
        ld de,(v+VARS.best_at)
        ld a,h
        or l
        jr nz,.space
        ld de,DATA_FIRST        ; an empty file can still be created
.space:
        ld (v+VARS.w_first),de
        ld (v+VARS.w_next),de
        add hl,de
        ld (v+VARS.w_end),hl
        ld hl,0
        ld (v+VARS.w_pos),hl
        dec hl
        ld (v+VARS.w_crc),hl
        ld a,1
        ld (v+VARS.w_open),a
        or a
        ret

; HL = data, BC = size.
file_write:
        ld a,(v+VARS.w_open)
        or a
        jp z,bad_state
.more:
        ld a,b
        or c
        ret z
        ld (v+VARS.w_source),hl
        ld hl,512               ; room left in the sector buffer
        ld de,(v+VARS.w_pos)
        or a
        sbc hl,de
        or a
        sbc hl,bc
        add hl,bc
        jr c,.part
        ld h,b
        ld l,c
.part:                          ; HL = bytes to move now
        push bc
        push hl
        ld b,h
        ld c,l
        ld hl,wbuf
        add hl,de
        ex de,hl
        ld hl,(v+VARS.w_source)
        ldir
        ld (v+VARS.w_source),hl
        pop de
        pop hl
        or a
        sbc hl,de
        ld b,h
        ld c,l                  ; BC = bytes still to write
        ld hl,(v+VARS.w_pos)
        add hl,de
        ld (v+VARS.w_pos),hl
        ld de,512
        or a
        sbc hl,de
        jr nz,.buffered
        push bc
        ld b,d
        ld c,e
        call write_sector
        pop bc
        ret c
.buffered:
        ld hl,(v+VARS.w_source)
        jr .more

; Write wbuf, whose first BC bytes are content. Closes the file on failure.
write_sector:
        push ix
        call .write
        pop ix
        ret nc
        push af
        xor a
        ld (v+VARS.w_open),a
        pop af
        ret
.write:
        ld hl,(v+VARS.w_next)
        ld de,(v+VARS.w_end)
        or a
        sbc hl,de
        ld a,E_FULL
        ccf
        ret c
        ld hl,(v+VARS.w_crc)
        ld de,wbuf
        call crc_block
        ld (v+VARS.w_crc),hl
        ld hl,(v+VARS.w_next)
        ld de,wbuf
        call disk_write
        ret c
        ld hl,(v+VARS.w_next)
        inc hl
        ld (v+VARS.w_next),hl
        ld hl,0
        ld (v+VARS.w_pos),hl
        or a
        ret

file_abort:
        ld a,(v+VARS.w_open)
        or a
        jp z,bad_state
        xor a
        ld (v+VARS.w_open),a
        ret

; The new version becomes visible with the directory commit, or not at all.
file_close:
        push ix
        call .close
        pop ix
        ret
.close:
        ld a,(v+VARS.w_open)
        or a
        jp z,bad_state
        ld bc,(v+VARS.w_pos)
        ld a,b
        or c
        jr z,.whole
        ld hl,wbuf              ; clear the unused end of the last sector
        add hl,bc
        push bc
.clear:
        ld a,h
        cp high (wbuf+512)
        jr z,.cleared
        ld (hl),0
        inc hl
        jr .clear
.cleared:
        call write_sector
        pop bc
        ret c
        jr .tail
.whole:
        ld hl,(v+VARS.w_next)
        ld de,(v+VARS.w_first)
        or a
        sbc hl,de
        jr z,.tail              ; empty file: tail 0
        ld bc,512
.tail:
        xor a
        ld (v+VARS.w_open),a
        push bc
        call disk_flush         ; content first, then the directory naming it
        jr c,.lost
        ld de,v+VARS.w_name
        call find
        call c,find_free
        jr c,.lost
        push ix
        pop de
        ld hl,v+VARS.w_name
        ld bc,12
        ldir
        ld (ix+ENTRY.used),1
        ld de,(v+VARS.w_first)
        ld (ix+ENTRY.first),e
        ld (ix+ENTRY.first+1),d
        ld hl,(v+VARS.w_next)
        or a
        sbc hl,de
        ld (ix+ENTRY.sectors),l
        ld (ix+ENTRY.sectors+1),h
        pop bc
        ld (ix+ENTRY.tail),c
        ld (ix+ENTRY.tail+1),b
        ld hl,(v+VARS.w_crc)
        ld (ix+ENTRY.crc),l
        ld (ix+ENTRY.crc+1),h
        jp commit
.lost:
        pop bc
        ret

; ---- other services --------------------------------------------------------

file_delete:
        push ix
        call .delete
        pop ix
        ret
.delete:
        call need_volume
        ret c
        ld de,v+VARS.name
        call parse_name
        ret c
        ld de,v+VARS.name
        call find
        ret c
        ld (ix+ENTRY.used),0
        jp commit

file_rename:
        push ix
        call .rename
        pop ix
        ret
.rename:
        call need_volume
        ret c
        push de
        ld de,v+VARS.name
        call parse_name
        pop hl
        ret c
        ld de,v+VARS.name2
        call parse_name
        ret c
        ld de,v+VARS.name2
        call find
        ld a,E_EXISTS
        ccf
        ret c
        ld de,v+VARS.name
        call find
        ret c
        push ix
        pop de
        ld hl,v+VARS.name2
        ld bc,12
        ldir
        jp commit

; Unused slots give a zero "used" byte. Indexes past the end give E_NOTFOUND.
file_entry:
        ld b,a
        call need_volume
        ret c
        ld a,b
        cp SLOTS
        ld a,E_NOTFOUND
        ccf
        ret c
        ex de,hl
        ld l,b
        inc l
        ld h,0
        dup 5
        add hl,hl
        edup
        ld bc,directory
        add hl,bc
        ld bc,ENTRY
        ldir
        or a
        ret

file_stat:
        push ix
        call .stat
        pop ix
        ret
.stat:
        call need_volume
        ret c
        ld de,v+VARS.name
        call parse_name
        ret c
        ld de,v+VARS.name
        call find
        ret c
; IX = entry. DEHL = (sectors - 1) * 512 + tail.
entry_length:
        ld l,(ix+ENTRY.sectors)
        ld h,(ix+ENTRY.sectors+1)
        ld a,h
        or l
        ld d,a
        ld e,a
        ret z
        dec hl
        add hl,hl
        ld a,0
        adc a,a
        ld d,a                  ; bits 24 and up
        ld e,h
        ld h,l
        ld l,0
        ld c,(ix+ENTRY.tail)
        ld b,(ix+ENTRY.tail+1)
        add hl,bc
        jr nc,.end
        inc de
.end:
        or a
        ret
