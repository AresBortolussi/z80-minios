"""Run the real ROM and kernel in the emulator and compare the card with minifs.py."""

import random
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / 'tools'))

import xmodem
from disk_image import build_image
from emulator import Board, CompactFlash, PROMPT
from minifs import SLOTS, Volume

BUILD = ROOT / 'build'
ROM = (BUILD / 'boot.rom').read_bytes()
KERNEL = (BUILD / 'kernel.bin').read_bytes()
OS = b'os> '


class PowerLoss(Exception):
    pass


class Card(CompactFlash):
    """A card that can fail or lose power at a chosen write."""

    def __init__(self, image, cut_at=None, torn=512, flush=True, bad_write=None, reject_write=None):
        super().__init__(image)
        self.cut_at, self.torn, self.flush = cut_at, torn, flush
        self.bad_write, self.reject_write = bad_write, reject_write

    def identity(self):
        words = super().identity()
        if not self.flush:
            words[166:168] = b'\0\0'
        return words

    def write(self, register, value):
        if register == 7 and value == 0xe7:
            assert self.flush, 'FLUSH CACHE sent to a card that lacks it'
        super().write(register, value)

    def store(self, lba, sector):
        number = self.writes
        if number == self.cut_at:
            old = bytes(self.image[lba * 512:(lba + 1) * 512])
            super().store(lba, sector[:self.torn] + old[self.torn:])
            raise PowerLoss
        if number == self.bad_write:
            sector = bytes((sector[0] ^ 1,)) + sector[1:]
        super().store(lba, sector)

    def read(self, register):
        if register == 7 and self.reject_write is not None and self.writes > self.reject_write:
            self.status |= 0x01
        return super().read(register)


class CachingCard(Card):
    """Writes stay in a volatile cache until a flush; a power loss keeps any subset."""

    def __init__(self, image, cut_at, seed):
        super().__init__(image, cut_at=cut_at)
        self.durable, self.pending, self.random = bytearray(image), {}, random.Random(seed)

    def store(self, lba, sector):
        self.pending[lba] = sector
        try:
            super().store(lba, sector)
        except PowerLoss:
            for number, data in self.pending.items():
                if self.random.random() < 0.5:
                    self.durable[number * 512:(number + 1) * 512] = data
            raise

    def write(self, register, value):
        if register == 7 and value == 0xe7:
            for number, data in self.pending.items():
                self.durable[number * 512:(number + 1) * 512] = data
            self.pending = {}
        super().write(register, value)


def blank(sectors=2048, files=None):
    image = bytearray(build_image(KERNEL).ljust(sectors * 512, b'\0'))
    volume = Volume.format(image)
    for name, data in (files or {}).items():
        volume.write(name, data)
    return image


def program(source):
    with tempfile.TemporaryDirectory() as folder:
        path = Path(folder) / 'program.asm'
        path.write_text(f' include "{ROOT / "include/minios.inc"}"\n org APP_BASE\n' + source)
        target = Path(folder) / 'program.com'
        subprocess.run([SJASMPLUS, '--nologo', '--msg=err', f'--raw={target}', path], check=True)
        return target.read_bytes()


def _assembler():
    import os
    import shutil
    return os.environ.get('SJASMPLUS') or shutil.which('sjasmplus')


SJASMPLUS = _assembler()


class Machine:
    def __init__(self, image=None, card=None):
        self.card = card or Card(blank() if image is None else image)
        self.board = Board(ROM, disk=self.card)
        self.error = None
        self.board.cpu.set_output_callback(self._output)
        self.board.until(self._at_prompt, 2000)

    def _output(self, port, value):
        # Exceptions do not cross the C++ core: remember the power loss here.
        if self.error:
            return
        try:
            self.board.write_port(port, value)
        except (PowerLoss, AssertionError) as error:
            self.error = error

    def _at_prompt(self):
        return self.error or self.board.tx.endswith(OS)

    def type(self, text, until=OS, frames=6000):
        start = len(self.board.tx)
        self.board.rx.extend(text.encode())
        self.board.until(lambda: self.error or (not self.board.rx and self.board.tx[start:].endswith(until)), frames)
        if self.error:
            raise self.error
        return bytes(self.board.tx[start:])

    def run(self, line, **options):
        """Send one command; return its output without echo and prompt."""
        output = self.type(line + '\r', **options)
        echo = line.encode() + b'\r\n'
        assert output.startswith(echo), output
        return output[len(echo):-len(OS)].decode('latin-1')

    @property
    def volume(self):
        return Volume(self.card.image)

    def link(self):
        """Byte functions for the host side of an XMODEM transfer."""
        state = {'at': len(self.board.tx)}

        def read(timeout):
            frames = int(timeout * 1843200 / 69888) + 1
            try:
                self.board.until(lambda: self.error or len(self.board.tx) > state['at'], frames)
            except TimeoutError:
                return b''
            state['at'] += 1
            return bytes(self.board.tx[state['at'] - 1:state['at']])

        return read, lambda data: self.board.rx.extend(data)


class Shell(unittest.TestCase):
    def test_empty_volume_and_unknown_command(self):
        machine = Machine()
        self.assertRegex(machine.run('dir'), r'^0 files, 1004 KiB')
        self.assertIn('Unknown command', machine.run('nothing'))
        self.assertIn('RECV', machine.run('help'))
        self.assertEqual(machine.run(''), '')
        self.assertIn('Unknown command', machine.run('DIRX'))
        self.assertIn('Unknown command', machine.run('DI'))

    def test_line_editing(self):
        machine = Machine(blank(files={'A.TXT': b'hello'}))
        self.assertIn(b'hello', machine.type('tyx\x08pe a.txtt\x7f\r'))
        self.assertTrue(machine.type('garbage\x03').endswith(b'\r\n' + OS))
        long = machine.type('x' * 100 + '\r')
        self.assertEqual(long.count(b'\x07'), 21)

    def test_listing_type_rename_delete(self):
        files = {'ONE.TXT': b'first', 'TWO.TXT': b'2' * 1000, 'EMPTY': b''}
        machine = Machine(blank(files=files))
        listing = machine.run('DIR')
        sizes = dict(re.findall(r'^(\S+) +(\d+)\r$', listing, re.M))
        self.assertEqual(sizes, {'ONE.TXT': '5', 'TWO.TXT': '1000', 'EMPTY': '0'})
        self.assertEqual(machine.run('TYPE one.txt'), 'first\r\n')
        self.assertEqual(machine.run('TYPE empty'), '\r\n')
        self.assertIn('already in use', machine.run('REN ONE.TXT TWO.TXT'))
        self.assertIn('not found', machine.run('REN NONE NEW'))
        self.assertEqual(machine.run('REN ONE.TXT NEW.TXT'), '')
        self.assertEqual(machine.run('DEL TWO.TXT'), '')
        self.assertIn('not found', machine.run('DEL TWO.TXT'))
        self.assertEqual(machine.volume.read('NEW.TXT'), b'first')
        self.assertEqual(set(machine.volume.files), {'NEW.TXT', 'EMPTY'})

    def test_invalid_names(self):
        machine = Machine()
        for name in ('', '.HIDDEN', 'ABCDEFGHIJKLM', 'A/B', 'A*'):
            self.assertIn('invalid name', machine.run(f'DEL {name}'), name)

    def test_copy_sizes_around_sector_boundaries(self):
        contents = {f'F{size}': random.Random(size).randbytes(size) for size in (0, 1, 127, 128, 511, 512, 513, 1024, 5000)}
        machine = Machine(blank(files=contents))
        for name, data in contents.items():
            self.assertEqual(machine.run(f'COPY {name} C{name}'), '')
            self.assertEqual(machine.volume.read('C' + name), data)
        self.assertEqual(machine.volume.problems(), [])
        self.assertEqual(machine.run('CHECK'), '0 damaged files\r\n')
        self.assertGreater(machine.card.flushes, 0)

    def test_copy_onto_itself(self):
        machine = Machine(blank(files={'A': b'z' * 3000}))
        self.assertEqual(machine.run('COPY A A'), '')
        self.assertEqual(machine.volume.read('A'), b'z' * 3000)

    def test_large_sizes_are_printed(self):
        machine = Machine(blank(40000, {'BIG': bytes(10_000_001)}))
        self.assertIn('10000001', machine.run('DIR'))

    def test_full_volume_and_full_directory(self):
        machine = Machine(blank(48, {'A': b'a' * 512 * 5}))
        self.assertIn('no space', machine.run('COPY A B'))
        self.assertEqual(set(machine.volume.files), {'A'})
        machine = Machine(blank(files={f'F{i}': b'x' for i in range(SLOTS)}))
        self.assertIn('directory full', machine.run('COPY F1 NEW'))
        self.assertEqual(machine.run('COPY F1 F2'), '')

    def test_format(self):
        machine = Machine(blank(files={'KEEP': b'1'}))
        machine.type('FORMAT\r', until=b'continue: ')
        self.assertIn(b'Nothing changed', machine.type('no\r'))
        self.assertIn('KEEP', machine.volume.files)
        machine.type('FORMAT\r', until=b'continue: ')
        machine.type('YES\r')
        self.assertEqual(machine.volume.files, {})
        self.assertEqual(machine.volume.total, 2048)

    def test_unformatted_card_then_format(self):
        machine = Machine(bytearray(build_image(KERNEL).ljust(512 * 512, b'\0')))
        self.assertIn(b'no volume', machine.board.tx)
        self.assertIn('no volume', machine.run('DIR'))
        machine.type('FORMAT\r', until=b'continue: ')
        machine.type('YES\r')
        self.assertRegex(machine.run('DIR'), r'^0 files')

    def test_return_to_rom_does_not_run_stale_memory(self):
        machine = Machine(blank(files={'A': b'data' * 200}))
        machine.run('COPY A B')
        machine.type('ROM\r', until=PROMPT)
        start = len(machine.board.tx)
        machine.board.rx.extend(b'G')
        machine.board.until(lambda: len(machine.board.tx) > start and machine.board.tx.endswith(PROMPT))
        self.assertEqual(machine.board.tx[start:], PROMPT)


class Integrity(unittest.TestCase):
    def test_power_loss_keeps_old_or_new_version(self):
        old, new = b'old' * 500, b'new' * 700
        base = blank(files={'DOC': old, 'SOURCE': new, 'OTHER': b'untouched'})
        complete = Machine(bytearray(base))
        complete.run('COPY SOURCE DOC')
        writes = complete.card.writes
        self.assertEqual(writes, 5 + 4)
        for cut in range(writes):
            for torn in (0, 7, 300, 512):
                with self.subTest(cut=cut, torn=torn):
                    machine = Machine(card=Card(bytearray(base), cut_at=cut, torn=torn))
                    with self.assertRaises(PowerLoss):
                        machine.run('COPY SOURCE DOC')
                    volume = Volume(machine.card.image)
                    self.assertEqual(volume.problems(), [])
                    self.assertIn(volume.read('DOC'), (old, new))
                    self.assertEqual(volume.read('OTHER'), b'untouched')
                    after = Machine(bytearray(machine.card.image))
                    self.assertEqual(after.run('CHECK'), '0 damaged files\r\n')
                    self.assertEqual(after.run('COPY SOURCE DOC'), '')
                    self.assertEqual(after.volume.read('DOC'), new)

    def test_power_loss_with_a_volatile_write_cache(self):
        old, new = b'old' * 500, b'new' * 700
        base = blank(files={'DOC': old, 'SOURCE': new})
        for cut in range(9):
            for seed in range(12):
                with self.subTest(cut=cut, seed=seed):
                    machine = Machine(card=CachingCard(bytearray(base), cut, seed))
                    with self.assertRaises(PowerLoss):
                        machine.run('COPY SOURCE DOC')
                    volume = Volume(machine.card.durable)
                    self.assertEqual(volume.problems(), [])
                    self.assertIn(volume.read('DOC'), (old, new))

    def test_write_that_does_not_read_back(self):
        for bad in range(9):
            with self.subTest(write=bad):
                machine = Machine(card=Card(blank(files={'A': b'a' * 2500}), bad_write=bad))
                self.assertIn('card', machine.run('COPY A B'))
                self.assertEqual(set(machine.volume.files), {'A'})
                self.assertEqual(machine.run('COPY A B'), '')
                self.assertEqual(machine.volume.read('B'), b'a' * 2500)

    def test_card_that_starts_failing(self):
        machine = Machine(card=Card(blank(files={'A': b'a' * 2500}), reject_write=1))
        self.assertIn('card', machine.run('COPY A B'))
        self.assertEqual(set(machine.volume.files), {'A'})

    def test_card_without_flush_command(self):
        machine = Machine(card=Card(blank(files={'A': b'a'}), flush=False))
        self.assertEqual(machine.run('COPY A B'), '')
        self.assertEqual(machine.card.flushes, 0)

    def test_damaged_content_is_reported(self):
        image = blank(files={'GOOD': b'g' * 600, 'BAD': b'b' * 600})
        image[Volume(image).files['BAD'].first * 512 + 5] ^= 4
        machine = Machine(image)
        report = machine.run('CHECK')
        self.assertRegex(report, r'BAD +Error: checksum mismatch')
        self.assertIn('1 damaged files', report)
        self.assertIn('checksum', machine.run('TYPE BAD'))

    def test_one_damaged_directory_falls_back(self):
        image = blank(files={'A': b'1'})
        volume = Volume(image)
        volume.write('B', b'2')
        bank = 32 + 4 * (volume.generation & 1)
        for sector in range(4):
            damaged = bytearray(image)
            damaged[(bank + sector) * 512 + 100] ^= 0x10
            self.assertIn('1 files', Machine(damaged).run('DIR'))
        image[33 * 512] ^= 1
        image[37 * 512] ^= 1
        self.assertIn('no volume', Machine(image).run('DIR'))

    def test_generation_carries_and_alternates(self):
        image = blank(files={'A': b'1'})
        volume = Volume(image)
        volume.generation = 0x1fffd
        volume._commit()
        volume._commit()
        machine = Machine(image)
        for expected in range(0x20000, 0x20004):
            name = ('A', 'B') if expected % 2 == 0 else ('B', 'A')
            machine.run(f'REN {name[0]} {name[1]}')
            self.assertEqual(machine.volume.generation, expected)

    def test_random_operations_match_a_model(self):
        for seed in range(6):
            with self.subTest(seed=seed):
                rng = random.Random(seed)
                model = {f'S{i}': rng.randbytes(rng.choice((0, 1, 512, rng.randrange(6000)))) for i in range(4)}
                machine = Machine(blank(160, model))
                names = [*model, 'N0', 'N1', 'N2', 'N3', 'N4']
                for _ in range(45):
                    first, second = rng.choice(names), rng.choice(names)
                    action = rng.choice(('COPY', 'COPY', 'REN', 'DEL'))
                    before = machine.volume.largest_free()[0]
                    if action == 'DEL':
                        output = machine.run(f'DEL {first}')
                        expected = 'not found' if model.pop(first, None) is None else ''
                    elif action == 'REN':
                        output = machine.run(f'REN {first} {second}')
                        if second in model:
                            expected = 'already in use'
                        elif first not in model:
                            expected = 'not found'
                        else:
                            expected, model[second] = '', model.pop(first)
                    else:
                        output = machine.run(f'COPY {first} {second}')
                        if first not in model:
                            expected = 'not found'
                        elif (len(model[first]) + 511) // 512 > before:
                            expected = 'no space'
                        else:
                            expected, model[second] = '', model[first]
                    self.assertIn(expected, output)
                    if not expected:
                        self.assertEqual(output, '')
                    volume = machine.volume
                    self.assertEqual({name: volume.read(name) for name in volume.files}, model)
                    self.assertEqual(volume.problems(), [])


class Transfers(unittest.TestCase):
    def receive(self, machine, name, data, damage=None, size=True):
        command = f'RECV {name} {len(data)}' if size else f'RECV {name}'
        machine.type(command + '\r', until=b'receive\r\nC')
        read, write = machine.link()
        state = {'count': 0}

        def noisy(content):
            state['count'] += 1
            if damage and state['count'] in damage:
                content = damage[state['count']](content)
            write(content)

        machine.board.tx.extend(b'C')  # the first C was consumed while waiting
        xmodem.send(data, read, noisy)
        machine.board.until(lambda: machine.board.tx.endswith(OS), 4000)

    def test_exact_and_padded_sizes(self):
        machine = Machine()
        for size in (0, 1, 128, 129, 4000):
            data = random.Random(size).randbytes(size)
            self.receive(machine, f'R{size}', data)
            self.assertEqual(machine.volume.read(f'R{size}'), data)
        self.receive(machine, 'PADDED', b'abc', size=False)
        self.assertEqual(machine.volume.read('PADDED'), b'abc'.ljust(128, b'\x1a'))

    def test_block_number_wraps(self):
        machine = Machine()
        data = random.Random(1).randbytes(128 * 260)
        self.receive(machine, 'LONG', data)
        self.assertEqual(machine.volume.read('LONG'), data)

    def test_damaged_short_and_repeated_blocks(self):
        flip = lambda content: content[:50] + bytes((content[50] ^ 1,)) + content[51:]
        damage = {2: flip, 4: lambda content: content[:70], 6: lambda content: content + content}
        data = random.Random(2).randbytes(1000)
        machine = Machine()
        self.receive(machine, 'NOISY', data, damage)
        self.assertEqual(machine.volume.read('NOISY'), data)

    def test_failed_transfer_keeps_the_old_file(self):
        machine = Machine(blank(files={'DOC': b'old'}))
        machine.type('RECV DOC 1000\r', until=b'receive\r\nC')
        machine.board.rx.extend(xmodem.packet(1, b'new'))
        machine.board.until(lambda: machine.board.tx.endswith(b'\x06'), 400)
        output = machine.type('', frames=8000)
        self.assertIn(b'transfer failed', output)
        self.assertEqual(machine.volume.read('DOC'), b'old')

    def test_early_end_is_refused(self):
        machine = Machine()
        machine.type('RECV DOC 1000\r', until=b'receive\r\nC')
        machine.board.rx.extend(b'\x04')
        self.assertIn(b'transfer failed', machine.type(''))
        self.assertEqual(machine.volume.files, {})

    def test_bad_size(self):
        for size in ('65536', '99999', 'x', '12x'):
            self.assertIn('invalid size', Machine().run(f'RECV A {size}'))

    def test_send(self):
        data = random.Random(3).randbytes(1300)
        machine = Machine(blank(files={'OUT': data}))
        machine.type('SEND OUT\r', until=b'Size 1300\r\n')
        read, write = machine.link()
        self.assertEqual(xmodem.receive(1300, read, write), data)
        machine.board.until(lambda: machine.board.tx.endswith(OS), 400)


@unittest.skipUnless(SJASMPLUS, 'sjasmplus is not available')
class Applications(unittest.TestCase):
    def test_interface_header(self):
        self.assertEqual(KERNEL[3:9], b'MOS1\x01\x00')
        listing = (ROOT / 'include/minios.inc').read_text()
        addresses = [int(value, 16) for value in re.findall(r'^OS_\w+\s+equ \$(80[1-9a-f]\w)', listing, re.M)]
        self.assertEqual(addresses, list(range(0x8010, 0x8046, 3)))
        for address in addresses:
            self.assertEqual(KERNEL[address - 0x8000], 0xc3)

    def test_program_reads_writes_and_keeps_index_registers(self):
        code = program('''
        ld ix,$1234
        ld iy,$5678
        call OS_ARGS
        call OS_CREATE
        jr c,failed
        ld b,200
again:  push bc
        ld hl,data
        ld bc,7
        call OS_WRITE
        pop bc
        jr c,failed
        djnz again
        call OS_CLOSE
        jr c,failed
        call OS_ARGS
        call OS_OPEN
        jr c,failed
        ld hl,buffer
        ld bc,2000
        call OS_READ
        jr c,failed
        ld h,b
        ld l,c
        call OS_PUTDEC
        ld hl,buffer
        ld bc,2000
        call OS_READ
        ld h,b
        ld l,c
        call OS_PUTDEC
        ld a,31
        ld hl,buffer
        call OS_DIRENT
        jr c,failed
        ld a,63
        ld hl,buffer
        call OS_DIRENT
        jr nc,failed
        push ix
        pop hl
        ld de,$1234
        or a
        sbc hl,de
        jr nz,failed
        push iy
        pop hl
        ld de,$5678
        or a
        sbc hl,de
        ret z
failed: ld l,a
        ld h,0
        ld a,'!'
        call OS_PUTC
        jp OS_PUTDEC
data:   db "content"
buffer:
''')
        machine = Machine(blank(files={'TEST.COM': code}))
        self.assertEqual(machine.run('test out.bin'), '14000')
        self.assertEqual(machine.volume.read('OUT.BIN'), b'content' * 200)

    def test_state_errors_and_abort(self):
        code = program('''
        ld hl,data
        ld bc,1
        call OS_WRITE
        call show
        call OS_CLOSE
        call show
        call OS_READ
        call show
        ld hl,name
        call OS_CREATE
        ld hl,name
        call OS_CREATE
        call show
        call OS_ABORT
        ld hl,name
        call OS_OPEN
        call show
        jp OS_EXIT
show:   ld l,a
        ld h,0
        jp OS_PUTDEC
name:   db "FILE",0
data:   db 1
''')
        machine = Machine(blank(files={'STATE.COM': code}))
        self.assertEqual(machine.run('state'), '99993')
        self.assertEqual(set(machine.volume.files), {'STATE.COM'})

    def test_unfinished_file_and_wild_directory_writes_are_discarded(self):
        code = program('''
        ld hl,name
        call OS_CREATE
        ld hl,$9800             ; a faulty program overwrites the cached directory
        ld de,$9801
        ld bc,2047
        ld (hl),$55
        ldir
        ret
name:   db "FILE",0
''')
        machine = Machine(blank(files={'WILD.COM': code, 'A': b'safe'}))
        machine.run('wild')
        self.assertEqual(machine.run('COPY A B'), '')
        self.assertEqual(set(machine.volume.files), {'WILD.COM', 'A', 'B'})

    def test_replacing_a_file_while_it_is_read(self):
        code = program('''
        ld hl,old
        call OS_OPEN
        ld hl,old
        call save               ; the old version is no longer in the directory
        ld hl,other
        call save               ; and must not be overwritten yet
        ld hl,buffer
        ld bc,18000
        call OS_READ
        ld l,a
        ld h,0
        jr c,shown
        ld h,b
        ld l,c
shown:  jp OS_PUTDEC
save:   call OS_CREATE
        ld b,3
more:   push bc
        ld hl,buffer
        ld bc,512
        call OS_WRITE
        pop bc
        djnz more
        jp OS_CLOSE
old:    db "OLD",0
other:  db "OTHER",0
buffer:
''')
        machine = Machine(blank(80, {'OLD': b'o' * 512 * 25, 'P.COM': code}))
        self.assertEqual(machine.run('p'), '12800')
        self.assertEqual(machine.volume.problems(), [])

    def test_program_limits(self):
        exit_code = b'\xc9'
        machine = Machine(blank(files={
            'MAX.COM': exit_code.ljust(18432, b'\0'), 'OVER.COM': exit_code.ljust(18433, b'\0'), 'NONE.COM': b''}))
        self.assertEqual(machine.run('max'), '')
        self.assertIn('invalid size', machine.run('over'))
        self.assertIn('invalid size', machine.run('none'))
        self.assertIn('Unknown', machine.run('max.txt'))
        self.assertEqual(machine.run('max.com'), '')
        self.assertIn('invalid name', machine.run('verylongname'))

    def test_info(self):
        machine = Machine(blank(files={'INFO.COM': (BUILD / 'info.com').read_bytes(), 'A': b'x' * 700}))
        self.assertEqual(machine.run('info'), 'MiniOS interface 1.0\r\n')
        self.assertEqual(machine.run('info a'), '700 bytes\r\n')
        self.assertIn('not available', machine.run('info b'))


class Editor(unittest.TestCase):
    def setUp(self):
        self.files = {'ED.COM': (BUILD / 'ed.com').read_bytes()}

    def edit(self, machine, name, *commands):
        machine.type(f'ED {name}\r', until=b'ed> ')
        outputs = []
        for command in commands:
            until = OS if command == 'Q' else b':' if command[0] in 'AI' and len(command) < 6 else b'ed> '
            outputs.append(machine.type(command + '\r', until=until).decode())
        return outputs

    def test_create_insert_delete_and_save(self):
        machine = Machine(blank(files=self.files))
        machine.type('ED note.txt\r', until=b'ed> ')
        machine.type('A\rfirst\rthird\r.\r', until=b'ed> ')
        machine.type('I 2\rsecond\r.\r', until=b'ed> ')
        self.assertIn(b'1 first\r\n2 second\r\n3 third\r\n', machine.type('L\r', until=b'ed> '))
        machine.type('D 1\r', until=b'ed> ')
        self.assertIn(b'No such line', machine.type('D 3\r', until=b'ed> '))
        self.assertIn(b'No such line', machine.type('I 0\r', until=b'ed> '))
        self.assertIn(b'Saved', machine.type('W\r', until=b'ed> '))
        machine.type('Q\r')
        self.assertEqual(machine.volume.read('NOTE.TXT'), b'second\nthird\n')
        machine.type('ED note.txt\r', until=b'ed> ')
        machine.type('D 1\r', until=b'ed> ')
        machine.type('D 1\r', until=b'ed> ')
        self.assertIn(b'Empty', machine.type('L\r', until=b'ed> '))
        machine.type('Q\r', until=b'Y/N ')
        machine.type('y\r')
        self.assertEqual(machine.volume.read('NOTE.TXT'), b'second\nthird\n')

    def test_missing_final_line_end_and_paging(self):
        text = '\n'.join(f'line {i}' for i in range(1, 31)).encode()
        machine = Machine(blank(files={**self.files, 'T': text}))
        machine.type('ED T\r', until=b'ed> ')
        page = machine.type('L\r', until=b'ed> ')
        self.assertIn(b'20 line 20\r\n', page)
        self.assertNotIn(b'21 line', page)
        self.assertIn(b'30 line 30\r\n', machine.type('L 21\r', until=b'ed> '))

    def test_refuses_what_it_cannot_hold(self):
        machine = Machine(blank(files={**self.files, 'BIG': b'x\n' * 9000, 'BAD': b'1234'}))
        self.assertIn('too large', machine.run('ED BIG'))
        self.assertIn('Usage', machine.run('ED'))
        self.assertIn('Usage', machine.run('ED ABCDEFGHIJKLM'))
        machine.card.image[machine.volume.files['BAD'].first * 512] ^= 1
        self.assertIn('cannot be read', machine.run('ED BAD'))

    def test_memory_full_does_not_corrupt(self):
        limit = 0xe800 - 1 - 0xa000 - len(self.files['ED.COM'])
        text = (b'y' * 63 + b'\n') * (limit // 64)
        machine = Machine(blank(files={**self.files, 'T': text}))
        machine.type('ED T\r', until=b'ed> ')
        self.assertIn(b'Memory full', machine.type('A\r' + 'z' * 70 + '\r', until=b'ed> '))
        machine.type('W\r', until=b'ed> ')
        machine.type('Q\r')
        self.assertEqual(machine.volume.read('T'), text)


if __name__ == '__main__':
    unittest.main()
