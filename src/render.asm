; ============================================================================
; Scena 3D, animacje, kamera, HUD i tablica zasad (dołączane przez engine.asm)
;
; asm_build_scene układa w pamięci trzy listy, a shim.c tylko je wyświetla:
;   asm_items    modele 3D: gotowa macierz 4x4, kolor i parametry shadera
;   asm_quads    świecące i dymne prostokąty w 3D: cztery gotowe rogi
;   asm_sprites  HUD: sprite'y 2D w 1/16 piksela układu 1280x800
;
; Układ świata: pole ma bok 1, plansza leży na y = 0, kolumna rośnie z x, wiersz
; z z. Czerwoni patrzą w stronę -z, Niebiescy w +z.
;
; Czas: now_ms to zegar ścienny, clock_ms to zegar gry. Hitstop zatrzymuje tylko
; ten drugi, dlatego skoki, cząsteczki i zaplanowane efekty zamierają razem.
; ============================================================================

global asm_build_scene
global asm_set_window
global asm_input
global asm_hit_test
global asm_on_button
global asm_on_escape
global asm_texture_names
global asm_model_names
global asm_items
global asm_quads
global asm_sprites
global asm_boxes
global asm_counts
global asm_camera
global asm_light
global asm_fires
global asm_view

; ------------------------------------------------------- tekstury i modele
; TEX nazwa...     dopisuje plik assets/nazwa.png i definiuje jego numer T_nazwa
; MODEL nazwa...   to samo dla assets/models/nazwa.glb i M_nazwa
%assign tex_count 0
%assign model_count 0
%macro TEX 1-*
    %rep %0
        T_%1 equ tex_count
        %defstr %%name %1
        db %%name, 0
        %assign tex_count tex_count + 1
        %rotate 1
    %endrep
%endmacro
%macro MODEL 1-*
    %rep %0
        M_%1 equ model_count
        %defstr %%name %1
        db %%name, 0
        %assign model_count model_count + 1
        %rotate 1
    %endrep
%endmacro

section .rdata
asm_texture_names:                      ; nazwy bez "assets/" i ".png", pusta kończy
    TEX white, table, beam, panel_red, panel_blue, heart, heart_blue
    TEX select, turn, pip, fire_ring, wave, smoke, burst, glow, flame, star
    TEX rune_step_0, rune_step_1, rune_step_2, rune_step_3, rune_capture, rune_skill
    TEX fire, barricade, mushroom, horn, no_skill, digit_1, digit_2, digit_3
    TEX gnome_0_1, gnome_0_2, gnome_0_3, gnome_0_4, gnome_0_5, gnome_0_6
    TEX gnome_1_1, gnome_1_2, gnome_1_3, gnome_1_4, gnome_1_5, gnome_1_6
    TEX name_1, name_2, name_3, name_4, name_5, name_6
    TEX turn_0, turn_1, turn_wait, turn_cpu
    TEX win_red, win_blue, button, button_on, again, mode_two, mode_cpu
    TEX help, rules_board, page_1, page_2, page_3, tab_off, tab_on, tab_1, tab_2, tab_3
    TEX pick_two, pick_cpu, play
    db 0
asm_model_names:                        ; nazwy bez "assets/models/" i ".glb"
    MODEL gnome_0_1, gnome_0_2, gnome_0_3, gnome_0_4, gnome_0_5, gnome_0_6
    MODEL gnome_1_1, gnome_1_2, gnome_1_3, gnome_1_4, gnome_1_5, gnome_1_6
    MODEL tile_wood, tile_moss, barricade, mushroom, potion_bomb
    db 0
M_CUBE          equ model_count         ; te dwie bryły shim.c generuje sam
M_CRYSTAL       equ model_count + 1

; --------------------------------------------------------------- stałe układu
%define PX(n) ((n) * 16)

SCREEN_W        equ 1280
SCREEN_H        equ 800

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
HELP_X          equ SCREEN_W - 60
HELP_Y          equ 6
HELP_SIZE       equ 54

RULES_W         equ 920
RULES_H         equ 704
RULES_X         equ (SCREEN_W - RULES_W) / 2
RULES_Y         equ (SCREEN_H - RULES_H) / 2
TAB_X           equ RULES_X + 32
TAB_Y           equ RULES_Y + 84
TAB_W           equ 280
TAB_H           equ 56
TAB_STEP        equ 288
PAGE_X          equ RULES_X + 26
PAGE_Y          equ RULES_Y + 136
PAGE_W          equ 868
PAGE_H          equ 452
PICK_Y          equ RULES_Y + 614
PICK_TWO_X      equ RULES_X + 34
PICK_CPU_X      equ RULES_X + 306
PLAY_X          equ RULES_X + 626

; Kody zwracane przez asm_hit_test oprócz pól 0..63
HIT_BLOCKED     equ -2                  ; HUD zasłania w tym miejscu planszę
HIT_NOTHING     equ -1                  ; tu decyduje promień myszy
HIT_AGAIN       equ 64
HIT_MODE        equ 65
HIT_HELP        equ 66
HIT_TAB         equ 67                  ; 67, 68, 69
HIT_PICK_TWO    equ 70
HIT_PICK_CPU    equ 71
HIT_PLAY        equ 72

; --------------------------------------------------------------- stałe sceny
%define FIGURE_SCALE  0.92              ; żeby kilof i korona mieściły się w polu
%define RIDER_SCALE   0.82              ; Jeździec z kijem jest najdłuższy

CROUCH_MS       equ 80                  ; przysiad przed skokiem
JUMP_MS         equ 270                 ; cały skok na sąsiednie pole
JUMP_STEP_MS    equ 40                  ; dodatek za każde następne pole
RECOIL_MS       equ 340                 ; sprężynowanie po lądowaniu
HIT_LEAD_MS     equ 70                  ; buty trafiają, zanim figura stanie na polu
HITSTOP_MS      equ 45
DROP_MS         equ 430                 ; spadanie figur na start partii
FLY_MS          equ 950                 ; lot zbitej figury
WAVE_MS         equ 620                 ; fala uderzeniowa
PROMO_MS        equ 900
HURT_MS         equ 450
SMOKE_MS        equ 2600
SMOKE_PUFFS     equ 4
FLAME_MS        equ 720
FLAMES          equ 12

WHITE           equ 0FFFFFFFFh
C_LOST          equ 463729A0h
C_DIMMED        equ 8C8278A0h
C_FIRE_RED      equ 0FF3C32FFh
C_FIRE_BLUE     equ 4682FFFFh
C_DIM_SCREEN    equ 0C060282h
C_RUNE_BACK     equ 10202C90h
C_SCORCH        equ 1A0C06E8h
C_CONTACT       equ 100804B0h           ; cień tuż pod butami
C_TABLE         equ 0B8A898FFh          ; blat ciemniejszy od planszy

ITEM_MAX        equ 640
QUAD_MAX        equ 1400
SPRITE_MAX      equ 128
PARTICLES       equ 320                 ; razem z ITEM_MAX mieści najgorszy przypadek
GHOSTS          equ 12
CUES            equ 64
SHOTS           equ 4
WAVES           equ 6
BOXES           equ 3 * 64

; ---------------------------------------------------------------------- dane
struc ITEM                              ; jak Item w shim.c
    .model      resd 1
    .shadow     resd 1                  ; 1 = rzuca cień
    .texture    resd 1                  ; -1 = własna tekstura modelu
    .color      resd 1                  ; 0xRRGGBBAA
    .bend_x     resd 1                  ; wygięcie czapki w układzie modelu
    .bend_z     resd 1
    .frost      resd 1                  ; 0..1, lód
    .glow       resd 1                  ; 0..1, rozświetlenie
    .m          resd 16                 ; macierz wierszami
endstruc
struc QUAD                              ; jak Quad w shim.c
    .texture    resd 1
    .additive   resd 1
    .color      resd 1
    .pad        resd 1
    .corner     resd 12                 ; lewy górny, lewy dolny, prawy dolny, prawy górny
endstruc
struc POSE                              ; początek jest taki sam jak w ITEM
    .item       resb ITEM.m
    .x          resd 1
    .y          resd 1
    .z          resd 1
    .yaw        resd 1
    .sx         resd 1                  ; skala
    .sy         resd 1
    .sz         resd 1
    .lean_x     resd 1                  ; pochylenie: przesunięcie na jednostkę wysokości
    .lean_z     resd 1
    .ox         resd 1                  ; punkt modelu, który trafia w (x, y, z)
    .oy         resd 1
    .oz         resd 1
endstruc
struc ANIM                              ; ruch figury, która stoi na tym polu
    .kind       resd 1                  ; ANIM_*
    .from       resd 1
    .via        resd 1                  ; cel doskoku
    .start      resd 1                  ; początek skoku na to pole
    .length     resd 1
    .lunge      resd 1                  ; początek doskoku
    .lunge_len  resd 1
    .pad        resd 1
endstruc
ANIM_NONE       equ 0
ANIM_JUMP       equ 1
ANIM_LUNGE      equ 2                   ; doskok do via, potem skok z powrotem na pole
ANIM_DROP       equ 3                   ; spada z góry
struc GHOST                             ; coś, czego na planszy już nie ma
    .model      resd 1                  ; model + 1, 0 = wolne miejsce
    .cell       resd 1
    .time       resd 1                  ; do tej chwili stoi
    .flies      resd 1                  ; 1 = potem wylatuje, 0 = znika
    .dir_x      resd 1
    .dir_z      resd 1
    .yaw        resd 1
    .scale      resd 1
endstruc
struc CUE                               ; efekt zaplanowany na daną chwilę
    .time       resd 1                  ; 0 = wolne miejsce
    .kind       resd 1
    .cell       resd 1
    .pad        resd 1
endstruc
struc SHOT                              ; butelka w locie
    .start      resd 1                  ; 0 = wolne miejsce
    .length     resd 1
    .from       resd 1
    .to         resd 1
endstruc
struc WAVE
    .start      resd 1
    .cell       resd 1
    .color      resd 1
    .size       resd 1                  ; końcowy promień
endstruc
struc PARTICLE
    .kind       resd 1                  ; numer w particle_kinds
    .born       resd 1                  ; 0 = wolne miejsce
    .life       resd 1
    .color      resd 1
    .x          resd 1
    .y          resd 1
    .z          resd 1
    .size       resd 1
    .vx         resd 1
    .vy         resd 1
    .vz         resd 1
    .seed       resd 1                  ; 0..1
endstruc

section .bss
ALIGN_BSS 16
asm_items       resb ITEM_MAX * ITEM_size
asm_quads       resb QUAD_MAX * QUAD_size
asm_sprites     resd SPRITE_MAX * 8
spill           resb 128                ; tu trafia nadmiar, gdyby lista się zapełniła
asm_counts      resd 3                  ; długości list: modele, prostokąty, sprite'y
item_count      equ asm_counts
quad_count      equ asm_counts + 4
sprite_count    equ asm_counts + 8
asm_boxes       resd BOXES * 6          ; pudełka do trafiania promieniem: min, max
asm_camera      resd 11                 ; Camera3D: pozycja, cel, góra, kąt, rzut
asm_fires       resd 4 * 4              ; światła ognisk: x, y, z, siła
asm_view        resd 6                  ; Camera2D dla HUD-u
pose            resb POSE_size
now_ms          resd 1
clock_ms        resd 1
real_dt         resd 1                  ; sekundy od poprzedniej klatki
game_dt         resd 1                  ; to samo bez hitstopu
hitstop_ms      resd 1
trauma          resd 1                  ; siła drgań kamery, 0..1
fx_rng          resd 1                  ; losowość efektów, nie rusza losowania grzybów
ui_margin       resd 1                  ; wolne miejsce z boków HUD-u, w 1/16 px
cam_yaw         resd 1
cam_pitch       resd 1
cam_dist        resd 1
want_yaw        resd 1                  ; dokąd kamera płynnie zmierza
want_pitch      resd 1
want_dist       resd 1
cam_right       resd 3
cam_up          resd 3
mouse_x         resd 1
mouse_y         resd 1
mouse_down      resd 1
mouse_drag      resd 1                  ; ile pikseli przeciągnięto od wciśnięcia
hover_cell      resd 1
rules_open      resd 1                  ; 1 = widać tablicę zasad
rules_tab       resd 1                  ; 0..2
intro_pending   resd 1                  ; 1 = figury czekają na zamknięcie tablicy
event_time      resd 1
busy_until      resd 1
shown_hp        resd 2                  ; serca króla nadążają za animacją
victory_shown   resd 1
light_count     resd 1
trig            resd 1                  ; przesiadka między xmm a x87
axis_x          resd 1
axis_z          resd 1
pivot           resd 3
jump            resd 8                  ; opis przy jump_pose

ALIGN_BSS 16
effects:                                ; od tego miejsca nowa partia zeruje wszystko
anims           resb 64 * ANIM_size
ghosts          resb GHOSTS * GHOST_size
cues            resb CUES * CUE_size
shots           resb SHOTS * SHOT_size
waves           resb WAVES * WAVE_size
particles       resb PARTICLES * PARTICLE_size
fx_since        resd 64                 ; od kiedy widać tile_fx
stun_since      resd 64
promo_time      resd 64                 ; do tej chwili Berserker wygląda jak Widłowy
hurt_time       resd 64
next_particle   resd 1
next_wave       resd 1
ALIGN_BSS 8
effects_end:

section .data data align=16
asm_light       dd -7.5, 10.5, 6.5,  0.0, 0.0, 0.0,  0.0, 1.0, 0.0,  13.5
                dd 1                    ; Camera3D słońca: rzut prostokątny

section .rdata
; Model figury: skala i środek podstawy, żeby rekwizyt nie wchodził na sąsiednie pole
align 4, db 0
class_shape:                            ; klasy 1..6: skala, x, z
    dd FIGURE_SCALE, 0.060, 0.00
    dd FIGURE_SCALE, 0.110, 0.00
    dd RIDER_SCALE,  0.000, 0.09
    dd FIGURE_SCALE, -0.040, 0.00
    dd FIGURE_SCALE, 0.000, 0.04
    dd FIGURE_SCALE, -0.055, 0.00

section .text

; ============================================================== drobne narzędzia

; Działania na xmm ze stałą zapisaną wprost w kodzie, np. MULF xmm0, 0.5
%macro WITH_CONST 3
    [section .rdata]
    %%value: dd %3
    __?SECT?__
    %1 %2, [%%value]
%endmacro
%define LDF  WITH_CONST movss,
%define ADDF WITH_CONST addss,
%define SUBF WITH_CONST subss,
%define MULF WITH_CONST mulss,
%define DIVF WITH_CONST divss,
%define MINF WITH_CONST minss,
%define MAXF WITH_CONST maxss,
%define CMPF WITH_CONST comiss,

; SETF [pamięć], liczba
%macro SETF 2
    mov  dword %1, __?float32?__(%2)
%endmacro

; ----------------------------------------------------------------------------
; sincos(xmm0 = kąt w radianach) -> xmm0 = sinus, xmm1 = cosinus
; ----------------------------------------------------------------------------
align 16
sincos:
    movss [trig], xmm0
    fld  dword [trig]
    fsincos
    fstp dword [trig]
    movss xmm1, [trig]
    fstp dword [trig]
    movss xmm0, [trig]
    ret

; ----------------------------------------------------------------------------
; clock_wave(ecx = okres w ms, edx = przesunięcie w ms) -> xmm0 = sinus, xmm1 = cosinus
; ----------------------------------------------------------------------------
align 16
clock_wave:
    mov  eax, [clock_ms]
    add  eax, edx
    xor  edx, edx
    div  ecx                            ; reszta, żeby nie tracić dokładności
    cvtsi2ss xmm0, edx
    cvtsi2ss xmm1, ecx
    divss xmm0, xmm1
    MULF xmm0, 6.2831853
    jmp  sincos

; ----------------------------------------------------------------------------
; random01() -> xmm0 w 0..1       random11() -> xmm0 w -1..1
; ----------------------------------------------------------------------------
align 16
random01:
    imul eax, [fx_rng], 1664525
    add  eax, 1013904223
    mov  [fx_rng], eax
    shr  eax, 9
    or   eax, 3F800000h                 ; mantysa liczby z przedziału 1..2
    movd xmm0, eax
    SUBF xmm0, 1.0
    ret
random11:
    call random01
    addss xmm0, xmm0
    SUBF xmm0, 1.0
    ret

; ----------------------------------------------------------------------------
; cell_center(ecx = pole) -> xmm0 = x, xmm1 = z
; ----------------------------------------------------------------------------
align 16
cell_center:
    mov  eax, ecx
    and  eax, 7
    cvtsi2ss xmm0, eax
    SUBF xmm0, 3.5
    mov  eax, ecx
    shr  eax, 3
    cvtsi2ss xmm1, eax
    SUBF xmm1, 3.5
    ret

; ----------------------------------------------------------------------------
; int cell_distance(ecx, edx = pola)    odległość jak ruch króla
; ----------------------------------------------------------------------------
align 16
cell_distance:
    mov  eax, ecx
    shr  eax, 3
    mov  r8d, edx
    shr  r8d, 3
    sub  eax, r8d
    mov  r8d, eax
    neg  r8d
    cmovns eax, r8d
    and  ecx, 7
    and  edx, 7
    sub  ecx, edx
    mov  edx, ecx
    neg  edx
    cmovns ecx, edx
    cmp  eax, ecx
    cmovb eax, ecx
    ret

; ----------------------------------------------------------------------------
; float progress(ecx = początek w ms, edx = czas trwania) -> xmm0
; Ile zegara gry minęło: poniżej 0 = jeszcze nie, 0..1 = trwa, powyżej 1 = po.
; ----------------------------------------------------------------------------
align 16
progress:
    mov  eax, [clock_ms]
    sub  eax, ecx
    cvtsi2ss xmm0, eax
    cvtsi2ss xmm1, edx
    divss xmm0, xmm1
    ret

; ----------------------------------------------------------------------------
; fade_color(ecx = 0xRRGGBBAA, xmm0 = 0..1) -> eax = kolor z przeskalowaną alfą
; ----------------------------------------------------------------------------
align 16
fade_color:
    movzx eax, cl
    cvtsi2ss xmm1, eax
    MAXF xmm0, 0.0
    MINF xmm0, 1.0
    mulss xmm0, xmm1
    cvtss2si edx, xmm0
    mov  eax, ecx
    mov  al, dl
    ret

; =============================================================== modele i macierze

; ----------------------------------------------------------------------------
; reset_pose(ecx = model)       biały model w środku świata, bez skali i cienia
; ----------------------------------------------------------------------------
align 16
reset_pose:
    lea  rdx, [pose]
    xor  eax, eax
%assign i 0
%rep POSE_size / 4
    mov  [rdx + i], eax
    %assign i i + 4
%endrep
    mov  [rdx + ITEM.model], ecx
    mov  dword [rdx + ITEM.texture], -1
    mov  dword [rdx + ITEM.color], WHITE
    SETF [rdx + POSE.sx], 1.0
    SETF [rdx + POSE.sy], 1.0
    SETF [rdx + POSE.sz], 1.0
    ret

; ----------------------------------------------------------------------------
; scale_pose(xmm0)              mnoży skalę we wszystkich osiach
; ----------------------------------------------------------------------------
align 16
scale_pose:
%macro SCALE 1
    movss xmm1, [pose + POSE.%1]
    mulss xmm1, xmm0
    movss [pose + POSE.%1], xmm1
%endmacro
    SCALE sx
    SCALE sy
    SCALE sz
    ret

; ----------------------------------------------------------------------------
; Item *add_item()              dopisuje do asm_items model opisany w pose
; Macierz = przesunięcie * pochylenie * obrót wokół y * skala * środek modelu.
; ----------------------------------------------------------------------------
align 16
add_item:
    movss xmm0, [pose + POSE.yaw]
    call sincos
    mov  ecx, [item_count]
    lea  rax, [spill]
    cmp  ecx, ITEM_MAX
    jae  .store
    inc  dword [item_count]
    imul ecx, ecx, ITEM_size
    lea  rax, [asm_items]
    add  rax, rcx
.store:
    lea  rdx, [pose]
    movups xmm2, [rdx]                  ; początek ITEM i POSE jest wspólny
    movups [rax], xmm2
    movups xmm2, [rdx + 16]
    movups [rax + 16], xmm2

%define M(row, col) rax + ITEM.m + (row) * 16 + (col) * 4
    movss xmm2, [rdx + POSE.sx]
    movss xmm3, xmm2
    mulss xmm3, xmm1
    movss [M(0, 0)], xmm3
    mulss xmm2, xmm0
    xorps xmm4, xmm4
    movss [M(1, 0)], xmm4
    movss [M(1, 2)], xmm4
    subss xmm4, xmm2
    movss [M(2, 0)], xmm4
    movss xmm2, [rdx + POSE.sz]
    mulss xmm0, xmm2
    movss [M(0, 2)], xmm0
    mulss xmm1, xmm2
    movss [M(2, 2)], xmm1
    movss xmm2, [rdx + POSE.sy]
    movss [M(1, 1)], xmm2
    movss xmm3, [rdx + POSE.lean_x]
    mulss xmm3, xmm2
    movss [M(0, 1)], xmm3
    mulss xmm2, [rdx + POSE.lean_z]
    movss [M(2, 1)], xmm2
%assign row 0
%rep 3                                  ; ostatnia kolumna: pozycja minus środek modelu
    movss xmm0, [rdx + POSE.x + row * 4]
    movss xmm1, [M(row, 0)]
    mulss xmm1, [rdx + POSE.ox]
    subss xmm0, xmm1
    movss xmm1, [M(row, 1)]
    mulss xmm1, [rdx + POSE.oy]
    subss xmm0, xmm1
    movss xmm1, [M(row, 2)]
    mulss xmm1, [rdx + POSE.oz]
    subss xmm0, xmm1
    movss [M(row, 3)], xmm0
    %assign row row + 1
%endrep
    xor  ecx, ecx
    mov  [M(3, 0)], ecx
    mov  [M(3, 1)], ecx
    mov  [M(3, 2)], ecx
    SETF [M(3, 3)], 1.0
    ret

; ----------------------------------------------------------------------------
; tumble_item(rax = Item, xmm0 = kąt)
; Obraca model wokół poziomej osi (axis_x, axis_z) przechodzącej przez pivot.
; ----------------------------------------------------------------------------
align 16
tumble_item:
    call sincos                         ; nie rusza rax
    LDF  xmm5, 1.0
    subss xmm5, xmm1                    ; 1 - cos
    movss xmm2, [axis_x]
    movss xmm3, [axis_z]
%assign row 0
%rep 3                                  ; ostatnia kolumna względem osi obrotu
    movss xmm4, [M(row, 3)]
    subss xmm4, [pivot + row * 4]
    movss [M(row, 3)], xmm4
    %assign row row + 1
%endrep
    ; macierz Rodriguesa w pamięci shadow space wołającego
    movaps xmm4, xmm2
    mulss xmm4, xmm2
    mulss xmm4, xmm5
    addss xmm4, xmm1
    movss [rsp + 8], xmm4               ; R00
    movaps xmm4, xmm2
    mulss xmm4, xmm3
    mulss xmm4, xmm5
    movss [rsp + 12], xmm4              ; R02 = R20
    mulss xmm5, xmm3
    mulss xmm5, xmm3
    addss xmm5, xmm1
    movss [rsp + 16], xmm5              ; R22
    mulss xmm3, xmm0
    movss [rsp + 20], xmm3              ; R10 = -R01
    mulss xmm2, xmm0
    movss [rsp + 24], xmm2              ; R21 = -R12
    movss [rsp + 28], xmm1              ; R11

%macro ROW_TERM 3                       ; xmm3 +-= wiersz modelu * współczynnik
    movss xmm5, [rsp + %2]
    shufps xmm5, xmm5, 0
    movups xmm4, [M(%3, 0)]
    mulps xmm4, xmm5
    %1   xmm3, xmm4
%endmacro
    xorps xmm3, xmm3
    ROW_TERM addps, 8, 0
    ROW_TERM subps, 20, 1
    ROW_TERM addps, 12, 2
    movaps xmm0, xmm3
    xorps xmm3, xmm3
    ROW_TERM addps, 20, 0
    ROW_TERM addps, 28, 1
    ROW_TERM subps, 24, 2
    movaps xmm1, xmm3
    xorps xmm3, xmm3
    ROW_TERM addps, 12, 0
    ROW_TERM addps, 24, 1
    ROW_TERM addps, 16, 2
    movups [M(0, 0)], xmm0
    movups [M(1, 0)], xmm1
    movups [M(2, 0)], xmm3
%assign row 0
%rep 3
    movss xmm4, [M(row, 3)]
    addss xmm4, [pivot + row * 4]
    movss [M(row, 3)], xmm4
    %assign row row + 1
%endrep
    ret

; ----------------------------------------------------------------------------
; item_point(rax = Item, xmm0, xmm1, xmm2 = punkt modelu) -> xmm0, xmm1, xmm2 w świecie
; ----------------------------------------------------------------------------
align 16
item_point:
    unpcklps xmm0, xmm1                 ; x y . .
    LDF  xmm3, 1.0
    unpcklps xmm2, xmm3                 ; z 1 . .
    movlhps xmm0, xmm2                  ; x y z 1
%assign row 0
%rep 3
    movups xmm3, [M(row, 0)]
    mulps xmm3, xmm0
    movhlps xmm4, xmm3
    addps xmm3, xmm4
    movaps xmm4, xmm3
    shufps xmm4, xmm4, 1
    addss xmm3, xmm4
    movss [rsp + 8 + row * 4], xmm3
    %assign row row + 1
%endrep
    movss xmm0, [rsp + 8]
    movss xmm1, [rsp + 12]
    movss xmm2, [rsp + 16]
    ret

; =========================================================== prostokąty w 3D

; ----------------------------------------------------------------------------
; new_quad(ecx = tekstura, edx = kolor, r8d = 1: dodaje światło, 0: zasłania) -> rax
; ----------------------------------------------------------------------------
align 16
new_quad:
    mov  r9d, [quad_count]
    lea  rax, [spill]
    cmp  r9d, QUAD_MAX
    jae  .store
    inc  dword [quad_count]
    shl  r9d, 6
    lea  rax, [asm_quads]
    add  rax, r9
.store:
    mov  [rax + QUAD.texture], ecx
    mov  [rax + QUAD.color], edx
    mov  [rax + QUAD.additive], r8d
    ret

; ----------------------------------------------------------------------------
; ground_quad(ecx, edx, r8d jak wyżej; xmm0 = x, xmm1 = y, xmm2 = z, xmm3 = pół boku)
; Leży na planszy, góra tekstury jest w stronę Niebieskich.
; ----------------------------------------------------------------------------
align 16
ground_quad:
    call new_quad
%assign n 0
%rep 4
    movaps xmm4, xmm0
    movaps xmm5, xmm2
    %if n = 0 || n = 1
        subss xmm4, xmm3
    %else
        addss xmm4, xmm3
    %endif
    %if n = 0 || n = 3
        subss xmm5, xmm3
    %else
        addss xmm5, xmm3
    %endif
    movss [rax + QUAD.corner + n * 12], xmm4
    movss [rax + QUAD.corner + n * 12 + 4], xmm1
    movss [rax + QUAD.corner + n * 12 + 8], xmm5
    %assign n n + 1
%endrep
    ret

; ----------------------------------------------------------------------------
; billboard(ecx, edx, r8d jak wyżej; xmm0, xmm1, xmm2 = środek,
;           xmm3 = pół szerokości, xmm4 = pół wysokości)      przodem do kamery
; ----------------------------------------------------------------------------
align 16
billboard:
    call new_quad
    movss [rsp + 8], xmm0
    movss [rsp + 12], xmm1
    movss [rsp + 16], xmm2
%assign axis 0
%rep 3
    movss xmm0, [cam_right + axis * 4]
    mulss xmm0, xmm3
    movss xmm1, [cam_up + axis * 4]
    mulss xmm1, xmm4
    movss xmm2, [rsp + 8 + axis * 4]
    %assign n 0
    %rep 4
        movaps xmm5, xmm2
        %if n = 0 || n = 1
            subss xmm5, xmm0
        %else
            addss xmm5, xmm0
        %endif
        %if n = 0 || n = 3
            addss xmm5, xmm1
        %else
            subss xmm5, xmm1
        %endif
        movss [rax + QUAD.corner + n * 12 + axis * 4], xmm5
        %assign n n + 1
    %endrep
    %assign axis axis + 1
%endrep
    ret

; =================================================================== okno i kamera

%define PITCH_START   0.80              ; ok. 45 stopni
%define DIST_START    16.8
%define PITCH_MIN     0.38
%define PITCH_MAX     1.45
%define DIST_MIN      6.0
%define DIST_MAX      25.0
%define TAN_FOV       0.31              ; tangens połowy pionowego kąta widzenia
DRAG_MIN        equ 5                   ; krótszy ruch myszy to nadal klik
MOUSE_LEFT      equ 1
MOUSE_RIGHT     equ 2
MOUSE_MIDDLE    equ 4

; ----------------------------------------------------------------------------
; void asm_set_window(int szerokość, int wysokość)
; Skaluje HUD do okna i pilnuje, żeby w wąskim oknie plansza nie wyszła za brzeg.
; ----------------------------------------------------------------------------
align 16
asm_set_window:
    cvtsi2ss xmm0, ecx
    cvtsi2ss xmm1, edx
    movaps xmm2, xmm0
    DIVF xmm2, 1280.0
    movaps xmm3, xmm1
    DIVF xmm3, 800.0
    minss xmm2, xmm3
    MAXF xmm2, 0.05
    movss [asm_view + 20], xmm2         ; powiększenie
    movaps xmm4, xmm2
    MULF xmm4, 1280.0
    movaps xmm3, xmm0
    subss xmm3, xmm4
    MULF xmm3, 0.5
    movss [asm_view], xmm3              ; przesunięcie w poziomie
    divss xmm3, xmm2
    MULF xmm3, 16.0
    cvtss2si eax, xmm3
    mov  [ui_margin], eax
    MULF xmm2, 800.0
    movaps xmm3, xmm1
    subss xmm3, xmm2
    MULF xmm3, 0.5
    movss [asm_view + 4], xmm3          ; i w pionie

    MULF xmm1, 1.6                      ; kąt widzenia = 2 * atan(t * max(1; 1,6 h / w))
    divss xmm1, xmm0
    MAXF xmm1, 1.0
    MULF xmm1, TAN_FOV
    movss [asm_camera + 36], xmm1
    fld  dword [asm_camera + 36]
    fld1
    fpatan
    fstp dword [asm_camera + 36]
    movss xmm1, [asm_camera + 36]
    MULF xmm1, 114.59156                ; 2 * 180 / pi
    movss [asm_camera + 36], xmm1
    ret

; ----------------------------------------------------------------------------
; int asm_input(int x, int y, int przyciski, int kółko, int pole pod myszą)
; Zwraca 1 = klik lewym, 2 = klik prawym, 0 = nic. Przeciąganie prawym albo
; środkowym obraca kamerę, więc prawy klika dopiero po puszczeniu bez ruchu.
; Klik środkowym wraca do widoku początkowego. Kółko: 120 na ząbek.
; ----------------------------------------------------------------------------
align 16
asm_input:
    mov  r10d, [rsp + 28h]
    mov  [hover_cell], r10d
    mov  eax, ecx
    sub  eax, [mouse_x]                 ; przesunięcie w poziomie
    mov  [mouse_x], ecx
    mov  ecx, edx
    sub  ecx, [mouse_y]                 ; i w pionie
    mov  [mouse_y], edx
    mov  r11d, [mouse_down]             ; poprzedni stan przycisków
    mov  [mouse_down], r8d

    mov  edx, r11d                      ; świeżo wciśnięty zaczyna przeciąganie
    not  edx
    and  edx, r8d
    test edx, MOUSE_RIGHT | MOUSE_MIDDLE
    jz   .held
    mov  dword [mouse_drag], 0
    jmp  .buttons
.held:
    test r8d, MOUSE_RIGHT | MOUSE_MIDDLE
    jz   .buttons
    cvtsi2ss xmm0, eax
    cvtsi2ss xmm1, ecx
    mov  edx, eax
    neg  edx
    cmovs edx, eax
    add  [mouse_drag], edx
    mov  edx, ecx
    neg  edx
    cmovs edx, ecx
    add  [mouse_drag], edx
    cmp  dword [mouse_drag], DRAG_MIN
    jb   .buttons
    cmp  dword [rules_open], 0
    jne  .buttons
    MULF xmm0, -0.0065
    addss xmm0, [want_yaw]
    movss [want_yaw], xmm0
    MULF xmm1, 0.005
    addss xmm1, [want_pitch]
    MAXF xmm1, PITCH_MIN
    MINF xmm1, PITCH_MAX
    movss [want_pitch], xmm1

.buttons:
    cmp  dword [rules_open], 0
    jne  .no_wheel
    cvtsi2ss xmm0, r9d                  ; ząbek przybliża o ok. 10%
    MULF xmm0, -0.0008
    ADDF xmm0, 1.0
    mulss xmm0, [want_dist]
    MAXF xmm0, DIST_MIN
    MINF xmm0, DIST_MAX
    movss [want_dist], xmm0
.no_wheel:
    xor  eax, eax
    mov  edx, r8d
    not  edx
    and  edx, r11d                      ; właśnie puszczone
    cmp  dword [mouse_drag], DRAG_MIN
    jae  .left
    test edx, MOUSE_MIDDLE
    jz   .right
    mov  dword [want_yaw], 0
    SETF [want_pitch], PITCH_START
    SETF [want_dist], DIST_START
.right:
    test edx, MOUSE_RIGHT
    jz   .left
    mov  eax, 2
.left:
    not  r11d
    and  r11d, r8d
    test r11d, MOUSE_LEFT
    jz   .done
    mov  eax, 1
.done:
    xor  ecx, ecx                       ; obok przycisków tablicy klik nic nie robi
    cmp  r10d, HIT_BLOCKED
    jne  .return
    cmp  [rules_open], ecx
    cmovne eax, ecx
.return:
    ret

; ----------------------------------------------------------------------------
; update_camera()       płynnie goni want_*, dokłada wstrząs i liczy Camera3D
; ----------------------------------------------------------------------------
PROC update_camera, 38h
    movss xmm5, [real_dt]
    MULF xmm5, 11.0
    MINF xmm5, 1.0
%macro FOLLOW 2
    movss xmm0, [%2]
    subss xmm0, [%1]
    mulss xmm0, xmm5
    addss xmm0, [%1]
    movss [%1], xmm0
%endmacro
    FOLLOW cam_yaw, want_yaw
    FOLLOW cam_pitch, want_pitch
    FOLLOW cam_dist, want_dist

    movss xmm0, [cam_yaw]
    call sincos
    movss [rsp + 20h], xmm0             ; sin yaw
    movss [rsp + 24h], xmm1             ; cos yaw
    movss xmm0, [cam_pitch]
    call sincos                         ; xmm0 = sin pitch, xmm1 = cos pitch
    movss xmm2, [rsp + 20h]
    movss xmm3, [rsp + 24h]
    movss [cam_right], xmm3
    mov  dword [cam_right + 4], 0
    xorps xmm4, xmm4
    subss xmm4, xmm2
    movss [cam_right + 8], xmm4
    mulss xmm4, xmm0
    movss [cam_up], xmm4
    movss [cam_up + 4], xmm1
    xorps xmm4, xmm4
    subss xmm4, xmm3
    mulss xmm4, xmm0
    movss [cam_up + 8], xmm4

    movss xmm4, [cam_dist]              ; położenie względem celu
    mulss xmm0, xmm4
    movss [asm_camera + 4], xmm0
    mulss xmm1, xmm4
    mulss xmm2, xmm1
    movss [asm_camera], xmm2
    mulss xmm3, xmm1
    movss [asm_camera + 8], xmm3
    SETF [asm_camera + 12], 0.0         ; cel: trochę ponad środkiem planszy
    SETF [asm_camera + 16], 0.35
    SETF [asm_camera + 20], 0.25

    ; wstrząs = trauma^2 * dwie nierówne sinusoidy wzdłuż osi kamery
    movss xmm0, [trauma]
    movss xmm1, [real_dt]
    MULF xmm1, 1.9
    subss xmm0, xmm1
    MAXF xmm0, 0.0
    movss [trauma], xmm0
    mulss xmm0, xmm0
    MULF xmm0, 0.42
    movss [rsp + 28h], xmm0
%assign n 0
%rep 2
    cvtsi2ss xmm0, dword [now_ms]
    %if n = 0
        MULF xmm0, 0.071
    %else
        MULF xmm0, 0.093
    %endif
    call sincos
    mulss xmm0, [rsp + 28h]
    movss [rsp + 2Ch + n * 4], xmm0
    %assign n n + 1
%endrep
%assign axis 0
%rep 3
    movss xmm0, [cam_right + axis * 4]
    mulss xmm0, [rsp + 2Ch]
    movss xmm1, [cam_up + axis * 4]
    mulss xmm1, [rsp + 30h]
    addss xmm0, xmm1
    addss xmm0, [asm_camera + 12 + axis * 4]
    movss [asm_camera + 12 + axis * 4], xmm0
    addss xmm0, [asm_camera + axis * 4]
    movss [asm_camera + axis * 4], xmm0
    mov  eax, [cam_up + axis * 4]
    mov  [asm_camera + 24 + axis * 4], eax
    %assign axis axis + 1
%endrep
ENDPROC

; ============================================================ zdarzenia i efekty

; ----------------------------------------------------------------------------
; advance_clock(ecx = zegar ścienny w ms)
; ----------------------------------------------------------------------------
align 16
advance_clock:
    mov  eax, ecx
    sub  eax, [now_ms]
    mov  [now_ms], ecx
    mov  edx, 60                        ; po zacięciu gra zwalnia, a nie przeskakuje
    cmp  eax, edx
    cmova eax, edx
    cvtsi2ss xmm0, eax
    MULF xmm0, 0.001
    movss [real_dt], xmm0
    mov  edx, [hitstop_ms]
    cmp  edx, eax
    cmova edx, eax                      ; tyle z tej klatki zjada hitstop
    sub  [hitstop_ms], edx
    sub  eax, edx
    add  [clock_ms], eax
    cvtsi2ss xmm0, eax
    MULF xmm0, 0.001
    movss [game_dt], xmm0
    ret

; ----------------------------------------------------------------------------
; stay_busy(ecx = chwila)       do tej chwili komputer czeka, a HUD nie zdradza wyniku
; ----------------------------------------------------------------------------
align 16
stay_busy:
    cmp  ecx, [busy_until]
    jle  .done
    mov  [busy_until], ecx
.done:
    ret

; ----------------------------------------------------------------------------
; add_cue(ecx = chwila, edx = CUE_*, r8d = pole)
; ----------------------------------------------------------------------------
align 16
add_cue:
    lea  rax, [cues]
    mov  r9d, CUES
.slot:
    cmp  dword [rax + CUE.time], 0
    je   .free
    add  rax, CUE_size
    dec  r9d
    jnz  .slot
    ret
.free:
    mov  [rax + CUE.time], ecx
    mov  [rax + CUE.kind], edx
    mov  [rax + CUE.cell], r8d
    jmp  stay_busy

; ----------------------------------------------------------------------------
; add_ghost(ecx = model, edx = pole, r8d = do kiedy stoi) -> rax = GHOST
; ----------------------------------------------------------------------------
align 16
add_ghost:
    lea  rax, [ghosts]
    mov  r9d, GHOSTS - 1                ; gdy brak miejsca, nadpisuje ostatni
.slot:
    cmp  dword [rax + GHOST.model], 0
    je   .free
    add  rax, GHOST_size
    dec  r9d
    jnz  .slot
.free:
    inc  ecx
    mov  [rax + GHOST.model], ecx
    mov  [rax + GHOST.cell], edx
    mov  [rax + GHOST.time], r8d
    mov  dword [rax + GHOST.flies], 0
    mov  dword [rax + GHOST.yaw], 0
    SETF [rax + GHOST.scale], 1.0
    ret

; ----------------------------------------------------------------------------
; int jump_length(ecx, edx = pola)      czas skoku w ms, dalej = dłużej
; ----------------------------------------------------------------------------
align 16
jump_length:
    call cell_distance
    imul eax, eax, JUMP_STEP_MS
    add  eax, JUMP_MS - JUMP_STEP_MS
    ret

; ----------------------------------------------------------------------------
; anim_at(ecx = pole) -> rax = ANIM     anim_end(ecx) -> eax = chwila lądowania
; ----------------------------------------------------------------------------
align 16
anim_at:
    mov  eax, ecx
    shl  eax, 5                         ; ANIM_size = 32
    lea  r9, [anims]
    add  rax, r9
    ret
anim_end:
    call anim_at
    cmp  dword [rax + ANIM.kind], ANIM_NONE
    je   .now
    mov  r9d, [rax + ANIM.start]
    add  r9d, [rax + ANIM.length]
    mov  eax, r9d
    cmp  eax, [event_time]
    jge  .done
.now:
    mov  eax, [event_time]
.done:
    ret

; ----------------------------------------------------------------------------
; start_jump(ecx = skąd, edx = dokąd, r8d = początek)   zapisuje ANIM pola docelowego
; ----------------------------------------------------------------------------
PROC start_jump, 20h, rbx, rsi, rdi
    mov  ebx, ecx
    mov  esi, edx
    mov  edi, r8d
    call jump_length
    mov  edx, eax
    mov  ecx, esi
    call anim_at
    mov  dword [rax + ANIM.kind], ANIM_JUMP
    mov  [rax + ANIM.from], ebx
    mov  [rax + ANIM.start], edi
    mov  [rax + ANIM.length], edx
    lea  ebx, [rdi + rdx]
    lea  ecx, [rdi + CROUCH_MS]
    mov  edx, CUE_HOP
    mov  r8d, esi
    call add_cue
    mov  ecx, ebx
    mov  edx, CUE_LAND
    mov  r8d, esi
    call add_cue
ENDPROC

; ----------------------------------------------------------------------------
; process_events()      rozkłada kolejkę z engine.asm na animacje i efekty
; ----------------------------------------------------------------------------
section .rdata
align 4, db 0
event_handlers:                         ; kolejność jak EV_*
%macro HANDLERS 1-*
    %rep %0
        dd %1 - event_handlers
        %rotate 1
    %endrep
%endmacro
    HANDLERS on_reset, on_select, on_move, on_wait, on_lunge, on_hit, on_king_hit
    HANDLERS on_smash, on_shock, on_stun, on_promote, on_eat, on_sprout, on_build
    HANDLERS on_throw, on_ignite, on_horn, on_win
section .text

PROC process_events, 28h, rbx, rsi
    mov  eax, [clock_ms]
    mov  [event_time], eax
    lea  rsi, [events]
    xor  ebx, ebx
.event:
    cmp  ebx, [event_count]
    jae  .drained
    mov  eax, [rsi]
    mov  ecx, [rsi + EV_A]
    mov  edx, [rsi + EV_B]
    mov  r8d, [rsi + EV_C]
    lea  r9, [event_handlers]
    movsxd rax, dword [r9 + rax * 4]
    add  rax, r9
    call rax
    add  rsi, 16
    inc  ebx
    jmp  .event
.drained:
    mov  dword [event_count], 0
ENDPROC

; Procedury obsługi: ecx, edx, r8d = trzy liczby zdarzenia

PROC on_reset, 20h, rdi
    lea  rdi, [effects]
    xor  eax, eax
    mov  ecx, (effects_end - effects) / 8
    rep  stosq
    mov  [hitstop_ms], eax
    mov  [trauma], eax
    mov  [rules_tab], eax
    mov  dword [rules_open], 1          ; partia zaczyna się od tablicy zasad
    mov  dword [intro_pending], 1
    mov  eax, [clock_ms]
    mov  [busy_until], eax
    mov  rax, [king_hp]
    mov  [shown_hp], rax
ENDPROC

align 16
on_select:
    mov  r8d, [event_time]
    mov  edx, ecx
    jmp  start_hop

; Podskok w miejscu: ecx = skąd = edx = dokąd, r8d = początek
PROC start_hop, 20h, rbx, rsi, rdi
    mov  esi, r8d
    mov  ebx, edx
    call anim_at
    mov  dword [rax + ANIM.kind], ANIM_JUMP
    mov  [rax + ANIM.from], ebx
    mov  [rax + ANIM.start], esi
    mov  dword [rax + ANIM.length], JUMP_MS - JUMP_STEP_MS
    lea  ecx, [rsi + CROUCH_MS]
    mov  edx, CUE_PICK
    mov  r8d, ebx
    call add_cue
ENDPROC

PROC on_move, 28h, rbx, rsi, rdi, r12
    mov  ebx, ecx                       ; skąd
    mov  esi, edx                       ; dokąd
    lea  rdx, [stun_since]              ; te znaczniki wędrują z figurą
    mov  eax, [rdx + rbx * 4]
    mov  [rdx + rsi * 4], eax
    mov  dword [rdx + rbx * 4], 0
    lea  rdx, [promo_time]
    mov  eax, [rdx + rbx * 4]
    mov  [rdx + rsi * 4], eax
    mov  dword [rdx + rbx * 4], 0
    lea  rdx, [hurt_time]
    mov  dword [rdx + rbx * 4], 0
    mov  dword [rdx + rsi * 4], 0

    call anim_at
    mov  rdi, rax                       ; ruch na opuszczanym polu
    cmp  dword [rdi + ANIM.kind], ANIM_LUNGE
    jne  .jump
    mov  eax, [clock_ms]                ; odrzut: ten sam doskok, inne lądowanie
    cmp  eax, [rdi + ANIM.start]
    jge  .jump
    mov  ecx, esi
    call anim_at
    movups xmm0, [rdi]
    movups [rax], xmm0
    movups xmm0, [rdi + 16]
    movups [rax + 16], xmm0
    jmp  .clear
.jump:
    mov  ecx, ebx
    call anim_end                       ; czeka, aż skończy się poprzedni skok
    mov  r8d, eax
    mov  ecx, ebx
    mov  edx, esi
    call start_jump
.clear:
    mov  dword [rdi + ANIM.kind], ANIM_NONE
ENDPROC

align 16
on_wait:
    call anim_end
    mov  [event_time], eax
    ret

PROC on_lunge, 28h, rbx, rsi, rdi, r12
    mov  ebx, ecx
    mov  esi, edx
    call jump_length
    mov  edi, eax
    mov  ecx, ebx
    call anim_at
    mov  dword [rax + ANIM.kind], ANIM_LUNGE
    mov  [rax + ANIM.from], ebx
    mov  [rax + ANIM.via], esi
    mov  ecx, [event_time]
    mov  [rax + ANIM.lunge], ecx
    mov  [rax + ANIM.lunge_len], edi
    lea  r12d, [rcx + rdi]              ; chwila trafienia i zarazem odbicia
    mov  [rax + ANIM.start], r12d
    mov  [rax + ANIM.length], edi
    mov  [event_time], r12d
    add  ecx, CROUCH_MS
    mov  edx, CUE_HOP
    mov  r8d, ebx
    call add_cue
    lea  ecx, [r12 + rdi]
    mov  edx, CUE_LAND
    mov  r8d, ebx
    call add_cue
ENDPROC

; Zbita figura stoi do trafienia, a potem wylatuje w kierunku ciosu
PROC on_hit, 30h, rbx, rsi, rdi, r12, r13
    mov  ebx, ecx
    mov  esi, edx
    mov  r12d, r8d
    mov  edi, [event_time]
    cmp  r12d, 64
    jae  .burnt
    sub  edi, HIT_LEAD_MS
.burnt:
    mov  eax, esi
    shr  eax, 3
    imul eax, eax, 6
    and  esi, CLASS_MASK
    lea  ecx, [rax + rsi + M_gnome_0_1 - 1]
    mov  edx, ebx
    mov  r8d, edi
    call add_ghost
    mov  r13, rax
    mov  dword [r13 + GHOST.flies], 1
    cmp  dword [r13 + GHOST.model], M_gnome_1_1 + 1
    jae  .facing
    SETF [r13 + GHOST.yaw], 3.1415927   ; Czerwoni stoją tyłem do osi z
.facing:
    lea  rdx, [class_shape]
    lea  eax, [rsi + rsi * 2]
    mov  eax, [rdx + rax * 4 - 12]
    mov  [r13 + GHOST.scale], eax

    LDF  xmm0, 0.35                     ; ogień podrzuca prawie pionowo
    movss [r13 + GHOST.dir_x], xmm0
    mov  dword [r13 + GHOST.dir_z], 0
    cmp  r12d, 64
    jae  .aimed
    mov  ecx, ebx
    call cell_center
    movss [rsp + 20h], xmm0
    movss [rsp + 24h], xmm1
    mov  ecx, r12d
    call cell_center
    movss xmm2, [rsp + 20h]
    subss xmm2, xmm0
    movss xmm3, [rsp + 24h]
    subss xmm3, xmm1
    movaps xmm0, xmm2
    mulss xmm0, xmm0
    movaps xmm1, xmm3
    mulss xmm1, xmm1
    addss xmm0, xmm1
    MAXF xmm0, 0.01
    sqrtss xmm0, xmm0
    divss xmm2, xmm0
    divss xmm3, xmm0
    movss [r13 + GHOST.dir_x], xmm2
    movss [r13 + GHOST.dir_z], xmm3
.aimed:
    mov  ecx, edi
    mov  edx, CUE_HIT
    mov  r8d, ebx
    call add_cue
    lea  ecx, [rdi + 400]
    call stay_busy
ENDPROC

align 16
on_king_hit:
    mov  r8d, ecx
    lea  rax, [hurt_time]
    mov  ecx, [event_time]
    mov  [rax + r8 * 4], ecx
    mov  edx, CUE_KING_HIT
    jmp  add_cue

PROC on_smash, 20h, rbx
    mov  ebx, ecx
    mov  edx, ecx
    mov  ecx, M_barricade
    mov  r8d, [event_time]
    call add_ghost
    mov  ecx, [event_time]
    mov  edx, CUE_SMASH
    mov  r8d, ebx
    call add_cue
ENDPROC

align 16
on_shock:
    mov  r8d, ecx
    mov  ecx, [event_time]
    mov  edx, CUE_SHOCK
    jmp  add_cue

align 16
on_stun:
    mov  r8d, ecx
    lea  rax, [stun_since]
    mov  ecx, [event_time]
    mov  [rax + r8 * 4], ecx
    mov  edx, CUE_ICE
    jmp  add_cue

PROC on_promote, 20h, rbx
    mov  ebx, ecx
    call anim_end
    lea  rdx, [promo_time]
    mov  [rdx + rbx * 4], eax
    mov  ecx, eax
    mov  edx, CUE_PROMOTE
    mov  r8d, ebx
    call add_cue
    lea  rdx, [promo_time]
    mov  ecx, [rdx + rbx * 4]
    add  ecx, PROMO_MS
    call stay_busy
ENDPROC

PROC on_eat, 28h, rbx, rsi
    mov  ebx, ecx
    call anim_end
    mov  esi, eax
    mov  ecx, M_mushroom
    mov  edx, ebx
    mov  r8d, eax
    call add_ghost
    mov  ecx, esi
    mov  edx, CUE_EAT
    mov  r8d, ebx
    call add_cue
ENDPROC

PROC on_sprout, 20h, rbx
    mov  ebx, ecx
    mov  ecx, edx
    call anim_end
    lea  ecx, [rax + 160]
    lea  rdx, [fx_since]
    mov  [rdx + rbx * 4], ecx
    mov  edx, CUE_SPROUT
    mov  r8d, ebx
    call add_cue
ENDPROC

PROC on_build, 28h, rbx, rsi
    mov  ebx, ecx
    mov  esi, edx
    mov  ecx, [event_time]
    lea  rdx, [fx_since]
    mov  [rdx + rbx * 4], ecx
    add  ecx, 200                       ; płot spada z góry i wbija się w pole
    mov  edx, CUE_BUILD
    mov  r8d, ebx
    call add_cue
    mov  ecx, esi
    mov  edx, esi
    mov  r8d, [event_time]
    call start_hop
ENDPROC

PROC on_throw, 28h, rbx, rsi
    mov  ebx, ecx
    mov  esi, edx
    mov  r8d, [event_time]
    mov  edx, ecx
    call start_hop
    mov  ecx, ebx
    mov  edx, esi
    call cell_distance
    imul eax, eax, 70
    add  eax, 330                       ; czas lotu
    lea  rdx, [shots]
    mov  ecx, SHOTS - 1
.slot:
    cmp  dword [rdx + SHOT.start], 0
    je   .free
    add  rdx, SHOT_size
    dec  ecx
    jnz  .slot
.free:
    mov  ecx, [event_time]
    add  ecx, CROUCH_MS
    mov  [rdx + SHOT.start], ecx
    mov  [rdx + SHOT.length], eax
    mov  [rdx + SHOT.from], ebx
    mov  [rdx + SHOT.to], esi
    add  eax, ecx
    mov  [event_time], eax
    mov  edx, CUE_THROW
    mov  r8d, ebx
    call add_cue
ENDPROC

align 16
on_ignite:
    mov  r8d, ecx
    lea  rax, [fx_since]
    mov  ecx, [event_time]
    mov  [rax + r8 * 4], ecx
    mov  edx, CUE_IGNITE
    jmp  add_cue

PROC on_horn, 20h, rbx
    mov  ebx, ecx
    mov  edx, ecx
    mov  r8d, [event_time]
    call start_hop
    mov  ecx, [event_time]
    mov  edx, CUE_HORN
    mov  r8d, ebx
    call add_cue
    add  dword [event_time], 260        ; krasnale ruszają na dźwięk rogu
ENDPROC

align 16
on_win:
    mov  r8d, ecx
    mov  ecx, [event_time]
    add  ecx, 500
    mov  edx, CUE_WIN
    jmp  add_cue

; ----------------------------------------------------------------------------
; Efekty. Każdy to dźwięk, hitstop, wstrząs, dwa wybuchy cząsteczek i dodatek.
; ----------------------------------------------------------------------------
CUE_HOP         equ 0
CUE_LAND        equ 1
CUE_PICK        equ 2
CUE_HIT         equ 3
CUE_KING_HIT    equ 4
CUE_SMASH       equ 5
CUE_SHOCK       equ 6
CUE_ICE         equ 7
CUE_PROMOTE     equ 8
CUE_EAT         equ 9
CUE_SPROUT      equ 10
CUE_BUILD       equ 11
CUE_THROW       equ 12
CUE_IGNITE      equ 13
CUE_HORN        equ 14
CUE_WIN         equ 15

EXTRA_NONE      equ 0
EXTRA_WAVE      equ 1                   ; złota fala Berserkera
EXTRA_PROMOTE   equ 2                   ; fala i podskok
EXTRA_PUFF      equ 3                   ; mała fala kurzu

P_DUST          equ 0
P_STAR          equ 1
P_SPARK         equ 2
P_CHIP          equ 3
P_ICE           equ 4
P_LEAF          equ 5
P_CONFETTI      equ 6
P_GOLD          equ 7
P_EMBER         equ 8
P_GREEN         equ 9

section .rdata
; dźwięk, hitstop w ms, wstrząs w %, cząsteczki 1 i liczba, cząsteczki 2 i liczba, dodatek
cue_table:
    db SND_HOP,     0,          0,   P_DUST, 3,    P_DUST, 0,     EXTRA_NONE
    db SND_LAND,    0,          6,   P_DUST, 6,    P_DUST, 0,     EXTRA_NONE
    db SND_PICK,    0,          0,   P_DUST, 0,    P_DUST, 0,     EXTRA_NONE
    db SND_BONK,    HITSTOP_MS, 55,  P_STAR, 9,    P_SPARK, 14,   EXTRA_NONE
    db SND_KING,    HITSTOP_MS, 75,  P_STAR, 7,    P_GOLD, 16,    EXTRA_PUFF
    db SND_SMASH,   HITSTOP_MS, 60,  P_CHIP, 22,   P_DUST, 8,     EXTRA_NONE
    db SND_SHOCK,   0,          70,  P_GOLD, 22,   P_CHIP, 6,     EXTRA_WAVE
    db SND_ICE,     0,          15,  P_ICE, 11,    P_DUST, 3,     EXTRA_NONE
    db SND_PROMOTE, 0,          30,  P_GOLD, 30,   P_STAR, 8,     EXTRA_PROMOTE
    db SND_EAT,     0,          0,   P_GOLD, 14,   P_LEAF, 5,     EXTRA_NONE
    db SND_SPROUT,  0,          0,   P_LEAF, 10,   P_DUST, 3,     EXTRA_NONE
    db SND_BUILD,   0,          18,  P_CHIP, 6,    P_DUST, 7,     EXTRA_NONE
    db SND_THROW,   0,          0,   P_GREEN, 4,   P_DUST, 0,     EXTRA_NONE
    db SND_FIRE,    HITSTOP_MS, 65,  P_SPARK, 26,  P_GREEN, 16,   EXTRA_PUFF
    db SND_HORN,    0,          10,  P_GOLD, 8,    P_DUST, 0,     EXTRA_WAVE
    db SND_WIN,     0,          25,  P_CONFETTI, 130, P_GOLD, 20, EXTRA_NONE

; Rodzaje cząsteczek. Sposób rysowania: 0 = bryła, 1 = światło, 2 = dym lub obrazek
struc KIND
    .draw       resd 1
    .what       resd 1                  ; model bryły albo tekstura
    .skin       resd 1                  ; tekstura bryły
    .life       resd 1                  ; ms
    .speed      resd 1                  ; na boki, pól na sekundę
    .up         resd 1
    .height     resd 1                  ; skąd startuje
    .spread     resd 1                  ; rozrzut startu
    .size       resd 1
    .gravity    resd 1
    .color1     resd 1                  ; losuje jeden z dwóch
    .color2     resd 1
endstruc
align 4, db 0
particle_kinds:
    dd 2, T_smoke, 0, 480,         1.1, 0.5, 0.08, 0.18, 0.17, 0.0,  0D8C4A46Eh, 0B8A08258h
    dd 2, T_star,  0, 800,         2.0, 3.4, 1.00, 0.15, 0.17, 8.0,  0FFD84AFFh, 0FFF2B0FFh
    dd 1, T_glow,  0, 620,         2.7, 3.0, 0.60, 0.15, 0.11, 8.0,  0FFC04AFFh, 0FF7A2AFFh
    dd 0, M_CUBE,  T_beam, 1250,   2.0, 3.5, 0.35, 0.30, 0.13, 10.0, 0FFE2B8FFh, 0E8B884FFh
    dd 0, M_CRYSTAL, T_white, 900, 1.7, 2.6, 0.30, 0.25, 0.15, 9.0,  0B8E8FFC8h, 0E4F8FFD8h
    dd 0, M_CUBE,  T_white, 800,   1.1, 2.3, 0.15, 0.20, 0.07, 7.0,  06E9A34FFh, 0A8C04AFFh
    dd 0, M_CUBE,  T_white, 4200,  0.6, 0.4, 6.00, 4.60, 0.11, 0.7,  0E84A3CFFh, 03C78E8FFh
    dd 1, T_glow,  0, 1000,        0.9, 1.7, 0.40, 0.35, 0.13, -0.6, 0FFD050FFh, 0FFF0A0FFh
    dd 1, T_glow,  0, 1100,        0.25, 1.5, 0.60, 0.22, 0.055, -0.5, 0FFA030FFh, 0FF6020FFh
    dd 1, T_glow,  0, 750,         1.8, 2.4, 0.40, 0.15, 0.12, 6.0,  050FF60FFh, 0B0FF80FFh
section .text

; ----------------------------------------------------------------------------
; run_cues()            uruchamia efekty, na które przyszła pora
; ----------------------------------------------------------------------------
PROC run_cues, 28h, rbx, rsi, rdi, r12
    lea  rbx, [cues]
    mov  r12d, CUES
.cue:
    mov  eax, [rbx + CUE.time]
    test eax, eax
    jz   .next
    cmp  eax, [clock_ms]
    jg   .next
    mov  dword [rbx + CUE.time], 0
    mov  edi, [rbx + CUE.cell]
    mov  eax, [rbx + CUE.kind]
    lea  rsi, [cue_table]
    lea  rsi, [rsi + rax * 8]
    movzx ecx, byte [rsi]
    call play_sound
    movzx eax, byte [rsi + 1]
    cmp  eax, [hitstop_ms]
    jbe  .no_stop
    mov  [hitstop_ms], eax
.no_stop:
    movzx eax, byte [rsi + 2]
    cvtsi2ss xmm0, eax
    MULF xmm0, 0.01
    maxss xmm0, [trauma]                ; mocniejszy wstrząs wygrywa, nie sumują się
    movss [trauma], xmm0
    movzx ecx, byte [rsi + 3]
    mov  edx, edi
    movzx r8d, byte [rsi + 4]
    call burst
    movzx ecx, byte [rsi + 5]
    mov  edx, edi
    movzx r8d, byte [rsi + 6]
    call burst
    cmp  byte [rsi], SND_KING
    je   .hearts
    cmp  byte [rsi], SND_WIN
    jne  .extra
.hearts:
    mov  rax, [king_hp]
    mov  [shown_hp], rax

.extra:
    mov  ecx, edi
    movzx eax, byte [rsi + 7]
    cmp  eax, EXTRA_WAVE
    je   .wave
    cmp  eax, EXTRA_PUFF
    je   .puff
    cmp  eax, EXTRA_PROMOTE
    jne  .next
    mov  edx, edi                       ; świeży Berserker podskakuje z radości
    mov  r8d, [clock_ms]
    call start_hop
    mov  ecx, edi
.wave:
    mov  edx, 0FFB830C0h
    LDF  xmm0, 3.2
    call add_wave
    jmp  .next
.puff:
    mov  edx, 0FFE0B0B0h
    LDF  xmm0, 1.5
    call add_wave
.next:
    add  rbx, CUE_size
    dec  r12d
    jnz  .cue
ENDPROC

; ----------------------------------------------------------------------------
; add_wave(ecx = pole, edx = kolor, xmm0 = promień)
; ----------------------------------------------------------------------------
align 16
add_wave:
    mov  eax, [next_wave]
    inc  dword [next_wave]
    xor  r9d, r9d
    cmp  eax, WAVES
    cmovae eax, r9d
    jb   .store
    mov  dword [next_wave], 1
.store:
    shl  eax, 4
    lea  r9, [waves]
    add  r9, rax
    mov  eax, [clock_ms]
    mov  [r9 + WAVE.start], eax
    mov  [r9 + WAVE.cell], ecx
    mov  [r9 + WAVE.color], edx
    movss [r9 + WAVE.size], xmm0
    ret

; ----------------------------------------------------------------------------
; burst(ecx = P_*, edx = pole, r8d = ile)       wybuch cząsteczek nad polem
; ----------------------------------------------------------------------------
PROC burst, 38h, rbx, rsi, rdi, r12
    mov  edi, r8d
    mov  r12d, ecx
    imul ecx, ecx, KIND_size
    lea  rsi, [particle_kinds]
    add  rsi, rcx
    mov  ecx, edx
    call cell_center
    cmp  r12d, P_CONFETTI
    jne  .centre
    xorps xmm0, xmm0                    ; konfetti sypie się na całą planszę
    xorps xmm1, xmm1
.centre:
    movss [rsp + 20h], xmm0
    movss [rsp + 24h], xmm1
.particle:
    dec  edi
    js   .ret
    mov  eax, [next_particle]           ; najstarsze ustępują miejsca nowym
    lea  ecx, [rax + 1]
    xor  edx, edx
    cmp  ecx, PARTICLES
    cmovae ecx, edx
    mov  [next_particle], ecx
    imul eax, eax, PARTICLE_size
    lea  rbx, [particles]
    add  rbx, rax
    mov  [rbx + PARTICLE.kind], r12d
    mov  eax, [clock_ms]
    mov  [rbx + PARTICLE.born], eax

    call random01
    movss [rbx + PARTICLE.seed], xmm0
    MULF xmm0, 0.6                      ; życie: 70% do 130%
    ADDF xmm0, 0.7
    cvtsi2ss xmm1, dword [rsi + KIND.life]
    mulss xmm0, xmm1
    cvtss2si eax, xmm0
    mov  [rbx + PARTICLE.life], eax
    call random01
    mov  eax, [rsi + KIND.color1]
    CMPF xmm0, 0.5
    cmova eax, [rsi + KIND.color2]
    mov  [rbx + PARTICLE.color], eax
    call random01
    ADDF xmm0, 0.5
    mulss xmm0, [rsi + KIND.size]
    movss [rbx + PARTICLE.size], xmm0

    call random11
    mulss xmm0, [rsi + KIND.spread]
    addss xmm0, [rsp + 20h]
    movss [rbx + PARTICLE.x], xmm0
    call random11
    mulss xmm0, [rsi + KIND.spread]
    addss xmm0, [rsp + 24h]
    movss [rbx + PARTICLE.z], xmm0
    call random01
    mulss xmm0, [rsi + KIND.spread]
    addss xmm0, [rsi + KIND.height]
    movss [rbx + PARTICLE.y], xmm0

    call random01                       ; kierunek i prędkość na boki
    MULF xmm0, 6.2831853
    call sincos
    movss [rbx + PARTICLE.vx], xmm0
    movss [rbx + PARTICLE.vz], xmm1
    call random01
    MULF xmm0, 0.8
    ADDF xmm0, 0.35
    mulss xmm0, [rsi + KIND.speed]
    movaps xmm1, xmm0
    mulss xmm0, [rbx + PARTICLE.vx]
    movss [rbx + PARTICLE.vx], xmm0
    mulss xmm1, [rbx + PARTICLE.vz]
    movss [rbx + PARTICLE.vz], xmm1
    call random01
    MULF xmm0, 0.7
    ADDF xmm0, 0.5
    mulss xmm0, [rsi + KIND.up]
    movss [rbx + PARTICLE.vy], xmm0
    jmp  .particle
ENDPROC

; ----------------------------------------------------------------------------
; scene_particles()     przesuwa cząsteczki o jedną klatkę i dopisuje je do list
; ----------------------------------------------------------------------------
PROC scene_particles, 38h, rbx, rsi, rdi, r12
    lea  rbx, [particles]
    mov  r12d, PARTICLES
.particle:
    mov  ecx, [rbx + PARTICLE.born]
    test ecx, ecx
    jz   .next
    mov  edx, [rbx + PARTICLE.life]
    call progress
    CMPF xmm0, 1.0
    jb   .alive
    mov  dword [rbx + PARTICLE.born], 0
    jmp  .next
.alive:
    movss [rsp + 20h], xmm0             ; wiek 0..1
    imul eax, [rbx + PARTICLE.kind], KIND_size
    lea  rsi, [particle_kinds]
    add  rsi, rax

    movss xmm5, [game_dt]
    movss xmm0, [rsi + KIND.gravity]
    mulss xmm0, xmm5
    movss xmm1, [rbx + PARTICLE.vy]
    subss xmm1, xmm0
    movss [rbx + PARTICLE.vy], xmm1
%assign axis 0
%rep 3
    movss xmm0, [rbx + PARTICLE.vx + axis * 4]
    mulss xmm0, xmm5
    addss xmm0, [rbx + PARTICLE.x + axis * 4]
    movss [rbx + PARTICLE.x + axis * 4], xmm0
    %assign axis axis + 1
%endrep
    movss xmm0, [rbx + PARTICLE.y]      ; odbicie od planszy
    CMPF xmm0, 0.04
    ja   .above
    SETF [rbx + PARTICLE.y], 0.04
    movss xmm0, [rbx + PARTICLE.vy]
    MULF xmm0, -0.42
    movss [rbx + PARTICLE.vy], xmm0
    movss xmm0, [rbx + PARTICLE.vx]
    MULF xmm0, 0.62
    movss [rbx + PARTICLE.vx], xmm0
    movss xmm0, [rbx + PARTICLE.vz]
    MULF xmm0, 0.62
    movss [rbx + PARTICLE.vz], xmm0
.above:
    cmp  dword [rsi + KIND.draw], 0
    je   .solid

    LDF  xmm0, 1.0                      ; gaśnie do zera
    subss xmm0, [rsp + 20h]
    addss xmm0, xmm0
    mov  ecx, [rbx + PARTICLE.color]
    call fade_color
    mov  edx, eax
    movss xmm3, [rbx + PARTICLE.size]
    cmp  dword [rsi + KIND.what], T_smoke
    jne  .same_size
    movss xmm0, [rsp + 20h]             ; kurz rośnie
    MULF xmm0, 1.6
    ADDF xmm0, 0.8
    mulss xmm3, xmm0
.same_size:
    movaps xmm4, xmm3
    mov  ecx, [rsi + KIND.what]
    mov  r8d, [rsi + KIND.draw]
    and  r8d, 1
    movss xmm0, [rbx + PARTICLE.x]
    movss xmm1, [rbx + PARTICLE.y]
    movss xmm2, [rbx + PARTICLE.z]
    call billboard
    jmp  .next

.solid:
    mov  ecx, [rsi + KIND.what]
    call reset_pose
    mov  eax, [rsi + KIND.skin]
    mov  [pose + ITEM.texture], eax
    mov  eax, [rbx + PARTICLE.color]
    mov  [pose + ITEM.color], eax
    movups xmm0, [rbx + PARTICLE.x]
    movss xmm2, [rbx + PARTICLE.seed]
    MULF xmm2, 6.2831853
    movups [pose + POSE.x], xmm0        ; czwarta liczba trafia w yaw, zaraz ją zmienia
    movss [pose + POSE.yaw], xmm2
    LDF  xmm0, 1.0                      ; na koniec życia kurczy się i znika
    subss xmm0, [rsp + 20h]
    MULF xmm0, 4.0
    MINF xmm0, 1.0
    mulss xmm0, [rbx + PARTICLE.size]
    call scale_pose
    cmp  dword [rsi + KIND.what], M_CRYSTAL
    je   .shaped
    movss xmm0, [pose + POSE.sy]        ; wióry i konfetti są płaskie i podłużne
    MULF xmm0, 0.28
    movss [pose + POSE.sy], xmm0
    movss xmm0, [pose + POSE.sx]
    MULF xmm0, 1.9
    movss [pose + POSE.sx], xmm0
.shaped:
    call add_item
    mov  rdi, rax
    mov  rcx, [rbx + PARTICLE.x]
    mov  [pivot], rcx
    mov  ecx, [rbx + PARTICLE.z]
    mov  [pivot + 8], ecx
    movss xmm0, [rbx + PARTICLE.seed]
    MULF xmm0, 17.0
    call sincos
    movss [axis_x], xmm0
    movss [axis_z], xmm1
    movss xmm0, [rsp + 20h]             ; kozłuje coraz wolniej
    movss xmm1, xmm0
    MULF xmm1, 0.5
    LDF  xmm2, 1.0
    subss xmm2, xmm1
    mulss xmm0, xmm2
    MULF xmm0, 19.0
    mov  rax, rdi
    call tumble_item
.next:
    add  rbx, PARTICLE_size
    dec  r12d
    jnz  .particle
ENDPROC

; ==================================================================== skoki figur

; Punkty skoku: stamtąd (x0, z0) tam (x1, z1)
JUMP_X0         equ jump
JUMP_Z0         equ jump + 4
JUMP_X1         equ jump + 8
JUMP_Z1         equ jump + 12
JUMP_HEIGHT     equ jump + 16
JUMP_DX         equ jump + 20           ; przesunięcie x1 - x0, z1 - z0
JUMP_DZ         equ jump + 24
JUMP_P          equ jump + 28           ; ile drogi za nami

align 16
bend_hat:                               ; xmm3 = siła wzdłuż lotu, w układzie modelu
    movss xmm4, [pose + POSE.yaw]
    CMPF xmm4, 1.0
    jb   .same_way
    MULF xmm3, -1.0                     ; Czerwoni stoją tyłem
.same_way:
%macro BEND 2
    movss xmm4, [%1]
    MAXF xmm4, -1.5
    MINF xmm4, 1.5
    mulss xmm4, xmm3
    addss xmm4, [pose + %2]
    movss [pose + %2], xmm4
%endmacro
    BEND JUMP_DX, ITEM.bend_x
    BEND JUMP_DZ, ITEM.bend_z
    ret

; ----------------------------------------------------------------------------
; jump_pose(xmm0 = ms od początku skoku, xmm1 = czas skoku)
; Z punktów w jump ustawia w pose położenie, squash & stretch, pochylenie i opór
; czapki. Przysiad, łuk paraboliczny y = 4h * p * (1 - p), potem sprężynowanie.
; ----------------------------------------------------------------------------
PROC jump_pose, 38h
    movss xmm2, [JUMP_X1]
    subss xmm2, [JUMP_X0]
    movss [JUMP_DX], xmm2
    movss xmm2, [JUMP_Z1]
    subss xmm2, [JUMP_Z0]
    movss [JUMP_DZ], xmm2
    mov  dword [JUMP_P], 0
    CMPF xmm0, 0.0
    jbe  .place                         ; jeszcze stoi tam, skąd rusza
    comiss xmm0, xmm1
    jae  .landed
    LDF  xmm2, 80.0                     ; CROUCH_MS
    comiss xmm0, xmm2
    jae  .airborne

    MULF xmm0, 0.03926991               ; przysiad: pół sinusa w 80 ms
    call sincos
    MULF xmm0, -0.30
    ADDF xmm0, 1.0
    movss [pose + POSE.sy], xmm0
    jmp  .place

.airborne:
    subss xmm0, xmm2
    subss xmm1, xmm2
    divss xmm0, xmm1
    movss [JUMP_P], xmm0
    LDF  xmm1, 1.0
    subss xmm1, xmm0
    mulss xmm1, xmm0                    ; p * (1 - p)
    mulss xmm1, [JUMP_HEIGHT]
    MULF xmm1, 4.0
    addss xmm1, [pose + POSE.y]
    movss [pose + POSE.y], xmm1
    LDF  xmm1, 1.0                      ; prędkość pionowa: 1 na starcie, -1 na końcu
    subss xmm1, xmm0
    subss xmm1, xmm0
    movaps xmm2, xmm1
    mulss xmm2, xmm1
    MULF xmm2, 0.24                     ; rozciąga się, gdy leci szybko
    ADDF xmm2, 0.97
    movss [pose + POSE.sy], xmm2
    movaps xmm3, xmm1                   ; pochyla się w stronę lotu, na koniec prostuje
    MULF xmm3, 0.13
    movaps xmm2, xmm3
    mulss xmm2, [JUMP_DX]
    MAXF xmm2, -0.3
    MINF xmm2, 0.3
    movss [pose + POSE.lean_x], xmm2
    mulss xmm3, [JUMP_DZ]
    MAXF xmm3, -0.3
    MINF xmm3, 0.3
    movss [pose + POSE.lean_z], xmm3
    LDF  xmm3, -0.16                    ; czapka zostaje z tyłu
    call bend_hat
    jmp  .place

.landed:
    SETF [JUMP_P], 1.0
    subss xmm0, xmm1
    LDF  xmm2, 340.0                    ; RECOIL_MS
    comiss xmm0, xmm2
    jae  .place
    movaps xmm1, xmm0
    divss xmm1, xmm2
    LDF  xmm2, 1.0
    subss xmm2, xmm1
    mulss xmm2, xmm2                    ; gasnące drgania o okresie 170 ms
    movss [rsp + 20h], xmm2
    MULF xmm0, 0.03695991
    call sincos
    mulss xmm1, [rsp + 20h]
    MULF xmm1, -0.34
    ADDF xmm1, 1.0
    movss [pose + POSE.sy], xmm1
    movaps xmm3, xmm0                   ; czapka przelatuje do przodu i wraca
    mulss xmm3, [rsp + 20h]
    MULF xmm3, 0.20
    call bend_hat

.place:
    movss xmm0, [JUMP_DX]
    mulss xmm0, [JUMP_P]
    addss xmm0, [JUMP_X0]
    movss [pose + POSE.x], xmm0
    movss xmm0, [JUMP_DZ]
    mulss xmm0, [JUMP_P]
    addss xmm0, [JUMP_Z0]
    movss [pose + POSE.z], xmm0
    LDF  xmm0, 1.0                      ; stała objętość: szerokość = 1 / pierwiastek z wysokości
    divss xmm0, [pose + POSE.sy]
    sqrtss xmm0, xmm0
    movss [pose + POSE.sx], xmm0
    movss [pose + POSE.sz], xmm0
ENDPROC

; ----------------------------------------------------------------------------
; set_jump_cells(ecx = skąd, edx = dokąd)       wypełnia jump, wysokość od odległości
; ----------------------------------------------------------------------------
PROC set_jump_cells, 28h, rbx, rsi
    mov  ebx, ecx
    mov  esi, edx
    call cell_center
    movss [JUMP_X0], xmm0
    movss [JUMP_Z0], xmm1
    mov  ecx, esi
    call cell_center
    movss [JUMP_X1], xmm0
    movss [JUMP_Z1], xmm1
    mov  ecx, ebx
    mov  edx, esi
    call cell_distance
    cvtsi2ss xmm0, eax
    MULF xmm0, 0.16
    ADDF xmm0, 0.42
    movss [JUMP_HEIGHT], xmm0
ENDPROC

; ----------------------------------------------------------------------------
; animate_pose(ecx = pole)      ustawia w pose figurę z tego pola według jej ANIM
; ----------------------------------------------------------------------------
PROC animate_pose, 38h, rbx, rsi
    mov  ebx, ecx
    call anim_at
    mov  rsi, rax
    mov  ecx, [rsi + ANIM.kind]
    test ecx, ecx
    jnz  .moving
.standing:
    mov  ecx, ebx
    call cell_center
    movss [pose + POSE.x], xmm0
    movss [pose + POSE.z], xmm1
    jmp  .ret

.moving:
    mov  eax, [clock_ms]                ; po lądowaniu i sprężynowaniu już tylko stoi
    sub  eax, [rsi + ANIM.start]
    mov  edx, [rsi + ANIM.length]
    add  edx, RECOIL_MS
    cmp  eax, edx
    jl   .running
    mov  dword [rsi + ANIM.kind], ANIM_NONE
    jmp  .standing
.running:
    cmp  ecx, ANIM_DROP
    je   .drop
    cmp  ecx, ANIM_LUNGE
    je   .lunge
    mov  ecx, [rsi + ANIM.from]
    mov  edx, ebx
    call set_jump_cells
.jump:
    mov  eax, [clock_ms]
    sub  eax, [rsi + ANIM.start]
    cvtsi2ss xmm0, eax
    cvtsi2ss xmm1, dword [rsi + ANIM.length]
    call jump_pose
    jmp  .ret

; Doskok kończy się tuż przed celem, stamtąd zaczyna się skok na własne pole
.lunge:
    mov  ecx, [rsi + ANIM.from]
    mov  edx, [rsi + ANIM.via]
    call set_jump_cells
%macro SHORTEN 2                        ; 60% drogi od pierwszego do drugiego
    movss xmm0, [%2]
    subss xmm0, [%1]
    MULF xmm0, 0.6
    addss xmm0, [%1]
%endmacro
    SHORTEN JUMP_X0, JUMP_X1
    movss [JUMP_X1], xmm0
    SHORTEN JUMP_Z0, JUMP_Z1
    movss [JUMP_Z1], xmm0
    mov  eax, [clock_ms]
    cmp  eax, [rsi + ANIM.start]
    jge  .bounce
    sub  eax, [rsi + ANIM.lunge]
    cvtsi2ss xmm0, eax
    cvtsi2ss xmm1, dword [rsi + ANIM.lunge_len]
    call jump_pose
    jmp  .ret
.bounce:
    mov  rax, [JUMP_X1]
    mov  [JUMP_X0], rax
    mov  ecx, ebx
    call cell_center
    movss [JUMP_X1], xmm0
    movss [JUMP_Z1], xmm1
    jmp  .jump

; Na start partii figury spadają z góry: y = 7 * (1 - t^2)
.drop:
    mov  ecx, ebx
    mov  edx, ebx
    call set_jump_cells
    mov  ecx, [rsi + ANIM.start]
    mov  edx, [rsi + ANIM.length]
    call progress
    CMPF xmm0, 1.0
    jae  .jump
    MAXF xmm0, 0.0
    mulss xmm0, xmm0
    LDF  xmm1, 1.0
    subss xmm1, xmm0
    MULF xmm1, 9.0
    movss [pose + POSE.y], xmm1
    SETF [pose + POSE.sy], 1.18
    jmp  .standing
ENDPROC

; ----------------------------------------------------------------------------
; ride_waves()          fala uderzeniowa podrzuca figurę z pose, gdy pod nią przechodzi
; ----------------------------------------------------------------------------
PROC ride_waves, 38h, rbx, rsi
    lea  rbx, [waves]
    mov  esi, WAVES
.wave:
    mov  ecx, [rbx + WAVE.start]
    test ecx, ecx
    jz   .next
    mov  edx, WAVE_MS
    call progress
    CMPF xmm0, 1.0
    jae  .next
    movss [rsp + 20h], xmm0
    mov  ecx, [rbx + WAVE.cell]
    call cell_center
    subss xmm0, [pose + POSE.x]
    subss xmm1, [pose + POSE.z]
    mulss xmm0, xmm0
    mulss xmm1, xmm1
    addss xmm0, xmm1
    CMPF xmm0, 0.2                      ; sam środek stoi mocno
    jb   .next
    sqrtss xmm0, xmm0
    movss xmm1, [rsp + 20h]
    mulss xmm1, [rbx + WAVE.size]
    subss xmm0, xmm1                    ; odległość od grzbietu
    mulss xmm0, xmm0
    MULF xmm0, 4.0
    LDF  xmm1, 1.0
    subss xmm1, xmm0
    MAXF xmm1, 0.0
    LDF  xmm2, 1.0
    subss xmm2, [rsp + 20h]
    mulss xmm1, xmm2
    MULF xmm1, 0.45
    addss xmm1, [pose + POSE.y]
    movss [pose + POSE.y], xmm1
.next:
    add  rbx, WAVE_size
    dec  esi
    jnz  .wave
ENDPROC

; ========================================================================= scena

; ----------------------------------------------------------------------------
; int asm_build_scene(board, fx, int zaznaczone pole, int czas w ms)
; ----------------------------------------------------------------------------
PROC asm_build_scene, 30h, rbx, rsi, rdi
    mov  rsi, rcx                       ; board
    mov  rdi, rdx                       ; tile_fx
    mov  ebx, r8d                       ; zaznaczone pole
    mov  ecx, r9d
    cmp  dword [clock_ms], 0
    jne  .started
    mov  dword [clock_ms], 1000         ; 0 znaczy w tablicach "brak"
    mov  [now_ms], ecx
    mov  dword [fx_rng], 20261223
    SETF [want_pitch], PITCH_START
    SETF [cam_pitch], PITCH_START
    SETF [want_dist], DIST_START
    SETF [cam_dist], DIST_START
.started:
    call advance_clock
    call process_events
    call run_cues
    call update_camera

    xor  eax, eax
    mov  [item_count], eax
    mov  [quad_count], eax
    mov  [sprite_count], eax
    mov  [light_count], eax
    mov  [asm_fires + 12], eax
    mov  [asm_fires + 28], eax
    mov  [asm_fires + 44], eax
    mov  [asm_fires + 60], eax

    mov  eax, [clock_ms]                ; czy coś się jeszcze dzieje
    cmp  eax, [busy_until]
    setl al
    movzx eax, al
    or   eax, [rules_open]
    mov  [scene_busy], eax
    jnz  .hearts_later
    mov  rax, [king_hp]
    mov  [shown_hp], rax
.hearts_later:
    xor  eax, eax
    cmp  dword [winner], NONE
    je   .no_winner
    mov  eax, [scene_busy]
    xor  eax, 1
.no_winner:
    mov  [victory_shown], eax

    call scene_table
    mov  ecx, ebx
    call scene_marks
    mov  rcx, rsi
    mov  rdx, rdi
    mov  r8d, ebx
    call scene_board
    mov  ecx, ebx
    call scene_skill_targets
    call scene_ghosts
    call scene_shots
    call scene_waves
    call scene_particles

    xor  ecx, ecx
    mov  edx, ebx
    call scene_panel
    mov  ecx, 1
    mov  edx, ebx
    call scene_panel
    call scene_buttons
    call scene_victory
    call scene_rules
    mov  eax, [item_count]
ENDPROC

; ----------------------------------------------------------------------------
; scene_table()         blat, rama planszy i 64 pola
; ----------------------------------------------------------------------------
section .rdata
align 4, db 0
; Klocki nieruchome: tekstura, kolor, środek x, y, z, wymiary x, y, z, obrót
furniture:
    dd T_table, C_TABLE,     0.0, -0.36, -9.0,  34.0, 0.12, 18.0,  3.1415927
    dd T_table, C_TABLE,     0.0, -0.36, 9.0,   34.0, 0.12, 18.0,  0.0
    dd T_beam,  070503CFFh,  0.0, -0.20, 0.0,   8.30, 0.20, 8.30,  0.0
    dd T_beam,  0E8C8A8FFh,  0.0, -0.10, 4.26,  8.96, 0.42, 0.44,  0.0
    dd T_beam,  0E8C8A8FFh,  0.0, -0.10, -4.26, 8.96, 0.42, 0.44,  0.0
    dd T_beam,  0E8C8A8FFh,  4.26, -0.10, 0.0,  8.08, 0.42, 0.44,  1.5707963
    dd T_beam,  0E8C8A8FFh,  -4.26, -0.10, 0.0, 8.08, 0.42, 0.44,  1.5707963
    dd T_beam,  0FFD9A0FFh,  4.26, 0.0, 4.26,   0.56, 0.44, 0.56,  0.0
    dd T_beam,  0FFD9A0FFh,  4.26, 0.0, -4.26,  0.56, 0.44, 0.56,  0.0
    dd T_beam,  0FFD9A0FFh,  -4.26, 0.0, 4.26,  0.56, 0.44, 0.56,  0.0
    dd T_beam,  0FFD9A0FFh,  -4.26, 0.0, -4.26, 0.56, 0.44, 0.56,  0.0
FURNITURE       equ ($ - furniture) / 36
section .text

PROC scene_table, 20h, rbx, rsi, rdi
    lea  rsi, [furniture]
    mov  ebx, FURNITURE
.block:
    mov  ecx, M_CUBE
    call reset_pose
    mov  eax, [rsi]
    mov  [pose + ITEM.texture], eax
    mov  eax, [rsi + 4]
    mov  [pose + ITEM.color], eax
    movups xmm0, [rsi + 8]              ; x, y, z i szerokość
    movups [pose + POSE.x], xmm0
    mov  eax, [rsi + 20]
    mov  [pose + POSE.sx], eax
    mov  rax, [rsi + 24]
    mov  [pose + POSE.sy], rax
    mov  eax, [rsi + 32]
    mov  [pose + POSE.yaw], eax
    call add_item
    add  rsi, 36
    dec  ebx
    jnz  .block

    xor  ebx, ebx
.tile:
    mov  eax, ebx                       ; brzoza albo mech na przemian
    shr  eax, 3
    add  eax, ebx
    and  eax, 1
    lea  ecx, [rax + M_tile_wood]
    call reset_pose
    mov  ecx, ebx
    call cell_center
    movss [pose + POSE.x], xmm0
    movss [pose + POSE.z], xmm1
    imul eax, ebx, 5                    ; ćwierćobroty, żeby pola się nie powtarzały
    shr  eax, 2
    xor  eax, ebx
    and  eax, 2
    cvtsi2ss xmm0, eax
    MULF xmm0, 1.5707963
    movss [pose + POSE.yaw], xmm0
    call add_item
    inc  ebx
    cmp  ebx, 64
    jb   .tile
ENDPROC

; ----------------------------------------------------------------------------
; scene_marks(ecx = zaznaczone pole)    światła na polach: kursor, zaznaczenie, runy
; ----------------------------------------------------------------------------
PROC scene_marks, 38h, rbx, rsi, rdi, r12
    mov  edi, ecx
    cmp  dword [rules_open], 0
    jne  .ret
    mov  ecx, [hover_cell]
    cmp  ecx, 64
    jae  .no_hover
    mov  edx, T_fire_ring
    mov  r8d, 0FFF0C878h
    LDF  xmm3, 0.47
    call mark
.no_hover:
    cmp  edi, 64
    jae  .ret
    mov  ecx, 1400
    xor  edx, edx
    call clock_wave
    MULF xmm0, 0.02
    ADDF xmm0, 0.49
    movaps xmm3, xmm0
    mov  ecx, edi
    mov  edx, T_select
    call mark_dark

    lea  rsi, [valid_moves]
    xor  ebx, ebx
.cell:
    movzx r12d, byte [rsi + rbx]
    test r12d, r12d
    jz   .next
    mov  eax, ebx                       ; runy pulsują falą biegnącą po skosie
    shr  eax, 3
    mov  edx, ebx
    and  edx, 7
    add  edx, eax
    imul edx, edx, 110
    mov  ecx, 1500
    call clock_wave
    MULF xmm0, 0.03
    ADDF xmm0, 1.0
    movss [rsp + 20h], xmm0
    lea  edx, [r12 + T_rune_capture - MOVE_CAPTURE]
    cmp  r12d, MOVE_STEP
    jne  .draw
    mov  eax, ebx                       ; zwykły ruch ma cztery różne runy
    shr  eax, 3
    mov  edx, ebx
    and  edx, 7
    lea  edx, [rdx + rdx * 2]
    add  edx, eax
    and  edx, 3
    add  edx, T_rune_step_0
.draw:
    LDF  xmm3, 0.47
    mulss xmm3, [rsp + 20h]
    mov  ecx, ebx
    call mark_dark
.next:
    inc  ebx
    cmp  ebx, 64
    jb   .cell
ENDPROC

; ----------------------------------------------------------------------------
; mark(ecx = pole, edx = tekstura, r8d = kolor, xmm3 = pół boku)
; Tuż nad polem; mech wystaje na 0,04.
; ----------------------------------------------------------------------------
PROC mark, 28h
    movss [rsp + 20h], xmm3
    mov  r9d, r8d
    call cell_center
    movaps xmm2, xmm1
    LDF  xmm1, 0.048
    movss xmm3, [rsp + 20h]
    mov  ecx, edx
    mov  edx, r9d
    xor  r8d, r8d
    call ground_quad
ENDPROC

; To samo na ciemnym podkładzie: jasna runa ginęłaby na brzozie
PROC mark_dark, 20h, rbx, rsi, rdi
    mov  ebx, ecx
    mov  esi, edx
    movd edi, xmm3
    mov  edx, T_white
    mov  r8d, C_RUNE_BACK
    call mark
    mov  ecx, ebx
    mov  edx, esi
    mov  r8d, WHITE
    movd xmm3, edi
    call mark
ENDPROC

; ----------------------------------------------------------------------------
; scene_board(rcx = board, rdx = tile_fx, r8d = zaznaczone pole)
; Figury i efekty na polach oraz pudełka, w które trafia promień myszy.
; ----------------------------------------------------------------------------
PROC scene_board, 28h, rbx, rsi, rdi, r12
    mov  rsi, rcx
    mov  rdi, rdx
    mov  r12d, r8d
    xor  ebx, ebx
.cell:
    mov  ecx, ebx
    movzx edx, byte [rsi + rbx]
    movzx r8d, byte [rdi + rbx]
    cmp  r12d, 64                       ; po zaznaczeniu wróg i płot, których nie można
    jae  .solid                         ; zaatakować, nie zasłaniają pól za sobą
    lea  rax, [valid_moves]
    mov  r9b, [rax + rbx]
    lea  rax, [skill_moves]
    or   r9b, [rax + rbx]
    jnz  .solid
    xor  r8d, r8d
    mov  eax, edx
    shr  eax, 3
    cmp  eax, [turn]
    je   .solid
    xor  edx, edx
.solid:
    mov  r10d, r12d
    call pick_boxes
    movzx edx, byte [rdi + rbx]
    test edx, edx
    jz   .no_effect
    mov  ecx, ebx
    call scene_effect
.no_effect:
    movzx edx, byte [rsi + rbx]
    test edx, edx
    jz   .next
    cmp  dword [intro_pending], 0
    jne  .next
    mov  ecx, ebx
    mov  r8d, r12d
    call scene_piece
.next:
    inc  ebx
    cmp  ebx, 64
    jb   .cell
ENDPROC

; ----------------------------------------------------------------------------
; pick_boxes(ecx = pole, edx = figura, r8d = efekt, r10d = zaznaczone pole)
; Trzy pudełka na pole: płytka, tułów i czapka. Czapka jest wąska, więc obok niej
; da się kliknąć pole, które stoi za krasnalem. Zaznaczony ma tylko dół tułowia,
; żeby nie zasłaniał pola tuż przed sobą. Czego nie ma, ląduje pod stołem.
; ----------------------------------------------------------------------------
align 16
pick_boxes:
    call cell_center
    lea  rax, [asm_boxes]
    lea  r9d, [rcx + rcx * 2]
    lea  r9, [rax + r9 * 8]             ; 24 bajty na pudełko
%macro PICK_BOX 4                       ; numer, pół boku, dół, góra
    movaps xmm2, xmm0
    SUBF xmm2, %2
    movss [r9 + %1 * 64 * 24], xmm2
    SETF [r9 + %1 * 64 * 24 + 4], %3
    movaps xmm2, xmm1
    SUBF xmm2, %2
    movss [r9 + %1 * 64 * 24 + 8], xmm2
    movaps xmm2, xmm0
    ADDF xmm2, %2
    movss [r9 + %1 * 64 * 24 + 12], xmm2
    SETF [r9 + %1 * 64 * 24 + 16], %4
    movaps xmm2, xmm1
    ADDF xmm2, %2
    movss [r9 + %1 * 64 * 24 + 20], xmm2
%endmacro
    PICK_BOX 0, 0.5, -0.12, 0.02
    PICK_BOX 1, 0.32, -9.1, -9.0
    PICK_BOX 2, 0.15, -9.1, -9.0
    test edx, edx
    jnz  .figure
    cmp  r8d, FX_BARRICADE
    jb   .done
    PICK_BOX 1, 0.34, 0.0, 0.68
    ret
.figure:
    PICK_BOX 1, 0.32, 0.0, 0.6
    cmp  ecx, r10d
    je   .done
    SETF [r9 + 64 * 24 + 16], 0.95      ; tułów w całości
    PICK_BOX 2, 0.15, 0.95, 1.5
.done:
    ret

; ----------------------------------------------------------------------------
; scene_piece(ecx = pole, edx = figura, r8d = zaznaczone pole)
; ----------------------------------------------------------------------------
PROC scene_piece, 48h, rbx, rsi, rdi, r12
    mov  ebx, ecx
    mov  r12d, r8d
    mov  edi, edx
    and  edi, CLASS_MASK
    mov  esi, edx
    shr  esi, 3                         ; gracz
    lea  rax, [promo_time]              ; do lądowania na ostatnim rzędzie to Widłowy
    mov  eax, [rax + rbx * 4]
    cmp  eax, [clock_ms]
    jle  .promoted
    mov  edi, FORK
.promoted:
    imul ecx, esi, 6
    lea  ecx, [rcx + rdi + M_gnome_0_1 - 1]
    call reset_pose
    mov  dword [pose + ITEM.shadow], 1
    test esi, esi
    jnz  .faces_camera
    SETF [pose + POSE.yaw], 3.1415927
.faces_camera:

    ; czapka kołysze się w spoczynku, u każdego w innym rytmie, u zaznaczonego mocniej
    imul edx, ebx, 397
    mov  ecx, 2300
    call clock_wave
    MULF xmm0, 0.055
    MULF xmm1, 0.030
    cmp  ebx, r12d
    jne  .calm
    imul edx, ebx, 397
    mov  ecx, 900
    call clock_wave
    MULF xmm0, 0.15
    MULF xmm1, 0.06
.calm:
    movss [pose + ITEM.bend_x], xmm0
    movss [pose + ITEM.bend_z], xmm1

    mov  ecx, ebx
    call animate_pose
    call ride_waves
    imul edx, ebx, 611                  ; oddech
    mov  ecx, 2900
    call clock_wave
    MULF xmm0, 0.011
    ADDF xmm0, 1.0
    mulss xmm0, [pose + POSE.sy]
    movss [pose + POSE.sy], xmm0

    lea  rax, [stun]
    mov  dword [rsp + 30h], 0           ; 0..1 zamrożenia
    cmp  byte [rax + rbx], 0
    je   .not_frozen
    lea  rax, [stun_since]
    mov  ecx, [rax + rbx * 4]
    mov  edx, 160
    call progress
    MAXF xmm0, 0.0
    MINF xmm0, 1.0
    movss [rsp + 30h], xmm0
    movss [pose + ITEM.frost], xmm0
    LDF  xmm1, 1.0                      ; lód zatrzymuje też czapkę
    subss xmm1, xmm0
    movss xmm0, [pose + ITEM.bend_x]
    mulss xmm0, xmm1
    movss [pose + ITEM.bend_x], xmm0
    movss xmm0, [pose + ITEM.bend_z]
    mulss xmm0, xmm1
    movss [pose + ITEM.bend_z], xmm0
.not_frozen:

    lea  rax, [hurt_time]               ; trafiony król przysiada i czerwienieje
    mov  ecx, [rax + rbx * 4]
    test ecx, ecx
    jz   .healthy
    mov  edx, HURT_MS
    call progress
    CMPF xmm0, 0.0
    jb   .healthy
    CMPF xmm0, 1.0
    jae  .healthy
    LDF  xmm1, 1.0
    subss xmm1, xmm0
    movss [rsp + 34h], xmm1
    MULF xmm0, 15.0
    call sincos
    mulss xmm0, [rsp + 34h]
    movaps xmm1, xmm0
    MULF xmm0, -0.22
    ADDF xmm0, 1.0
    mulss xmm0, [pose + POSE.sy]
    movss [pose + POSE.sy], xmm0
    MULF xmm1, 0.16
    movss [pose + POSE.lean_x], xmm1
    movss xmm0, [rsp + 34h]
    MULF xmm0, 170.0
    cvtss2si eax, xmm0
    mov  ecx, 255
    sub  ecx, eax
    mov  edx, ecx
    shl  edx, 8
    or   edx, ecx
    shl  edx, 8
    or   edx, 0FF0000FFh                ; czerwony, tym bledszy, im później
    mov  [pose + ITEM.color], edx
.healthy:

    lea  rax, [promo_time]              ; złoty blask po awansie
    mov  ecx, [rax + rbx * 4]
    test ecx, ecx
    jz   .no_glow
    mov  edx, PROMO_MS
    call progress
    CMPF xmm0, 0.0
    jb   .no_glow
    LDF  xmm1, 1.0
    subss xmm1, xmm0
    MAXF xmm1, 0.0
    movss [pose + ITEM.glow], xmm1
.no_glow:

    lea  rdx, [class_shape]
    lea  eax, [rdi + rdi * 2]
    lea  rdx, [rdx + rax * 4 - 12]
    mov  eax, [rdx + 4]
    mov  [pose + POSE.ox], eax
    mov  eax, [rdx + 8]
    mov  [pose + POSE.oz], eax
    movss xmm0, [rdx]
    call scale_pose
    call contact_shadow
    call add_item

    ; światełka: świeca Górnika i mikstura Alchemika, punkty w układzie modelu
    mov  ecx, 0FFA04078h
    cmp  edi, MINER
    jne  .no_candle
    xorps xmm0, xmm0
    LDF  xmm1, 1.40
    LDF  xmm2, 0.29
    jmp  .halo
.no_candle:
    cmp  edi, ALCHEMIST
    jne  .no_halo
    mov  ecx, 05CFF6070h
    LDF  xmm0, -0.41
    LDF  xmm1, 0.70
    LDF  xmm2, 0.19
.halo:
    mov  [rsp + 34h], ecx
    call item_point
    movss [rsp + 38h], xmm0
    movss [rsp + 3Ch], xmm1
    movss [rsp + 40h], xmm2
    imul edx, ebx, 173                  ; migocze
    mov  ecx, 640
    call clock_wave
    MULF xmm0, 0.03
    ADDF xmm0, 0.34
    movaps xmm3, xmm0
    movaps xmm4, xmm0
    movss xmm0, [rsp + 38h]
    movss xmm1, [rsp + 3Ch]
    movss xmm2, [rsp + 40h]
    mov  ecx, T_glow
    mov  edx, [rsp + 34h]
    mov  r8d, 1
    call billboard
.no_halo:

    movss xmm0, [pose + ITEM.glow]      ; złoty rozbłysk za świeżym Berserkerem
    CMPF xmm0, 0.0
    jbe  .no_burst
    mov  ecx, 0FFD060FFh
    call fade_color
    mov  edx, eax
    LDF  xmm3, 1.9
    subss xmm3, [pose + ITEM.glow]
    movaps xmm4, xmm3
    movss xmm0, [pose + POSE.x]
    movss xmm1, [pose + POSE.y]
    ADDF xmm1, 0.8
    movss xmm2, [pose + POSE.z]
    mov  ecx, T_burst
    mov  r8d, 1
    call billboard
.no_burst:

    movss xmm0, [rsp + 30h]
    CMPF xmm0, 0.0
    jbe  .no_ice
    mov  ecx, ebx
    call scene_ice
.no_ice:
    mov  ecx, ebx
    call scene_pips
ENDPROC

; ----------------------------------------------------------------------------
; contact_shadow()      miękka plama pod figurą z pose, tym bledsza, im wyżej skacze
; ----------------------------------------------------------------------------
PROC contact_shadow, 28h
    LDF  xmm0, 1.0
    movss xmm1, [pose + POSE.y]
    MULF xmm1, 1.6
    subss xmm0, xmm1
    mov  ecx, C_CONTACT
    call fade_color
    mov  edx, eax
    mov  ecx, T_glow
    xor  r8d, r8d
    movss xmm0, [pose + POSE.x]
    LDF  xmm1, 0.044
    movss xmm2, [pose + POSE.z]
    LDF  xmm3, 0.62
    call ground_quad
ENDPROC

; ----------------------------------------------------------------------------
; scene_pips(ecx = pole)        guziki obok figury: ile tur do skilla
; ----------------------------------------------------------------------------
PROC scene_pips, 30h, rbx
    lea  rax, [cooldown]
    movzx ebx, byte [rax + rcx]
    mov  eax, 3
    cmp  ebx, eax
    cmova ebx, eax
.pip:
    dec  ebx
    js   .ret
    cvtsi2ss xmm1, ebx
    MULF xmm1, 0.21
    ADDF xmm1, 0.18
    movss xmm0, [cam_right]             ; zawsze po prawej ręce patrzącego
    MULF xmm0, 0.43
    addss xmm0, [pose + POSE.x]
    movss xmm2, [cam_right + 8]
    MULF xmm2, 0.43
    addss xmm2, [pose + POSE.z]
    LDF  xmm3, 0.10
    movaps xmm4, xmm3
    mov  ecx, T_pip
    mov  edx, WHITE
    xor  r8d, r8d
    call billboard
    jmp  .pip
ENDPROC

; ----------------------------------------------------------------------------
; scene_ice(ecx = pole, xmm0 = 0..1)    kryształy lodu wokół ogłuszonego krasnala
; ----------------------------------------------------------------------------
section .rdata
align 4, db 0
ice_shapes:                             ; x, z, wysokość, przechył x, z
    dd -0.30, 0.20, 0.78, -0.30, 0.18
    dd 0.31, 0.14, 0.66, 0.34, 0.10
    dd 0.02, 0.36, 0.50, 0.02, 0.36
    dd -0.16, -0.31, 0.72, -0.12, -0.28
    dd 0.21, -0.27, 0.90, 0.20, -0.24
    dd -0.36, -0.06, 0.46, -0.42, -0.04
    dd 0.17, 0.32, 0.38, 0.30, 0.40
ICE_SHAPES      equ ($ - ice_shapes) / 20
section .text

PROC scene_ice, 30h, rbx, rsi, rdi
    movss [rsp + 20h], xmm0
    mov  ebx, ecx
    lea  rsi, [ice_shapes]
    mov  edi, ICE_SHAPES
.crystal:
    movss xmm0, [pose + POSE.x]         ; figura stoi, więc jej pose zna środek pola
    movss [rsp + 24h], xmm0
    movss xmm0, [pose + POSE.z]
    movss [rsp + 28h], xmm0
    mov  ecx, M_CRYSTAL
    call reset_pose
    mov  dword [pose + ITEM.texture], T_white
    mov  dword [pose + ITEM.color], 0A8E2FFB4h
    movss xmm0, [rsp + 24h]
    addss xmm0, [rsi]
    movss [pose + POSE.x], xmm0
    movss xmm0, [rsp + 28h]
    addss xmm0, [rsi + 4]
    movss [pose + POSE.z], xmm0
    movss xmm1, [rsi + 8]
    mulss xmm1, [rsp + 20h]
    movss [pose + POSE.sy], xmm1
    MULF xmm1, 0.42
    movss [pose + POSE.sx], xmm1
    movss [pose + POSE.sz], xmm1
    mov  rax, [rsi + 12]
    mov  [pose + POSE.lean_x], rax
    cvtsi2ss xmm0, edi
    movss [pose + POSE.yaw], xmm0
    call add_item
    mov  eax, [rsp + 24h]               ; oddaje środek pola następnym
    mov  [pose + POSE.x], eax
    mov  eax, [rsp + 28h]
    mov  [pose + POSE.z], eax
    add  rsi, 20
    dec  edi
    jnz  .crystal
ENDPROC

; ----------------------------------------------------------------------------
; scene_effect(ecx = pole, edx = tile_fx)       ogień, płot albo grzyb
; ----------------------------------------------------------------------------
PROC scene_effect, 38h, rbx, rsi
    mov  ebx, ecx
    mov  esi, edx
    lea  rax, [fx_since]
    mov  ecx, [rax + rbx * 4]
    mov  edx, 220
    call progress                       ; 1 = pojawił się do końca
    CMPF xmm0, 0.0
    jb   .ret
    MINF xmm0, 1.0
    movss [rsp + 20h], xmm0
    cmp  esi, FX_FIRE
    je   .fire

    lea  ecx, [rsi + M_barricade - FX_BARRICADE]
    call reset_pose
    mov  dword [pose + ITEM.shadow], 1
    mov  ecx, ebx
    call cell_center
    movss [pose + POSE.x], xmm0
    movss [pose + POSE.z], xmm1
    movss xmm0, [rsp + 20h]
    cmp  esi, FX_MUSHROOM
    je   .mushroom
    LDF  xmm1, 1.0                      ; płot spada
    subss xmm1, xmm0
    MULF xmm1, 3.0
    movss [pose + POSE.y], xmm1
    LDF  xmm0, 0.94
    call scale_pose
    call add_item
    jmp  .ret
.mushroom:                              ; grzyb wyskakuje z ziemi i lekko pulsuje
    imul edx, ebx, 501
    mov  ecx, 1900
    call clock_wave
    MULF xmm0, 0.045
    ADDF xmm0, 1.0
    mulss xmm0, [rsp + 20h]
    movss [pose + POSE.sy], xmm0
    movss xmm0, [rsp + 20h]
    movss [pose + POSE.sx], xmm0
    movss [pose + POSE.sz], xmm0
    call add_item
    mov  ecx, 0FF806050h
    movss xmm0, [rsp + 20h]
    call fade_color
    mov  edx, eax
    movss xmm0, [pose + POSE.x]
    LDF  xmm1, 0.45
    movss xmm2, [pose + POSE.z]
    LDF  xmm3, 0.75
    LDF  xmm4, 0.60
    mov  ecx, T_glow
    mov  r8d, 1
    call billboard
    jmp  .ret
.fire:
    mov  ecx, ebx
    movss xmm0, [rsp + 20h]
    call scene_fire
ENDPROC

; ----------------------------------------------------------------------------
; scene_fire(ecx = pole, xmm0 = 0..1)
; Języki ognia, dym, żar i pierścień w kolorze gracza. Wszystko poza iskrami
; wynika z zegara, więc ogień nie potrzebuje własnego stanu.
; ----------------------------------------------------------------------------
PROC scene_fire, 50h, rbx, rsi, rdi
    mov  ebx, ecx
    movss [rsp + 38h], xmm0
    call cell_center
    movss [rsp + 30h], xmm0
    movss [rsp + 34h], xmm1

    movss xmm0, [rsp + 30h]             ; osmalone pole
    LDF  xmm1, 0.045
    movss xmm2, [rsp + 34h]
    LDF  xmm3, 0.72
    mov  ecx, T_glow
    mov  edx, C_SCORCH
    xor  r8d, r8d
    call ground_quad
    lea  rax, [fx_owner]
    mov  r8d, C_FIRE_RED
    mov  edx, C_FIRE_BLUE
    cmp  byte [rax + rbx], RED
    cmovne r8d, edx
    mov  ecx, ebx
    mov  edx, T_fire_ring
    LDF  xmm3, 0.50
    call mark

    mov  eax, [light_count]             ; oświetla sąsiadów, najwyżej 4 ogniska naraz
    cmp  eax, 4
    jae  .no_light
    inc  dword [light_count]
    shl  eax, 4
    lea  rsi, [asm_fires]
    add  rsi, rax
    imul edx, ebx, 77
    mov  ecx, 310
    call clock_wave
    MULF xmm0, 0.13
    ADDF xmm0, 1.0
    mulss xmm0, [rsp + 38h]
    movss [rsi + 12], xmm0
    mov  eax, [rsp + 30h]
    mov  [rsi], eax
    SETF [rsi + 4], 0.55
    mov  eax, [rsp + 34h]
    mov  [rsi + 8], eax
.no_light:

    xor  edi, edi
.flame:
    imul eax, edi, FLAME_MS / FLAMES
    imul edx, ebx, 137
    add  eax, edx
    add  eax, [clock_ms]
    xor  edx, edx
    mov  ecx, FLAME_MS
    div  ecx
    cvtsi2ss xmm0, edx
    DIVF xmm0, 720.0                    ; FLAME_MS
    movss [rsp + 3Ch], xmm0             ; wiek 0..1

    LDF  xmm1, 1.0                      ; od żółtego przy ziemi do czerwonego u góry
    subss xmm1, xmm0
    movaps xmm2, xmm1
    MULF xmm2, 175.0
    ADDF xmm2, 55.0
    cvtss2si eax, xmm2                  ; zielony
    mulss xmm1, xmm1
    MULF xmm1, 110.0
    cvtss2si edx, xmm1                  ; niebieski
    shl  eax, 16
    shl  edx, 8
    or   eax, edx
    or   eax, 0FF0000F0h
    mov  ecx, eax
    LDF  xmm0, 1.0                      ; narasta szybko, gaśnie dopiero u góry
    subss xmm0, [rsp + 3Ch]
    MULF xmm0, 2.2
    movss xmm1, [rsp + 3Ch]
    MULF xmm1, 6.0
    minss xmm0, xmm1
    mulss xmm0, [rsp + 38h]
    call fade_color
    mov  esi, eax

    imul eax, edi, 5                    ; języki rozstawione po okręgu
    cvtsi2ss xmm0, eax
    call sincos
    LDF  xmm5, 1.05
    subss xmm5, [rsp + 3Ch]
    MULF xmm5, 0.19
    mulss xmm0, xmm5
    mulss xmm1, xmm5
    addss xmm0, [rsp + 30h]
    addss xmm1, [rsp + 34h]
    movaps xmm2, xmm1
    movss xmm1, [rsp + 3Ch]
    MULF xmm1, 0.95
    ADDF xmm1, 0.22
    movaps xmm3, xmm5                   ; u góry coraz węższe
    MULF xmm3, 1.45
    ADDF xmm3, 0.05
    movaps xmm4, xmm3
    MULF xmm4, 1.6
    mov  ecx, T_flame
    mov  edx, esi
    xor  r8d, r8d                       ; zasłania tło, bo na jasnej brzozie dodane światło ginie
    call billboard
    inc  edi
    cmp  edi, FLAMES
    jb   .flame

    movss xmm0, [rsp + 30h]             ; poświata
    LDF  xmm1, 0.4
    movss xmm2, [rsp + 34h]
    LDF  xmm3, 1.0
    LDF  xmm4, 1.0
    mov  ecx, T_glow
    mov  edx, 0FF702858h
    mov  r8d, 1
    call billboard

    xor  edi, edi
.puff:
    imul eax, edi, SMOKE_MS / SMOKE_PUFFS
    imul ecx, ebx, 137
    add  eax, ecx
    add  eax, [clock_ms]
    xor  edx, edx
    mov  ecx, SMOKE_MS
    div  ecx
    cvtsi2ss xmm0, edx
    DIVF xmm0, 2600.0                   ; SMOKE_MS
    movss [rsp + 3Ch], xmm0             ; wiek kłębu
    MULF xmm0, 6.0
    cvtsi2ss xmm1, edi
    addss xmm0, xmm1
    call sincos                         ; wije się na boki
    MULF xmm0, 0.13
    movss xmm2, [rsp + 34h]
    addss xmm0, [rsp + 30h]
    movss [rsp + 40h], xmm0
    LDF  xmm0, 1.0
    subss xmm0, [rsp + 3Ch]
    MULF xmm0, 0.95
    movss xmm1, [rsp + 3Ch]
    MULF xmm1, 4.0
    minss xmm0, xmm1
    mulss xmm0, [rsp + 38h]
    mov  ecx, 0544C48FFh
    call fade_color
    mov  edx, eax
    movss xmm0, [rsp + 40h]
    movss xmm1, [rsp + 3Ch]
    movaps xmm3, xmm1
    MULF xmm1, 1.7
    ADDF xmm1, 0.85
    MULF xmm3, 0.36
    ADDF xmm3, 0.17
    movaps xmm4, xmm3
    mov  ecx, T_smoke
    xor  r8d, r8d
    call billboard
    inc  edi
    cmp  edi, SMOKE_PUFFS
    jb   .puff

    call random01                       ; co jakiś czas wylatuje iskra
    MULF xmm0, 0.12
    comiss xmm0, [game_dt]
    ja   .ret
    mov  ecx, P_EMBER
    mov  edx, ebx
    mov  r8d, 1
    call burst
ENDPROC

; ----------------------------------------------------------------------------
; scene_skill_targets(ecx = zaznaczone pole)
; Cele prawego przycisku: widmowy płot, unosząca się butelka albo róg nad królem.
; ----------------------------------------------------------------------------
PROC scene_skill_targets, 38h, rbx, rsi, rdi, r12
    cmp  ecx, 64
    jae  .ret
    cmp  dword [rules_open], 0
    jne  .ret
    lea  rsi, [board]
    movzx edi, byte [rsi + rcx]
    and  edi, CLASS_MASK
    lea  rsi, [skill_moves]
    xor  ebx, ebx
.cell:
    cmp  byte [rsi + rbx], 0
    je   .next
    imul edx, ebx, 90
    mov  ecx, 1600
    call clock_wave
    MULF xmm0, 0.05
    movss [rsp + 20h], xmm0             ; unoszenie
    cmp  edi, KING
    je   .king

    mov  ecx, M_potion_bomb
    mov  eax, M_barricade
    cmp  edi, MINER
    cmove ecx, eax
    call reset_pose
    mov  ecx, ebx
    call cell_center
    cmp  edi, MINER
    je   .fence
    LDF  xmm5, 0.85
    lea  rax, [valid_moves]
    cmp  byte [rax + rbx], 0
    je   .bottle_place
    ADDF xmm0, 0.28                     ; w rogu pola, żeby nie zasłaniać runy
    ADDF xmm1, 0.28
    LDF  xmm5, 0.60
.bottle_place:
    movss [rsp + 24h], xmm5
    movss [pose + POSE.x], xmm0
    movss [pose + POSE.z], xmm1
    movss xmm0, [rsp + 20h]
    ADDF xmm0, 0.10
    movss [pose + POSE.y], xmm0
    imul edx, ebx, 210                  ; powoli się obraca
    add  edx, [clock_ms]
    and  edx, 4095
    cvtsi2ss xmm0, edx
    MULF xmm0, 0.00153398
    movss [pose + POSE.yaw], xmm0
    movss xmm0, [rsp + 24h]
    call scale_pose
    call add_item
    movss xmm0, [pose + POSE.x]
    movss xmm1, [pose + POSE.y]
    ADDF xmm1, 0.22
    movss xmm2, [pose + POSE.z]
    movss xmm3, [rsp + 24h]
    MULF xmm3, 0.75
    movaps xmm4, xmm3
    mov  ecx, T_glow
    mov  edx, 060FF7090h
    mov  r8d, 1
    call billboard
    jmp  .next
.fence:
    movss [pose + POSE.x], xmm0
    movss [pose + POSE.z], xmm1
    movss xmm0, [rsp + 20h]
    ADDF xmm0, 0.08
    movss [pose + POSE.y], xmm0
    mov  dword [pose + ITEM.color], 0C8F4FF82h
    SETF [pose + ITEM.glow], 0.25
    LDF  xmm0, 0.86
    call scale_pose
    call add_item
    jmp  .next
.king:
    mov  ecx, ebx
    mov  edx, T_rune_skill
    mov  r8d, WHITE
    LDF  xmm3, 0.50
    call mark
    mov  ecx, ebx
    call cell_center
    movaps xmm2, xmm1
    movss xmm1, [rsp + 20h]
    ADDF xmm1, 2.05
    LDF  xmm3, 0.30
    movaps xmm4, xmm3
    mov  ecx, T_horn
    mov  edx, WHITE
    xor  r8d, r8d
    call billboard
.next:
    inc  ebx
    cmp  ebx, 64
    jb   .cell
ENDPROC

; ----------------------------------------------------------------------------
; scene_ghosts()        zbite figury przed ciosem i w locie, zjedzone grzyby, płoty
; ----------------------------------------------------------------------------
PROC scene_ghosts, 30h, rbx, rsi, rdi
    lea  rbx, [ghosts]
    mov  edi, GHOSTS
.ghost:
    mov  ecx, [rbx + GHOST.model]
    test ecx, ecx
    jz   .next
    dec  ecx
    call reset_pose
    mov  dword [pose + ITEM.shadow], 1
    mov  eax, [rbx + GHOST.yaw]
    mov  [pose + POSE.yaw], eax
    movss xmm0, [rbx + GHOST.scale]
    call scale_pose
    mov  ecx, [rbx + GHOST.cell]
    call cell_center
    movss [pose + POSE.x], xmm0
    movss [pose + POSE.z], xmm1
    mov  ecx, [rbx + GHOST.time]
    mov  edx, FLY_MS
    call progress
    CMPF xmm0, 0.0
    jb   .stands
    cmp  dword [rbx + GHOST.flies], 0
    je   .remove
    CMPF xmm0, 1.0
    jae  .remove

    movss [rsp + 20h], xmm0             ; lot: parabola i salta wokół osi w poprzek
    movaps xmm1, xmm0
    MULF xmm1, 3.6
    movaps xmm2, xmm1
    mulss xmm1, [rbx + GHOST.dir_x]
    addss xmm1, [pose + POSE.x]
    movss [pose + POSE.x], xmm1
    mulss xmm2, [rbx + GHOST.dir_z]
    addss xmm2, [pose + POSE.z]
    movss [pose + POSE.z], xmm2
    LDF  xmm1, 1.0
    subss xmm1, xmm0
    movaps xmm2, xmm1
    mulss xmm1, xmm0
    MULF xmm1, 9.5
    movss [pose + POSE.y], xmm1
    MULF xmm2, 3.0                      ; w ostatniej jednej trzeciej maleje
    MINF xmm2, 1.0
    movaps xmm0, xmm2
    call scale_pose
    SETF [pose + ITEM.bend_x], 0.35
    call add_item
    mov  rsi, rax
    mov  rcx, [pose + POSE.x]
    mov  [pivot], rcx
    movss xmm0, [pose + POSE.sy]
    MULF xmm0, 0.75
    addss xmm0, [pose + POSE.y]
    movss [pivot + 4], xmm0
    mov  ecx, [pose + POSE.z]
    mov  [pivot + 8], ecx
    mov  ecx, [rbx + GHOST.dir_z]
    mov  [axis_x], ecx
    xorps xmm0, xmm0
    subss xmm0, [rbx + GHOST.dir_x]
    movss [axis_z], xmm0
    movss xmm0, [rsp + 20h]
    MULF xmm0, 13.0
    mov  rax, rsi
    call tumble_item
    jmp  .next
.stands:
    call add_item
    jmp  .next
.remove:
    mov  dword [rbx + GHOST.model], 0
.next:
    add  rbx, GHOST_size
    dec  edi
    jnz  .ghost
ENDPROC

; ----------------------------------------------------------------------------
; scene_shots()         butelka Alchemika leci łukiem, koziołkuje i świeci na zielono
; ----------------------------------------------------------------------------
PROC scene_shots, 30h, rbx, rsi, rdi
    lea  rbx, [shots]
    mov  edi, SHOTS
.shot:
    mov  ecx, [rbx + SHOT.start]
    test ecx, ecx
    jz   .next
    mov  edx, [rbx + SHOT.length]
    call progress
    CMPF xmm0, 0.0
    jb   .next
    CMPF xmm0, 1.0
    jb   .flying
    mov  dword [rbx + SHOT.start], 0
    jmp  .next
.flying:
    movss [rsp + 20h], xmm0
    mov  ecx, M_potion_bomb
    call reset_pose
    mov  dword [pose + ITEM.shadow], 1
    mov  ecx, [rbx + SHOT.from]
    mov  edx, [rbx + SHOT.to]
    call set_jump_cells
    movss xmm5, [rsp + 20h]
%macro ALONG 3                          ; punkt między dwoma polami
    movss xmm0, [%2]
    subss xmm0, [%1]
    mulss xmm0, xmm5
    addss xmm0, [%1]
    movss [pose + %3], xmm0
%endmacro
    ALONG JUMP_X0, JUMP_X1, POSE.x
    ALONG JUMP_Z0, JUMP_Z1, POSE.z
    LDF  xmm0, 1.0
    subss xmm0, xmm5
    movaps xmm1, xmm0                   ; od ręki (1,1) do ziemi, łukiem przez 2,6
    mulss xmm0, xmm5
    MULF xmm0, 6.5
    MULF xmm1, 1.1
    addss xmm0, xmm1
    movss [pose + POSE.y], xmm0
    LDF  xmm0, 1.15
    call scale_pose
    call add_item
    mov  rsi, rax
    mov  rcx, [pose + POSE.x]
    mov  [pivot], rcx
    movss xmm0, [pose + POSE.y]
    ADDF xmm0, 0.3
    movss [pivot + 4], xmm0
    mov  ecx, [pose + POSE.z]
    mov  [pivot + 8], ecx
    SETF [axis_x], 0.8
    SETF [axis_z], 0.6
    movss xmm0, [rsp + 20h]
    MULF xmm0, 11.0
    mov  rax, rsi
    call tumble_item
    movss xmm0, [pivot]
    movss xmm1, [pivot + 4]
    movss xmm2, [pivot + 8]
    LDF  xmm3, 0.75
    movaps xmm4, xmm3
    mov  ecx, T_glow
    mov  edx, 060FF70D0h
    mov  r8d, 1
    call billboard
.next:
    add  rbx, SHOT_size
    dec  edi
    jnz  .shot
ENDPROC

; ----------------------------------------------------------------------------
; scene_waves()         rozchodzące się pierścienie na planszy
; ----------------------------------------------------------------------------
PROC scene_waves, 38h, rbx, rsi
    lea  rbx, [waves]
    mov  esi, WAVES
.wave:
    mov  ecx, [rbx + WAVE.start]
    test ecx, ecx
    jz   .next
    mov  edx, WAVE_MS
    call progress
    CMPF xmm0, 1.0
    jb   .running
    mov  dword [rbx + WAVE.start], 0
    jmp  .next
.running:
    movss [rsp + 20h], xmm0
    LDF  xmm1, 1.0
    subss xmm1, xmm0
    movaps xmm0, xmm1
    mov  ecx, [rbx + WAVE.color]
    call fade_color
    mov  [rsp + 24h], eax
    mov  ecx, [rbx + WAVE.cell]
    call cell_center
    movaps xmm2, xmm1
    LDF  xmm1, 0.09
    movss xmm3, [rsp + 20h]
    ADDF xmm3, 0.12
    mulss xmm3, [rbx + WAVE.size]
    MULF xmm3, 1.3                      ; pierścień zajmuje ok. 3/4 tekstury
    mov  ecx, T_wave
    mov  edx, [rsp + 24h]
    mov  r8d, 1
    call ground_quad
.next:
    add  rbx, WAVE_size
    dec  esi
    jnz  .wave
ENDPROC

; ====================================================================== HUD
; Pozycje i rozmiary są w 1/16 piksela układu 1280x800. Wpis listy to 8 liczb int:
; tekstura, x, y, szerokość, wysokość, górny i dolny brzeg wycinka tekstury
; (w 1/1024 jej wysokości), kolor 0xRRGGBBAA.

; ----------------------------------------------------------------------------
; emit(ecx = tekstura, edx = x, r8d = y, r9d = szerokość, [5] = wysokość,
;      [6] = kolor)     dopisuje sprite, w rax zwraca wskaźnik do wpisu
; ----------------------------------------------------------------------------
align 16
emit:
    mov  eax, [sprite_count]
    lea  r10, [spill]
    cmp  eax, SPRITE_MAX
    jae  .store
    inc  dword [sprite_count]
    shl  eax, 5
    lea  r10, [asm_sprites]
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
; scene_panel(ecx = gracz, edx = zaznaczone pole)
; Portret, nazwa, HP i skill zaznaczonej figury gracza; bez zaznaczenia króla.
; ----------------------------------------------------------------------------
PROC scene_panel, 38h, rbx, rbp, rsi, rdi, r12, r13
    mov  ebx, ecx                       ; gracz
    mov  r12d, edx                      ; pole pokazywanej figury albo -1
    mov  esi, PX(PANEL_X_RED)           ; w szerokim oknie panele są przy brzegach
    sub  esi, [ui_margin]
    mov  eax, PX(PANEL_X_BLUE)
    add  eax, [ui_margin]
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
    lea  rax, [shown_hp]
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
; scene_buttons()       tryb gry pod planszą i znak zapytania w rogu ekranu
; ----------------------------------------------------------------------------
PROC scene_buttons, 38h
    mov  ecx, T_button
    DRAW PX(MODE_X), PX(MODE_Y), PX(BUTTON_W), PX(BUTTON_H), WHITE
    mov  ecx, [cpu_mode]
    add  ecx, T_mode_two
    DRAW PX(MODE_X + 20), PX(MODE_Y + 7), PX(LABEL_W), PX(LABEL_H), WHITE
    mov  r10d, [ui_margin]
    mov  ecx, T_help
    DRAW r10 + PX(HELP_X), PX(HELP_Y), PX(HELP_SIZE), PX(HELP_SIZE), WHITE
ENDPROC

; ----------------------------------------------------------------------------
; dim_screen()          przyciemnia całe okno, także poza układem 1280x800
; ----------------------------------------------------------------------------
PROC dim_screen, 38h
    mov  ecx, T_white
    DRAW PX(-SCREEN_W), PX(-SCREEN_H), PX(SCREEN_W * 3), PX(SCREEN_H * 3), C_DIM_SCREEN
ENDPROC

; ----------------------------------------------------------------------------
; scene_victory()       ekran końca gry z przyciskiem "Zagraj ponownie"
; ----------------------------------------------------------------------------
PROC scene_victory, 38h
    cmp  dword [victory_shown], 0
    je   .ret
    call dim_screen
    mov  ecx, [winner]
    add  ecx, T_win_red
    DRAW PX(BANNER_X), PX(BANNER_Y), PX(BANNER_W), PX(BANNER_H), WHITE
    mov  ecx, T_button
    DRAW PX(AGAIN_X), PX(AGAIN_Y), PX(BUTTON_W), PX(BUTTON_H), WHITE
    mov  ecx, T_again
    DRAW PX(AGAIN_X + 20), PX(AGAIN_Y + 7), PX(LABEL_W), PX(LABEL_H), WHITE
ENDPROC

; ============================================================= tablica zasad
; Stan tablicy to rules_open i rules_tab. Otwiera ją nowa partia i znak zapytania.

; ----------------------------------------------------------------------------
; scene_rules()         tablica, trzy zakładki, kartka i przyciski trybu
; ----------------------------------------------------------------------------
PROC scene_rules, 38h, rbx, rsi
    cmp  dword [rules_open], 0
    je   .ret
    call dim_screen
    mov  ecx, T_rules_board
    DRAW PX(RULES_X), PX(RULES_Y), PX(RULES_W), PX(RULES_H), WHITE

    xor  ebx, ebx
.tab:
    imul esi, ebx, PX(TAB_STEP)
    add  esi, PX(TAB_X)
    mov  ecx, T_tab_off
    mov  eax, T_tab_on
    cmp  ebx, [rules_tab]
    cmove ecx, eax
    DRAW rsi, PX(TAB_Y), PX(TAB_W), PX(TAB_H), WHITE
    lea  ecx, [rbx + T_tab_1]
    DRAW rsi + PX((TAB_W - LABEL_W) / 2), PX(TAB_Y + 14), PX(LABEL_W), PX(LABEL_H), WHITE
    inc  ebx
    cmp  ebx, 3
    jb   .tab

    mov  ecx, [rules_tab]
    add  ecx, T_page_1
    DRAW PX(PAGE_X), PX(PAGE_Y), PX(PAGE_W), PX(PAGE_H), WHITE

    xor  ebx, ebx                       ; tryb gry: wybrany przycisk jest złoty
.mode:
    imul esi, ebx, PX(PICK_CPU_X - PICK_TWO_X)
    add  esi, PX(PICK_TWO_X)
    mov  ecx, T_button
    mov  eax, T_button_on
    cmp  ebx, [cpu_mode]
    cmove ecx, eax
    DRAW rsi, PX(PICK_Y), PX(BUTTON_W), PX(BUTTON_H), WHITE
    lea  ecx, [rbx + T_pick_two]
    DRAW rsi + PX(20), PX(PICK_Y + 7), PX(LABEL_W), PX(LABEL_H), WHITE
    inc  ebx
    cmp  ebx, 2
    jb   .mode

    mov  ecx, 1300                      ; "Graj!" lekko pulsuje
    xor  edx, edx
    call clock_wave
    MULF xmm0, 40.0
    cvtss2si ebx, xmm0
    lea  esi, [rbx + PX(BUTTON_W) + 40]
    mov  ecx, T_button_on
    neg  ebx
    sar  ebx, 1
    DRAW rbx + PX(PLAY_X) - 20, PX(PICK_Y), esi, PX(BUTTON_H), WHITE
    mov  ecx, T_play
    DRAW PX(PLAY_X + 20), PX(PICK_Y + 7), PX(LABEL_W), PX(LABEL_H), WHITE
ENDPROC

; ----------------------------------------------------------------------------
; void asm_on_button(int kod)   przyciski HIT_HELP..HIT_PLAY
; ----------------------------------------------------------------------------
PROC asm_on_button, 28h, rbx, rsi
    mov  ebx, ecx
    mov  ecx, SND_CLICK
    call play_sound
    cmp  ebx, HIT_HELP
    je   .help
    cmp  ebx, HIT_PLAY
    je   .play
    cmp  ebx, HIT_PICK_TWO
    jae  .mode
    sub  ebx, HIT_TAB
    mov  [rules_tab], ebx
    jmp  .ret
.help:
    mov  dword [rules_open], 1
    jmp  .ret
.mode:
    sub  ebx, HIT_PICK_TWO
    cmp  ebx, [cpu_mode]
    je   .ret
    call asm_toggle_mode
    jmp  .ret
.play:
    call close_rules
ENDPROC

; ----------------------------------------------------------------------------
; int asm_on_escape(void)       zamyka tablicę zasad; 0 = nie było czego zamykać
; ----------------------------------------------------------------------------
PROC asm_on_escape, 28h
    mov  eax, [rules_open]
    test eax, eax
    jz   .ret
    call close_rules
    mov  eax, 1
ENDPROC

; ----------------------------------------------------------------------------
; close_rules()         na początku partii wpuszcza figury: spadają falą od środka
; ----------------------------------------------------------------------------
PROC close_rules, 20h, rbx, rsi, rdi
    xor  eax, eax
    mov  [rules_open], eax
    cmp  [intro_pending], eax
    je   .ret
    mov  [intro_pending], eax
    mov  ecx, SND_HORN
    call play_sound
    lea  rsi, [board]
    xor  ebx, ebx
.cell:
    cmp  byte [rsi + rbx + FX], FX_MUSHROOM
    jne  .no_mushroom
    lea  rax, [fx_since]
    mov  ecx, [clock_ms]
    add  ecx, 1150
    mov  [rax + rbx * 4], ecx
    mov  edx, CUE_SPROUT
    mov  r8d, ebx
    call add_cue
.no_mushroom:
    cmp  byte [rsi + rbx], 0
    je   .next
    mov  ecx, ebx
    call anim_at
    mov  dword [rax + ANIM.kind], ANIM_DROP
    mov  ecx, ebx                       ; opóźnienie: 2 * |kolumna - 3,5| i numer rzędu
    and  ecx, 7
    lea  ecx, [rcx + rcx - 7]
    mov  edx, ecx
    neg  edx
    cmovns ecx, edx
    imul ecx, ecx, 45
    mov  edx, ebx
    shr  edx, 3
    and  edx, 1
    imul edx, edx, 130
    lea  edi, [rcx + rdx + 60]
    add  edi, [clock_ms]
    mov  [rax + ANIM.start], edi
    mov  dword [rax + ANIM.length], DROP_MS
    lea  ecx, [rdi + DROP_MS]
    call stay_busy
    test ebx, 1
    jz   .next
    lea  ecx, [rdi + DROP_MS]
    mov  edx, CUE_LAND
    mov  r8d, ebx
    call add_cue
.next:
    inc  ebx
    cmp  ebx, 64
    jb   .cell
ENDPROC

; ----------------------------------------------------------------------------
; int asm_hit_test(int x, int y)        piksele okna
; Kod przycisku, HIT_BLOCKED nad panelem i tablicą albo HIT_NOTHING, gdy pod
; myszą nie ma HUD-u i o polu decyduje promień.
; ----------------------------------------------------------------------------
section .rdata
align 4, db 0
; Przyciski: x, y, szerokość, wysokość, kod
buttons_rules:
    dd TAB_X,                TAB_Y, TAB_W, TAB_H, HIT_TAB
    dd TAB_X + TAB_STEP,     TAB_Y, TAB_W, TAB_H, HIT_TAB + 1
    dd TAB_X + 2 * TAB_STEP, TAB_Y, TAB_W, TAB_H, HIT_TAB + 2
    dd PICK_TWO_X, PICK_Y, BUTTON_W, BUTTON_H, HIT_PICK_TWO
    dd PICK_CPU_X, PICK_Y, BUTTON_W, BUTTON_H, HIT_PICK_CPU
    dd PLAY_X,     PICK_Y, BUTTON_W, BUTTON_H, HIT_PLAY
    dd -100000, -100000, 200000, 200000, HIT_BLOCKED
buttons_victory:
    dd AGAIN_X, AGAIN_Y, BUTTON_W, BUTTON_H, HIT_AGAIN
buttons_game:
    dd MODE_X, MODE_Y, BUTTON_W, BUTTON_H, HIT_MODE
    dd 0, 0, 0, 0, HIT_NOTHING          ; koniec listy
section .text

align 16
asm_hit_test:
    cvtsi2ss xmm0, ecx                  ; piksele okna na układ HUD-u
    subss xmm0, [asm_view]
    divss xmm0, [asm_view + 20]
    cvttss2si ecx, xmm0
    cvtsi2ss xmm0, edx
    subss xmm0, [asm_view + 4]
    divss xmm0, [asm_view + 20]
    cvttss2si edx, xmm0

    lea  r8, [buttons_rules]
    cmp  dword [rules_open], 0
    jne  .button
    mov  r10d, [ui_margin]              ; panele i znak zapytania trzymają się brzegów
    sar  r10d, 4
    mov  r9d, ecx
    sub  r9d, r10d
    lea  eax, [r9 - HELP_X]
    cmp  eax, HELP_SIZE
    jae  .not_help
    lea  eax, [rdx - HELP_Y]
    cmp  eax, HELP_SIZE
    mov  eax, HIT_HELP
    jb   .done
.not_help:
    lea  r8, [buttons_victory]
    cmp  dword [victory_shown], 0
    jne  .button
    lea  r8, [buttons_game]
    lea  eax, [rdx - PANEL_Y]
    cmp  eax, PANEL_H
    jae  .button
    lea  eax, [r9 - PANEL_X_BLUE]
    cmp  eax, PANEL_W
    jb   .blocked
    lea  eax, [rcx + r10 - PANEL_X_RED]
    cmp  eax, PANEL_W
    jb   .blocked
.button:
    mov  eax, [r8 + 16]
    cmp  dword [r8 + 8], 0
    je   .done
    mov  r9d, ecx
    sub  r9d, [r8]
    cmp  r9d, [r8 + 8]
    jae  .next
    mov  r9d, edx
    sub  r9d, [r8 + 4]
    cmp  r9d, [r8 + 12]
    jb   .done
.next:
    add  r8, 20
    jmp  .button
.blocked:
    mov  eax, HIT_BLOCKED
.done:
    ret
