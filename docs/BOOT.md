# ROM di avvio

La ROM verifica la memoria, apre la console seriale e avvia il kernel dalla CompactFlash. Senza disco può ricevere un programma dal terminale ed eseguirlo.

## Comandi

| Comando | Effetto |
|---|---|
| `B` | Riprova l’avvio da CompactFlash. |
| `M` | Collega la console alla UART B a 9600 8N1. Ctrl-] riporta al prompt. Se UART B non accetta un byte entro il limite di polling, la ROM segnala il timeout e riapre il prompt. |
| `?` | Ristampa i comandi e il prompt. |
| `E` | Eco seriale byte per byte. Ctrl-] riporta al prompt. |
| `L` | Riceve un programma all'indirizzo A000h. |
| `G` | Esegue l'ultimo programma verificato. Il programma può tornare con `RET`. |

## Prova sulla scheda revisione A

Programmare la AT28C256 con `build/boot.rom` e rileggere i 32768 byte prima di installarla. Seguire la procedura elettrica del manuale e aprire il terminale su UART A a **9600 baud, 8N1**, senza controllo di flusso e con eco locale disattivata. Il banner atteso è `Z80 ROM / RAM OK`. Un solo carattere `!` indica che la verifica della SRAM si è fermata, prima di usare lo stack.

Per provare il caricamento, dal prompt MiniOS scrivere `ROM` per tornare alla ROM e poi chiudere il terminale. Con `--go` il caricatore avvia la demo e verifica che ritorni al prompt ROM. Usare il percorso del proprio device seriale.

```sh
.venv/bin/python tools/serial_load.py /dev/cu.usbserial-0001 build/hello.bin --go
```

## Protocollo di caricamento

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
| LBA 32 in avanti | [Volume MiniFS](FILESYSTEM.md). |

`make` genera `build/cf.img`, un’immagine da 4 MiB con il kernel, un volume vuoto e i due programmi di esempio. Su una carta più grande `FORMAT` crea un volume che usa lo spazio disponibile. Scriverla solo su una CF di prova tramite un lettore e uno strumento di scrittura immagini con verifica. La scrittura parte dal settore zero e sovrascrive i metadati della carta. Il manuale illustra i passaggi.
