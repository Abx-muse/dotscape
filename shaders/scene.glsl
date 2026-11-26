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
// ================================================================
// 作り直し版の共通部品（3D のカメラ・箱の当たり判定・光の粒）
// ================================================================
struct Cam { vec3 ro, r, u, f; };

/// yaw: 右向きが正、pitch: 下向きが正
Cam makeCam(vec3 ro, float yaw, float pitch) {
    vec3 f = vec3(sin(yaw) * cos(pitch), -sin(pitch), cos(yaw) * cos(pitch));
    vec3 r = normalize(vec3(cos(yaw), 0.0, -sin(yaw)));
    vec3 u = cross(f, r);
    return Cam(ro, r, u, f);
}
vec3 camDir(Cam c, vec2 p) { return normalize(c.r * p.x + c.u * p.y + c.f * HF); }
bool camProj(Cam c, vec3 P, out vec2 s, out float z) {
    vec3 v = P - c.ro;
    z = dot(v, c.f);
    s = vec2(dot(v, c.r), dot(v, c.u)) * HF / max(z, 1e-3);
    return z > 0.3;
}

float iBox(vec3 ro, vec3 rd, vec3 c, vec3 h, out vec3 n) {
    vec3 m = 1.0 / rd;
    vec3 k = abs(m) * h;
    vec3 o = ro - c;
    vec3 t1 = -m * o - k, t2 = -m * o + k;
    float tN = max(max(t1.x, t1.y), t1.z), tF = min(min(t2.x, t2.y), t2.z);
    if (tN > tF || tN < 0.0) return -1.0;
    n = -sign(rd) * step(t1.yzx, t1.xyz) * step(t1.zxy, t1.xyz);
    return tN;
}

/// 光の粒（芯＋にじみ）
vec3 glowSprite(vec2 p, vec2 L, float r, vec3 c, float I) {
    return c * I * (blob(p - L, r) + 0.10 * blob(p - L, r * 4.0 + uCell * 1.5));
}

/// レイが光源の近くを通るぶんの、空気のにじみ
float scatter(vec3 ro, vec3 rd, vec3 L, float tmax, float r) {
    float tc = clamp(dot(L - ro, rd), 0.0, tmax);
    vec3 q = ro + rd * tc - L;
    return r * r / (dot(q, q) + r * r);
}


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


float rrect(vec2 q, vec2 b, float r) { vec2 d = abs(q) - b + r; return length(max(d, 0.0)) + min(max(d.x, d.y), 0.0) - r; }
// ------------------------------------------------------------------
// 雨の窓越しの夜景（ボケた街の灯り＋ガラスを流れる雨粒）
// ------------------------------------------------------------------
/// ぼけた光の玉（大きいほど薄い）
vec3 bokeh(vec2 p, vec2 L, float R, vec3 c, float I) {
    float d = length(p - L);
    if (d > R * 1.15) return vec3(0.0);
    float disc = smoothstep(R, R * 0.88, d);
    float rim = 0.35 * exp(-pow((d - R * 0.9) / (R * 0.07), 2.0));
    return c * I * (disc + rim * disc) * min(1.0, pow(0.030 / R, 2.0)) * 0.55 * (0.35 + 0.65 * smoothstep(0.004, 0.02, R));
}

/// 路面に映る縦に伸びた照り返し
vec3 wetRefl(vec2 p, vec2 L, float R, vec3 c, float I) {
    vec2 d = (p - L) / vec2(R * 0.7, R * 5.0);
    return c * I * exp(-dot(d, d));
}

/// 雨の夜の通りを2階の窓から見下ろす。ガラスにピントが合っているので、灯りは全部ぼける
vec3 bokehCity(vec2 p, float t) {
    Cam cam = makeCam(vec3(0.0, 7.0, 0.0), -0.12, 0.17);
    vec3 col = vec3(0.006, 0.008, 0.020);
    vec2 hz; float hzz;
    camProj(cam, vec3(-30.0, 6.0, 300.0), hz, hzz);
    float hy = hz.y;
    // 通りの奥の街明かりと、濡れた路面のぼんやりした照り返し
    col += vec3(0.13, 0.07, 0.07) * exp(-length(vec2((p.x - hz.x) * 0.5, p.y - hy)) / 0.12);
    col += vec3(0.06, 0.04, 0.03) * smoothstep(hy, hy - 0.4, p.y);
    float Rb = 0.034;                               // ぼけの大きさ（遠くではほぼ一定）
    vec2 L, Lr; float z, zr;
    // 街灯（両側、15m おき）
    for (int k = 0; k < 10; k++) {
        for (int sd = -1; sd <= 1; sd += 2) {
            vec3 P = vec3(float(sd) * 10.0 - float(k) * 0.9, 7.5, 10.0 + float(k) * 15.0);
            if (!camProj(cam, P, L, z)) continue;
            float R = Rb * clamp(16.0 / z, 0.3, 1.4) + uCell;
            float I = 1.4 / (1.0 + z / 60.0);
            vec3 c = k % 3 == 1 ? vec3(0.85, 0.92, 1.0) : vec3(1.0, 0.66, 0.34);
            col += bokeh(p, L, R, c, I);
            if (camProj(cam, vec3(P.x, -P.y * 0.6, P.z), Lr, zr)) col += wetRefl(p, Lr, R, c, I * 0.16);
        }
    }
    // 店の明かり（1階、色とりどり）と上の階の窓
    for (int k = 0; k < 9; k++) {
        float hk = hash11(float(k) * 3.1);
        for (int sd = -1; sd <= 1; sd += 2) {
            float hs = hash11(float(k) * 7.7 + float(sd) * 1.3);
            vec3 P = vec3(float(sd) * 13.0 - float(k) * 1.2, 2.5 + 1.5 * hs, 8.0 + float(k) * 15.0 + 6.0 * hs);
            if (!camProj(cam, P, L, z)) continue;
            float R = Rb * 1.1 * clamp(16.0 / z, 0.3, 1.4) + uCell;
            float h = hash11(hs * 13.0 + hk);
            vec3 c = h < 0.35 ? vec3(1.0, 0.80, 0.55) : h < 0.5 ? vec3(1.0, 0.30, 0.35) : h < 0.65 ? vec3(0.4, 0.85, 1.0)
                   : h < 0.78 ? vec3(0.45, 1.0, 0.6) : h < 0.9 ? vec3(1.0, 0.45, 0.85) : vec3(1.0, 0.95, 0.85);
            float I = (0.6 + 0.6 * hs) / (1.0 + z / 70.0);
            col += bokeh(p, L, R, c, I);
            if (camProj(cam, vec3(P.x, -P.y, P.z), Lr, zr)) col += wetRefl(p, Lr, R, c, I * 0.14);
            if (hs > 0.4 && camProj(cam, vec3(P.x, 9.0 + 6.0 * hk, P.z + 3.0), L, z))
                col += bokeh(p, L, R * 0.9, vec3(1.0, 0.78, 0.5), 0.35 / (1.0 + z / 70.0));
        }
    }
    // 車：手前へ来る前照灯（白）と、遠ざかる尾灯（赤）
    for (int k = 0; k < 5; k++) {
        float hk = hash11(float(k) * 5.3 + 2.0);
        float zin = 170.0 - mod(t * 9.0 + float(k) * 34.0 + hk * 20.0, 170.0);
        float zout = mod(t * 8.0 + float(k) * 34.0 + hk * 25.0, 170.0);
        for (int w = -1; w <= 1; w += 2) {
            float xi = -2.0 + float(w) * 0.75 - (zin + 6.0) * 0.06;
            if (camProj(cam, vec3(xi, 0.7, zin + 6.0), L, z)) {
                float R = Rb * clamp(16.0 / z, 0.3, 1.4) + uCell;
                float I = 2.0 / (1.0 + z / 45.0);
                col += bokeh(p, L, R, vec3(1.0, 0.94, 0.85), I);
                camProj(cam, vec3(xi, -0.7, zin + 6.0), Lr, zr);
                col += wetRefl(p, Lr, R, vec3(1.0, 0.94, 0.85), I * 0.20);
            }
            float xo = 2.0 + float(w) * 0.75 - (zout + 6.0) * 0.06;
            if (camProj(cam, vec3(xo, 0.9, zout + 6.0), L, z)) {
                float R = Rb * clamp(16.0 / z, 0.3, 1.4) + uCell;
                float I = 1.3 / (1.0 + z / 45.0);
                col += bokeh(p, L, R, vec3(1.0, 0.10, 0.06), I);
                camProj(cam, vec3(xo, -0.9, zout + 6.0), Lr, zr);
                col += wetRefl(p, Lr, R, vec3(1.0, 0.10, 0.06), I * 0.20);
            }
        }
    }
    // 交差点の信号（青→黄→赤をゆっくり）
    float ph = mod(t, 40.0);
    vec3 sig = ph < 26.0 ? vec3(0.25, 1.0, 0.75) : (ph < 30.0 ? vec3(1.0, 0.72, 0.15) : vec3(1.0, 0.12, 0.10));
    for (int sd = -1; sd <= 1; sd += 2) {
        vec3 P = vec3(float(sd) * 6.5 - 3.5, 5.2, 45.0);
        if (camProj(cam, P, L, z)) {
            float R = Rb * clamp(16.0 / z, 0.3, 1.4) + uCell;
            col += bokeh(p, L, R, sig, 1.6);
            camProj(cam, vec3(P.x, -P.y * 0.6, P.z), Lr, zr);
            col += wetRefl(p, Lr, R, sig, 0.25);
        }
    }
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

// ================================================================
// トンネル（作り直し）。断面は面取りした箱、天井の両肩にナトリウム灯
// ================================================================
float sdTube(vec2 q) {
    vec2 c = vec2(0.0, 2.05);
    vec2 b = vec2(5.6, 3.35);
    float r = q.y > c.y ? 3.3 : 0.25;
    vec2 d = abs(q - c) - (b - r);
    return length(max(d, 0.0)) + min(max(d.x, d.y), 0.0) - r;
}

vec3 tunnel(vec2 p, float t) {
    const float V = 21.0, SP = 8.0;
    const float CAMX = -1.75;          // 左の車線を走る
    float s = t * V;
    float ms = mod(s, SP);
    float hy = 0.0010 * sin(t * 1.7) + 0.0006 * sin(t * 4.3);
    vec2 dir2 = vec2(p.x / HF, (p.y - hy) / HF);
    float L2 = max(length(dir2), 1e-5);
    vec2 dn = dir2 / L2;
    vec2 o2 = vec2(CAMX, 0.0);
    float tt = 0.0;
    for (int i = 0; i < 32; i++) {
        float d = -sdTube(o2 + dn * tt);
        tt += d;
        if (d < 0.002) break;
    }
    float z = min(tt / L2, 3000.0);
    vec2 q = o2 + dn * tt;
    vec3 P = vec3(q, z);
    bool fl = q.y < -1.27;
    vec3 N = vec3(0.0, 1.0, 0.0);
    if (!fl) {
        vec2 e = vec2(0.01, 0.0);
        vec2 g = vec2(sdTube(q + e.xy) - sdTube(q - e.xy), sdTube(q + e.yx) - sdTube(q - e.yx));
        N = vec3(-normalize(g), 0.0);
    }
    float fw = z / HF / uRes.y * 1.5;
    float dz = z * z / (1.3 * HF) / uRes.y * 1.5;
    float wz = z + s;
    float fpx = 1.5 / uRes.y;

    // 材質
    vec3 alb;
    float spec = 0.0;
    if (fl) {
        alb = vec3(0.055, 0.052, 0.05) * (0.8 + 0.4 * vnoise(vec2(q.x * 2.0, wz * 0.6)));
        float lines = boxLine(q.x, 0.075, fw) * pulseF(wz, dz, 12.0, 6.0)
                    + boxLine(q.x - 3.55, 0.08, fw) + boxLine(q.x + 3.55, 0.08, fw);
        alb = mix(alb, vec3(0.80, 0.76, 0.66), clamp(lines, 0.0, 1.0));
        spec = 1.0;
    } else if (q.y < -0.85) {
        alb = vec3(0.07, 0.07, 0.07);                         // 縁石
    } else if (q.y < 1.25) {
        float seam = boxLine(fract(wz / 4.0 + 0.5) - 0.5, 0.012, fw / 4.0) * 0.6;
        float hs = boxLine(q.y - 0.20, 0.02, fw);
        alb = vec3(0.62, 0.62, 0.58) * (1.0 - 0.8 * clamp(seam + hs, 0.0, 1.0));   // 白い化粧板
    } else {
        float a = atan(q.y - 2.05, q.x);
        alb = vec3(0.07, 0.066, 0.062) * (0.6 + 0.6 * fbm(vec2(a * 5.0, wz * 0.12)));  // 煤けたコンクリート
    }

    // 照明：天井の両肩に灯具が続く線光源として当てる（近いものほど粒が分かる）
    vec3 sod = vec3(1.0, 0.50, 0.16);
    vec3 col = alb * vec3(0.004, 0.003, 0.002);
    for (int side = 0; side < 2; side++) {
        float sd = side == 0 ? -1.0 : 1.0;
        vec2 dv = vec2(sd * 4.25, 4.1) - q;
        float r2 = dot(dv, dv);
        float ndl = 0.3 + 0.7 * max(dot(N.xy, dv * inversesqrt(r2)), 0.0);
        float ph = fract((z + ms) / SP);
        float bead = 0.8 + 0.45 * exp(-pow(min(ph, 1.0 - ph) * SP / (0.6 + 0.35 * sqrt(r2)), 2.0));
        col += sod * alb * 2.6 * ndl * bead / (sqrt(r2) + 0.4);
    }
    // 自分の前照灯
    if (fl) col += vec3(1.0, 0.92, 0.80) * alb * 1.1 * exp(-pow((q.x - CAMX) / (0.9 + 0.07 * z), 2.0)) * smoothstep(3.0, 9.0, z) * exp(-z / 45.0);
    // 排気でかすむ空気
    float fogk = 1.0 - exp(-z / 170.0);
    col = mix(col, sod * 0.040, fogk);
    col += sod * 0.22 * exp(-length((p - vec2(0.0, hy + 0.004)) * vec2(0.8, 1.6)) / 0.035);   // 奥で灯りの列が集まる

    // 灯りの列のまわりの、排気でにじむ空気
    for (int side = 0; side < 2; side++) {
        vec2 Lc = vec2((side == 0 ? -1.0 : 1.0) * 4.25, 4.1) - o2;
        float tc = dot(Lc, dn);
        float h = abs(Lc.x * dn.y - Lc.y * dn.x);
        float zc = tc / L2;
        col += sod * 0.09 / (h + 0.5) * exp(-zc / 220.0) * step(0.0, tc) * step(tc, tt);
    }
    // 前を走る車（影と尾灯）
    vec3 red = vec3(1.0, 0.06, 0.04);
    for (int i = 0; i < 3; i++) {
        float lane = i == 1 ? 1.75 : -1.75;
        float zc = i == 0 ? 30.0 + 8.0 * sin(t * 0.06) : (i == 1 ? 70.0 + 30.0 * sin(t * 0.035 + 1.0) : 260.0 + 60.0 * sin(t * 0.02 + 2.0));
        float xc = (lane - CAMX) * HF / zc;
        float w = 0.9 * HF / zc, top = hy + 0.15 * HF / zc, bot = hy - 1.3 * HF / zc;
        float body = smoothstep(w + fpx, w - fpx, abs(p.x - xc)) * step(bot, p.y) * smoothstep(top + 0.002, top, p.y);
        col = mix(col, mix(vec3(0.012, 0.009, 0.007), sod * 0.05, 1.0 - exp(-zc / 170.0)), body);
        col += sod * 0.05 * body * exp(-pow((p.y - top) / (0.1 * HF / zc + 0.002), 2.0));   // 屋根に灯りが映る
        float I = 2.2 / (1.0 + zc / 90.0);
        for (int sg = -1; sg <= 1; sg += 2) {
            vec2 L = vec2(xc + 0.7 * float(sg) * HF / zc, hy - 0.45 * HF / zc);
            col += glowSprite(p, L, 0.13 * HF / zc, red, I);
            float gy = hy - 1.3 * HF / zc, my = hy - 2.15 * HF / zc;
            float ry = (p.y - my) / max((gy - my) * 2.0, uCell);
            col += red * I * 0.20 * exp(-pow((p.x - L.x) / max(0.12 * HF / zc, uCell * 0.5), 2.0) - ry * ry) * float(fl);
        }
    }

    // 天井の灯具（細長い）と、濡れた路面に落ちる縦の筋
    for (int side = 0; side < 2; side++) {
        float sd = side == 0 ? -1.0 : 1.0;
        for (int n = 0; n < 48; n++) {
            float zn = float(n) * SP + SP - ms;
            float lx = sd * 4.25 - CAMX;
            vec2 L = vec2(lx * HF / zn, hy + 4.1 * HF / zn);
            float I = 2.4 * exp(-zn / 450.0);
            vec2 d = p - L;
            float len = max(0.6 * HF / zn - 0.6 * HF / (zn + 1.2), 0.0) + uCell * 0.4;
            float core = exp(-pow(d.x / max(0.22 * HF / zn, uCell * 0.45), 2.0) - pow(d.y / max(len, uCell * 0.45), 2.0));
            col += sod * I * (core + 0.05 * blob(d, 0.5 * HF / zn + uCell * 1.4));
            float gy = hy - 1.3 * HF / zn, my = hy - 6.7 * HF / zn;
            float ry = (p.y - my) / max((gy - my) * 0.55, uCell);
            col += sod * I * 0.07 * exp(-pow((p.x - L.x * 0.97) / max(0.3 * HF / zn, uCell * 0.5), 2.0) - ry * ry) * float(fl);
        }
    }
    // 非常口の緑の灯りと、壁の下の反射板
    for (int n = 0; n < 10; n++) {
        float zn = float(n) * 60.0 + 60.0 - mod(s, 60.0);
        col += glowSprite(p, vec2((-5.55 - CAMX) * HF / zn, hy + 0.5 * HF / zn), 0.12 * HF / zn, vec3(0.2, 1.0, 0.5), 0.5 * exp(-zn / 200.0));
    }
    for (int n = 0; n < 24; n++) {
        float zn = float(n) * 12.0 + 12.0 - mod(s, 12.0);
        float I = 0.6 * exp(-zn / 60.0);
        col += glowSprite(p, vec2((-5.5 - CAMX) * HF / zn, hy - 0.75 * HF / zn), 0.05 * HF / zn, vec3(0.9, 0.95, 1.0), I);
        col += glowSprite(p, vec2((5.5 - CAMX) * HF / zn, hy - 0.75 * HF / zn), 0.05 * HF / zn, vec3(1.0, 0.55, 0.15), I);
    }
    // 天井のジェットファン（150m ごと、2基並び）
    for (int n = 0; n < 5; n++) {
        float zn = float(n) * 150.0 + 40.0 - mod(s, 150.0);
        if (zn < 3.0) continue;
        for (int k = -1; k <= 1; k += 2) {
            vec2 C = vec2((float(k) * 1.3 - CAMX) * HF / zn, hy + 4.7 * HF / zn);
            float r = 0.62 * HF / zn;
            float m = smoothstep(r + fpx, r - fpx, length((p - C) * vec2(1.0, 1.05)));
            vec3 fc = mix(sod * 0.07 * (0.6 + 0.6 * smoothstep(0.0, -r, p.y - C.y)), sod * 0.050, 1.0 - exp(-zn / 170.0));
            col = mix(col, fc, m);
        }
    }
    return col;
}

// ================================================================
// 夜の電車（作り直し）。高架を走る車窓から横を見る。奥行きごとに本当の視差で流れる
// ================================================================
vec3 cityHaze(float y) { return vec3(0.17, 0.085, 0.075); }

/// 奥行き D に並ぶビルの列。hit に覆い（0..1）、戻り値に色
vec3 buildingRow(vec2 q, float s, float D, float H, float y0, float seed, float hmin, float hmax, float cwb, out float hit) {
    float fpx = 1.5 / uRes.y;
    float wx = s + q.x * D / HF;                 // 世界の x
    float Y = H + (q.y - y0) * D / HF;           // 世界の高さ
    float cw = cwb * (0.8 + 0.6 * seed);
    float id = floor(wx / cw);
    float fx = wx - id * cw;
    float r = hash11(id * 7.31 + seed * 91.0);
    float bw = cw * (0.55 + 0.40 * hash11(id * 3.7 + seed * 13.0));
    float h = hmin + pow(r, 2.0) * (hmax - hmin);
    float pxw = D / HF * fpx;                    // 1px が世界で何 m か
    hit = smoothstep(-pxw, pxw, fx) * smoothstep(bw + pxw, bw - pxw, fx) * smoothstep(h + pxw, h - pxw, Y) * step(-2.0, Y);
    if (hit <= 0.0) return vec3(0.0);
    // 壁：街明かりで下ほど少し明るい
    vec3 c = vec3(0.020, 0.016, 0.022) * (1.0 + 0.8 * exp(-Y / 12.0));
    // 窓：階 3.3m・柱間 2.6m
    vec2 g = vec2((fx - 1.0) / 2.6, Y / 3.3);
    vec2 gi = floor(g), gf = fract(g) - 0.5;
    float inside = step(0.0, fx - 1.0) * step(fx, bw - 1.0) * step(1.0, Y) * step(Y, h - 1.5);
    float wv = hash21(gi + id * 17.0 + seed * 5.0);
    float lit = step(0.66 - 0.2 * hash11(id + seed), wv) * inside;
    float ww = 0.34, wh = 0.30;
    float aa = max(pxw / 2.6, 0.02);
    float win = smoothstep(ww + aa, ww - aa, abs(gf.x)) * smoothstep(wh + aa, wh - aa, abs(gf.y));
    win = mix(win, 1.0, smoothstep(0.25, 0.6, aa));   // 遠いと窓が溶けて面になる
    vec3 wc = mix(vec3(1.0, 0.72, 0.42), vec3(0.85, 0.92, 1.0), step(0.72, hash21(gi * 1.3 + id)));
    wc *= 0.55 + 0.6 * hash21(gi + 3.1);
    c += wc * win * lit * 0.6;
    // 屋上の赤い航空灯（高いビルだけ、ゆっくり明滅）
    if (h > 40.0) {
        vec2 L = vec2((id * cw + bw * 0.5 - s) * HF / D, y0 + (h + 0.6 - H) * HF / D);
        float blink = 0.5 + 0.5 * sin(uTime * 2.1 + id);
        c += vec3(1.0, 0.1, 0.05) * 1.4 * blink * blob(q - L, uCell * 0.35);
    }
    return c;
}

vec3 train(vec2 p, float t) {
    const float V = 19.0, H = 7.0;
    float s = t * V;
    float joint = fract(t / 0.95);
    float bob = 0.0014 * exp(-joint * 9.0) * sin(joint * 40.0) + 0.0007 * sin(t * 1.3);
    vec2 q = vec2(p.x, p.y + bob);
    float y0 = -0.08;                                  // 地平線
    float fpx = 1.5 / uRes.y;
    float e = q.y - y0;
    const float BANK = 75.0;                           // 川の手前の岸までの距離

    // 空：上は紺、地平線に向けて街明かりで橙に
    vec3 col = vec3(0.007, 0.008, 0.024) + cityHaze(0.0) * (1.3 * exp(-max(e, 0.0) / 0.10) + 0.25 * exp(-max(e, 0.0) / 0.35));
    {
        vec2 cq = vec2(q.x * 1.2 + s * 0.0004, e * 3.0);
        float cl = fbm(cq * vec2(2.2, 5.0) + vec2(0.0, 1.7));
        col += vec3(0.12, 0.06, 0.05) * smoothstep(0.45, 0.8, cl) * exp(-max(e, 0.0) / 0.14);
    }

    // 対岸の街（2列）。川に映る
    float Ds[2] = float[2](950.0, 520.0);
    float Hn[2] = float[2](25.0, 12.0);
    float Hx[2] = float[2](230.0, 125.0);
    float Cw[2] = float[2](42.0, 30.0);
    vec3 refl = vec3(0.0);
    float wob = 0.004 * sin(q.y * 900.0 / (0.02 + abs(e)) + t * 2.0) * smoothstep(0.0, -0.02, e);
    for (int i = 0; i < 2; i++) {
        float D = Ds[i], hit;
        vec3 bc = buildingRow(q, s, D, H, y0, float(i) * 0.31 + 0.2, Hn[i], Hx[i], Cw[i], hit);
        float fog = 1.0 - exp(-D / 900.0);
        bc = bc * (1.0 - 0.55 * fog) + cityHaze(0.0) * 0.30 * fog;
        col = mix(col, bc, hit * step(0.0, e));
        // 水面の映り込み：岸の高さで折り返して、縦に伸ばして揺らす
        float my = 2.0 * (y0 - H * HF / D) - q.y;
        vec2 rq = vec2(q.x + wob, mix(q.y, my, 1.0) + (my - y0) * 0.0);
        float rh;
        vec3 rc = buildingRow(vec2(rq.x, my), s, D, H, y0, float(i) * 0.31 + 0.2, Hn[i], Hx[i], Cw[i], rh);
        rc = rc * (1.0 - 0.55 * fog) + cityHaze(0.0) * 0.30 * fog;
        refl = mix(refl, rc, rh);
    }
    // 川（地平線から岸まで）
    float Dg = (q.y < y0) ? H * HF / max(y0 - q.y, 1e-4) : 1e5;
    if (q.y < y0 && Dg > BANK) {
        float fres = 0.35 + 0.5 * exp(-(y0 - q.y) / 0.05);
        vec3 water = mix(vec3(0.004, 0.005, 0.010), cityHaze(0.0) * 1.2, exp(-(y0 - q.y) / 0.04)) * 0.5;
        float rip = smoothstep(0.25, 0.75, vnoise(vec2(q.x * 260.0 + s * 0.02, q.y * 22.0 + t * 0.3)));
        col = water + refl * fres * (0.25 + 0.9 * rip) * 0.7;
        col *= smoothstep(0.0, 0.012, q.y - (y0 - H * HF / BANK));
    }
    // 手前の岸（ガードレールの灯りが点々と）と道
    if (q.y < y0 && Dg <= BANK) {
        float gx = s + q.x * Dg / HF;
        vec3 gc = vec3(0.011, 0.010, 0.011);
        float road = step(26.0, Dg) * step(Dg, 34.0);
        gc = mix(gc, vec3(0.016, 0.015, 0.017), road);
        float lane = boxLine(Dg - 30.0, 0.08, Dg * Dg / HF * fpx / H);
        gc += vec3(0.5, 0.48, 0.42) * 0.25 * lane * pulseF(gx, Dg / HF * fpx, 9.0, 4.5);
        float lp = mod(gx, 32.0) - 16.0;
        gc += vec3(1.0, 0.62, 0.30) * 0.22 * exp(-(lp * lp) / 60.0 - pow((Dg - 25.0) / 4.0, 2.0));
        gc *= mix(0.25, 1.0, smoothstep(10.0, 18.0, Dg));
        col = gc;
    }
    // 岸の柵の小さな灯り
    for (int k = -6; k <= 6; k++) {
        float D = BANK;
        float id = floor(s / 12.0) + float(k);
        vec2 L = vec2((id * 12.0 - s) * HF / D, y0 + (1.0 - H) * HF / D);
        col += glowSprite(q, L, uCell * 0.3, vec3(1.0, 0.75, 0.45), 0.5);
    }

    // 街灯（D=25）と、道を走る車（D=28, 32、それぞれの速さ）
    for (int k = -2; k <= 3; k++) {
        float D = 25.0;
        float id = floor(s / 32.0) + float(k);
        float x = (id * 32.0 + 16.0 - s) * HF / D;
        vec2 L = vec2(x, y0 + (8.0 - H) * HF / D);
        col += glowSprite(q, L, 0.18 * HF / D, vec3(1.0, 0.62, 0.30), 1.6);
        float pole = boxLine(q.x - x - 0.4 * HF / D, 0.08 * HF / D, fpx) * step(q.y, L.y) * step(y0 - H * HF / D, q.y);
        col = mix(col, vec3(0.006), pole * 0.9);
    }
    for (int lane = 0; lane < 2; lane++) {
        float D = lane == 0 ? 28.5 : 31.5;
        float vr = lane == 0 ? 11.0 : -14.0;           // 道の車の速さ（電車と同じ向きが正）
        for (int k = 0; k < 6; k++) {
            float per = 70.0;
            float cx0 = float(k) * per + hash11(float(k) + float(lane) * 9.0) * 40.0;
            float cx = mod(cx0 + vr * t - s + per * 3.0, per * 6.0) - per * 3.0;
            float x = cx * HF / D;
            float gy = y0 - H * HF / D;
            float w = 2.2 * HF / D;
            float body = smoothstep(w + fpx, w - fpx, abs(q.x - x)) * step(gy, q.y) * step(q.y, gy + 1.4 * HF / D);
            col = mix(col, vec3(0.012, 0.012, 0.014), body * 0.9);
            float dirS = sign(vr);
            vec2 Lh = vec2(x + dirS * w, gy + 0.65 * HF / D);
            vec2 Lt = vec2(x - dirS * w, gy + 0.75 * HF / D);
            col += glowSprite(q, Lh, 0.20 * HF / D, vec3(1.0, 0.93, 0.80), 1.2);
            col += glowSprite(q, Lt, 0.14 * HF / D, vec3(1.0, 0.07, 0.04), 1.1);
            // 前照灯が道を照らす
            col += vec3(1.0, 0.93, 0.8) * 0.10 * exp(-pow((q.x - (x + dirS * w * 3.0)) / (w * 2.0), 2.0) - pow((q.y - gy) / (0.25 * HF / D), 2.0));
        }
    }

    // 架線柱（D=3.2、50m ごと）。速くてぶれる
    {
        float D = 3.2;
        float wx = s + q.x * D / HF;
        float lp = mod(wx, 50.0) - 25.0;
        float blur = V / 60.0;                        // 1フレームで動く距離
        float m = smoothstep(0.18 + blur, 0.18 - 0.02, abs(lp));
        col = mix(col, vec3(0.010, 0.009, 0.011), m * 0.92);
    }
    // 架線（ほぼ止まって見える、ゆるいたわみ）
    {
        float x = fract((s + q.x * 3.2 / HF) / 50.0) - 0.5;
        float sag = 0.012 * (0.25 - x * x) * 4.0;
        float wy1 = 0.43 - sag, wy2 = 0.40 - sag * 0.8;
        float wires = boxLine(q.y - wy1, 0.0010, fpx) + boxLine(q.y - wy2, 0.0008, fpx);
        col = mix(col, vec3(0.03, 0.025, 0.03), clamp(wires, 0.0, 1.0) * 0.8);
    }

    // ガラスの映り込み：車内の蛍光灯の列と、反対側の窓
    {
        float refl = exp(-pow((q.y - 0.36) / 0.018, 2.0)) * (0.6 + 0.4 * step(0.5, fract(q.x * 1.6)));
        col += vec3(0.75, 0.88, 1.0) * 0.035 * refl;
        col += vec3(0.6, 0.75, 0.9) * 0.012 * smoothstep(-0.25, -0.40, q.y);
    }
    // 窓枠（角の丸い窓、外は車内の壁）
    {
        vec2 c = vec2(0.0, 0.02);
        vec2 hb = vec2(uAspect * 0.5 - 0.05, 0.43);
        float d = rrect(q - c, hb, 0.05);
        float inner = smoothstep(fpx, -fpx, d);
        vec3 wall = vec3(0.016, 0.015, 0.014) * (1.0 + 0.6 * smoothstep(0.5, -0.5, q.y));
        wall += vec3(0.75, 0.88, 1.0) * 0.03 * exp(-max(d, 0.0) / 0.02);   // 枠の縁に車内灯が当たる
        col = mix(wall, col, inner);
    }
    return col;
}

// ================================================================
// 夜のガソリンスタンド（作り直し）。道の向こうから見る。屋根の裏が面光源
// ================================================================
const vec3 GS_CAN_C = vec3(0.0, 5.4, 0.0);
const vec3 GS_CAN_H = vec3(11.0, 0.45, 6.0);

/// 屋根の裏の光（6点で近似）と売店の窓の光
vec3 gsLight(vec3 P, vec3 N) {
    vec3 E = vec3(0.0);
    for (int i = 0; i < 3; i++) for (int j = 0; j < 2; j++) {
        vec3 S = vec3(-7.0 + 7.0 * float(i), 4.9, -3.0 + 6.0 * float(j));
        vec3 v = S - P;
        float d2 = dot(v, v);
        vec3 l = v * inversesqrt(d2);
        E += vec3(0.92, 0.97, 1.0) * max(dot(N, l), 0.0) * max(l.y, 0.0) / (d2 + 2.0);
    }
    E *= 40.0;
    E += vec3(0.9, 0.95, 1.0) * 0.20 * (1.0 - 0.6 * max(N.y, 0.0)) * smoothstep(14.0, 10.0, abs(P.x)) * smoothstep(9.0, 6.0, abs(P.z));   // 床からの照り返し
    vec3 v = vec3(4.0, 1.4, 9.6) - P;
    float d2 = dot(v, v);
    E += vec3(1.0, 0.78, 0.50) * 8.0 * max(dot(N, v * inversesqrt(d2)), 0.0) * max(-v.z * inversesqrt(d2), 0.0) / (d2 + 1.0);
    return E;
}

/// 箱の集まりとの交差。id: 1 屋根, 2 柱, 3 給油機, 4 売店, 5 看板, 6 看板の柱
float gsTrace(vec3 ro, vec3 rd, out vec3 n, out int id, out vec3 hc) {
    float tb = 1e9; id = 0;
    vec3 nn, c;
    float tt;
    tt = iBox(ro, rd, GS_CAN_C, GS_CAN_H, nn); if (tt > 0.0 && tt < tb) { tb = tt; n = nn; id = 1; hc = GS_CAN_C; }
    for (int k = -1; k <= 1; k += 2) {
        c = vec3(6.0 * float(k), 2.5, 0.0);
        tt = iBox(ro, rd, c, vec3(0.28, 2.5, 0.28), nn); if (tt > 0.0 && tt < tb) { tb = tt; n = nn; id = 2; hc = c; }
        for (int m = -1; m <= 1; m += 2) {
            c = vec3(6.0 * float(k), 0.85, 1.7 * float(m));
            tt = iBox(ro, rd, c, vec3(0.45, 0.85, 0.55), nn); if (tt > 0.0 && tt < tb) { tb = tt; n = nn; id = 3; hc = c; }
        }
    }
    c = vec3(4.0, 1.9, 13.0);
    tt = iBox(ro, rd, c, vec3(7.5, 1.9, 3.2), nn); if (tt > 0.0 && tt < tb) { tb = tt; n = nn; id = 4; hc = c; }
    c = vec3(-12.5, 6.0, -2.0);
    tt = iBox(ro, rd, c, vec3(1.1, 1.9, 0.22), nn); if (tt > 0.0 && tt < tb) { tb = tt; n = nn; id = 5; hc = c; }
    c = vec3(-12.5, 2.0, -2.0);
    tt = iBox(ro, rd, c, vec3(0.18, 2.2, 0.18), nn); if (tt > 0.0 && tt < tb) { tb = tt; n = nn; id = 6; hc = c; }
    return tb;
}

/// 屋根の裏と側面の光り方
vec3 gsCanopyEmit(vec3 P, vec3 n) {
    if (n.y < -0.5) {
        vec2 g = vec2(P.x / 2.2, P.z / 2.0);
        vec2 f = abs(fract(g) - 0.5);
        float panel = smoothstep(0.42, 0.36, max(f.x, f.y));
        return vec3(0.92, 0.97, 1.0) * (0.30 + 0.40 * panel);
    }
    if (abs(n.y) < 0.5) {
        float band = smoothstep(0.08, 0.04, abs(P.y - 5.25));        // 縁の色帯
        return vec3(0.06, 0.07, 0.075) + vec3(0.15, 0.85, 0.75) * 0.65 * band + vec3(0.9, 0.95, 1.0) * 0.30 * smoothstep(0.06, 0.02, abs(P.y - 5.62));
    }
    return vec3(0.01);
}

vec3 gasStation(vec2 p, float t) {
    Cam cam = makeCam(vec3(-3.0, 2.6, -30.0), 0.10, 0.02);
    vec3 rd = camDir(cam, p);
    vec3 ro = cam.ro;
    vec3 fogc = vec3(0.010, 0.014, 0.022);

    // 空と星、遠くの林
    float up = rd.y;
    vec3 col = mix(vec3(0.035, 0.040, 0.050), vec3(0.003, 0.005, 0.014), pow(smoothstep(-0.02, 0.40, up), 0.6));
    col += stars(p, t, 0.45 * smoothstep(0.10, 0.30, up));
    float tz = (55.0 - ro.z) / rd.z;
    if (tz > 0.0) {
        vec3 T = ro + rd * tz;
        float th = 7.0 + 5.0 * fbm(vec2(T.x * 0.05, 1.0)) + 3.0 * fbm(vec2(T.x * 0.25, 4.0));
        if (T.y < th && T.y > 0.0) col = vec3(0.004, 0.007, 0.007) + vec3(0.02, 0.03, 0.03) * exp(-abs(T.x) / 25.0) * smoothstep(th, 0.0, T.y) * 0.5;
    }

    // 地面
    float tg = rd.y < 0.0 ? -ro.y / rd.y : 1e9;
    vec3 n; int id; vec3 hc;
    float tb = gsTrace(ro, rd, n, id, hc);
    float thit = min(tb, tg);
    if (thit < 1e8) {
        vec3 P = ro + rd * thit;
        vec3 c;
        if (tg < tb) {
            // 地面：手前は道路（濡れたアスファルト）、奥は敷地のコンクリート
            bool lot = P.z > -11.0 && P.z < 17.0 && abs(P.x) < 20.0;
            bool road = P.z < -13.0 && P.z > -21.0;
            vec3 alb = lot ? vec3(0.13, 0.13, 0.13) * (0.8 + 0.3 * vnoise(P.xz * 1.5)) : vec3(0.035, 0.035, 0.038);
            if (road) {
                alb = vec3(0.03, 0.03, 0.033) * (0.8 + 0.4 * vnoise(P.xz * 3.0));
                float fwz = thit / HF / uRes.y * 1.5;
                float line = boxLine(P.z + 17.0, 0.07, fwz * 4.0) * step(0.5, fract(P.x / 6.0));
                alb = mix(alb, vec3(0.6, 0.55, 0.4), line);
            }
            if (lot) {
                // 給油機の足元の駐車枠
                float fwx = thit / HF / uRes.y * 1.5;
                float lines = boxLine(abs(P.x) - 3.5, 0.06, fwx * 3.0) * step(abs(P.z), 4.5) + boxLine(abs(P.x) - 8.5, 0.06, fwx * 3.0) * step(abs(P.z), 4.5);
                alb = mix(alb, vec3(0.5, 0.5, 0.48), clamp(lines, 0.0, 1.0));
            }
            c = alb * (gsLight(P, vec3(0.0, 1.0, 0.0)) + 0.01);
            // 道の街灯（ナトリウム）の下の明るい輪
            float lx = mod(P.x - 17.0 + 17.0, 34.0) - 17.0;
            c += alb * vec3(1.0, 0.55, 0.22) * 2.6 * exp(-(lx * lx + pow(P.z + 12.0, 2.0)) / 45.0);
            // 濡れた面に屋根と看板が映る
            float wet = road ? 0.16 : (lot ? 0.10 : 0.12);
            vec3 rr = reflect(rd, vec3(0.0, 1.0, 0.0));
            rr.xz += (vec2(vnoise(P.xz * 4.0), vnoise(P.xz * 4.0 + 7.0)) - 0.5) * 0.12;
            vec3 n2; int id2; vec3 hc2;
            float t2 = gsTrace(P + vec3(0.0, 0.01, 0.0), rr, n2, id2, hc2);
            float fres = 0.15 + 0.85 * pow(1.0 - max(-rd.y, 0.0), 5.0);
            if (t2 < 1e8) {
                vec3 Q = P + rr * t2;
                vec3 rc = id2 == 1 ? gsCanopyEmit(Q, n2) : (id2 == 5 ? vec3(0.9, 0.95, 1.0) * 0.5 : (id2 == 4 && n2.z < -0.5 ? vec3(1.0, 0.8, 0.55) * 0.35 : vec3(0.0)));
                c += rc * wet * fres;
            }
        } else if (id == 1) {
            c = gsCanopyEmit(P, n);
        } else if (id == 2) {
            c = vec3(0.16, 0.16, 0.17) * (gsLight(P, n) + 0.02);
        } else if (id == 3) {
            vec3 alb = vec3(0.22, 0.23, 0.23);
            c = alb * (gsLight(P, n) + 0.03);
            if (abs(n.x) > 0.5) {
                // 給油機の画面と、ノズルの影
                vec2 lq = vec2(P.z - hc.z, P.y);
                float scr = step(abs(lq.x), 0.32) * step(abs(lq.y - 1.25), 0.15);
                c = mix(c, vec3(0.3, 0.9, 0.7) * 0.6, scr);
                c *= 1.0 - 0.6 * step(abs(lq.y - 0.75), 0.08) * step(abs(lq.x), 0.4);
            }
        } else if (id == 4) {
            vec3 alb = vec3(0.30, 0.30, 0.31);
            c = alb * (gsLight(P, n) + 0.01);
            if (n.z < -0.5) {
                float win = step(0.45, P.y) * step(P.y, 2.7) * step(abs(P.x - 4.0), 6.8);
                float mull = boxLine(fract((P.x - 4.0) / 1.7) - 0.5, 0.03, 0.02);
                vec3 inside = vec3(1.0, 0.86, 0.66) * (0.55 + 0.25 * vnoise(vec2(P.x * 0.8, 3.0)));
                c = mix(c, inside * (1.0 - 0.8 * mull), win);
                c += vec3(0.95, 0.97, 1.0) * 0.6 * smoothstep(0.12, 0.05, abs(P.y - 3.3)) * step(abs(P.x - 4.0), 6.0);   // 庇の灯り
            }
        } else if (id == 5) {
            c = vec3(0.02);
            if (n.z < -0.5) {
                // 看板：上に色帯、下に値段の数字（ただの光る区画）
                vec2 lq = vec2(P.x - hc.x, P.y - hc.y);
                c = vec3(0.85, 0.90, 0.92) * 0.45;
                c = mix(c, vec3(0.15, 0.85, 0.75) * 0.8, step(1.2, lq.y));
                for (int r = 0; r < 3; r++) {
                    float ry = 0.55 - float(r) * 0.75;
                    float row = step(abs(lq.y - ry), 0.24) * step(abs(lq.x + 0.15), 0.95);
                    c = mix(c, vec3(0.02, 0.02, 0.02), row);
                    vec2 dg = vec2(fract((lq.x + 1.1) / 0.42), (lq.y - ry) / 0.24);
                    float seg = step(abs(dg.x - 0.5), 0.28) * (step(0.75, abs(dg.y)) + step(abs(dg.y), 0.1) + step(0.62, abs(dg.x - 0.5) * 2.2));
                    c += vec3(1.0, 0.25, 0.12) * 0.9 * row * clamp(seg, 0.0, 1.0) * step(hash11(floor((lq.x + 1.1) / 0.42) + float(r) * 3.0), 0.9);
                }
            }
        } else {
            c = vec3(0.03, 0.03, 0.03) * (gsLight(P, n) + 0.02);
        }
        float fog = 1.0 - exp(-thit / 260.0);
        col = mix(c, fogc, fog);
    }
    // 屋根の光が夜気ににじむ
    col += vec3(0.9, 0.97, 1.0) * 0.045 * scatter(ro, rd, GS_CAN_C - vec3(0.0, 0.8, 0.0), thit, 7.0);
    col += vec3(1.0, 0.8, 0.55) * 0.02 * scatter(ro, rd, vec3(4.0, 1.5, 9.8), thit, 3.0);

    // 道の向こう側に並ぶ街灯
    for (int k = -4; k <= 4; k++) {
        vec2 L; float z;
        if (camProj(cam, vec3(float(k) * 34.0 + 17.0, 8.0, -12.0), L, z)) {
            vec2 B; float zb;
            camProj(cam, vec3(float(k) * 34.0 + 17.0, 0.0, -12.0), B, zb);
            float pole = boxLine(p.x - L.x, 0.10 * HF / z, 1.5 / uRes.y) * step(B.y, p.y) * step(p.y, L.y);
            col = mix(col, vec3(0.012, 0.010, 0.010), pole * 0.9);
            col += glowSprite(p, L, 0.22 * HF / z, vec3(1.0, 0.58, 0.25), 1.5 * exp(-z / 200.0));
        }
    }
    // 前の道を時々車が通る（車体と前照灯・尾灯）
    {
        float per = 23.0;
        float ph = mod(t, per);
        float cx = -45.0 + ph * 14.0;
        float dirn = 1.0;
        vec3 cc = vec3(cx, 0.75, -15.5);
        vec3 nn;
        float tc = iBox(ro, rd, cc, vec3(2.2, 0.7, 0.9), nn);
        if (tc > 0.0 && tc < thit) {
            vec3 P = ro + rd * tc;
            vec3 c = vec3(0.04, 0.045, 0.05) * (gsLight(P, nn) + 0.02);
            if (nn.y > 0.5 || P.y > 1.1) c += vec3(0.9, 0.97, 1.0) * 0.08 * max(nn.y, 0.0);  // 屋根が光を映す
            col = c;
        }
        vec2 L; float z;
        if (camProj(cam, cc + vec3(2.25 * dirn, -0.1, -0.6), L, z)) col += glowSprite(p, L, 0.10 * HF / z, vec3(1.0, 0.95, 0.85), 2.0);
        if (camProj(cam, cc + vec3(2.25 * dirn, -0.1, 0.6), L, z) && tc < 0.0) col += glowSprite(p, L, 0.10 * HF / z, vec3(1.0, 0.95, 0.85), 1.0);
        if (camProj(cam, cc + vec3(-2.25 * dirn, 0.0, -0.6), L, z)) col += glowSprite(p, L, 0.07 * HF / z, vec3(1.0, 0.08, 0.04), 1.2);
        // 前照灯が路面を照らす
        if (tg < tb) {
            vec3 P = ro + rd * tg;
            vec2 d = vec2(P.x - (cx + 8.0), P.z + 15.5);
            col += vec3(1.0, 0.95, 0.85) * 0.06 * exp(-dot(d / vec2(7.0, 2.2), d / vec2(7.0, 2.2)));
        }
    }
    return col;
}

// ================================================================
// 真上から見た高速（作り直し）。斜め上空から、ビル街を貫く高速を見下ろしながら進む
// ================================================================
const float AH_CELL = 26.0;      // 街区の大きさ
const float AH_ROAD = 22.0;      // 高速の半分の幅（ここにはビルを建てない）

float ahHeight(vec2 id) {
    float cx = (id.x + 0.5) * AH_CELL;
    if (abs(cx) < AH_ROAD + AH_CELL * 0.5) return 0.0;
    float h = hash21(id * 1.7 + 3.0);
    float nearRoad = smoothstep(150.0, 30.0, abs(cx));
    float park = step(0.93, hash21(id + 41.0));
    return (6.0 + pow(h, 2.4) * (70.0 + 60.0 * nearRoad)) * (1.0 - park);
}

/// 街区ごとに、道路ぶん内側に縮めた箱を立てる
float ahTrace(vec3 ro, vec3 rd, out vec3 n, out vec2 cid, out float bh) {
    vec2 p = ro.xz / AH_CELL;
    vec2 id = floor(p);
    vec2 st = sign(rd.xz);
    vec2 dt = abs(AH_CELL / rd.xz);
    vec2 nb = (id + max(st, 0.0)) * AH_CELL;
    vec2 tm = (nb - ro.xz) / rd.xz;
    float t0 = 0.0;
    for (int i = 0; i < 20; i++) {
        float h = ahHeight(id);
        if (h > 0.0) {
            vec3 c = vec3((id.x + 0.5) * AH_CELL, h * 0.5, (id.y + 0.5) * AH_CELL);
            vec3 hb = vec3(AH_CELL * 0.5 - 4.0 - 3.0 * hash21(id + 9.0), h * 0.5, AH_CELL * 0.5 - 4.0 - 3.0 * hash21(id + 19.0));
            vec3 nn;
            float tb = iBox(ro, rd, c, hb, nn);
            if (tb > 0.0) { n = nn; cid = id; bh = h; return tb; }
        }
        float tn = min(tm.x, tm.y);
        if (ro.y + rd.y * tn < 0.0) break;   // 地面より下に出たら終わり
        if (tm.x < tm.y) { tm.x += dt.x; id.x += st.x; } else { tm.y += dt.y; id.y += st.y; }
        t0 = tn;
    }
    return -1.0;
}

vec3 aerialHighway(vec2 p, float t) {
    float s = t * 9.0;
    Cam cam = makeCam(vec3(-10.0, 240.0, s - 80.0), 0.05, 1.18);
    vec3 ro = cam.ro, rd = camDir(cam, p);
    vec3 haze = vec3(0.09, 0.055, 0.07);
    float fpx = 1.5 / uRes.y;

    // 空（遠くの地平線がにじむ）
    vec3 col = mix(haze * 1.3, vec3(0.006, 0.008, 0.020), smoothstep(-0.05, 0.25, rd.y));
    vec3 n; vec2 cid; float bh;
    float tb = ahTrace(ro, rd, n, cid, bh);
    float tg = rd.y < 0.0 ? -ro.y / rd.y : 1e9;
    float th = tb > 0.0 ? min(tb, tg) : tg;
    if (th < 1e8) {
        vec3 P = ro + rd * th;
        float pxw = th / HF * fpx;              // 1px が地面で何 m か
        vec3 c;
        if (tb > 0.0 && tb <= tg) {
            if (n.y > 0.5) {
                // 屋上：暗い。たまに赤い航空灯と設備の灯り
                c = vec3(0.030, 0.028, 0.034) * (0.6 + 0.8 * hash21(cid));
                vec2 lc = (cid + 0.5) * AH_CELL;
                float blink = 0.5 + 0.5 * sin(t * 2.0 + hash21(cid) * 20.0);
                if (bh > 55.0) c += vec3(1.0, 0.1, 0.05) * 1.6 * blink * smoothstep(1.4 + pxw, 1.4 - pxw, length(P.xz - lc));
            } else {
                // 壁：窓の格子（階 3.5m、間 3m）
                float u = abs(n.x) > 0.5 ? P.z : P.x;
                vec2 g = vec2(u / 3.0, P.y / 3.5);
                vec2 gi = floor(g), gf = fract(g) - 0.5;
                float lit = step(0.70, hash21(gi + cid * 13.0 + n.xz * 7.0));
                float aa = max(pxw / 3.0, 0.03);
                float win = smoothstep(0.32 + aa, 0.32 - aa, abs(gf.x)) * smoothstep(0.26 + aa, 0.26 - aa, abs(gf.y));
                win = mix(win, 0.2, smoothstep(0.3, 0.8, aa));
                vec3 wc = mix(vec3(1.0, 0.72, 0.42), vec3(0.8, 0.9, 1.0), step(0.7, hash21(gi * 1.3 + cid)));
                c = vec3(0.012, 0.011, 0.014) + wc * 0.55 * win * lit * step(1.0, P.y) * step(P.y, bh - 1.0);
                // 足元の通りの灯りが壁の下を照らす
                c += vec3(1.0, 0.6, 0.3) * 0.05 * exp(-P.y / 6.0);
            }
        } else {
            // 地面：一般道の格子、街灯、高速
            vec2 q = P.xz;
            float ax = abs(q.x);
            c = vec3(0.010, 0.010, 0.012);
            vec2 f = abs(fract(q / AH_CELL) - 0.5) * AH_CELL;   // 街区の中心からの距離
            float street = smoothstep(AH_CELL * 0.5 - 5.0, AH_CELL * 0.5 - 4.0, max(f.x, f.y));
            c += vec3(1.0, 0.62, 0.32) * 0.20 * street;
            // 交差点の街灯
            vec2 cr = abs(fract(q / AH_CELL + 0.5) - 0.5) * AH_CELL;
            c += vec3(1.0, 0.65, 0.35) * 0.30 * exp(-dot(cr, cr) / 45.0);
            if (ax < AH_ROAD + 2.0) {
                // 高速：片側4車線、中央分離帯、路肩
                c = vec3(0.022, 0.022, 0.025) + 0.006 * vnoise(q * 2.0);
                float med = smoothstep(1.6 + pxw, 1.6 - pxw, ax);
                c = mix(c, vec3(0.010, 0.016, 0.010), med);
                float lines = boxLine(ax - (AH_ROAD - 1.0), 0.15, pxw);
                for (int l = 1; l < 4; l++) lines += boxLine(ax - (2.0 + float(l) * 4.8), 0.12, pxw) * pulseF(q.y, pxw, 12.0, 4.0);
                c += vec3(0.8, 0.8, 0.74) * 0.35 * clamp(lines, 0.0, 1.0);
                // 照明柱の光の輪（分離帯から左右に）
                float lz = mod(q.y, 40.0) - 20.0;
                for (int sd = -1; sd <= 1; sd += 2) {
                    vec2 d = vec2(q.x - float(sd) * 6.0, lz);
                    c += vec3(1.0, 0.58, 0.24) * 0.28 * exp(-dot(d, d) / 90.0);
                }
                c = mix(c, vec3(0.006, 0.006, 0.007), step(AH_ROAD, ax));   // 防音壁の影
            }
        }
        float fog = 1.0 - exp(-th / 900.0);
        col = mix(c, haze, fog);
    }

    // 車の灯り：左側を奥へ（赤い尾灯）、右側を手前へ（白い前照灯）。車線ごとに速さが違う
    for (int lane = 0; lane < 8; lane++) {
        float sd = lane < 4 ? -1.0 : 1.0;
        float li = float(lane % 4);
        float x = sd * (4.4 + li * 4.8);
        float v = (sd < 0.0 ? 1.0 : -1.0) * (24.0 + 5.0 * li + 3.0 * hash11(float(lane)));
        float gap = 26.0 + 14.0 * hash11(float(lane) * 3.3);
        // カメラの前にある車だけ、近い順に数台
        float z0 = s - 60.0;
        float k0 = floor((z0 - v * t) / gap);
        for (int k = 0; k < 12; k++) {
            float kk = k0 + float(k);
            if (hash11(kk * 1.7 + float(lane) * 9.1) < 0.35) continue;
            float z = kk * gap + v * t + gap * 0.5 * hash11(kk + float(lane));
            vec2 L; float zc;
            vec3 C = vec3(x, 1.2, z);
            vec3 dummy; vec2 cc; float hh;
            if (!camProj(cam, C, L, zc)) continue;
            float occl = 1.0;
            vec3 cl = sd < 0.0 ? vec3(1.0, 0.10, 0.05) : vec3(1.0, 0.92, 0.80);
            float I = (sd < 0.0 ? 1.1 : 1.5) * exp(-zc / 900.0);
            col += glowSprite(p, L, 1.1 * HF / zc, cl, I);
            // 前照灯が前の路面を照らす
            if (sd > 0.0) col += cl * 0.10 * exp(-dot((p - L - vec2(0.0, -2.5 * HF / zc)) / vec2(1.6 * HF / zc, 3.0 * HF / zc), (p - L - vec2(0.0, -2.5 * HF / zc)) / vec2(1.6 * HF / zc, 3.0 * HF / zc))) * exp(-zc / 900.0);
        }
    }
    return col;
}

// ================================================================
// ネオンの街（作り直し）。濡れた路地を歩く目の高さ。両側の壁に縦看板が並ぶ
// ================================================================
const float NC_W = 5.5;          // 路地の半分の幅

vec3 ncNeon(float h) {
    return h < 0.22 ? vec3(1.0, 0.18, 0.55) : h < 0.42 ? vec3(0.15, 0.85, 1.0) : h < 0.58 ? vec3(1.0, 0.45, 0.10)
         : h < 0.72 ? vec3(0.65, 0.25, 1.0) : h < 0.86 ? vec3(0.25, 1.0, 0.55) : vec3(1.0, 0.92, 0.75);
}

/// 縦看板：壁から突き出た板。z ごとに1枚、左右交互にずらす
vec3 ncSigns(vec3 ro, vec3 rd, float tmax, float t, out float tHit) {
    tHit = tmax;
    vec3 c = vec3(0.0);
    float zs = 7.0;
    float k0 = floor(ro.z / zs);
    for (int k = 0; k < 22; k++) {
        float kk = k0 + float(k);
        for (int sd = -1; sd <= 1; sd += 2) {
            float h = hash11(kk * 3.7 + float(sd) * 11.0);
            if (h < 0.25) continue;
            float z = kk * zs + (sd > 0 ? 2.5 : 0.0) + 2.0 * hash11(kk + 5.0 * float(sd));
            float tz = (z - ro.z) / rd.z;
            if (tz <= 0.0 || tz >= tHit) continue;
            vec3 P = ro + rd * tz;
            float out0 = NC_W - 1.3 - 0.6 * h;
            float y0 = 3.0 + 1.5 * hash11(kk * 2.1 + float(sd)), y1 = y0 + 3.0 + 4.0 * hash11(kk * 5.3 + float(sd));
            if (P.x * float(sd) > out0 && P.x * float(sd) < NC_W && P.y > y0 && P.y < y1) {
                tHit = tz;
                vec3 nc = ncNeon(hash11(kk * 9.1 + float(sd) * 3.0));
                // 板の地の色と、縦に並ぶ文字（光る区画）
                float u = (P.x * float(sd) - out0) / (NC_W - out0);
                float v = (P.y - y0);
                vec2 g = vec2(u * 2.0, v / 0.9);
                vec2 gf = fract(g) - 0.5;
                float glyph = step(abs(gf.x), 0.36) * step(abs(gf.y), 0.36) * step(0.35, hash21(floor(g) + kk * 7.0));
                float frame = 1.0 - step(0.05, u) * step(u, 0.95) * step(0.08, v) * step(v, y1 - y0 - 0.08);
                float flick = 1.0 - 0.7 * step(0.985, hash11(floor(t * 8.0) + kk * 3.0)) * step(0.8, h);
                c = (nc * 0.06 + nc * 0.9 * glyph + nc * 0.5 * frame) * flick;
            }
        }
    }
    return c;
}

/// 壁：店先の明かり、窓、横長の看板
vec3 ncWall(vec3 P, float sd, float t) {
    vec3 c = vec3(0.010, 0.009, 0.012);
    float bz = floor(P.z / 9.0);
    c += ncNeon(hash11(floor(P.z / 7.0) * 1.3 + sd * 3.0)) * 0.02 * smoothstep(12.0, 3.0, P.y);   // 看板の光が壁に回る
    float h = hash11(bz * 4.1 + sd * 7.0);
    // 1階の店先（暖かい光）
    if (P.y < 2.8) {
        float door = step(0.3, fract(P.z / 9.0)) * step(fract(P.z / 9.0), 0.9);
        float pane = step(0.06, fract(P.z / 1.5)) * step(0.3, P.y);
        float open = step(0.3, h);                                   // 閉まっている店はシャッターで暗い
        float shop = step(0.04, fract(P.z / 9.0)) * step(fract(P.z / 9.0), 0.96);
        vec3 tint = mix(vec3(1.0, 0.78, 0.50), ncNeon(h), 0.45);
        c += tint * 0.16 * pane * shop * open * (0.5 + 0.5 * door) * smoothstep(2.8, 2.5, P.y) * (0.7 + 0.3 * smoothstep(0.3, 2.0, P.y));
        c += vec3(0.05, 0.05, 0.06) * 0.25 * (1.0 - open) * step(0.5, fract(P.y * 6.0));
        c += ncNeon(h) * 0.6 * smoothstep(0.08, 0.02, abs(P.y - 2.95)) * step(0.4, h);     // のれん・軒の光る帯
    } else {
        // 上の階の窓
        vec2 g = vec2(P.z / 2.2, (P.y - 3.0) / 3.0);
        vec2 gi = floor(g), gf = fract(g) - 0.5;
        float lit = step(0.6, hash21(gi + sd * 31.0));
        float win = step(abs(gf.x), 0.3) * step(abs(gf.y), 0.25);
        c += mix(vec3(1.0, 0.7, 0.45), vec3(0.75, 0.85, 1.0), step(0.75, hash21(gi + 7.0))) * 0.22 * win * lit;
        // 壁に貼った横長の看板
        float sy = 4.0 + 6.0 * hash11(bz * 2.3 + sd);
        float sg = step(abs(P.y - sy), 0.55) * step(abs(fract(P.z / 9.0) - 0.5), 0.3) * step(0.55, h);
        c = mix(c, ncNeon(hash11(bz * 6.7 + sd)) * 0.8, sg);
    }
    return c;
}

vec3 ncScene(vec3 ro, vec3 rd, float t, out float th) {
    vec3 col = vec3(0.0);
    // 空（細い帯）
    vec3 sky = vec3(0.05, 0.02, 0.06) + vec3(0.10, 0.03, 0.08) * exp(-max(rd.y, 0.0) * 4.0);
    float tw = (sign(rd.x) * NC_W - ro.x) / rd.x;
    float tg = rd.y < 0.0 ? -ro.y / rd.y : 1e9;
    float tmax = min(tw > 0.0 ? tw : 1e9, tg);
    vec3 P = ro + rd * tmax;
    if (tmax == tw && P.y > 22.0 + 10.0 * hash11(floor(P.z / 9.0) + sign(rd.x))) tmax = 1e9;   // 屋根より上は空
    th = min(tmax, 400.0);
    float ts;
    vec3 sc = ncSigns(ro, rd, th, t, ts);
    if (ts < th) { th = ts; col = sc; }
    else if (tmax < 1e8) {
        P = ro + rd * tmax;
        col = tmax == tw ? ncWall(P, sign(rd.x), t) : vec3(0.012, 0.011, 0.013);
    } else col = sky;
    return col;
}

vec3 neonCity(vec2 p, float t) {
    float s = t * 1.3;
    Cam cam = makeCam(vec3(-0.3 + 0.25 * sin(t * 0.07), 1.65 + 0.015 * sin(t * 3.6), s), 0.03 * sin(t * 0.05), -0.07);
    vec3 ro = cam.ro, rd = camDir(cam, p);
    float th;
    vec3 col = ncScene(ro, rd, t, th);
    vec3 fogc = vec3(0.07, 0.025, 0.065);
    if (rd.y < 0.0 && th == -ro.y / rd.y) {
        // 濡れた石畳：看板と店先が映る
        vec3 P = ro + rd * th;
        vec3 rr = reflect(rd, vec3(0.0, 1.0, 0.0));
        rr.x += (vnoise(P.xz * 3.0) - 0.5) * 0.04;
        rr = normalize(rr);
        float th2;
        vec3 rc = ncScene(P + vec3(0.0, 0.01, 0.0), rr, t, th2);
        float puddle = smoothstep(0.35, 0.6, fbm(P.xz * 0.35));
        float fres = mix(0.25, 0.75, puddle) * (0.3 + 0.7 * pow(1.0 - max(-rd.y, 0.0), 3.0));
        col = col + mix(rc, fogc, 1.0 - exp(-th2 / 70.0)) * fres;
        // 石畳の目地
        vec2 g = abs(fract(P.xz / vec2(0.6, 0.6)) - 0.5);
        col *= 1.0 - 0.25 * (1.0 - puddle) * step(0.45, max(g.x, g.y));
    }
    // ネオンでにじむ湿った空気
    col = mix(col, fogc * 2.0, 1.0 - exp(-th / 45.0));
    col += vec3(0.25, 0.08, 0.20) * 0.06 * exp(-abs(p.x) * 2.5) * smoothstep(-0.1, 0.2, p.y) * (1.0 - exp(-th / 30.0));
    return col;
}

vec3 scene(int id, vec2 p, float t) {
    if (id == 0) return highway(p, t, 0.0);
    if (id == 1) return highway(p, t, 1.0);
    if (id == 2) return sea(p, t, 0.0);
    if (id == 3) return sea(p, t, 1.0);
    if (id == 4) return tunnel(p, t);
    if (id == 5) return train(p, t);
    if (id == 6) return rainWindow(p, t);
    if (id == 7) return gasStation(p, t);
    if (id == 8) return aerialHighway(p, t);
    return neonCity(p, t);
}

void main() {
    vec2 uv = gl_FragCoord.xy / uRes;
    vec2 p = (uv - 0.5) * vec2(uAspect, 1.0);
    vec3 c = scene(uSceneA, p, uTime);
    if (uMix > 0.001) c = mix(c, scene(uSceneB, p, uTime), uMix);
    fragColor = vec4(max(c, vec3(0.0)), 1.0);
}
