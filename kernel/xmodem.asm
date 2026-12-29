; XMODEM-CRC: 128-byte blocks, CRC-16 with initial value zero.
SOH     equ 1
EOT     equ 4
ACK     equ 6
NAK     equ 21
CAN     equ 24
FILL    equ 26
RETRIES equ 10

; A = received byte. Carry on a line error or after about two seconds.
serial_in:
        push de
        ld de,0
.poll:
        in a,(UART_LSR)
        bit 0,a
        jr nz,.ready
        dec de
        ld a,d
        or e
        jr nz,.poll
        pop de
        scf
        ret
.ready:
        pop de
        and $1e
        in a,(UART_DATA)
        ret z
        scf
        ret

; Drop input until the line is silent.
purge:
        ld de,$2000
.poll:
        in a,(UART_LSR)
        rrca
        jr nc,.silent
        in a,(UART_DATA)
        jr purge
.silent:
        dec de
        ld a,d
        or e
        jr nz,.poll
        ret

cmd_recv:
        push hl
        call two_names          ; DE = optional size
        ex de,hl
        ld a,(hl)
        or a
        ld de,0
        jr z,.no_size
        call number
        jr c,.bad_size
        ld a,1
.no_size:
        ld (v+VARS.x_exact),a
        ld (v+VARS.x_left),de
        pop hl
        call file_create
        ret c
        ld hl,recv_text
        call puts
        ld a,1
        ld (v+VARS.x_block),a
        ld a,RETRIES
        ld (v+VARS.x_tries),a
        ld b,30                 ; about a minute to start the sender
.invite:
        ld a,'C'
        call ROM_PUTC
        call serial_in
        jr nc,.first
        djnz .invite
        jp link_failed
.bad_size:
        pop hl
        ret
.first:
        cp SOH
        jr z,.kind
        cp EOT
        jr z,.kind
        cp 3
        jr z,.break
        cp CAN
        jr z,.break
        djnz .invite
        jp link_failed
.break:
        ld a,E_BREAK
        scf
        ret
.next:
        call serial_in
        jr c,.retry
.kind:
        cp EOT
        jr z,.end
        cp CAN
        jr z,.break
        cp SOH
        jr nz,.retry
        call serial_in
        jr c,.retry
        ld c,a                  ; block number
        call serial_in
        jr c,.retry
        cpl
        cp c
        jr nz,.retry
        ld hl,chunk
        ld b,128
.byte:
        call serial_in
        jr c,.retry
        ld (hl),a
        inc hl
        djnz .byte
        call serial_in
        jr c,.retry
        ld d,a
        call serial_in
        jr c,.retry
        ld e,a
        push de
        push bc
        ld hl,0
        ld de,chunk
        ld bc,128
        call crc_block
        pop bc
        pop de
        or a
        sbc hl,de
        jr nz,.retry
        ld a,(v+VARS.x_block)
        cp c
        jr z,.store
        dec a
        cp c
        jr nz,cancel            ; neither this block nor a repeat
        jr .accept
.store:
        inc a
        ld (v+VARS.x_block),a
        call store_block
        jr c,cancel_error
.accept:
        ld a,RETRIES
        ld (v+VARS.x_tries),a
        ld a,ACK
        call ROM_PUTC
        jr .next
.retry:
        call purge
        ld hl,v+VARS.x_tries
        dec (hl)
        jr z,cancel
        ld a,NAK
        call ROM_PUTC
        jr .next
.end:
        ld a,(v+VARS.x_exact)   ; a promised size must have arrived in full
        or a
        jr z,.complete
        ld hl,(v+VARS.x_left)
        ld a,h
        or l
        jr nz,cancel
.complete:
        call file_close         ; acknowledge only what is safely on the card
        jr c,cancel_error
        ld a,ACK
        call ROM_PUTC
        call purge
        call newline
        or a
        ret

cancel:
        ld a,E_LINK
cancel_error:
        push af
        ld b,5
.can:
        ld a,CAN
        call ROM_PUTC
        djnz .can
        call purge
        call newline
        pop af
        scf
        ret
link_failed:
        call newline
        ld a,E_LINK
        scf
        ret
recv_text: db "Ready to receive",13,10,0

; Write the block, cut to the announced size when there is one.
store_block:
        ld bc,128
        ld a,(v+VARS.x_exact)
        or a
        jr z,.write
        ld hl,(v+VARS.x_left)
        ld a,h
        or l
        jr z,.excess
        or a
        sbc hl,bc
        jr nc,.whole
        ld bc,(v+VARS.x_left)
        ld hl,0
.whole:
        ld (v+VARS.x_left),hl
.write:
        ld hl,chunk
        jp file_write
.excess:
        ld a,E_SIZE
        scf
        ret

cmd_send:
        push hl
        call file_stat
        pop bc
        ret c
        push bc
        push de
        push hl
        ld hl,send_text
        call puts
        pop hl
        pop de
        call putdec32
        call newline
        pop hl
        call file_open
        ret c
        ld a,1
        ld (v+VARS.x_block),a
        ld b,30
.wait:
        call serial_in
        jr c,.quiet
        cp 'C'
        jr z,.next
        cp 3
        jr z,.break
        cp CAN
        jr z,.break
.quiet:
        djnz .wait
        jr link_failed
.break:
        ld a,E_BREAK
        scf
        ret
.next:
        ld hl,chunk
        ld d,h
        ld e,l
        inc de
        ld (hl),FILL
        ld bc,127
        ldir
        ld hl,chunk
        ld bc,128
        call file_read
        jp c,cancel_error
        ld a,b
        or c
        jr z,.finish
        ld b,RETRIES
.again:
        push bc
        ld a,SOH
        call ROM_PUTC
        ld a,(v+VARS.x_block)
        call ROM_PUTC
        cpl
        call ROM_PUTC
        ld hl,chunk
        ld b,128
.byte:
        ld a,(hl)
        call ROM_PUTC
        inc hl
        djnz .byte
        ld hl,0
        ld de,chunk
        ld bc,128
        call crc_block
        ld a,h
        call ROM_PUTC
        ld a,l
        call ROM_PUTC
        call .answer
        pop bc
        jr z,.accepted
        jr c,.break
        djnz .again
        jp cancel
.accepted:
        ld hl,v+VARS.x_block
        inc (hl)
        jr .next
.finish:
        ld b,RETRIES
.goodbye:
        push bc
        ld a,EOT
        call ROM_PUTC
        call .answer
        pop bc
        jr z,.complete
        jr c,.break
        djnz .goodbye
        jp link_failed
.complete:
        call newline
        or a
        ret
.answer:                        ; Z on ACK, carry on CAN, neither to repeat
        ld b,5
.listen:
        call serial_in
        jr c,.silence
        cp ACK
        ret z
        cp CAN
        scf
        jr z,.cancelled
        cp NAK
        jr z,.repeat
        jr .listen
.silence:
        djnz .listen
.repeat:
        or 1
        ret
.cancelled:
        or 1
        scf
        ret
send_text: db "Size ",0
