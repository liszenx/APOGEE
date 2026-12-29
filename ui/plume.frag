// Exhaust plume (visualization of recorded thrust, not CFD). The cone is a unit mesh 1000 units long along -y;
// brightness follows uIntensity (recorded thrust / peak) and a value noise that flows with the replay clock.
VARYING vec3 vLocal;
VARYING vec3 vNormal;

float hash(vec3 p)
{
    p = fract(p * 0.3183099 + 0.1);
    p *= 17.0;
    return fract(p.x * p.y * p.z * (p.x + p.y + p.z));
}

float noise(vec3 x)
{
    vec3 i = floor(x);
    vec3 f = fract(x);
    f = f * f * (3.0 - 2.0 * f);
    return mix(mix(mix(hash(i), hash(i + vec3(1, 0, 0)), f.x),
                   mix(hash(i + vec3(0, 1, 0)), hash(i + vec3(1, 1, 0)), f.x), f.y),
               mix(mix(hash(i + vec3(0, 0, 1)), hash(i + vec3(1, 0, 1)), f.x),
                   mix(hash(i + vec3(0, 1, 1)), hash(i + vec3(1, 1, 1)), f.x), f.y), f.z);
}

void MAIN()
{
    float along = clamp(-vLocal.y / 1000.0, 0.0, 1.0);
    float facing = abs(dot(normalize(vNormal), normalize(CAMERA_DIRECTION)));
    vec3 p = vec3(vLocal.x / 1000.0 * 4.0, vLocal.y / 1000.0 * 7.0 + uTime * uFlow, vLocal.z / 1000.0 * 4.0);
    float turb = 0.0;
    float amp = 0.5;
    float freq = 1.0;
    for (int k = 0; k < 4; ++k) {
        if (k >= uOctaves)
            break;
        turb += amp * noise(p * freq);
        amp *= 0.5;
        freq *= 2.1;
    }
    vec3 hot = vec3(1.0, 0.96, 0.82);
    vec3 warm = vec3(1.0, 0.58, 0.16);
    vec3 cool = vec3(0.86, 0.22, 0.06);
    vec3 colour = mix(hot, warm, smoothstep(0.0, 0.3, along));
    colour = mix(colour, cool, smoothstep(0.3, 1.0, along));
    float a = sqrt(uIntensity) * uStrength * pow(facing, 0.9) * pow(1.0 - along, 1.1) * (0.6 + 0.9 * turb);
    a = clamp(a, 0.0, 1.0);
    // Premultiplied: uOver 0 adds light (dark backgrounds), 1 paints over (light backgrounds).
    FRAGCOLOR = vec4(colour * a, a * uOver);
}
