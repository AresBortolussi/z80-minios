"""Run the Forth interpreter (apps/forth.asm) inside the MiniOS emulator."""

import os
import pathlib
import random
import subprocess
import sys
import tempfile
import unittest

HERE = pathlib.Path(__file__).resolve().parent
ROOT = HERE.parent
sys.path.insert(0, str(ROOT / 'tools'))
sys.path.insert(0, str(HERE))

from test_minios import Machine, blank, OS, SJASMPLUS  # noqa: E402

BANNER = b'Forth 1.1\r\n'
OKAY = b' ok\r\n'


def build_forth():
    with tempfile.TemporaryDirectory() as folder:
        target = pathlib.Path(folder) / 'forth.com'
        subprocess.run(
            [SJASMPLUS, '--nologo', '--msg=err', f'--raw={target}',
             str(ROOT / 'apps' / 'forth.asm')],
            check=True,
        )
        return target.read_bytes()


FORTH = build_forth()


class Forth(unittest.TestCase):
    def setUp(self):
        self.m = Machine(blank(files={'FORTH.COM': FORTH}))
        self.m.type('FORTH\r', until=BANNER, frames=20000)

    def ev(self, line, frames=40000):
        """Evaluate one line; return its output without echo or the ok prompt."""
        out = self.m.type(line + '\r', until=OKAY, frames=frames)
        echo = (line + '\r\n').encode()
        self.assertTrue(out.startswith(echo), out)
        return out[len(echo):-len(OKAY)].decode('latin-1')

    def test_stack_and_arithmetic(self):
        self.assertEqual(self.ev('1 2 + .'), '3 ')
        self.assertEqual(self.ev('2 3 4 * + .'), '14 ')
        self.assertEqual(self.ev('10 3 /MOD . .'), '3 1 ')
        self.assertEqual(self.ev('100 7 MOD .'), '2 ')
        self.assertEqual(self.ev('7 NEGATE .'), '-7 ')
        self.assertEqual(self.ev('-7 ABS .'), '7 ')
        self.assertEqual(self.ev('5 DUP * .'), '25 ')

    def test_stack_shuffles(self):
        self.assertEqual(self.ev('1 2 3 ROT . . .'), '1 3 2 ')
        self.assertEqual(self.ev('1 2 OVER . . .'), '1 2 1 ')
        self.assertEqual(self.ev('1 2 SWAP . .'), '1 2 ')
        self.assertEqual(self.ev('9 DUP . .'), '9 9 ')

    def test_comparisons(self):
        self.assertEqual(self.ev('3 5 < .'), '-1 ')
        self.assertEqual(self.ev('5 3 < .'), '0 ')
        self.assertEqual(self.ev('4 4 = .'), '-1 ')
        self.assertEqual(self.ev('0 0= .'), '-1 ')
        self.assertEqual(self.ev('-1 0< .'), '-1 ')

    def test_bases(self):
        self.assertEqual(self.ev('HEX FF . DECIMAL'), 'FF ')
        self.assertEqual(self.ev('HEX 10 . DECIMAL'), '10 ')
        self.assertEqual(self.ev('65535 U.'), '65535 ')
        self.assertEqual(self.ev('-1 U.'), '65535 ')

    def test_colon_definition(self):
        self.ev(': SQ DUP * ;')
        self.assertEqual(self.ev('7 SQ .'), '49 ')
        self.ev(': DOUBLE 2 * ;')
        self.assertEqual(self.ev('21 DOUBLE .'), '42 ')

    def test_variables_and_constants(self):
        self.ev('VARIABLE X')
        self.ev('42 X !')
        self.assertEqual(self.ev('X @ .'), '42 ')
        self.ev('5 X +!')
        self.assertEqual(self.ev('X @ .'), '47 ')
        self.ev('10 CONSTANT TEN')
        self.assertEqual(self.ev('TEN TEN + .'), '20 ')

    def test_conditionals(self):
        self.ev(': SIGN DUP 0< IF DROP -1 ELSE 0= IF 0 ELSE 1 THEN THEN ;')
        self.assertEqual(self.ev('-5 SIGN .'), '-1 ')
        self.assertEqual(self.ev('0 SIGN .'), '0 ')
        self.assertEqual(self.ev('9 SIGN .'), '1 ')

    def test_begin_until(self):
        self.ev(': COUNTDOWN 5 BEGIN DUP . 1- DUP 0= UNTIL DROP ;')
        self.assertEqual(self.ev('COUNTDOWN'), '5 4 3 2 1 ')

    def test_do_loop(self):
        self.ev(': NUMS 0 DO I . LOOP ;')
        self.assertEqual(self.ev('5 NUMS'), '0 1 2 3 4 ')
        self.ev(': STARS 0 DO 42 EMIT LOOP ;')
        self.assertEqual(self.ev('4 STARS'), '****')

    def test_return_stack(self):
        self.ev(': FR 3 >R R@ . R> . ;')
        self.assertEqual(self.ev('FR'), '3 3 ')

    def test_recursion(self):
        self.ev(': FIB DUP 2 < IF DROP 1 ELSE DUP 1- RECURSE SWAP 2 - RECURSE + THEN ;')
        self.assertEqual(self.ev('10 FIB .'), '89 ')

    def test_string_and_char(self):
        self.ev(': HI ." hello" ;')
        self.assertEqual(self.ev('HI'), 'hello')
        self.assertEqual(self.ev('CHAR A .'), '65 ')

    def test_comment_is_skipped(self):
        self.assertEqual(self.ev('1 ( this is ignored ) 2 + .'), '3 ')

    def test_unknown_word_reports(self):
        out = self.m.type('NOSUCHWORD\r', until=b' ?\r\n', frames=20000)
        self.assertIn(b'NOSUCHWORD ?', out)

    def test_bye_returns_to_shell(self):
        out = self.m.type('BYE\r', until=OS, frames=20000)
        self.assertTrue(out.endswith(OS))

    def fails(self, line, message):
        """The line must stop with this message and leave a working interpreter."""
        out = self.m.type(line + '\r', until=message.encode() + b'\r\n', frames=20000)
        self.assertEqual(self.ev('DEPTH . 1 2 + .'), '0 3 ', out)

    def test_division_is_floored(self):
        numbers = random.Random(3)
        pairs = [(-7, 2), (7, -2), (-7, -2), (-32768, 3), (32767, -1), (0, -5), (6, -3), (1, 30000)]
        pairs += [(numbers.randint(-32768, 32767), numbers.choice((-1, 1)) * numbers.randint(2, 32767))
                  for _ in range(60)]
        for a, b in pairs:
            self.assertEqual(self.ev(f'{a} {b} /MOD . .'), f'{a // b} {a % b} ', (a, b))
        for a, b in ((50000, 40000), (65535, 32769), (65535, 7)):
            self.assertEqual(self.ev(f'{a} {b} U/MOD U. U.'), f'{a // b} {a % b} ')

    def test_signed_comparisons_over_the_whole_range(self):
        for a, b in ((30000, -30000), (-30000, 30000), (-32768, 32767), (5, 5), (-1, 0)):
            expected = f'{-(a < b)} {-(a > b)} {min(a, b)} {max(a, b)} '
            self.assertEqual(self.ev(f'{a} {b} < . {a} {b} > . {a} {b} MIN . {a} {b} MAX .'), expected)
        self.assertEqual(self.ev('5 1 6 WITHIN . 6 1 6 WITHIN . -1 -2 1 WITHIN .'), '-1 0 -1 ')

    def test_errors_leave_a_working_interpreter(self):
        for line, message in (
                ('1 0 /', ' division by zero'), ('DROP', ' stack empty'), ('IF', ' only inside a definition'),
                (': BAD IF ;', ' unbalanced definition'), ('X' * 100, '... too long'),
                (': ' + 'Y' * 60, '... too long'), ('VARIABLE', ' name missing'), ('30000 ALLOT', ' memory full'),
                (": BAD ' NOSUCHWORD ;".replace("' ", ''), ' ?')):
            with self.subTest(line=line):
                self.setUp()
                self.fails(line, message)
        self.fails(': DEEP 1 0 DO RECURSE LOOP ; DEEP', ' too many loops')

    def test_a_failed_definition_is_forgotten(self):
        before = self.ev('HERE U.')
        self.m.type(': HALF 1 2 NOSUCHWORD ;\r', until=b' ?\r\n')
        self.assertEqual(self.ev('HERE U.'), before)
        self.m.type('HALF\r', until=b'HALF ?\r\n')

    def test_loops(self):
        self.assertEqual(self.ev(': A 0 0 ?DO I . LOOP 7 . ; A'), '7 ')
        self.assertEqual(self.ev(': B 10 0 DO I . 3 +LOOP 0 10 DO I . -5 +LOOP ; B'), '0 3 6 9 10 5 0 ')
        self.assertEqual(self.ev(': C 9 0 DO I 4 = IF LEAVE THEN I . LOOP 8 . ; C'), '0 1 2 3 8 ')
        self.assertEqual(self.ev(': D 2 0 DO 2 0 DO J . I . LOOP LOOP ; D'), '0 0 0 1 1 0 1 1 ')
        self.assertEqual(self.ev(': E 9 0 DO I 2 = IF UNLOOP EXIT THEN I . LOOP ; E 5 .'), '0 1 5 ')
        self.assertEqual(self.ev(': F 0 BEGIN DUP 3 < WHILE DUP . 1+ REPEAT DROP ; F'), '0 1 2 ')

    def test_defining_words(self):
        self.ev(': ARRAY CREATE CELLS ALLOT DOES> SWAP CELLS + ;')
        self.ev('4 ARRAY A 4 ARRAY B 11 2 A ! 22 2 B !')
        self.assertEqual(self.ev('2 A @ . 2 B @ .'), '11 22 ')
        self.ev(': UNLESS POSTPONE 0= POSTPONE IF ; IMMEDIATE')
        self.assertEqual(self.ev(': T UNLESS 1 ELSE 2 THEN . ; 0 T 5 T'), '1 2 ')

    def test_memory_and_strings(self):
        self.ev('CREATE M 20 ALLOT')
        self.ev(': S S" abcdef" ; S M SWAP MOVE')
        self.assertEqual(self.ev('M M 2 + 6 MOVE M 8 TYPE'), 'ababcdef')
        self.assertEqual(self.ev('M 2 + M 6 MOVE M 6 TYPE'), 'abcdef')
        self.assertEqual(self.ev('S CHAR d SCAN TYPE'), 'def')
        self.assertEqual(self.ev(': U S" abd" ; S U COMPARE . U S COMPARE . S S COMPARE .'), '-1 1 0 ')
        self.assertEqual(self.ev('42 6 .R -42 6 .R 12345 3 .R'), '    42   -4212345')

    def test_files(self):
        self.ev(': NAME Z" OUT.TXT" ; : TEXT S" saved by Forth" ; CREATE B 32 ALLOT')
        self.assertEqual(self.ev('NAME FCREATE . TEXT FWRITE . FCLOSE .'), '0 0 0 ')
        self.assertEqual(self.m.volume.read('OUT.TXT'), b'saved by Forth')
        self.assertEqual(self.ev('NAME FOPEN . B 32 FREAD . B SWAP TYPE'), '0 0 saved by Forth')
        self.assertEqual(self.ev('NAME FDELETE . NAME FOPEN .'), '0 3 ')

    def test_banked_memory(self):
        self.ev('CREATE B 16 ALLOT : T S" banked" ;')
        self.assertEqual(self.ev('BANKS . T 100 SWAP 5 BANK! . B 100 6 5 BANK@ . B 6 TYPE'), '16 0 0 banked')

    def run_file(self, source, line=b'FORTH A.FTH one two\r', until=OS):
        m = Machine(blank(files={'FORTH.COM': FORTH, 'A.FTH': source}))
        return m, m.type(line.decode(), until=until, frames=20000)

    def test_command_line_file_and_arguments(self):
        _, out = self.run_file(b': Z>S DUP 99 0 SCAN DROP OVER - ;\r\n4 0 DO\nARGS Z>S TYPE BYE\n'.replace(b'4 0 DO\n', b''))
        self.assertIn(b' one two', out.split(b'1.1\r\n')[1])

    def test_error_inside_a_file_stops_the_file(self):
        m, out = self.run_file(b'1 .\nNOSUCHWORD\n2 .\n', until=b'NOSUCHWORD ?\r\n')
        self.assertTrue(m.type('\x03', until=OS).endswith(OS))      # Ctrl-C leaves at once
        self.assertNotIn(b'2 ', out)

    def test_nested_include_is_refused(self):
        self.run_file(b'INCLUDE A.FTH\n', until=b' INCLUDE inside INCLUDE\r\n')

    def test_include_loads_a_source_file(self):
        lib = (b': GREET 65 EMIT 66 EMIT ;\n'
               b': DUPSUM 2DUP + ;\n'
               b'100 CONSTANT CENTO\n')
        m = Machine(blank(files={'FORTH.COM': FORTH, 'LIB.FTH': lib}))
        m.type('FORTH\r', until=BANNER, frames=20000)

        def ev(line):
            out = m.type(line + '\r', until=OKAY, frames=40000)
            echo = (line + '\r\n').encode()
            self.assertTrue(out.startswith(echo), out)
            return out[len(echo):-len(OKAY)].decode('latin-1')

        self.assertEqual(ev('INCLUDE LIB.FTH'), '')
        self.assertEqual(ev('GREET'), 'AB')
        self.assertEqual(ev('3 4 DUPSUM . . .'), '7 4 3 ')
        self.assertEqual(ev('CENTO .'), '100 ')


if __name__ == '__main__':
    unittest.main()
