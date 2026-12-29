"""Build a CompactFlash image: boot area, empty MiniFS volume and initial files."""

import argparse
import binascii
from pathlib import Path
import struct

from minifs import SECTOR as SECTOR_SIZE, Volume

MAX_SECTORS = 16


def build_image(kernel):
    if not 1 <= len(kernel) <= MAX_SECTORS * SECTOR_SIZE:
        raise ValueError('Kernel must contain 1–8192 bytes')
    sectors = (len(kernel) + SECTOR_SIZE - 1) // SECTOR_SIZE
    content = kernel.ljust(sectors * SECTOR_SIZE, b'\0')
    crc = binascii.crc_hqx(content, 0xffff)
    header = struct.pack('<4sBH', b'Z8K1', sectors, crc)
    return header.ljust(SECTOR_SIZE, b'\0') + content


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('kernel', type=Path)
    parser.add_argument('image', type=Path)
    parser.add_argument('files', type=Path, nargs='*', help='files to store in the volume')
    parser.add_argument('--mib', type=int, default=4, choices=range(1, 32), metavar='1-31')
    args = parser.parse_args()
    image = bytearray(build_image(args.kernel.read_bytes()).ljust(args.mib << 20, b'\0'))
    volume = Volume.format(image)
    for path in args.files:
        volume.write(path.name, path.read_bytes())
    args.image.write_bytes(image)


if __name__ == '__main__':
    main()
