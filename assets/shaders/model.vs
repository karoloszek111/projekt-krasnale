#version 330
// Wspólny dla modeli i mapy cieni. effect.xy wygina czapkę: im wyżej, tym mocniej.
in vec3 vertexPosition;
in vec2 vertexTexCoord;
in vec3 vertexNormal;
in vec4 vertexColor;

uniform mat4 mvp;
uniform mat4 matModel;
uniform mat4 matNormal;
uniform vec4 effect;

out vec3 worldPos;
out vec3 normal;
out vec2 uv;
out vec4 tint;

void main()
{
    vec3 p = vertexPosition;
    float hat = clamp((p.y - 1.0) / 0.8, 0.0, 1.0);
    p.xz += effect.xy * hat * hat;
    p.y -= dot(effect.xy, effect.xy) * hat * 0.5;

    worldPos = vec3(matModel * vec4(p, 1.0));
    normal = normalize(vec3(matNormal * vec4(vertexNormal, 0.0)));
    uv = vertexTexCoord;
    tint = vertexColor;
    gl_Position = mvp * vec4(p, 1.0);
}
