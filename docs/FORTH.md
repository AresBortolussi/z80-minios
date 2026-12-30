# Forth per MiniOS

`FORTH.COM` è un interprete Forth completo che gira come programma MiniOS,
nell'area applicativa `A000h–E7FFh`. Si avvia dalla shell con `FORTH` e si
esce con `BYE`.

```text
os> FORTH
MiniOS Forth 1.0
: QUADRATO DUP * ;
 ok
7 QUADRATO .
49  ok
BYE
os>
```

## Modello di esecuzione

L'interprete usa **codice a thread di subroutine** (subroutine-threaded):
una definizione con `:` compila una sequenza di istruzioni `call` terminate
da `ret`, e le primitive sono normali subroutine Z80. Non c'è un interprete
interno separato, quindi il codice compilato è direttamente eseguibile dalla
CPU.

| Risorsa | Uso |
|---|---|
| `IX` | Puntatore alla pila dei dati, decrescente. |
| `SP` | Pila di ritorno (la pila del programma MiniOS, `E800h–EFFFh`). |
| Dizionario | Cresce verso l'alto dalla fine dell'immagine. |
| Pila dei dati | Cresce verso il basso da `E800h`. |

Dizionario e pila dei dati condividono la stessa RAM e si avvicinano l'uno
all'altra: come nel resto di MiniOS non esiste protezione della memoria.
Un'intestazione di parola è `link (2) · flag (1) · nome e zero · campo codice`.
Il token di esecuzione di una parola è l'indirizzo del suo campo codice.

I numeri si interpretano nella base corrente (`BASE`, modificabile con
`DECIMAL` e `HEX`); un segno `-` iniziale indica un numero negativo. Le
parole sono riconosciute senza distinzione tra maiuscole e minuscole.

## Vocabolario

**Pila:** `DUP` `?DUP` `DROP` `SWAP` `OVER` `ROT` `NIP` `TUCK` `2DUP` `2DROP`
`DEPTH`

**Pila di ritorno:** `>R` `R>` `R@`

**Aritmetica:** `+` `-` `*` `/` `MOD` `/MOD` `1+` `1-` `2*` `2/` `NEGATE`
`ABS` `MIN` `MAX`

**Logica e confronto:** `AND` `OR` `XOR` `INVERT` `=` `<>` `<` `>` `U<` `0=`
`0<`. I confronti lasciano `0` (falso) oppure `-1` (vero).

**Memoria:** `@` `!` `C@` `C!` `+!` `HERE` `ALLOT` `,` `C,`

**Ingresso e uscita:** `EMIT` `KEY` `KEY?` `CR` `SPACE` `SPACES` `BL` `TYPE`
`COUNT` `.` `U.` `." testo"`

**Base numerica:** `BASE` `DECIMAL` `HEX`

**Definizione e compilazione:** `:` `;` `IMMEDIATE` `'` `[` `]` `LITERAL`
`CREATE` `VARIABLE` `CONSTANT` `RECURSE`

**Controllo di flusso:** `IF` `ELSE` `THEN` · `BEGIN` `UNTIL` `AGAIN` `WHILE`
`REPEAT` · `DO` `LOOP` `I`

**Commenti e stringhe:** `( ... )` `\ fino a fine riga` `.( ... )`
`." ... "` `CHAR` `[CHAR]`

**Sistema:** `WORDS` `EXECUTE` `STATE` `QUIT` `ABORT` `BYE` `INCLUDE nome`

## Esempi

```forth
: QUADRATO  DUP * ;
: FIB   DUP 2 < IF DROP 1 ELSE DUP 1- RECURSE SWAP 2 - RECURSE + THEN ;
10 FIB .                     \ 89

VARIABLE CONTA   0 CONTA !
: AVANTI   1 CONTA +! ;
AVANTI AVANTI   CONTA @ .    \ 2

: STELLE   0 DO 42 EMIT LOOP ;
5 STELLE                     \ *****

: CONTO-ALLA-ROVESCIA   BEGIN DUP . 1- DUP 0= UNTIL DROP ;
5 CONTO-ALLA-ROVESCIA        \ 5 4 3 2 1
```

## Limiti attuali

- Numeri interi a 16 bit con segno; nessuna doppia precisione né virgola.
- La divisione e i confronti con segno non gestiscono l'overflow di gamma
  completa (uso normale con numeri piccoli).
- `INCLUDE nome` carica ed esegue un file sorgente dal disco, riga per riga,
  così le definizioni si possono tenere in un file invece di riscriverle dalla
  console. Il caricamento non è annidabile: un file incluso non deve a sua
  volta chiamare `INCLUDE`.
- La pila di ritorno va tenuta bilanciata nella stessa riga quando si usano
  `>R` e `R>` in modalità interattiva.

Il comportamento è verificato in emulazione da `tests/test_forth.py`.
