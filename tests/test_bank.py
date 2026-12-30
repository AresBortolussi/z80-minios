"""Exercise the banked-RAM services (OS_BANKS/OS_BPUT/OS_BGET) in emulation."""

import sys
import pathlib
import unittest

HERE = pathlib.Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
sys.path.insert(0, str(HERE.parent / 'tools'))

from test_minios import Machine, blank, program  # noqa: E402

ROUNDTRIP = program('''
        call OS_BANKS
        ld l,a
        ld h,0
        call OS_PUTDEC
        ld a,13
        call OS_PUTC
        ld a,10
        call OS_PUTC
        ; fill 64 bytes with 0,1,2,...
        ld hl,buf
        ld b,64
        ld c,0
fill:   ld (hl),c
        inc hl
        inc c
        djnz fill
        ; store into bank 3 at offset 0100h
        ld a,3
        ld hl,buf
        ld de,$100
        ld bc,64
        call OS_BPUT
        ; wipe the buffer
        ld hl,buf
        ld b,64
        xor a
wipe:   ld (hl),a
        inc hl
        djnz wipe
        ; read it back from the bank
        ld a,3
        ld hl,buf
        ld de,$100
        ld bc,64
        call OS_BGET
        ; verify buf[i] == i
        ld hl,buf
        ld b,64
        ld c,0
chk:    ld a,(hl)
        cp c
        jr nz,bad
        inc hl
        inc c
        djnz chk
        ld hl,okmsg
        jp OS_PUTS
bad:    ld hl,badmsg
        jp OS_PUTS
okmsg:  db "OK",13,10,0
badmsg: db "BAD",13,10,0
buf:    ds 64
''')

RANGE = program('''
        ld a,0
        ld hl,buf
        ld de,$7ff0
        ld bc,64            ; 7ff0h + 64 = 8030h, past the 32 KiB window
        call OS_BPUT
        jr c,refused
        ld hl,allowed
        jp OS_PUTS
refused:
        ld l,a
        ld h,0
        call OS_PUTDEC      ; expect E_SIZE (10)
        ld a,13
        call OS_PUTC
        ld a,10
        call OS_PUTC
        ret
allowed: db "ALLOWED",13,10,0
buf:     ds 2
''')


class Banking(unittest.TestCase):
    def test_count_and_roundtrip(self):
        m = Machine(blank(files={'ROUND.COM': ROUNDTRIP}))
        out = m.run('ROUND')
        self.assertEqual(out, '16\r\nOK\r\n')

    def test_empty_copy_does_nothing(self):
        code = program('''
        ld a,1
        ld hl,buf
        ld de,0
        ld bc,0
        call OS_BPUT
        jr c,bad
        ld a,1
        ld hl,buf
        ld de,0
        ld bc,0
        call OS_BGET
        jr c,bad
        ld hl,good
        jp OS_PUTS
bad:    ret
good:   db "OK",13,10,0
buf:    ds 2
''')
        self.assertEqual(Machine(blank(files={'EMPTY.COM': code})).run('EMPTY'), 'OK\r\n')

    def test_offset_length_is_checked(self):
        m = Machine(blank(files={'RANGE.COM': RANGE}))
        out = m.run('RANGE')
        self.assertEqual(out, '10\r\n')      # E_SIZE, the copy was refused


if __name__ == '__main__':
    unittest.main()
