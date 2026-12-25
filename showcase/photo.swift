// 소개 영상에 쓸 가게 사진을 그린다. 빛이 튕기는 길을 따라가며 셈해 진짜로 찍은 것처럼 보인다.
// swiftc -O photo.swift -o photo; ./photo labels.png 나올폴더 가로 세로 장수 → crooked.png(삐뚤게 찍은 것), dim.png(어둡게 찍은 것)
import AppKit
import Metal
let src = """
#include <metal_stdlib>
using namespace metal;
struct U { uint w, h, frame, spp; float roll; uint top; };
typedef float3 V;
static uint hashu(uint x) { x ^= x >> 16; x *= 0x7feb352d; x ^= x >> 15; x *= 0x846ca68b; x ^= x >> 16; return x; }
struct R { uint s; float f() { s = s * 747796405u + 2891336453u; uint w = ((s >> ((s >> 28) + 4)) ^ s) * 277803737u; w = (w >> 22) ^ w; return float(w) / 4294967296.0; } };
static float h3(V p) { p = fract(p * 0.3183099 + V(.1,.17,.13)); p *= 17.0; return fract(p.x * p.y * p.z * (p.x + p.y + p.z)); }
static float noise(V x) { V i = floor(x), f = fract(x); f = f * f * (3 - 2 * f);
  return mix(mix(mix(h3(i), h3(i + V(1,0,0)), f.x), mix(h3(i + V(0,1,0)), h3(i + V(1,1,0)), f.x), f.y), mix(mix(h3(i + V(0,0,1)), h3(i + V(1,0,1)), f.x), mix(h3(i + V(0,1,1)), h3(i + V(1,1,1)), f.x), f.y), f.z); }
static float fbm(V p) { float a = 0, k = .5; for (int i = 0; i < 4; i++) { a += k * noise(p); p = p * 2.03 + 7.1; k *= .5; } return a; }
static float box(V p, V b, float r) { V q = abs(p) - b + r; return length(max(q, 0)) + min(max(q.x, max(q.y, q.z)), 0.0) - r; }
static float cyl(V p, float r, float h, float e) { float2 d = float2(length(p.xz) - r + e, abs(p.y) - h + e); return min(max(d.x, d.y), 0.0) + length(max(d, 0)) - e; }
static float torus(V p, float a, float b) { return length(float2(length(p.xy) - a, p.z)) - b; }
static float smin(float a, float b, float k) { float h = max(k - abs(a - b), 0.0) / k; return min(a, b) - h * h * k * .25; }
static float2 rot(float2 p, float a) { float c = cos(a), s = sin(a); return float2(c * p.x - s * p.y, s * p.x + c * p.y); }
struct H { float d; int m; V q; };
static void put(thread H& h, float d, int m, V q) { if (d < h.d) { h.d = d; h.m = m; h.q = q; } }
// 원두 봉투: 위로 갈수록 납작해지고 끝을 눌러 붙였다.
static float bag(V p, float w, float hh, float seed) {
  float t = clamp(p.y / hh, 0.0, 1.0), dep = mix(.44, .05, smoothstep(.45, .93, t)) , bulge = .05 * sin(t * 3.14) ;
  float wr = .012 * (fbm(p * V(3.2, 2.2, 3.2) + seed) - .5) * (1 + 3 * smoothstep(.5, .85, t));
  float d = box(p - V(0, hh * .5, 0), V(w - .04 * smoothstep(.6, .95, t) + bulge * .3, hh * .5, dep + bulge), .05) + wr;
  if (t > .9) d += .006 * sin(p.y * 90.0);
  return d * .75;
}
static float mug(V p, float r, float hh) {
  float o = cyl(p - V(0, hh * .5, 0), r - .05 * smoothstep(.35, 0.0, p.y), hh * .5, .05), in = cyl(p - V(0, hh * .5 + .07, 0), r - .06 - .05 * smoothstep(.35, 0.0, p.y), hh * .5, .03);
  float d = max(o, -in) * .7;
  V q = p - V(r + .1, hh * .52, 0);
  return p.x < r * .5 ? d : min(d, max(torus(q * V(1.15, 1, 1), hh * .27, .05), -(length(p.xz) - r + .03)) * .85);
}
static float leaf(V p, V at, float a, float b, float s) { p -= at; p.xy = rot(p.xy, a); p.xz = rot(p.xz, b); p.y -= s; float w = s * .62; V k = V(w, s, .035); float l = length(p / k); return (l - 1) * .035; }
static H map(V p) {
  H h = {1e5, 0, p};
  // 타일 벽
  if (p.z < 1.2) {
    float2 t = float2(1.5, .75); float row = floor(p.y / t.y); float2 c = float2(p.x + (fmod(abs(row), 2.0) > .5 ? .75 : 0.0), p.y); float2 id = floor(c / t), f = (fract(c / t) - .5) * t;
    float e = max(abs(f.x) - t.x * .5, abs(f.y) - t.y * .5); float tilt = (h3(V(id, 3)) - .5) * .012 * f.x + (h3(V(id, 9)) - .5) * .02 * f.y;
    put(h, (p.z + .05 * smoothstep(-.045, -.012, e) - tilt - .004 * noise(p * 4)) * .8, 1, V(id, e));
  } else put(h, p.z - .9, 1, V(0, 0, -1));
  // 카운터
  put(h, box(p - V(0, -.24, 1.6), V(12, .24, 1.9), .035), 2, p);
  put(h, box(p - V(0, -3, 1.3), V(12, 2.6, 1.75), .02), 3, p);
  // 선반
  put(h, box(p - V(-.2, 4.72, .85), V(5.5, .13, .85), .025), 2, p + V(3, 5, 9));
  for (int i = 0; i < 2; i++) { V q = p - V(i ? 4.2 : -4.6, 4.28, .06); put(h, min(box(q, V(.05, .33, .05), .015), box(q - V(0, .27, .62), V(.05, .03, .66), .015)), 4, q); }
  // 봉투 셋
  if (p.y < 3.4 && p.x < .9) {
    V a = p - V(-4.55, 0, 1.75); a.xz = rot(a.xz, .1); put(h, bag(a, .78, 2.75, 1), 10, a);
    V b = p - V(-2.65, 0, 1.55); b.xz = rot(b.xz, -.04); put(h, bag(b, .78, 2.75, 5), 11, b);
    V c = p - V(-.78, 0, 1.8); c.xz = rot(c.xz, -.12); put(h, bag(c, .78, 2.75, 9), 12, c);
  }
  // 라떼와 받침, 안내 카드
  if (p.y < 2.6 && p.x > .3) {
    V m = p - V(1.55, .12, 2.35); m.xz = rot(m.xz, .5); put(h, mug(m, .52, .82), 5, m); put(h, cyl(m - V(0, .7, 0), .475, .02, .005), 6, m);
    V s = p - V(1.55, .055, 2.35); put(h, cyl(s, .92 , .05 + .03 * smoothstep(.45, .92, length(s.xz)), .03) * .8, 5, s);
    V c = p - V(3.05, .02, 1.7); c.xz = rot(c.xz, -.16); c.y -= .53; V cc = c; cc.yz = rot(cc.yz, .12); put(h, box(cc, V(.72, .54, .02), .008), 13, cc);
    put(h, box(c - V(0, -.47, .02), V(.8, .06, .17), .02), 2, c + 3);
  }
  // 꽃병과 유칼립투스
  if (p.x > 3.1 && p.y < 5.4) {
    V v = p - V(4.75, 0, 1.55); float r = .3 + .24 * sin(clamp(v.y / 1.5, 0.0, 1.0) * 3.0 + .25); float d = max(abs(length(v.xz) - r) - .035, abs(v.y - .78) - .76); put(h, min(d, cyl(v - V(0, .05, 0), .33, .05, .02)) * .7, 7, v);
    if (v.y > .9) for (int b = 0; b < 5; b++) {
      float a = (float(b) - 2) * .2 + .03, z = (b % 2 ? .13 : -.12), L = 2.1 + .35 * float((b * 3) % 4) * .4; V q = v - V(0, 1.0, 0); q.xy = rot(q.xy, a); q.x += .09 * q.y * q.y * (a > 0 ? -.3 : .3); q.z -= z * q.y;
      if (length(q - V(0, clamp(q.y, 0.0, L), 0)) > .75) { put(h, length(q - V(0, clamp(q.y, 0.0, L), 0)) - .5, 8, q); continue; }
      put(h, (length(q - V(0, clamp(q.y, 0.0, L), 0)) - .018), 9, q);
      for (int i = 0; i < 6; i++) { float y = .45 + float(i) * L / 6.6, s = .24 - .017 * float(i); float sg = (i + b) % 2 ? 1 : -1;
        put(h, leaf(q, V(0, y, 0), sg * 1.05, .5 * sg + float(b), s) * .8, 8, q + float(i)); put(h, leaf(q, V(0, y + .1, 0), -sg * .95, .9 - float(i), s * .9) * .8, 8, q + float(i) * 2); }
    }
  }
  // 선반 위: 컵, 그림 액자, 통
  if (p.y > 4.7) {
    for (int i = 0; i < 3; i++) { V c = p - V(-4.75 + float(i) * 1.12, 4.85, .85); c.xz = rot(c.xz, 2.4 + float(i) * .35); put(h, mug(c, .43, .74), i == 1 ? 14 : 5, c); if (i != 1) { V d = c - V(0, .76, 0); d.xz = rot(d.xz, .5); put(h, mug(d, .43, .74), i == 0 ? 5 : 14, d); } }
    V f = p - V(-.1, 5.79, .42); f.yz = rot(f.yz, .1); put(h, max(box(f, V(1.72, .93, .06), .01), -box(f - V(0, 0, .06), V(1.62, .83, .03), .003)), 15, f); put(h, box(f - V(0, 0, .0), V(1.63, .84, .035), .002), 16, f);
    for (int i = 0; i < 2; i++) { V c = p - V(2.75 + float(i) * 1.15, 4.85, .85); float hh = i ? .62 : .78; put(h, cyl(c - V(0, hh, 0), .47, hh, .05), 17 + i, c); put(h, cyl(c - V(0, hh * 2 + .06, 0), .485, .07, .03), 2, c.yxz + 5); }
  }
  return h;
}
static V normal(V p) { float2 e = float2(.0012, -.0012); return normalize(e.xyy * map(p + e.xyy).d + e.yyx * map(p + e.yyx).d + e.yxy * map(p + e.yxy).d + e.xxx * map(p + e.xxx).d); }
static bool hit(V o, V d, float far, thread H& h, thread float& t) { t = .01; for (int i = 0; i < 170 && t < far; i++) { h = map(o + d * t); if (h.d < .0007 + t * .00006) return true; t += h.d; } return false; }
static V wood(V p) { p = p.yxz; V q = V(p.x * 3.2, p.y * .22, p.z * 3.2); float n = fbm(q * 1.3 + 3); float g = fract((p.z * 1.3 + n * 3.2 + p.x) * 1.6); float fine = noise(V(p.x * 60, p.y * 1.4, p.z * 60)); V a = mix(V(.30,.155,.075), V(.50,.29,.15), smoothstep(.1, .9, g) * .65 + n * .35); return a * (.8 + .32 * fine); }
struct M { V c; float rough, spec; };
static V lin(V c) { return pow(c, 2.2); }
static M mat(H h, V p, V n, texture2d<float> tx) {
  constexpr sampler sm(filter::linear, address::clamp_to_edge);
  M m = {V(.7), .6, .04}; V q = h.q;
  auto tex = [&](float2 uv, float2 at, float2 sz) { return lin(tx.sample(sm, (at + uv * sz) / float2(2048, 1024), level(1.0)).rgb); };
  switch (h.m) {
    case 1: { float e = q.z; bool grout = e > -.02; m.c = grout ? V(.56,.53,.48) * (.8 + .3 * noise(p * 30)) : V(.80,.79,.755) * (.955 + .07 * h3(V(q.xy, 1))); m.rough = grout ? .9 : .12; m.spec = grout ? .02 : .05; break; }
    case 2: m.c = wood(q); m.rough = .42; m.spec = .035; break;
    case 3: { float g = abs(fract(p.x / 1.7) - .5); m.c = V(.075,.13,.105) * (g > .488 ? .25 : 1); m.rough = .5; break; }
    case 4: m.c = V(.03); m.rough = .4; break;
    case 5: m.c = V(.82,.80,.76); m.rough = .14; m.spec = .05; break;
    case 6: { float2 u = q.xz; float r = length(u), a = atan2(u.y, u.x); float w = noise(V(u * 6, 2)) * .07; float f = smoothstep(.02, -.02, length(u - float2(0,.03)) - .24 - .07 * cos(a * 2 + 1.2) - w); f = max(f * (.45 + .55 * step(.0, sin(r * 48 + a * 1.0))), 0.0); m.c = mix(V(.40,.20,.085), V(.86,.76,.60), f); m.c = mix(m.c, V(.26,.115,.04), smoothstep(.38, .47, r)); m.rough = .3; break; }
    case 7: m.c = V(.42,.47,.45) * (.85 + .3 * fbm(p * 5)); m.rough = .35; break;
    case 8: m.c = mix(V(.16,.25,.17), V(.30,.37,.26), noise(q * 2.5)); m.rough = .55; break;
    case 9: m.c = V(.25,.17,.1); break;
    case 10: case 11: case 12: {
      V base = h.m == 10 ? V(.50,.35,.21) : h.m == 11 ? V(.055,.05,.047) : V(.66,.61,.52); m.c = base * (.88 + .22 * fbm(q * V(14, 3, 14))); m.rough = h.m == 11 ? .33 : .62;
      float2 u = float2(q.x / 1.08 + .5, 1 - (q.y - .32) / 1.35); if (q.z > .1 && all(u > 0) && all(u < 1)) { m.c = tex(u, float2(float(h.m - 10) * 512, 0), float2(512, 640)) * .88; m.rough = .5; }
      if (q.y > 2.48) m.c *= .9; break; }
    case 13: { float2 u = float2(q.x / 1.44 + .5, .5 - q.y / 1.08); m.c = q.z > .01 ? tex(clamp(u, .002, .998), float2(0, 640), float2(512, 384)) * .88 : V(.75); m.rough = .6; break; }
    case 14: m.c = V(.17,.30,.25); m.rough = .16; m.spec = .05; break;
    case 15: m.c = V(.045,.04,.035); m.rough = .35; break;
    case 16: { float2 u = float2(q.x / 3.26 + .5, .5 - q.y / 1.68); float2 k = (u - .5) * float2(1.22, 1.3) + .5; m.c = all(k > 0) && all(k < 1) ? tex(k, float2(512, 640), float2(768, 384)) * .88 : V(.82,.80,.75); m.rough = .25; break; }
    case 17: m.c = V(.74,.69,.60); m.rough = .3; break;
    case 18: m.c = V(.62,.33,.17); m.rough = .35; break;
  }
  return m;
}
static V cosdir(V n, thread R& r) { float a = r.f() * 6.2831853, z = r.f() * 2 - 1, s = sqrt(1 - z * z); return normalize(n + V(s * cos(a), s * sin(a), z) * .999); }
// 왼쪽 앞의 큰 창과 은은한 실내.
constant V Lp = V(-15, 1.5, 3.5), Lu = V(0, 9.5, 0), Lv = V(2.5, 0, 9);
constant V Le = V(15.5, 15.2, 14.6);
static V sky(V d) { V c = mix(V(.30,.255,.205), V(.46,.41,.35), d.y * .5 + .5); float t = (Lp.x - 0) / min(d.x, -.0001); V q = d * t; if (d.x < 0 && q.y > 1 && q.y < 11 && q.z > 3 && q.z < 13) { bool bar = abs(fract((q.z - 3) / 3.33) - .5) > .47 || abs(q.y - 6) < .12; c = bar ? V(.3) : V(7); } return c; }
kernel void trace(texture2d<float> tx [[texture(0)]], device float4* out [[buffer(0)]], constant U& u [[buffer(1)]], uint2 id [[thread_position_in_grid]]) {
  id.y += u.top; uint n = id.y * u.w + id.x; if (id.y >= u.h) return; V sum = 0;
  for (uint s = 0; s < u.spp; s++) {
    R r = {hashu(n * 7919u + (u.frame * u.spp + s) * 104729u)};
    float2 px = (float2(id) + float2(r.f(), r.f())) / float2(u.w, u.h) * 2 - 1; px.x *= float(u.w) / float(u.h); px.y = -px.y;
    px = rot(px, u.roll);
    V eye = V(.5, 5.0, 17), at = V(.05, 3.05, 1), f = normalize(at - eye), x = normalize(cross(f, V(0,1,0))), y = cross(x, f);
    V dir = normalize(f + (px.x * x + px.y * y) * .293);
    float foc = 15.1 / dot(dir, f), a = r.f() * 6.2831853, q = sqrt(r.f()) * .045; V fp = eye + dir * foc, o = eye + (x * cos(a) + y * sin(a)) * q; dir = normalize(fp - o);
    V thr = 1, col = 0; float skip = 9.5;
    o += dir * skip;
    for (int b = 0; b < 6; b++) {
      H h; float t; if (!hit(o, dir, 40, h, t)) { col += thr * min(sky(dir), b == 0 ? V(9) : V(7)) * (b == 0 ? .3 : 1); break; }
      V p = o + dir * t, nn = normal(p); if (dot(nn, dir) > 0) nn = -nn; M m = mat(h, p, nn, tx);
      float fr = m.spec + (1 - m.spec) * pow(1 - max(dot(-dir, nn), 0.0), 5.0) * (1 - m.rough * .75);
      o = p + nn * .004;
      if (r.f() < fr) { V rd = reflect(dir, nn); dir = normalize(rd + (cosdir(nn, r) - nn) * m.rough * m.rough * .9 ); if (dot(dir, nn) <= 0) break; continue; }
      thr *= m.c;
      V lp = Lp + Lu * r.f() + Lv * r.f(), L = lp - o; float d2 = dot(L, L), dl = sqrt(d2); L /= dl; V ln = normalize(cross(Lv, Lu)); ln = ln.x < 0 ? -ln : ln; float c = dot(nn, L), cl = dot(-L, ln);
      if (c > 0 && cl > 0) { H k; float tt; if (!hit(o, L, dl - .05, k, tt)) col += thr * Le * c * cl * 85.0 * 1.04 / (3.14159 * d2); }
      dir = cosdir(nn, r);
      if (b > 1) { float k = max(thr.x, max(thr.y, thr.z)); if (r.f() > k) break; thr /= k; }
      // 창은 위에서 따로 셈했으므로 다음에 창을 바로 만나면 더하지 않는다.
      H k; float tt; if (!hit(o, dir, 40, k, tt)) { V c = sky(dir); if (c.x < 1) col += thr * c; break; }
    }
    sum += min(col, V(5));
  }
  out[n] += float4(sum, u.spp);
}
"""
let a = CommandLine.arguments, W = Int(a[3])!, H = Int(a[4])!, spp = Int(a[5])!, roll: Float = 0
let dev = MTLCreateSystemDefaultDevice()!, q = dev.makeCommandQueue()!
let o = MTLCompileOptions(); let lib: MTLLibrary
do { lib = try dev.makeLibrary(source: src, options: o) } catch { print(error); exit(1) }
let pipe = try! dev.makeComputePipelineState(function: lib.makeFunction(name: "trace")!)
let lab = NSBitmapImageRep(data: try! Data(contentsOf: URL(fileURLWithPath: a[1])))!.cgImage!
let td = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: 2048, height: 1024, mipmapped: true), tx = dev.makeTexture(descriptor: td)!
let lc = CGContext(data: nil, width: 2048, height: 1024, bitsPerComponent: 8, bytesPerRow: 8192, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
lc.draw(lab, in: CGRect(x: 0, y: 0, width: 2048, height: 1024)); tx.replace(region: MTLRegionMake2D(0, 0, 2048, 1024), mipmapLevel: 0, withBytes: lc.data!, bytesPerRow: 8192)
let mb = q.makeCommandBuffer()!, be = mb.makeBlitCommandEncoder()!; be.generateMipmaps(for: tx); be.endEncoding(); mb.commit(); mb.waitUntilCompleted()
let buf = dev.makeBuffer(length: W * H * 16, options: .storageModeShared)!; memset(buf.contents(), 0, W * H * 16)
struct U { var w, h, frame, spp: UInt32; var roll: Float, top: UInt32 }
let t0 = Date(), band = 64, kept = URL(fileURLWithPath: a[2] + "/light.raw")   // 한 번 셈한 빛. 지우면 다시 그린다.
if let d = try? Data(contentsOf: kept), d.count == buf.length { d.copyBytes(to: buf.contents().assumingMemoryBound(to: UInt8.self), count: d.count) } else {
for f in 0..<max(1, spp / 4) { for y in stride(from: 0, to: H, by: band * 4) {   // 화면이 멈추지 않게 조금씩 나눠 셈한다.
    var u = U(w: UInt32(W), h: UInt32(H), frame: UInt32(f), spp: 4, roll: roll, top: UInt32(y)); let c = q.makeCommandBuffer()!, e = c.makeComputeCommandEncoder()!
    e.setComputePipelineState(pipe); e.setTexture(tx, index: 0); e.setBuffer(buf, offset: 0, index: 0); e.setBytes(&u, length: MemoryLayout<U>.stride, index: 1)
    e.dispatchThreads(MTLSize(width: W, height: min(band * 4, H - y), depth: 1), threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 1))
    e.endEncoding(); c.commit(); c.waitUntilCompleted(); if let e = c.error { print(e); exit(1) }
} }
try! Data(bytes: buf.contents(), count: buf.length).write(to: kept)
}
print(String(format: "%.1f초", Date().timeIntervalSince(t0)))
let p = buf.contents().assumingMemoryBound(to: Float.self), sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
func film(_ x: Float) -> Float { let x = max(0, x); return min(1, (x * (2.51 * x + 0.03)) / (x * (2.43 * x + 0.59) + 0.14)) }
/// dim이면 해 진 뒤 노란 등 아래에서 어둡게 찍힌 사진.
func develop(dim: Bool) -> CGImage {
    let out = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W * 4, space: sRGB, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!, d = out.data!.assumingMemoryBound(to: UInt8.self)
    srand48(5)
    for i in 0..<W * H {
        let n = p[i * 4 + 3], x = Float(i % W) / Float(W) - 0.5, y = Float(i / W) / Float(H) - 0.5, v = 1 - 0.35 * (x * x + y * y)
        var c = [p[i * 4] / n, p[i * 4 + 1] / n, p[i * 4 + 2] / n].map { $0 * v * (dim ? 0.25 : 0.85) }
        if dim { c[0] *= 1.02; c[2] *= 0.86 }
        let g = Float(drand48() + drand48() - 1) * (dim ? 0.014 : 0.008)
        for k in 0..<3 { d[i * 4 + k] = UInt8(max(0, min(255, (pow(film(c[k]), 1 / 2.2) + g) * 255 + 0.5))) }
    }
    return out.makeImage()!
}
/// 빈 모서리가 없게 안쪽만 잘라 시계 방향으로 deg도 기울인다.
func save(_ i: CGImage, _ deg: Double, _ name: String) {
    let a = 4.5 * Double.pi / 180, k = 1 / (cos(a) + sin(a) * Double(W) / Double(H)), w = Int(Double(W) * k) / 2 * 2, h = Int(Double(H) * k) / 2 * 2
    let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: sRGB, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    c.interpolationQuality = .high; c.translateBy(x: Double(w) / 2, y: Double(h) / 2); c.rotate(by: -deg * .pi / 180)
    c.draw(i, in: CGRect(x: -Double(W) / 2, y: -Double(H) / 2, width: Double(W), height: Double(H)))
    try! NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: a_(name)))
}
func a_(_ n: String) -> String { a[2] + "/" + n + ".png" }
save(develop(dim: false), 4.5, "crooked"); save(develop(dim: true), 0, "dim")
