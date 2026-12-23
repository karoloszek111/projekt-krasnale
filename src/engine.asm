; ============================================================================
; Krasnalowe Szachy 2.0: silnik gry (NASM, Windows PE64)
;
; Windows x64 ABI, zasady obowiązujące w tym pliku:
;   * argumenty: rcx, rdx, r8, r9; wynik w rax
;   * przed każdym call: RSP wyrównany do 16 bajtów i 20h bajtów shadow space
;   * funkcja zachowuje rbx, rbp, rdi, rsi, r12-r15 (oraz xmm6-xmm15)
;   * flaga kierunku DF jest wyzerowana na wejściu i na wyjściu
;   * funkcja, która rusza stos, ma wpis w .pdata i .xdata (dane do rozwijania)
;
; board[64]    0 = puste, inaczej (gracz << 3) | klasa
; tile_fx[64]  0 = nic, 1 = ognisko, 2 = barykada, 3 = magiczny grzyb
; Indeks pola = wiersz * 8 + kolumna, wiersz 0 jest na górze ekranu.
; ============================================================================

bits 64
default rel

global asm_init_game
global asm_get_board_ptr
global asm_get_fx_ptr
global asm_get_game_state

; ------------------------------------------------- klasy krasnali i gracze
PAWN            equ 1                   ; chłop z widłami
ROOK            equ 2                   ; górnik
KNIGHT          equ 3                   ; jeździec na koniku
BISHOP          equ 4                   ; czarodziej
QUEEN           equ 5                   ; wiking z wałkiem
KING            equ 6                   ; król

RED             equ 0 << 3
BLUE            equ 1 << 3

FX_MUSHROOM     equ 3
MUSHROOM_A      equ 3 * 8 + 4           ; dwa pola środka, symetrycznie
MUSHROOM_B      equ 4 * 8 + 3

NO_SELECTION    equ -1
KING_HP         equ 4

; ======================================================================== dane
section .rdata rdata align=8

back_rank       db ROOK, KNIGHT, BISHOP, QUEEN, KING, BISHOP, KNIGHT, ROOK

section .bss align=16

board           resb 64
tile_fx         resb 64

; Układ czytany przez main.cob i shim.c: cztery kolejne liczby int
game_state:
.turn           resd 1                  ; 0 = Czerwoni, 1 = Niebiescy
.selected       resd 1                  ; indeks pola albo -1
.hp_red         resd 1
.hp_blue        resd 1

; ========================================================================= kod
section .text code align=16

; ----------------------------------------------------------------------------
; void asm_init_game(void)
; Rozstawia figury i grzyby, zeruje turę, zaznaczenie i HP królów.
; ----------------------------------------------------------------------------
align 16
asm_init_game:
    push rdi                            ; wejście: RSP = 16n + 8, teraz 16n
.p1:
    sub  rsp, 20h                       ; shadow space, RSP nadal 16n
.p2:
    lea  rdi, [board]                   ; board i tile_fx leżą obok siebie
    xor  eax, eax
    mov  ecx, (64 + 64) / 8
    rep  stosq

    xor  ecx, ecx                       ; Niebiescy: figury w 0, piony w 1
    mov  edx, 1
    mov  r8d, BLUE
    call place_army

    mov  ecx, 7                         ; Czerwoni: figury w 7, piony w 6
    mov  edx, 6
    mov  r8d, RED
    call place_army

    lea  rax, [tile_fx]
    mov  byte [rax + MUSHROOM_A], FX_MUSHROOM
    mov  byte [rax + MUSHROOM_B], FX_MUSHROOM

    lea  rax, [game_state]
    mov  dword [rax + game_state.turn - game_state], 0
    mov  dword [rax + game_state.selected - game_state], NO_SELECTION
    mov  dword [rax + game_state.hp_red - game_state], KING_HP
    mov  dword [rax + game_state.hp_blue - game_state], KING_HP

    add  rsp, 20h
    pop  rdi
    ret
.end:

; ----------------------------------------------------------------------------
; place_army(ecx = wiersz figur, edx = wiersz pionów, r8d = RED lub BLUE)
; Funkcja liść: używa tylko rejestrów ulotnych i nie rusza stosu.
; ----------------------------------------------------------------------------
align 16
place_army:
    lea  rax, [board]
    lea  rcx, [rax + rcx * 8]           ; początek wiersza figur
    lea  rdx, [rax + rdx * 8]           ; początek wiersza pionów
    lea  r9, [back_rank]
    lea  r11d, [r8 + PAWN]
    xor  eax, eax                       ; kolumna
.column:
    movzx r10d, byte [r9 + rax]
    or   r10d, r8d
    mov  [rcx + rax], r10b
    mov  [rdx + rax], r11b
    inc  eax
    cmp  eax, 8
    jb   .column
    ret

; ----------------------------------------------------------------------------
; unsigned char *asm_get_board_ptr(void)
; ----------------------------------------------------------------------------
align 16
asm_get_board_ptr:
    lea  rax, [board]
    ret

; ----------------------------------------------------------------------------
; unsigned char *asm_get_fx_ptr(void)
; ----------------------------------------------------------------------------
align 16
asm_get_fx_ptr:
    lea  rax, [tile_fx]
    ret

; ----------------------------------------------------------------------------
; int *asm_get_game_state(void)     { tura, wybrane pole, HP Czerw., HP Nieb. }
; ----------------------------------------------------------------------------
align 16
asm_get_game_state:
    lea  rax, [game_state]
    ret

; ======================================= dane do rozwijania stosu (wymóg ABI)
UWOP_PUSH_NONVOL equ 0
UWOP_ALLOC_SMALL equ 2
UNW_RDI          equ 7

section .xdata rdata align=4
unwind_init_game:
    db 1                                ; wersja 1, bez flag
    db asm_init_game.p2 - asm_init_game ; długość prologu
    db 2                                ; liczba kodów
    db 0                                ; brak wskaźnika ramki
    db asm_init_game.p2 - asm_init_game, (((20h / 8) - 1) << 4) | UWOP_ALLOC_SMALL
    db asm_init_game.p1 - asm_init_game, (UNW_RDI << 4) | UWOP_PUSH_NONVOL

section .pdata rdata align=4
    dd asm_init_game     wrt ..imagebase
    dd asm_init_game.end wrt ..imagebase
    dd unwind_init_game  wrt ..imagebase
