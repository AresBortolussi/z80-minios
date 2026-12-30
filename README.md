# Z80 MiniOS

Sistema operativo in assembly per un computer Z80 progettato da zero: ROM di avvio, kernel, filesystem che resiste alle interruzioni di corrente, shell, editor e un compilatore Forth. I programmi Python girano sul computer host.

**Stato:** ROM, sistema operativo, editor e Forth provati in emulazione, schema elettrico verificato con KiCad. La scheda fisica deve ancora essere montata e collaudata.

```text
Z80 MiniOS 1.1 / CF
os> DIR
ED.COM           1087
INFO.COM          149
FORTH.COM        5053
3 files, 4069 KiB in the largest free area
os> FORTH
```

> **In English:** an operating system in Z80 assembly for a computer designed from scratch: boot ROM, crash-safe filesystem, shell, editor and Forth compiler. Tested in emulation, including power failures at every write. The board is designed in KiCad and still has to be built.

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

`make run` avvia MiniOS nell'emulatore con la carta `build/cf.img`. Le modifiche ai file vengono salvate nell'immagine all'uscita, con Ctrl-C. `tools/emulator.py --load build/hello.bin` prova invece il caricatore della ROM senza disco. L'emulatore riproduce il comportamento logico; i tempi elettrici si misurano sulla scheda.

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

## Che cosa verificano i test

`make test` esegue la ROM e il kernel reali nell'emulatore e confronta la carta con `tools/minifs.py`, un'implementazione separata dello stesso formato.

- Corrente tolta a ogni scrittura, con settori scritti a metà e con una memoria tampone che perde dati a caso.
- Scritture che non si rileggono uguali, carta che smette di rispondere, contenuti e directory danneggiati.
- Sequenze casuali di copie, rinomine ed eliminazioni confrontate con un modello.
- Trasferimenti con blocchi rovinati, tronchi, ripetuti e interrotti.
- Limiti dell'interfaccia, programmi difettosi ed editor.

Non coprono i tempi elettrici, il comportamento di una carta specifica e la scheda fisica.

## Verifica ripetibile dello schema

Con KiCad 10, dalla radice del repository:

```sh
make check-hardware KICAD_CLI=/Applications/KiCad/KiCad.app/Contents/MacOS/kicad-cli
```

Il comando esegue l’ERC, esporta la netlist in `build/board.xml` e la confronta con le piedinature e la decodifica della revisione A. L’ERC e il confronto verificano i collegamenti. I margini elettrici e i tempi si controllano al banco.

## Struttura

| Cartella | Contenuto |
|---|---|
| `rom/`, `kernel/`, `apps/` | ROM, sistema operativo e programmi, in assembly. |
| `include/` | Costanti condivise e chiamate di sistema. |
| `tools/` | Emulatore, gestione delle immagini e trasferimento seriale, in Python. |
| `tests/` | Prove su ROM e kernel veri nell'emulatore. |
| `docs/` | Documentazione, schemi e progetto KiCad. |

## Fasi successive

Montaggio e collaudo della scheda secondo [HARDWARE.md](HARDWARE.md), prove di scrittura su CompactFlash reali, posta locale della [Micro Suite](https://github.com/AresBortolussi/z80-microsuite).
