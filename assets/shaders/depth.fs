#version 330
// Mapa cieni: głębokość rozpisana na trzy kanały zwykłej tekstury 8-bitowej.
out vec4 finalColor;

void main()
{
    vec3 parts = fract(gl_FragCoord.z * vec3(1.0, 255.0, 65025.0));
    parts.xy -= parts.yz / 255.0;
    finalColor = vec4(parts, 1.0);
}
