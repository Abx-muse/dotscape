// 第2パス: 景色を六角格子のドットに置き換える。明るさ = ドットの面積。

uniform sampler2D uTex;
uniform vec2  uVp;        // ビューポートの大きさ（px）
uniform vec2  uOrigin;    // ビューポートの左下（ウィンドウ内 px）
uniform float uPitch;     // ドット間隔（px）
uniform float uLod;       // 1 ドットぶんを平均するミップレベル
uniform float uExposure;
uniform float uGlow;
uniform int   uMono;

float hash21(vec2 p) { vec3 p3 = fract(vec3(p.xyx) * 0.1031); p3 += dot(p3, p3.yzx + 33.33); return fract((p3.x + p3.y) * p3.z); }

void main() {
    vec2 px = gl_FragCoord.xy - uOrigin;
    float P = uPitch, H = P * 0.8660254;
    vec2 o = vec2(0.5 * P, 0.5 * H);
    vec2 q = px - o;
    vec2 S = vec2(P, 2.0 * H);
    vec2 cA = floor(q / S + 0.5) * S;
    vec2 off = vec2(0.5 * P, H);
    vec2 cB = floor((q - off) / S + 0.5) * S + off;
    vec2 c = (dot(q - cA, q - cA) < dot(q - cB, q - cB)) ? cA : cB;
    float d = length(q - c);

    vec3 s = textureLod(uTex, (c + o) / uVp, uLod).rgb;
    float lum = dot(s, vec3(0.2126, 0.7152, 0.0722));
    float f = clamp(lum * uExposure, 0.0, 1.0);
    float rMax = 0.5 * P * 0.92;
    float rBase = 0.09 * P;
    float r = mix(rBase, rMax, sqrt(f));

    float m = max(max(s.r, s.g), s.b);
    vec3 hue = s / max(m, 1e-5);
    float val = mix(0.42, 1.0, pow(f, 0.6));
    vec3 dc = pow(hue, vec3(0.85)) * val;
    dc = mix(dc, vec3(1.0, 0.97, 0.92), clamp((lum * uExposure - 1.0) * 0.35, 0.0, 0.75));
    if (uMono == 1) dc = vec3(1.0, 0.94, 0.86) * val;
    dc = mix(vec3(0.055, 0.060, 0.085), dc, smoothstep(0.0, 0.04, f));

    float cov = clamp(r - d + 0.5, 0.0, 1.0);

    vec2 uv = px / uVp;
    vec3 bg = vec3(0.020, 0.022, 0.032) * (1.0 - 0.6 * dot(uv - 0.5, uv - 0.5));
    vec3 g = textureLod(uTex, uv, uLod + 2.0).rgb * 0.6 + textureLod(uTex, uv, uLod + 3.5).rgb * 0.4;
    if (uMono == 1) g = vec3(dot(g, vec3(0.2126, 0.7152, 0.0722))) * vec3(1.0, 0.94, 0.86);
    bg += g * uGlow;

    vec3 col = mix(bg, dc, cov);
    col += (hash21(gl_FragCoord.xy) - 0.5) / 255.0;
    fragColor = vec4(col, 1.0);
}
