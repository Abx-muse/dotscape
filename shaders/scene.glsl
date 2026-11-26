// 第1パス: 景色そのものを低解像度のテクスチャに描く（明るさは HDR のまま）。
// 座標 p は画面の高さを 1 とした中心原点の座標。上が +y。

uniform vec2  uRes;     // 描き込み先テクスチャの大きさ
uniform float uAspect;
uniform float uTime;
uniform int   uSceneA;
uniform int   uSceneB;
uniform float uMix;
uniform float uCell;    // ドットの間隔（p 単位）

const float HF = 1.15;  // 焦点距離（画面の高さ基準）

float hash11(float n) { return fract(sin(n * 12.9898) * 43758.5453); }
float hash21(vec2 p) { vec3 p3 = fract(vec3(p.xyx) * 0.1031); p3 += dot(p3, p3.yzx + 33.33); return fract((p3.x + p3.y) * p3.z); }
vec2 hash22(vec2 p) { vec3 p3 = fract(vec3(p.xyx) * vec3(0.1031, 0.1030, 0.0973)); p3 += dot(p3, p3.yzx + 33.33); return fract((p3.xx + p3.yz) * p3.zy); }

float vnoise(vec2 p) {
    vec2 i = floor(p), f = fract(p);
    vec2 u = f * f * (3.0 - 2.0 * f);
    float a = hash21(i), b = hash21(i + vec2(1, 0)), c = hash21(i + vec2(0, 1)), d = hash21(i + vec2(1, 1));
    return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}
float fbm(vec2 p) {
    float s = 0.0, a = 0.5;
    for (int i = 0; i < 5; i++) { s += a * vnoise(p); p = p * 2.03 + 17.1; a *= 0.5; }
    return s;
}

// 幅 2hw の線を、幅 fw の画素で箱フィルタしたときの被覆率
float boxLine(float d, float hw, float fw) {
    float a = max(d - 0.5 * fw, -hw), b = min(d + 0.5 * fw, hw);
    return clamp((b - a) / fw, 0.0, 1.0);
}
// 周期 P・点灯長 D の破線を幅 fw でならした値
float pulseInt(float x, float P, float D) { float c = floor(x / P); return c * D + min(x - c * P, D); }
float pulseF(float x, float fw, float P, float D) {
    fw = max(fw, 1e-3);
    return (pulseInt(x + 0.5 * fw, P, D) - pulseInt(x - 0.5 * fw, P, D)) / fw;
}

// 光の点。小さすぎるとドットの間でちらつくので、ドット間隔より小さくしない
float blob(vec2 d, float r) { r = max(r, uCell * 0.7); return exp(-dot(d, d) / (r * r)); }

// 星（画面に固定した格子に散らす）
vec3 stars(vec2 q, float t, float amount) {
    float cs = uCell * 2.4;
    vec2 id = floor(q / cs);
    float h = hash21(id);
    if (h < 0.88) return vec3(0.0);
    vec2 c = (id + 0.5 + (hash22(id) - 0.5) * 0.5) * cs;
    float tw = 0.6 + 0.4 * sin(t * (0.6 + 2.2 * hash11(h * 91.0)) + h * 40.0);
    vec3 tint = mix(vec3(0.75, 0.82, 1.0), vec3(1.0, 0.86, 0.7), step(0.96, h));
    return tint * blob(q - c, uCell * 0.4) * (h - 0.88) * 5.0 * tw * amount;
}

// ------------------------------------------------------------------
// 高速道路（dusk = 0 夜 / 1 夕暮れ）
// ------------------------------------------------------------------
vec3 highway(vec2 p, float t, float dusk) {
    float px = 1.0 / uRes.y;
    float v = 26.0;                    // 約 94 km/h
    float s = t * v;                   // 走った距離
    const float A1 = 0.00055, W1 = 0.0009, A2 = 0.00028, W2 = 0.00031;
    float k = A1 * sin(s * W1) + A2 * sin(s * W2 + 1.7);            // 道の曲がり
    float yaw = -(A1 / W1) * cos(s * W1) - (A2 / W2) * cos(s * W2 + 1.7); // 進行方向
    float hy = 0.07 + 0.0012 * sin(t * 1.31) + 0.0007 * sin(t * 3.07);    // 地平線（少し揺れる）
    float camH = 1.25;
    float sx = p.x, sy = p.y;
    float e = sy - hy;
    vec3 col;

    // 空
    vec3 nightSky = mix(vec3(0.030, 0.033, 0.060), vec3(0.004, 0.005, 0.013), smoothstep(0.0, 0.22, e));
    nightSky += vec3(0.22, 0.11, 0.045) * exp(-max(e, 0.0) / 0.025) * 0.45;
    vec3 duskSky = mix(vec3(1.00, 0.48, 0.20), vec3(0.62, 0.26, 0.30), smoothstep(0.0, 0.10, e));
    duskSky = mix(duskSky, vec3(0.20, 0.14, 0.30), smoothstep(0.07, 0.24, e));
    duskSky = mix(duskSky, vec3(0.05, 0.06, 0.15), smoothstep(0.20, 0.50, e));
    duskSky *= 0.50;
    vec3 sky = mix(nightSky, duskSky, dusk);

    float a = sx / HF + yaw;   // この列が向いている方角（遠景は道の曲がりに合わせて流れる）
    float ridge = hy + 0.010 + 0.042 * fbm(vec2(a * 2.2, 1.3)) * (0.45 + 0.55 * fbm(vec2(a * 0.6, 7.1)));
    float nearHill = hy + 0.004 + 0.012 * fbm(vec2(a * 7.0, 4.7));

    if (sy >= hy) {
        col = sky + stars(vec2(a * HF, sy), t, (1.0 - dusk) * smoothstep(0.05, 0.20, e));
        if (sy < ridge) col = mix(vec3(0.010, 0.011, 0.020), vec3(0.075, 0.045, 0.080), dusk);
        if (sy < nearHill) col = mix(vec3(0.006, 0.007, 0.012), vec3(0.040, 0.025, 0.050), dusk);
    } else {
        // 路面
        float z = camH * HF / (hy - sy);
        float xr = sx * z / HF - 0.5 * k * z * z;
        float fw = z / HF * px;
        float dz = z * z / (camH * HF) * px;
        float onRoad = boxLine(xr - 1.35, 4.95, fw);
        vec3 g = mix(vec3(0.004, 0.005, 0.008), vec3(0.011, 0.011, 0.015), onRoad);
        g += onRoad * mix(vec3(0.020, 0.014, 0.012), vec3(0.30, 0.14, 0.07), dusk) * smoothstep(60.0, 700.0, z) * 0.6;
        float hl = exp(-pow(xr / (1.5 + z * 0.05), 2.0)) * smoothstep(2.0, 8.0, z) * exp(-z / 30.0);
        g += vec3(1.0, 0.90, 0.74) * hl * 0.07 * onRoad;
        float pool = 0.0;
        for (int side = 0; side < 2; side++) {
            float lp = mod(s + float(side) * 25.0, 50.0);
            float ni = floor((z + lp) / 50.0 + 0.5);
            float lx = side == 0 ? 4.6 : -3.4;
            for (int j = -1; j <= 1; j++) {
                float zn = (ni + float(j)) * 50.0 - lp;
                pool += exp(-pow((z - zn) / 12.0, 2.0) - pow((xr - lx) / 5.0, 2.0));
            }
        }
        g += vec3(1.0, 0.55, 0.18) * pool * 0.035 * onRoad * exp(-z / 500.0);
        float lb = 0.03 + 0.42 * exp(-z / 38.0) + pool * 0.2;
        float lines = boxLine(xr + 1.8, 0.06, fw) + boxLine(xr - 5.4, 0.06, fw)
                    + boxLine(xr - 1.8, 0.06, fw) * pulseF(z + mod(s, 20.0), dz, 20.0, 8.0);
        g += vec3(0.92, 0.92, 0.86) * lines * lb;
        col = g;
    }

    // 遠くの町の灯り（地平線のあたり）
    {
        float cs = uCell * 1.3;
        vec2 q = vec2(a * HF, sy - hy);
        vec2 id = floor(q / cs);
        if (id.y >= -2.0 && id.y <= 2.0) {
            float h = hash21(id + 31.0);
            if (h > 0.72) {
                vec2 c = (id + 0.5 + (hash22(id + 7.0) - 0.5) * 0.6) * cs;
                float tw = 0.8 + 0.2 * sin(t * 3.0 * hash11(h * 13.0) + h * 60.0);
                vec3 lc = mix(vec3(1.0, 0.62, 0.30), vec3(0.85, 0.90, 1.0), step(0.93, h));
                col += lc * blob(q - c, uCell * 0.35) * 0.55 * (h - 0.72) * 3.6 * tw;
            }
        }
    }

    float below = step(sy, hy);

    // ナトリウム灯（左右に互い違い）
    vec3 sod = vec3(1.0, 0.56, 0.20);
    for (int side = 0; side < 2; side++) {
        float lpS = mod(s + float(side) * 25.0, 50.0);
        float lx = side == 0 ? 4.6 : -3.4;   // 灯具の位置（支柱から道路側へ張り出し）
        for (int n = 0; n < 20; n++) {
            float zn = max(float(n) * 50.0 + 50.0 - lpS, 0.5);
            float cx = 0.5 * k * zn * zn;
            vec2 L = vec2((lx + cx) * HF / zn, hy + (9.0 - camH) * HF / zn);
            float I = 1.9 / (1.0 + zn / 80.0) * exp(-zn / 650.0);
            col += sod * I * blob(p - L, 0.32 * HF / zn);
            col += sod * I * 0.07 * blob(p - L, min(2.0 * HF / zn, 0.08) + uCell * 1.5);
            float gy = hy - camH * HF / zn;
            float my = hy - (9.0 + camH) * HF / zn;
            float w = max(0.4 * HF / zn, uCell * 0.6);
            float ry = (sy - my) / max((gy - my) * 0.55, uCell);
            col += sod * I * 0.05 * exp(-pow((sx - L.x) / w, 2.0) - ry * ry) * below;
        }
    }

    // ガードレールの反射板（左は白、右は橙）
    float dp = mod(s, 20.0);
    for (int n = 0; n < 30; n++) {
        float zn = max(float(n) * 20.0 + 20.0 - dp, 0.5);
        float cx = 0.5 * k * zn * zn;
        float I = 0.75 * exp(-zn / 80.0) + 0.02 * exp(-zn / 400.0);
        float yy = hy + (0.9 - camH) * HF / zn;
        col += vec3(0.85, 0.92, 1.0) * I * blob(p - vec2((-3.8 + cx) * HF / zn, yy), 0.07 * HF / zn);
        col += vec3(1.0, 0.50, 0.12) * I * blob(p - vec2((6.2 + cx) * HF / zn, yy), 0.07 * HF / zn);
    }

    // 前を走る車のテールランプ
    vec3 red = vec3(1.0, 0.06, 0.04);
    for (int i = 0; i < 5; i++) {
        float lane = (i == 2 || i == 3) ? 3.6 : 0.0;
        float zc;
        if (i == 0) zc = 75.0 + 28.0 * sin(t * 0.050);
        else if (i == 1) zc = 190.0 + 45.0 * sin(t * 0.031 + 1.0);
        else if (i == 2) zc = mod(t * 2.6 + 40.0, 420.0) - 20.0;
        else if (i == 3) zc = 300.0 + 70.0 * sin(t * 0.021 + 2.0);
        else zc = 470.0 + 60.0 * sin(t * 0.016 + 4.0);
        if (zc < 3.0) continue;
        float cx = 0.5 * k * zc * zc;
        float brake = (i == 0) ? smoothstep(-0.2, -0.7, cos(t * 0.050)) : 0.0;
        float I = (1.3 + 1.4 * brake) / (1.0 + zc / 110.0);
        float yy = hy + (0.85 - camH) * HF / zc;
        float gy = hy - camH * HF / zc;
        float my = hy - (0.85 + camH) * HF / zc;
        for (int sg = -1; sg <= 1; sg += 2) {
            vec2 L = vec2((lane + cx + 0.72 * float(sg)) * HF / zc, yy);
            col += red * I * blob(p - L, 0.10 * HF / zc);
            col += red * I * 0.12 * blob(p - L, 0.7 * HF / zc + uCell);
            float w = max(0.12 * HF / zc, uCell * 0.5);
            float ry = (sy - my) / max((gy - my) * 2.5, uCell);
            col += red * I * 0.18 * exp(-pow((sx - L.x) / w, 2.0) - ry * ry) * below;
        }
    }

    // 対向車のヘッドライト
    vec3 wh = vec3(1.0, 0.92, 0.78);
    for (int i = 0; i < 4; i++) {
        float fi = float(i);
        float lane = (i == 0 || i == 2) ? 9.8 : 13.4;
        float zc = 760.0 - mod(t * 52.0 + fi * 197.0 + hash11(fi + 3.0) * 60.0, 800.0);
        if (zc < 2.0) continue;
        float cx = 0.5 * k * zc * zc;
        float I = 1.0 / (1.0 + zc / 70.0);
        float yy = hy + (0.7 - camH) * HF / zc;
        float gy = hy - camH * HF / zc;
        float my = hy - (0.7 + camH) * HF / zc;
        for (int sg = -1; sg <= 1; sg += 2) {
            vec2 L = vec2((lane + cx + 0.75 * float(sg)) * HF / zc, yy);
            col += wh * I * blob(p - L, 0.12 * HF / zc);
            col += wh * I * 0.15 * blob(p - L, 1.2 * HF / zc + uCell * 1.2);
            float w = max(0.15 * HF / zc, uCell * 0.5);
            float ry = (sy - my) / max((gy - my) * 2.5, uCell);
            col += wh * I * 0.12 * exp(-pow((sx - L.x) / w, 2.0) - ry * ry) * below;
        }
    }
    return col;
}

// ------------------------------------------------------------------
// 海（night = 0 夕方 / 1 夜）
// ------------------------------------------------------------------
vec3 seaSkyGrad(float e, float sx, float night, vec2 L) {
    vec3 ev = mix(vec3(1.00, 0.55, 0.26), vec3(0.95, 0.36, 0.32), smoothstep(0.0, 0.07, e));
    ev = mix(ev, vec3(0.52, 0.20, 0.40), smoothstep(0.05, 0.17, e));
    ev = mix(ev, vec3(0.17, 0.11, 0.30), smoothstep(0.15, 0.33, e));
    ev = mix(ev, vec3(0.04, 0.04, 0.12), smoothstep(0.30, 0.60, e));
    ev *= 0.48;
    ev += vec3(1.0, 0.55, 0.25) * exp(-e / 0.035) * exp(-abs(sx - L.x) / 0.5) * 0.45;
    vec3 ni = mix(vec3(0.085, 0.100, 0.175), vec3(0.020, 0.028, 0.062), smoothstep(0.0, 0.09, e));
    ni = mix(ni, vec3(0.0025, 0.004, 0.011), smoothstep(0.06, 0.30, e));
    return mix(ev, ni, night);
}

float islandH(float sx, float ic, float iw) {
    float ix = abs(sx - ic) / iw;
    float body = pow(max(0.0, 1.0 - pow(ix, 1.6)), 0.8);
    float peak = exp(-pow((sx - ic + iw * 0.25) / (iw * 0.35), 2.0));
    return body * (0.030 + 0.050 * peak + 0.014 * fbm(vec2(sx * 6.0, 2.0)));
}

vec3 sea(vec2 p, float t, float night) {
    float px = 1.0 / uRes.y;
    float hy = -0.03;
    float sx = p.x, sy = p.y, e = sy - hy;
    vec2 L = mix(vec2(0.24 * uAspect, hy + 0.010), vec2(-0.20 * uAspect, hy + 0.30), night);
    float Lr = mix(0.034, 0.026, night);
    vec3 Lc = mix(vec3(1.0, 0.80, 0.52), vec3(0.92, 0.95, 1.0), night);
    float ic = mix(-0.40, 0.34, night) * uAspect, iw = 0.34;
    vec3 col;

    if (sy >= hy) {
        col = seaSkyGrad(e, sx, night, L);
        float d = length(p - L);
        col += mix(vec3(1.0, 0.58, 0.28) * (0.9 * exp(-d / 0.045) + 0.30 * exp(-d / 0.20)),
                   vec3(0.55, 0.65, 0.90) * (0.40 * exp(-d / 0.05) + 0.12 * exp(-d / 0.25)), night);
        float disk = smoothstep(Lr + px * 1.5, Lr - px * 1.5, d);
        float mare = mix(1.0, 0.80 + 0.25 * fbm((p - L) * 55.0), night);
        col = mix(col, Lc * mix(5.0, 2.6, night) * mare, disk);
        // 雲
        float n = fbm(vec2(sx * 1.1 + t * 0.0045, e * 8.5 + 3.0));
        float band = smoothstep(0.035, 0.09, e) * (1.0 - smoothstep(0.26, 0.42, e));
        float cm = smoothstep(0.44, 0.64, n) * band;
        float lit = exp(-abs(sx - L.x) / 0.75) * smoothstep(0.32, 0.04, e);
        vec3 cEv = mix(vec3(0.14, 0.07, 0.17), vec3(1.05, 0.50, 0.40), lit);
        vec3 cNi = mix(vec3(0.020, 0.026, 0.050), vec3(0.16, 0.19, 0.28), exp(-d / 0.30));
        col = mix(col, mix(cEv, cNi, night), cm * mix(0.85, 0.6, night));
        col += stars(p, t, night * (1.0 - cm) * smoothstep(0.03, 0.15, e) * smoothstep(0.05, 0.12, d));
        // 島
        if (sy < hy + islandH(sx, ic, iw)) col = mix(vec3(0.065, 0.032, 0.055), vec3(0.005, 0.007, 0.014), night);
    } else {
        float dpth = hy - sy;
        float camH = 4.0;
        float z = camH * HF / dpth;
        float xw = sx * z / HF;
        float fw = z / HF * px, dz = z * z / (camH * HF) * px;
        float foot = max(fw, dz);
        float fres = 0.22 + 0.60 * exp(-dpth / 0.06);
        vec3 base = mix(vec3(0.030, 0.016, 0.035), vec3(0.003, 0.006, 0.016), night);
        col = base + seaSkyGrad(dpth * 1.3, sx, night, L) * fres;
        // うねり
        float wv = sin(z * 0.9 + xw * 0.22 - t * 1.4 + 2.5 * vnoise(vec2(xw * 0.12, z * 0.12 + t * 0.05)));
        float wv2 = sin(z * 2.3 - xw * 0.5 - t * 2.1 + 1.7 * vnoise(vec2(xw * 0.3, z * 0.3)));
        col *= 1.0 + (0.28 * wv + 0.15 * wv2) * exp(-foot * 1.5);
        // 光の道（きらめき）
        float w = 0.010 + 0.30 * dpth;
        float env = exp(-pow((sx - L.x) / w, 2.0));
        float sp = sin(xw * 2.1 + z * 0.8 - t * 1.7) * sin(xw * 1.25 - z * 1.6 + t * 1.1) * sin(z * 2.7 + xw * 0.35 - t * 2.4);
        sp = pow(max(sp, 0.0), 3.0);
        sp = mix(sp, 0.06, smoothstep(0.12, 0.9, foot));
        float I = mix(1.9, 1.1, night);
        col += Lc * I * env * (0.10 + 3.2 * sp);
        col += Lc * I * 0.35 * exp(-pow((sx - L.x) / (w * 0.6 + 0.004), 2.0)) * exp(-dpth / 0.012);
    }

    // 夜: 島の町の灯り・灯台
    if (night > 0.01) {
        float cs = uCell * 1.15;
        float idx = floor(sx / cs);
        for (int j = -1; j <= 1; j++) {
            float id = idx + float(j);
            float h = hash11(id * 1.37 + 5.0);
            if (h < 0.50) continue;
            float cxl = (id + 0.5 + (hash11(id * 3.1) - 0.5) * 0.5) * cs;
            float top = islandH(cxl, ic, iw);
            if (top < 0.006) continue;
            float ly = hy + 0.003 + hash11(id * 7.7) * top * 0.55;
            vec3 lc = mix(vec3(1.0, 0.66, 0.32), vec3(0.9, 0.92, 1.0), step(0.9, h));
            float I = 0.5 * (h - 0.5) * 2.0 * night;
            col += lc * I * blob(p - vec2(cxl, ly), uCell * 0.3);
            float ry = (hy - sy) / 0.035;
            col += lc * I * 0.35 * exp(-pow((sx - cxl) / (uCell * 0.45), 2.0)) * exp(-ry * ry) * step(sy, hy)
                 * (0.7 + 0.3 * sin(sy * 900.0 - t * 3.0 + id));
        }
        vec2 LH = vec2(ic + iw * 0.78, hy + 0.012);
        float beam = 0.12 + 1.6 * pow(max(0.0, cos(t * 0.9)), 24.0);
        vec3 lhc = vec3(1.0, 0.9, 0.7) * beam * night;
        col += lhc * blob(p - LH, uCell * 0.4) + lhc * 0.15 * blob(p - LH, uCell * 3.0);
        float ry = (hy - sy) / 0.05;
        col += lhc * 0.3 * exp(-pow((sx - LH.x) / (uCell * 0.5), 2.0)) * exp(-ry * ry) * step(sy, hy);
    }
    return col;
}


// ------------------------------------------------------------------
// トンネル（天井の両肩にナトリウム灯が並ぶ。断面は面取りした箱）
// ------------------------------------------------------------------
vec3 tunnel(vec2 p, float t) {
    float px = 1.0 / uRes.y;
    float v = 24.0, s = t * v;
    float hy = 0.03 + 0.0012 * sin(t * 1.31) + 0.0007 * sin(t * 3.07);
    float sway = 0.035 * sin(t * 0.043) + 0.015 * sin(t * 0.11 + 1.0);   // ゆるいカーブ
    float sx = p.x - sway, sy = p.y;
    float camH = 1.25;
    const float XL = -3.3, XR = 6.9, H = 6.4, CH = 1.9;
    vec3 sod = vec3(1.0, 0.55, 0.18);

    float dx = sx / HF, dy = (sy - hy) / HF;
    float z = 1e5, d0 = 1.0;
    int surf = -1;
    if (dy < 0.0) { float zz = -camH / dy; if (zz < z) { z = zz; surf = 0; d0 = camH; } }
    if (dy > 0.0) { float zz = (H - camH) / dy; if (zz < z) { z = zz; surf = 1; d0 = H - camH; } }
    if (dx < 0.0) { float zz = XL / dx; if (zz < z) { z = zz; surf = 2; d0 = -XL; } }
    if (dx > 0.0) { float zz = XR / dx; if (zz < z) { z = zz; surf = 3; d0 = XR; } }
    float cR = XR + H - CH - camH, cL = -XL + H - CH - camH;
    if (dx + dy > 0.0) { float zz = cR / (dx + dy); if (zz < z) { z = zz; surf = 4; d0 = cR * 0.7071; } }
    if (-dx + dy > 0.0) { float zz = cL / (-dx + dy); if (zz < z) { z = zz; surf = 5; d0 = cL * 0.7071; } }

    float wx = dx * z, wy = camH + dy * z;
    float wz = z + s;                                // トンネルに沿った位置（手前へ流れる）
    float dz = z * z * px / (HF * d0);               // 1画素が覆う奥行き
    float fc = z * px / HF * 1.5;                    // 1画素が覆う断面方向の幅
    float pool = 0.75 + 0.25 * cos(6.2832 * wz / 4.0) * exp(-dz);

    vec3 col;
    if (surf == 0) {
        // 路面
        vec3 g = vec3(0.006, 0.006, 0.007) + sod * 0.008 * pool;
        float hl = exp(-pow(wx / (1.4 + z * 0.05), 2.0)) * smoothstep(2.0, 8.0, z) * exp(-z / 28.0);
        g += vec3(1.0, 0.9, 0.75) * hl * 0.06;
        float lb = 0.05 + 0.40 * exp(-z / 38.0);
        g += vec3(0.92, 0.92, 0.86) * (boxLine(wx + 1.8, 0.07, fc) + boxLine(wx - 5.4, 0.07, fc)) * lb;
        g += vec3(1.0, 0.70, 0.15) * boxLine(wx - 1.8, 0.07, fc) * lb * 1.1;   // 車線変更禁止の黄色い線
        // 路面に映る灯りの帯
        g += sod * 0.025 * (exp(-pow((wx - (XR - CH * 0.5)) / 2.2, 2.0)) + exp(-pow((wx - (XL + CH * 0.5)) / 2.2, 2.0))) * pool;
        col = g;
    } else if (surf == 2 || surf == 3) {
        // 壁: 1〜4m はタイルで明るく、継ぎ目が縦に流れる
        float tile = smoothstep(0.9, 1.05, wy) * (1.0 - smoothstep(3.9, 4.05, wy));
        float seam = pulseF(wz, dz, 2.5, 0.12);
        float albedo = mix(0.32, 1.0, tile) * (1.0 - 0.6 * seam * tile);
        float up = 0.55 + 0.45 * smoothstep(0.0, H, wy);
        col = sod * 0.15 * albedo * up * pool * (0.55 + 0.45 * exp(-z / 120.0));
        col += vec3(0.9, 0.9, 0.85) * boxLine(wy - 0.95, 0.06, fc) * 0.05;  // 腰の白い帯
        // 非常口（左・緑）と消火栓の赤ランプ（右）
        float e = mod(wz + (surf == 2 ? 0.0 : 25.0), 50.0) - 25.0;
        float rr = max(0.28, dz * 0.7);
        if (surf == 2) col += vec3(0.15, 1.0, 0.45) * 0.9 * exp(-(e * e + pow((wy - 2.6) * 1.6, 2.0)) / (rr * rr)) * (0.28 / rr);
        else col += vec3(1.0, 0.12, 0.08) * 0.9 * exp(-(e * e + pow(wy - 1.2, 2.0)) / (rr * rr)) * (0.28 / rr);
    } else if (surf == 1) {
        col = sod * 0.022 * pool;
        // ジェットファン（100m おきの黒い影）
        float jf = pulseF(wz + 40.0, dz, 100.0, 5.0) * boxLine(wx - 1.8, 1.2, fc);
        col *= 1.0 - 0.8 * jf;
    } else {
        // 面取り部（照明が付いている所）
        float u = (surf == 4) ? (wx - (XR - CH * 0.5)) : (wx - (XL + CH * 0.5));
        u *= 1.4142;
        float lamp = boxLine(u, 0.20, fc) * pulseF(wz, dz, 4.0, 1.6);
        col = sod * 0.07 * pool + sod * 3.2 * lamp + vec3(1.0, 0.8, 0.6) * 1.5 * lamp * exp(-z / 40.0);
    }
    // 排気のもや（遠くほど橙に霞む）
    float fog = 1.0 - exp(-z / 260.0);
    col = mix(col, sod * 0.13, fog);

    // 手前の灯具のまぶしさ
    float lp = mod(s, 4.0);
    for (int side = 0; side < 2; side++) {
        float lx = side == 0 ? XR - CH * 0.5 : XL + CH * 0.5;
        for (int n = 0; n < 24; n++) {
            float zn = float(n) * 4.0 + 4.0 - lp + 0.8;
            vec2 L = vec2(lx * HF / zn + sway, hy + (H - CH * 0.5 - camH) * HF / zn);
            col += sod * (0.22 / (1.0 + zn / 25.0)) * blob(p - L, min(1.2 * HF / zn, 0.12));
        }
    }

    // 前の車のテールランプ（路面に映り込む）
    vec3 red = vec3(1.0, 0.06, 0.04);
    float below = step(sy, hy);
    for (int i = 0; i < 4; i++) {
        float lane = (i == 1 || i == 3) ? 3.6 : 0.0;
        float zc;
        if (i == 0) zc = 60.0 + 22.0 * sin(t * 0.047);
        else if (i == 1) zc = mod(t * 2.2 + 70.0, 380.0) - 15.0;
        else if (i == 2) zc = 170.0 + 40.0 * sin(t * 0.029 + 1.3);
        else zc = 280.0 + 60.0 * sin(t * 0.019 + 3.0);
        if (zc < 3.0) continue;
        float brake = (i == 0) ? smoothstep(-0.2, -0.7, cos(t * 0.047)) : 0.0;
        float I = (1.2 + 1.3 * brake) / (1.0 + zc / 90.0) * (0.35 + 0.65 * exp(-zc / 300.0));
        float yy = hy + (0.85 - camH) * HF / zc;
        float gy = hy - camH * HF / zc;
        float my = hy - (0.85 + camH) * HF / zc;
        for (int sg = -1; sg <= 1; sg += 2) {
            vec2 L = vec2((lane + 0.72 * float(sg)) * HF / zc + sway, yy);
            col += red * I * blob(p - L, 0.10 * HF / zc);
            col += red * I * 0.12 * blob(p - L, 0.7 * HF / zc + uCell);
            float w = max(0.12 * HF / zc, uCell * 0.5);
            float ry = (sy - my) / max((gy - my) * 2.0, uCell);
            col += red * I * 0.25 * exp(-pow((p.x - L.x) / w, 2.0) - ry * ry) * below;
        }
    }
    return col;
}

// ------------------------------------------------------------------
// 夜の電車の窓（横に流れる街の灯り。近いものほど速い）
// ------------------------------------------------------------------
float rrect(vec2 q, vec2 b, float r) { vec2 d = abs(q) - b + r; return length(max(d, 0.0)) + min(max(d.x, d.y), 0.0) - r; }

vec3 train(vec2 p, float t) {
    float px = 1.0 / uRes.y;
    // レールの継ぎ目でかすかに揺れる
    float joint = fract(t / 0.82);
    float bob = 0.0016 * exp(-joint * 9.0) * sin(joint * 40.0) + 0.0008 * sin(t * 1.7);
    vec2 q = vec2(p.x, p.y + bob);
    float hy = -0.13;
    float e = q.y - hy;

    // 空（街明かりでほんのり赤紫）
    vec3 col = mix(vec3(0.13, 0.068, 0.10), vec3(0.008, 0.010, 0.024), smoothstep(0.0, 0.42, e));

    // 遠くのビル群（ゆっくり）
    float xf = q.x + t * 0.012;
    float cw = 1.0 / 26.0;
    float bf = floor(xf / cw);
    float hfar = hy + 0.02 + 0.10 * pow(hash11(bf * 1.7 + 3.0), 2.2);
    if (hash11(bf * 5.3) > 0.965) hfar += 0.07;
    if (q.y < hfar) {
        col = vec3(0.030, 0.024, 0.040);
        vec2 g = vec2(xf, q.y) / (uCell * 1.15);
        vec2 id = floor(g);
        float h = hash21(id + 11.0);
        if (h > 0.80) {
            vec2 c = (id + 0.5) * uCell * 1.15;
            col += mix(vec3(1.0, 0.72, 0.42), vec3(0.80, 0.88, 1.0), step(0.93, h)) * 0.22 * blob(vec2(xf, q.y) - c, uCell * 0.3);
        }
    }
    // 鉄塔の赤い航空灯
    for (int j = -1; j <= 1; j++) {
        float b = bf + float(j);
        if (hash11(b * 5.3) > 0.965) {
            float top = hy + 0.02 + 0.10 * pow(hash11(b * 1.7 + 3.0), 2.2) + 0.07;
            vec2 L = vec2((b + 0.5) * cw, top + 0.004);
            float blink = 0.25 + 0.75 * smoothstep(0.6, 1.0, sin(t * 2.2 + b));
            col += vec3(1.0, 0.08, 0.05) * blink * 0.9 * blob(vec2(xf, q.y) - L, uCell * 0.4);
        }
    }

    // 中くらいのビル（窓の灯り）
    float xm = q.x + t * 0.085;
    float cwm = 0.19;
    float bm = floor(xm / cwm);
    float lx = fract(xm / cwm) * cwm;
    float wb = cwm * (0.62 + 0.3 * hash11(bm * 2.3));
    float hm = hy + 0.08 + 0.30 * pow(hash11(bm * 7.1 + 1.0), 1.4);
    if (lx < wb && q.y < hm) {
        col = vec3(0.036, 0.030, 0.042);
        vec2 cell = vec2(0.034, 0.046);
        vec2 wq = vec2(lx, q.y - hy) / cell;
        vec2 wid = floor(wq);
        vec2 wf = fract(wq) - 0.5;
        float lit = hash21(wid + bm * 13.0);
        float on = step(0.58, lit);
        float aa = uCell * 0.35 / cell.x;
        float win = smoothstep(0.30 + aa, 0.30 - aa, abs(wf.x)) * smoothstep(0.26 + aa, 0.26 - aa, abs(wf.y));
        vec3 wc = lit > 0.85 ? vec3(0.78, 0.92, 1.0) : (lit > 0.78 ? vec3(0.85, 1.0, 0.85) : vec3(1.0, 0.74, 0.42));
        if (lx < wb - 0.008 && q.y < hm - 0.012) col += wc * win * on * 0.50;
    }

    // 下を走る道路: 街灯と車のライト（横に伸びる）
    float roadY = hy - 0.11;
    float xs = q.x + t * 0.30;
    float sp = 0.20;
    float si = floor(xs / sp);
    for (int j = -1; j <= 1; j++) {
        float c = (si + float(j) + 0.5) * sp;
        vec2 d = vec2(xs - c, q.y - (roadY + 0.075));
        col += vec3(1.0, 0.56, 0.20) * 0.9 * exp(-d.x * d.x / pow(uCell * 0.6 + 0.012, 2.0) - d.y * d.y / pow(uCell * 0.7, 2.0));
        col += vec3(1.0, 0.56, 0.20) * 0.06 * exp(-pow((xs - c) / 0.07, 2.0) - pow((q.y - roadY) / 0.02, 2.0));
    }
    for (int i = 0; i < 6; i++) {
        float fi = float(i);
        float dir = (i < 3) ? 1.0 : -1.0;
        float vx = 0.30 + dir * (0.10 + 0.05 * hash11(fi));   // 電車から見た相対速度
        float cx = mod(fi * 0.53 - t * vx, 3.2) - 1.6;
        float cy = roadY + (dir > 0.0 ? 0.004 : -0.006);
        vec2 d = vec2(q.x - cx, q.y - cy);
        vec3 lc = dir > 0.0 ? vec3(1.0, 0.08, 0.05) : vec3(1.0, 0.92, 0.78);
        col += lc * 0.7 * exp(-d.x * d.x / (0.035 * 0.035) - d.y * d.y / pow(uCell * 0.6, 2.0));
    }
    if (q.y < roadY - 0.02) col = mix(col, vec3(0.010, 0.008, 0.012), 0.8);

    // すぐ横を飛んでいく柵と架線柱（ぶれて半透明の影）
    float fence = pulseF(q.x + t * 1.3, uCell * 1.2 + 0.02, 0.06, 0.012);
    if (q.y < roadY - 0.03) col *= 1.0 - 0.35 * fence;
    float pole = pulseF(q.x + t * 2.4, 0.09, 1.9, 0.035);
    col *= 1.0 - 0.85 * pole;

    // 窓ガラスに映る車内の蛍光灯
    col += vec3(0.75, 0.85, 0.80) * 0.045 * exp(-pow((q.y - 0.36) / 0.010, 2.0)) * smoothstep(0.6, 0.0, abs(q.x) / uAspect);
    col += vec3(0.75, 0.85, 0.80) * 0.010;

    // 窓枠
    vec2 hb = vec2(uAspect * 0.5 - 0.07, 0.5 - 0.075);
    float dw = rrect(p, hb, 0.06);
    float inside = smoothstep(px * 1.5, -px * 1.5, dw);
    vec3 wall = vec3(0.042, 0.040, 0.046) * (0.75 + 0.5 * (p.y + 0.5));
    wall += vec3(0.30, 0.30, 0.28) * 0.40 * exp(-pow((dw - 0.012) / 0.004, 2.0));
    return mix(wall, col, inside);
}

// ------------------------------------------------------------------
// 雨の窓越しの夜景（ボケた街の灯り＋ガラスを流れる雨粒）
// ------------------------------------------------------------------
vec3 bokehCity(vec2 p, float t) {
    vec3 col = mix(vec3(0.075, 0.040, 0.075), vec3(0.008, 0.010, 0.026), smoothstep(-0.45, 0.35, p.y));
    for (int layer = 0; layer < 2; layer++) {
        float sc = layer == 0 ? 7.5 : 4.2;
        vec2 g = p * sc + vec2(t * 0.006 * float(layer + 1), float(layer) * 3.7);
        vec2 id0 = floor(g);
        for (int j = -1; j <= 1; j++) {
            for (int i = -1; i <= 1; i++) {
                vec2 id = id0 + vec2(i, j);
                float h = hash21(id + float(layer) * 19.0);
                vec2 cp = id + 0.5 + (hash22(id) - 0.5) * 0.8;
                float py = (cp.y - float(layer) * 3.7) / sc;
                float dens = smoothstep(0.30, -0.25, py);
                if (h > 1.0 - 0.75 * dens) {
                    float r = 0.28 + 0.22 * hash11(h * 7.0);
                    float d = length(g - cp);
                    float disc = smoothstep(r, r * 0.86, d);
                    float rim = exp(-pow((d - r * 0.9) / (r * 0.08), 2.0)) * 0.35;
                    float k = hash11(h * 31.0);
                    vec3 c = k < 0.45 ? vec3(1.0, 0.68, 0.36) : k < 0.62 ? vec3(1.0, 0.86, 0.70) : k < 0.74 ? vec3(1.0, 0.25, 0.22)
                           : k < 0.84 ? vec3(0.35, 1.0, 0.65) : k < 0.94 ? vec3(0.45, 0.65, 1.0) : vec3(1.0, 0.40, 0.75);
                    float breathe = 0.8 + 0.2 * sin(t * (0.3 + 0.5 * k) + h * 30.0);
                    float I = (layer == 0 ? 0.22 : 0.14) * (0.5 + h) * breathe;
                    col += c * (disc + rim * disc) * I;
                }
            }
        }
    }
    // 信号（青→黄→赤をゆっくり繰り返す）
    float ph = mod(t, 40.0);
    vec3 sig = ph < 26.0 ? vec3(0.3, 1.0, 0.7) : (ph < 30.0 ? vec3(1.0, 0.75, 0.2) : vec3(1.0, 0.15, 0.12));
    col += sig * 0.55 * smoothstep(0.075, 0.062, length(p - vec2(0.22 * uAspect, -0.12)));
    return col;
}

void dropHit(vec2 d, float r, inout vec2 off, inout float edge, inout float spec, inout float inDrop) {
    float l = length(d);
    if (l < r) {
        off = -d * 3.5;
        inDrop = 1.0;
        edge = smoothstep(r * 0.55, r, l);
        vec2 hd = d - vec2(-0.3, 0.38) * r;
        spec = exp(-dot(hd, hd) / (r * r * 0.05));
    }
}

vec3 rainWindow(vec2 p, float t) {
    vec2 off = vec2(0.0);
    float edge = 0.0, spec = 0.0, inDrop = 0.0;

    // 止まっている小さな雨粒（ゆっくり増えて消える）
    float cs = 0.075;
    vec2 id0 = floor(p / cs);
    for (int j = -1; j <= 1; j++) for (int i = -1; i <= 1; i++) {
        vec2 id = id0 + vec2(i, j);
        float h = hash21(id + 5.0);
        if (h < 0.35) continue;
        float life = fract(t * 0.025 + h * 7.0);
        float a = smoothstep(0.0, 0.1, life) * smoothstep(1.0, 0.75, life);
        vec2 c = (id + 0.5 + (hash22(id + 2.0) - 0.5) * 0.7) * cs;
        float r = (0.009 + 0.017 * hash11(h * 3.3)) * a;
        dropHit(p - c, r, off, edge, spec, inDrop);
    }
    // 流れ落ちる雨粒と、通ったあとに残る細かい粒
    float cw = 0.17;
    float ci = floor(p.x / cw);
    float clear = 0.0;
    for (int j = -1; j <= 1; j++) {
        float cl = ci + float(j);
        float h = hash11(cl * 3.7 + 1.0);
        float spd = 0.035 + 0.05 * h;
        float y = 0.62 - fract(t * spd + h * 9.0) * 1.35;
        float x0 = (cl + 0.3 + 0.4 * h) * cw;
        vec2 c = vec2(x0 + 0.012 * sin(y * 23.0 + h * 40.0) + 0.006 * sin(y * 61.0 + h * 9.0), y);
        float r = 0.024 + 0.012 * hash11(h * 5.0);
        dropHit((p - c) * vec2(1.0, 0.82), r, off, edge, spec, inDrop);
        float above = p.y - c.y;
        if (above > 0.0 && above < 0.9) {   // 流れた跡はくもりが拭われて澄む
            float wxp = x0 + 0.012 * sin(p.y * 23.0 + h * 40.0) + 0.006 * sin(p.y * 61.0 + h * 9.0);
            clear = max(clear, smoothstep(r * 0.8, r * 0.35, abs(p.x - wxp)) * (1.0 - above / 0.9));
        }
        if (above > 0.0 && above < 0.30) {
            float ki = floor(above / 0.026);
            float py = c.y + (ki + 0.5) * 0.026;
            float wx = x0 + 0.012 * sin(py * 23.0 + h * 40.0) + 0.006 * sin(py * 61.0 + h * 9.0);
            float rr = 0.008 * (1.0 - above / 0.30) * step(0.35, hash11(ki + cl * 17.0));
            float s0 = spec;
            dropHit(p - vec2(wx, py), rr, off, edge, spec, inDrop);
            spec = max(s0, spec * 0.5);
        }
    }
    vec3 col = bokehCity(p + off, t);
    float fog = 1.0 - clear;
    col = col * mix(1.0, 0.72, fog) + vec3(0.032, 0.034, 0.044) * fog;   // ガラスのくもり
    col = mix(col, col * 1.4, inDrop) * (1.0 - 0.3 * edge * inDrop) + vec3(0.55, 0.60, 0.72) * 0.045 * edge * edge * inDrop + vec3(1.0, 0.95, 0.9) * spec * 0.7;
    return col;
}

vec3 scene(int id, vec2 p, float t) {
    if (id == 0) return highway(p, t, 0.0);
    if (id == 1) return highway(p, t, 1.0);
    if (id == 2) return sea(p, t, 0.0);
    if (id == 3) return sea(p, t, 1.0);
    if (id == 4) return tunnel(p, t);
    if (id == 5) return train(p, t);
    return rainWindow(p, t);
}

void main() {
    vec2 uv = gl_FragCoord.xy / uRes;
    vec2 p = (uv - 0.5) * vec2(uAspect, 1.0);
    vec3 c = scene(uSceneA, p, uTime);
    if (uMix > 0.001) c = mix(c, scene(uSceneB, p, uTime), uMix);
    fragColor = vec4(max(c, vec3(0.0)), 1.0);
}
