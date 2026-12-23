; ============================================================================
; Krasnalowe Szachy 2.0: silnik gry (NASM, Windows PE64)
;
; Windows x64 ABI, zasady obowiązujące w tym pliku:
;   * argumenty: rcx, rdx, r8, r9, piąty na stosie; wynik w rax
;   * przed każdym call: RSP wyrównany do 16 bajtów i 20h bajtów shadow space
;   * funkcja zachowuje rbx, rbp, rdi, rsi, r12-r15; z xmm wolno tylko 0-5,
;     więc xmm6-15 nigdy nie trzeba odkładać
;   * flaga kierunku DF jest wyzerowana na wejściu i na wyjściu
;   * funkcja, która rusza stos, ma wpis w .pdata i .xdata (robi to makro PROC)
;
; Tablice po 64 bajty, indeks pola = wiersz * 8 + kolumna, wiersz 0 na górze:
;   board        0 = puste, inaczej (gracz << 3) | klasa
;   tile_fx      0 = nic, 1 = ognisko, 2 = barykada, 3 = magiczny grzyb
;   valid_moves  lewy przycisk: 0 = niedostępne, 1 = ruch, 2 = bicie figury lub
;                barykady, 3 = ruch z umiejętnością klasy
;   skill_moves  prawy przycisk: 1 = cel skilla zaznaczonej figury
;   stun         ile własnych tur figura na tym polu jest ogłuszona
;   cooldown     ile własnych tur do odnowienia umiejętności
;   fx_time      ile tur przeciwnika potrwa jeszcze efekt (0 = bezterminowy)
;   fx_owner     RED lub BLUE: kto rozpalił płomień (blokuje tylko wrogów)
; stun i cooldown należą do figury i wędrują razem z nią.
;
; Zasady działają natychmiast, a o przebiegu ruchu opowiada kolejka zdarzeń
; (events): render.asm czyta ją raz na klatkę i rozkłada na skoki, trafienia,
; cząsteczki i dźwięki. Kolejka należy do stanu gry, więc bot, cofając próbny
; ruch, cofa też jego zdarzenia.
;
; Bot jest w ai.asm, scena 3D w render.asm, a synteza dźwięku w sound.asm.
; Te pliki są dołączane na końcu tego, więc całość daje jeden obiekt.
; ============================================================================

bits 64
default rel

global asm_init_game
global asm_on_left_click
global asm_on_right_click
global asm_tick_turn
global asm_reset_game
global asm_toggle_mode
global asm_ai_move
global asm_get_board_ptr
global asm_get_fx_ptr
global asm_get_moves_ptr
global asm_get_skill_ptr
global asm_get_stun_ptr
global asm_get_cooldown_ptr
global asm_get_fx_owner_ptr
global asm_get_game_state

; ------------------------------------------------- klasy krasnali i gracze
FORK            equ 1                   ; Widłowy
MINER           equ 2                   ; Górnik
RIDER           equ 3                   ; Jeździec na Patyku
ALCHEMIST       equ 4                   ; Alchemik
BERSERKER       equ 5                   ; Berserker z Wałkiem
KING            equ 6                   ; Król Piernik

CLASS_MASK      equ 7
PLAYER_BIT      equ 8                   ; ustawiony u Niebieskich
RED             equ 0
BLUE            equ PLAYER_BIT

FX_FIRE         equ 1
FX_BARRICADE    equ 2
FX_MUSHROOM     equ 3
MUSHROOM_A      equ 3 * 8 + 4           ; dwa pola środka, symetrycznie
MUSHROOM_B      equ 4 * 8 + 3

MOVE_STEP       equ 1
MOVE_CAPTURE    equ 2
MOVE_SKILL      equ 3

NONE            equ -1                  ; brak zaznaczenia, brak zwycięzcy
KING_HP         equ 2
STUN_TURNS      equ 1
FIRE_RANGE      equ 3
FIRE_TURNS      equ 2                   ; tury przeciwnika
SKILL_COOLDOWN  equ 3 + 1               ; 3 własne tury; +1 zjada koniec tej tury

; Zdarzenia dla render.asm: rodzaj i trzy liczby. "Wtedy" to chwila ustalona przez
; ostatnie EV_WAIT, EV_LUNGE albo EV_THROW, na początku kolejki: teraz.
EV_RESET        equ 0                   ; nowa partia
EV_SELECT       equ 1                   ; pole zaznaczonej figury
EV_MOVE         equ 2                   ; skąd, dokąd: figura skacze wtedy
EV_WAIT         equ 3                   ; pole: dalej, gdy figura na nim wyląduje
EV_LUNGE        equ 4                   ; skąd, cel: doskok bez zajęcia pola
EV_HIT          equ 5                   ; pole, zbita figura, skąd (-1 = ogień)
EV_KING_HIT     equ 6                   ; pole króla, który stracił 1 HP, skąd
EV_SMASH        equ 7                   ; pole zniszczonej barykady
EV_SHOCK        equ 8                   ; pole Berserkera po zbiciu
EV_STUN         equ 9                   ; pole ogłuszonej figury
EV_PROMOTE      equ 10                  ; pole awansu
EV_EAT          equ 11                  ; pole zebranego grzyba, kto (pole figury)
EV_SPROUT       equ 12                  ; pole nowego grzyba, kto (pole figury)
EV_BUILD        equ 13                  ; pole barykady, pole Górnika
EV_THROW        equ 14                  ; skąd, dokąd leci butelka
EV_IGNITE       equ 15                  ; pole, które zajęło się ogniem
EV_HORN         equ 16                  ; pole króla: Zbiórka!
EV_WIN          equ 17                  ; numer zwycięzcy
EV_MAX          equ 40

; ------------------------------------------------------------- makra funkcji
; PROC nazwa, bajty, rejestry...   prolog razem z danymi do rozwijania stosu
; ENDPROC                          etykieta .ret i epilog
; "bajty" to miejsce na shadow space wywołań i zmienne lokalne.
%define UNW_rbx 3
%define UNW_rbp 5
%define UNW_rsi 6
%define UNW_rdi 7
%define UNW_r12 12
%define UNW_r13 13
%define UNW_r14 14
%define UNW_r15 15

; ALIGN_BSS n      alignb bez fałszywych ostrzeżeń NASM 2.16 (n to potęga dwójki)
%macro ALIGN_BSS 1
    resb -($ - $$) & (%1 - 1)
%endmacro

%macro PROC 2-*
    align 16
%1:
    %xdefine proc_name %1
    %assign proc_alloc %2
    %assign proc_regs %0 - 2
    %assign proc_frame proc_alloc + proc_regs * 8
    %if (proc_frame + 8) % 16
        %error "RSP nie jest wyrównany w funkcji" %1
    %endif
    %rotate 2
    %assign %%i 1
    %rep proc_regs
        push %1
.push%[%%i]:
        %xdefine proc_reg%[%%i] %1
        %rotate 1
        %assign %%i %%i + 1
    %endrep
    sub  rsp, proc_alloc
.alloc:
%endmacro

%macro ENDPROC 0
.ret:
    add  rsp, proc_alloc
    %assign %%i proc_regs
    %rep proc_regs
        pop proc_reg%[%%i]
        %assign %%i %%i - 1
    %endrep
    ret
.end:
    [section .xdata]
    align 4, db 0
.unwind:
    db 1, .alloc - proc_name, proc_regs + 1, 0
    db .alloc - proc_name, ((proc_alloc / 8 - 1) << 4) | 2
    %assign %%i proc_regs
    %rep proc_regs
        %xdefine %%reg proc_reg%[%%i]
        db .push%[%%i] - proc_name, UNW_ %+ %%reg << 4
        %assign %%i %%i - 1
    %endrep
    [section .pdata]
    dd proc_name wrt ..imagebase
    dd .end wrt ..imagebase
    dd .unwind wrt ..imagebase
    __?SECT?__
%endmacro

; Piąty argument funkcji, liczony po prologu PROC
%define ARG5 rsp + proc_frame + 28h

; EVENT rodzaj, a, b, c     dopisuje zdarzenie; niszczy tylko r10 (adres wpisu)
EV_A            equ 4
EV_B            equ 8
EV_C            equ 12
%macro EVENT 2-4 0, 0
    call next_event
    mov  dword [r10], %1
    mov  [r10 + EV_A], %2
    mov  dword [r10 + EV_B], %3
    mov  dword [r10 + EV_C], %4
%endmacro

section .xdata rdata align=4
section .pdata rdata align=4

; ======================================================================== dane
section .rdata rdata align=8

back_rank       db MINER, RIDER, ALCHEMIST, BERSERKER, KING, ALCHEMIST, RIDER, MINER

; Kierunki jako pary (wiersz, kolumna). Pierwsze 4 proste, następne 4 skośne.
dirs_all        db -1,0,  1,0,  0,-1,  0,1
dirs_diagonal   db -1,-1, -1,1, 1,-1,  1,1
dirs_rider      db -2,-1, -2,1, -1,-2, -1,2, 1,-2, 1,2, 2,-1, 2,1

; Klasy 2..6: przesunięcie tabeli kierunków, ich liczba, zasięg, przeskoki, 0
align 8, db 0
class_moves:
    dd dirs_all      - class_moves
    db 4, 7, 1, 0                       ; Górnik
    dd dirs_rider    - class_moves
    db 8, 1, 0, 0                       ; Jeździec
    dd dirs_diagonal - class_moves
    db 4, 7, 0, 0                       ; Alchemik
    dd dirs_all      - class_moves
    db 8, 4, 0, 0                       ; Berserker
    dd dirs_all      - class_moves
    db 8, 1, 0, 0                       ; Król

section .bss align=16

; Tablice leżą jedna za drugą, więc wystarcza jeden wskaźnik bazowy (board)
board           resb 64
tile_fx         resb 64
valid_moves     resb 64
skill_moves     resb 64
stun            resb 64
cooldown        resb 64
fx_time         resb 64
fx_owner        resb 64
tables_end:

FX              equ tile_fx     - board
MOVES           equ valid_moves - board
SKILLS          equ skill_moves - board
STUN            equ stun        - board
COOLDOWN        equ cooldown    - board
FX_TIME         equ fx_time     - board
FX_OWNER        equ fx_owner    - board

; Układ czytany przez main.cob i shim.c: kolejne liczby int
turn            resd 1                  ; 0 = Czerwoni, 1 = Niebiescy
selected        resd 1                  ; indeks pola albo -1
king_hp         resd 2                  ; Czerwoni, Niebiescy
winner          resd 1                  ; -1 = gra trwa, inaczej numer gracza
free_step       resd 1                  ; 1 = Berserker czeka na darmowy krok
rally_used      resd 2                  ; Czerwoni, Niebiescy: Zbiórka! już była
rng             resd 1                  ; stan generatora LCG
cpu_mode        resd 1                  ; 1 = Niebieskimi gra komputer
scene_busy      resd 1                  ; 1 = trwa animacja albo widać tablicę zasad
event_count     resd 1
events          resd EV_MAX * 4
state_end:

; ========================================================================= kod
section .text code align=16

; ----------------------------------------------------------------------------
; void asm_init_game(void)              nowa partia
; void asm_reset_game(void)             to samo pod przyciskiem "Zagraj ponownie"
; Wybrany tryb gry (cpu_mode) zostaje bez zmian.
; ----------------------------------------------------------------------------
asm_reset_game:
PROC asm_init_game, 20h, rdi
    lea  rdi, [board]
    xor  eax, eax
    mov  ecx, (tables_end - board) / 8
    rep  stosq

    xor  ecx, ecx                       ; Niebiescy: figury w 0, Widłowi w 1
    mov  edx, 1
    mov  r8d, BLUE
    call place_army
    mov  ecx, 7                         ; Czerwoni: figury w 7, Widłowi w 6
    mov  edx, 6
    mov  r8d, RED
    call place_army

    lea  rax, [board]
    mov  byte [rax + FX + MUSHROOM_A], FX_MUSHROOM
    mov  byte [rax + FX + MUSHROOM_B], FX_MUSHROOM

    mov  dword [turn], 0
    mov  dword [selected], NONE
    mov  dword [king_hp], KING_HP
    mov  dword [king_hp + 4], KING_HP
    mov  dword [winner], NONE
    mov  dword [free_step], 0
    mov  qword [rally_used], 0
    rdtsc                               ; każda partia losuje inaczej
    xor  [rng], eax
    mov  dword [event_count], 0
    EVENT EV_RESET, ecx
ENDPROC

; ----------------------------------------------------------------------------
; place_army(ecx = wiersz figur, edx = wiersz Widłowych, r8d = RED lub BLUE)
; ----------------------------------------------------------------------------
align 16
place_army:
    lea  rax, [board]
    lea  rcx, [rax + rcx * 8]
    lea  rdx, [rax + rdx * 8]
    lea  r9, [back_rank]
    lea  r11d, [r8 + FORK]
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

; ============================================================ obsługa kliknięć

; ----------------------------------------------------------------------------
; void asm_on_left_click(int cell_idx)
; Pole spoza 0..63 znaczy "rezygnuję": odznacza figurę albo kończy turę bez
; darmowego kroku Berserkera.
; Po końcu partii i w turze komputera klik nic nie robi.
; ----------------------------------------------------------------------------
PROC asm_on_left_click, 20h, rbx
    mov  ebx, ecx
    call human_can_act
    test eax, eax
    jz   .ret
    cmp  ebx, 64
    jae  .give_up

    lea  rax, [board]
    cmp  byte [rax + rbx + MOVES], 0
    je   .not_a_move
    mov  ecx, [selected]
    mov  edx, ebx
    call play_move
    jmp  .ret

.not_a_move:
    cmp  ebx, [selected]                ; drugi klik w tę samą figurę
    je   .give_up
    cmp  dword [free_step], 0
    jne  .ret                           ; najpierw decyzja o darmowym kroku

    movzx ecx, byte [rax + rbx]
    test ecx, ecx
    jz   .give_up
    shr  ecx, 3
    cmp  ecx, [turn]
    jne  .give_up
    mov  [selected], ebx
    EVENT EV_SELECT, ebx
    mov  ecx, ebx
    call generate_moves
    jmp  .ret

.give_up:
    call give_up
ENDPROC

; ----------------------------------------------------------------------------
; void asm_on_right_click(int cell_idx)
; Cel z skill_moves: użycie skilla. Własny król: Zbiórka!, także bez wcześniejszego
; zaznaczania. Każde inne pole to rezygnacja, jak w asm_on_left_click.
; ----------------------------------------------------------------------------
PROC asm_on_right_click, 20h, rbx
    mov  ebx, ecx
    call human_can_act
    test eax, eax
    jz   .ret
    cmp  ebx, 64
    jae  .give_up
    cmp  dword [free_step], 0
    jne  .give_up

    mov  eax, [turn]
    lea  eax, [rax * 8 + KING]
    lea  rcx, [board]
    cmp  [rcx + rbx], al
    jne  .check
    mov  [selected], ebx
    mov  ecx, ebx
    call generate_moves
.check:
    lea  rcx, [board]
    cmp  byte [rcx + rbx + SKILLS], 0
    je   .give_up
    mov  ecx, [selected]
    mov  edx, ebx
    call use_skill
    jmp  .ret
.give_up:
    call give_up
ENDPROC

; ----------------------------------------------------------------------------
; int human_can_act(void)               0 po końcu partii i w turze komputera
; ----------------------------------------------------------------------------
align 16
human_can_act:
    xor  eax, eax
    cmp  dword [winner], NONE
    jne  .no
    mov  ecx, [cpu_mode]
    and  ecx, [turn]                    ; komputer gra Niebieskimi (turn = 1)
    jnz  .no
    inc  eax
.no:
    ret

; ----------------------------------------------------------------------------
; void asm_toggle_mode(void)            2 graczy <-> 1 gracz vs CPU, także w partii
; ----------------------------------------------------------------------------
align 16
asm_toggle_mode:
    xor  dword [cpu_mode], 1
    cmp  dword [free_step], 0
    je   clear_selection
    ret

; ----------------------------------------------------------------------------
; give_up()             odznacza albo kończy turę bez darmowego kroku
; ----------------------------------------------------------------------------
align 16
give_up:
    cmp  dword [free_step], 0
    jne  end_turn                       ; skoki końcowe: stos jest nietknięty
    jmp  clear_selection

; ----------------------------------------------------------------------------
; play_move(ecx = z pola, edx = na pole)      ruch musi być w valid_moves
; ----------------------------------------------------------------------------
PROC play_move, 28h, rbx, rsi, rdi, r12
    mov  esi, ecx                       ; skąd
    mov  edi, edx                       ; dokąd
    lea  rax, [board]
    movzx ebx, byte [rax + rsi]         ; figura, która się rusza
    movzx r12d, byte [rax + rdi]        ; co stało na polu docelowym

    cmp  dword [free_step], 0           ; darmowy krok nie ma dalszych skutków
    jne  .plain

    cmp  byte [rax + rdi + FX], FX_BARRICADE
    je   .smash

    mov  eax, r12d
    and  eax, CLASS_MASK
    cmp  eax, KING
    je   .hit_king

    mov  ecx, esi
    mov  edx, edi
    call move_piece
    EVENT EV_WAIT, edi
    test r12d, r12d
    jz   .no_victim
    EVENT EV_HIT, edi, r12d, esi
.no_victim:

    and  ebx, CLASS_MASK
    cmp  ebx, FORK
    je   .charge
    cmp  ebx, RIDER
    je   .landing
    cmp  ebx, BERSERKER
    je   .rampage
    jmp  .finish

.plain:
    mov  ecx, esi
    mov  edx, edi
    call move_piece
    jmp  .finish

; Atak w barykadę niszczy ją, a figura zostaje na miejscu
.smash:
    mov  byte [rax + rdi + FX], 0
    EVENT EV_LUNGE, esi, edi
    EVENT EV_SMASH, edi
    jmp  .finish

; Szarża w Ciemno: skok o 2 odpycha figurę stojącą tuż za celem
.charge:
    mov  ebx, edi
    sub  ebx, esi                       ; +-16 przy skoku o dwa wiersze
    lea  eax, [rbx + 16]
    test eax, ~32                       ; tylko -16 i +16 dają tu 0 lub 32
    jnz  .finish
    sar  ebx, 1                         ; krok o jeden wiersz: +-8
    mov  ecx, edi
    mov  edx, ebx
    call can_push
    test eax, eax
    jz   .finish
    lea  ecx, [rdi + rbx]
    lea  edx, [rcx + rbx]
    call move_piece
    jmp  .finish

; Jeździec: lądowanie na pustym polu ogłusza sąsiednich wrogich Widłowych
.landing:
    test r12d, r12d
    jnz  .finish
    mov  ecx, edi
    mov  edx, STUN_TURNS
    call stun_neighbours
    jmp  .finish

; Berserker: po zbiciu figury darmowy krok na wolne pole obok
.rampage:
    test r12d, r12d
    jz   .finish
    EVENT EV_SHOCK, edi
    mov  [selected], edi
    mov  ecx, edi
    call generate_free_step
    test eax, eax
    jz   .finish
    mov  dword [free_step], 1
    jmp  .ret

; Król Piernik: pierwsze trafienie zabiera 1 HP i odrzuca, drugie kończy grę
.hit_king:
    mov  eax, r12d
    shr  eax, 3
    lea  rcx, [king_hp]
    dec  dword [rcx + rax * 4]
    jz   .king_falls
    EVENT EV_LUNGE, esi, edi
    EVENT EV_KING_HIT, edi, esi
    mov  ecx, esi
    mov  edx, edi
    call throw_back
    jmp  .finish
.king_falls:
    mov  ecx, esi
    mov  edx, edi
    call move_piece
    EVENT EV_WAIT, edi
    EVENT EV_HIT, edi, r12d, esi
    mov  eax, [turn]
    mov  [winner], eax
    EVENT EV_WIN, eax
    call clear_selection
    jmp  .ret

.finish:
    call end_turn
ENDPROC

; ----------------------------------------------------------------------------
; end_turn()            odznacza, odlicza efekty i oddaje ruch przeciwnikowi
; ----------------------------------------------------------------------------
PROC end_turn, 20h, rbx
    mov  dword [free_step], 0
    call clear_selection
    call asm_tick_turn
    xor  dword [turn], 1
ENDPROC

; ----------------------------------------------------------------------------
; void asm_tick_turn(void)
; Koniec tury bieżącego gracza: zmniejsza o 1 ogłuszenie i cooldown jego figur
; oraz czas efektów rozpalonych przez jego przeciwnika. Efekt bez czasu znika.
; ----------------------------------------------------------------------------
align 16
asm_tick_turn:
    lea  rdx, [board]
    mov  r8d, [turn]
    xor  ecx, ecx
.cell:
    movzx eax, byte [rdx + rcx]
    test eax, eax
    jz   .effects
    shr  eax, 3
    cmp  eax, r8d
    jne  .effects
    cmp  byte [rdx + rcx + STUN], 1     ; CF = 1 tylko dla zera
    adc  byte [rdx + rcx + STUN], -1    ; zatem 0 zostaje 0, reszta maleje
    cmp  byte [rdx + rcx + COOLDOWN], 1
    adc  byte [rdx + rcx + COOLDOWN], -1
.effects:
    cmp  byte [rdx + rcx + FX_TIME], 0
    je   .next
    movzx eax, byte [rdx + rcx + FX_OWNER]
    shr  eax, 3
    cmp  eax, r8d
    je   .next
    dec  byte [rdx + rcx + FX_TIME]
    jnz  .next
    mov  byte [rdx + rcx + FX], 0
.next:
    inc  ecx
    cmp  ecx, 64
    jb   .cell
    ret

; ============================================================== skille aktywne

; ----------------------------------------------------------------------------
; use_skill(ecx = pole figury, edx = cel)     cel musi być w skill_moves
; ----------------------------------------------------------------------------
PROC use_skill, 20h, rbx
    mov  ebx, ecx
    lea  rax, [board]
    movzx r8d, byte [rax + rbx]
    and  r8d, CLASS_MASK
    cmp  r8d, KING
    je   .rally
    mov  byte [rax + rbx + COOLDOWN], SKILL_COOLDOWN
    cmp  r8d, ALCHEMIST
    je   .fire
    mov  byte [rax + rdx + FX], FX_BARRICADE
    EVENT EV_BUILD, edx, ebx
    jmp  .finish

.fire:
    EVENT EV_THROW, ebx, edx
    mov  ecx, edx
    call throw_fire
    cmp  dword [winner], NONE
    je   .finish
    call clear_selection
    jmp  .ret

.rally:
    mov  eax, [turn]
    lea  rdx, [rally_used]
    mov  dword [rdx + rax * 4], 1
    EVENT EV_HORN, ebx
    mov  ecx, ebx
    mov  edx, 1
    call rally
.finish:
    call end_turn
ENDPROC

; ----------------------------------------------------------------------------
; throw_fire(ecx = pole)
; Trafiony król traci 1 HP, a przy ostatnim ginie i kończy grę. Pozostałe
; figury mają 1 HP, więc giną. Na polu zostaje płomień.
; ----------------------------------------------------------------------------
align 16
throw_fire:
    lea  rdx, [board]
    mov  r8d, [turn]
    movzx eax, byte [rdx + rcx]
    test eax, eax
    jz   .ignite
    mov  r9d, eax
    and  r9d, CLASS_MASK
    cmp  r9d, KING
    jne  .kill
    shr  eax, 3
    lea  r9, [king_hp]
    dec  dword [r9 + rax * 4]
    jz   .king_falls
    EVENT EV_KING_HIT, ecx, NONE
    jmp  .ignite
.king_falls:
    mov  [winner], r8d
    EVENT EV_HIT, ecx, BLUE | KING, NONE
    movzx eax, byte [rdx + rcx]
    mov  [r10 + EV_B], eax
    EVENT EV_WIN, r8d
    jmp  .remove
.kill:
    EVENT EV_HIT, ecx, eax, NONE
.remove:
    mov  byte [rdx + rcx], 0
    mov  byte [rdx + rcx + STUN], 0
    mov  byte [rdx + rcx + COOLDOWN], 0
.ignite:
    shl  r8d, 3
    mov  byte [rdx + rcx + FX], FX_FIRE
    mov  byte [rdx + rcx + FX_TIME], FIRE_TURNS
    mov  [rdx + rcx + FX_OWNER], r8b
    EVENT EV_IGNITE, ecx
    ret

; ----------------------------------------------------------------------------
; int rally(ecx = pole króla, edx = 1: przesuń, 0: tylko policz)
; Sąsiedni sojusznicy idą o 1 pole do przodu, jeśli jest wolne. Najpierw rząd
; przed królem, żeby zwolnił miejsce następnym. Zwraca liczbę przesuniętych.
; ----------------------------------------------------------------------------
PROC rally, 38h, rbx, rbp, rsi, rdi, r12, r13, r14, r15
%define rally_rows  dword [rsp + 20h]
%define rally_moved dword [rsp + 24h]
    lea  rsi, [board]
    mov  r15d, edx
    movzx r12d, byte [rsi + rcx]
    and  r12d, PLAYER_BIT
    lea  r13d, [r12 * 2 - 8]            ; krok do przodu: -8 albo +8
    lea  ebp, [rcx + r13]               ; pole przed królem
    mov  r14d, ecx
    and  r14d, 7                        ; kolumna króla
    mov  rally_rows, 3
    mov  rally_moved, 0
.row:
    cmp  ebp, 64
    jae  .next_row
    mov  ebx, -1                        ; kolumna względem króla
.column:
    lea  eax, [r14 + rbx]
    cmp  eax, 7
    ja   .next
    lea  edi, [rbp + rbx]
    movzx eax, byte [rsi + rdi]
    test eax, eax
    jz   .next
    mov  ecx, eax
    and  ecx, PLAYER_BIT
    cmp  ecx, r12d
    jne  .next
    and  eax, CLASS_MASK
    cmp  eax, KING
    je   .next
    lea  ecx, [rdi + r13]
    cmp  ecx, 64
    jae  .next
    mov  edx, r12d
    call can_enter
    test eax, eax
    jz   .next
    inc  rally_moved
    test r15d, r15d
    jz   .next
    mov  ecx, edi
    lea  edx, [rdi + r13]
    call move_piece
.next:
    inc  ebx
    cmp  ebx, 1
    jle  .column
.next_row:
    sub  ebp, r13d
    dec  rally_rows
    jnz  .row
    mov  eax, rally_moved
ENDPROC

; ----------------------------------------------------------------------------
; generate_skill(ecx = pole)            wypełnia skill_moves dla figury
; ----------------------------------------------------------------------------
PROC generate_skill, 28h, rbx, rsi, rdi, r12
    lea  rsi, [board]
    mov  ebx, ecx
    movzx eax, byte [rsi + rbx]
    mov  r12d, eax
    and  r12d, PLAYER_BIT
    and  eax, CLASS_MASK
    cmp  eax, KING
    je   .king
    cmp  byte [rsi + rbx + COOLDOWN], 0
    jne  .ret
    mov  edi, 1                         ; zasięg Górnika
    cmp  eax, MINER
    je   .scan
    mov  edi, FIRE_RANGE
    cmp  eax, ALCHEMIST
    jne  .ret

.scan:
    mov  [rsp + 20h], edi
    xor  edi, edi
.cell:
    movzx eax, byte [rsi + rdi]
    movzx edx, byte [rsi + rdi + FX]
    cmp  dword [rsp + 20h], FIRE_RANGE
    je   .fire_target
    or   eax, edx                       ; barykada: bez figury i bez efektu
    jnz  .next
    jmp  .distance
.fire_target:
    cmp  edx, FX_FIRE                   ; nie w grzyb i nie w barykadę
    ja   .next
    test eax, eax
    jz   .distance
    and  eax, PLAYER_BIT
    cmp  eax, r12d                      ; nie we własnych
    je   .next
.distance:
    mov  ecx, ebx
    mov  edx, edi
    mov  r8d, [rsp + 20h]
    call in_range
    mov  [rsi + rdi + SKILLS], al
.next:
    inc  edi
    cmp  edi, 64
    jb   .cell
    jmp  .ret

.king:
    mov  eax, [turn]
    lea  rdx, [rally_used]
    cmp  dword [rdx + rax * 4], 0
    jne  .ret
    mov  ecx, ebx
    xor  edx, edx
    call rally                          ; bez sensu, gdy nikt się nie ruszy
    test eax, eax
    setnz [rsi + rbx + SKILLS]
ENDPROC

; ----------------------------------------------------------------------------
; int in_range(ecx = skąd, edx = dokąd, r8d = zasięg)
; Odległość jak ruch króla (skos = 1). Barykada na linii lotu zasłania cel;
; figury nie zasłaniają. Pole pośrednie k z n: przesunięcie * k / n, zaokrąglone.
; ----------------------------------------------------------------------------
PROC in_range, 8, rbx, rsi, rdi, r12, r13, r14
    lea  rsi, [board]
    mov  ebx, ecx                       ; skąd
    mov  r9d, edx
    shr  r9d, 3
    mov  eax, ecx
    shr  eax, 3
    sub  r9d, eax                       ; r9d = różnica wierszy
    mov  r10d, edx
    and  r10d, 7
    mov  eax, ecx
    and  eax, 7
    sub  r10d, eax                      ; r10d = różnica kolumn

    mov  r12d, 8                        ; kroki o znaku różnic
    mov  r13d, 1
    test r9d, r9d
    jns  .row_positive
    neg  r9d
    neg  r12d
.row_positive:
    test r10d, r10d
    jns  .column_positive
    neg  r10d
    neg  r13d
.column_positive:
    mov  edi, r9d
    cmp  edi, r10d
    cmovb edi, r10d                     ; n = odległość
    xor  eax, eax
    test edi, edi
    jz   .ret
    cmp  edi, r8d
    ja   .ret

    mov  r14d, 1                        ; k
.between:
    cmp  r14d, edi
    jae  .clear
    lea  r8d, [rdi * 2]
    mov  eax, r9d
    imul eax, r14d
    lea  eax, [rdi + rax * 2]
    xor  edx, edx
    div  r8d
    imul eax, r12d
    lea  r11d, [rbx + rax]              ; pole po przesunięciu w wierszach
    mov  eax, r10d
    imul eax, r14d
    lea  eax, [rdi + rax * 2]
    xor  edx, edx
    div  r8d
    imul eax, r13d
    add  r11d, eax
    xor  eax, eax
    cmp  byte [rsi + r11 + FX], FX_BARRICADE
    je   .ret
    inc  r14d
    jmp  .between
.clear:
    mov  eax, 1
ENDPROC

; ============================================================ generator ruchów

; ----------------------------------------------------------------------------
; generate_moves(ecx = pole)            wypełnia valid_moves i skill_moves
; ----------------------------------------------------------------------------
PROC generate_moves, 30h, rbx
    mov  ebx, ecx
    call clear_moves
    lea  rax, [board]
    cmp  byte [rax + rbx + STUN], 0
    jne  .ret                           ; ogłuszony nie robi nic
    mov  ecx, ebx
    call generate_skill

    lea  rax, [board]
    movzx eax, byte [rax + rbx]
    and  eax, CLASS_MASK
    cmp  eax, FORK
    je   .fork

    lea  r11, [class_moves]
    lea  r10, [r11 + rax * 8 - MINER * 8]
    movsxd rdx, dword [r10]
    add  rdx, r11
    movzx r8d, byte [r10 + 4]
    movzx r9d, byte [r10 + 5]
    movzx eax, byte [r10 + 6]
    mov  [rsp + 20h], eax
    mov  ecx, ebx
    call slide

    lea  rax, [board]
    movzx eax, byte [rax + rbx]
    and  eax, CLASS_MASK
    cmp  eax, RIDER
    jne  .ret
    mov  ecx, ebx
    call mark_stun_landings
    jmp  .ret
.fork:
    mov  ecx, ebx
    call fork_moves
ENDPROC

; ----------------------------------------------------------------------------
; slide(ecx = pole, rdx = kierunki, r8d = ich liczba, r9d = zasięg,
;       piąty = ile przeszkód wolno przeskoczyć w każdym kierunku)
; Wspólne dla klas 2..6. Przeszkodą jest figura, barykada i wrogi płomień.
; Wrogą figurę i barykadę można zaatakować, o ile nie zasłania jej płomień.
; Wolne pola za przeskoczoną przeszkodą to umiejętność (3).
; ----------------------------------------------------------------------------
PROC slide, 8, rbx, rbp, rsi, rdi, r12, r13, r14, r15
%define jumps_left dword [rsp]
%define step_mark  dword [rsp + 4]
    lea  rsi, [board]
    movzx r11d, byte [rsi + rcx]
    and  r11d, PLAYER_BIT               ; właściciel figury
    mov  r14d, ecx
    shr  r14d, 3                        ; wiersz startowy
    mov  r15d, ecx
    and  r15d, 7                        ; kolumna startowa
    mov  edi, [ARG5]

.direction:
    movsx r12d, byte [rdx]
    movsx r13d, byte [rdx + 1]
    mov  ebx, r14d
    mov  ebp, r15d
    mov  ecx, r9d
    mov  jumps_left, edi
    mov  step_mark, MOVE_STEP
.step:
    add  ebx, r12d
    cmp  ebx, 7
    ja   .next_direction                ; bez znaku: łapie też -1
    add  ebp, r13d
    cmp  ebp, 7
    ja   .next_direction
    lea  eax, [rbp + rbx * 8]
    movzx r10d, byte [rsi + rax + FX]
    cmp  r10d, FX_BARRICADE
    je   .attack
    cmp  r10d, FX_FIRE
    jne  .no_fire
    cmp  [rsi + rax + FX_OWNER], r11b
    jne  .obstacle
.no_fire:
    movzx r10d, byte [rsi + rax]
    test r10d, r10d
    jnz  .piece
    mov  r10d, step_mark
    mov  [rsi + rax + MOVES], r10b
    jmp  .continue
.piece:
    and  r10d, PLAYER_BIT
    cmp  r10d, r11d
    je   .obstacle
.attack:
    mov  byte [rsi + rax + MOVES], MOVE_CAPTURE
.obstacle:
    dec  jumps_left
    js   .next_direction
    mov  step_mark, MOVE_SKILL
.continue:
    dec  ecx
    jnz  .step
.next_direction:
    add  rdx, 2
    dec  r8d
    jnz  .direction
ENDPROC

; ----------------------------------------------------------------------------
; fork_moves(ecx = pole)    Widłowy: 1 w przód, bicie na skos, skok z linii
;                           startowej o 2 (droga i cel muszą być wolne)
; ----------------------------------------------------------------------------
PROC fork_moves, 28h, rbx, rsi, rdi, r12
    lea  rsi, [board]
    mov  ebx, ecx
    movzx r12d, byte [rsi + rbx]
    and  r12d, PLAYER_BIT
    mov  edi, -8                        ; Czerwoni idą w górę planszy
    mov  eax, 6                         ; ich linia startowa
    mov  ecx, 8
    mov  edx, 1
    test r12d, r12d
    cmovnz edi, ecx
    cmovnz eax, edx
    mov  edx, ebx
    shr  edx, 3
    cmp  edx, eax
    sete al
    mov  [rsp + 20h], al                ; czy stoi na linii startowej

    lea  ecx, [rbx + rdi]
    cmp  ecx, 64
    jae  .ret                           ; ostatni wiersz
    mov  edx, r12d
    call can_enter
    test eax, eax
    jz   .captures
    lea  ecx, [rbx + rdi]
    mov  byte [rsi + rcx + MOVES], MOVE_STEP

    cmp  byte [rsp + 20h], 0
    je   .captures
    lea  ecx, [rbx + rdi * 2]
    mov  edx, r12d
    call can_enter
    test eax, eax
    jz   .captures
    lea  ecx, [rbx + rdi * 2]
    mov  edx, edi
    call can_push
    lea  ecx, [rbx + rdi * 2]
    lea  eax, [rax * 2 + MOVE_STEP]     ; 1 = zwykły skok, 3 = szarża
    mov  [rsi + rcx + MOVES], al

.captures:
    lea  ecx, [rbx + rdi]
    test ecx, 7                         ; kolumna 0 nie ma lewego skosu
    jz   .right
    dec  ecx
    mov  edx, r12d
    call try_capture
.right:
    lea  ecx, [rbx + rdi + 1]
    test ecx, 7                         ; kolumna 7 nie ma prawego skosu
    jz   .ret
    mov  edx, r12d
    call try_capture
ENDPROC

; ----------------------------------------------------------------------------
; try_capture(ecx = pole, edx = RED lub BLUE)
; Oznacza bicie, jeśli stoi tam przeciwnik podanego gracza albo barykada
; ----------------------------------------------------------------------------
align 16
try_capture:
    lea  r8, [board]
    movzx eax, byte [r8 + rcx + FX]
    cmp  eax, FX_BARRICADE
    je   .yes
    cmp  eax, FX_FIRE
    jne  .piece
    cmp  [r8 + rcx + FX_OWNER], dl
    jne  .no                            ; wrogi płomień
.piece:
    movzx eax, byte [r8 + rcx]
    test eax, eax
    jz   .no
    and  eax, PLAYER_BIT
    cmp  eax, edx
    je   .no
.yes:
    mov  byte [r8 + rcx + MOVES], MOVE_CAPTURE
.no:
    ret

; ----------------------------------------------------------------------------
; mark_stun_landings(ecx = pole Jeźdźca)
; Zwykłe ruchy, po których ktoś zostanie ogłuszony, zmienia na umiejętność (3)
; ----------------------------------------------------------------------------
PROC mark_stun_landings, 20h, rbx, rsi, rdi
    lea  rsi, [board]
    xor  ebx, ebx
.cell:
    cmp  byte [rsi + rbx + MOVES], MOVE_STEP
    jne  .next
    mov  ecx, ebx
    xor  edx, edx                       ; tylko policz, nie ogłuszaj
    call stun_neighbours
    test eax, eax
    jz   .next
    mov  byte [rsi + rbx + MOVES], MOVE_SKILL
.next:
    inc  ebx
    cmp  ebx, 64
    jb   .cell
ENDPROC

; ----------------------------------------------------------------------------
; int stun_neighbours(ecx = pole, edx = na ile tur, 0 = tylko policz)
; Zwraca liczbę Widłowych przeciwnika (wobec turn) na ośmiu polach obok.
; ----------------------------------------------------------------------------
PROC stun_neighbours, 10h, rbx, rsi, rdi
    lea  rsi, [board]
    lea  r8, [dirs_all]
    mov  r9d, [turn]
    xor  r9d, 1
    lea  r9d, [r9 * 8 + FORK]           ; szukana figura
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
    cmp  [rsi + r11], r9b
    jne  .next
    inc  eax
    test edx, edx
    jz   .next
    mov  [rsi + r11 + STUN], dl
    push r10
    EVENT EV_STUN, r11d
    pop  r10
.next:
    add  r8, 2
    dec  r10d
    jnz  .neighbour
ENDPROC

; ----------------------------------------------------------------------------
; int generate_free_step(ecx = pole)
; Darmowy krok Berserkera: wolne pola obok, bez bicia. Zwraca ich liczbę.
; ----------------------------------------------------------------------------
PROC generate_free_step, 30h, rbx
    mov  ebx, ecx
    call clear_moves
    mov  ecx, ebx
    lea  rdx, [dirs_all]
    mov  r8d, 8
    mov  r9d, 1
    mov  dword [rsp + 20h], 0
    call slide

    lea  rdx, [valid_moves]
    xor  eax, eax
    xor  ecx, ecx
.cell:
    cmp  byte [rdx + rcx], MOVE_STEP
    mov  r8d, 0                         ; mov nie rusza flag
    jne  .store
    mov  r8d, MOVE_SKILL
    inc  eax
.store:
    mov  [rdx + rcx], r8b
    inc  ecx
    cmp  ecx, 64
    jb   .cell
ENDPROC

; =========================================================== operacje na polach

; ----------------------------------------------------------------------------
; int can_enter(ecx = pole, edx = RED lub BLUE)
; 1, gdy figura tego gracza może tam stanąć: bez figury, barykady i wrogiego ognia
; ----------------------------------------------------------------------------
align 16
can_enter:
    lea  r8, [board]
    xor  eax, eax
    cmp  byte [r8 + rcx], 0
    jne  .no
    movzx r9d, byte [r8 + rcx + FX]
    cmp  r9d, FX_BARRICADE
    je   .no
    cmp  r9d, FX_FIRE
    jne  .yes
    cmp  [r8 + rcx + FX_OWNER], dl
    jne  .no
.yes:
    inc  eax
.no:
    ret

; ----------------------------------------------------------------------------
; int can_push(ecx = cel szarży, edx = krok -8 lub +8)
; 1, gdy tuż za celem stoi figura, a może ona wejść na pole za nią
; ----------------------------------------------------------------------------
align 16
can_push:
    xor  eax, eax
    add  ecx, edx                       ; pole odpychanej figury
    cmp  ecx, 64
    jae  .no
    lea  r8, [board]
    movzx r9d, byte [r8 + rcx]
    test r9d, r9d
    jz   .no
    add  ecx, edx                       ; pole, na które poleci
    mov  edx, r9d
    and  edx, PLAYER_BIT
    cmp  ecx, 64
    jb   can_enter
.no:
    ret

; ----------------------------------------------------------------------------
; move_piece(ecx = z pola, edx = na pole)
; Przenosi figurę z ogłuszeniem i cooldownem. Przechodzi tędy każdy ruch, więc
; tu jest też awans: Widłowy na ostatnim wierszu staje się Berserkerem.
; Jeśli na nowym polu rośnie magiczny grzyb, zeruje cooldown figury, a grzyb
; przeskakuje na losowe puste pole.
; Liść: korzysta tylko z rejestrów ulotnych, jak plant_mushroom.
; ----------------------------------------------------------------------------
align 16
move_piece:
    EVENT EV_MOVE, ecx, edx
    lea  rax, [board]
%macro CARRY 1
    movzx r8d, byte [rax + rcx + %1]
    mov  byte [rax + rcx + %1], 0
    mov  [rax + rdx + %1], r8b
%endmacro
    CARRY 0
    CARRY STUN
    CARRY COOLDOWN

    mov  r8d, RED | FORK                ; kto awansuje w wierszu 0
    cmp  edx, 8
    jb   .last_row
    mov  r8d, BLUE | FORK               ; a kto w wierszu 7
    cmp  edx, 7 * 8
    jb   .landed
.last_row:
    cmp  [rax + rdx], r8b
    jne  .landed
    add  byte [rax + rdx], BERSERKER - FORK     ; bit gracza zostaje
    mov  byte [rax + rdx + COOLDOWN], 0
    EVENT EV_PROMOTE, edx
.landed:
    cmp  byte [rax + rdx + FX], FX_MUSHROOM
    je   .mushroom
    ret
.mushroom:
    mov  byte [rax + rdx + COOLDOWN], 0
    mov  byte [rax + rdx + FX], 0
    EVENT EV_EAT, edx, edx
    ; dalej plant_mushroom

; ----------------------------------------------------------------------------
; plant_mushroom(edx = pole figury, która zebrała poprzedni)
; Nowy grzyb na losowym polu bez figury i bez efektu.
; Generator LCG: x = x * 1103515245 + 12345 (mod 2^32), wynik z bitów 16..30.
; Liść: korzysta tylko z rejestrów ulotnych.
; ----------------------------------------------------------------------------
plant_mushroom:
    mov  r11d, edx
    lea  r8, [board]
    xor  ecx, ecx
    xor  r9d, r9d                       ; ile jest wolnych pól
.count:
    movzx eax, byte [r8 + rcx]
    or   al, [r8 + rcx + FX]
    cmp  al, 1                          ; CF = 1 tylko dla zera
    adc  r9d, 0
    inc  ecx
    cmp  ecx, 64
    jb   .count
    test r9d, r9d
    jz   .none

    imul eax, [rng], 1103515245
    add  eax, 12345
    mov  [rng], eax
    shr  eax, 16
    and  eax, 7FFFh
    xor  edx, edx
    div  r9d                            ; edx = numer wolnego pola

    mov  ecx, -1
.find:
    inc  ecx
    movzx eax, byte [r8 + rcx]
    or   al, [r8 + rcx + FX]
    jnz  .find
    dec  edx
    jns  .find
    mov  byte [r8 + rcx + FX], FX_MUSHROOM
    EVENT EV_SPROUT, ecx, r11d
.none:
    ret

; ----------------------------------------------------------------------------
; throw_back(ecx = pole atakującego, edx = pole króla)
; Odrzuca atakującego o 1 pole w stronę przeciwną do króla. Gdy to pole jest
; zajęte albo poza planszą, atakujący zostaje tam, skąd uderzył.
; ----------------------------------------------------------------------------
PROC throw_back, 30h, rbx
    mov  ebx, ecx
    mov  r8d, ecx                       ; wiersz + sgn(wiersz - wiersz króla)
    shr  r8d, 3
    mov  r9d, edx
    shr  r9d, 3
    xor  eax, eax
    xor  r10d, r10d
    cmp  r8d, r9d
    setg al
    setl r10b
    sub  eax, r10d
    add  r8d, eax
    cmp  r8d, 7
    ja   .ret

    and  ecx, 7                         ; to samo dla kolumny
    and  edx, 7
    xor  eax, eax
    xor  r10d, r10d
    cmp  ecx, edx
    setg al
    setl r10b
    sub  eax, r10d
    add  ecx, eax
    cmp  ecx, 7
    ja   .ret

    lea  ecx, [rcx + r8 * 8]
    mov  [rsp + 20h], ecx
    lea  rdx, [board]
    movzx edx, byte [rdx + rbx]
    and  edx, PLAYER_BIT
    call can_enter
    test eax, eax
    jz   .ret
    mov  ecx, ebx
    mov  edx, [rsp + 20h]
    call move_piece
ENDPROC

; ----------------------------------------------------------------------------
; next_event() -> r10   wolny wpis kolejki; nadmiar trafia w ostatni wpis
; Zachowuje wszystkie inne rejestry, dlatego wolno ją wołać także z liści.
; ----------------------------------------------------------------------------
align 16
next_event:
    push rax
    mov  eax, [event_count]
    cmp  eax, EV_MAX - 1
    jae  .full
    inc  dword [event_count]
.full:
    shl  eax, 4
    lea  r10, [events]
    add  r10, rax
    pop  rax
    ret

; ----------------------------------------------------------------------------
; clear_selection()     brak zaznaczenia oraz puste valid_moves i skill_moves
; clear_moves()         puste valid_moves i skill_moves (leżą obok siebie)
; ----------------------------------------------------------------------------
align 16
clear_selection:
    mov  dword [selected], NONE
clear_moves:
    lea  rdx, [valid_moves]
    xor  eax, eax
    mov  ecx, (64 + 64) / 8
.qword:
    mov  [rdx + rcx * 8 - 8], rax
    dec  ecx
    jnz  .qword
    ret

; ==================================================== wskaźniki dla COBOL-a i C
; Wszystkie bez argumentów, wynik w RAX.

align 16
asm_get_board_ptr:                      ; unsigned char[64]
    lea  rax, [board]
    ret

align 16
asm_get_fx_ptr:                         ; unsigned char[64]
    lea  rax, [tile_fx]
    ret

align 16
asm_get_moves_ptr:                      ; unsigned char[64]
    lea  rax, [valid_moves]
    ret

align 16
asm_get_skill_ptr:                      ; unsigned char[64]
    lea  rax, [skill_moves]
    ret

align 16
asm_get_cooldown_ptr:                   ; unsigned char[64]
    lea  rax, [cooldown]
    ret

align 16
asm_get_fx_owner_ptr:                   ; unsigned char[64]
    lea  rax, [fx_owner]
    ret

align 16
asm_get_stun_ptr:                       ; unsigned char[64]
    lea  rax, [stun]
    ret

align 16
asm_get_game_state:                     ; int: kolejność jak od etykiety turn
    lea  rax, [turn]
    ret

%include "ai.asm"
%include "render.asm"
%include "sound.asm"
