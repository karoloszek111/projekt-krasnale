; ============================================================================
; Krasnalowe Szachy 2.0: silnik gry (NASM, Windows PE64)
;
; Konwencja wywołań Microsoft x64:
;   argumenty: rcx, rdx, r8, r9, dalej stos od [rsp+32]; wynik w eax
;   funkcja zachowuje: rbx, rbp, rdi, rsi, r12-r15
;   przed każdym call: rsp wyrównany do 16 i 32 bajty "shadow space"
;
; Pole planszy to jeden bajt: 0 = puste, inaczej (gracz << 3) | figura
;   gracz: 0 = czerwoni, 1 = niebiescy; figura: 1..6 (kolumna w raw_sprites.png)
; Indeks pola = wiersz * 8 + kolumna, wiersz 0 jest na górze ekranu.
; ============================================================================

bits 64
default rel

global engine_init
global engine_update
global engine_draw
global engine_shutdown

extern shim_init
extern shim_close
extern shim_begin
extern shim_end
extern shim_load_texture
extern shim_draw_texture
extern shim_draw_rect
extern shim_mouse_x
extern shim_mouse_y
extern shim_mouse_pressed
extern MessageBoxA

; ---------------------------------------------------------------- stałe układu
WINDOW_W        equ 1344
WINDOW_H        equ 756
TILE            equ 80
BOARD_X         equ (WINDOW_W - 8 * TILE) / 2
BOARD_Y         equ 96
FRAME           equ 14

GNOME_H         equ 128                 ; krasnal jest wyższy niż pole
GNOME_W         equ GNOME_H * 217 / 480 ; proporcje sprite'ów
GNOME_DX        equ (TILE - GNOME_W) / 2
GNOME_DY        equ TILE - GNOME_H - 4

PANEL_W         equ BOARD_X - FRAME - 40
HEARTS          equ 4
HEART_SIZE      equ 56
HEART_STEP      equ 64
ICON_SIZE       equ 112

; --------------------------------------------------------------------- figury
PAWN            equ 1                   ; widły
ROOK            equ 2                   ; górnik
KNIGHT          equ 3                   ; konik na kiju
BISHOP          equ 4                   ; czarodziej
QUEEN           equ 5                   ; wiking z wałkiem
KING            equ 6                   ; korona
BLUE            equ 8

; Numery tekstur = kolejność w tabeli texture_names
TEX_GNOMES      equ 0                   ; gracz * 6 + figura - 1
TEX_FIRE        equ 12
TEX_BARRICADE   equ 13
TEX_MUSHROOM    equ 14
TEX_HEART       equ 15
TEXTURE_COUNT   equ 16

; -------------------------------------------------------------- kolory RRGGBBAA
C_TABLE         equ 0x6B4526FF
C_PANEL         equ 0x4A2E18FF
C_PANEL_EDGE    equ 0x8A5C34FF
C_FRAME         equ 0x3A2414FF
C_LIGHT         equ 0xDCC39AFF
C_DARK          equ 0x71805AFF
C_HOVER         equ 0xFFFFFF38
C_SELECTED      equ 0x66E6FF90
C_WHITE         equ 0xFFFFFFFF

; ------------------------------------------------------------------------ makra
; PROC n: n = liczba argumentów na stosie największego wywołania w funkcji.
; Zapisuje rbx, rsi, rdi, r12 i utrzymuje wyrównanie stosu do 16 bajtów.
%macro PROC 1
    push rbx
    push rsi
    push rdi
    push r12
    %assign frame_size 32 + ((%1 * 8 + 15) / 16) * 16 + 8
    sub  rsp, frame_size
%endmacro

%macro ENDPROC 0
    add  rsp, frame_size
    pop  r12
    pop  rdi
    pop  rsi
    pop  rbx
    ret
%endmacro

; ======================================================================== dane
section .rdata

window_title    db "Krasnalowe Szachy 2.0", 0
error_title     db "Krasnalowe Szachy 2.0", 0
error_text      db "Nie moge wczytac grafik z folderu assets.", 13, 10
                db "Folder assets musi lezec obok pliku Krasnale.exe.", 0

%macro GNOME_NAMES 1
    %assign piece 1
    %rep 6
        %defstr piece_str piece
        db "assets/gnome_", %1, "_", piece_str, ".png", 0
        %assign piece piece + 1
    %endrep
%endmacro

; Kolejne napisy zakończone zerem, wczytywane po kolei
texture_names:
    GNOME_NAMES "0"
    GNOME_NAMES "1"
    db "assets/fire.png", 0
    db "assets/barricade.png", 0
    db "assets/mushroom.png", 0
    db "assets/heart.png", 0

start_board:
    db BLUE|ROOK, BLUE|KNIGHT, BLUE|BISHOP, BLUE|QUEEN, BLUE|KING, BLUE|BISHOP, BLUE|KNIGHT, BLUE|ROOK
    times 8 db BLUE|PAWN
    times 32 db 0
    times 8 db PAWN
    db ROOK, KNIGHT, BISHOP, QUEEN, KING, BISHOP, KNIGHT, ROOK

section .data

selected        dd -1                   ; indeks zaznaczonego pola lub -1
hovered         dd -1                   ; pole pod kursorem lub -1
turn            dd 0                    ; 0 = czerwoni, 1 = niebiescy
hearts          dd HEARTS, HEARTS

section .bss

board           resb 64

; ========================================================================= kod
section .text

; ----------------------------------------------------------------------------
; int engine_init(void)     0 = gotowe, 1 = brak grafik
; ----------------------------------------------------------------------------
engine_init:
    PROC 0

    lea  rsi, [start_board]
    lea  rdi, [board]
    mov  ecx, 8
    cld
    rep  movsq

    mov  ecx, WINDOW_W
    mov  edx, WINDOW_H
    lea  r8, [window_title]
    call shim_init

    lea  rsi, [texture_names]
    mov  ebx, TEXTURE_COUNT
.load:
    mov  rcx, rsi
    call shim_load_texture
    test eax, eax
    js   .missing
.skip_name:                             ; przejście za zero kończące napis
    inc  rsi
    cmp  byte [rsi - 1], 0
    jne  .skip_name
    dec  ebx
    jnz  .load

    xor  eax, eax
    jmp  .done

.missing:
    call shim_close
    xor  ecx, ecx
    lea  rdx, [error_text]
    lea  r8, [error_title]
    mov  r9d, 0x10                      ; MB_ICONERROR
    call MessageBoxA
    mov  eax, 1
.done:
    ENDPROC

; ----------------------------------------------------------------------------
; void engine_shutdown(void)
; ----------------------------------------------------------------------------
engine_shutdown:
    sub  rsp, 40
    call shim_close
    add  rsp, 40
    ret

; ----------------------------------------------------------------------------
; void engine_update(void)      mysz: podświetlenie, wybór figury, przestawienie
; ----------------------------------------------------------------------------
engine_update:
    PROC 0

    call shim_mouse_x
    mov  ebx, eax
    call shim_mouse_y
    mov  ecx, ebx
    mov  edx, eax
    call square_at
    mov  [hovered], eax

    call shim_mouse_pressed
    test eax, eax
    jz   .done

    mov  eax, [hovered]
    test eax, eax
    js   .deselect                      ; kliknięcie poza planszą

    lea  rdi, [board]
    movzx ecx, byte [rdi + rax]
    test ecx, ecx
    jz   .target
    shr  ecx, 3
    cmp  ecx, [turn]
    jne  .target
    mov  [selected], eax                ; własna figura: zaznacz
    jmp  .done

.target:                                ; puste pole albo figura przeciwnika
    mov  ecx, [selected]
    test ecx, ecx
    js   .done
    mov  edx, eax
    call move_is_legal
    test eax, eax
    jz   .done
    mov  ecx, [selected]
    mov  edx, [hovered]
    mov  al, [rdi + rcx]
    mov  byte [rdi + rcx], 0
    mov  [rdi + rdx], al
    xor  dword [turn], 1
.deselect:
    mov  dword [selected], -1
.done:
    ENDPROC

; ----------------------------------------------------------------------------
; int move_is_legal(ecx = z pola, edx = na pole)
; TODO: zasady ruchu. Na razie wolno przestawić figurę na dowolne pole.
; ----------------------------------------------------------------------------
move_is_legal:
    mov  eax, 1
    ret

; ----------------------------------------------------------------------------
; int square_at(ecx = x, edx = y)       indeks pola albo -1
; ----------------------------------------------------------------------------
square_at:
    sub  ecx, BOARD_X
    js   .outside
    sub  edx, BOARD_Y
    js   .outside
    cmp  ecx, 8 * TILE
    jge  .outside
    cmp  edx, 8 * TILE
    jge  .outside
    mov  r8d, TILE
    mov  eax, edx
    xor  edx, edx
    div  r8d
    mov  r9d, eax                       ; wiersz
    mov  eax, ecx
    xor  edx, edx
    div  r8d                            ; kolumna
    lea  eax, [rax + r9 * 8]
    ret
.outside:
    mov  eax, -1
    ret

; ----------------------------------------------------------------------------
; square_origin(ecx = indeks)           ecx = x, edx = y lewego górnego rogu
; ----------------------------------------------------------------------------
square_origin:
    mov  edx, ecx
    shr  edx, 3
    and  ecx, 7
    imul ecx, ecx, TILE
    imul edx, edx, TILE
    add  ecx, BOARD_X
    add  edx, BOARD_Y
    ret

; ----------------------------------------------------------------------------
; void engine_draw(void)                cała klatka
; ----------------------------------------------------------------------------
engine_draw:
    sub  rsp, 40
    mov  ecx, C_TABLE
    call shim_begin
    xor  ecx, ecx
    call draw_panel
    mov  ecx, 1
    call draw_panel
    call draw_board
    call draw_pieces
    call shim_end
    add  rsp, 40
    ret

; ----------------------------------------------------------------------------
; fill_square(ecx = indeks, edx = kolor)
; ----------------------------------------------------------------------------
fill_square:
    sub  rsp, 40
    mov  [rsp + 32], edx
    call square_origin
    mov  r8d, TILE
    mov  r9d, TILE
    call shim_draw_rect
    add  rsp, 40
    ret

; ----------------------------------------------------------------------------
; draw_board()                          rama, 64 pola, podświetlenia
; ----------------------------------------------------------------------------
draw_board:
    PROC 1

    mov  ecx, BOARD_X - FRAME
    mov  edx, BOARD_Y - FRAME
    mov  r8d, 8 * TILE + 2 * FRAME
    mov  r9d, 8 * TILE + 2 * FRAME
    mov  dword [rsp + 32], C_FRAME
    call shim_draw_rect

    xor  ebx, ebx
.square:
    mov  eax, ebx
    shr  eax, 3
    add  eax, ebx                       ; parzystość wiersz + kolumna
    mov  edx, C_LIGHT
    mov  ecx, C_DARK
    test al, 1
    cmovnz edx, ecx
    mov  ecx, ebx
    call fill_square
    inc  ebx
    cmp  ebx, 64
    jb   .square

    mov  ecx, [selected]
    test ecx, ecx
    js   .hover
    mov  edx, C_SELECTED
    call fill_square
.hover:
    mov  ecx, [hovered]
    test ecx, ecx
    js   .done
    mov  edx, C_HOVER
    call fill_square
.done:
    ENDPROC

; ----------------------------------------------------------------------------
; draw_pieces()     od góry do dołu, więc bliższe krasnale zasłaniają dalsze
; ----------------------------------------------------------------------------
draw_pieces:
    PROC 2

    lea  rsi, [board]
    xor  ebx, ebx
.square:
    movzx edi, byte [rsi + rbx]
    test edi, edi
    jz   .next

    mov  ecx, ebx
    call square_origin
    add  ecx, GNOME_DX
    lea  r8d, [rdx + GNOME_DY]
    mov  edx, ecx

    mov  eax, edi                       ; tekstura = gracz * 6 + figura - 1
    shr  eax, 3
    imul eax, eax, 6
    and  edi, 7
    lea  ecx, [rax + rdi + TEX_GNOMES - 1]

    mov  r9d, GNOME_W
    mov  dword [rsp + 32], GNOME_H
    mov  dword [rsp + 40], C_WHITE
    call shim_draw_texture
.next:
    inc  ebx
    cmp  ebx, 64
    jb   .square
    ENDPROC

; ----------------------------------------------------------------------------
; draw_panel(ecx = gracz)   serca oraz ikony: ognisko, barykada, muchomor
; ----------------------------------------------------------------------------
draw_panel:
    PROC 2

    mov  r12d, ecx
    imul ebx, ecx, WINDOW_W - PANEL_W - 40
    add  ebx, 20                        ; lewa krawędź panelu

    ; ramka panelu, jaśniejsza u gracza, który ma ruch
    mov  eax, C_PANEL_EDGE
    mov  edx, C_SELECTED | 0xFF
    cmp  ecx, [turn]
    cmove eax, edx
    mov  [rsp + 32], eax
    mov  ecx, ebx
    mov  edx, 20
    mov  r8d, PANEL_W
    mov  r9d, WINDOW_H - 40
    call shim_draw_rect

    lea  ecx, [rbx + 4]
    mov  edx, 24
    mov  r8d, PANEL_W - 8
    mov  r9d, WINDOW_H - 48
    mov  dword [rsp + 32], C_PANEL
    call shim_draw_rect

    ; portret: król danego gracza
    imul ecx, r12d, 6
    add  ecx, TEX_GNOMES + KING - 1
    lea  edx, [rbx + (PANEL_W - 86) / 2]
    mov  r8d, 40
    mov  r9d, 86
    mov  dword [rsp + 32], 190
    mov  dword [rsp + 40], C_WHITE
    call shim_draw_texture

    ; serca
    lea  rax, [hearts]
    mov  edi, [rax + r12 * 4]
    lea  esi, [rbx + (PANEL_W - HEARTS * HEART_STEP) / 2 + (HEART_STEP - HEART_SIZE) / 2]
.heart:
    test edi, edi
    jz   .icons
    mov  ecx, TEX_HEART
    mov  edx, esi
    mov  r8d, 244
    mov  r9d, HEART_SIZE
    mov  dword [rsp + 32], HEART_SIZE
    mov  dword [rsp + 40], C_WHITE
    call shim_draw_texture
    add  esi, HEART_STEP
    dec  edi
    jmp  .heart

.icons:
    mov  edi, TEX_FIRE
    mov  esi, 330
.icon:
    mov  ecx, edi
    lea  edx, [rbx + (PANEL_W - ICON_SIZE) / 2]
    mov  r8d, esi
    mov  r9d, ICON_SIZE
    mov  dword [rsp + 32], ICON_SIZE
    mov  dword [rsp + 40], C_WHITE
    call shim_draw_texture
    add  esi, ICON_SIZE + 18
    inc  edi
    cmp  edi, TEX_MUSHROOM
    jbe  .icon
    ENDPROC
