#version 460 core
#include <flutter/runtime_effect.glsl>

// Slowly moving silk: a soft height field lit from the top-left, with a sheen along the folds.
uniform vec2 uSize;
uniform float uTime;
uniform vec3 uDeep;
uniform vec3 uMid;
uniform vec3 uLight;

out vec4 fragColor;

float h(vec2 p, float t) {
  p.x += 0.45 * sin(p.y * 1.25 + t * 0.7);
  p.y += 0.32 * sin(p.x * 1.05 - t * 0.5);
  return sin(p.x * 2.1 + p.y * 0.8 + t) * 0.6
       + sin(p.x * 0.9 - p.y * 1.8 - t * 0.8) * 0.4
       + sin((p.x + p.y) * 3.0 + t * 1.2) * 0.12;
}

void main() {
  vec2 frag = FlutterFragCoord().xy;
  vec2 uv = frag / uSize;
  vec2 p = vec2(uv.x * uSize.x / uSize.y, uv.y) * 1.6;
  float t = uTime * 0.22;
  float e = 0.004;
  float hx = (h(p + vec2(e, 0.0), t) - h(p - vec2(e, 0.0), t)) / (2.0 * e);
  float hy = (h(p + vec2(0.0, e), t) - h(p - vec2(0.0, e), t)) / (2.0 * e);
  vec3 n = normalize(vec3(-hx * 0.35, -hy * 0.35, 1.0));
  vec3 l = normalize(vec3(-0.45, -0.55, 0.7));
  float d = clamp(dot(n, l), 0.0, 1.0);
  float spec = pow(clamp(dot(reflect(-l, n), vec3(0.0, 0.0, 1.0)), 0.0, 1.0), 14.0);
  vec3 col = mix(uDeep, uMid, d * d);
  col += uLight * spec * 0.32;
  float v = smoothstep(1.3, 0.25, length(uv - vec2(0.45, 0.4)));
  col *= mix(0.6, 1.0, v);
  float g = fract(sin(dot(frag, vec2(12.9898, 78.233))) * 43758.5453);
  col += (g - 0.5) * 0.022;
  fragColor = vec4(col, 1.0);
}
