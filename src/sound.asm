; ============================================================================
; Kreskówkowe dźwięki liczone od zera (dołączane przez engine.asm)
;
; Każdy dźwięk to kilka warstw z tabeli layers: przebieg o częstotliwości płynącej
; od f0 do f1, z wibrato i obwiednią. asm_make_sound miesza je do próbek 16-bit,
; z których shim.c robi Sound przez LoadSoundFromWave.
; ============================================================================

global asm_make_sound
global asm_next_sound

SOUND_RATE      equ 22050               ; tyle samo w shim.c
MIX_FRAMES      equ SOUND_RATE * 2      ; najdłuższy dźwięk
SOUND_QUEUE     equ 8                   ; tyle różnych dźwięków w jednej klatce

struc LAYER
    .sound      resd 1
    .start      resd 1                  ; ms
    .length     resd 1                  ; ms
    .wave       resd 1                  ; SINE...
    .f0         resd 1                  ; Hz
    .f1         resd 1
    .vibrato    resd 1                  ; Hz
    .depth      resd 1                  ; ułamek częstotliwości
    .volume     resd 1
endstruc

SINE            equ 0
TRIANGLE        equ 1
BRASS           equ 2                   ; trzy harmoniczne, gra równo do końca
NOISE           equ 3                   ; szum o zadanej "wysokości"

; ----------------------------------------------------------------------- tabela
; SOUND nazwa      zaczyna nowy dźwięk i definiuje jego numer SND_nazwa
; LAYER_ początek, długość, przebieg, f0, f1, wibrato, głębokość, głośność
%assign sound_count 0
%macro SOUND 1
    SND_%1 equ sound_count
    %assign sound_count sound_count + 1
%endmacro
%macro LAYER_ 8
    dd sound_count - 1, %1, %2, %3, %4, %5, %6, %7, %8
%endmacro

section .rdata
align 4, db 0
layers:
SOUND CLICK                             ; przycisk
    LAYER_ 0,   35,  SINE,     1300.0, 800.0,  0.0, 0.0,   0.35
    LAYER_ 0,   20,  NOISE,    4200.0, 2000.0, 0.0, 0.0,   0.20
SOUND PICK                              ; wybranie krasnala: "hop?"
    LAYER_ 0,   90,  TRIANGLE, 430.0,  860.0,  0.0, 0.0,   0.40
SOUND HOP                               ; sprężyna
    LAYER_ 0,   170, SINE,     230.0,  640.0,  0.0, 0.0,   0.45
    LAYER_ 0,   170, TRIANGLE, 460.0,  1280.0, 26.0, 0.08,  0.12
SOUND LAND                              ; miękkie buty na drewnie
    LAYER_ 0,   120, SINE,     170.0,  58.0,   0.0, 0.0,   0.75
    LAYER_ 0,   45,  NOISE,    1500.0, 400.0,  0.0, 0.0,   0.25
SOUND BONK                              ; patelnia w czoło i gwizd odlatującego krasnala
    LAYER_ 0,   190, SINE,     470.0,  150.0,  0.0, 0.0,   1.00
    LAYER_ 0,   260, TRIANGLE, 1180.0, 1120.0, 38.0, 0.03, 0.35
    LAYER_ 0,   70,  NOISE,    3800.0, 900.0,  0.0, 0.0,   0.60
    LAYER_ 130, 760, SINE,     1650.0, 360.0,  9.0, 0.05,  0.24
SOUND KING                              ; ten sam cios w koronę: dzwoni
    LAYER_ 0,   240, SINE,     330.0,  85.0,   0.0, 0.0,   1.00
    LAYER_ 0,   80,  NOISE,    3000.0, 700.0,  0.0, 0.0,   0.55
    LAYER_ 0,   900, SINE,     880.0,  874.0,  7.0, 0.006, 0.34
    LAYER_ 0,   700, SINE,     2093.0, 2080.0, 0.0, 0.0,   0.20
    LAYER_ 0,   420, SINE,     3322.0, 3300.0, 0.0, 0.0,   0.12
SOUND SMASH                             ; pękające deski
    LAYER_ 0,   190, SINE,     210.0,  65.0,   0.0, 0.0,   0.90
    LAYER_ 0,   90,  NOISE,    5200.0, 2400.0, 0.0, 0.0,   0.65
    LAYER_ 55,  80,  NOISE,    3400.0, 1300.0, 0.0, 0.0,   0.55
    LAYER_ 120, 110, NOISE,    2300.0, 700.0,  0.0, 0.0,   0.45
    LAYER_ 230, 70,  TRIANGLE, 620.0,  410.0,  0.0, 0.0,   0.25
    LAYER_ 330, 60,  TRIANGLE, 540.0,  380.0,  0.0, 0.0,   0.16
SOUND SHOCK                             ; tąpnięcie Berserkera
    LAYER_ 0,   700, SINE,     120.0,  30.0,   0.0, 0.0,   1.20
    LAYER_ 0,   520, NOISE,    850.0,  130.0,  0.0, 0.0,   0.60
    LAYER_ 0,   380, TRIANGLE, 240.0,  60.0,   18.0, 0.08, 0.40
SOUND ICE                               ; dzwoneczki lodu
    LAYER_ 0,   60,  NOISE,    7200.0, 4800.0, 0.0, 0.0,   0.25
    LAYER_ 0,   380, SINE,     2093.0, 2093.0, 0.0, 0.0,   0.22
    LAYER_ 45,  380, SINE,     2637.0, 2637.0, 0.0, 0.0,   0.20
    LAYER_ 90,  420, SINE,     3136.0, 3136.0, 0.0, 0.0,   0.18
    LAYER_ 140, 460, SINE,     4186.0, 4186.0, 0.0, 0.0,   0.14
SOUND PROMOTE                           ; fanfara awansu
    LAYER_ 0,   110, BRASS,    523.25, 523.25, 0.0, 0.0,   0.30
    LAYER_ 100, 110, BRASS,    659.25, 659.25, 0.0, 0.0,   0.30
    LAYER_ 200, 110, BRASS,    783.99, 783.99, 0.0, 0.0,   0.30
    LAYER_ 300, 620, BRASS,    1046.5, 1046.5, 6.0, 0.008, 0.32
    LAYER_ 300, 620, BRASS,    659.25, 659.25, 6.0, 0.008, 0.20
    LAYER_ 340, 700, SINE,     2093.0, 4186.0, 14.0, 0.10, 0.10
SOUND EAT                               ; chrup, chrup, gul i przypływ magii
    LAYER_ 0,   55,  NOISE,    1700.0, 800.0,  0.0, 0.0,   0.60
    LAYER_ 95,  55,  NOISE,    1500.0, 700.0,  0.0, 0.0,   0.55
    LAYER_ 200, 110, SINE,     260.0,  620.0,  0.0, 0.0,   0.50
    LAYER_ 320, 420, SINE,     520.0,  1560.0, 16.0, 0.06, 0.32
    LAYER_ 380, 420, SINE,     780.0,  2340.0, 16.0, 0.06, 0.16
SOUND SPROUT                            ; grzyb wyskakuje z ziemi
    LAYER_ 0,   110, SINE,     180.0,  980.0,  0.0, 0.0,   0.50
    LAYER_ 90,  50,  TRIANGLE, 1200.0, 900.0,  0.0, 0.0,   0.20
SOUND BUILD                             ; młotek
    LAYER_ 0,   75,  TRIANGLE, 380.0,  210.0,  0.0, 0.0,   0.75
    LAYER_ 0,   22,  NOISE,    4000.0, 1800.0, 0.0, 0.0,   0.45
    LAYER_ 120, 75,  TRIANGLE, 420.0,  230.0,  0.0, 0.0,   0.65
    LAYER_ 120, 22,  NOISE,    4200.0, 1800.0, 0.0, 0.0,   0.40
    LAYER_ 230, 90,  TRIANGLE, 330.0,  170.0,  0.0, 0.0,   0.80
    LAYER_ 230, 26,  NOISE,    3600.0, 1600.0, 0.0, 0.0,   0.45
SOUND THROW                             ; świst butelki
    LAYER_ 0,   330, NOISE,    900.0,  3600.0, 0.0, 0.0,   0.32
    LAYER_ 0,   380, SINE,     420.0,  1050.0, 11.0, 0.05, 0.20
SOUND FIRE                              ; brzęk szkła i buchnięcie
    LAYER_ 0,   70,  NOISE,    6800.0, 4200.0, 0.0, 0.0,   0.45
    LAYER_ 0,   170, SINE,     3350.0, 3300.0, 0.0, 0.0,   0.20
    LAYER_ 35,  170, SINE,     4350.0, 4300.0, 0.0, 0.0,   0.15
    LAYER_ 20,  620, NOISE,    500.0,  1700.0, 0.0, 0.0,   0.80
    LAYER_ 20,  360, SINE,     135.0,  42.0,   0.0, 0.0,   0.95
SOUND HORN                              ; "Zbiórka!"
    LAYER_ 0,   210, BRASS,    233.08, 233.08, 0.0, 0.0,   0.50
    LAYER_ 200, 640, BRASS,    349.23, 349.23, 5.5, 0.012, 0.55
    LAYER_ 200, 640, BRASS,    174.61, 174.61, 5.5, 0.012, 0.30
SOUND WIN                               ; koniec partii
    LAYER_ 0,   130, BRASS,    392.0,  392.0,  0.0, 0.0,   0.32
    LAYER_ 130, 130, BRASS,    523.25, 523.25, 0.0, 0.0,   0.32
    LAYER_ 260, 130, BRASS,    659.25, 659.25, 0.0, 0.0,   0.32
    LAYER_ 390, 300, BRASS,    783.99, 783.99, 0.0, 0.0,   0.34
    LAYER_ 690, 150, BRASS,    659.25, 659.25, 0.0, 0.0,   0.32
    LAYER_ 840, 900, BRASS,    783.99, 783.99, 5.5, 0.010, 0.34
    LAYER_ 840, 900, BRASS,    523.25, 523.25, 5.5, 0.010, 0.26
    LAYER_ 840, 900, BRASS,    261.63, 261.63, 5.5, 0.010, 0.26
    LAYER_ 840, 800, SINE,     2093.0, 3136.0, 14.0, 0.08, 0.08
layers_end:
SOUNDS          equ sound_count

section .bss
ALIGN_BSS 16
mix             resd MIX_FRAMES
queued          resd SOUND_QUEUE
queued_count    resd 1

section .text

; ----------------------------------------------------------------------------
; play_sound(ecx = SND_*)       dopisuje do kolejki; ten sam dźwięk tylko raz na klatkę
; ----------------------------------------------------------------------------
align 16
play_sound:
    lea  r9, [queued]
    mov  eax, [queued_count]
    mov  edx, eax
.known:
    dec  edx
    js   .new
    cmp  [r9 + rdx * 4], ecx
    jne  .known
    ret
.new:
    cmp  eax, SOUND_QUEUE
    jae  .full
    mov  [r9 + rax * 4], ecx
    inc  dword [queued_count]
.full:
    ret

; ----------------------------------------------------------------------------
; int asm_next_sound(float *wysokość)   zdejmuje dźwięk z kolejki, -1 = pusto
; Wysokość waha się o kilka procent, żeby kolejne skoki nie brzmiały identycznie.
; ----------------------------------------------------------------------------
PROC asm_next_sound, 28h
    mov  r10, rcx
    call random11
    MULF xmm0, 0.07
    ADDF xmm0, 1.0
    movss [r10], xmm0
    lea  r9, [queued]
    mov  eax, -1
    mov  edx, [queued_count]
    sub  edx, 1
    jb   .ret
    mov  [queued_count], edx
    mov  eax, [r9 + rdx * 4]
ENDPROC

; ----------------------------------------------------------------------------
; int asm_make_sound(int numer, short *próbki)
; Zwraca liczbę próbek mono 22050 Hz albo 0, gdy nie ma takiego dźwięku.
; Bufor musi pomieścić MIX_FRAMES próbek.
; ----------------------------------------------------------------------------
PROC asm_make_sound, 20h, rbx, rsi, rdi, r12, r13
    xor  eax, eax
    cmp  ecx, SOUNDS
    jae  .ret
    mov  ebx, ecx
    mov  r13, rdx
    lea  rdi, [mix]
    mov  ecx, MIX_FRAMES / 2
    rep  stosq

    lea  rsi, [layers]
    xor  r12d, r12d                     ; koniec najdłuższej warstwy
.layer:
    cmp  [rsi + LAYER.sound], ebx
    jne  .other
    mov  rcx, rsi
    call mix_layer
    cmp  eax, r12d
    cmova r12d, eax
.other:
    add  rsi, LAYER_size
    lea  rax, [layers_end]
    cmp  rsi, rax
    jb   .layer

    lea  rsi, [mix]
    xor  ecx, ecx
.sample:                                ; x / sqrt(1 + x^2) miękko obcina szczyty
    movss xmm0, [rsi + rcx * 4]
    movaps xmm1, xmm0
    mulss xmm1, xmm1
    ADDF xmm1, 1.0
    sqrtss xmm1, xmm1
    divss xmm0, xmm1
    MULF xmm0, 32000.0
    cvtss2si eax, xmm0
    mov  [r13 + rcx * 2], ax
    inc  ecx
    cmp  ecx, r12d
    jb   .sample
    mov  eax, r12d
ENDPROC

; ----------------------------------------------------------------------------
; int mix_layer(rcx = LAYER)    dodaje warstwę do mix, zwraca numer próbki za jej końcem
; ----------------------------------------------------------------------------
%define TIME    rsp + 20h               ; 0..1
%define PHASE   rsp + 24h               ; część okresu, 0..1
%define PITCH   rsp + 28h               ; Hz
%define OLD     rsp + 2Ch               ; szum: poprzednia i następna wartość
%define NEW     rsp + 30h
%define SUM     rsp + 34h

PROC mix_layer, 40h, rbx, rsi, rdi, r12, r13
    mov  rsi, rcx
    mov  ecx, 1000
    imul eax, [rsi + LAYER.length], SOUND_RATE
    xor  edx, edx
    div  ecx
    mov  r12d, eax
    imul eax, [rsi + LAYER.start], SOUND_RATE
    xor  edx, edx
    div  ecx
    lea  r13d, [rax + r12]
    lea  rdi, [mix]
    lea  rdi, [rdi + rax * 4]
    xor  ebx, ebx
    mov  [PHASE], ebx
    mov  [OLD], ebx
    mov  [NEW], ebx
.sample:
    cvtsi2ss xmm0, ebx
    cvtsi2ss xmm1, r12d
    divss xmm0, xmm1
    movss [TIME], xmm0
    movss xmm1, [rsi + LAYER.f1]        ; wysokość płynie od f0 do f1
    subss xmm1, [rsi + LAYER.f0]
    mulss xmm1, xmm0
    addss xmm1, [rsi + LAYER.f0]
    movss [PITCH], xmm1
    cvtsi2ss xmm0, ebx                  ; i faluje
    mulss xmm0, [rsi + LAYER.vibrato]
    MULF xmm0, 0.000284952              ; 2 * pi / SOUND_RATE
    call sincos
    mulss xmm0, [rsi + LAYER.depth]
    ADDF xmm0, 1.0
    mulss xmm0, [PITCH]
    DIVF xmm0, 22050.0                  ; SOUND_RATE
    addss xmm0, [PHASE]
    CMPF xmm0, 1.0
    jb   .same_period
    SUBF xmm0, 1.0
    movss [PHASE], xmm0
    mov  eax, [NEW]
    mov  [OLD], eax
    call random11
    movss [NEW], xmm0
    jmp  .shape
.same_period:
    movss [PHASE], xmm0

.shape:
    movss xmm0, [PHASE]
    mov  eax, [rsi + LAYER.wave]
    cmp  eax, NOISE
    je   .noise
    cmp  eax, TRIANGLE
    je   .triangle
    MULF xmm0, 6.2831853
    call sincos
    cmp  eax, BRASS
    jne  .scaled
    movss [SUM], xmm0                   ; sin x + 0,6 sin 2x + 0,4 sin 3x
    movss xmm0, [PHASE]
    MULF xmm0, 12.566371
    call sincos
    MULF xmm0, 0.6
    addss xmm0, [SUM]
    movss [SUM], xmm0
    movss xmm0, [PHASE]
    MULF xmm0, 18.849556
    call sincos
    MULF xmm0, 0.4
    addss xmm0, [SUM]
    jmp  .scaled
.triangle:
    SUBF xmm0, 0.5                      ; 4 * |faza - 0,5| - 1
    movaps xmm1, xmm0
    MULF xmm1, -1.0
    maxss xmm0, xmm1
    MULF xmm0, 4.0
    SUBF xmm0, 1.0
    jmp  .scaled
.noise:
    movss xmm1, [NEW]
    subss xmm1, [OLD]
    mulss xmm0, xmm1
    addss xmm0, [OLD]

.scaled:
    mulss xmm0, [rsi + LAYER.volume]
    LDF  xmm1, 1.0                      ; wybrzmiewa jak (1 - t)^2
    subss xmm1, [TIME]
    movaps xmm2, xmm1
    mulss xmm1, xmm1
    cmp  dword [rsi + LAYER.wave], BRASS
    jne  .percussive
    movaps xmm1, xmm2                   ; a trąbka milknie dopiero pod koniec
    MULF xmm1, 4.0
    MINF xmm1, 1.0
.percussive:
    mulss xmm0, xmm1
    cvtsi2ss xmm1, ebx                  ; narasta przez 60 próbek, żeby nie trzaskało
    DIVF xmm1, 60.0
    MINF xmm1, 1.0
    mulss xmm0, xmm1
    addss xmm0, [rdi + rbx * 4]
    movss [rdi + rbx * 4], xmm0
    inc  ebx
    cmp  ebx, r12d
    jb   .sample
    mov  eax, r13d
ENDPROC
%undef TIME
%undef PHASE
%undef PITCH
%undef OLD
%undef NEW
%undef SUM
