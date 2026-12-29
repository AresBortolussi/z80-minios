; ATA PIO, 8-bit data, one sector per command. The ROM has already selected
; device 0 and enabled 8-bit transfers. Every wait has a limit.
ATA_DATA    equ $10
ATA_COUNT   equ $12
ATA_LBA0    equ $13
ATA_LBA1    equ $14
ATA_LBA2    equ $15
ATA_DEVICE  equ $16
ATA_STATUS  equ $17

; HL = sector, DE = destination.
disk_read:
        push de
        ld a,$20
        call ata_command
        call nc,ata_drq
        pop hl
        jr c,disk_error
        ld bc,ATA_DATA
        inir
        inir
        call ata_finish
        ret nc
disk_error:
        ld a,E_IO
        scf
        ret

; HL = sector, DE = source. Writes, then reads the sector back and compares.
disk_write:
        push hl
        push de
        ld a,$30
        call ata_command
        call nc,ata_drq
        pop hl
        pop de
        jr c,disk_error
        push hl
        push de
        ld bc,ATA_DATA
        otir
        otir
        call ata_finish
        pop hl
        jr c,.fail
        ld a,$20
        call ata_command
        call nc,ata_drq
        jr c,.fail
        pop hl
        ld bc,512
        ld e,0                  ; collects differing bits
.compare:
        in a,(ATA_DATA)
        xor (hl)
        or e
        ld e,a
        inc hl
        dec bc
        ld a,b
        or c
        jr nz,.compare
        push de
        call ata_finish
        pop de
        jr c,disk_error
        ld a,e
        or a
        ret z
        jr disk_error
.fail:
        pop hl
        jr disk_error

; Ask the card to commit its cache, when it says it has the command.
disk_flush:
        ld a,(v+VARS.flush)
        or a
        ret z
        ld hl,0
        ld a,$e7
        call ata_command
        jr c,disk_error
        ld b,8                  ; a flush may take several seconds
.wait:
        push bc
        call ata_finish
        pop bc
        ret nc
        in a,(ATA_STATUS)
        bit 7,a
        jr z,disk_error
        djnz .wait
        jr disk_error

; Learn the capacity and whether FLUSH CACHE exists.
disk_identify:
        ld a,(v+VARS.ident)
        or a
        ret nz
        ld hl,0
        ld a,$ec
        call ata_command
        call nc,ata_drq
        jp c,disk_error
        ld hl,rbuf
        ld bc,ATA_DATA
        inir
        inir
        call ata_finish
        jp c,disk_error
        ld hl,(rbuf+122)        ; words 60-61: LBA sectors
        ld a,h
        or l
        ld hl,$ffff
        jr nz,.large
        ld hl,(rbuf+120)
.large:
        ld (v+VARS.capacity),hl
        ld a,(rbuf+167)         ; word 83: bits 15-14 = 01, bit 12 = FLUSH CACHE
        and $d0
        sub $50
        jr z,.supported
        ld a,$ff
.supported:
        inc a
        ld (v+VARS.flush),a
        ld a,1
        ld (v+VARS.ident),a
        or a
        ret

; A = command, HL = sector. The task file is written only when the card is idle.
ata_command:
        push af
        push hl
        call ata_ready
        pop hl
        jr c,.fail
        ld a,1
        out (ATA_COUNT),a
        ld a,l
        out (ATA_LBA0),a
        ld a,h
        out (ATA_LBA1),a
        xor a
        out (ATA_LBA2),a
        ld a,$e0
        out (ATA_DEVICE),a
        pop af
        out (ATA_STATUS),a
        jr ata_settle
.fail:
        pop af
        scf
        ret

ata_settle:                     ; status is valid 400 ns after a command
        in a,(ATA_STATUS)
        in a,(ATA_STATUS)
        in a,(ATA_STATUS)
        in a,(ATA_STATUS)
        or a
        ret

; Wait for BSY=0, DRDY=1, DRQ=0. FFh is an empty bus.
ata_ready:
        ld de,0
.poll:
        in a,(ATA_STATUS)
        cp $ff
        scf
        ret z
        and $c8
        cp $40
        ret z
        dec de
        ld a,d
        or e
        jr nz,.poll
        scf
        ret

; Wait for a data request.
ata_drq:
        ld de,0
.poll:
        in a,(ATA_STATUS)
        cp $ff
        jr z,.fail
        bit 7,a
        jr nz,.wait
        ld c,a
        and $21
        jr nz,.fail
        bit 3,c
        ret nz
.wait:
        dec de
        ld a,d
        or e
        jr nz,.poll
.fail:
        scf
        ret

; Wait for the end of a command. Carry on ERR, DF, leftover DRQ or timeout.
ata_finish:
        call ata_settle
        ld de,0
.poll:
        in a,(ATA_STATUS)
        cp $ff
        jr z,.fail
        bit 7,a
        jr z,.idle
        dec de
        ld a,d
        or e
        jr nz,.poll
.fail:
        scf
        ret
.idle:
        and $29
        ret z
        scf
        ret
