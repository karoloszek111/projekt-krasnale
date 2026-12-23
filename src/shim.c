/* Cienka warstwa nad raylib: tylko int i wskaźniki, żadnych struktur przez
 * wartość, więc każdą funkcję można bezpiecznie wołać z NASM i z COBOL-a.
 * Kolory są w formacie 0xRRGGBBAA. Logika gry należy do engine.asm. */
#include "raylib.h"

#define MAX_TEXTURES 64

static Texture2D textures[MAX_TEXTURES];
static int texture_count;

void shim_init(int width, int height, const char *title)
{
    SetConfigFlags(FLAG_MSAA_4X_HINT | FLAG_VSYNC_HINT);
    InitWindow(width, height, title);
    SetTargetFPS(60);
    /* assets/ szukamy obok pliku .exe, niezależnie od katalogu startowego */
    ChangeDirectory(GetApplicationDirectory());
}

void shim_close(void)
{
    while (texture_count > 0) UnloadTexture(textures[--texture_count]);
    CloseWindow();
}

int shim_should_close(void) { return WindowShouldClose(); }

void shim_begin(int color)
{
    BeginDrawing();
    ClearBackground(GetColor((unsigned int)color));
}

void shim_end(void) { EndDrawing(); }

/* Zwraca numer tekstury albo -1, gdy pliku nie udało się wczytać. */
int shim_load_texture(const char *path)
{
    if (texture_count == MAX_TEXTURES) return -1;
    Texture2D t = LoadTexture(path);
    if (t.id == 0) return -1;
    GenTextureMipmaps(&t);
    SetTextureFilter(t, TEXTURE_FILTER_TRILINEAR);
    textures[texture_count] = t;
    return texture_count++;
}

void shim_draw_texture(int id, int x, int y, int w, int h, int tint)
{
    if (id < 0 || id >= texture_count) return;
    Texture2D t = textures[id];
    DrawTexturePro(t, (Rectangle){ 0, 0, (float)t.width, (float)t.height },
                   (Rectangle){ (float)x, (float)y, (float)w, (float)h },
                   (Vector2){ 0, 0 }, 0.0f, GetColor((unsigned int)tint));
}

void shim_draw_rect(int x, int y, int w, int h, int color)
{
    DrawRectangle(x, y, w, h, GetColor((unsigned int)color));
}

int shim_mouse_x(void) { return GetMouseX(); }
int shim_mouse_y(void) { return GetMouseY(); }
int shim_mouse_pressed(void) { return IsMouseButtonPressed(MOUSE_BUTTON_LEFT); }
