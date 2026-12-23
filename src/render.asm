; ============================================================================
; Układ ekranu, HUD i animacje (dołączane przez engine.asm)
;
; asm_build_scene układa w pamięci listę sprite'ów do narysowania, a shim.c
; tylko przepisuje ją na wywołania raylib. Tu nie ma liczb zmiennoprzecinkowych:
; pozycje i rozmiary są w 1/16 piksela układu 1280x800.
;
; Wpis listy to 8 liczb int: tekstura, x, y, szerokość, wysokość, górny i dolny
; brzeg wycinka tekstury (w 1/1024 jej wysokości), kolor 0xRRGGBBAA.
; ============================================================================

global asm_build_scene
global asm_hit_test
global asm_scene
global asm_texture_names

; ------------------------------------------------------------------- tekstury
; TEX nazwa...   dopisuje nazwę pliku do listy i definiuje jej numer T_nazwa
%assign tex_count 0
%macro TEX 1-*
    %rep %0
        T_%1 equ tex_count
        %defstr %%name %1
        db %%name, 0
        %assign tex_count tex_count + 1
        %rotate 1
    %endrep
%endmacro

section .rdata
asm_texture_names:                      ; nazwy bez "assets/" i ".png", pusta kończy
    TEX background, panel_red, panel_blue, heart, heart_blue
    TEX birch_0, birch_1, birch_2, birch_3, moss_0, moss_1, moss_2, moss_3
    TEX select, turn, shadow, stun, frost, pip, fire_ring, smoke, white
    TEX rune_step_0, rune_step_1, rune_step_2, rune_step_3, rune_capture, rune_skill
    TEX fire, barricade, mushroom, horn, no_skill, digit_1, digit_2, digit_3
    TEX gnome_0_1, gnome_0_2, gnome_0_3, gnome_0_4, gnome_0_5, gnome_0_6
    TEX gnome_1_1, gnome_1_2, gnome_1_3, gnome_1_4, gnome_1_5, gnome_1_6
    TEX name_1, name_2, name_3, name_4, name_5, name_6
    TEX turn_0, turn_1, turn_wait, turn_cpu
    TEX win_red, win_blue, button, again, mode_two, mode_cpu
    db 0

; --------------------------------------------------------------- stałe układu
%define PX(n) ((n) * 16)

SCREEN_W        equ 1280
SCREEN_H        equ 800
CELL_W          equ 88
CELL_H          equ 76
CELL_EDGE       equ 16
BOARD_X         equ (SCREEN_W - 8 * CELL_W) / 2
BOARD_Y         equ 118
GROUND          equ CELL_H - 13         ; linia stóp figury w polu

GNOME_W         equ 57
GNOME_H         equ 126
FX_SIZE         equ 68

PANEL_W         equ 240
PANEL_H         equ 752
PANEL_Y         equ 24
PANEL_X_RED     equ 16
PANEL_X_BLUE    equ SCREEN_W - 16 - PANEL_W
LABEL_W         equ 220
LABEL_H         equ 32

BUTTON_W        equ 260
BUTTON_H        equ 48
MODE_X          equ (SCREEN_W - BUTTON_W) / 2
MODE_Y          equ 750
BANNER_W        equ 640
BANNER_H        equ 220
BANNER_X        equ (SCREEN_W - BANNER_W) / 2
BANNER_Y        equ (SCREEN_H - BANNER_H) / 2
AGAIN_X         equ (SCREEN_W - BUTTON_W) / 2
AGAIN_Y         equ BANNER_Y + 126

; Kody zwracane przez asm_hit_test oprócz pól 0..63
HIT_NOTHING     equ -1
HIT_AGAIN       equ 64
HIT_MODE        equ 65

MOVE_MS         equ 150                 ; czas przesunięcia figury
HOP             equ 9                   ; o ile pikseli podskakuje w połowie drogi
HAT_END         equ 410                 ; czapka to górne 410/1024 sprite'a
HAT_STRIPS      equ 10
SMOKE_MS        equ 2600                ; życie jednego kłębu dymu
SMOKE_PUFFS     equ 4

WHITE           equ 0FFFFFFFFh
C_STUNNED       equ 82BEFFFFh
C_LOST          equ 463729A0h
C_DIMMED        equ 8C8278A0h
C_FIRE_RED      equ 0FF3C32FFh
C_FIRE_BLUE     equ 4682FFFFh
C_DIM_SCREEN    equ 0C060282h

SCENE_MAX       equ 1024

section .bss
asm_scene       resd SCENE_MAX * 8
scene_spill     resd 8                  ; tu trafia nadmiar, gdyby lista się zapełniła
scene_count     resd 1
now_ms          resd 1

section .text

; ----------------------------------------------------------------------------
; emit(ecx = tekstura, edx = x, r8d = y, r9d = szerokość, [5] = wysokość,
;      [6] = kolor)     dopisuje sprite, w rax zwraca wskaźnik do wpisu
; ----------------------------------------------------------------------------
align 16
emit:
    mov  eax, [scene_count]
    lea  r10, [scene_spill]
    cmp  eax, SCENE_MAX
    jae  .store
    inc  dword [scene_count]
    shl  eax, 5
    lea  r10, [asm_scene]
    add  r10, rax
.store:
    mov  [r10], ecx
    mov  [r10 + 4], edx
    mov  [r10 + 8], r8d
    mov  [r10 + 12], r9d
    mov  eax, [rsp + 28h]
    mov  [r10 + 16], eax
    mov  dword [r10 + 20], 0
    mov  dword [r10 + 24], 1024
    mov  eax, [rsp + 30h]
    mov  [r10 + 28], eax
    mov  rax, r10
    ret

; DRAW x, y, szerokość, wysokość, kolor     numer tekstury jest już w ecx.
; Funkcja musi mieć w PROC co najmniej 30h bajtów. Argumenty nie mogą używać
; rejestrów edx, r8d, r9d, chyba że trafiają na swoje własne miejsce.
%macro DRAW 5
    %ifnidni %1, edx
        lea  edx, [abs %1]
    %endif
    %ifnidni %2, r8d
        lea  r8d, [abs %2]
    %endif
    mov  r9d, %3
    mov  dword [rsp + 20h], %4
    mov  dword [rsp + 28h], %5
    call emit
%endmacro

; ----------------------------------------------------------------------------
; int wave(ecx = faza)      sinus przybliżony parabolą, okres 1024, wynik +-1024
; ----------------------------------------------------------------------------
align 16
wave:
    mov  edx, ecx
    and  edx, 511
    mov  eax, 512
    sub  eax, edx
    imul eax, edx                       ; 0..65536
    shr  eax, 6
    test ecx, 512
    jz   .positive
    neg  eax
.positive:
    ret

; ----------------------------------------------------------------------------
; int pulse(ecx = przesunięcie fazy)    biały z pulsującą przezroczystością
; ----------------------------------------------------------------------------
PROC pulse, 28h
    mov  eax, [now_ms]
    imul eax, eax, 5
    shr  eax, 3                         ; okres ok. 1,6 s
    add  ecx, eax
    call wave
    sar  eax, 5                         ; -32..32
    lea  eax, [rax - 1 - 46]            ; alfa 177..241
ENDPROC

; ----------------------------------------------------------------------------
; cell_origin(ecx = pole)       eax = x, edx = y lewego górnego rogu (1/16 px)
; ----------------------------------------------------------------------------
align 16
cell_origin:
    mov  eax, ecx
    and  eax, 7
    imul eax, eax, PX(CELL_W)
    add  eax, PX(BOARD_X)
    mov  edx, ecx
    shr  edx, 3
    imul edx, edx, PX(CELL_H)
    add  edx, PX(BOARD_Y)
    ret

; ----------------------------------------------------------------------------
; int asm_build_scene(board, fx, int zaznaczone pole, int czas w ms)
; Buduje listę asm_scene dla jednej klatki i zwraca liczbę wpisów.
; ----------------------------------------------------------------------------
PROC asm_build_scene, 30h, rbx, rsi, rdi
    mov  rsi, rcx                       ; board
    mov  rdi, rdx                       ; tile_fx
    mov  ebx, r8d                       ; zaznaczone pole
    mov  eax, 1
    cmp  r9d, eax
    cmovb r9d, eax                      ; 0 w anim_start znaczy "nie ruszył"
    mov  [now_ms], r9d
    mov  dword [scene_count], 0
    call update_animations

    mov  ecx, T_background
    DRAW PX(0), PX(0), PX(SCREEN_W), PX(SCREEN_H), WHITE
    xor  ecx, ecx
    mov  edx, ebx
    call scene_panel
    mov  ecx, 1
    mov  edx, ebx
    call scene_panel
    call scene_mode_button

    call scene_tiles
    cmp  ebx, 64
    jae  .no_selection
    mov  ecx, ebx
    call cell_origin
    mov  ecx, T_select
    mov  r8d, edx
    DRAW rax, r8d, PX(CELL_W), PX(CELL_H), WHITE
    call scene_runes
    movzx ecx, byte [rsi + rbx]
    and  ecx, CLASS_MASK
    call scene_skill_targets
.no_selection:

    mov  rcx, rsi
    mov  rdx, rdi
    mov  r8d, ebx
    call scene_pieces
    mov  rcx, rdi
    call scene_smoke
    call scene_victory
    mov  eax, [scene_count]
ENDPROC

; ----------------------------------------------------------------------------
; update_animations()
; Pierwsza klatka po ruchu zapisuje jego początek, a po MOVE_MS ruch się kończy.
; ----------------------------------------------------------------------------
align 16
update_animations:
    lea  rdx, [board]
    mov  r8d, [now_ms]
    xor  ecx, ecx
.cell:
    cmp  byte [rdx + rcx + ANIM_FROM], 0
    je   .next
    cmp  byte [rdx + rcx], 0            ; figura zdążyła zginąć
    je   .stop
    mov  eax, [rdx + rcx * 4 + ANIM_START]
    test eax, eax
    jnz  .running
    mov  [rdx + rcx * 4 + ANIM_START], r8d
    jmp  .next
.running:
    neg  eax
    add  eax, r8d
    cmp  eax, MOVE_MS
    jb   .next
.stop:
    mov  byte [rdx + rcx + ANIM_FROM], 0
    mov  dword [rdx + rcx * 4 + ANIM_START], 0
.next:
    inc  ecx
    cmp  ecx, 64
    jb   .cell
    ret

; ================================================================== plansza

; ----------------------------------------------------------------------------
; scene_tiles()     od góry: niższy rząd zasłania bok wyższego
; ----------------------------------------------------------------------------
PROC scene_tiles, 30h, rbx
    xor  ebx, ebx
.cell:
    mov  ecx, ebx
    call cell_origin
    mov  r8d, edx
    mov  r10d, ebx                      ; odmiana = (3w + k/2 + w/4) mod 4
    shr  r10d, 3
    mov  r11d, ebx
    and  r11d, 7
    lea  ecx, [r10 + r11]               ; parzystość: brzoza albo mech
    and  ecx, 1
    shr  r11d, 1
    lea  r11d, [r11 + r10 * 2]
    add  r11d, r10d
    shr  r10d, 2
    add  r11d, r10d
    and  r11d, 3
    lea  ecx, [r11 + rcx * 4 + T_birch_0]
    DRAW rax, r8d, PX(CELL_W), PX(CELL_H + CELL_EDGE), WHITE
    inc  ebx
    cmp  ebx, 64
    jb   .cell
ENDPROC

; ----------------------------------------------------------------------------
; scene_runes()     cyjan = ruch, złoto = bicie, złoto z cyjanem = umiejętność
; ----------------------------------------------------------------------------
PROC scene_runes, 38h, rbx, rsi
    lea  rsi, [valid_moves]
    xor  ebx, ebx
.cell:
    cmp  byte [rsi + rbx], 0
    je   .next
    mov  eax, ebx
    shr  eax, 3
    mov  ecx, ebx
    and  ecx, 7
    add  ecx, eax
    imul ecx, ecx, -80                  ; fala biegnie po skosie
    call pulse
    mov  [rsp + 30h], eax

    mov  ecx, ebx
    call cell_origin
    mov  r8d, edx
    movzx r10d, byte [rsi + rbx]
    lea  ecx, [r10 + T_rune_capture - MOVE_CAPTURE]
    cmp  r10d, MOVE_STEP
    jne  .draw
    mov  ecx, ebx                       ; zwykły ruch ma cztery różne runy
    shr  ecx, 3
    mov  r10d, ebx
    and  r10d, 7
    lea  r10d, [r10 + r10 * 2]
    add  ecx, r10d
    and  ecx, 3
    add  ecx, T_rune_step_0
.draw:
    mov  r10d, [rsp + 30h]
    DRAW rax, r8d, PX(CELL_W), PX(CELL_H), r10d
.next:
    inc  ebx
    cmp  ebx, 64
    jb   .cell
ENDPROC

; ----------------------------------------------------------------------------
; scene_skill_targets(ecx = klasa zaznaczonej figury)
; Mała ikona w rogu pola, bo to samo pole może mieć też runę zwykłego ruchu.
; ----------------------------------------------------------------------------
PROC scene_skill_targets, 38h, rbx, rsi, rdi, r12
    lea  rsi, [skill_moves]
    mov  edi, ecx
    xor  ecx, ecx
    call pulse
    mov  r12d, eax
    xor  ebx, ebx
.cell:
    cmp  byte [rsi + rbx], 0
    je   .next
    mov  ecx, ebx
    call cell_origin
    mov  [rsp + 30h], eax
    mov  [rsp + 34h], edx
    cmp  edi, KING
    je   .king
    mov  ecx, T_shadow
    mov  r8d, edx
    DRAW rax + PX(CELL_W - 35), r8 + PX(CELL_H - 19), PX(34), PX(18), WHITE
    mov  ecx, T_fire
    mov  eax, T_barricade
    cmp  edi, MINER
    cmove ecx, eax
    mov  eax, [rsp + 30h]
    mov  r8d, [rsp + 34h]
    DRAW rax + PX(CELL_W - 33), r8 + PX(CELL_H - 34), PX(30), PX(30), r12d
    jmp  .next
.king:
    mov  ecx, T_rune_skill
    mov  r8d, edx
    DRAW rax, r8d, PX(CELL_W), PX(CELL_H), r12d
.next:
    inc  ebx
    cmp  ebx, 64
    jb   .cell
ENDPROC

; ----------------------------------------------------------------------------
; scene_pieces(rcx = board, rdx = tile_fx, r8d = zaznaczone pole)
; Od góry, więc bliższe krasnale zasłaniają dalsze. Figury w ruchu na końcu,
; żeby nie chowały się za tymi, które mijają.
; ----------------------------------------------------------------------------
PROC scene_pieces, 28h, rbx, rsi, rdi, r12
    mov  rsi, rcx
    mov  rdi, rdx
    mov  r12d, r8d
    xor  ebx, ebx
.standing:
    mov  ecx, ebx
    movzx edx, byte [rdi + rbx]
    movzx r8d, byte [rsi + rbx]
    call scene_effect
    lea  rax, [anim_from]
    cmp  byte [rax + rbx], 0
    jne  .next
    mov  ecx, ebx
    movzx edx, byte [rsi + rbx]
    mov  r8d, r12d
    call scene_piece
.next:
    inc  ebx
    cmp  ebx, 64
    jb   .standing

    xor  ebx, ebx
.moving:
    lea  rax, [anim_from]
    cmp  byte [rax + rbx], 0
    je   .next_moving
    mov  ecx, ebx
    movzx edx, byte [rsi + rbx]
    mov  r8d, r12d
    call scene_piece
.next_moving:
    inc  ebx
    cmp  ebx, 64
    jb   .moving
ENDPROC

; ----------------------------------------------------------------------------
; scene_effect(ecx = pole, edx = tile_fx, r8d = figura)
; Ognisko, barykada albo grzyb. Pod ogniem jest pierścień w kolorze właściciela.
; ----------------------------------------------------------------------------
PROC scene_effect, 38h, rbx, rsi, rdi, r12
    test edx, edx
    jz   .ret
    mov  ebx, ecx
    mov  edi, edx
    mov  r12d, r8d
    call cell_origin
    mov  esi, eax                       ; x
    mov  [rsp + 30h], edx               ; y
    cmp  edi, FX_FIRE
    je   .fire

    mov  ecx, T_shadow
    mov  r8d, edx
    DRAW rsi + PX(6), r8 + PX(GROUND - 15), PX(76), PX(26), WHITE
    lea  ecx, [rdi + T_fire - FX_FIRE]
    mov  r8d, [rsp + 30h]
    DRAW rsi + PX((CELL_W - FX_SIZE) / 2), r8 + PX(GROUND + 5 - FX_SIZE), PX(FX_SIZE), PX(FX_SIZE), WHITE
    jmp  .ret

.fire:
    lea  rax, [fx_owner]
    cmp  byte [rax + rbx], RED
    mov  r10d, C_FIRE_RED
    mov  eax, C_FIRE_BLUE
    cmovne r10d, eax
    mov  ecx, T_fire_ring
    mov  r8d, edx
    DRAW rsi, r8d, PX(CELL_W), PX(CELL_H), r10d
    test r12d, r12d
    jnz  .ret                           ; płomienie przy figurze rysuje scene_piece
    lea  ecx, [rsi + PX(CELL_W / 2)]
    mov  edx, [rsp + 30h]
    add  edx, PX(GROUND + 5)
    mov  r8d, PX(FX_SIZE)
    mov  r9d, ebx
    call scene_flame
ENDPROC

; ----------------------------------------------------------------------------
; scene_flame(ecx = środek x, edx = podstawa y, r8d = rozmiar, r9d = faza)
; Płomień faluje: szerokość o 5%, wysokość o 9%, każde w swoim tempie.
; ----------------------------------------------------------------------------
PROC scene_flame, 30h, rbx, rsi, rdi, r12, r13
    mov  ebx, ecx
    mov  esi, edx
    mov  edi, r8d
    imul r12d, r9d, 277
    mov  eax, [now_ms]
    lea  ecx, [r12 + rax]
    call wave
    imul eax, edi
    sar  eax, 10
    imul eax, eax, 5
    mov  ecx, 100
    cdq
    idiv ecx
    lea  r13d, [rdi + rax]              ; szerokość

    mov  eax, [now_ms]
    imul eax, eax, 11
    shr  eax, 3
    lea  ecx, [r12 + rax + 170]
    call wave
    imul eax, edi
    sar  eax, 10
    imul eax, eax, 9
    mov  ecx, 100
    cdq
    idiv ecx
    lea  r10d, [rdi + rax]              ; wysokość

    mov  eax, r13d
    shr  eax, 1
    sub  ebx, eax
    sub  esi, r10d
    mov  ecx, T_fire
    DRAW rbx, rsi, r13d, r10d, WHITE
ENDPROC

; ----------------------------------------------------------------------------
; scene_piece(ecx = pole, edx = figura, r8d = zaznaczone pole)
; ----------------------------------------------------------------------------
PROC scene_piece, 38h, rbx, rbp, rsi, rdi, r12, r13
    test edx, edx
    jz   .ret
    mov  ebx, ecx
    mov  r12d, r8d
    mov  eax, edx                       ; tekstura = gracz * 6 + klasa - 1
    shr  eax, 3
    imul eax, eax, 6
    and  edx, CLASS_MASK
    lea  ebp, [rax + rdx + T_gnome_0_1 - 1]

    call cell_origin
    lea  esi, [rax + PX(CELL_W / 2)]    ; środek figury
    lea  edi, [rdx + PX(GROUND)]        ; linia stóp
    mov  ecx, ebx
    call move_offset
    add  esi, eax
    add  edi, edx
    mov  [rsp + 30h], edi               ; cień jedzie po ziemi, bez podskoku
    sub  edi, r8d

    mov  ecx, T_shadow
    mov  r8d, [rsp + 30h]
    DRAW rsi - PX(34), r8 - PX(13), PX(68), PX(24), WHITE

    lea  rax, [stun]
    movzx r13d, byte [rax + rbx]
    mov  r9d, WHITE
    mov  eax, C_STUNNED
    test r13d, r13d
    cmovnz r9d, eax
    mov  ecx, ebp
    lea  edx, [rsi - PX(GNOME_W) / 2]
    lea  r8d, [rdi + PX(4 - GNOME_H)]
    xor  eax, eax
    cmp  ebx, r12d
    sete al
    mov  [rsp + 20h], eax               ; tylko zaznaczony kołysze czapką
    call scene_gnome

    test r13d, r13d
    jz   .not_stunned
    mov  ecx, T_frost
    DRAW rsi - PX(38), rdi - PX(31), PX(76), PX(38), WHITE
    mov  ecx, [now_ms]
    call wave
    sar  eax, 5                         ; +-2 px
    lea  r8d, [rdi + rax - PX(92)]
    mov  ecx, T_stun
    DRAW rsi - PX(30), r8d, PX(60), PX(30), WHITE
.not_stunned:

    ; figura w ogniu: mniejsze płomienie po bokach, przed nią
    lea  rax, [tile_fx]
    cmp  byte [rax + rbx], FX_FIRE
    jne  .not_burning
    lea  ecx, [rsi - PX(22)]
    lea  edx, [rdi + PX(8)]
    mov  r8d, PX(34)
    mov  r9d, ebx
    call scene_flame
    lea  ecx, [rsi + PX(22)]
    lea  edx, [rdi + PX(8)]
    mov  r8d, PX(34)
    lea  r9d, [rbx + 5]
    call scene_flame
.not_burning:

    ; guziki obok figury: ile tur do skilla
    lea  rax, [cooldown]
    movzx r13d, byte [rax + rbx]
    mov  eax, 3
    cmp  r13d, eax
    cmova r13d, eax
    sub  edi, PX(16)
.pip:
    dec  r13d
    js   .ret
    mov  ecx, T_pip
    DRAW rsi + PX(24), rdi, PX(15), PX(15), WHITE
    sub  edi, PX(15)
    jmp  .pip
ENDPROC

; ----------------------------------------------------------------------------
; move_offset(ecx = pole)
; Przesunięcie figury w drodze: eax = w poziomie, edx = w pionie, r8d = podskok.
; Droga zwalnia pod koniec: zostało (1 - t)^2 odległości.
; ----------------------------------------------------------------------------
PROC move_offset, 28h, rbx, rsi, rdi, r12
    lea  rax, [board]
    movzx esi, byte [rax + rcx + ANIM_FROM]
    mov  r9d, [rax + rcx * 4 + ANIM_START]
    xor  eax, eax
    xor  edx, edx
    xor  r8d, r8d
    test esi, esi
    jz   .ret
    mov  ebx, ecx
    dec  esi

    mov  eax, [now_ms]
    sub  eax, r9d
    shl  eax, 10
    mov  ecx, MOVE_MS
    xor  edx, edx
    div  ecx
    mov  ecx, 1024
    cmp  eax, ecx
    cmova eax, ecx
    sub  ecx, eax                       ; ile zostało, 0..1024
    imul eax, ecx                       ; t * (1 - t), najwięcej 2^18
    imul eax, eax, HOP
    shr  eax, 14                        ; najwięcej HOP pikseli
    mov  r12d, eax
    imul ecx, ecx
    shr  ecx, 10
    mov  edi, ecx

    mov  ecx, esi
    call cell_origin
    mov  r10d, eax
    mov  r11d, edx
    mov  ecx, ebx
    call cell_origin
    sub  r10d, eax
    sub  r11d, edx
    imul r10d, edi
    imul r11d, edi
    sar  r10d, 10
    sar  r11d, 10
    mov  eax, r10d
    mov  edx, r11d
    mov  r8d, r12d
ENDPROC

; ----------------------------------------------------------------------------
; scene_gnome(ecx = tekstura, edx = x, r8d = y, r9d = kolor, [5] = kołysz czapką)
; Kołysząca się czapka to poziome paski przesunięte tym mocniej, im wyżej leżą,
; więc wygina się płynnie i nie odrywa od głowy.
; ----------------------------------------------------------------------------
PROC scene_gnome, 38h, rbx, rbp, rsi, rdi, r12, r13, r14, r15
    mov  ebx, ecx
    mov  esi, edx
    mov  edi, r8d
    mov  r12d, r9d
    cmp  dword [ARG5], 0
    jne  .swaying
    DRAW rsi, rdi, PX(GNOME_W), PX(GNOME_H), r12d
    jmp  .ret

.swaying:
    mov  ecx, [now_ms]
    call wave                           ; okres ok. 1 s
    imul r13d, eax, 5                   ; na czubku +-5 px
    xor  ebp, ebp                       ; numer paska od góry
    xor  r14d, r14d                     ; górny brzeg wycinka
.strip:
    lea  r15d, [r14 + HAT_END / HAT_STRIPS]
    mov  eax, HAT_STRIPS
    sub  eax, ebp
    imul eax, eax                       ; wygięcie rośnie z kwadratem wysokości
    imul eax, r13d
    cdq
    mov  ecx, 64 * HAT_STRIPS * HAT_STRIPS
    idiv ecx
    add  eax, esi
    jmp  .slice
.body:
    mov  r15d, 1024
    mov  eax, esi
.slice:
    mov  r8d, r14d                      ; brzegi liczone z wycinka: bez szpar
    imul r8d, r8d, PX(GNOME_H)
    shr  r8d, 10
    mov  r10d, r15d
    imul r10d, r10d, PX(GNOME_H)
    shr  r10d, 10
    sub  r10d, r8d
    add  r8d, edi
    mov  ecx, ebx
    DRAW rax, r8d, PX(GNOME_W), r10d, r12d
    mov  [rax + 20], r14d
    mov  [rax + 24], r15d
    cmp  r15d, 1024
    je   .ret
    mov  r14d, r15d
    inc  ebp
    cmp  ebp, HAT_STRIPS
    jb   .strip
    jmp  .body
ENDPROC

; ----------------------------------------------------------------------------
; scene_smoke(rcx = tile_fx)
; Nad każdym ogniem cztery kłęby w różnym wieku: unoszą się, rosną i bledną.
; Wszystko wynika z zegara, więc dym nie potrzebuje własnego stanu.
; ----------------------------------------------------------------------------
PROC scene_smoke, 30h, rbx, rbp, rsi, rdi, r12, r13, r14
    mov  rsi, rcx
    xor  ebx, ebx
.cell:
    cmp  byte [rsi + rbx], FX_FIRE
    jne  .next
    xor  ebp, ebp
.puff:
    imul eax, ebp, SMOKE_MS / SMOKE_PUFFS
    imul ecx, ebx, 137
    add  eax, ecx
    add  eax, [now_ms]
    xor  edx, edx
    mov  ecx, SMOKE_MS
    div  ecx
    mov  eax, edx                       ; wiek kłębu w ms
    shl  eax, 10
    xor  edx, edx
    div  ecx
    mov  edi, eax                       ; wiek 0..1023

    imul ecx, ebp, 256                  ; kołysanie na boki, +-6 px
    add  ecx, edi
    call wave
    imul eax, eax, 6
    sar  eax, 6
    mov  r12d, eax

    mov  ecx, ebx
    call cell_origin
    imul r13d, edi, 30                  ; średnica 18 -> 48 px
    shr  r13d, 6
    add  r13d, PX(18)
    imul r14d, edi, 74                  ; wznosi się o 74 px
    shr  r14d, 6
    lea  r12d, [r12 + rax + PX(CELL_W / 2)]
    lea  r8d, [rdx + PX(GROUND - 42)]
    sub  r8d, r14d
    mov  eax, r13d
    shr  eax, 1
    sub  r12d, eax
    sub  r8d, eax

    mov  ecx, edi                       ; alfa: szybko narasta, wolno gaśnie
    mov  eax, 1024
    sub  eax, edi
    shr  eax, 3
    cmp  ecx, eax
    cmova ecx, eax
    lea  r10d, [rcx + rcx]
    mov  eax, 230
    cmp  r10d, eax
    cmova r10d, eax
    or   r10d, 0FFFFFF00h
    mov  ecx, T_smoke
    DRAW r12, r8d, r13d, r13d, r10d
    inc  ebp
    cmp  ebp, SMOKE_PUFFS
    jb   .puff
.next:
    inc  ebx
    cmp  ebx, 64
    jb   .cell
ENDPROC

; ====================================================================== HUD

; ----------------------------------------------------------------------------
; scene_panel(ecx = gracz, edx = zaznaczone pole)
; Portret, nazwa, HP i skill zaznaczonej figury gracza; bez zaznaczenia króla.
; ----------------------------------------------------------------------------
PROC scene_panel, 38h, rbx, rbp, rsi, rdi, r12, r13
    mov  ebx, ecx                       ; gracz
    mov  r12d, edx                      ; pole pokazywanej figury albo -1
    mov  esi, PX(PANEL_X_RED)
    mov  eax, PX(PANEL_X_BLUE)
    test ebx, ebx
    cmovnz esi, eax

    mov  ebp, KING                      ; klasa pokazywanej figury
    cmp  r12d, 64
    jae  .no_piece
    lea  rax, [board]
    movzx eax, byte [rax + r12]
    mov  ecx, eax
    shr  ecx, 3
    cmp  ecx, ebx
    jne  .no_piece
    and  eax, CLASS_MASK
    cmovnz ebp, eax
    jmp  .chosen
.no_piece:
    mov  r12d, NONE
.chosen:

    lea  ecx, [rbx + T_panel_red]
    DRAW rsi, PX(PANEL_Y), PX(PANEL_W), PX(PANEL_H), WHITE
    cmp  ebx, [turn]
    jne  .portrait
    mov  ecx, T_turn
    DRAW rsi, PX(PANEL_Y + 10), PX(PANEL_W), PX(PANEL_W), WHITE

.portrait:                              ; górne 60% sprite'a w medalionie
    imul ecx, ebx, 6
    lea  ecx, [rcx + rbp + T_gnome_0_1 - 1]
    DRAW rsi + PX(56), PX(PANEL_Y + 38), PX(128), PX(170), WHITE
    mov  dword [rax + 24], 614
    lea  ecx, [rbp + T_name_1 - 1]
    DRAW rsi + PX((PANEL_W - LABEL_W) / 2), PX(PANEL_Y + 222), PX(LABEL_W), PX(LABEL_H), WHITE

    ; serduszka: król ma ich dwa, pozostali po jednym
    mov  edi, 1                         ; ile zostało
    mov  r13d, 1                        ; ile było
    cmp  ebp, KING
    jne  .hearts
    lea  rax, [king_hp]
    mov  edi, [rax + rbx * 4]
    mov  r13d, KING_HP
.hearts:
    imul eax, r13d, PX(28)              ; rząd wyśrodkowany, odstęp 56 px
    neg  eax
    lea  ebp, [rsi + rax + PX(PANEL_W / 2 + 6)]
.heart:
    mov  r10d, WHITE
    mov  eax, C_LOST
    dec  edi
    cmovs r10d, eax
    lea  ecx, [rbx + T_heart]
    DRAW rbp, PX(PANEL_Y + 268), PX(44), PX(44), r10d
    add  ebp, PX(56)
    dec  r13d
    jnz  .heart

    mov  ecx, ebx
    mov  edx, r12d
    mov  r8d, esi
    call scene_skill_token

    ; status tury
    mov  ecx, T_turn_wait
    mov  eax, [turn]
    cmp  dword [winner], NONE
    jne  .status
    cmp  eax, ebx
    jne  .status
    lea  ecx, [rbx + T_turn_0]
    test [cpu_mode], ebx                ; komputer to zawsze gracz 1
    jz   .status
    mov  ecx, T_turn_cpu
.status:
    DRAW rsi + PX((PANEL_W - LABEL_W) / 2), PX(PANEL_Y + 549), PX(LABEL_W), PX(LABEL_H), WHITE
ENDPROC

; ----------------------------------------------------------------------------
; scene_skill_token(ecx = gracz, edx = pole figury albo -1, r8d = x panelu)
; Ikona skilla aktywnego. Gdy się odnawia, jest przygaszona i ma licznik tur.
; ----------------------------------------------------------------------------
PROC scene_skill_token, 30h, rbx, rsi, rdi
    mov  esi, r8d
    xor  ebx, ebx                       ; tury do odnowienia
    cmp  edx, 64
    jae  .king                          ; bez zaznaczenia panel pokazuje króla
    lea  rax, [board]
    movzx r9d, byte [rax + rdx]
    movzx ebx, byte [rax + rdx + COOLDOWN]
    and  r9d, CLASS_MASK
    mov  edi, T_barricade
    cmp  r9d, MINER
    je   .icon
    mov  edi, T_fire
    cmp  r9d, ALCHEMIST
    je   .icon
    cmp  r9d, KING
    je   .king
    mov  ecx, T_no_skill
    DRAW rsi + PX(80), PX(PANEL_Y + 442), PX(80), PX(48), WHITE
    jmp  .ret

.king:                                  ; Zbiórka! raz na partię, bez licznika
    mov  edi, T_horn
    lea  rax, [rally_used]
    mov  ebx, [rax + rcx * 4]
    neg  ebx                            ; użyta: ujemne = przygaszona bez cyfry
.icon:
    mov  r10d, WHITE
    mov  eax, C_DIMMED
    test ebx, ebx
    cmovnz r10d, eax
    mov  ecx, edi
    DRAW rsi + PX(86), PX(PANEL_Y + 432), PX(68), PX(68), r10d
    test ebx, ebx
    jle  .ret
    mov  eax, 3
    cmp  ebx, eax
    cmova ebx, eax
    mov  ecx, T_pip
    DRAW rsi + PX(142), PX(PANEL_Y + 484), PX(38), PX(38), WHITE
    mov  ecx, T_white                   ; zakrywa dziurki guzika pod cyfrą
    DRAW rsi + PX(153), PX(PANEL_Y + 496), PX(16), PX(12), 0E2AA52FFh
    lea  ecx, [rbx + T_digit_1 - 1]
    DRAW rsi + PX(147), PX(PANEL_Y + 489), PX(28), PX(28), WHITE
ENDPROC

; ----------------------------------------------------------------------------
; scene_mode_button()       pod planszą: 2 graczy albo 1 gracz vs CPU
; ----------------------------------------------------------------------------
PROC scene_mode_button, 38h
    mov  ecx, T_button
    DRAW PX(MODE_X), PX(MODE_Y), PX(BUTTON_W), PX(BUTTON_H), WHITE
    mov  ecx, [cpu_mode]
    add  ecx, T_mode_two
    DRAW PX(MODE_X + 20), PX(MODE_Y + 7), PX(LABEL_W), PX(LABEL_H), WHITE
ENDPROC

; ----------------------------------------------------------------------------
; scene_victory()           ekran końca gry z przyciskiem "Zagraj ponownie"
; ----------------------------------------------------------------------------
PROC scene_victory, 38h
    cmp  dword [winner], NONE
    je   .ret
    mov  ecx, T_white
    DRAW PX(0), PX(0), PX(SCREEN_W), PX(SCREEN_H), C_DIM_SCREEN
    mov  ecx, [winner]
    add  ecx, T_win_red
    DRAW PX(BANNER_X), PX(BANNER_Y), PX(BANNER_W), PX(BANNER_H), WHITE
    mov  ecx, T_button
    DRAW PX(AGAIN_X), PX(AGAIN_Y), PX(BUTTON_W), PX(BUTTON_H), WHITE
    mov  ecx, T_again
    DRAW PX(AGAIN_X + 20), PX(AGAIN_Y + 7), PX(LABEL_W), PX(LABEL_H), WHITE
ENDPROC

; ----------------------------------------------------------------------------
; int asm_hit_test(int x, int y)    piksele układu 1280x800
; Pole 0..63, HIT_AGAIN, HIT_MODE albo HIT_NOTHING. Po końcu partii plansza
; jest zasłonięta, więc działają tylko przyciski.
; ----------------------------------------------------------------------------
align 16
asm_hit_test:
    lea  eax, [rcx - MODE_X]
    cmp  eax, BUTTON_W
    jae  .not_mode
    lea  eax, [rdx - MODE_Y]
    cmp  eax, BUTTON_H
    mov  eax, HIT_MODE
    jb   .done
.not_mode:
    cmp  dword [winner], NONE
    je   .board
    lea  eax, [rcx - AGAIN_X]
    cmp  eax, BUTTON_W
    jae  .nothing
    lea  eax, [rdx - AGAIN_Y]
    cmp  eax, BUTTON_H
    mov  eax, HIT_AGAIN
    jb   .done
.nothing:
    mov  eax, HIT_NOTHING
.done:
    ret

.board:
    lea  r8d, [rcx - BOARD_X]           ; bez znaku: ujemne też wypadają
    lea  eax, [rdx - BOARD_Y]
    cmp  r8d, 8 * CELL_W
    jae  .nothing
    cmp  eax, 8 * CELL_H
    jae  .nothing
    xor  edx, edx
    mov  ecx, CELL_H
    div  ecx
    mov  r9d, eax                       ; wiersz
    mov  eax, r8d
    xor  edx, edx
    mov  ecx, CELL_W
    div  ecx
    lea  eax, [rax + r9 * 8]
    ret
