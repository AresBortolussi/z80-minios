"""XMODEM-CRC, host side. `read(timeout)` returns one byte or b''."""

import binascii

SOH, EOT, ACK, NAK, CAN, START = b'\x01', b'\x04', b'\x06', b'\x15', b'\x18', b'C'
BLOCK = 128


def packet(number, data):
    data = data.ljust(BLOCK, b'\x1a')
    return SOH + bytes((number & 0xff, ~number & 0xff)) + data + binascii.crc_hqx(data, 0).to_bytes(2, 'big')


def _deliver(content, read, write, retries=10):
    for _ in range(retries):
        write(content)
        while True:
            answer = read(10)
            if answer == ACK:
                return
            if answer == CAN:
                raise ConnectionError('The Z80 cancelled the transfer')
            if answer in (NAK, b''):
                break
    raise TimeoutError('No acknowledgement from the Z80')


def send(data, read, write):
    while (answer := read(10)) != START:
        if not answer:
            raise TimeoutError('The Z80 did not ask for the transfer')
    for number, offset in enumerate(range(0, len(data), BLOCK), 1):
        _deliver(packet(number, data[offset:offset + BLOCK]), read, write)
    _deliver(EOT, read, write)


def receive(size, read, write):
    data, expected, failures = bytearray(), 1, 0
    write(START)
    while failures < 10:
        kind = read(3)
        if kind == EOT:
            write(ACK)
            if len(data) < size:
                raise ConnectionError('The transfer ended early')
            return bytes(data[:size])
        if kind == CAN:
            raise ConnectionError('The Z80 cancelled the transfer')
        if not kind:
            failures += 1
            write(START if expected == 1 and not data else NAK)
            continue
        if kind != SOH:
            continue
        body = b''.join(read(1) for _ in range(BLOCK + 4))
        if len(body) == BLOCK + 4 and body[0] ^ body[1] == 0xff and not binascii.crc_hqx(body[2:], 0):
            if body[0] == expected & 0xff:
                data += body[2:-2]
                expected += 1
                write(ACK)
                failures = 0
                continue
            if body[0] == expected - 1 & 0xff:
                write(ACK)
                continue
        failures += 1
        write(NAK)
    raise TimeoutError('Too many errors')
