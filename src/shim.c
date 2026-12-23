/* Cienka warstwa nad raylib: tylko int i wskaźniki, żadnych struktur przez
 * wartość. O tym, co i gdzie narysować, decyduje src/render.asm. */
#include <stddef.h>
#include "raylib.h"

typedef struct { int texture, x, y, w, h, top, bottom; unsigned int color; } Sprite;

extern const char asm_texture_names[];
extern const Sprite asm_scene[];
extern int asm_build_scene(unsigned char *board, unsigned char *fx, int selected_idx, int time_ms);
extern int asm_hit_test(int x, int y);

/* windows.h kłóci się z raylib.h, więc deklarujemy tylko tę funkcję */
__declspec(dllimport) int __stdcall MessageBoxW(void *, const wchar_t *, const wchar_t *, unsigned int);

static Texture2D tex[128];
static int tex_count, view_w, view_h;
static Camera2D view; /* skaluje układ w x h do rzeczywistego okna */

void gfx_close(void)
{
    while (tex_count > 0) UnloadTexture(tex[--tex_count]);
    CloseWindow();
}

/* 0 = gotowe, 1 = nie udało się otworzyć okna albo wczytać grafik */
int gfx_init(int w, int h)
{
    SetConfigFlags(FLAG_MSAA_4X_HINT | FLAG_VSYNC_HINT | FLAG_WINDOW_RESIZABLE);
    InitWindow(view_w = w, view_h = h, "Krasnalowe Szachy 2.0");
    if (!IsWindowReady()) return 1;
    SetTargetFPS(60);
    SetWindowMinSize(w / 2, h / 2);

    /* Na za małym ekranie raylib ustawia okno poza nim: zmniejsz i przesuń */
    int mw = GetMonitorWidth(GetCurrentMonitor()), mh = GetMonitorHeight(GetCurrentMonitor());
    float sx = (float)mw * 0.95f / (float)w, sy = (float)(mh - 90) / (float)h, scale = sx < sy ? sx : sy;
    if (scale > 0.0f && scale < 1.0f) {
        SetWindowSize((int)((float)w * scale), (int)((float)h * scale));
        SetWindowPosition((mw - (int)((float)w * scale)) / 2, 35);
    }

    ChangeDirectory(GetApplicationDirectory()); /* assets/ leży obok pliku .exe */
    for (const char *name = asm_texture_names; *name; name += TextLength(name) + 1) {
        Texture2D t = LoadTexture(TextFormat("assets/%s.png", name));
        if (t.id == 0) {
            gfx_close();
            MessageBoxW(NULL, L"Nie mogę wczytać grafik.\nFolder assets musi leżeć obok pliku Krasnale.exe.",
                        L"Krasnalowe Szachy 2.0", 0x10 /* MB_ICONERROR */);
            return 1;
        }
        GenTextureMipmaps(&t);
        SetTextureFilter(t, TEXTURE_FILTER_TRILINEAR);
        tex[tex_count++] = t;
    }
    return 0;
}

int gfx_window_should_close(void) { return WindowShouldClose(); }

void gfx_begin_frame(void)
{
    float sw = (float)GetScreenWidth(), sh = (float)GetScreenHeight();
    float zx = sw / (float)view_w, zy = sh / (float)view_h;
    view.zoom = zx < zy ? zx : zy;
    view.offset = (Vector2){ (sw - (float)view_w * view.zoom) / 2, (sh - (float)view_h * view.zoom) / 2 };
    BeginDrawing();
    ClearBackground((Color){ 24, 14, 8, 255 });
    BeginMode2D(view);
}

/* Pozycje w 1/16 piksela, wycinek tekstury w 1/1024 jej wysokości */
void gfx_draw_board(unsigned char *board, unsigned char *fx, int selected_idx)
{
    int count = asm_build_scene(board, fx, selected_idx, (int)(GetTime() * 1000.0));
    for (const Sprite *s = asm_scene; s < asm_scene + count; s++) {
        Texture2D t = tex[s->texture];
        float unit = (float)t.height / 1024.0f;
        Rectangle from = { 0, (float)s->top * unit, (float)t.width, (float)(s->bottom - s->top) * unit };
        Rectangle to = { (float)s->x / 16, (float)s->y / 16, (float)s->w / 16, (float)s->h / 16 };
        DrawTexturePro(t, from, to, (Vector2){ 0, 0 }, 0.0f, GetColor(s->color));
    }
}

void gfx_end_frame(void)
{
    EndMode2D();
    EndDrawing();
}

/* 1 = było kliknięcie. *out_cell: 0..63 pole, -1 nic, 64+ przycisk (render.asm).
 * *out_button: 1 = lewy, 2 = prawy, 0 = brak kliknięcia. */
int gfx_get_click(int *out_cell, int *out_button)
{
    *out_cell = -1;
    *out_button = IsMouseButtonPressed(MOUSE_BUTTON_LEFT) ? 1 : IsMouseButtonPressed(MOUSE_BUTTON_RIGHT) ? 2 : 0;
    if (*out_button == 0 || view.zoom <= 0.0f) return 0;
    Vector2 mouse = GetScreenToWorld2D(GetMousePosition(), view);
    *out_cell = asm_hit_test((int)mouse.x, (int)mouse.y);
    return 1;
}
