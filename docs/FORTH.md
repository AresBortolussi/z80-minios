# Forth per MiniOS

`FORTH.COM` è un interprete e compilatore Forth a 16 bit scritto in assembly per MiniOS. Le definizioni diventano codice Z80 nativo: una serie di `call` che termina con `ret`.

```text
os> FORTH
MiniOS Forth 1.1
 ok
: QUADRATO DUP * ;
 ok
7 QUADRATO .
49  ok
BYE
os>
```

Un programma vero scritto in questo Forth è il [calendario con appuntamenti](https://github.com/AresBortolussi/z80-microsuite/blob/main/forth/cal.fth) della Micro Suite, che supera gli stessi test della versione in assembly.

## Avvio

| Comando | Effetto |
|---|---|
| `FORTH` | Apre la console. Si esce con `BYE` o Ctrl-C. |
| `FORTH FILE.FTH testo` | Interpreta prima il file. `ARGS` restituisce l'indirizzo di ` testo`. |
| `INCLUDE FILE.FTH` | Interpreta un file dalla console. |

Le righe di un file arrivano a 117 caratteri. Un file non può includerne un altro. Se una parola del file apre un altro file con `FOPEN`, la lettura del sorgente termina: il comando che avvia un programma va quindi in fondo.

## Vocabolario

| Gruppo | Parole |
|---|---|
| Pila | `DUP` `?DUP` `DROP` `SWAP` `OVER` `ROT` `NIP` `TUCK` `2DUP` `2DROP` `DEPTH` `.S` |
| Pila di ritorno | `>R` `R>` `R@` |
| Aritmetica | `+` `-` `*` `/` `MOD` `/MOD` `U/MOD` `1+` `1-` `2*` `2/` `NEGATE` `ABS` `MIN` `MAX` |
| Logica e confronti | `AND` `OR` `XOR` `INVERT` `=` `<>` `<` `>` `U<` `0=` `0<>` `0<` `0>` `WITHIN` `TRUE` `FALSE` |
| Memoria | `@` `!` `C@` `C!` `+!` `HERE` `ALLOT` `,` `C,` `CELLS` `CELL+` `MOVE` `FILL` `UNUSED` |
| Testo | `COUNT` `TYPE` `SCAN` `COMPARE` `CHAR` `[CHAR]` `BL` `S"` `Z"` `."` `.(` |
| Console | `EMIT` `KEY` `KEY?` `ACCEPT` `CR` `SPACE` `SPACES` `.` `U.` `.R` `U.R` |
| Basi | `BASE` `DECIMAL` `HEX` |
| Definizioni | `:` `;` `CONSTANT` `VARIABLE` `CREATE` `DOES>` `IMMEDIATE` `RECURSE` `EXIT` |
| Compilatore | `[` `]` `LITERAL` `POSTPONE` `COMPILE,` `'` `EXECUTE` `STATE` |
| Controllo | `IF` `ELSE` `THEN` `BEGIN` `UNTIL` `AGAIN` `WHILE` `REPEAT` `DO` `?DO` `LOOP` `+LOOP` `LEAVE` `UNLOOP` `I` `J` |
| File | `FOPEN` `FREAD` `FCREATE` `FWRITE` `FCLOSE` `FDELETE` |
| Banchi di RAM | `BANKS` `BANK@` `BANK!` |
| Sistema | `WORDS` `INCLUDE` `ARGS` `ABORT` `QUIT` `BYE` `(` `\` |

Differenze dallo standard da conoscere:

- `/`, `MOD` e `/MOD` arrotondano verso il basso: `-7 2 /` dà `-4` e `-7 2 MOD` dà `1`. Per valori senza segno si usa `U/MOD`.
- `S"` e `Z"` funzionano solo dentro una definizione. `Z"` lascia l'indirizzo di un testo terminato da zero, come lo vuole MiniOS.
- `ACCEPT ( indirizzo dimensione -- lunghezza )` conta anche lo zero finale nella dimensione e restituisce -1 dopo Ctrl-C.
- `.R` e `U.R` non aggiungono lo spazio finale.

### File e banchi

L'esito `ior` è 0 oppure un [codice di errore di MiniOS](ABI.md#errori).

| Parola | Pila |
|---|---|
| `FOPEN` | `( nome -- ior )` |
| `FREAD` | `( indirizzo dimensione -- letti ior )` |
| `FCREATE` | `( nome -- ior )` |
| `FWRITE` | `( indirizzo dimensione -- ior )` |
| `FCLOSE` | `( -- ior )` pubblica il file scritto |
| `FDELETE` | `( nome -- ior )` |
| `BANK@`, `BANK!` | `( indirizzo offset dimensione banco -- ior )` |

## Esempi

```forth
: FIB  DUP 2 < IF DROP 1 ELSE DUP 1- RECURSE SWAP 2 - RECURSE + THEN ;
10 FIB .                                  \ 89

: ARRAY  CREATE CELLS ALLOT  DOES> SWAP CELLS + ;
10 ARRAY VOTI   28 3 VOTI !   3 VOTI @ .   \ 28

: NOTA  Z" NOTA.TXT" FCREATE DROP  S" Ciao" FWRITE DROP  FCLOSE . ;
NOTA                                      \ 0
```

## Come funziona

| Risorsa | Uso |
|---|---|
| `SP` | Pila di ritorno, quella del programma: `E800h–EFFFh`. |
| `IX` | Pila dei dati, da `E800h` verso il basso. |
| Dizionario | Dalla fine del programma verso l'alto. |
| Pila dei cicli | Separata, fino a otto cicli annidati. |

Un'intestazione contiene il collegamento alla parola precedente, un byte di flag e il nome terminato da zero, poi il codice. Il token di esecuzione è l'indirizzo del codice.

Dopo ogni parola letta l'interprete controlla la pila dei dati e lo spazio libero. Divisione per zero, pila vuota, nomi oltre 31 caratteri, definizioni non bilanciate e memoria esaurita fermano la riga con un messaggio. Una definizione interrotta viene scartata.

## Limiti

- Il controllo della pila avviene tra una parola e l'altra della riga, non dentro una definizione in esecuzione. Come nel resto di MiniOS, `!` può scrivere ovunque.
- Un ciclo infinito si ferma solo con il reset.
- `>R` e `R>` devono bilanciarsi nella stessa riga o definizione.
- Nessuna aritmetica a 32 bit o in virgola mobile.

I test sono in [`tests/test_forth.py`](../tests/test_forth.py).
