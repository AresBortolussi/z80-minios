Prima versione di MiniOS con salvataggio dei file.

- Filesystem che conserva la versione vecchia o quella nuova di un file se manca la corrente durante il salvataggio.
- Shell, scambio di file via seriale con XMODEM-CRC, interfaccia documentata per i programmi, editor `ED`.
- Provato in emulazione. La scheda fisica deve ancora essere montata e collaudata.

| File | Uso |
|---|---|
| `boot.rom` | Contenuto della EEPROM AT28C256, 32 KiB. |
| `cf.img` | Immagine da 4 MiB per CompactFlash, con MiniOS e i programmi. La scrittura cancella la carta. |
| `kernel.bin`, `ed.com`, `info.com` | Kernel e programmi singoli. |
| `hello.bin` | Programma di prova per il caricatore seriale della ROM. |

Per provarlo senza hardware: `python tools/emulator.py --disk cf.img` dai sorgenti, dopo `make`.
