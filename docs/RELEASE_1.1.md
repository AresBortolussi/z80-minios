MiniOS impara il Forth.

- `FORTH.COM`: interprete e compilatore Forth con circa 135 parole, accesso ai file e avvio di programmi `.FTH`. Vedi [docs/FORTH.md](https://github.com/AresBortolussi/z80-minios/blob/main/docs/FORTH.md).
- Interfaccia per i programmi 1.1: tre servizi per la RAM a banchi. I programmi scritti per la 1.0 funzionano senza modifiche.
- Progetto a tavolino dell'espansione da 512 KiB, non ancora nello schema KiCad.
- Provato in emulazione. La scheda fisica deve ancora essere montata e collaudata.

| File | Uso |
|---|---|
| `boot.rom` | Contenuto della EEPROM AT28C256, 32 KiB. Invariato rispetto alla 1.0. |
| `cf.img` | Immagine da 4 MiB per CompactFlash, con MiniOS e i programmi. La scrittura cancella la carta. |
| `kernel.bin`, `ed.com`, `info.com`, `forth.com` | Kernel e programmi singoli. |
| `hello.bin` | Programma di prova per il caricatore seriale della ROM. |

Per provarlo senza hardware: `python tools/emulator.py --disk cf.img` dai sorgenti, dopo `make`.
