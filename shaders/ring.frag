// The glow a progress ring stands by with: one even halo around it that
// swells and sinks, and light in the ring as if it were a glass tube. A wide
// soft wave travels along both. Everything in the painter's own points.
//
// There is no noise pattern in it on purpose: along a ring its cells show as
// separate pieces.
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
// How far round the wave is, 0 to 1, and how high, 0 to 1.
uniform float uPhase;
uniform float uWave;
// 0 the halo, 1 the light in the tube.
uniform float uTube;

out vec4 fragColor;

const float PI = 3.14159265;

void main() {
  vec2 p = FlutterFragCoord().xy - uCentre;
  float len = length(p);
  float off = len - uRadius;
  float half_ = uWidth * 0.5;
  // Far from the ring there is nothing to work out.
  if (abs(off) > half_ * 4.2 || (uTube > 0.5 && abs(off) > half_ + 1.0)) {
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
  // The halo lies behind the line and beside it, light only within.
  if (uTube < 0.5 ? line < half_ - 1.5 : line > half_ + 1.0) {
    fragColor = vec4(0.0);
    return;
  }

  // One wave around the whole ring: 1 at its crest, 0 on the other side.
  float crest = 0.5 + 0.5 * cos(2.0 * PI * (turn - uPhase));

  if (uTube < 0.5) {
    float away = max(line - half_, 0.0);
    // Inwards it stays short: the figure stands there.
    float side = mix(0.62, 1.0, smoothstep(-half_, half_, off));
    float reach = half_ * side * (0.85 + 0.55 * uGlow + 0.3 * uWave * crest);
    float near = away / (half_ * 0.7 * side);
    float wide = away / reach;
    float a = 0.3 * exp(-near * near) + 0.42 * exp(-wide * wide);
    a *= uGlow * (1.0 + 0.25 * uWave * crest);
    a *= 1.0 - smoothstep(half_ * 2.0, half_ * 3.1, away);
    a = clamp(a, 0.0, 1.0);
    fragColor = vec4(uColor * a, a);
    return;
  }

  // Light in the middle of the tube only, so its edges keep the full colour.
  float across = clamp(line / half_, 0.0, 1.0);
  float body = 1.0 - smoothstep(0.0, 1.0, across);
  float light = body * uWave * crest * crest;
  // Glass: a fine light along the outer side, brightest at the top left.
  float facing = 0.5 + 0.5 * dot(p / max(len, 0.001), vec2(-0.6, -0.8));
  float beside = (off / half_ - 0.4) / 0.26;
  float shine = exp(-beside * beside) * facing * facing
      * (1.0 - smoothstep(0.6, 1.0, across));
  float a = uGlow * clamp(0.36 * light + 0.3 * shine, 0.0, 1.0);
  // The ring's empty part lies on the halo and shines through the line's
  // soft edge as a pale hairline; this covers it.
  float rim = 0.85 * uGlow * (1.0 - smoothstep(0.2, 1.0, abs(line - half_)));
  fragColor = vec4(uColor * rim * (1.0 - a) + a, a + rim * (1.0 - a));
}
