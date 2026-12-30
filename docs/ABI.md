# Interfaccia per i programmi, versione 1.1

Un programma è un file `.COM` da 1 a 18432 byte, caricato ed eseguito a `A000h`. Le costanti sono in [`include/minios.inc`](../include/minios.inc).

```asm
        include "../include/minios.inc"
        org APP_BASE
        ld hl,message
        call OS_PUTS
        ret
message: db "Ciao",13,10,0
```

## Regole

- All'ingresso `HL` indica gli argomenti, terminati da zero. `SP` vale `EFFEh` e la pila ha 2 KiB, da `E800h`.
- `RET` oppure `OS_EXIT` tornano alla shell. Un file aperto in scrittura e non chiuso viene scartato.
- In caso di successo il carry è zero. In caso di errore il carry è uno e `A` contiene il codice.
- I servizi conservano `IX` e `IY`. Gli altri registri cambiano, salvo i risultati indicati. I registri alternativi non vengono usati.
- Gli interrupt sono disabilitati e devono restarlo.
- Non esiste protezione della memoria. La shell rilegge la directory dalla carta prima di ogni comando, quindi un programma che la rovina in RAM non la rovina sul disco.
- A `8003h` si trovano `MOS1`, la versione maggiore e la minore. Una versione minore aggiunge servizi in fondo. Una maggiore può cambiare quelli esistenti.

## Servizi

| Nome | Indirizzo | Ingresso | Risultato |
|---|---|---|---|
| `OS_EXIT` | 8010h | | Non ritorna. |
| `OS_GETC` | 8013h | | `A` = byte ricevuto. Attende. Carry: errore di linea. |
| `OS_PUTC` | 8016h | `A` = byte | Conserva i registri. |
| `OS_PUTS` | 8019h | `HL` = testo terminato da zero | |
| `OS_KEY` | 801Ch | | `A` = 1 se c'è un byte in attesa, altrimenti 0. |
| `OS_GETLINE` | 801Fh | `HL` = buffer, `B` = dimensione | `B` = lunghezza. Ctrl-C: `E_BREAK`. |
| `OS_PUTDEC` | 8022h | `HL` = numero | |
| `OS_ARGS` | 8025h | | `HL` = argomenti. |
| `OS_OPEN` | 8028h | `HL` = nome | Un solo file in lettura. Aprirne un altro chiude il precedente. |
| `OS_READ` | 802Bh | `HL` = buffer, `BC` = dimensione | `BC` = byte letti, 0 alla fine. |
| `OS_CREATE` | 802Eh | `HL` = nome | Un solo file in scrittura. |
| `OS_WRITE` | 8031h | `HL` = dati, `BC` = dimensione | Dopo un errore di disco o di spazio il file è scartato. |
| `OS_CLOSE` | 8034h | | Pubblica il file scritto. |
| `OS_ABORT` | 8037h | | Scarta il file scritto. |
| `OS_DELETE` | 803Ah | `HL` = nome | |
| `OS_RENAME` | 803Dh | `HL` = nome attuale, `DE` = nuovo nome | |
| `OS_DIRENT` | 8040h | `A` = indice 0–62, `HL` = 32 byte | Voce della directory. Il byte 12 vale 0 se è libera. |
| `OS_STAT` | 8043h | `HL` = nome | `DEHL` = lunghezza in byte. |
| `OS_BGET` | 8046h | `A` = banco, `HL` = destinazione, `DE` = offset nel banco, `BC` = lunghezza | Copia dalla RAM bancata alla RAM fissa, da `8000h` in su. |
| `OS_BPUT` | 8049h | `A` = banco, `HL` = sorgente, `DE` = offset nel banco, `BC` = lunghezza | Copia dalla RAM fissa alla RAM bancata. |
| `OS_BANKS` | 804Ch | | `A` = numero di banchi da 32 KiB, `0` senza espansione. |

Versione 1.1. I tre servizi finali usano la RAM bancata opzionale della revisione B (vedi [HARDWARE.md](../HARDWARE.md)). `OS_BGET` e `OS_BPUT` restituiscono `E_SIZE` se `offset + lunghezza` supera 32768; una lunghezza zero non copia nulla. Un programma pensato per la 1.0 ignora questi servizi e continua a funzionare; `OS_BANKS` restituisce `0` quando l'espansione non è montata.

I nomi terminano con uno zero o uno spazio. L'ultimo settore di un file viene consegnato solo se il contenuto corrisponde al suo CRC, altrimenti `OS_READ` restituisce `E_CRC`. I byte consegnati dalle chiamate precedenti vanno allora scartati.

## Errori

| Codice | Nome | Significato |
|---|---|---|
| 1 | `E_NOFS` | Nessun volume valido. |
| 2 | `E_IO` | La carta non risponde o segnala un errore. |
| 3 | `E_NOTFOUND` | File o indice inesistente. |
| 4 | `E_EXISTS` | Nome già in uso. |
| 5 | `E_FULL` | Spazio contiguo esaurito. |
| 6 | `E_DIRFULL` | Directory piena. |
| 7 | `E_NAME` | Nome non valido. |
| 8 | `E_CRC` | Contenuto danneggiato. |
| 9 | `E_STATE` | File non aperto, o già aperto. |
| 10 | `E_SIZE` | Dimensione o numero non valido. |
| 11 | `E_BREAK` | Interrotto con Ctrl-C. |
| 12 | `E_LINK` | Trasferimento seriale fallito. |

## Memoria

| Intervallo | Uso |
|---|---|
| 8000h–97FFh | Kernel. |
| 9800h–9FFFh | Copia della directory. |
| A000h–E7FFh | Programma. |
| E800h–EFFFh | Pila del programma. |
| F000h–F7FFh | Variabili e buffer del kernel. |
| F800h–FFFFh | Pila del kernel. |
