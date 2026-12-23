/* Cienka warstwa nad raylib dla COBOL-a: tylko int i wskaźniki, żadnych
 * struktur przez wartość. Shim nie ma własnego stanu gry, wyłącznie rysuje
 * to, co trzyma engine.asm. Rozmiary układu muszą zgadzać się z tym, co
 * generuje tools/board_art.py dla okna 1280x800. */
#include <math.h>
#include <stddef.h>
#include "raylib.h"

enum { CELL_W = 88, CELL_H = 76, CELL_EDGE = 16, BOARD_Y = 118 };
enum { GNOME_W = 57, GNOME_H = 126, FX_SIZE = 68 };
enum { PANEL_W = 240, PANEL_H = 752, PANEL_MARGIN = 16, PANEL_Y = 24 };
enum { HEARTS = 2, HEART_SIZE = 48, HEART_STEP = 72 };

enum { BANNER_W = 640, BANNER_H = 220 };

/* Kolejność jak od etykiety turn w engine.asm */
enum { STATE_TURN, STATE_SELECTED, STATE_HP, STATE_WINNER = STATE_HP + 2 };
enum { FX_FIRE = 1, FX_BARRICADE, FX_MUSHROOM };
enum { MINER = 2, KING = 6 };
enum { MOVE_NONE, MOVE_STEP, MOVE_CAPTURE, MOVE_SKILL };
extern int *asm_get_game_state(void);
extern unsigned char *asm_get_moves_ptr(void);
extern unsigned char *asm_get_skill_ptr(void);
extern unsigned char *asm_get_stun_ptr(void);
extern unsigned char *asm_get_cooldown_ptr(void);
extern unsigned char *asm_get_fx_owner_ptr(void);

/* windows.h kłóci się z raylib.h, więc deklarujemy tylko tę funkcję */
__declspec(dllimport) int __stdcall MessageBoxW(void *, const wchar_t *, const wchar_t *, unsigned int);

enum { T_BACKGROUND, T_PANEL, T_HEART = T_PANEL + 2, T_BIRCH = T_HEART + 2, T_MOSS = T_BIRCH + 4,
       T_SELECT = T_MOSS + 4, T_TURN, T_SHADOW, T_STUN, T_WIN, T_RUNE_STEP = T_WIN + 2,
       T_RUNE_CAPTURE = T_RUNE_STEP + 4, T_RUNE_SKILL, T_FROST, T_PIP, T_FIRE_RING, T_FX, T_GNOME = T_FX + 3, T_COUNT = T_GNOME + 12 };

static const char *const names[T_COUNT] = {
    "background", "panel_red", "panel_blue", "heart", "heart_blue",
    "birch_0", "birch_1", "birch_2", "birch_3", "moss_0", "moss_1", "moss_2", "moss_3",
    "select", "turn", "shadow", "stun", "win_red", "win_blue",
    "rune_step_0", "rune_step_1", "rune_step_2", "rune_step_3", "rune_capture", "rune_skill",
    "frost", "pip", "fire_ring",
    "fire", "barricade", "mushroom",
    "gnome_0_1", "gnome_0_2", "gnome_0_3", "gnome_0_4", "gnome_0_5", "gnome_0_6",
    "gnome_1_1", "gnome_1_2", "gnome_1_3", "gnome_1_4", "gnome_1_5", "gnome_1_6",
};

static Texture2D tex[T_COUNT];
static int view_w, view_h, board_x;
static Camera2D view;      /* skaluje układ w x h do rzeczywistego okna */

static void draw(int id, float x, float y, float w, float h, Color tint)
{
    DrawTexturePro(tex[id], (Rectangle){ 0, 0, (float)tex[id].width, (float)tex[id].height },
                   (Rectangle){ x, y, w, h }, (Vector2){ 0, 0 }, 0.0f, tint);
}

void gfx_close(void)
{
    for (int i = 0; i < T_COUNT; i++) UnloadTexture(tex[i]);
    CloseWindow();
}

/* Na ekranie niższym lub węższym niż gra raylib ustawia okno poza ekranem.
 * Zmniejszamy je wtedy proporcjonalnie, z miejscem na ramkę i pasek zadań. */
static void fit_window(int w, int h)
{
    int monitor = GetCurrentMonitor();
    int mw = GetMonitorWidth(monitor), mh = GetMonitorHeight(monitor);
    float sx = (float)mw * 0.95f / (float)w, sy = (float)(mh - 90) / (float)h;
    float scale = sx < sy ? sx : sy;
    if (mw <= 0 || mh <= 0 || scale >= 1.0f) return;
    int nw = (int)((float)w * scale), nh = (int)((float)h * scale);
    SetWindowSize(nw, nh);
    SetWindowPosition((mw - nw) / 2, 35);
}

/* 0 = gotowe, 1 = nie udało się otworzyć okna albo wczytać grafik */
int gfx_init(int w, int h)
{
    SetConfigFlags(FLAG_MSAA_4X_HINT | FLAG_VSYNC_HINT | FLAG_WINDOW_RESIZABLE);
    InitWindow(w, h, "Krasnalowe Szachy 2.0");
    if (!IsWindowReady()) return 1;
    SetTargetFPS(60);
    SetWindowMinSize(w / 2, h / 2);
    fit_window(w, h);
    view_w = w;
    view_h = h;
    board_x = (w - 8 * CELL_W) / 2;

    /* assets/ leży obok pliku .exe, niezależnie od katalogu startowego */
    ChangeDirectory(GetApplicationDirectory());
    for (int i = 0; i < T_COUNT; i++) {
        tex[i] = LoadTexture(TextFormat("assets/%s.png", names[i]));
        if (tex[i].id == 0) {
            gfx_close();
            MessageBoxW(NULL, L"Nie mogę wczytać grafik.\nFolder assets musi leżeć obok pliku Krasnale.exe.",
                        L"Krasnalowe Szachy 2.0", 0x10 /* MB_ICONERROR */);
            return 1;
        }
        GenTextureMipmaps(&tex[i]);
        SetTextureFilter(tex[i], TEXTURE_FILTER_TRILINEAR);
    }
    return 0;
}

int gfx_window_should_close(void) { return WindowShouldClose(); }

void gfx_begin_frame(void)
{
    /* Mały ekran może przyciąć okno, więc obraz zawsze mieści się w całości */
    float sx = (float)GetScreenWidth() / (float)view_w, sy = (float)GetScreenHeight() / (float)view_h;
    view.zoom = sx < sy ? sx : sy;
    view.offset.x = ((float)GetScreenWidth() - (float)view_w * view.zoom) / 2.0f;
    view.offset.y = ((float)GetScreenHeight() - (float)view_h * view.zoom) / 2.0f;

    BeginDrawing();
    ClearBackground((Color){ 24, 14, 8, 255 });
    BeginMode2D(view);
}

void gfx_end_frame(void)
{
    EndMode2D();
    EndDrawing();
}

static void draw_panel(int player, const int *state)
{
    float x = player ? (float)(view_w - PANEL_MARGIN - PANEL_W) : (float)PANEL_MARGIN;
    draw(T_PANEL + player, x, PANEL_Y, PANEL_W, PANEL_H, WHITE);
    if (state[STATE_TURN] == player) draw(T_TURN, x, PANEL_Y + 10, PANEL_W, PANEL_W, WHITE);

    /* portret w medalionie: górne 60% sprite'a króla */
    Texture2D king = tex[T_GNOME + player * 6 + 5];
    Rectangle bust = { 0, 0, (float)king.width, king.height * 0.60f };
    DrawTexturePro(king, bust, (Rectangle){ x + 55, PANEL_Y + 36, 130, 130 * bust.height / bust.width },
                   (Vector2){ 0, 0 }, 0.0f, WHITE);

    float hx = x + (PANEL_W - HEARTS * HEART_STEP + HEART_STEP - HEART_SIZE) / 2.0f;
    for (int i = 0; i < HEARTS; i++)
        draw(T_HEART + player, hx + (float)(i * HEART_STEP), PANEL_Y + 247, HEART_SIZE, HEART_SIZE,
             i < state[STATE_HP + player] ? WHITE : (Color){ 70, 55, 45, 150 });
}

/* Pulsujące runy: cyjan = ruch, złoto = bicie, złoto z cyjanem = umiejętność */
static void draw_runes(const unsigned char *moves)
{
    for (int i = 0; i < 64; i++) {
        if (moves[i] == MOVE_NONE) continue;
        int row = i / 8, col = i % 8;
        int id = moves[i] == MOVE_CAPTURE ? T_RUNE_CAPTURE : moves[i] == MOVE_SKILL ? T_RUNE_SKILL
                                                                                    : T_RUNE_STEP + (row + col * 3) % 4;
        float pulse = 0.82f + 0.18f * sinf((float)GetTime() * 4.0f - (float)(row + col) * 0.5f);
        draw(id, (float)(board_x + col * CELL_W), (float)(BOARD_Y + row * CELL_H), CELL_W, CELL_H, Fade(WHITE, pulse));
    }
}

/* Cele skilla pod prawym przyciskiem: ikona w rogu pola, bo to samo pole może
 * mieć też runę zwykłego ruchu. Zbiórka! króla świeci pod nim samym. */
static void draw_skill_targets(const unsigned char *skills, int kind)
{
    for (int i = 0; i < 64; i++) {
        if (!skills[i]) continue;
        float x = (float)(board_x + i % 8 * CELL_W), y = (float)(BOARD_Y + i / 8 * CELL_H);
        float pulse = 0.85f + 0.15f * sinf((float)GetTime() * 4.0f);
        if (kind == KING) {
            draw(T_RUNE_SKILL, x, y, CELL_W, CELL_H, Fade(WHITE, pulse));
        } else {
            draw(T_SHADOW, x + CELL_W - 35, y + CELL_H - 19, 34, 18, WHITE);
            draw(T_FX + (kind == MINER ? FX_BARRICADE : FX_FIRE) - 1, x + CELL_W - 33, y + CELL_H - 34, 30, 30,
                 Fade(WHITE, pulse));
        }
    }
}

/* Ogień faluje, a pierścień w kolorze gracza mówi, czyj to płomień */
static void draw_fire(float cx, float ground, float size, int cell)
{
    float t = (float)GetTime() * 7.0f + (float)cell * 1.7f;
    float w = size * (1.0f + 0.05f * sinf(t)), h = size * (1.0f + 0.09f * sinf(t * 1.3f + 1.0f));
    draw(T_FX + FX_FIRE - 1, cx - w / 2, ground + 5 - h, w, h, WHITE);
}

void gfx_draw_board(unsigned char *board, unsigned char *fx, int selected_idx)
{
    const int *state = asm_get_game_state();
    const unsigned char *stun = asm_get_stun_ptr(), *cooldown = asm_get_cooldown_ptr();
    const unsigned char *fire_owner = asm_get_fx_owner_ptr();
    draw(T_BACKGROUND, 0, 0, (float)view_w, (float)view_h, WHITE);
    draw_panel(0, state);
    draw_panel(1, state);

    /* najpierw wszystkie pola: niższy rząd zasłania bok wyższego */
    for (int i = 0; i < 64; i++) {
        int row = i / 8, col = i % 8;
        int id = ((row + col) & 1 ? T_MOSS : T_BIRCH) + (row * 3 + col / 2 + row / 4) % 4;
        draw(id, (float)(board_x + col * CELL_W), (float)(BOARD_Y + row * CELL_H), CELL_W, CELL_H + CELL_EDGE, WHITE);
    }
    if (selected_idx >= 0 && selected_idx < 64)
        draw(T_SELECT, (float)(board_x + selected_idx % 8 * CELL_W), (float)(BOARD_Y + selected_idx / 8 * CELL_H),
             CELL_W, CELL_H, WHITE);

    draw_runes(asm_get_moves_ptr());
    if (selected_idx >= 0 && selected_idx < 64) draw_skill_targets(asm_get_skill_ptr(), board[selected_idx] & 7);

    /* potem figury od góry, więc bliższe krasnale zasłaniają dalsze */
    for (int i = 0; i < 64; i++) {
        float cx = (float)(board_x + i % 8 * CELL_W) + CELL_W / 2.0f;
        float ground = (float)(BOARD_Y + i / 8 * CELL_H + CELL_H - 13);
        int kind = board[i] & 7, player = (board[i] >> 3) & 1;

        int burning = fx[i] == FX_FIRE;

        if (burning)
            draw(T_FIRE_RING, cx - CELL_W / 2.0f, ground + 13 - CELL_H, CELL_W, CELL_H,
                 fire_owner[i] ? (Color){ 70, 130, 255, 255 } : (Color){ 255, 60, 50, 255 });
        if (burning && !kind) {
            draw_fire(cx, ground, FX_SIZE, i);
        } else if (fx[i] == FX_BARRICADE || fx[i] == FX_MUSHROOM) {
            draw(T_SHADOW, cx - 38, ground - 15, 76, 26, WHITE);
            draw(T_FX + fx[i] - 1, cx - FX_SIZE / 2.0f, ground + 5 - FX_SIZE, FX_SIZE, FX_SIZE, WHITE);
        }
        if (kind >= 1 && kind <= KING) {
            draw(T_SHADOW, cx - 34, ground - 13, 68, 24, WHITE);
            draw(T_GNOME + player * 6 + kind - 1, cx - GNOME_W / 2.0f, ground + 4 - GNOME_H, GNOME_W, GNOME_H,
                 stun[i] ? (Color){ 130, 190, 255, 255 } : WHITE);
            if (stun[i]) {
                draw(T_FROST, cx - 38, ground - 31, 76, 38, WHITE);
                draw(T_STUN, cx - 30, ground - 92 + 2.0f * sinf((float)GetTime() * 5.0f), 60, 30, WHITE);
            }
            if (burning) { /* figura w ogniu: mniejsze płomienie po bokach, przed nią */
                draw_fire(cx - 22, ground + 3, 34, i);
                draw_fire(cx + 22, ground + 3, 34, i + 5);
            }
            for (int n = 0; n < cooldown[i] && n < 3; n++) /* guziki = ile tur do skilla */
                draw(T_PIP, cx + 24, ground - 16 - 15.0f * (float)n, 15, 15, WHITE);
        }
    }

    int winner = state[STATE_WINNER];
    if (winner == 0 || winner == 1) {
        DrawRectangle(0, 0, view_w, view_h, (Color){ 12, 6, 2, 120 });
        draw(T_WIN + winner, (float)(view_w - BANNER_W) / 2, (float)(view_h - BANNER_H) / 2, BANNER_W, BANNER_H, WHITE);
    }
}

/* 1 = było kliknięcie. *out_cell: 0..63 albo -1 poza planszą.
 * *out_button: 1 = lewy, 2 = prawy, 0 = brak kliknięcia. */
int gfx_get_click(int *out_cell, int *out_button)
{
    *out_cell = -1;
    *out_button = IsMouseButtonPressed(MOUSE_BUTTON_LEFT) ? 1 : IsMouseButtonPressed(MOUSE_BUTTON_RIGHT) ? 2 : 0;
    if (*out_button == 0 || view.zoom <= 0.0f) return 0;

    Vector2 mouse = GetScreenToWorld2D(GetMousePosition(), view);
    float x = mouse.x - (float)board_x, y = mouse.y - (float)BOARD_Y;
    if (x >= 0 && y >= 0 && x < 8 * CELL_W && y < 8 * CELL_H) *out_cell = (int)y / CELL_H * 8 + (int)x / CELL_W;
    return 1;
}
