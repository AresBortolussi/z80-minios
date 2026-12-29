"""Exchange files with MiniOS over the console serial port."""

import argparse
from pathlib import Path
import re
import sys

import serial

import xmodem
from minifs import VolumeError, clean_name

PROMPT = b'os> '


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('port', help='Serial device, e.g. /dev/cu.usbserial-0001 or COM3')
    parser.add_argument('action', choices=('put', 'get'))
    parser.add_argument('path', type=Path, help='local file for put, MiniOS name for get')
    parser.add_argument('name', nargs='?', help='MiniOS name for put, local file for get')
    args = parser.parse_args()
    try:
        with serial.Serial(args.port, 9600, timeout=2) as line:
            def read(timeout):
                line.timeout = timeout
                return line.read(1)

            line.reset_input_buffer()
            line.write(b'\r')
            if not line.read_until(PROMPT).endswith(PROMPT):
                raise TimeoutError('The MiniOS prompt did not answer')
            if args.action == 'put':
                data = args.path.read_bytes()
                if len(data) > 0xffff:
                    raise ValueError('RECV accepts an exact size up to 65535 bytes')
                name = clean_name(args.name or args.path.name)
                line.write(f'RECV {name} {len(data)}\r'.encode())
                answer = line.read_until(b'receive\r\n')
                if not answer.endswith(b'receive\r\n'):
                    raise ConnectionError(answer.decode('ascii', 'replace').strip())
                xmodem.send(data, read, line.write)
            else:
                name = clean_name(str(args.path))
                line.write(f'SEND {name}\r'.encode())
                answer = line.read_until(b'\n') + line.read_until(b'\n')
                match = re.search(rb'Size (\d+)', answer)
                if not match:
                    raise ConnectionError(answer.decode('ascii', 'replace').strip())
                Path(args.name or name).write_bytes(xmodem.receive(int(match[1]), read, line.write))
            line.timeout = 5
            line.read_until(PROMPT)
    except (OSError, ValueError, VolumeError) as error:
        parser.exit(1, f'{error}\n')
    print('Done')


if __name__ == '__main__':
    sys.exit(main())
