// Gives a flat progress ring depth and a glow. The filled part is lit as a
// glass tube from the top left and lies in the empty part as in a groove; one
// even halo around it swells and sinks, and a wide soft wave of light travels
// along both. Everything in the painter's own points.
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
// How strong the glow is, 0 to 1. The depth is always there.
uniform float uGlow;
// How far round the wave is, 0 to 1, and how high, 0 to 1.
uniform float uPhase;
uniform float uWave;
// 0 the halo, 1 the tube and its groove.
uniform float uTube;

out vec4 fragColor;

const float PI = 3.14159265;
// Towards the light, and halfway from there to the eye.
const vec3 LIGHT = vec3(-0.448, -0.647, 0.617);
const vec3 HALF = vec3(-0.249, -0.360, 0.899);

// From the nearest point of the filled line to [p].
vec2 fromLine(vec2 p) {
  vec2 middle = p / max(length(p), 0.001) * uRadius;
  if (uTurns < 1.0 && fract(atan(p.x, -p.y) / (2.0 * PI)) > uTurns) {
    float a = 2.0 * PI * uTurns;
    vec2 end = vec2(sin(a), -cos(a)) * uRadius;
    vec2 start = vec2(0.0, -uRadius);
    middle = distance(p, end) < distance(p, start) ? end : start;
  }
  return p - middle;
}

// How a round tube is lit [q] from its middle: above 0 towards the light,
// below it away from it.
vec3 bulge(vec2 q, float half_) {
  vec2 s = q / half_;
  float d = min(dot(s, s), 1.0);
  return normalize(vec3(s, sqrt(1.0 - 0.9 * d)));
}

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

  // From the line that is filled, with its round ends.
  float turn = fract(atan(p.x, -p.y) / (2.0 * PI));
  vec2 q = fromLine(p);
  float line = uTurns > 0.0 ? length(q) : 1000.0;
  // The halo lies behind the line and beside it.
  if (uTube < 0.5 && line < half_ - 1.5) {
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

  // The groove: hollow, so shaded where the tube would be lit.
  float hollow = dot(bulge(p / max(len, 0.001) * off, half_), LIGHT) - LIGHT.z;
  float shade = 0.2 * max(hollow, 0.0) + 0.03;
  float gleam = 0.22 * max(-hollow, 0.0);
  // The tube's shadow in it, away from the light.
  if (uTurns > 0.0) {
    float under = length(fromLine(p - vec2(1.6, 2.4))) - half_;
    shade += 0.2 * (1.0 - smoothstep(-2.0, 4.0, under));
  }
  float bed = 1.0 - smoothstep(half_ - 0.8, half_ + 0.2, abs(off));
  vec4 groove = vec4(vec3(gleam), gleam + shade) * bed;

  if (line > half_ + 1.0) {
    fragColor = groove;
    return;
  }

  // The tube. Its light comes from within as well, with the wave.
  vec3 n = bulge(q, half_);
  float lit = dot(n, LIGHT) - LIGHT.z;
  float across = clamp(line / half_, 0.0, 1.0);
  float inner = (1.0 - smoothstep(0.0, 1.0, across)) * uWave * uGlow
      * crest * crest;
  float spot = max(dot(n, HALF), 0.0);
  // It fades out towards the round ends, where it would be a dot.
  float inside = uTurns < 1.0
      ? min(turn, uTurns - turn) * 2.0 * PI * uRadius
      : uWidth;
  float shine = 0.62 * pow(spot, 48.0) * smoothstep(0.0, uWidth, inside)
      + 0.14 * pow(spot, 7.0) * smoothstep(-half_, uWidth, inside);
  vec3 body = mix(uColor, uColor * 0.42, clamp(0.62 * max(-lit, 0.0), 0.0, 0.6));
  body = mix(body, vec3(1.0), clamp(0.3 * max(lit, 0.0) + 0.3 * inner, 0.0, 1.0));
  body = mix(body, vec3(1.0), clamp(shine, 0.0, 1.0));
  // It covers the flat line below up to that one's soft edge.
  float cover = 1.0 - smoothstep(half_ - 0.6, half_ + 0.4, line);
  fragColor = vec4(body * cover, cover) + groove * (1.0 - cover);
}
