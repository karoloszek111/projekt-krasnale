#version 330
// Oświetlenie PBR: jedno ciepłe słońce z cieniem, światło otoczenia, ogniska oraz
// odbicie umownego pokoju, dzięki któremu złoto błyszczy bez mapy otoczenia.
in vec3 worldPos;
in vec3 normal;
in vec2 uv;
in vec4 tint;

uniform sampler2D texture0;     // kolor
uniform sampler2D metalMap;     // kanał B
uniform sampler2D roughMap;     // kanał G
uniform sampler2D emissionMap;
uniform sampler2D shadowMap;
uniform vec4 colDiffuse;

uniform mat4 lightVP;
uniform vec3 lightDir;
uniform vec3 viewPos;
uniform vec4 fires[4];          // xyz, w = siła
uniform vec4 effect;            // z = lód, w = blask

out vec4 finalColor;

const float PI = 3.14159265;
const vec3 SUN = vec3(1.0, 0.90, 0.74) * 3.7;
const vec3 SKY = vec3(0.34, 0.35, 0.42);
const vec3 GROUND = vec3(0.22, 0.15, 0.10);
const vec3 FIRE = vec3(1.0, 0.42, 0.10) * 5.0;

float storedDepth(vec2 at)
{
    return dot(texture(shadowMap, at).rgb, vec3(1.0, 1.0 / 255.0, 1.0 / 65025.0));
}

// 1 = pełne słońce. Szesnaście próbek obróconych szumem daje miękki brzeg cienia.
float sunlight(float NdotL)
{
    vec4 p = lightVP * vec4(worldPos, 1.0);
    vec3 at = p.xyz / p.w * 0.5 + 0.5;
    if (any(lessThan(at, vec3(0.0))) || any(greaterThan(at, vec3(1.0)))) return 1.0;
    float bias = mix(0.0030, 0.0008, NdotL);
    float angle = fract(52.9829189 * fract(dot(gl_FragCoord.xy, vec2(0.06711056, 0.00583715)))) * 2.0 * PI;
    float lit = 0.0;
    for (int i = 0; i < 16; i++) {
        float a = angle + float(i) * 2.3999632;
        float r = sqrt((float(i) + 0.5) / 16.0) * 3.2 / 2048.0;
        lit += step(at.z - bias, storedDepth(at.xy + vec2(cos(a), sin(a)) * r));
    }
    return lit / 16.0;
}

// GGX: rozbłysk jednego światła, już pomnożony przez N.L
float highlight(vec3 N, vec3 V, vec3 L, float rough)
{
    vec3 H = normalize(V + L);
    float a = rough * rough, a2 = a * a;
    float NdotH = max(dot(N, H), 0.0), NdotV = max(dot(N, V), 0.02), NdotL = max(dot(N, L), 0.0);
    float d = NdotH * NdotH * (a2 - 1.0) + 1.0;
    float k = (rough + 1.0) * (rough + 1.0) / 8.0;
    float shade = 1.0 / ((NdotV * (1.0 - k) + k) * (NdotL * (1.0 - k) + k));
    return a2 / (PI * d * d) * shade * 0.25 * NdotL;
}

// Umowny pokój: ciemny dół, ciepły sufit i dwa okna
vec3 room(vec3 R, float rough)
{
    vec3 light = mix(vec3(0.16, 0.09, 0.05), vec3(0.85, 0.78, 0.68), smoothstep(-0.3, 0.9, R.y));
    float sharp = mix(60.0, 4.0, rough);
    light += vec3(3.2, 2.8, 2.2) * pow(max(dot(R, normalize(vec3(-0.5, 0.55, 0.65))), 0.0), sharp);
    light += vec3(1.3, 1.5, 1.9) * pow(max(dot(R, normalize(vec3(0.75, 0.45, 0.2))), 0.0), sharp);
    return light;
}

void main()
{
    vec4 base = texture(texture0, uv) * colDiffuse;
    vec3 albedo = pow(base.rgb, vec3(2.2)) * tint.rgb;
    float metal = texture(metalMap, uv).b;
    float rough = clamp(texture(roughMap, uv).g, 0.12, 1.0);

    float ice = effect.z;
    float grey = dot(albedo, vec3(0.30, 0.59, 0.11));
    albedo = mix(albedo, vec3(0.30, 0.62, 0.90) * (0.35 + 1.1 * grey), 0.75 * ice);
    rough = mix(rough, 0.18, ice);

    vec3 N = normalize(normal);
    vec3 V = normalize(viewPos - worldPos);
    float NdotL = max(dot(N, lightDir), 0.0);
    float NdotV = max(dot(N, V), 0.0);
    float rim = pow(1.0 - NdotV, 4.0);
    vec3 F0 = mix(vec3(0.04), albedo, metal);
    vec3 diffuse = albedo * (1.0 - metal);

    float sun = NdotL > 0.0 ? sunlight(NdotL) : 0.0;
    vec3 color = SUN * sun * (diffuse / PI * NdotL + F0 * highlight(N, V, lightDir, rough));

    vec3 ambient = mix(GROUND, SKY, N.y * 0.5 + 0.5) * tint.rgb;
    color += diffuse * ambient;
    // odbicie zależy od gładkości, a filc ma jasny meszek na krawędziach
    vec3 F = F0 + (max(vec3(1.0 - rough), F0) - F0) * rim;
    color += F * room(reflect(-V, N), rough) * (1.0 - 0.55 * rough) * tint.rgb;
    color += diffuse * pow(1.0 - NdotV, 2.5) * smoothstep(0.55, 0.9, rough) * 0.55;

    for (int i = 0; i < 4; i++) {
        vec3 d = fires[i].xyz - worldPos;
        float reach = fires[i].w / (1.0 + 2.2 * dot(d, d));
        vec3 L = normalize(d);
        color += FIRE * reach * (diffuse / PI * max(dot(N, L) * 0.7 + 0.3, 0.0) + F0 * highlight(N, V, L, rough));
    }

    color += pow(texture(emissionMap, uv).rgb, vec3(2.2)) * 2.2 * (1.0 - ice);
    color += ice * rim * vec3(0.5, 0.8, 1.0);
    color += effect.w * vec3(1.0, 0.70, 0.18) * (0.35 + 1.6 * rim);

    // stół ginie w półmroku poza kręgiem światła
    color *= 1.0 - 0.88 * smoothstep(5.0, 14.0, length(worldPos.xz));

    color = color * (2.51 * color + 0.03) / (color * (2.43 * color + 0.59) + 0.14);
    finalColor = vec4(pow(clamp(color, 0.0, 1.0), vec3(1.0 / 2.2)), base.a);
}
