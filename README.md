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

- [Interfaccia per i programmi](docs/ABI.md)
- [Forth: uso, vocabolario e funzionamento](docs/FORTH.md)
- [Formato del filesystem](docs/FILESYSTEM.md)
- [Progetto hardware e guida al collaudo](HARDWARE.md)
- [Manuale illustrato di montaggio e collegamento (.docx)](docs/Manuale-Z80-RevA.docx)
- [Schema elettrico generale, tavola A3](docs/Schema-elettrico-Z80-RevA.png)
- [Schema di dettaglio, UART e connettori](docs/Schema-elettrico-Z80-RevA-dettaglio.png)
- [Progetto KiCad modificabile e PDF vettoriale](docs/kicad/)
- [Versioni pronte da scaricare](https://github.com/AresBortolussi/z80-minios/releases)
- [Micro Suite: calendario e altri programmi](https://github.com/AresBortolussi/z80-microsuite)

## ROM di avvio

La prima ROM esegue un test distruttivo dei 32 KiB di SRAM dopo il reset, avvia la console seriale e può caricare ed eseguire un binario dal terminale senza disco. Legge una CompactFlash ATA PIO a 8 bit, verifica il CRC del kernel e lo avvia.

### Compilazione e prova

Servono Make, Python 3 e [SjASMPlus](https://github.com/z00m128/sjasmplus), verificato con la versione 1.24.1. Se l'assembler si trova fuori dal PATH, passare `SJASMPLUS=/percorso/sjasmplus` a Make.

```sh
python3 -m venv .venv
.venv/bin/python -m pip install -r requirements.txt
make test PYTHON=.venv/bin/python
make run PYTHON=.venv/bin/python
```

`make run` avvia MiniOS nell'emulatore con la carta `build/cf.img`. Le modifiche ai file vengono salvate nell'immagine all'uscita, con Ctrl-C. `tools/emulator.py --load build/hello.bin` prova invece il caricatore della ROM senza disco. L'emulatore riproduce il comportamento logico; i tempi elettrici si misurano sulla scheda.

Comandi della ROM:

| Comando | Effetto |
|---|---|
| `B` | Riprova l’avvio da CompactFlash. |
| `M` | Collega la console alla UART B a 9600 8N1. Ctrl-] riporta al prompt. Se UART B non accetta un byte entro il limite di polling, la ROM segnala il timeout e riapre il prompt. |
| `?` | Ristampa i comandi e il prompt. |
| `E` | Eco seriale byte per byte. Ctrl-] riporta al prompt. |
| `L` | Riceve un programma all'indirizzo A000h. |
| `G` | Esegue l'ultimo programma verificato. Il programma può tornare con `RET`. |

### Prova sulla scheda revisione A

Programmare la AT28C256 con `build/boot.rom` e rileggere i 32768 byte prima di installarla. Seguire la procedura elettrica del manuale e aprire il terminale su UART A a **9600 baud, 8N1**, senza controllo di flusso e con eco locale disattivata. Il banner atteso è `Z80 ROM / RAM OK`. Un solo carattere `!` indica che la verifica della SRAM si è fermata, prima di usare lo stack.

Per provare il caricamento, dal prompt MiniOS scrivere `ROM` per tornare alla ROM e poi chiudere il terminale. Con `--go` il caricatore avvia la demo e verifica che ritorni al prompt ROM. Usare il percorso del proprio device seriale.

```sh
.venv/bin/python tools/serial_load.py /dev/cu.usbserial-0001 build/hello.bin --go
```

### Protocollo di caricamento

Il computer host invia `L` e aspetta ACK (06h). Invia poi due byte di lunghezza, due byte di CRC e i byte del programma. Lunghezza e CRC sono little-endian. Il CRC è CRC-16/CCITT-FALSE (polinomio 1021h, valore iniziale FFFFh, nessuna riflessione o XOR finale). Ogni byte attende il suo ACK prima dell'invio del successivo, incluso l'ultimo, che viene confermato dopo la verifica del CRC.

La ROM accetta lunghezze da 1 a 18432 byte nell'intervallo A000h–E7FFh. NAK (15h) seguito dal prompt indica un rifiuto per dimensione, CRC, errore di ricezione o timeout tra byte. Un nuovo `L` invalida l'immagine precedente. Per riprovare, ricominciare con `L` dal prompt. Le applicazioni di prova si assemblano a partire da A000h, ricevono SP=EFFEh dopo la chiamata e devono preservare l'indirizzo di ritorno sullo stack. L’intervallo E800h–EFFFh è riservato allo stack applicativo.

## Avvio da CompactFlash

All’accensione si tenta l’avvio dalla CF. Se la verifica fallisce, compare il prompt della ROM. La ROM attende che la CF segnali BSY=0, DRDY=1 e DRQ=0 entro il limite di polling. Se il tentativo termina prima che la carta sia pronta, dal prompt ROM si può riprovare con `B`. Se il disco rimane occupato e `B` fallisce ripetutamente, usare il pulsante RESET per reinizializzare anche la CF. Un avvio riuscito da CF invalida il binario caricato precedentemente via seriale. Il kernel avviato mostra `Z80 MiniOS 1.1 / CF` e `os>`. `M` si usa dal prompt della ROM.

| Posizione | Formato |
|---|---|
| LBA 0, byte 0–3 | Firma ASCII `Z8K1`, che identifica il formato della prima immagine. |
| LBA 0, byte 4 | Numero di settori del kernel, da 1 a 16. |
| LBA 0, byte 5–6 | CRC-16/CCITT-FALSE little-endian sui settori completi del kernel. |
| LBA 0, byte 7–511 | Riservato, a zero nel generatore. |
| LBA 1–16 | Kernel con entry a 8000h, riempito a zero fino al prossimo settore. |
| LBA 32 in avanti | [Volume MiniFS](docs/FILESYSTEM.md). |

`make` genera `build/cf.img`, un’immagine da 4 MiB con il kernel, un volume vuoto e i due programmi di esempio. Su una carta più grande `FORMAT` crea un volume che usa lo spazio disponibile. Scriverla solo su una CF di prova tramite un lettore e uno strumento di scrittura immagini con verifica. La scrittura parte dal settore zero e sovrascrive i metadati della carta. Il manuale illustra i passaggi.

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

Programmi inclusi: `ED` è un editor di testo a righe, `INFO` mostra la versione del sistema o la dimensione di un file.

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

## Fasi successive

Montaggio e collaudo della scheda secondo [HARDWARE.md](HARDWARE.md), prove di scrittura su CompactFlash reali, posta locale della [Micro Suite](https://github.com/AresBortolussi/z80-microsuite).
