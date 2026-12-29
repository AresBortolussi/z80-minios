# MiniFS 1

Formato del volume usato da MiniOS. I numeri a più byte sono little-endian. Un settore è di 512 byte. Ci sono due implementazioni indipendenti: `kernel/fs.asm` sullo Z80 e `tools/minifs.py` sul computer host.

## Disposizione

| Settori | Contenuto |
|---|---|
| 0 | Intestazione di avvio letta dalla ROM. |
| 1–16 | Kernel. |
| 17–31 | Riservati. |
| 32–35 | Directory, banco A: generazioni pari. |
| 36–39 | Directory, banco B: generazioni dispari. |
| da 40 | Contenuto dei file. |

Il volume arriva al massimo a 65535 settori, circa 32 MiB. Il resto di una carta più grande non viene usato.

## Directory

Ogni banco occupa 2048 byte: un'intestazione di 32 byte e 63 voci di 32 byte.

| Byte dell'intestazione | Significato |
|---|---|
| 0–3 | `MFS1` |
| 4–7 | Generazione, aumenta di uno a ogni modifica. |
| 8–9 | Settori totali del volume, contati dal settore 0. |
| 10–11 | CRC-16/CCITT-FALSE dei 2048 byte, calcolato con questo campo a zero. |
| 12–31 | Zero. |

| Byte della voce | Significato |
|---|---|
| 0–11 | Nome, riempito con zeri. |
| 12 | 1 se la voce è in uso, 0 se è libera. |
| 13 | Zero. |
| 14–15 | Primo settore. |
| 16–17 | Numero di settori. |
| 18–19 | Byte validi nell'ultimo settore, da 1 a 512. Zero se il file è vuoto. |
| 20–21 | CRC-16/CCITT-FALSE del contenuto. |
| 22–31 | Riservati. |

I nomi hanno da 1 a 12 caratteri tra `A–Z`, `0–9`, `-`, `_` e `.`. Il punto non può essere il primo. Le minuscole diventano maiuscole.

## Come si salva un file

1. Il nuovo contenuto va nella più grande area libera. La versione precedente resta dov'è.
2. Ogni settore viene riletto e confrontato.
3. Se la carta dichiara FLUSH CACHE, il comando svuota la sua memoria tampone.
4. La nuova directory viene scritta nel banco non in uso, poi riletta e svuotata allo stesso modo.

All'avvio vale il banco valido con la generazione più alta. Se l'alimentazione cade durante i passi 1–4 si ritrova la versione vecchia oppure la nuova, intera. Nessun passo sovrascrive la directory corrente o i file che descrive.

## Limiti

- Un file occupa settori contigui. Lo spazio libero può essere sufficiente nel totale ma diviso in aree troppo piccole.
- La garanzia dipende dalla carta: se conferma lo svuotamento senza eseguirlo, o danneggia settori vicini a quello scritto, serve una copia di riserva. Il CRC rivela il danno ma non lo ripara.
- La rilettura può arrivare dalla memoria tampone della carta. Da sola non dimostra che il dato sia permanente.
- Non ci sono sottocartelle, date o permessi.
