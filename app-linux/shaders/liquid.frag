#version 460 core
#include <flutter/runtime_effect.glsl>

// Liquid glass: a clear lens over the moving silk. The same silk is drawn again inside the card, bent towards the
// edge like thick glass bends it, with a little colour split there, a bright rim where the light hits, and a soft
// light that follows the mouse.
uniform vec2 uSize;    // the card
uniform vec2 uOrigin;  // where the card is in the window
uniform vec2 uWin;     // the window
uniform float uRadius;
uniform float uTime;
uniform vec3 uDeep;
uniform vec3 uMid;
uniform vec3 uLight;
uniform vec4 uTint;    // colour and strength
uniform vec3 uMouse;   // x, y, strength

out vec4 fragColor;

float h(vec2 p, float t) {
  p.x += 0.45 * sin(p.y * 1.25 + t * 0.7);
  p.y += 0.32 * sin(p.x * 1.05 - t * 0.5);
  return sin(p.x * 2.1 + p.y * 0.8 + t) * 0.6
       + sin(p.x * 0.9 - p.y * 1.8 - t * 0.8) * 0.4
       + sin((p.x + p.y) * 3.0 + t * 1.2) * 0.12;
}

// the same silk as silk.frag, a little brighter: light gathers inside glass
vec3 silk(vec2 at) {
  vec2 uv = at / uWin;
  vec2 p = vec2(uv.x * uWin.x / uWin.y, uv.y) * 1.6;
  float t = uTime * 0.22;
  float e = 0.004;
  float here = h(p, t);
  float hx = (h(p + vec2(e, 0.0), t) - here) / e;
  float hy = (h(p + vec2(0.0, e), t) - here) / e;
  vec3 n = normalize(vec3(-hx * 0.35, -hy * 0.35, 1.0));
  vec3 l = normalize(vec3(-0.45, -0.55, 0.7));
  float d = clamp(dot(n, l), 0.0, 1.0);
  float spec = pow(clamp(dot(reflect(-l, n), vec3(0.0, 0.0, 1.0)), 0.0, 1.0), 14.0);
  return mix(uDeep, uMid, d * d) + uLight * spec * 0.42;
}

float box(vec2 p, vec2 b, float r) {
  vec2 q = abs(p) - b + r;
  return min(max(q.x, q.y), 0.0) + length(max(q, 0.0)) - r;
}

void main() {
  vec2 at = FlutterFragCoord().xy;
  vec2 c = at - uSize * 0.5;
  vec2 b = uSize * 0.5;
  float d = box(c, b, uRadius);
  float cover = clamp(0.5 - d, 0.0, 1.0);
  if (cover <= 0.0) {
    fragColor = vec4(0.0);
    return;
  }
  // which way the nearest edge is
  vec2 q = abs(c) - b + uRadius;
  vec2 dir = q.x > 0.0 && q.y > 0.0 ? normalize(q) : (q.x > q.y ? vec2(1.0, 0.0) : vec2(0.0, 1.0));
  dir *= vec2(c.x < 0.0 ? -1.0 : 1.0, c.y < 0.0 ? -1.0 : 1.0);

  float band = min(min(b.x, b.y), 30.0);
  float x = clamp(-d / band, 0.0, 1.0);   // 0 at the edge, 1 where the glass is flat
  float bend = (1.0 - x) * (1.0 - x);
  vec2 g = uOrigin + at;
  vec3 col;
  if (bend > 0.002) {
    vec2 off = dir * bend * 150.0;
    col = vec3(silk(g - off * 0.86).r, silk(g - off).g, silk(g - off * 1.16).b);
  } else {
    col = silk(g);
  }

  // the body: a breath of white, the tint, and a little shade so text stays easy to read
  col = mix(col, uDeep, 0.22);
  col += uLight * 0.045;
  col = mix(col, uTint.rgb, uTint.a * (0.10 + 0.22 * bend));
  // sheen from above, and light that pools at the lower edge
  float y = at.y / uSize.y;
  col += vec3(1.0) * 0.055 * smoothstep(min(90.0 / uSize.y, 0.6), 0.0, y);
  col += uLight * 0.050 * bend * smoothstep(0.5, 1.0, y);

  // rim: bright where it faces the light (top left) and, weaker, where the light leaves again (bottom right)
  float face = dot(dir, normalize(vec2(-0.55, -0.83)));
  float lit = 0.16 + 0.84 * pow(max(face, 0.0), 1.6) + 0.55 * pow(max(-face, 0.0), 2.2);
  float line = smoothstep(2.0, 0.4, -d);
  float glow = pow(1.0 - x, 5.0);
  vec3 rim = mix(vec3(1.0), uTint.rgb, uTint.a * 0.55);
  col += rim * lit * (line * 0.55 + glow * 0.10);

  // the light under the mouse
  if (uMouse.z > 0.0) {
    float m = length(at - uMouse.xy);
    col += rim * uMouse.z * (0.085 * exp(-m * m / 26000.0) + 0.55 * line * exp(-m * m / 16000.0));
  }
  float grain = fract(sin(dot(at, vec2(12.9898, 78.233))) * 43758.5453);
  col += (grain - 0.5) * 0.014;
  fragColor = vec4(clamp(col, 0.0, 1.0) * cover, cover);
}
