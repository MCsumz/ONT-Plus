// The glow a progress ring stands by with: mist that drifts around it, and
// light in the ring as if it were a glass tube. Everything in the painter's
// own points.
#version 460 core
precision highp float;
#include <flutter/runtime_effect.glsl>

uniform vec2 uCentre;
// From the centre to the middle of the line, and the line's width.
uniform float uRadius;
uniform float uWidth;
// How far it is filled from the top, clockwise, 0 to 1.
uniform float uTurns;
uniform vec3 uColor;
// How strong all of it is, 0 to 1.
uniform float uGlow;
// Where the mist is on its way, 0 to 1; 1 looks like 0.
uniform float uPhase;
// 0 the mist, 1 the light in the tube.
uniform float uTube;

out vec4 fragColor;

const float PI = 3.14159265;

float hash(vec2 p) {
  vec3 q = fract(vec3(p.xyx) * 0.1031);
  q += dot(q, q.yzx + 33.33);
  return fract((q.x + q.y) * q.z);
}

float noise(vec2 p) {
  vec2 i = floor(p);
  vec2 f = fract(p);
  f = f * f * (3.0 - 2.0 * f);
  return mix(mix(hash(i), hash(i + vec2(1.0, 0.0)), f.x),
             mix(hash(i + vec2(0.0, 1.0)), hash(i + vec2(1.0, 1.0)), f.x), f.y);
}

float mist(vec2 p) {
  return 0.68 * noise(p) + 0.32 * noise(p * 2.1 + 7.3);
}

void main() {
  vec2 p = FlutterFragCoord().xy - uCentre;
  float len = length(p);
  float off = len - uRadius;
  float half_ = uWidth * 0.5;
  // Far from the ring there is nothing to work out.
  if (abs(off) > half_ * 4.2 || (uTube > 0.5 && abs(off) > half_)) {
    fragColor = vec4(0.0);
    return;
  }

  // Distance to the line that is filled, with its round ends.
  float turn = fract(atan(p.x, -p.y) / (2.0 * PI));
  float line = abs(off);
  if (uTurns < 1.0 && turn > uTurns) {
    float a = 2.0 * PI * uTurns;
    vec2 end = vec2(sin(a), -cos(a)) * uRadius;
    line = min(distance(p, end), distance(p, vec2(0.0, -uRadius)));
  }

  // Mist lies behind the line and beside it, light only within.
  if (uTube < 0.5 ? line < half_ - 1.5 : line > half_) {
    fragColor = vec4(0.0);
    return;
  }

  float way = 2.0 * PI * uPhase;
  // Round trips, so that the end of a breath meets the next one's start.
  vec2 drift = vec2(cos(way), sin(way));
  float c = cos(way);
  float s = sin(way);
  vec2 turned = vec2(p.x * c - p.y * s, p.x * s + p.y * c);

  if (uTube < 0.5) {
    // Wide, slow clouds: finer ones look like fuzz at this size.
    float m = mist(turned / (uWidth * 3.6) + drift * 0.45 + 20.0);
    m = smoothstep(0.2, 0.8, m);
    float away = max(line - half_, 0.0);
    // Inwards it stays short: the figure stands there.
    float side = off > 0.0 ? 1.0 : 0.62;
    float close_ = away / (half_ * 0.75 * side);
    float wide = away / (half_ * (1.25 + 0.75 * m) * side * (0.75 + 0.35 * uGlow));
    // A bright rim right at the ring, and the smoke further out.
    float a = 0.34 * exp(-close_ * close_)
        + (0.2 + 0.42 * m) * exp(-1.1 * wide * wide);
    a *= uGlow * (1.0 - smoothstep(half_ * 2.2, half_ * 3.1, away));
    // Too fine to see, but it keeps the soft edge from showing steps.
    a += (hash(FlutterFragCoord().xy + 0.5) - 0.5) / 255.0 * step(0.004, a);
    a = clamp(a, 0.0, 1.0);
    fragColor = vec4(uColor * a, a);
    return;
  }

  // Light in the middle of the tube only, so its edges keep the full colour.
  float across = clamp(line / half_, 0.0, 1.0);
  float body = 1.0 - smoothstep(0.1, 1.0, across);
  float m = mist(turned / (uWidth * 2.2) - drift * 0.6 + 40.0);
  float smoke = smoothstep(0.4, 0.8, m) * body;
  // Glass: a fine light along the outer side, brightest at the top left.
  float facing = 0.5 + 0.5 * dot(p / max(len, 0.001), vec2(-0.6, -0.8));
  float beside = (off / half_ - 0.4) / 0.24;
  float shine = exp(-beside * beside) * facing * facing
      * (1.0 - smoothstep(0.7, 1.0, across));
  float a = uGlow * clamp(0.34 * smoke + 0.34 * shine, 0.0, 1.0);
  fragColor = vec4(a);
}
