#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

// Fond « couleurs qui coulent », porté du moteur de fond d'AMLL (Apple Music-like Lyrics) :
// la pochette réduite à 32 × 32, déformée par une grille de 5 × 5 points, qui tourne lentement,
// zoome sur les basses et s'assombrit sur les bords.

static float2 amllGridAt(device const float *g, int count, int x, int y) {
    int k = (y * 5 + x) * 2;
    if (k + 1 >= count) return float2(0.0);
    return float2(g[k], g[k + 1]);
}

[[ stitchable ]] half4 amllFluid(float2 position, SwiftUI::Layer layer, float2 size, float angle, float volume,
                                 device const float *grid, int count) {
    // Comme AMLL en portrait : un carré de la hauteur de l'écran, centré.
    float side = max(size.y, 1.0);
    float2 uv = float2((position.x - size.x * 0.5) / side + 0.5, position.y / side);

    // Déformation douce par la grille (interpolation lissée entre les 4 points voisins).
    float2 gq = clamp(uv, 0.0, 1.0) * 4.0;
    int2 i0 = int2(min(floor(gq), float2(3.0)));
    float2 f = gq - float2(i0);
    f = f * f * (3.0 - 2.0 * f);
    float2 o00 = amllGridAt(grid, count, i0.x, i0.y);
    float2 o10 = amllGridAt(grid, count, i0.x + 1, i0.y);
    float2 o01 = amllGridAt(grid, count, i0.x, i0.y + 1);
    float2 o11 = amllGridAt(grid, count, i0.x + 1, i0.y + 1);
    float2 src = uv - mix(mix(o00, o10, f.x), mix(o01, o11, f.x), f.y);

    // Rotation autour de (0,2 ; 0,2) ramené au centre, et zoom avec le volume des basses (mesh.frag d'AMLL).
    float2 c = src - float2(0.2);
    float s = sin(angle), co = cos(angle);
    float2 r = float2(co * c.x - s * c.y, s * c.x + co * c.y);
    float2 fin = r * max(0.001, 1.0 - volume * 2.0) + float2(0.5);

    float2 p = clamp(fin, 0.0, 1.0) * size;
    p = clamp(p, float2(0.5), size - 0.5);
    half4 col = layer.sample(p);

    float alphaVolume = max(0.5, 1.0 - volume * 0.5);
    float3 rgb = float3(col.rgb) * alphaVolume;

    // Tramage contre les bandes de couleur.
    float n = fract(52.9829189 * fract(dot(position, float2(0.06711056, 0.00583715))));
    rgb += (n - 0.5) / 255.0;

    // Vignette : 60 % sur les bords, 100 % au centre.
    float d = distance(uv, float2(0.5));
    float vig = smoothstep(0.8, 0.3, d);
    rgb *= 0.6 + vig * 0.4;

    return half4(half3(rgb), 1.0h);
}
