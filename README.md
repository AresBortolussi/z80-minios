# Z80 MiniOS

Il sistema operativo di un computer Z80 che sto progettando da zero. È scritto tutto in assembly: la ROM che lo avvia, il kernel, i file su CompactFlash, i comandi, un editor e un Forth.

Per ora gira nell'emulatore, dove tutto funziona, anche togliendo la corrente nel mezzo di un salvataggio. La scheda è disegnata in KiCad, ma devo ancora montarla.

*In English: the operating system for a Z80 computer I'm designing from scratch, all in assembly: boot ROM, kernel, files on CompactFlash, a shell, an editor and a Forth. For now it runs in the emulator, and survives a power cut in the middle of a save. The board is drawn in KiCad and still has to be built.*

```text
Z80 MiniOS 1.1 / CF
os> DIR
ED.COM           1087
INFO.COM          149
FORTH.COM        5053
3 files, 4069 KiB in the largest free area
os> FORTH
```

[![Schema elettrico della scheda, revisione A](docs/Schema-elettrico-Z80-RevA.png)](docs/kicad/Z80-RevA.pdf)

## Documentazione

| Argomento | Documento |
|---|---|
| Programmare per MiniOS | [Interfaccia dei programmi](docs/ABI.md) · [Forth](docs/FORTH.md) |
| Dentro il sistema | [Filesystem](docs/FILESYSTEM.md) · [ROM di avvio e formato della carta](docs/BOOT.md) |
| Hardware | [Progetto e collaudo](HARDWARE.md) · [manuale di montaggio (.docx, 11 MB)](docs/Manuale-Z80-RevA.docx) · [KiCad e PDF](docs/kicad/) · [dettaglio UART e connettori](docs/Schema-elettrico-Z80-RevA-dettaglio.png) |
| File pronti | [Versioni pubblicate](https://github.com/AresBortolussi/z80-minios/releases) |
| Altri programmi | [Micro Suite, con il calendario](https://github.com/AresBortolussi/z80-microsuite) |

## Compilazione e prova

Servono Make, Python 3 e [SjASMPlus](https://github.com/z00m128/sjasmplus), verificato con la versione 1.24.1. Se l'assembler si trova fuori dal PATH, passare `SJASMPLUS=/percorso/sjasmplus` a Make.

```sh
python3 -m venv .venv
.venv/bin/python -m pip install -r requirements.txt
make test PYTHON=.venv/bin/python
make run PYTHON=.venv/bin/python
```

`make run` avvia MiniOS nell'emulatore con la carta `build/cf.img`. Le modifiche ai file vengono salvate nell'immagine all'uscita, con Ctrl-C. `tools/emulator.py --load build/hello.bin` prova invece il caricatore della ROM senza disco. L'emulatore non riproduce i tempi dei segnali: quelli si vedranno sulla scheda.

## Shell

| Comando | Effetto |
|---|---|
| `DIR` | Elenca i file e l'area libera più grande. |
| `TYPE nome` | Mostra un file. Ctrl-C interrompe. |
| `COPY da a` | Copia, o sostituisce in un solo passo. |
| `REN vecchio nuovo`, `DEL nome` | Rinomina, elimina. |
| `RECV nome [byte]` | Riceve un file con XMODEM-CRC. Con la lunghezza elimina il riempimento finale. |
| `SEND nome` | Invia un file con XMODEM-CRC. |
| `CHECK` | Rilegge tutti i file e ne verifica il CRC. |
| `FORMAT` | Cancella il volume dopo conferma. |
| `VER`, `HELP`, `ROM` | Versione, aiuto, ritorno alla ROM. |
| `nome [testo]` | Esegue `NOME.COM` con gli argomenti. |

Programmi inclusi: `FORTH` è il compilatore Forth, `ED` è un editor di testo a righe, `INFO` mostra la versione del sistema o la dimensione di un file.

## Scambio di file con il computer

Attraverso la porta seriale, con MiniOS al prompt e il terminale chiuso:

```sh
.venv/bin/python tools/files.py /dev/cu.usbserial-0001 put lettera.txt
.venv/bin/python tools/files.py /dev/cu.usbserial-0001 get LETTERA.TXT copia.txt
```

Direttamente su un'immagine della carta:

```sh
.venv/bin/python tools/minifs.py build/cf.img put lettera.txt
.venv/bin/python tools/minifs.py build/cf.img ls
.venv/bin/python tools/minifs.py build/cf.img check
```

## I test

`make test` fa girare la ROM e il kernel veri nell'emulatore, poi rilegge la carta con `tools/minifs.py`, un programma separato che conosce lo stesso formato. In pratica cerco di metterlo in difficoltà:

- tolgo la corrente a ogni scrittura, anche con un settore scritto a metà o con la carta che perde quello che aveva in memoria;
- faccio rileggere dati diversi da quelli scritti, rovino file e directory, faccio smettere la carta di rispondere;
- copio, rinomino e cancello a caso, confrontando ogni volta con un modello;
- interrompo e rovino i trasferimenti dalla seriale;
- lancio programmi sbagliati e porto l'editor ai suoi limiti.

Restano fuori i tempi elettrici e le stranezze delle singole carte: per quelli serve la scheda.

## Controllare lo schema

Con KiCad 10, dalla radice del repository:

```sh
make check-hardware KICAD_CLI=/Applications/KiCad/KiCad.app/Contents/MacOS/kicad-cli
```

Il comando fa i controlli elettrici di KiCad, esporta i collegamenti in `build/board.xml` e li confronta con quelli che mi aspetto per la revisione A. Dice se i fili vanno al posto giusto; tensioni e tempi si misurano al banco.

## Struttura

| Cartella | Contenuto |
|---|---|
| `rom/`, `kernel/`, `apps/` | ROM, sistema operativo e programmi, in assembly. |
| `include/` | Costanti condivise e chiamate di sistema. |
| `tools/` | Emulatore, gestione delle immagini e trasferimento seriale, in Python. |
| `tests/` | Prove su ROM e kernel veri nell'emulatore. |
| `docs/` | Documentazione, schemi e progetto KiCad. |

## Che cosa manca

Prima di tutto montare la scheda, seguendo [HARDWARE.md](HARDWARE.md), e provare a scrivere su CompactFlash vere. Poi vorrei aggiungere la posta locale alla [Micro Suite](https://github.com/AresBortolussi/z80-microsuite).

## Com'è nato

Ho cominciato intorno al 2019. L'ho ripreso nell'estate del 2023, durante un viaggio on the road in Scozia, e di nuovo nel 2026, quando con l'aiuto dell'AI, anche nello scrivere il codice, è diventato il sistema che vedi.

## Licenza

Il codice è qui per essere letto. Per usarlo, copiarlo o partire da qui per altro, [chiedimi prima](LICENSE).
