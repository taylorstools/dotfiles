#version 440
// Windows 11's acrylic, over an already blurred picture. Used as the
// layer.effect of the blur in Widgets/WallpaperBackdrop.qml. In order:
//   1. luminosity: the picture keeps its hue but takes the base colour's
//      brightness, so text reads the same over a bright sky and a dark one
//   2. tint: the hue is pulled towards the base colour's, muting it
//   3. fill: the base colour itself over that, as a panel's opacity would,
//      to darken what a lower luminosity lets through
//   4. grain: a little noise per pixel, which also hides banding
// 1 and 2 are the "luminosity" and "color" blend modes of the W3C
// compositing spec (setLum is its SetLum + ClipColor).
//
// Qt loads the compiled panel-acrylic.frag.qsb next to this. After editing, run:
//   nix shell nixpkgs#qt6.qtshadertools -c qsb --glsl "100 es,120,150" --hlsl 50 --msl 12 -o panel-acrylic.frag.qsb panel-acrylic.frag
layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;
layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    // All 0..1. The base colour's alpha isn't used.
    float luminosity;
    float tint;
    float grain;
    vec4 base;
    float fill;
};
layout(binding = 1) uniform sampler2D source;

float lum(vec3 c) {
    return dot(c, vec3(0.3, 0.59, 0.11));
}

vec3 setLum(vec3 c, float l) {
    c += l - lum(c);
    float low = min(c.r, min(c.g, c.b));
    float high = max(c.r, max(c.g, c.b));
    if (low < 0.0)
        c = l + (c - l) * l / (l - low);
    if (high > 1.0)
        c = l + (c - l) * (1.0 - l) / (high - l);
    return c;
}

// Dave Hoskins' hash12: no sin(), so it looks the same on every GPU.
float hash(vec2 p) {
    vec3 q = fract(vec3(p.xyx) * 0.1031);
    q += dot(q, q.yzx + 33.33);
    return fract((q.x + q.y) * q.z);
}

void main() {
    vec4 picture = texture(source, qt_TexCoord0);
    // Premultiplied, and see-through until the wallpaper has loaded.
    vec3 c = picture.rgb / max(picture.a, 0.001);
    c = mix(c, setLum(c, lum(base.rgb)), luminosity);
    c = mix(c, setLum(base.rgb, lum(c)), tint);
    c = mix(c, base.rgb, fill);
    c += (hash(gl_FragCoord.xy) - 0.5) * grain;
    fragColor = vec4(clamp(c, 0.0, 1.0), 1.0) * picture.a * qt_Opacity;
}
