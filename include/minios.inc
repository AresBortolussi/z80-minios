; MiniOS application interface, version 1.0. See docs/ABI.md.
; Services return carry clear on success. On failure carry is set and A holds
; one of the E_ codes. IX and IY are preserved. AF, BC, DE and HL are not,
; unless the service documents a result. The alternate registers are not used.

OS_MAGIC    equ $8003           ; "MOS1", then major and minor version
OS_EXIT     equ $8010           ; end the program (RET does the same)
OS_GETC     equ $8013           ; A = byte received; waits
OS_PUTC     equ $8016           ; send A
OS_PUTS     equ $8019           ; send the zero-terminated text at HL
OS_KEY      equ $801c           ; A = 0 when no byte is waiting, 1 otherwise
OS_GETLINE  equ $801f           ; HL = buffer, B = size with terminator; B = length
OS_PUTDEC   equ $8022           ; send HL as decimal
OS_ARGS     equ $8025           ; HL = zero-terminated command tail
OS_OPEN     equ $8028           ; HL = name; start reading
OS_READ     equ $802b           ; HL = buffer, BC = size; BC = bytes read, 0 at end
OS_CREATE   equ $802e           ; HL = name; start writing a new version
OS_WRITE    equ $8031           ; HL = data, BC = size
OS_CLOSE    equ $8034           ; publish the file being written
OS_ABORT    equ $8037           ; discard the file being written
OS_DELETE   equ $803a           ; HL = name
OS_RENAME   equ $803d           ; HL = old name, DE = new name
OS_DIRENT   equ $8040           ; A = index 0-62, HL = 32-byte buffer
OS_STAT     equ $8043           ; HL = name; DEHL = length in bytes
; --- version 1.1: optional banked RAM expansion (see HARDWARE.md) ---
OS_BGET     equ $8046           ; A=bank, HL=dest, DE=bank offset, BC=length
OS_BPUT     equ $8049           ; A=bank, HL=source, DE=bank offset, BC=length
OS_BANKS    equ $804c           ; A = number of 32 KiB banks (0 if no expansion)

E_NOFS      equ 1               ; no valid volume
E_IO        equ 2               ; the card failed or timed out
E_NOTFOUND  equ 3
E_EXISTS    equ 4
E_FULL      equ 5               ; no contiguous space left
E_DIRFULL   equ 6
E_NAME      equ 7               ; invalid file name
E_CRC       equ 8               ; content does not match its checksum
E_STATE     equ 9               ; no file open, or one is already open
E_SIZE      equ 10              ; program or argument out of range
E_BREAK     equ 11              ; Ctrl-C
E_LINK      equ 12              ; serial transfer failed

APP_BASE    equ $a000
APP_TOP     equ $e800
APP_STACK   equ $f000
