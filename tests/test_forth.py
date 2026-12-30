"""Run the Forth interpreter (apps/forth.asm) inside the MiniOS emulator."""

import os
import pathlib
import subprocess
import sys
import tempfile
import unittest

HERE = pathlib.Path(__file__).resolve().parent
ROOT = HERE.parent
sys.path.insert(0, str(ROOT / 'tools'))
sys.path.insert(0, str(HERE))

from test_minios import Machine, blank, OS, SJASMPLUS  # noqa: E402

BANNER = b'Forth 1.0\r\n'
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
