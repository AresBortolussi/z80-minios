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
; Start with FORTH; leave with BYE.

        include "../include/minios.inc"
        org APP_BASE

F_IMM   equ 1                   ; immediate flag (bit 0 of the flags byte)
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
        ld ix,DSTACK_TOP
        ld hl,LATEST_INIT
        ld (var_latest),hl
        ld hl,end_of_image
        ld (var_cp),hl
        xor a
        ld (var_state),a
        ld hl,10
        ld (var_base),hl
        ld hl,loopstk
        ld (loopsp),hl
        ld hl,banner
        call OS_PUTS
quit:
        ld ix,DSTACK_TOP
        xor a
        ld (var_state),a
        ld hl,loopstk
        ld (loopsp),hl
mainloop:
        call refill
        ret c                   ; Ctrl-C at the prompt -> back to the shell
        call interp_line
        ld a,(var_state)
        or a
        jr nz,mainloop          ; a definition spans more lines: no ok yet
        ld hl,msg_ok
        call OS_PUTS
        jr mainloop

; interpret the tokens of the current line, [toinp,tibend)
interp_line:
        call parse_word
        ret c
        call find_word
        jr c,.try_number
        ld a,(var_state)
        or a
        jr z,.execute
        ld a,(found_flags)
        and F_IMM
        jr nz,.execute
        ld hl,(found_cfa)
        call compile_call
        jr interp_line
.execute:
        ld hl,(found_cfa)
        call exec_xt
        jr interp_line
.try_number:
        call parse_number
        jr c,.error
        ld a,(var_state)
        or a
        jr z,.pushnum
        push hl
        ld hl,do_lit
        call compile_call
        pop hl
        call comma_hl
        jr interp_line
.pushnum:
        call pushhl
        jr interp_line
.error:
        call print_token
        ld hl,msg_err
        call OS_PUTS
        jp quit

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
        jp (hl)
do_do:
        call pophl
        ex de,hl               ; de = start/index
        call pophl             ; hl = limit
        push bc
        ld bc,(loopsp)
        ld a,l
        ld (bc),a
        inc bc
        ld a,h
        ld (bc),a
        inc bc
        ld a,e
        ld (bc),a
        inc bc
        ld a,d
        ld (bc),a
        inc bc
        ld (loopsp),bc
        pop bc
        ret
do_loop:
        ld hl,(loopsp)
        dec hl
        dec hl
        ld e,(hl)
        inc hl
        ld d,(hl)
        inc de                 ; index++
        dec hl
        ld (hl),e
        inc hl
        ld (hl),d
        ld hl,(loopsp)
        dec hl
        dec hl
        dec hl
        dec hl
        ld c,(hl)
        inc hl
        ld b,(hl)
        ld a,e
        cp c
        jr nz,.again
        ld a,d
        cp b
        jr nz,.again
        ld hl,(loopsp)
        dec hl
        dec hl
        dec hl
        dec hl
        ld (loopsp),hl
        pop hl
        inc hl
        inc hl
        jp (hl)
.again:
        pop hl
        ld e,(hl)
        inc hl
        ld d,(hl)
        ex de,hl
        jp (hl)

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
w_slashmod:
        call popde
        call pophl
        call udiv
        call pushhl
        push bc
        pop hl
        jp pushhl
        HEAD "/",0
w_slash:
        call popde
        call pophl
        call udiv
        push bc
        pop hl
        jp pushhl
        HEAD "MOD",0
w_mod:
        call popde
        call pophl
        call udiv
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
        or a
        sbc hl,de
        jp lt_flag
        HEAD ">",0
w_gt:
        call pophl
        call popde
        or a
        sbc hl,de
        jp lt_flag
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
        HEAD "MIN",0
w_min:
        call popde
        call pophl
        push hl
        or a
        sbc hl,de
        pop hl
        jp m,.keep
        ex de,hl
.keep:
        jp pushhl
        HEAD "MAX",0
w_max:
        call popde
        call pophl
        push hl
        or a
        sbc hl,de
        pop hl
        jp p,.keep
        ex de,hl
.keep:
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
        HEAD "HERE",0
w_here:
        ld hl,(var_cp)
        jp pushhl
        HEAD "ALLOT",0
w_allot:
        call pophl
        ld de,(var_cp)
        add hl,de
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
        call parse_word
        jr nc,.ok
        jp abort_name
.ok:
        ld hl,(var_cp)
        ld (new_header),hl
        ld hl,(var_latest)
        call comma_hl
        xor a
        call ccomma_a
        call copy_token_name
        ld hl,(var_cp)
        ld (cur_cfa),hl        ; code field of the word being defined
        ld a,1
        ld (var_state),a
        ret
        HEAD "RECURSE",F_IMM
w_recurse:
        ld hl,(cur_cfa)
        jp compile_call
        HEAD ";",F_IMM
w_semi:
        ld a,$c9
        call ccomma_a
        ld hl,(new_header)
        ld (var_latest),hl
        xor a
        ld (var_state),a
        ret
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
        call parse_word
        jr nc,.ok
        jp abort_name
.ok:
        call find_word
        jr nc,.found
        call print_token
        ld hl,msg_err
        call OS_PUTS
        jp quit
.found:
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
        HEAD "LITERAL",F_IMM
w_literal:
        call pophl
        push hl
        ld hl,do_lit
        call compile_call
        pop hl
        jp comma_hl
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
        HEAD "IF",F_IMM
w_if:
        ld hl,do_qbranch
        call compile_call
        ld hl,(var_cp)
        call pushhl
        ld hl,0
        jp comma_hl
        HEAD "ELSE",F_IMM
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
        HEAD "THEN",F_IMM
w_then:
        call pophl
        jp patch_here
        HEAD "BEGIN",F_IMM
w_begin:
        ld hl,(var_cp)
        jp pushhl
        HEAD "AGAIN",F_IMM
w_again:
        ld hl,do_branch
        call compile_call
        call pophl
        jp comma_hl
        HEAD "UNTIL",F_IMM
w_until:
        ld hl,do_qbranch
        call compile_call
        call pophl
        jp comma_hl
        HEAD "WHILE",F_IMM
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
        HEAD "REPEAT",F_IMM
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
        HEAD "DO",F_IMM
w_do:
        ld hl,do_do
        call compile_call
        ld hl,(var_cp)
        jp pushhl
        HEAD "LOOP",F_IMM
w_loop:
        ld hl,do_loop
        call compile_call
        call pophl
        jp comma_hl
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
        call parse_word
        ld a,(tokbuf)
        ld l,a
        ld h,0
        jp pushhl
        HEAD "[CHAR]",F_IMM
w_bchar:
        call parse_word
        ld a,(tokbuf)
        ld l,a
        ld h,0
        push hl
        ld hl,do_lit
        call compile_call
        pop hl
        jp comma_hl
        HEAD "QUIT",0
w_quit:
        jp quit
        HEAD "ABORT",0
w_abort:
        jp quit
        HEAD "INCLUDE",0
w_include:
        call parse_word
        ret c
        ld a,(toklen)           ; copy the token as a zero-terminated name
        ld b,a
        ld hl,tokbuf
        ld de,fnamebuf
.cp:
        ld a,b
        or a
        jr z,.cpz
        ld a,(hl)
        ld (de),a
        inc hl
        inc de
        dec b
        jr .cp
.cpz:
        xor a
        ld (de),a
        ld hl,fnamebuf
        call OS_OPEN
        jr nc,.go
        call print_token
        ld hl,msg_err
        jp OS_PUTS
.go:
        call read_file_line
        push af
        call interp_line
        pop af
        jr nc,.go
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
        call next_src_char      ; discard the single blank that follows ."
        ld a,(var_state)
        or a
        jr z,.now
        ld hl,do_dotq
        call compile_call
        ld hl,(var_cp)
        ld (dotq_lenp),hl
        xor a
        call ccomma_a
        ld b,0
.cl:
        call next_src_char
        jr c,.cldone
        cp '"'
        jr z,.cldone
        call ccomma_a
        inc b
        jr .cl
.cldone:
        ld hl,(dotq_lenp)
        ld (hl),b
        ret
.now:
        call next_src_char
        ret c
        cp '"'
        ret z
        call OS_PUTC
        jr .now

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
patch_here:
        ld de,(var_cp)
        ld (hl),e
        inc hl
        ld (hl),d
        ret
make_header:
        call parse_word
        ret c
        ld hl,(var_cp)
        ld (new_header),hl
        ld hl,(var_latest)
        call comma_hl
        xor a
        call ccomma_a
        call copy_token_name
        ld hl,(new_header)
        ld (var_latest),hl
        ret
copy_token_name:
        ld a,(toklen)
        ld b,a
        ld hl,tokbuf
.lp:
        ld a,b
        or a
        jr z,.z
        ld a,(hl)
        call ccomma_a
        inc hl
        dec b
        jr .lp
.z:
        xor a
        jp ccomma_a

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

; read one line of the open file into tib (for INCLUDE). CF set at end of file.
read_file_line:
        ld de,tib
.rl:
        push de
        ld hl,onebyte
        ld bc,1
        call OS_READ
        pop de
        ld a,b
        or c
        jr z,.eof
        ld a,(onebyte)
        cp 13
        jr z,.eol
        cp 10
        jr z,.eol
        ld (de),a
        inc de
        push de
        ld hl,tib+TIB_SIZE
        or a
        sbc hl,de
        pop de
        jr z,.eol              ; line buffer full
        jr .rl
.eol:
        ld (tibend),de
        ld hl,tib
        ld (toinp),hl
        or a
        ret
.eof:
        ld (tibend),de
        ld hl,tib
        ld (toinp),hl
        scf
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
        ld (bc),a
        inc bc
        inc hl
        jr .collect
.endtok:
        ld (toinp),hl
        push bc
        pop hl
        ld de,tokbuf
        or a
        sbc hl,de
        ld a,l
        ld (toklen),a
        or a
        ret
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

; dictionary search -> found_cfa/found_flags, CF clear on success
find_word:
        ld hl,(var_latest)
.next:
        ld a,h
        or l
        jr z,.notfound
        push hl
        ld e,(hl)
        inc hl
        ld d,(hl)
        inc hl
        ld a,(hl)
        ld (cand_flags),a
        inc hl
        push de
        call name_matches
        pop de
        jr c,.ismatch
        pop hl
        ex de,hl
        jr .next
.ismatch:
        ld (found_cfa),hl
        pop de
        ld a,(cand_flags)
        ld (found_flags),a
        or a
        ret
.notfound:
        scf
        ret

; compare zero-terminated name at HL with tokbuf/toklen, case-insensitive.
; match -> CF set, HL at code field.
name_matches:
        ld de,tokbuf
        ld a,(toklen)
        ld b,a
.cmp:
        ld a,b
        or a
        jr z,.tokdone
        ld a,(hl)
        or a
        jr z,.no
        call upper
        ld c,a
        ld a,(de)
        call upper
        cp c
        jr nz,.no
        inc hl
        inc de
        dec b
        jr .cmp
.tokdone:
        ld a,(hl)
        or a
        jr nz,.no
        inc hl
        scf
        ret
.no:
        or a
        ret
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

; unsigned 16/16: HL/DE -> BC quotient, HL remainder
udiv:
        ld b,h
        ld c,l
        ld hl,0
        ld a,16
.l:
        sla c
        rl b
        adc hl,hl
        sbc hl,de
        jr nc,.set
        add hl,de
        jr .nx
.set:
        inc c
.nx:
        dec a
        jr nz,.l
        ret

print_signed:
        bit 7,h
        jr z,print_unsigned
        push hl
        ld a,'-'
        call OS_PUTC
        pop hl
        ex de,hl
        ld hl,0
        or a
        sbc hl,de
print_unsigned:
        ld de,numbuf_end
.dl:
        push de
        call div_base          ; HL=quot, A=rem
        pop de
        add a,'0'
        cp '9'+1
        jr c,.store
        add a,'A'-'0'-10
.store:
        dec de
        ld (de),a
        ld a,h
        or l
        jr nz,.dl
.pl:
        ld hl,numbuf_end
        or a
        sbc hl,de
        ret z
        ld a,(de)
        push de
        call OS_PUTC
        pop de
        inc de
        jr .pl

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
abort_name:
        ld hl,msg_name
        call OS_PUTS
        jp quit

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
lt_flag:
        jp m,.t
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

var_cp:      dw 0
var_latest:  dw 0
var_state:   db 0
var_base:    dw 10
new_header:  dw 0
found_cfa:   dw 0
found_flags: db 0
cand_flags:  db 0
toinp:       dw 0
tibend:      dw 0
toklen:      db 0
loopsp:      dw 0
dotq_lenp:   dw 0
cur_cfa:     dw 0
onebyte:     db 0
fnamebuf:    ds 14

tib:         ds TIB_SIZE+2
tokbuf:      ds 40
numbuf:      ds 18
numbuf_end:
loopstk:     ds 32

banner:      db "MiniOS Forth 1.0",13,10,0
msg_ok:      db " ok",13,10,0
msg_err:     db " ?",13,10,0
msg_name:    db "name?",13,10,0

end_of_image:
