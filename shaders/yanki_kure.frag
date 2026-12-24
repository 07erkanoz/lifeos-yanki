#version 460 core
#include <flutter/runtime_effect.glsl>

// The small Yankı: a drop of glass with slow light inside. One smooth
// surface at any size: its edge is drawn a pixel wide by hand (uPixel),
// and everything within it is a gentle function of the place, never lines
// or points, which shimmer when they are this small.
uniform vec2 uSize;
uniform float uTime;
uniform float uPixel;   // one screen pixel, in these units
uniform float uLevel;   // loudness, 0..1
uniform float uListen;  // each mood's weight, 0..1
uniform float uSpeak;
uniform float uWork;
uniform float uSpin;

out vec4 fragColor;

float hash(vec2 p) {
  p = fract(p * vec2(123.34, 456.21));
  p += dot(p, p + 45.32);
  return fract(p.x * p.y);
}

float noise(vec2 p) {
  vec2 i = floor(p);
  vec2 f = fract(p);
  f = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
  return mix(mix(hash(i), hash(i + vec2(1, 0)), f.x),
             mix(hash(i + vec2(0, 1)), hash(i + vec2(1, 1)), f.x), f.y);
}

float cloud(vec2 p) {
  return 0.78 * noise(p) + 0.22 * noise(p * 1.9 + 3.7);
}

void main() {
  vec2 at = FlutterFragCoord().xy - uSize * 0.5;
  float full = min(uSize.x, uSize.y) * 0.5;
  float awake = clamp(uListen + uSpeak + uWork, 0.0, 1.0);

  // The sphere breathes with the voice; the room around it is its glow.
  float radius = full * (0.74 + 0.05 * uLevel);
  vec2 p = at / radius;
  float d = length(p);
  float px = uPixel / radius;

  // Each mood's own two colours, blended by its weight.
  vec3 deep = vec3(0.05, 0.16, 0.50);
  vec3 light = vec3(0.24, 0.62, 1.00);
  deep = mix(deep, vec3(0.03, 0.27, 0.58), uListen);
  light = mix(light, vec3(0.30, 0.93, 1.00), uListen);
  deep = mix(deep, vec3(0.24, 0.13, 0.70), uSpeak);
  light = mix(light, vec3(0.52, 0.78, 1.00), uSpeak);
  deep = mix(deep, vec3(0.46, 0.17, 0.22), uWork);
  light = mix(light, vec3(1.00, 0.74, 0.32), uWork);

  float inside = 1.0 - smoothstep(1.0 - px, 1.0 + px, d);

  vec3 col = vec3(0.0);
  float z = sqrt(max(0.0, 1.0 - d * d));
  if (d < 1.0 + 2.0 * px) {
    // The light within, seen as through a lens.
    vec2 q = p * (0.62 + 0.38 * d * d);
    float t = uTime * (0.22 + 0.30 * awake) + uSpin * 0.15;
    vec2 bend = vec2(cloud(q * 1.5 + vec2(t, -t * 0.7)),
                     cloud(q * 1.5 + vec2(-t * 0.6, t) + 5.2)) - 0.5;
    float a = cloud(q * 1.35 + bend * (1.1 + 0.8 * uLevel) + vec2(0.0, t * 0.5));
    float b = cloud(q * 1.15 - bend * 1.0 + vec2(t * 0.4, 7.1));

    vec3 violet = mix(vec3(0.46, 0.34, 1.0), vec3(1.0, 0.44, 0.40), uWork);
    col = mix(deep * 0.36, deep, z);
    col = mix(col, light, smoothstep(0.22, 0.86, a) * (0.60 + 0.35 * awake));
    col = mix(col, violet, smoothstep(0.34, 0.92, b) * 0.70);
    // The warm middle, brighter as it is louder.
    col += light * exp(-d * d * 4.2) * (0.16 + 0.75 * uLevel);

    // Glass: darker towards the edge, a bright rim, light from above.
    col *= 0.52 + 0.55 * z;
    float rim = pow(1.0 - z, 3.0);
    float top = 0.5 - 0.5 * p.y;
    col += mix(light, vec3(1.0), 0.35) * rim * (0.22 + 0.62 * top);
    vec2 s = (p - vec2(-0.26, -0.50)) * mat2(0.90, 0.43, -0.43, 0.90);
    col += vec3(1.0) * 0.50 * exp(-(s.x * s.x * 9.0 + s.y * s.y * 42.0));
    col += light * 0.22 *
           exp(-dot(p - vec2(0.30, 0.62), p - vec2(0.30, 0.62)) * 9.0);
    // Work: a soft light going round the rim.
    float round_ = 0.5 + 0.5 * cos(atan(p.y, p.x) - uTime * 2.6);
    col += light * uWork * pow(round_, 6.0) * smoothstep(0.70, 0.98, d) * 0.9;
  }

  // The glow outside, gone before the edge of its room.
  float out_ = max(0.0, d - 1.0) * radius / (full - radius);
  float fade = 1.0 - smoothstep(0.0, 1.0, out_);
  float halo = fade * fade * fade * (0.20 + 0.22 * awake + 0.40 * uLevel);

  col = min(col, vec3(1.0));
  vec3 glow = mix(light, deep, 0.25);
  // Premultiplied; a grain of noise keeps the soft glow from banding.
  float alpha = inside + (1.0 - inside) * halo;
  vec3 rgb = col * inside + glow * halo * (1.0 - inside);
  float grain = (hash(at + fract(uTime)) - 0.5) / 255.0;
  fragColor = vec4(clamp(rgb + grain * alpha, 0.0, alpha), alpha);
}
