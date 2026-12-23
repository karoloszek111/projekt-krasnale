/* Cienka warstwa nad raylib. Co, gdzie i w jakiej pozie narysować, decyduje
 * src/render.asm: tu są tylko trzy listy do wyświetlenia, mysz i głośniki. */
#include <stddef.h>
#include "raylib.h"
#include "raymath.h"
#include "rlgl.h"

/* Układ pól jak w struc ITEM i QUAD oraz w liście HUD-u w render.asm */
typedef struct { int model, shadow, texture; unsigned int color; float effect[4]; Matrix m; } Item;
typedef struct { int texture, additive; unsigned int color; int pad; Vector3 corner[4]; } Quad;
typedef struct { int texture, x, y, w, h, top, bottom; unsigned int color; } Sprite;

extern const char asm_texture_names[], asm_model_names[];
extern const Item asm_items[];
extern const Quad asm_quads[];
extern const Sprite asm_sprites[];
extern const int asm_counts[3];
extern const BoundingBox asm_boxes[3 * 64];
extern const Camera3D asm_camera, asm_light;
extern const Camera2D asm_view;
extern const float asm_fires[4][4];

extern int asm_build_scene(unsigned char *board, unsigned char *fx, int selected_idx, int time_ms);
extern void asm_set_window(int w, int h);
extern int asm_hit_test(int x, int y);
extern int asm_input(int x, int y, int buttons, int wheel, int cell);
extern int asm_on_escape(void);
extern const unsigned char *asm_get_moves_ptr(void), *asm_get_skill_ptr(void);
extern int asm_make_sound(int id, short *out);
extern int asm_next_sound(float *pitch);

/* windows.h kłóci się z raylib.h, więc deklarujemy tylko tę funkcję */
__declspec(dllimport) int __stdcall MessageBoxW(void *, const wchar_t *, const wchar_t *, unsigned int);

enum { SHADOW_SIZE = 2048, SOUND_RATE = 22050 };
enum { LIGHT_VP, LIGHT_DIR, VIEW_POS, FIRES, EFFECT, UNIFORMS };

static Texture2D tex[128];
static Model models[32];
static Sound sounds[32];
static int tex_count, model_count, sound_count, uniform[UNIFORMS], depth_effect;
static Shader lit, depth;
static RenderTexture2D shadow_map;

void gfx_close(void)
{
    if (IsAudioDeviceReady()) CloseAudioDevice();
    CloseWindow(); /* sterownik zwalnia razem z oknem tekstury, modele i shadery */
}

static int fail(const wchar_t *what)
{
    gfx_close();
    MessageBoxW(NULL, what, L"Krasnalowe Szachy 2.0", 0x10 /* MB_ICONERROR */);
    return 1;
}

static Texture2D plain_texture(Color color)
{
    Image image = GenImageColor(1, 1, color);
    Texture2D t = LoadTextureFromImage(image);
    UnloadImage(image);
    return t;
}

/* Shader czyta z każdego materiału te same mapy, więc brakujące dostają zastępstwo */
static void add_model(Model model)
{
    static Texture2D rough, dark;
    if (rough.id == 0) {
        rough = plain_texture((Color){ 0, 185, 0, 255 }); /* G = chropowatość, B = metal */
        dark = plain_texture(BLACK);
    }
    for (int i = 0; i < model.materialCount; i++) {
        MaterialMap *maps = model.materials[i].maps;
        for (int k = MATERIAL_MAP_ALBEDO; k <= MATERIAL_MAP_EMISSION; k++) {
            if (maps[k].texture.id == 0) maps[k].texture = k == MATERIAL_MAP_EMISSION ? dark : rough;
            GenTextureMipmaps(&maps[k].texture);
            SetTextureFilter(maps[k].texture, TEXTURE_FILTER_ANISOTROPIC_8X);
        }
        maps[MATERIAL_MAP_HEIGHT].texture = shadow_map.texture;
        model.materials[i].shader = lit;
    }
    models[model_count++] = model;
}

static void load_shaders(void)
{
    lit = LoadShader("assets/shaders/model.vs", "assets/shaders/model.fs");
    depth = LoadShader("assets/shaders/model.vs", "assets/shaders/depth.fs");
    lit.locs[SHADER_LOC_MAP_METALNESS] = GetShaderLocation(lit, "metalMap");
    lit.locs[SHADER_LOC_MAP_ROUGHNESS] = GetShaderLocation(lit, "roughMap");
    lit.locs[SHADER_LOC_MAP_EMISSION] = GetShaderLocation(lit, "emissionMap");
    lit.locs[SHADER_LOC_MAP_HEIGHT] = GetShaderLocation(lit, "shadowMap");
    static const char *const names[UNIFORMS] = { "lightVP", "lightDir", "viewPos", "fires", "effect" };
    for (int i = 0; i < UNIFORMS; i++) uniform[i] = GetShaderLocation(lit, names[i]);
    depth_effect = GetShaderLocation(depth, "effect");
    shadow_map = LoadRenderTexture(SHADOW_SIZE, SHADOW_SIZE);
    SetTextureFilter(shadow_map.texture, TEXTURE_FILTER_POINT);
    SetTextureWrap(shadow_map.texture, TEXTURE_WRAP_CLAMP);
}

static void load_sounds(void)
{
    static short samples[2 * SOUND_RATE];
    InitAudioDevice(); /* bez karty dźwiękowej gra działa po cichu */
    if (!IsAudioDeviceReady()) return;
    for (int frames; (frames = asm_make_sound(sound_count, samples)) > 0; sound_count++)
        sounds[sound_count] = LoadSoundFromWave((Wave){ (unsigned int)frames, SOUND_RATE, 16, 1, samples });
    SetMasterVolume(0.7f);
}

/* 0 = gotowe, 1 = nie udało się otworzyć okna albo wczytać plików */
int gfx_init(int w, int h)
{
    SetConfigFlags(FLAG_MSAA_4X_HINT | FLAG_VSYNC_HINT | FLAG_WINDOW_RESIZABLE);
    InitWindow(w, h, "Krasnalowe Szachy 2.0");
    if (!IsWindowReady()) return 1;
    SetTargetFPS(60);
    SetWindowMinSize(w / 2, h / 2);
    SetExitKey(KEY_NULL); /* Esc najpierw zamyka tablicę zasad */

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
        if (t.id == 0) return fail(L"Nie mogę wczytać grafik.\nFolder assets musi leżeć obok pliku Krasnale.exe.");
        GenTextureMipmaps(&t);
        SetTextureFilter(t, TEXTURE_FILTER_ANISOTROPIC_8X);
        tex[tex_count++] = t;
    }
    load_shaders();
    for (const char *name = asm_model_names; *name; name += TextLength(name) + 1) {
        const char *path = TextFormat("assets/models/%s.glb", name);
        if (!FileExists(path)) return fail(L"Nie mogę wczytać modeli 3D z folderu assets/models.");
        add_model(LoadModel(path));
    }
    add_model(LoadModelFromMesh(GenMeshCube(1, 1, 1)));     /* M_CUBE */
    add_model(LoadModelFromMesh(GenMeshCone(0.5f, 1, 6)));  /* M_CRYSTAL */
    load_sounds();
    return 0;
}

int gfx_window_should_close(void)
{
    return WindowShouldClose() || (IsKeyPressed(KEY_ESCAPE) && !asm_on_escape());
}

void gfx_begin_frame(void)
{
    asm_set_window(GetScreenWidth(), GetScreenHeight());
}

enum { SHADOWS, SOLID, GLASS };

static void draw_items(int pass)
{
    for (const Item *it = asm_items; it < asm_items + asm_counts[0]; it++) {
        if (pass == SHADOWS && !it->shadow) continue;
        const Model *model = &models[it->model];
        for (int i = 0; i < model->meshCount; i++) {
            Material material = model->materials[model->meshMaterial[i]];
            MaterialMap *albedo = &material.maps[MATERIAL_MAP_ALBEDO];
            Color own = albedo->color, color = ColorTint(own, GetColor(it->color));
            if ((color.a < 255) != (pass == GLASS)) continue;
            if (pass == SHADOWS) material.shader = depth;
            SetShaderValue(material.shader, pass == SHADOWS ? depth_effect : uniform[EFFECT],
                           it->effect, SHADER_UNIFORM_VEC4);
            if (it->texture >= 0) albedo->texture = tex[it->texture];
            albedo->color = color;
            DrawMesh(model->meshes[i], material, it->m);
            albedo->color = own;
        }
    }
}

static void draw_quads(int additive)
{
    BeginBlendMode(additive ? BLEND_ADDITIVE : BLEND_ALPHA);
    for (const Quad *q = asm_quads; q < asm_quads + asm_counts[1]; q++) {
        if (q->additive != additive) continue;
        Color c = GetColor(q->color);
        rlSetTexture(tex[q->texture].id);
        rlBegin(RL_QUADS);
        rlColor4ub(c.r, c.g, c.b, c.a);
        for (int i = 0; i < 4; i++) {
            rlTexCoord2f(i >= 2, i == 1 || i == 2);
            rlVertex3f(q->corner[i].x, q->corner[i].y, q->corner[i].z);
        }
        rlEnd();
    }
    rlSetTexture(0);
    EndBlendMode();
}

void gfx_draw_board(unsigned char *board, unsigned char *fx, int selected_idx)
{
    asm_build_scene(board, fx, selected_idx, (int)(GetTime() * 1000.0));

    float pitch;
    for (int id; (id = asm_next_sound(&pitch)) >= 0;) {
        if (id >= sound_count) continue;
        SetSoundPitch(sounds[id], pitch);
        PlaySound(sounds[id]);
    }

    /* Mapa cieni: głębokość widziana z pozycji słońca */
    rlSetClipPlanes(1.0, 40.0);
    BeginTextureMode(shadow_map);
    ClearBackground(WHITE);
    BeginMode3D(asm_light);
    Matrix light_vp = MatrixMultiply(rlGetMatrixModelview(), rlGetMatrixProjection());
    draw_items(SHADOWS);
    EndMode3D();
    EndTextureMode();

    BeginDrawing();
    ClearBackground((Color){ 14, 8, 5, 255 });
    rlSetClipPlanes(0.5, 100.0);
    BeginMode3D(asm_camera);
    Vector3 to_light = Vector3Normalize(Vector3Subtract(asm_light.position, asm_light.target));
    SetShaderValueMatrix(lit, uniform[LIGHT_VP], light_vp);
    SetShaderValue(lit, uniform[LIGHT_DIR], &to_light, SHADER_UNIFORM_VEC3);
    SetShaderValue(lit, uniform[VIEW_POS], &asm_camera.position, SHADER_UNIFORM_VEC3);
    SetShaderValueV(lit, uniform[FIRES], asm_fires, SHADER_UNIFORM_VEC4, 4);
    draw_items(SOLID);
    draw_items(GLASS);
    rlDisableBackfaceCulling();
    rlDisableDepthMask();
    draw_quads(0);
    draw_quads(1);
    rlEnableDepthMask();
    rlEnableBackfaceCulling();
    EndMode3D();

    /* HUD: pozycje w 1/16 piksela, wycinek tekstury w 1/1024 jej wysokości */
    BeginMode2D(asm_view);
    for (const Sprite *s = asm_sprites; s < asm_sprites + asm_counts[2]; s++) {
        Texture2D t = tex[s->texture];
        float unit = (float)t.height / 1024.0f;
        Rectangle from = { 0, (float)s->top * unit, (float)t.width, (float)(s->bottom - s->top) * unit };
        Rectangle to = { (float)s->x / 16, (float)s->y / 16, (float)s->w / 16, (float)s->h / 16 };
        DrawTexturePro(t, from, to, (Vector2){ 0, 0 }, 0.0f, GetColor(s->color));
    }
    EndMode2D();
}

void gfx_end_frame(void)
{
    EndDrawing();
}

/* Pierwsze z asm_boxes na drodze promienia z kursora albo -1. Podana tablica zawęża
 * wybór do pól niezerowych, a promień przechodzi wtedy przez wszystko inne. */
static int pick_box(Vector2 mouse, const unsigned char *only)
{
    Ray ray = GetMouseRay(mouse, asm_camera);
    float nearest = 1000.0f;
    int box = -1;
    for (int i = 0; i < 3 * 64; i++) {
        if (only && !only[i % 64]) continue;
        RayCollision hit = GetRayCollisionBox(ray, asm_boxes[i]);
        if (hit.hit && hit.distance < nearest) {
            nearest = hit.distance;
            box = i;
        }
    }
    return box;
}

/* Pole pod kursorem albo -1. Czapka (ostatnie 64 pudełka) nie zasłania pola z runą. */
static int pick_cell(Vector2 mouse)
{
    int box = pick_box(mouse, NULL), target = box >= 2 * 64 ? pick_box(mouse, asm_get_moves_ptr()) : -1;
    if (target >= 0) box = target;
    return box < 0 ? -1 : box % 64;
}

/* 1 = było kliknięcie. *out_cell: 0..63 pole, 64+ przycisk (HIT_* w render.asm),
 * ujemne nic. *out_button: 1 = lewy, 2 = prawy, 0 = brak kliknięcia. */
int gfx_get_click(int *out_cell, int *out_button)
{
    Vector2 mouse = GetMousePosition();
    int buttons = IsMouseButtonDown(MOUSE_BUTTON_LEFT) | IsMouseButtonDown(MOUSE_BUTTON_RIGHT) << 1 |
                  IsMouseButtonDown(MOUSE_BUTTON_MIDDLE) << 2;
    *out_cell = asm_hit_test((int)mouse.x, (int)mouse.y);
    if (*out_cell == -1) *out_cell = pick_cell(mouse);
    *out_button = asm_input((int)mouse.x, (int)mouse.y, buttons, (int)(GetMouseWheelMove() * 120.0f), *out_cell);
    if (*out_button == 2 && *out_cell >= -1 && *out_cell < 64) { /* celu skilla nie zasłania nic */
        int target = pick_box(mouse, asm_get_skill_ptr());
        if (target >= 0) *out_cell = target % 64;
    }
    return *out_button != 0;
}
