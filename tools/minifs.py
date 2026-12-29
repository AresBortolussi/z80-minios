"""Create, inspect and edit a MiniFS volume from a computer.

Works on an image file. It is an independent implementation of
docs/FILESYSTEM.md, so the tests can compare it with the Z80 kernel.
"""

import argparse
import binascii
from dataclasses import dataclass
from pathlib import Path
import re
import struct
import sys

SECTOR = 512
BANKS = (32, 36)
BANK_SECTORS = 4
DATA_FIRST = 40
SLOTS = 63
HEAD = struct.Struct('<4sIHH20x')
ENTRY = struct.Struct('<12sBxHHHH10x')
NAME = re.compile(r'[A-Z0-9_-][A-Z0-9._-]{0,11}')


class VolumeError(Exception):
    pass


@dataclass
class File:
    first: int
    sectors: int
    tail: int
    crc: int

    @property
    def size(self):
        return (self.sectors - 1) * SECTOR + self.tail if self.sectors else 0


def checksum(data):
    return binascii.crc_hqx(data, 0xffff)


def clean_name(name):
    name = name.upper()
    if not NAME.fullmatch(name):
        raise VolumeError(f'Invalid name: {name!r}')
    return name


class Volume:
    def __init__(self, image):
        self.image = image
        banks = [bank for bank in map(self._bank, BANKS) if bank]
        if not banks:
            raise VolumeError('No valid MiniFS directory')
        self.generation, self.total, self.slots = max(banks, key=lambda bank: bank[0])

    @classmethod
    def format(cls, image):
        total = min(len(image) // SECTOR, 0xffff)
        if total <= DATA_FIRST:
            raise VolumeError(f'The image needs more than {DATA_FIRST} sectors')
        volume = cls.__new__(cls)
        volume.image, volume.total, volume.generation = image, total, 0
        volume.slots = [None] * SLOTS
        volume._commit()
        volume._commit()
        return volume

    def _bank(self, first):
        raw = bytes(self.image[first * SECTOR:(first + BANK_SECTORS) * SECTOR])
        if len(raw) != BANK_SECTORS * SECTOR:
            return None
        magic, generation, total, crc = HEAD.unpack_from(raw)
        if magic != b'MFS1' or checksum(raw[:10] + b'\0\0' + raw[12:]) != crc:
            return None
        if not DATA_FIRST < total <= len(self.image) // SECTOR:
            return None
        slots = []
        for index in range(SLOTS):
            name, used, *fields = ENTRY.unpack_from(raw, HEAD.size + index * ENTRY.size)
            slots.append((name.rstrip(b'\0').decode('ascii'), File(*fields)) if used else None)
        return generation, total, slots

    def _commit(self):
        self.generation = (self.generation + 1) & 0xffffffff
        raw = bytearray(HEAD.pack(b'MFS1', self.generation, self.total, 0))
        for slot in self.slots:
            if slot:
                name, file = slot
                raw += ENTRY.pack(name.encode('ascii'), 1, file.first, file.sectors, file.tail, file.crc)
            else:
                raw += bytes(ENTRY.size)
        struct.pack_into('<H', raw, 10, checksum(raw))
        first = BANKS[self.generation & 1] * SECTOR
        self.image[first:first + len(raw)] = raw

    @property
    def files(self):
        return dict(slot for slot in self.slots if slot)

    def _index(self, name):
        for index, slot in enumerate(self.slots):
            if slot and slot[0] == name:
                return index
        raise VolumeError(f'File not found: {name}')

    def read(self, name):
        name, file = self.slots[self._index(clean_name(name))]
        start = file.first * SECTOR
        data = bytes(self.image[start:start + file.size])
        if checksum(data) != file.crc:
            raise VolumeError(f'Checksum mismatch: {name}')
        return data

    def write(self, name, data):
        name = clean_name(name)
        try:
            index = self._index(name)
        except VolumeError:
            if None not in self.slots:
                raise VolumeError('Directory full') from None
            index = self.slots.index(None)
        sectors = (len(data) + SECTOR - 1) // SECTOR
        size, first = self.largest_free()
        if sectors > size:
            raise VolumeError(f'No contiguous space for {name}')
        start = first * SECTOR
        self.image[start:start + sectors * SECTOR] = data.ljust(sectors * SECTOR, b'\0')
        tail = len(data) - (sectors - 1) * SECTOR if sectors else 0
        self.slots[index] = (name, File(first, sectors, tail, checksum(data)))
        self._commit()

    def delete(self, name):
        self.slots[self._index(clean_name(name))] = None
        self._commit()

    def largest_free(self):
        best, best_at, cursor = 0, DATA_FIRST, DATA_FIRST
        used = sorted((f.first, f.first + f.sectors) for f in self.files.values() if f.sectors)
        for first, end in [*used, (self.total, self.total)]:
            if first - cursor > best:
                best, best_at = first - cursor, cursor
            cursor = max(cursor, end)
        return best, best_at

    def problems(self):
        found = []
        cursor, previous = DATA_FIRST, 'the directory'
        for name, file in sorted(self.files.items(), key=lambda item: item[1].first):
            if not file.sectors:
                if file.tail or file.crc != 0xffff:
                    found.append(f'{name}: invalid empty file')
                continue
            if not 1 <= file.tail <= SECTOR:
                found.append(f'{name}: invalid length')
            if file.first < cursor:
                found.append(f'{name}: overlaps {previous}')
            if file.first + file.sectors > self.total:
                found.append(f'{name}: outside the volume')
            cursor, previous = file.first + file.sectors, name
            try:
                self.read(name)
            except VolumeError as error:
                found.append(str(error))
        if len(self.files) != sum(slot is not None for slot in self.slots):
            found.append('Duplicate names')
        return found


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('image', type=Path)
    commands = parser.add_subparsers(dest='command', required=True)
    commands.add_parser('format', help='erase the volume, keep the boot area')
    commands.add_parser('ls', help='list files')
    commands.add_parser('check', help='verify structure and content')
    put = commands.add_parser('put', help='copy a file into the volume')
    put.add_argument('source', type=Path)
    put.add_argument('name', nargs='?')
    get = commands.add_parser('get', help='copy a file out of the volume')
    get.add_argument('name')
    get.add_argument('target', type=Path, nargs='?')
    commands.add_parser('rm', help='delete a file').add_argument('name')
    args = parser.parse_args()
    try:
        image = bytearray(args.image.read_bytes())
        volume = Volume.format(image) if args.command == 'format' else Volume(image)
        if args.command == 'ls':
            for name, file in volume.files.items():
                print(f'{name:<12} {file.size:>8}')
            print(f'{len(volume.files)} files, {volume.largest_free()[0] // 2} KiB in the largest free area')
        elif args.command == 'check':
            problems = volume.problems()
            print('\n'.join(problems) or 'No problems found')
            return 1 if problems else 0
        elif args.command == 'put':
            volume.write(args.name or args.source.name, args.source.read_bytes())
        elif args.command == 'get':
            data = volume.read(args.name)
            (args.target or Path(clean_name(args.name))).write_bytes(data)
        elif args.command == 'rm':
            volume.delete(args.name)
        if args.command in ('format', 'put', 'rm'):
            args.image.write_bytes(image)
    except (OSError, VolumeError) as error:
        print(error, file=sys.stderr)
        return 1
    return 0


if __name__ == '__main__':
    sys.exit(main())
