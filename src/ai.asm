; ============================================================================
; Bot dla trybu "1 Gracz vs CPU" (dołączany przez engine.asm)
;
; Próbuje po kolei każdego ruchu i skilla: zapamiętuje stan, wykonuje akcję tymi
; samymi procedurami co gracz, ocenia planszę i cofa zmiany. Zostaje najlepsza.
; Ocena to wartość figur, kara za figury, które przeciwnik może zaraz zbić lub
; podpalić, kara za stanie przy wrogim ogniu oraz premie za pozycję. Widłowy jest
; tym cenniejszy, im bliżej awansu, a awans przeciwnika liczy się jak strata.
; ============================================================================

HP_VALUE        equ 2000                ; jeden punkt życia króla
WIN_SCORE       equ 10000000
LAST_HP_DANGER  equ 1000000             ; król z 1 HP pod atakiem
CAPTURE_BONUS   equ 20
SKILL_COST      equ 15                  ; skill musi coś dać, a nie tylko się zużyć
STUN_BONUS      equ 15
FIRE_PENALTY    equ 10                  ; za każdy wrogi płomień obok
PROMOTION_GAIN  equ 550                 ; Berserker (650) zamiast Widłowego (100)
CENTRE_BONUS    equ 6                   ; pozostali, środkowe 16 pól
STATE_QWORDS    equ (state_end - board) / 8

section .rdata
align 4, db 0
piece_values    dd 0, 100, 500, 300, 400, 650, 0     ; król liczony osobno, z HP

; Premia Widłowego według liczby wierszy do awansu
advance_values  dd 0, 150, 60, 30, 16, 8, 4, 0

section .bss
saved_state     resq STATE_QWORDS
ai_targets      resb 128                ; kopia valid_moves i skill_moves
ai_attacked     resb 64                 ; pola bota, w które może trafić wróg
ai_side         resd 1
ai_promotions   resd 1                  ; ilu Widłowych wroga może zaraz awansować
ai_best_score   resd 1
ai_best_from    resd 1
ai_best_to      resd 1                  ; 0..63 ruch, 64..127 skill, -1 = pas
ai_noise        resd 1                  ; osobny LCG, nie rusza losowania grzybów

section .text

; ----------------------------------------------------------------------------
; void asm_ai_move(void)
; Jedna akcja za gracza, który ma turę: ruch, skill, darmowy krok albo pas.
; Po zbiciu przez Berserkera tura trwa dalej i trzeba zawołać jeszcze raz.
; ----------------------------------------------------------------------------
PROC asm_ai_move, 20h, rbx
    cmp  dword [winner], NONE
    jne  .ret
    mov  eax, [turn]
    mov  [ai_side], eax
    mov  dword [ai_best_score], 80000000h
    mov  dword [ai_best_to], NONE
    call save_state

    cmp  dword [free_step], 0
    je   .all_pieces
    call end_turn                       ; rezygnacja z kroku też jest opcją
    call evaluate
    mov  [ai_best_score], eax
    call restore_state
    mov  ecx, [selected]
    call copy_targets
    call try_targets
    jmp  .play

.all_pieces:
    call clear_selection
    xor  ebx, ebx
.cell:
    call restore_state
    lea  rax, [board]
    movzx ecx, byte [rax + rbx]
    test ecx, ecx
    jz   .next
    shr  ecx, 3
    cmp  ecx, [ai_side]
    jne  .next
    mov  ecx, ebx
    call generate_moves
    mov  ecx, ebx
    call copy_targets
    call try_targets
.next:
    inc  ebx
    cmp  ebx, 64
    jb   .cell

.play:
    call restore_state
    mov  edx, [ai_best_to]
    cmp  edx, NONE
    je   .pass
    mov  ecx, [ai_best_from]
    mov  [selected], ecx
    call perform
    jmp  .ret
.pass:
    call end_turn
ENDPROC

; ----------------------------------------------------------------------------
; perform(ecx = z pola, edx = cel 0..63 albo 64 + cel skilla)
; ----------------------------------------------------------------------------
align 16
perform:
    sub  edx, 64
    jae  use_skill                      ; skok końcowy, stos jest nietknięty
    add  edx, 64
    jmp  play_move

; ----------------------------------------------------------------------------
; save_state() / restore_state()        cały stan gry razem z animacjami
; ----------------------------------------------------------------------------
align 16
save_state:
    lea  rdx, [board]
    lea  r8, [saved_state]
    jmp  copy_state
restore_state:
    lea  rdx, [saved_state]
    lea  r8, [board]
copy_state:                             ; rdx = skąd, r8 = dokąd
    mov  ecx, STATE_QWORDS
.qword:
    mov  rax, [rdx + rcx * 8 - 8]
    mov  [r8 + rcx * 8 - 8], rax
    dec  ecx
    jnz  .qword
    ret

; ----------------------------------------------------------------------------
; copy_targets(ecx = pole figury) -> ecx bez zmian
; ----------------------------------------------------------------------------
align 16
copy_targets:
    lea  rdx, [valid_moves]
    lea  r8, [ai_targets]
    xor  r9d, r9d
.qword:
    mov  rax, [rdx + r9 * 8]
    mov  [r8 + r9 * 8], rax
    inc  r9d
    cmp  r9d, 128 / 8
    jb   .qword
    ret

; ----------------------------------------------------------------------------
; try_targets(ecx = pole figury)        ocenia wszystkie cele z ai_targets
; ----------------------------------------------------------------------------
PROC try_targets, 20h, rbx, rsi, rdi
    mov  esi, ecx
    xor  ebx, ebx
.target:
    lea  rax, [ai_targets]
    cmp  byte [rax + rbx], 0
    je   .next
    call restore_state

    ; premia za bicie liczona przed ruchem; Zbiórka! ma za cel własnego króla
    xor  edi, edi
    mov  edx, ebx
    and  edx, 63
    lea  rax, [board]
    movzx eax, byte [rax + rdx]
    test eax, eax
    jz   .quiet
    shr  eax, 3
    cmp  eax, [ai_side]
    je   .quiet
    mov  edi, CAPTURE_BONUS
.quiet:
    lea  eax, [rdi - SKILL_COST]
    cmp  ebx, 64
    cmovae edi, eax
    mov  [selected], esi
    mov  ecx, esi
    mov  edx, ebx
    call perform
    call evaluate
    add  edi, eax

    ; szum 0..7, żeby bot nie grał zawsze tak samo
    imul eax, [ai_noise], 1103515245
    add  eax, 12345
    mov  [ai_noise], eax
    shr  eax, 16
    and  eax, 7
    add  edi, eax

    cmp  edi, [ai_best_score]
    jle  .next
    mov  [ai_best_score], edi
    mov  [ai_best_from], esi
    mov  [ai_best_to], ebx
.next:
    inc  ebx
    cmp  ebx, 128
    jb   .target
ENDPROC

; ----------------------------------------------------------------------------
; int evaluate(void)    ocena obecnego stanu z punktu widzenia ai_side
; ----------------------------------------------------------------------------
PROC evaluate, 28h, rbx, rsi, rdi, r12
    mov  eax, [winner]
    cmp  eax, NONE
    je   .playing
    mov  ecx, WIN_SCORE
    cmp  eax, [ai_side]
    mov  eax, -WIN_SCORE
    cmove eax, ecx
    jmp  .ret

.playing:
    mov  eax, [ai_side]                 ; różnica punktów życia królów
    lea  rcx, [king_hp]
    mov  edi, [rcx + rax * 4]
    xor  eax, 1
    sub  edi, [rcx + rax * 4]
    imul edi, edi, HP_VALUE

    lea  rsi, [board]
    lea  r12, [piece_values]
    xor  ebx, ebx
.cell:
    movzx eax, byte [rsi + rbx]
    test eax, eax
    jz   .next
    mov  edx, eax
    and  edx, CLASS_MASK
    mov  ecx, ebx
    mov  r8d, [r12 + rdx * 4]
    shr  eax, 3
    cmp  eax, [ai_side]
    jne  .enemy

    add  edi, r8d
    call position_bonus
    add  edi, eax
    mov  ecx, ebx
    call hostile_fires_near
    imul eax, eax, FIRE_PENALTY
    sub  edi, eax
    jmp  .next
.enemy:
    sub  edi, r8d
    cmp  edx, FORK                      ; wrogi Widłowy blisko awansu to problem
    jne  .stunned
    call position_bonus
    sub  edi, eax
.stunned:
    cmp  byte [rsi + rbx + STUN], 0
    je   .next
    add  edi, STUN_BONUS
.next:
    inc  ebx
    cmp  ebx, 64
    jb   .cell

    call threat_penalty
    sub  edi, eax
    mov  eax, edi
ENDPROC

; ----------------------------------------------------------------------------
; int position_bonus(ecx = pole)        premia za miejsce figury na tym polu
; ----------------------------------------------------------------------------
align 16
position_bonus:
    lea  rdx, [board]
    movzx r8d, byte [rdx + rcx]
    mov  r9d, r8d
    and  r9d, CLASS_MASK
    mov  edx, ecx
    shr  edx, 3                         ; wiersz
    cmp  r9d, FORK
    jne  .centre
    test r8d, PLAYER_BIT                ; Czerwoni idą w górę, do wiersza 0
    jz   .advance
    xor  edx, 7                         ; Niebiescy w dół: zostało 7 - wiersz
.advance:
    lea  rax, [advance_values]
    mov  eax, [rax + rdx * 4]
    ret
.centre:
    xor  eax, eax
    cmp  r9d, KING
    je   .done
    and  ecx, 7
    sub  edx, 2
    cmp  edx, 3
    ja   .done
    sub  ecx, 2
    cmp  ecx, 3
    ja   .done
    mov  eax, CENTRE_BONUS
.done:
    ret

; ----------------------------------------------------------------------------
; int hostile_fires_near(ecx = pole)    ile obok płonie ognisk przeciwnika bota
; ----------------------------------------------------------------------------
PROC hostile_fires_near, 10h, rbx, rsi, rdi
    lea  rsi, [board]
    lea  r8, [dirs_all]
    mov  r9d, [ai_side]
    xor  r9d, 1
    shl  r9d, 3                         ; fx_owner przeciwnika
    mov  r10d, 8
    xor  eax, eax
.neighbour:
    mov  r11d, ecx
    shr  r11d, 3
    movsx ebx, byte [r8]
    add  r11d, ebx
    cmp  r11d, 7
    ja   .next
    mov  edi, ecx
    and  edi, 7
    movsx ebx, byte [r8 + 1]
    add  edi, ebx
    cmp  edi, 7
    ja   .next
    lea  r11d, [rdi + r11 * 8]
    cmp  byte [rsi + r11 + FX], FX_FIRE
    jne  .next
    cmp  [rsi + r11 + FX_OWNER], r9b
    jne  .next
    inc  eax
.next:
    add  r8, 2
    dec  r10d
    jnz  .neighbour
ENDPROC

; ----------------------------------------------------------------------------
; int threat_penalty(void)
; Generuje odpowiedzi przeciwnika i zbiera figury bota, które może on zbić albo
; trafić ogniem. Awans jego Widłowego jest taką samą stratą. Największa strata
; liczy się w całości, reszta w jednej czwartej, bo przeciwnik ma jeden ruch.
; ----------------------------------------------------------------------------
PROC threat_penalty, 28h, rbx, rsi, rdi, r12
    mov  eax, [ai_side]
    xor  eax, 1
    mov  [turn], eax                    ; generatory pytają, czyja jest tura
    xor  eax, eax
    mov  [ai_promotions], eax
    lea  rdx, [ai_attacked]
    mov  ecx, 64 / 8
.clear:
    mov  [rdx + rcx * 8 - 8], rax
    dec  ecx
    jnz  .clear

    lea  rsi, [board]
    xor  ebx, ebx
.enemy:
    movzx eax, byte [rsi + rbx]
    test eax, eax
    jz   .next_enemy
    shr  eax, 3
    cmp  eax, [turn]
    jne  .next_enemy
    mov  ecx, ebx
    call generate_moves
    lea  rdx, [ai_attacked]
    xor  ecx, ecx
.mark:
    cmp  byte [rsi + rcx + MOVES], MOVE_CAPTURE
    sete al
    or   al, [rsi + rcx + SKILLS]
    or   [rdx + rcx], al
    inc  ecx
    cmp  ecx, 64
    jb   .mark
    mov  ecx, ebx
    call can_promote
    add  [ai_promotions], eax
.next_enemy:
    inc  ebx
    cmp  ebx, 64
    jb   .enemy

    imul r12d, [ai_promotions], PROMOTION_GAIN  ; suma strat
    xor  edi, edi                       ; największa strata
    mov  eax, PROMOTION_GAIN
    test r12d, r12d
    cmovnz edi, eax
    lea  rdx, [ai_attacked]
    lea  r8, [piece_values]
    xor  ebx, ebx
.own:
    cmp  byte [rdx + rbx], 0
    je   .next_own
    movzx eax, byte [rsi + rbx]
    test eax, eax
    jz   .next_own
    mov  ecx, eax
    shr  ecx, 3
    cmp  ecx, [ai_side]
    jne  .next_own
    and  eax, CLASS_MASK
    cmp  eax, KING
    je   .king
    mov  eax, [r8 + rax * 4]
    jmp  .add
.king:
    lea  rax, [king_hp]
    cmp  dword [rax + rcx * 4], 1
    mov  eax, HP_VALUE
    mov  ecx, LAST_HP_DANGER
    cmove eax, ecx
.add:
    add  r12d, eax
    cmp  eax, edi
    cmova edi, eax
.next_own:
    inc  ebx
    cmp  ebx, 64
    jb   .own

    sub  r12d, edi
    shr  r12d, 2
    lea  eax, [rdi + r12]
ENDPROC

; ----------------------------------------------------------------------------
; int can_promote(ecx = pole)
; 1, gdy figura z tego pola to Widłowy, który według valid_moves wejdzie teraz na
; ostatni wiersz. Atak na barykadę się nie liczy, bo Widłowy zostaje w miejscu.
; ----------------------------------------------------------------------------
align 16
can_promote:
    lea  r8, [board]
    xor  eax, eax
    movzx edx, byte [r8 + rcx]
    xor  r9d, r9d                       ; pierwsze pole ostatniego wiersza
    cmp  edx, RED | FORK
    je   .fork
    mov  r9d, 7 * 8
    cmp  edx, BLUE | FORK
    jne  .no
.fork:
    lea  r10d, [r9 + 8]
.cell:
    cmp  byte [r8 + r9 + MOVES], 0
    je   .next
    cmp  byte [r8 + r9 + FX], FX_BARRICADE
    jne  .yes
.next:
    inc  r9d
    cmp  r9d, r10d
    jb   .cell
.no:
    ret
.yes:
    inc  eax
    ret
