// Exhaust plume (visualization of recorded thrust, not CFD): pass the unit-cone position and world normal on.
VARYING vec3 vLocal;
VARYING vec3 vNormal;
void MAIN()
{
    vLocal = VERTEX;
    vNormal = normalize(NORMAL_MATRIX * NORMAL);
    POSITION = MODELVIEWPROJECTION_MATRIX * vec4(VERTEX, 1.0);
}
