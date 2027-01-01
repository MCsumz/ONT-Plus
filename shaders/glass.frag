// Liquid glass for the bar at the bottom: what lies behind it is softly
// blurred, bent at the edge as by curved glass, and a little enlarged under
// the lens. Everything in screen pixels.
// From Cycle Tracker (github.com/MCsumz/cycle-tracker), by the same author.
#version 460 core
#include <flutter/runtime_effect.glsl>

// Set by Flutter itself: the size of the image behind.
uniform vec2 uSize;
// The bar: left, top, width, height, then its corner radius.
uniform vec4 uBar;
uniform float uBarRadius;
// The lens, the same way.
uniform vec4 uLens;
uniform float uLensRadius;
// Pixels per logical point.
uniform float uDpr;
// 0 lies on the bar, 1 is lifted by a finger.
uniform float uLift;
// Tint: colour and how much of it.
uniform vec4 uTint;
// How far the blur reaches, in logical points.
uniform float uFrost;

uniform sampler2D uTexture;

const int POINTS = 12;

out vec4 fragColor;

// Distance to the edge of a rounded rectangle, negative inside.
float box(vec2 p, vec4 r, float radius) {
  vec2 h = r.zw * 0.5;
  vec2 q = abs(p - (r.xy + h)) - h + radius;
  return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - radius;
}

// The direction outwards.
vec2 outward(vec2 p, vec4 r, float radius) {
  vec2 h = r.zw * 0.5;
  vec2 d = p - (r.xy + h);
  vec2 q = abs(d) - h + radius;
  vec2 n = (q.x > 0.0 && q.y > 0.0) ? q
      : (q.x > q.y ? vec2(1.0, 0.0) : vec2(0.0, 1.0));
  vec2 s = vec2(d.x < 0.0 ? -1.0 : 1.0, d.y < 0.0 ? -1.0 : 1.0);
  return normalize(n + 1e-5) * s;
}

// The edge takes the image from further in, like curved glass.
vec2 bend(vec2 p, vec4 r, float radius, float width, float amount) {
  float inside = -box(p, r, radius);
  if (inside >= width) return p;
  float t = clamp(1.0 - inside / width, 0.0, 1.0);
  return p - outward(p, r, radius) * amount * (1.0 - sqrt(1.0 - t * t));
}

vec3 look(vec2 p) {
  vec2 uv = clamp(p, vec2(0.5), uSize - 0.5) / uSize;
#ifdef IMPELLER_TARGET_OPENGLES
  uv.y = 1.0 - uv.y;
#endif
  return texture(uTexture, uv).rgb;
}

void main() {
  vec2 p = FlutterFragCoord().xy;
  float shortSide = min(uBar.z, uBar.w);
  vec2 q = bend(p, uBar, uBarRadius, min(16.0 * uDpr, shortSide * 0.3),
      12.0 * uDpr);

  // Under the lens: enlarged, with an edge of its own.
  float lensEdge = box(p, uLens, uLensRadius);
  float inLens = 1.0 - smoothstep(-uDpr, uDpr, lensEdge);
  if (inLens > 0.0) {
    vec2 c = uLens.xy + uLens.zw * 0.5;
    vec2 l = bend(p, uLens, uLensRadius,
        min(12.0 * uDpr, min(uLens.z, uLens.w) * 0.3), 9.0 * uDpr);
    l = c + (l - c) / (1.08 + 0.07 * uLift);
    q = mix(q, l, inLens);
  }

  // Blur: points on a spiral around q. Reading the image is what costs, so
  // there are only a few. Each pixel turns the spiral its own way; turned alike
  // they would show text behind as several faint copies of itself.
  float radius = uFrost * uDpr;
  float turn = 6.2831853 *
      fract(52.9829189 * fract(dot(floor(p), vec2(0.06711056, 0.00583715))));
  vec2 dir = vec2(cos(turn), sin(turn));
  vec3 sum = vec3(0.0);
  for (int i = 0; i < POINTS; i++) {
    sum += look(q + dir * (sqrt((float(i) + 0.5) / float(POINTS)) * radius));
    // On by the golden angle.
    dir = vec2(-0.7373688 * dir.x - 0.6754903 * dir.y,
        0.6754903 * dir.x - 0.7373688 * dir.y);
  }
  vec3 color = sum / float(POINTS);

  // A little more colourful, then tinted, so the labels stay readable.
  float gray = dot(color, vec3(0.2126, 0.7152, 0.0722));
  color = clamp(mix(vec3(gray), color, 1.2), 0.0, 1.0);
  color = mix(color, uTint.rgb, uTint.a);

  // Light on the edge, stronger at the top left.
  float inside = -box(p, uBar, uBarRadius);
  // Only near it: further in it adds nothing, and is most of the glass.
  if (inside < 2.5 * uDpr) {
    float rim = 1.0 - smoothstep(0.0, 2.5 * uDpr, inside);
    vec2 n = outward(p, uBar, uBarRadius);
    float light = max(dot(n, normalize(vec2(-0.45, -1.0))), 0.0);
    float back = max(dot(n, normalize(vec2(0.45, 1.0))), 0.0);
    color += rim * (0.22 * light * light + 0.08 * back * back);
  }

  fragColor = vec4(color, 1.0);
}
