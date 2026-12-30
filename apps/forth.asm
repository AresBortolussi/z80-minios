; FORTH: a subroutine-threaded Forth interpreter for MiniOS.
;
; Model
;   - Subroutine-threaded code (STC): a colon definition is a run of
;     `call <word>` ending in `ret`. Primitives are plain subroutines.
;   - IX  = data stack pointer, full descending; (IX+0)=low, (IX+1)=high.
;   - SP  = return stack (the MiniOS program stack at E800h..EFFFh).
;   - The dictionary grows up from the end of the image; the data stack
;     grows down from E800h. No memory protection, as elsewhere in MiniOS.
;
; A word header is:  dw link ; db flags ; db name,0 ; <code field>
; The execution token (xt) of a word is the address of its code field.
;
; FORTH            interactive; leave with BYE
; FORTH name text  interpret a file first; ARGS gives it the text

        include "../include/minios.inc"
        org APP_BASE

F_IMM   equ 1                   ; runs while compiling
F_COMP  equ 2                   ; only allowed while compiling
F_CTRL  equ F_IMM+F_COMP
TOK_MAX equ 31                  ; longest name or number
DSTACK_TOP equ $e800            ; IX starts here; first push lands at E7FEh

PREV = 0
        macro HEAD nm, fl
_h = $
        dw PREV
PREV = _h
        db fl
        db nm,0
        endm

; ---------------------------------------------------------------------------
; Entry and interpreter
; ---------------------------------------------------------------------------
start:
        ld (var_sp),sp
        ld ix,DSTACK_TOP
        ld hl,LATEST_INIT
        ld (var_latest),hl
        ld hl,end_of_image
        ld (var_cp),hl
        ld hl,banner
        call OS_PUTS
        call OS_ARGS            ; "name text": interpret the file
        ld (toinp),hl
        xor a
        ld bc,0
        cpir
        dec hl
        ld (tibend),hl
        call parse_word
        jr c,quit
        ld hl,(toinp)
        ld (var_args),hl
        call include_token
        call end_line

; Every error ends here: drop both stacks, any open definition and any file.
quit:
        ld sp,(var_sp)
        ld ix,DSTACK_TOP
        ld a,(def_open)
        or a
        jr z,.closed
        ld hl,(new_header)
        ld (var_cp),hl
.closed:
        xor a
        ld (def_open),a
        ld (var_state),a
        ld (inc_open),a
        ld hl,0
        ld (leaves),hl
        ld hl,loopstk
        ld (loopsp),hl
mainloop:
        call refill
        ret c                   ; Ctrl-C at the prompt -> back to the shell
        call interp_line
        call end_line
        jr mainloop

end_line:
        ld a,(var_state)
        or a
        ret nz                  ; a definition spans more lines: no ok yet
        ld hl,msg_ok
        jp OS_PUTS

; interpret the tokens of the current line, [toinp,tibend)
interp_line:
        call parse_word
        ret c
        call find_word
        jr c,.number
        ld a,(var_state)
        or a
        ld a,(found_flags)
        jr z,.interpreting
        and F_IMM
        jr nz,.execute
        ld hl,(found_cfa)
        call compile_call
        jr .checked
.interpreting:
        and F_COMP
        ld hl,msg_comp
        jp nz,error
.execute:
        ld hl,(found_cfa)
        call exec_xt
.checked:
        call check
        jr interp_line
.number:
        call parse_number
        ld de,msg_err
        jr c,.unknown
        ld a,(var_state)
        or a
        jr z,.push
        call compile_literal
        jr .checked
.push:
        call pushhl
        jr .checked
.unknown:
        ex de,hl

; HL = message. Shows the token being interpreted, then the message.
error:
        push hl
        call print_token
        pop hl
        call OS_PUTS
        jp quit

; Stop when the data stack is below its base or close to the dictionary.
check:
        push ix
        pop de
        ld hl,DSTACK_TOP
        or a
        sbc hl,de
        ld hl,msg_empty
        jr c,error
        ld hl,(var_cp)
        inc h                   ; keep 256 bytes free
        jr z,.full
        or a
        sbc hl,de
        ret c
.full:
        ld hl,msg_full
        jr error

exec_xt:
        jp (hl)                 ; run xt; its ret returns to exec_xt's caller

; ---------------------------------------------------------------------------
; Data stack helpers (IX)
; ---------------------------------------------------------------------------
pushhl:
        dec ix
        dec ix
        ld (ix+0),l
        ld (ix+1),h
        ret
pophl:
        ld l,(ix+0)
        ld h,(ix+1)
        inc ix
        inc ix
        ret
popde:
        ld e,(ix+0)
        ld d,(ix+1)
        inc ix
        inc ix
        ret

; ---------------------------------------------------------------------------
; Runtime helpers used by compiled code
; ---------------------------------------------------------------------------
do_lit:
        pop hl
        ld e,(hl)
        inc hl
        ld d,(hl)
        inc hl
        push hl
        ex de,hl
        jp pushhl
do_branch:
        pop hl
        ld e,(hl)
        inc hl
        ld d,(hl)
        ex de,hl
        jp (hl)
do_qbranch:
        call popde
        pop hl
        ld a,d
        or e
        jr nz,.cont
        ld e,(hl)
        inc hl
        ld d,(hl)
        ex de,hl
        jp (hl)
.cont:
        inc hl
        inc hl
        jp (hl)
do_const:
        pop hl
        ld e,(hl)
        inc hl
        ld d,(hl)
        ex de,hl
        jp pushhl
do_var:
        pop hl
        jp pushhl
do_dotq:
        pop hl
        ld b,(hl)
        inc hl
.pr:
        ld a,b
        or a
        jr z,.done
        ld a,(hl)
        call OS_PUTC
        inc hl
        dec b
        jr .pr
.done:
        inc hl
        jp (hl)
; Loop frames live on their own stack: limit, then index.
do_do:
        call pophl
        ex de,hl               ; DE = index
        call pophl             ; HL = limit
loop_open:
        push hl
        ld hl,(loopsp)
        ld bc,-loopstk_end
        add hl,bc
        ld hl,msg_loops
        jp c,error
        ld hl,(loopsp)
        pop bc
        ld (hl),c
        inc hl
        ld (hl),b
        inc hl
        ld (hl),e
        inc hl
        ld (hl),d
        inc hl
        ld (loopsp),hl
        ret
do_qdo:                         ; like do_do, but skip the loop when equal
        call pophl
        ex de,hl
        call pophl
        or a
        sbc hl,de
        jp z,do_branch
        add hl,de
        call loop_open
        pop hl
        inc hl
        inc hl
        jp (hl)
do_unloop:
        ld hl,(loopsp)
        ld de,-4
        add hl,de
        ld (loopsp),hl
        ret
do_ploop:
        call popde
        jr loop_step
do_loop:
        ld de,1
; The loop ends when the index crosses from limit-1 to limit in either
; direction, which is the signed overflow of (index - limit + 8000h) + step.
loop_step:
        ld hl,(loopsp)
        dec hl
        ld b,(hl)
        dec hl
        ld c,(hl)               ; BC = index
        push hl
        dec hl
        ld a,(hl)
        dec hl
        ld l,(hl)
        ld h,a                  ; HL = limit
        push de
        ex de,hl
        ld h,b
        ld l,c
        or a
        sbc hl,de
        ld a,h
        xor $80
        ld h,a
        pop de
        or a
        adc hl,de
        push af
        ld h,b
        ld l,c
        add hl,de
        ex de,hl                ; DE = new index
        pop af
        pop hl
        jp pe,.done
        ld (hl),e
        inc hl
        ld (hl),d
        jp do_branch
.done:
        call do_unloop
        pop hl
        inc hl
        inc hl
        jp (hl)
; Inline text: length byte, characters, zero.
do_squote:                      ; ( -- addr length )
        pop hl
        ld c,(hl)
        inc hl
        call pushhl
        ld b,0
        add hl,bc
        inc hl
        push hl
        ld h,b
        ld l,c
        jp pushhl
do_zquote:                      ; ( -- addr )
        pop hl
        ld c,(hl)
        inc hl
        call pushhl
        ld b,0
        add hl,bc
        inc hl
        jp (hl)
; DOES>: do_does runs in the defining word and points the new word at the
; code after itself; that code starts with a call to do_enter.
do_does:
        pop de
        ld hl,(last_cfa)
        inc hl
        ld (hl),e
        inc hl
        ld (hl),d
        ret
do_enter:
        pop de
        pop hl
        push de
        jp pushhl

; ---------------------------------------------------------------------------
; Primitives
; ---------------------------------------------------------------------------
        HEAD "DUP",0
w_dup:
        ld l,(ix+0)
        ld h,(ix+1)
        jp pushhl
        HEAD "?DUP",0
w_qdup:
        ld a,(ix+0)
        or (ix+1)
        ret z
        ld l,(ix+0)
        ld h,(ix+1)
        jp pushhl
        HEAD "DROP",0
w_drop:
        inc ix
        inc ix
        ret
        HEAD "SWAP",0
w_swap:
        ld l,(ix+0)
        ld h,(ix+1)
        ld a,(ix+2)
        ld (ix+0),a
        ld a,(ix+3)
        ld (ix+1),a
        ld (ix+2),l
        ld (ix+3),h
        ret
        HEAD "OVER",0
w_over:
        ld l,(ix+2)
        ld h,(ix+3)
        jp pushhl
        HEAD "ROT",0
w_rot:
        ld c,(ix+4)
        ld b,(ix+5)
        ld e,(ix+2)
        ld d,(ix+3)
        ld l,(ix+0)
        ld h,(ix+1)
        ld (ix+4),e
        ld (ix+5),d
        ld (ix+2),l
        ld (ix+3),h
        ld (ix+0),c
        ld (ix+1),b
        ret
        HEAD "NIP",0
w_nip:
        call pophl
        inc ix
        inc ix
        jp pushhl
        HEAD "TUCK",0
w_tuck:
        call pophl
        call popde
        push hl
        call pushhl
        ex de,hl
        call pushhl
        pop hl
        jp pushhl
        HEAD "2DUP",0
w_2dup:
        ld l,(ix+2)
        ld h,(ix+3)
        call pushhl
        ld l,(ix+2)
        ld h,(ix+3)
        jp pushhl
        HEAD "2DROP",0
w_2drop:
        ld de,4
        add ix,de
        ret
        HEAD "DEPTH",0
w_depth:
        ld hl,DSTACK_TOP
        push ix
        pop de
        or a
        sbc hl,de
        sra h
        rr l
        jp pushhl
        HEAD ">R",0
w_tor:
        pop de
        call pophl
        push hl
        push de
        ret
        HEAD "R>",0
w_fromr:
        pop de
        pop hl
        push de
        jp pushhl
        HEAD "R@",0
w_rat:
        pop de
        pop hl
        push hl
        push de
        jp pushhl

        HEAD "+",0
w_add:
        call popde
        call pophl
        add hl,de
        jp pushhl
        HEAD "-",0
w_sub:
        call popde
        call pophl
        or a
        sbc hl,de
        jp pushhl
        HEAD "1+",0
w_1plus:
        inc (ix+0)
        ret nz
        inc (ix+1)
        ret
        HEAD "1-",0
w_1minus:
        ld l,(ix+0)
        ld h,(ix+1)
        dec hl
        ld (ix+0),l
        ld (ix+1),h
        ret
        HEAD "2*",0
w_2star:
        ld l,(ix+0)
        ld h,(ix+1)
        add hl,hl
        ld (ix+0),l
        ld (ix+1),h
        ret
        HEAD "2/",0
w_2slash:
        ld h,(ix+1)
        ld l,(ix+0)
        sra h
        rr l
        ld (ix+0),l
        ld (ix+1),h
        ret
        HEAD "NEGATE",0
w_negate:
        call pophl
        ex de,hl
        ld hl,0
        or a
        sbc hl,de
        jp pushhl
        HEAD "ABS",0
w_abs:
        ld a,(ix+1)
        or a
        ret p
        call pophl
        ex de,hl
        ld hl,0
        or a
        sbc hl,de
        jp pushhl
        HEAD "AND",0
w_and:
        call popde
        call pophl
        ld a,l
        and e
        ld l,a
        ld a,h
        and d
        ld h,a
        jp pushhl
        HEAD "OR",0
w_or:
        call popde
        call pophl
        ld a,l
        or e
        ld l,a
        ld a,h
        or d
        ld h,a
        jp pushhl
        HEAD "XOR",0
w_xor:
        call popde
        call pophl
        ld a,l
        xor e
        ld l,a
        ld a,h
        xor d
        ld h,a
        jp pushhl
        HEAD "INVERT",0
w_invert:
        ld a,(ix+0)
        cpl
        ld (ix+0),a
        ld a,(ix+1)
        cpl
        ld (ix+1),a
        ret
        HEAD "*",0
w_star:
        call popde
        call pophl
        push bc
        ld b,h
        ld c,l
        ld hl,0
        ld a,16
.ml:
        add hl,hl
        sla c
        rl b
        jr nc,.sk
        add hl,de
.sk:
        dec a
        jr nz,.ml
        pop bc
        jp pushhl
        HEAD "/MOD",0
w_slashmod:                     ; ( a b -- remainder quotient ) floored
        call sdiv
        call pushhl
        ld h,b
        ld l,c
        jp pushhl
        HEAD "/",0
w_slash:
        call sdiv
        ld h,b
        ld l,c
        jp pushhl
        HEAD "MOD",0
w_mod:
        call sdiv
        jp pushhl
        HEAD "U/MOD",0
w_uslashmod:
        call popde
        call pophl
        call udiv
        call pushhl
        ld h,b
        ld l,c
        jp pushhl

        HEAD "=",0
w_eq:
        call popde
        call pophl
        or a
        sbc hl,de
        jp hl_to_flag_z
        HEAD "<>",0
w_ne:
        call popde
        call pophl
        or a
        sbc hl,de
        jp hl_to_flag_nz
        HEAD "<",0
w_lt:
        call popde
        call pophl
        call less
        jp c_to_flag
        HEAD ">",0
w_gt:
        call pophl
        call popde
        call less
        jp c_to_flag
        HEAD "U<",0
w_ult:
        call popde
        call pophl
        or a
        sbc hl,de
        jp c_to_flag
        HEAD "0=",0
w_zeq:
        ld a,(ix+0)
        or (ix+1)
        inc ix
        inc ix
        jp a_to_flag_z
        HEAD "0<",0
w_zlt:
        ld a,(ix+1)
        inc ix
        inc ix
        add a,a
        jp c_to_flag
        HEAD "0<>",0
w_zne:
        call pophl
        jp hl_to_flag_nz
        HEAD "0>",0
w_zgt:
        call popde
        ld hl,0
        call less
        jp c_to_flag
        HEAD "MIN",0
w_min:
        call popde
        call pophl
        push hl
        call less
        pop hl
        jr c,.keep
        ex de,hl
.keep:
        jp pushhl
        HEAD "MAX",0
w_max:
        call popde
        call pophl
        push hl
        call less
        pop hl
        jr nc,.keep
        ex de,hl
.keep:
        jp pushhl
        HEAD "WITHIN",0
w_within:                       ; ( n low high -- flag ) low <= n < high
        call popde              ; high
        call pophl              ; low
        ex de,hl
        or a
        sbc hl,de               ; high - low
        push hl
        call pophl
        or a
        sbc hl,de               ; n - low
        pop de
        or a
        sbc hl,de
        jp c_to_flag
        HEAD "TRUE",0
w_true:
        ld hl,$ffff
        jp pushhl
        HEAD "FALSE",0
w_false:
        ld hl,0
        jp pushhl

        HEAD "@",0
w_fetch:
        call pophl
        ld e,(hl)
        inc hl
        ld d,(hl)
        ex de,hl
        jp pushhl
        HEAD "!",0
w_store:
        call pophl
        call popde
        ld (hl),e
        inc hl
        ld (hl),d
        ret
        HEAD "C@",0
w_cfetch:
        call pophl
        ld l,(hl)
        ld h,0
        jp pushhl
        HEAD "C!",0
w_cstore:
        call pophl
        call popde
        ld (hl),e
        ret
        HEAD "+!",0
w_plusstore:
        call pophl
        call popde
        ld a,(hl)
        add a,e
        ld (hl),a
        inc hl
        ld a,(hl)
        adc a,d
        ld (hl),a
        ret
        HEAD "CELLS",0
w_cells:
        jp w_2star
        HEAD "CELL+",0
w_cellplus:
        call w_1plus
        jp w_1plus
        HEAD "MOVE",0
w_move:                         ; ( from to bytes -- ) overlap is safe
        call pophl
        ld b,h
        ld c,l
        call popde
        call pophl
        ld a,b
        or c
        ret z
        or a
        sbc hl,de
        add hl,de
        jr c,.down              ; from < to: copy backwards
        ldir
        ret
.down:
        add hl,bc
        dec hl
        ex de,hl
        add hl,bc
        dec hl
        ex de,hl
        lddr
        ret
        HEAD "FILL",0
w_fill:                         ; ( addr bytes char -- )
        call pophl
        ld a,l
        call popde
        ld b,d
        ld c,e
        call pophl
        ld d,a
.next:
        ld a,b
        or c
        ret z
        ld (hl),d
        inc hl
        dec bc
        jr .next
        HEAD "SCAN",0
w_scan:                         ; ( addr n char -- addr' n' ) stop at char or end
        call pophl
        ld a,l
        call pophl
        ld b,h
        ld c,l
        call pophl
        inc b
        dec b
        jr nz,.search
        inc c
        dec c
        jr z,.end
.search:
        cpir
        jr nz,.end
        dec hl
        inc bc
.end:
        push bc
        call pushhl
        pop hl
        jp pushhl
        HEAD "COMPARE",0
w_compare:                      ; ( a1 n1 a2 n2 -- -1 | 0 | 1 )
        call pophl
        push hl                 ; n2
        call popde              ; a2
        call pophl
        ld b,h
        ld c,l                  ; n1
        call pophl              ; a1
        ex (sp),hl              ; HL = n2, stack = a1
.next:
        ld a,h
        or l
        jr z,.second_ended
        ld a,b
        or c
        jr z,.less
        dec hl
        dec bc
        ex (sp),hl
        ld a,(de)
        cp (hl)
        inc de
        inc hl
        ex (sp),hl
        jr z,.next
        jr nc,.less             ; second character is larger
.greater:
        pop hl
        ld hl,1
        jp pushhl
.less:
        pop hl
        jp w_true
.second_ended:
        ld a,b
        or c
        jr nz,.greater
        pop hl
        jp w_false
        HEAD "UNUSED",0
w_unused:
        push ix
        pop hl
        ld de,(var_cp)
        or a
        sbc hl,de
        dec h
        jp pushhl
        HEAD "HERE",0
w_here:
        ld hl,(var_cp)
        jp pushhl
        HEAD "ALLOT",0
w_allot:
        call popde
        ld hl,(var_cp)
        add hl,de
        jr nc,.set
        bit 7,d                 ; a carry is normal only when giving memory back
        jp z,check.full
.set:
        ld (var_cp),hl
        ret
        HEAD ",",0
w_comma:
        call pophl
        jp comma_hl
        HEAD "C,",0
w_ccomma:
        call pophl
        ld a,l
        jp ccomma_a

        HEAD "EMIT",0
w_emit:
        call pophl
        ld a,l
        jp OS_PUTC
        HEAD "KEY",0
w_key:
        call OS_GETC
        ld l,a
        ld h,0
        jp pushhl
        HEAD "KEY?",0
w_keyq:
        call OS_KEY
        or a
        jp a_to_flag_nz
        HEAD "CR",0
w_cr:
        ld a,13
        call OS_PUTC
        ld a,10
        jp OS_PUTC
        HEAD "SPACE",0
w_space:
        ld a,' '
        jp OS_PUTC
        HEAD "SPACES",0
w_spaces:
        call pophl
.lp:
        ld a,h
        or l
        ret z
        dec hl
        push hl
        ld a,' '
        call OS_PUTC
        pop hl
        jr .lp
        HEAD "BL",0
w_bl:
        ld hl,32
        jp pushhl
        HEAD "TYPE",0
w_type:
        call pophl
        ex de,hl
        call pophl
.lp:
        ld a,d
        or e
        ret z
        ld a,(hl)
        push hl
        push de
        call OS_PUTC
        pop de
        pop hl
        inc hl
        dec de
        jr .lp
        HEAD "COUNT",0
w_count:
        call pophl
        ld c,(hl)
        inc hl
        call pushhl
        ld l,c
        ld h,0
        jp pushhl
        HEAD ".",0
w_dot:
        call pophl
        call print_signed
        ld a,' '
        jp OS_PUTC
        HEAD "U.",0
w_udot:
        call pophl
        call print_unsigned
        ld a,' '
        jp OS_PUTC

        HEAD ".R",0
w_dotr:                         ; ( n width -- ) right-aligned
        call popde
        call pophl
        push de
        call signed_digits
        jr dot_field
        HEAD "U.R",0
w_udotr:
        call popde
        call pophl
        push de
        call unsigned_digits
dot_field:                      ; DE = first digit, stack = width
        ld hl,numbuf_end
        or a
        sbc hl,de               ; HL = length
        pop bc
        push de
        ld d,b
        ld e,c
.pad:
        push hl
        or a
        sbc hl,de
        pop hl
        jr nc,.show
        ld a,' '
        call OS_PUTC
        inc hl
        jr .pad
.show:
        pop de
        jp put_digits
        HEAD ".S",0
w_dots:
        ld hl,DSTACK_TOP
.next:
        push ix
        pop de
        or a
        sbc hl,de
        add hl,de
        ret z
        ret c
        dec hl
        ld d,(hl)
        dec hl
        ld e,(hl)
        push hl
        ex de,hl
        call print_signed
        ld a,' '
        call OS_PUTC
        pop hl
        jr .next

; ---- console lines, files and banked memory ----
; ior is 0 on success, otherwise a MiniOS error code.
        HEAD "ACCEPT",0
w_accept:                       ; ( addr size -- length ) -1 after Ctrl-C
        call popde
        call pophl
        ld b,e
        call OS_GETLINE
        ld l,b
        ld h,0
        jp nc,pushhl
        ld hl,$ffff
        jp pushhl
        HEAD "ARGS",0
w_args:                         ; ( -- z-addr ) text after the file name
        ld hl,(var_args)
        jp pushhl
        HEAD "FOPEN",0
w_fopen:                        ; ( z-addr -- ior )
        xor a
        ld (inc_open),a         ; the source file is closed by this
        call pophl
        call OS_OPEN
        jr push_ior
        HEAD "FREAD",0
w_fread:                        ; ( addr size -- bytes ior )
        call pophl
        ld b,h
        ld c,l
        call pophl
        call OS_READ
        jr nc,.count
        ld bc,0
.count:
        push af
        ld h,b
        ld l,c
        call pushhl
        pop af
        jr push_ior
        HEAD "FCREATE",0
w_fcreate:                      ; ( z-addr -- ior )
        call pophl
        call OS_CREATE
        jr push_ior
        HEAD "FWRITE",0
w_fwrite:                       ; ( addr size -- ior )
        call pophl
        ld b,h
        ld c,l
        call pophl
        call OS_WRITE
        jr push_ior
        HEAD "FCLOSE",0
w_fclose:                       ; ( -- ior ) publish the file being written
        call OS_CLOSE
        jr push_ior
        HEAD "FDELETE",0
w_fdelete:                      ; ( z-addr -- ior )
        call pophl
        call OS_DELETE
push_ior:
        ld hl,0
        jp nc,pushhl
        ld l,a
        jp pushhl
        HEAD "BANKS",0
w_banks:
        call OS_BANKS
        ld l,a
        ld h,0
        jp pushhl
        HEAD "BANK@",0
w_bankfetch:                    ; ( addr offset size bank -- ior )
        call bank_args
        call OS_BGET
        jr push_ior
        HEAD "BANK!",0
w_bankstore:                    ; ( addr offset size bank -- ior )
        call bank_args
        call OS_BPUT
        jr push_ior
bank_args:
        call pophl
        ld a,l
        call pophl
        ld b,h
        ld c,l
        call popde
        jp pophl

        HEAD "BASE",0
w_basew:
        ld hl,var_base
        jp pushhl
        HEAD "HEX",0
w_hex:
        ld hl,16
        ld (var_base),hl
        ret
        HEAD "DECIMAL",0
w_decimal:
        ld hl,10
        ld (var_base),hl
        ret
        HEAD "STATE",0
w_statew:
        ld hl,var_state
        jp pushhl
        HEAD "EXECUTE",0
w_execute:
        call pophl
        jp (hl)
        HEAD "BYE",0
w_bye:
        jp OS_EXIT
        HEAD "WORDS",0
w_words:
        ld hl,(var_latest)
.lp:
        ld a,h
        or l
        ret z
        push hl
        inc hl
        inc hl
        inc hl
        call OS_PUTS
        ld a,' '
        call OS_PUTC
        pop hl
        ld e,(hl)
        inc hl
        ld d,(hl)
        ex de,hl
        jr .lp

; ---- compiler and defining words ----
        HEAD ":",0
w_colon:
        ld a,(def_open)
        or a
        ld hl,msg_unfinished
        jp nz,error
        ld hl,(var_latest)
        push hl
        call make_header
        pop hl
        ld (var_latest),hl      ; hidden until ";" succeeds
        ld (def_ix),ix
        ld a,1
        ld (def_open),a
        ld (var_state),a
        ret
        HEAD "RECURSE",F_CTRL
w_recurse:
        ld hl,(last_cfa)
        jp compile_call
        HEAD "EXIT",F_CTRL
w_exit:
        ld a,$c9
        jp ccomma_a
        HEAD ";",F_CTRL
w_semi:
        ld hl,(def_ix)
        push ix
        pop de
        or a
        sbc hl,de
        ld hl,msg_unbalanced
        jp nz,error
        ld a,(def_open)
        or a
        jr z,.state
        ld a,$c9
        call ccomma_a
        ld hl,(new_header)
        ld (var_latest),hl
.state:
        xor a
        ld (def_open),a
        ld (var_state),a
        ret
        HEAD "COMPILE,",0
w_compilecomma:
        call pophl
        jp compile_call
        HEAD "POSTPONE",F_CTRL
w_postpone:
        call find_next
        ld hl,(found_cfa)
        ld a,(found_flags)
        and F_IMM
        jp nz,compile_call
        call compile_literal
        ld hl,w_compilecomma
        jp compile_call
        HEAD "DOES>",F_CTRL
w_does:
        ld hl,do_does
        call compile_call
        ld hl,do_enter
        jp compile_call
        HEAD "IMMEDIATE",0
w_immediate:
        ld hl,(var_latest)
        inc hl
        inc hl
        ld a,(hl)
        or F_IMM
        ld (hl),a
        ret
        HEAD "'",0
w_tick:
        call find_next
        ld hl,(found_cfa)
        jp pushhl
        HEAD "[",F_IMM
w_lbrac:
        xor a
        ld (var_state),a
        ret
        HEAD "]",0
w_rbrac:
        ld a,1
        ld (var_state),a
        ret
        HEAD "LITERAL",F_CTRL
w_literal:
        call pophl
        jp compile_literal
        HEAD "CONSTANT",0
w_constant:
        call make_header
        ld hl,do_const
        call compile_call
        call pophl
        jp comma_hl
        HEAD "VARIABLE",0
w_variable:
        call make_header
        ld hl,do_var
        call compile_call
        ld hl,0
        jp comma_hl
        HEAD "CREATE",0
w_create:
        call make_header
        ld hl,do_var
        jp compile_call

; ---- control flow (immediate) ----
        HEAD "IF",F_CTRL
w_if:
        ld hl,do_qbranch
        call compile_call
        ld hl,(var_cp)
        call pushhl
        ld hl,0
        jp comma_hl
        HEAD "ELSE",F_CTRL
w_else:
        ld hl,do_branch
        call compile_call
        ld hl,(var_cp)
        ex de,hl               ; de = new placeholder
        ld hl,0
        call comma_hl
        call pophl             ; old IF placeholder
        push de
        call patch_here
        pop hl
        jp pushhl
        HEAD "THEN",F_CTRL
w_then:
        call pophl
        jp patch_here
        HEAD "BEGIN",F_CTRL
w_begin:
        ld hl,(var_cp)
        jp pushhl
        HEAD "AGAIN",F_CTRL
w_again:
        ld hl,do_branch
        call compile_call
        call pophl
        jp comma_hl
        HEAD "UNTIL",F_CTRL
w_until:
        ld hl,do_qbranch
        call compile_call
        call pophl
        jp comma_hl
        HEAD "WHILE",F_CTRL
w_while:
        ld hl,do_qbranch
        call compile_call
        call pophl              ; begin target
        ld de,(var_cp)          ; placeholder address
        push de
        call pushhl             ; push begin back under placeholder
        ld hl,0
        call comma_hl
        pop hl
        jp pushhl               ; placeholder on top
        HEAD "REPEAT",F_CTRL
w_repeat:
        ld hl,do_branch
        call compile_call
        call pophl              ; placeholder (while)
        call popde              ; begin target
        push hl
        ex de,hl
        call comma_hl           ; branch target = begin
        pop hl
        jp patch_here
; DO leaves the outer list of LEAVE targets and the address of the loop body.
        HEAD "DO",F_CTRL
w_do:
        ld hl,do_do
        call compile_call
        ld de,0
        jr do_common
        HEAD "?DO",F_CTRL
w_qdo:
        ld hl,do_qdo
        call compile_call
        ld de,(var_cp)
        ld hl,0
        call comma_hl
do_common:
        ld hl,(leaves)
        ld (leaves),de
        call pushhl
        ld hl,(var_cp)
        jp pushhl
        HEAD "LOOP",F_CTRL
w_loop:
        ld hl,do_loop
        jr loop_common
        HEAD "+LOOP",F_CTRL
w_ploop:
        ld hl,do_ploop
loop_common:
        call compile_call
        call pophl
        call comma_hl
        ld hl,(leaves)
.patch:                         ; each target holds the address of the next
        ld a,h
        or l
        jr z,.patched
        ld e,(hl)
        inc hl
        ld d,(hl)
        push de
        dec hl
        call patch_here
        pop hl
        jr .patch
.patched:
        call pophl
        ld (leaves),hl
        ret
        HEAD "LEAVE",F_CTRL
w_leave:
        ld hl,do_unloop
        call compile_call
        ld hl,do_branch
        call compile_call
        ld de,(var_cp)
        ld hl,(leaves)
        ld (leaves),de
        jp comma_hl
        HEAD "UNLOOP",F_COMP
w_unloop:
        jp do_unloop
        HEAD "J",0
w_j:
        ld hl,(loopsp)
        ld de,-6
        add hl,de
        ld e,(hl)
        inc hl
        ld d,(hl)
        ex de,hl
        jp pushhl
        HEAD "I",0
w_i:
        ld hl,(loopsp)
        dec hl
        dec hl
        ld e,(hl)
        inc hl
        ld d,(hl)
        ex de,hl
        jp pushhl

; ---- comments and strings ----
        HEAD "(",F_IMM
w_paren:
        jp skip_to_paren
        HEAD ".(",F_IMM
w_dotparen:
        jp print_to_paren
        HEAD "CHAR",0
w_char:
        call next_name
        ld a,(tokbuf)
        ld l,a
        ld h,0
        jp pushhl
        HEAD "[CHAR]",F_CTRL
w_bchar:
        call w_char
        jp w_literal
        HEAD "QUIT",0
w_quit:
        jp quit
        HEAD "ABORT",0
w_abort:
        jp quit
        HEAD "INCLUDE",0
w_include:
        call next_name
include_token:                  ; interpret the file named by the token
        ld a,(inc_open)
        or a
        ld hl,msg_nested
        jp nz,error
        ld hl,tokbuf            ; zero-terminated by parse_word
        call OS_OPEN
        ld hl,msg_err
        jp c,error
        xor a
        ld (src_left),a
        inc a
        ld (inc_open),a
        ld hl,(toinp)           ; continue this line afterwards
        push hl
        ld hl,(tibend)
        push hl
.line:
        call read_file_line
        jr c,.end
        call interp_line
        jr .line
.end:
        xor a
        ld (inc_open),a
        pop hl
        ld (tibend),hl
        pop hl
        ld (toinp),hl
        ret

; "\" line comment (immediate) -- header written out because the name is awkward.
_h = $
        dw PREV
PREV = _h
        db F_IMM
        db $5c,0
w_backslash:
        ld hl,(tibend)
        ld (toinp),hl
        ret

; ." inline string (immediate) -- header written out for the awkward name.
_h = $
        dw PREV
PREV = _h
        db F_IMM
        db $2e,$22,0
w_dotquote:
        ld a,(var_state)
        or a
        ld hl,do_dotq
        jr nz,compile_text
        call next_src_char      ; the blank after ."
.now:
        call next_src_char
        ret c
        cp '"'
        ret z
        call OS_PUTC
        jr .now

; S" ( -- addr length ) and Z" ( -- z-addr ), only inside definitions.
_h = $
        dw PREV
PREV = _h
        db F_CTRL
        db "S",$22,0
w_squote:
        ld hl,do_squote
        jr compile_text
_h = $
        dw PREV
PREV = _h
        db F_CTRL
        db "Z",$22,0
w_zquote:
        ld hl,do_zquote
; Compile a call to HL and the text up to the next quote.
compile_text:
        call compile_call
        call next_src_char      ; the blank after the word
        ld hl,(var_cp)
        push hl
        xor a
        call ccomma_a
        ld b,0
.next:
        call next_src_char
        jr c,.end
        cp '"'
        jr z,.end
        call ccomma_a
        inc b
        jr .next
.end:
        pop hl
        ld (hl),b
        xor a
        jp ccomma_a

LATEST_INIT equ PREV

; ---------------------------------------------------------------------------
; Support routines (not Forth words)
; ---------------------------------------------------------------------------
ccomma_a:
        push hl
        ld hl,(var_cp)
        ld (hl),a
        inc hl
        ld (var_cp),hl
        pop hl
        ret
comma_hl:
        push de
        ld de,(var_cp)
        ld a,l
        ld (de),a
        inc de
        ld a,h
        ld (de),a
        inc de
        ld (var_cp),de
        pop de
        ret
compile_call:
        push hl
        ld a,$cd
        call ccomma_a
        pop hl
        jp comma_hl
compile_literal:                ; HL = value
        push hl
        ld hl,do_lit
        call compile_call
        pop hl
        jr comma_hl
patch_here:
        ld de,(var_cp)
        ld (hl),e
        inc hl
        ld (hl),d
        ret
; Header for the next name; the dictionary pointer stays on its code field.
make_header:
        call next_name
        ld hl,(var_cp)
        ld (new_header),hl
        ld hl,(var_latest)
        call comma_hl
        xor a
        call ccomma_a
        call copy_token_name
        ld hl,(var_cp)
        ld (last_cfa),hl
        ld hl,(new_header)
        ld (var_latest),hl
        ret
next_name:                      ; the next token, which must exist
        call parse_word
        ret nc
        ld hl,msg_name
        jp error
find_next:                      ; the next token, which must be a known word
        call next_name
        call find_word
        ret nc
        ld hl,msg_err
        jp error
copy_token_name:                ; in upper case, with its zero
        ld hl,tokbuf
.next:
        ld a,(hl)
        inc hl
        call upper
        call ccomma_a
        or a
        jr nz,.next
        ret

refill:
        ld hl,tib
        ld b,TIB_SIZE
        call OS_GETLINE
        ret c
        ld a,b
        ld c,a
        ld b,0
        ld hl,tib
        add hl,bc
        ld (tibend),hl
        ld hl,tib
        ld (toinp),hl
        or a
        ret

; Read one line of the source file into fib. Carry at the end of the file, or
; when a word in the file opened another one.
read_file_line:
        ld a,(inc_open)
        or a
        scf
        ret z
        ld de,fib
.next:
        ld a,(src_left)
        or a
        jr nz,.buffered
        push de
        ld hl,srcbuf
        ld (src_ptr),hl
        ld bc,SRC_SIZE
        call OS_READ
        pop de
        ld hl,msg_read
        jp c,error
        ld a,c
        or a
        jr z,.eof
.buffered:
        dec a
        ld (src_left),a
        ld hl,(src_ptr)
        ld a,(hl)
        inc hl
        ld (src_ptr),hl
        cp 10
        jr z,.line
        ld (de),a               ; a CR counts as a blank
        inc de
        ld hl,fib+TIB_SIZE
        or a
        sbc hl,de
        jr nz,.next
        ld hl,msg_long
        jp error
.eof:
        ld hl,fib
        or a
        sbc hl,de
        scf
        ret z                   ; nothing after the last line end
.line:
        ld (tibend),de
        ld hl,fib
        ld (toinp),hl
        or a
        ret

; parse one blank-delimited token into tokbuf/toklen; CF set at end of line.
parse_word:
        ld hl,(toinp)
        ld de,(tibend)
.skip:
        call hl_eq_de
        jr z,.none
        ld a,(hl)
        cp ' '+1
        jr nc,.start
        inc hl
        jr .skip
.start:
        ld bc,tokbuf
.collect:
        call hl_eq_de
        jr z,.endtok
        ld a,(hl)
        cp ' '+1
        jr c,.endtok
        ld a,c
        cp low (tokbuf+TOK_MAX)
        jr z,.long
        ld a,(hl)
        ld (bc),a
        inc bc
        inc hl
        jr .collect
.endtok:
        ld (toinp),hl
        xor a
        ld (bc),a
        call .length
        or a
        ret
.length:
        ld h,b
        ld l,c
        ld de,tokbuf
        or a
        sbc hl,de
        ld a,l
        ld (toklen),a
        ret
.long:
        call .length
        ld hl,msg_toolong
        jp error
.none:
        ld (toinp),hl
        scf
        ret

next_src_char:
        ld hl,(toinp)
        ld de,(tibend)
        call hl_eq_de
        jr z,.end
        ld a,(hl)
        inc hl
        ld (toinp),hl
        or a
        ret
.end:
        scf
        ret

skip_to_paren:
        call next_src_char
        ret c
        cp ')'
        jr nz,skip_to_paren
        ret
print_to_paren:
        call next_src_char
        ret c
        cp ')'
        ret z
        call OS_PUTC
        jr print_to_paren

; Z set if HL==DE; preserves HL, DE.
hl_eq_de:
        ld a,h
        cp d
        ret nz
        ld a,l
        cp e
        ret

; Dictionary search -> found_cfa/found_flags, carry clear on success.
; Names are stored in upper case, so only the token has to be folded.
find_word:
        ld hl,tokbuf
        ld de,folded
.fold:
        ld a,(hl)
        call upper
        ld (de),a
        inc hl
        inc de
        or a
        jr nz,.fold
        ld a,(folded)
        ld c,a                  ; first character, to reject most names at once
        ld hl,(var_latest)
.word:
        ld a,h
        or l
        scf
        ret z
        ld e,(hl)
        inc hl
        ld d,(hl)               ; DE = previous word
        inc hl
        ld b,(hl)               ; B = flags
        inc hl
        ld a,(hl)
        cp c
        jr z,.compare
.different:
        ex de,hl
        jr .word
.compare:
        push de
        ld de,folded
.next:
        ld a,(de)
        cp (hl)
        jr nz,.no
        inc de
        inc hl
        or a
        jr nz,.next
        pop de
        ld (found_cfa),hl       ; just past the zero
        ld a,b
        ld (found_flags),a
        or a
        ret
.no:
        pop de
        jr .different

upper:
        cp 'a'
        ret c
        cp 'z'+1
        ret nc
        sub 32
        ret

; number parse: tokbuf/toklen -> HL, CF clear on success
parse_number:
        ld a,(toklen)
        or a
        jr z,.fail
        ld hl,tokbuf
        ld b,a
        ld de,0
        ld a,(hl)
        cp '-'
        jr nz,.loop
        inc hl
        dec b
        jr z,.fail
.nloop:
        ld a,(hl)
        call digit
        jr c,.fail
        push hl
        call acc_mul_add
        pop hl
        inc hl
        dec b
        jr nz,.nloop
        ld hl,0
        or a
        sbc hl,de
        or a
        ret
.loop:
        ld a,(hl)
        call digit
        jr c,.fail
        push hl
        call acc_mul_add
        pop hl
        inc hl
        dec b
        jr nz,.loop
        ex de,hl
        or a
        ret
.fail:
        scf
        ret

; A = ascii digit -> A = value, CF set if not a valid digit in BASE.
digit:
        call upper
        cp '0'
        jr c,.no
        cp '9'+1
        jr c,.d09
        cp 'A'
        jr c,.no
        cp 'Z'+1
        jr nc,.no
        sub 'A'-10
        jr .chk
.d09:
        sub '0'
.chk:
        push hl
        ld hl,(var_base)
        cp l
        pop hl
        jr nc,.no
        or a
        ret
.no:
        scf
        ret

; DE = DE*base + A
acc_mul_add:
        ld c,a
        push bc
        ld a,(var_base)
        ld l,a
        ld h,0
        ex de,hl               ; HL=acc, DE=base
        ld b,h
        ld c,l                 ; BC=acc
        ld hl,0
        ld a,16
.ml:
        add hl,hl
        sla c
        rl b
        jr nc,.sk
        add hl,de
.sk:
        dec a
        jr nz,.ml              ; HL = acc*base
        pop bc                 ; restore digit in C
        ld e,c
        ld d,0
        add hl,de
        ex de,hl               ; DE = new acc
        ret

; ---- arithmetic ----
; Carry when HL < DE, both signed.
less:
        or a
        sbc hl,de
        ld a,h
        jp po,.sign
        xor $80
.sign:
        rla
        ret

; ( a b -- ) floored division: BC = quotient, HL = remainder with b's sign.
sdiv:
        call popde
        call pophl
        ld a,d
        push af                 ; sign of b
        xor h
        push af                 ; signs differ
        call absolute
        ex de,hl
        call absolute
        ex de,hl
        call udiv
        pop af
        jp p,.signed
        ld a,h
        or l
        jr z,.negate
        inc bc
        ex de,hl
        or a
        sbc hl,de               ; |b| - remainder
.negate:
        xor a
        sub c
        ld c,a
        sbc a,a
        sub b
        ld b,a
.signed:
        pop af
        rla
        ret nc
negate_hl:
        xor a
        sub l
        ld l,a
        sbc a,a
        sub h
        ld h,a
        ret
absolute:
        bit 7,h
        ret z
        jr negate_hl

; unsigned 16/16: HL/DE -> BC quotient, HL remainder
udiv:
        ld a,d
        or e
        ld b,h
        ld c,l
        ld hl,msg_zero
        jp z,error
        ld hl,0
        ld a,16
.next:
        sla c
        rl b
        adc hl,hl
        jr c,.force             ; 17-bit remainder: it always fits
        sbc hl,de
        jr nc,.set
        add hl,de
        jr .bit
.force:
        or a
        sbc hl,de
.set:
        inc c
.bit:
        dec a
        jr nz,.next
        ret

print_signed:
        call signed_digits
        jr put_digits
print_unsigned:
        call unsigned_digits
put_digits:                     ; DE = first character
        ld hl,numbuf_end
        or a
        sbc hl,de
        ret z
        ld a,(de)
        call OS_PUTC
        inc de
        jr put_digits
signed_digits:                  ; HL = number; DE = its first character
        bit 7,h
        jr z,unsigned_digits
        call negate_hl
        call unsigned_digits
        dec de
        ld a,'-'
        ld (de),a
        ret
unsigned_digits:
        ld de,numbuf_end
.next:
        call div_base
        add a,'0'
        cp '9'+1
        jr c,.store
        add a,'A'-'0'-10
.store:
        dec de
        ld (de),a
        ld a,h
        or l
        jr nz,.next
        ret

; HL/base -> HL quotient, A remainder
div_base:
        push bc
        ld a,(var_base)
        ld c,a
        xor a
        ld b,16
.l:
        add hl,hl
        rla
        cp c
        jr c,.sk
        sub c
        inc l
.sk:
        djnz .l
        pop bc
        ret

print_token:
        ld a,(toklen)
        ld b,a
        ld hl,tokbuf
.lp:
        ld a,b
        or a
        ret z
        ld a,(hl)
        push hl
        push bc
        call OS_PUTC
        pop bc
        pop hl
        inc hl
        dec b
        jr .lp
; condition -> Forth flag
hl_to_flag_z:
        ld a,h
        or l
a_to_flag_z:
        jr z,.t
        ld hl,0
        jp pushhl
.t:
        ld hl,$ffff
        jp pushhl
hl_to_flag_nz:
        ld a,h
        or l
a_to_flag_nz:
        jr nz,.t
        ld hl,0
        jp pushhl
.t:
        ld hl,$ffff
        jp pushhl
c_to_flag:
        jr c,.t
        ld hl,0
        jp pushhl
.t:
        ld hl,$ffff
        jp pushhl

; ---------------------------------------------------------------------------
; Variables and buffers
; ---------------------------------------------------------------------------
TIB_SIZE equ 118
SRC_SIZE equ 128

var_cp:      dw 0
var_latest:  dw 0
var_state:   db 0
var_base:    dw 10
new_header:  dw 0
found_cfa:   dw 0
found_flags: db 0
toinp:       dw 0
tibend:      dw 0
toklen:      db 0
loopsp:      dw loopstk
last_cfa:    dw 0
var_sp:      dw 0
var_args:    dw empty
leaves:      dw 0               ; cells waiting for the end of the loop
def_ix:      dw 0
def_open:    db 0
inc_open:    db 0
src_left:    db 0
src_ptr:     dw 0
empty:       db 0

tib:         ds TIB_SIZE+2
fib:         ds TIB_SIZE
srcbuf:      ds SRC_SIZE
folded:      ds TOK_MAX+1
tokbuf:      ds TOK_MAX+1
             ds 18
numbuf_end:
loopstk:     ds 32              ; eight nested loops
loopstk_end:

banner:      db "MiniOS Forth 1.1",13,10,0
msg_ok:      db " ok",13,10,0
msg_err:     db " ?",13,10,0
msg_name:    db " name missing",13,10,0
msg_comp:    db " only inside a definition",13,10,0
msg_unfinished: db " inside a definition",13,10,0
msg_unbalanced: db " unbalanced definition",13,10,0
msg_empty:   db " stack empty",13,10,0
msg_full:    db " memory full",13,10,0
msg_loops:   db " too many loops",13,10,0
msg_zero:    db " division by zero",13,10,0
msg_toolong: db "... too long",13,10,0
msg_long:    db " line too long",13,10,0
msg_nested:  db " INCLUDE inside INCLUDE",13,10,0
msg_read:    db " read error",13,10,0

end_of_image:
