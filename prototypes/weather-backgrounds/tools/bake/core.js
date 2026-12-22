// Offline renderer: turns a three.js scene into relightable layers ("a plate").
// Distances are metres. three.js looks down -z, the prototype looks down +z, so z flips on the way in and out.
import * as THREE from 'three';
import { GLTFLoader } from 'three/addons/loaders/GLTFLoader.js';

export const CACHE = '/cache/';
export const PITCH = .30, FOV = 60;
/** Sun positions baked into the plate: [elevation, azimuth] in degrees. The live shader blends along each side. */
export const SUNS = [[3, -9], [14, -62], [26, -128], [3, 9], [14, 62], [26, 128]];

export const renderer = new THREE.WebGLRenderer({ antialias: false, powerPreference: 'high-performance' });
renderer.autoClear = false; renderer.info.autoReset = false;
renderer.debug.onShaderError = (gl, p, vs, fs) => { throw new Error('shader: ' + (gl.getShaderInfoLog(vs) || '') + (gl.getShaderInfoLog(fs) || '') + gl.getProgramInfoLog(p)); };
const gl = renderer.getContext(); gl.getExtension('EXT_color_buffer_float'); gl.getExtension('EXT_float_blend');

/** Repeatable random numbers. */
export function random(seed) { let a = seed >>> 0; return () => { a = a + 0x6D2B79F5 | 0; let t = Math.imul(a ^ a >>> 15, 1 | a); t = t + Math.imul(t ^ t >>> 7, 61 | t) ^ t; return ((t ^ t >>> 14) >>> 0) / 4294967296; }; }
const halton = (i, b) => { let f = 1, r = 0; while (i > 0) { f /= b; r += f * (i % b); i = Math.floor(i / b); } return r; };
export const clamp = (x, a, b) => Math.min(b, Math.max(a, x));
export const smooth = (a, b, x) => { const t = clamp((x - a) / (b - a), 0, 1); return t * t * (3 - 2 * t); };
export const mix = (a, b, t) => a + (b - a) * t;
const h2 = (x, y) => { let n = Math.imul(x, 374761393) + Math.imul(y, 668265263) | 0; n = Math.imul(n ^ n >>> 13, 1274126177); return ((n ^ n >>> 16) >>> 0) / 4294967296; };
export function noise(x, y) { const i = Math.floor(x), j = Math.floor(y); let u = x - i, v = y - j; u = u * u * u * (u * (u * 6 - 15) + 10); v = v * v * v * (v * (v * 6 - 15) + 10);
  return mix(mix(h2(i, j), h2(i + 1, j), u), mix(h2(i, j + 1), h2(i + 1, j + 1), u), v); }
export function fbm(x, y, n = 5) { let s = 0, a = .5; for (let i = 0; i < n; i++) { s += a * noise(x, y); [x, y] = [(x * .8 - y * .6) * 2.03 + 7.1, (x * .6 + y * .8) * 2.03 + 3.3]; a *= .5; } return s; }

// ───────── Materials: one shader, four jobs (shadow, layers, light, impostor) ─────────
const S = {   // uniforms shared by every material
  uJob: { value: 0 }, uLight: { value: new THREE.Vector3(0, 1, 0) }, uFace: { value: new THREE.Vector3(0, 0, 1) }, uEye: { value: new THREE.Vector3() },
  uShadow0: { value: null }, uShadow1: { value: null }, uShadow2: { value: null }, uTo: { value: [0, 1, 2].map(() => new THREE.Matrix4()) }, uTexel: { value: new THREE.Vector3() },
};
export const NOISE = /* glsl */`
float h1(vec2 p) { vec3 q = fract(vec3(p.xyx) * .1031); q += dot(q, q.yzx + 33.33); return fract((q.x + q.y) * q.z); }
float vn(vec2 p) { vec2 i = floor(p), f = fract(p); f = f*f*(3.-2.*f); vec2 e = vec2(0, 1); return mix(mix(h1(i), h1(i+e.yx), f.x), mix(h1(i+e.xy), h1(i+e.yy), f.x), f.y); }
float fbm(vec2 p, int n) { float s = 0., a = .5; for (int i = 0; i < n; i++) { s += a * vn(p); p = mat2(.8,.6,-.6,.8) * p * 2.03 + 7.1; a *= .5; } return s; }
`;
const VERT = /* glsl */`
out vec3 vWorld, vN, vTint; out vec2 vUv, vUv2; flat out vec4 vSeed;
#ifdef TINT
in vec3 aTint;
#endif
#ifdef SEED
in vec4 aSeed;
#endif
#ifdef USE_INSTANCING
#define M (modelMatrix * instanceMatrix)
#else
#define M modelMatrix
#endif
uniform vec3 uFace, uEye; uniform int uJob;
void main() {
  vUv = uv; vUv2 = uv; vTint = vec3(1.); vSeed = vec4(0.);
#ifdef TINT
  vTint = aTint;
#endif
#ifdef SEED
  vSeed = aSeed;
#endif
#ifdef BILLBOARD
  vec4 root = M * vec4(0., 0., 0., 1.); float size = length((M * vec4(0., 1., 0., 0.)).xyz);
  vec3 to = uJob == 0 ? uLight0() : normalize(vec3(uEye.x - root.x, 0., uEye.z - root.z)); to.y = 0.; to = normalize(to + vec3(1e-5, 0., 0.));
  vec3 right = normalize(cross(vec3(0., 1., 0.), to)); vWorld = root.xyz + (right * position.x + vec3(0., position.y, 0.)) * size; vN = to;
  vUv2 = vec2(vSeed.y > .5 ? 1. - uv.x : uv.x, uv.y);
#else
  vec4 w = M * vec4(position, 1.); vWorld = w.xyz; vN = normalize(mat3(M) * normal);
#endif
  gl_Position = projectionMatrix * viewMatrix * vec4(vWorld, 1.);
}`.replace('uLight0()', 'uLight').replace('uniform vec3 uFace, uEye;', 'uniform vec3 uFace, uEye, uLight;');
const FRAG = body => /* glsl */`
precision highp float; precision highp int;
in vec3 vWorld, vN, vTint; in vec2 vUv, vUv2; flat in vec4 vSeed;
layout(location = 0) out vec4 o0; 
#ifdef LAYERS
layout(location = 1) out vec4 o1; layout(location = 2) out vec4 o2;
#endif
uniform int uJob; uniform vec3 uLight, uEye; uniform sampler2D uShadow0, uShadow1, uShadow2; uniform mat4 uTo[3]; uniform vec3 uTexel;
struct Surface { vec3 albedo, n; float alpha, glow, gloss, thin, ao, push; };
${NOISE}
vec3 bump(vec3 n, vec3 t, vec2 uv, float k) {   // tangent frame from derivatives
  vec3 p1 = dFdx(vWorld), p2 = dFdy(vWorld); vec2 u1 = dFdx(uv), u2 = dFdy(uv); vec3 a = cross(p2, n), b = cross(n, p1);
  vec3 T = a * u1.x + b * u2.x, B = a * u1.y + b * u2.y; float m = 1. / sqrt(max(max(dot(T, T), dot(B, B)), 1e-20));
  t = t * 2. - 1.; t.xy *= k; return normalize(T * m * t.x + B * m * t.y + n * t.z);
}
${body}
float lit(vec3 p, vec3 n) {
  float slope = 1. + 2. * (1. - max(dot(n, uLight), 0.));
#define TRY(i, map) { vec4 a = uTo[i] * vec4(p + n * uTexel[i] * slope, 1.); vec3 q = a.xyz * .5 + .5; if (all(lessThan(abs(a.xy), vec2(.985)))) return step(q.z - 2e-5, texture(map, q.xy).r); }
  TRY(0, uShadow0) TRY(1, uShadow1) TRY(2, uShadow2)
  return 1.;
}
void main() {
  vec3 n = normalize(vN);
#ifdef TWO_SIDED
  if (!gl_FrontFacing) n = -n;
#endif
  Surface s = Surface(vec3(.5), n, 1., 0., 0., 0., 1., 0.); surface(s); s.albedo *= vTint;
  if (s.alpha < .5) discard;
  if (uJob == 0) { o0 = vec4(1.); return; }
  if (uJob == 2) {
    float c = dot(s.n, uLight), e = mix(max(c, 0.), abs(c) * .5 + .18, s.thin);
    // The true surface, not just its bumps, must face the light.
    float facing = max(s.thin, smoothstep(-.02, .06, dot(n, uLight)));
    o0 = vec4(e > 0. ? e * facing * lit(vWorld + uLight * s.push, n) * s.ao : 0.); return;
  }
#ifdef LAYERS
  float km = length(vWorld - uEye) / 1000.;
  o0 = vec4(s.albedo, 1.); o1 = vec4(s.n * .5 + .5, s.glow); o2 = vec4(clamp(log2(km / .002) / log2(40. / .002), 0., 1.), s.gloss, s.ao, 1.);
#endif
}`;
const STANDARD = /* glsl */`
uniform sampler2D map, normalMap; uniform vec3 color; uniform float bumpiness, thin, cut, grey, up;
void surface(inout Surface s) { vec4 t = texture(map, vUv); // JPEG leaves have no alpha: their background is pure black, so cut on brightness and undo the darkened edge.
  float key = max(t.r, max(t.g, t.b)); s.alpha = cut < 0. ? step(.012, key) : cut > 0. ? step(cut, t.a) : 1.; if (cut < 0.) t.rgb *= clamp(.05 / max(key, .012), 1., 3.); s.albedo = mix(t.rgb, vec3(dot(t.rgb, vec3(.33))), grey) * color; s.thin = thin;
  if (bumpiness > 0. && uJob != 0) s.n = bump(s.n, texture(normalMap, vUv).xyz, vUv, bumpiness);
  s.n = normalize(mix(s.n, vec3(0., 1., 0.), up)); }`;
const all = new Set();
/** @param body GLSL that defines `void surface(inout Surface s)`. */
export function material(body, uniforms = {}, { twoSided = false, billboard = false, tint = false, seed = false } = {}) {
  const make = layers => new THREE.ShaderMaterial({ glslVersion: THREE.GLSL3, vertexShader: VERT, fragmentShader: FRAG(body), uniforms: { ...S, ...uniforms }, side: twoSided ? THREE.DoubleSide : THREE.FrontSide,
    defines: { ...(layers && { LAYERS: 1 }), ...(twoSided && !billboard && { TWO_SIDED: 1 }), ...(billboard && { BILLBOARD: 1 }), ...(tint && { TINT: 1 }), ...(seed && { SEED: 1 }) } });
  const m = make(false); m.shadowSide = THREE.DoubleSide; m.userData.layers = make(true); all.add(m); return m;
}
const flat = new THREE.DataTexture(new Uint8Array([128, 128, 255, 255]), 1, 1); flat.needsUpdate = true;
export function standard(src, { color = [1, 1, 1], thin = 0, bumpiness = 1, keyed = false, grey = 0, up = 0 } = {}) {
  for (const t of [src.map, src.normalMap]) if (t) t.anisotropy = 16;
  const cut = src.transparent && keyed ? -1 : src.alphaTest || (src.transparent ? .5 : 0) || 0;
  return material(STANDARD, { map: { value: src.map }, normalMap: { value: src.normalMap ?? flat }, color: { value: new THREE.Vector3(...color) }, bumpiness: { value: src.normalMap ? bumpiness : 0 }, thin: { value: thin }, cut: { value: cut }, grey: { value: grey }, up: { value: up } },
    { twoSided: src.side === THREE.DoubleSide || cut !== 0, tint: true });
}

// ───────── Loading ─────────
const textures = new THREE.TextureLoader(), models = new GLTFLoader();
export async function texture(path, colour = false) { const t = await textures.loadAsync(CACHE + path); t.wrapS = t.wrapT = THREE.RepeatWrapping; t.anisotropy = 16; if (colour) t.colorSpace = THREE.SRGBColorSpace; return t; }
export const ground = async id => ({ color: { value: await texture(`textures/${id}/color.jpg`, true) }, normal: { value: await texture(`textures/${id}/normal.jpg`) } });
/** A scanned model as a list of variants; each has its base at the origin: { parts: [[geometry, material]], height, radius }. */
export async function model(id, options = {}) {
  const keyed = !(await (await fetch(`${CACHE}models/${id}/model.gltf`)).json()).images.some(i => i.mimeType === 'image/png'); options = { keyed, ...options };
  const { scene } = await models.loadAsync(`${CACHE}models/${id}/model.gltf`); scene.updateMatrixWorld(true);
  const cache = new Map(), groups = new Map();
  scene.traverse(o => { if (!o.isMesh) return; const top = (() => { let p = o; while (p.parent && p.parent !== scene) p = p.parent; return p; })(); (groups.get(top) ?? groups.set(top, []).get(top)).push(o); });
  return [...groups].map(([top, meshes]) => {
    const parts = meshes.map(o => { const g = o.geometry.clone().applyMatrix4(o.matrixWorld); if (!cache.has(o.material)) cache.set(o.material, standard(o.material, options)); return [g, cache.get(o.material)]; });
    const box = new THREE.Box3(); for (const [g] of parts) { g.computeBoundingBox(); box.union(g.boundingBox); }
    const c = box.getCenter(new THREE.Vector3()); for (const [g] of parts) { g.translate(-c.x, -box.min.y, -c.z); g.boundingSphere = null; }
    const size = box.getSize(new THREE.Vector3()); return { name: top.name, parts, height: size.y, radius: Math.hypot(size.x, size.z) / 2, triangles: parts.reduce((n, [g]) => n + (g.index?.count ?? g.attributes.position.count) / 3, 0) };
  });
}
/** Elevation tiles as a sampler: metres east and south of the centre -> metres above sea level. */
export async function elevation(name) {
  const info = await (await fetch(`${CACHE}elevation/${name}/info.json`)).json(), n = info.across * 256, data = new Float32Array(n * n);
  const c = new OffscreenCanvas(256, 256).getContext('2d', { willReadFrequently: true });
  for (let ty = 0; ty < info.across; ty++) for (let tx = 0; tx < info.across; tx++) {
    const b = await createImageBitmap(await (await fetch(`${CACHE}elevation/${name}/${tx}-${ty}.png`)).blob(), { colorSpaceConversion: 'none', premultiplyAlpha: 'none' }); c.drawImage(b, 0, 0);
    const p = c.getImageData(0, 0, 256, 256).data; for (let y = 0; y < 256; y++) for (let x = 0; x < 256; x++) { const k = (y * 256 + x) * 4; data[(ty * 256 + y) * n + tx * 256 + x] = p[k] * 256 + p[k + 1] + p[k + 2] / 256 - 32768; }
  }
  const at = (x, y) => data[clamp(y, 0, n - 1) * n + clamp(x, 0, n - 1)], w = t => [(-t + 2 * t * t - t * t * t) / 2, (2 - 5 * t * t + 3 * t * t * t) / 2, (t + 4 * t * t - 3 * t * t * t) / 2, (t * t * t - t * t) / 2];
  const sample = (east, south) => { const x = east / info.metres + n / 2, y = south / info.metres + n / 2, i = Math.floor(x), j = Math.floor(y), a = w(x - i), b = w(y - j); let s = 0;
    for (let v = 0; v < 4; v++) for (let u = 0; u < 4; u++) s += a[u] * b[v] * at(i + u - 1, j + v - 1); return s; };
  return Object.assign(sample, { data, n, metres: info.metres });
}

// ───────── Geometry helpers ─────────
/** Turns scene metres (x right, z behind) into elevation-map metres for a camera at map pixel (px, py) of a 660-wide survey picture. */
export const facing = (e, px, py, heading) => { const k = e.n * e.metres / 660, h = heading * Math.PI / 180, ox = (px - 330) * k, oy = (py - 330) * k;
  return (x, z) => e(ox + x * Math.cos(h) - z * Math.sin(h), oy + x * Math.sin(h) + z * Math.cos(h)); };
/** Ground that gets finer towards the camera. height(x, z) in metres, z negative ahead. */
export function terrain(height, mat, { near, far, rows = 1300, cols = 1500, half = 55, eyeX = 0, bend = 1 }) {
  const P = new Float32Array(rows * cols * 3), N = new Float32Array(rows * cols * 3), UV = new Float32Array(rows * cols * 2), I = new Uint32Array((rows - 1) * (cols - 1) * 6);
  let k = 0; for (let r = 0; r < rows; r++) for (let c = 0; c < cols; c++, k++) { const d = near * Math.pow(far / near, Math.pow(r / (rows - 1), bend)), a = (c / (cols - 1) * 2 - 1) * half * Math.PI / 180, x = eyeX + Math.tan(a) * d, z = -d; P.set([x, height(x, z), z], k * 3); }
  k = 0; for (let r = 0; r < rows - 1; r++) for (let c = 0; c < cols - 1; c++) { const a = r * cols + c, b = a + 1, d = a + cols, e = d + 1; I.set([a, b, d, b, e, d], k); k += 6; }
  const g = new THREE.BufferGeometry(); g.setAttribute('position', new THREE.BufferAttribute(P, 3)); g.setAttribute('normal', new THREE.BufferAttribute(N, 3)); g.setAttribute('uv', new THREE.BufferAttribute(UV, 2)); g.setIndex(new THREE.BufferAttribute(I, 1)); g.computeVertexNormals();
  return new THREE.Mesh(g, mat);
}
/** A coarse copy for small or distant use: merges vertices that fall in the same grid cell. */
export function coarse(variant, cells = 14) {
  const cell = Math.max(variant.height, variant.radius) / cells;
  return { ...variant, parts: variant.parts.map(([g, mat]) => { const p = g.attributes.position, index = g.index?.array ?? Array.from({ length: p.count }, (_, i) => i), first = new Map(), to = new Uint32Array(p.count);
    for (let i = 0; i < p.count; i++) { const k = `${Math.round(p.getX(i) / cell)},${Math.round(p.getY(i) / cell)},${Math.round(p.getZ(i) / cell)}`; if (!first.has(k)) first.set(k, i); to[i] = first.get(k); }
    const keep = []; for (let i = 0; i < index.length; i += 3) { const [a, b, c] = [to[index[i]], to[index[i + 1]], to[index[i + 2]]]; if (a !== b && b !== c && a !== c) keep.push(a, b, c); }
    const out = g.clone(); out.setIndex(keep); return [out, mat]; }) };
}
/** Many copies of one variant. places: [{x, y, z, scale, turn, lean, tint}] */
export function scatter(variant, places) {
  const group = new THREE.Group(); if (!places.length) return group; const m = new THREE.Matrix4(), q = new THREE.Quaternion(), e = new THREE.Euler(), tint = new Float32Array(places.length * 3);
  places.forEach((p, i) => tint.set(p.tint ?? [1, 1, 1], i * 3));
  for (const [g, mat] of variant.parts) { const geo = g.clone(); geo.setAttribute('aTint', new THREE.InstancedBufferAttribute(tint, 3)); const mesh = new THREE.InstancedMesh(geo, mat, places.length);
    places.forEach((p, i) => { q.setFromEuler(e.set(p.lean ?? 0, p.turn ?? 0, p.roll ?? 0, 'YXZ')); m.compose(new THREE.Vector3(p.x, p.y, p.z), q, typeof p.scale === 'object' ? new THREE.Vector3(...p.scale) : new THREE.Vector3().setScalar(p.scale ?? 1)); mesh.setMatrixAt(i, m); }); group.add(mesh); }
  return group;
}

// ───────── Rendering ─────────
const target = (w, h, extra = {}) => new THREE.WebGLRenderTarget(w, h, { type: THREE.FloatType, minFilter: THREE.NearestFilter, magFilter: THREE.NearestFilter, ...extra });
const quadCamera = new THREE.OrthographicCamera(-1, 1, 1, -1, 0, 1), quad = new THREE.Mesh(new THREE.PlaneGeometry(2, 2)); quad.frustumCulled = false; const quadScene = new THREE.Scene().add(quad);
const adder = new THREE.ShaderMaterial({ glslVersion: THREE.GLSL3, vertexShader: 'void main() { gl_Position = vec4(position.xy, 0., 1.); }', fragmentShader: 'precision highp float; uniform sampler2D t; uniform float k; out vec4 o; void main() { o = texelFetch(t, ivec2(gl_FragCoord.xy), 0) * k; }',
  uniforms: { t: { value: null }, k: { value: 1 } }, blending: THREE.CustomBlending, blendSrc: THREE.OneFactor, blendDst: THREE.OneFactor, blendSrcAlpha: THREE.OneFactor, blendDstAlpha: THREE.OneFactor, depthTest: false, depthWrite: false });
function add(texture, to, k) { adder.uniforms.t.value = texture; adder.uniforms.k.value = k; quad.material = adder; renderer.setRenderTarget(to); renderer.render(quadScene, quadCamera); }
const wipe = t => { renderer.setRenderTarget(t); renderer.setClearColor(0, 0); renderer.clear(); };
const MAP = 4096, shadow = () => new THREE.WebGLRenderTarget(MAP, MAP, { depthTexture: new THREE.DepthTexture(MAP, MAP, THREE.FloatType), minFilter: THREE.NearestFilter, magFilter: THREE.NearestFilter });
const shadowMaps = []; const lightCamera = new THREE.OrthographicCamera();
function swap(scene, layers) { scene.traverse(o => { if (!o.isMesh) return; o.userData.base ??= o.material; o.material = layers ? o.userData.base.userData.layers : o.userData.base; o.frustumCulled = false; }); }
const noShadows = () => { for (const i of [0, 1, 2]) S['uShadow' + i].value = null; };
function shadows(scene, dir, boxes) {
  const maps = [0, 1, 2].map(i => shadowMaps[i] ??= shadow()), wide = boxes.at(-1); noShadows(); S.uLight.value.copy(dir); S.uJob.value = 0;
  maps.forEach((map, i) => {
    if (i >= boxes.length) { S.uTo.value[i].copy(S.uTo.value[0]); return; }
    const to = S.uTo.value[i], { centre, radius } = boxes[i], up = Math.abs(dir.y) > .95 ? new THREE.Vector3(1, 0, 0) : new THREE.Vector3(0, 1, 0), reach = wide.radius * 2;
    Object.assign(lightCamera, { left: -radius, right: radius, top: radius, bottom: -radius, near: 0, far: reach * 2 }); lightCamera.up.copy(up); lightCamera.position.copy(centre).addScaledVector(dir, reach); lightCamera.lookAt(centre); lightCamera.updateProjectionMatrix(); lightCamera.updateMatrixWorld(true);
    to.multiplyMatrices(lightCamera.projectionMatrix, lightCamera.matrixWorldInverse); S.uTexel.value.setComponent(i, radius * 2 / MAP * 1.2);
    renderer.setRenderTarget(map); renderer.clear(); renderer.render(scene, lightCamera);
  });
  maps.forEach((m, i) => S['uShadow' + i].value = m.depthTexture);
}
export const toward = (el, az) => { const e = el * Math.PI / 180, a = az * Math.PI / 180; return new THREE.Vector3(Math.sin(a) * Math.cos(e), Math.sin(e), -Math.cos(a) * Math.cos(e)); };

/**
 * Renders every layer. jitter(i) nudges the camera by a sub-pixel amount.
 * Returns float RGBA arrays, rows bottom-up: colour, normal+glow, depth+gloss+ao, and one light value per sun plus sky.
 */
export async function capture(scene, camera, jitter, w, h, boxes, { samples = 32, sun = 24, sky = 160, suns = SUNS, onStep = () => {} } = {}) {
  const layers = target(w, h, { count: 3 }), light = target(w, h), sums = [0, 1, 2].map(() => target(w, h, { depthBuffer: false })), lightSums = Array.from({ length: suns.length + 1 }, () => target(w, h, { depthBuffer: false }));
  [...sums, ...lightSums].forEach(wipe); S.uEye.value.setFromMatrixPosition(camera.matrixWorld);
  swap(scene, true); S.uJob.value = 1; noShadows();
  for (let i = 0; i < samples; i++) { jitter(i); wipe(layers); renderer.render(scene, camera); sums.forEach((s, k) => add(layers.textures[k], s, 1 / samples)); if (i % 8 === 7) { gl.finish(); await onStep(`layers ${i + 1}`); } }
  swap(scene, false);
  const shine = async (dirs, sum, k, name) => { for (let i = 0; i < dirs.length; i++) { shadows(scene, dirs[i], boxes); S.uJob.value = 2; jitter(i); wipe(light); renderer.render(scene, camera); add(light.texture, sum, k); if (i % 4 === 3) { gl.finish(); await onStep(`${name} ${i + 1}`); } } };
  for (let s = 0; s < suns.length; s++) await shine(Array.from({ length: sun }, (_, i) => { const r = .55 * Math.sqrt(halton(i + 1, 2)), a = halton(i + 1, 3) * 6.283; return toward(suns[s][0] + r * Math.sin(a), suns[s][1] + r * Math.cos(a)); }), lightSums[s], 1 / sun, `sun ${s}`);
  // Uniform sky: an open, level surface gets exactly 1.
  await shine(Array.from({ length: sky }, (_, i) => { const y = (i + .5) / sky, a = i * 2.39996323, r = Math.sqrt(1 - y * y); return new THREE.Vector3(Math.cos(a) * r, y, Math.sin(a) * r); }), lightSums[suns.length], 2 / sky, 'sky');
  const read = t => { const p = new Float32Array(w * h * 4); renderer.readRenderTargetPixels(t, 0, 0, w, h, p); return p; };
  const colour = read(sums[0]), cover = new Float32Array(w * h); for (let i = 0; i < w * h; i++) cover[i] = colour[i * 4 + 3];
  const out = { cover, colour, normal: read(sums[1]), extra: read(sums[2]), light: lightSums.map(read) };
  [layers, light, ...sums, ...lightSums].forEach(t => t.dispose()); return out;
}
/** Sub-pixel jitter for a camera that sees only part of the full picture. */
export const viewJitter = (camera, fullW, fullH, x, y, w, h) => i => { camera.setViewOffset(fullW, fullH, x + halton(i + 1, 2) - .5, y + halton(i + 1, 3) - .5, w, h); camera.updateProjectionMatrix(); };

/** Flattens a heavy model into pictures from several sides, for use as thousands of distant copies. */
export async function impostor(variant, { views = 6, size = 512, sky = 72, samples = 24 } = {}) {
  const H = variant.height, R = Math.max(...variant.parts.map(([g]) => { g.computeBoundingBox(); const b = g.boundingBox; return Math.max(-b.min.x, b.max.x, -b.min.z, b.max.z); })) * 1.02, w = Math.max(32, Math.round(size * 2 * R / H)), h = size;
  const colour = new Uint8Array(w * views * h * 4), normal = new Uint8Array(w * views * h * 4), scene = new THREE.Scene().add(scatter(variant, [{ x: 0, y: 0, z: 0 }]));
  const box = { centre: new THREE.Vector3(0, H / 2, 0), radius: Math.hypot(R, H / 2) * 1.05 };
  for (let v = 0; v < views; v++) {
    scene.children[0].rotation.y = v / views * Math.PI * 2; scene.updateMatrixWorld(true);
    const camera = new THREE.OrthographicCamera(-R, R, H, 0, 0, 20 * R); camera.position.set(0, 0, 10 * R); camera.updateMatrixWorld(true);
    const c = await capture(scene, camera, viewJitter(camera, w, h, 0, 0, w, h), w, h, [box], { samples, sky, suns: [] });
    bleed(w, h, c.colour, [c.colour, c.normal, c.light[0]]);
    for (let y = 0; y < h; y++) for (let x = 0; x < w; x++) { const i = (y * w + x) * 4, o = (y * w * views + v * w + x) * 4, k = 1;
      for (let j = 0; j < 3; j++) { colour[o + j] = 255 * Math.sqrt(clamp(c.colour[i + j] * k, 0, 1)); normal[o + j] = 255 * clamp(c.normal[i + j] * k, 0, 1); }
      colour[o + 3] = c.cover[y * w + x] * 255; normal[o + 3] = 255 * clamp(c.light[0][i] * k * 1.25, 0, 1); }
  }
  const tex = data => { const t = new THREE.DataTexture(data, w * views, h); t.minFilter = THREE.LinearMipmapLinearFilter; t.magFilter = THREE.LinearFilter; t.generateMipmaps = true; t.anisotropy = 8; t.needsUpdate = true; return t; };
  const geometry = new THREE.PlaneGeometry(2 * R / H, 1).translate(0, .5, 0);
  return { geometry, views, aspect: 2 * R / H, height: H, colour: tex(colour), normal: tex(normal) };
}
/** places: [{x, y, z, height, tint}]. squeeze narrows the plant; open (0..1) lights it like level ground, for grass. */
export function forest(imp, places, seed = 1, { squeeze = 1, open = 0 } = {}) {
  const rnd = random(seed), n = places.length, mesh = new THREE.InstancedMesh(imp.geometry.clone().scale(squeeze, 1, 1), material(/* glsl */`
    uniform sampler2D colour, nor; uniform float views, open;
    void surface(inout Surface s) { vec2 u = vec2((clamp(vUv2.x, .004, .996) + floor(vSeed.x * views)) / views, vUv2.y); vec4 c = texture(colour, u), t = texture(nor, u); s.alpha = step(.42, c.a); s.albedo = c.rgb * c.rgb;
      vec3 n = t.xyz * 2. - 1.; if (vSeed.y > .5) n.x = -n.x; vec3 F = normalize(vN), R = normalize(cross(vec3(0., 1., 0.), F)); s.n = normalize(R * n.x + vec3(0., 1., 0.) * n.y + F * n.z + 1e-4); s.n = normalize(mix(s.n, vec3(0., 1., 0.), open)); s.ao = mix(mix(.35, 1., smoothstep(.05, .75, t.a)), 1., open); s.thin = .45; s.push = vSeed.z; }`,
    { colour: { value: imp.colour }, nor: { value: imp.normal }, views: { value: imp.views }, open: { value: open } }, { billboard: true, twoSided: true, tint: true, seed: true }), n);
  const tint = new Float32Array(n * 3), seeds = new Float32Array(n * 4), m = new THREE.Matrix4();
  places.forEach((p, i) => { mesh.setMatrixAt(i, m.makeScale(p.height, p.height, p.height).setPosition(p.x, p.y, p.z)); tint.set(p.tint ?? [1, 1, 1], i * 3); seeds.set([rnd() * .999, rnd(), p.height * imp.aspect * .42, 0], i * 4); });
  mesh.geometry.setAttribute('aTint', new THREE.InstancedBufferAttribute(tint, 3)); mesh.geometry.setAttribute('aSeed', new THREE.InstancedBufferAttribute(seeds, 4)); return mesh;
}
/** Spreads values into empty pixels, so edges filter and compress cleanly. Alpha of `cover` is the weight. */
export function bleed(w, h, cover, layers) {
  const weight = new Float32Array(w * h); for (let i = 0; i < w * h; i++) weight[i] = cover[i * 4 + 3];
  const pyramid = [{ w, h, weight, layers }];
  while (pyramid.at(-1).w > 1 || pyramid.at(-1).h > 1) { const a = pyramid.at(-1), W = Math.max(1, a.w + 1 >> 1), H = Math.max(1, a.h + 1 >> 1), b = { w: W, h: H, weight: new Float32Array(W * H), layers: a.layers.map(() => new Float32Array(W * H * 4)) };
    for (let y = 0; y < a.h; y++) for (let x = 0; x < a.w; x++) { const i = y * a.w + x, o = (y >> 1) * W + (x >> 1); b.weight[o] += a.weight[i]; a.layers.forEach((l, k) => { for (let j = 0; j < 4; j++) b.layers[k][o * 4 + j] += l[i * 4 + j]; }); }
    for (let o = 0; o < W * H; o++) if (b.weight[o] > 1) { const s = 1 / b.weight[o]; b.weight[o] = 1; for (const l of b.layers) for (let j = 0; j < 4; j++) l[o * 4 + j] *= s; } pyramid.push(b); }
  for (let p = pyramid.length - 2; p >= 0; p--) { const a = pyramid[p], b = pyramid[p + 1]; for (let y = 0; y < a.h; y++) for (let x = 0; x < a.w; x++) { const i = y * a.w + x, o = (y >> 1) * b.w + (x >> 1), t = 1 - a.weight[i]; if (t <= 0) continue; a.layers.forEach((l, k) => { for (let j = 0; j < 4; j++) l[i * 4 + j] += t * b.layers[k][o * 4 + j]; }); a.weight[i] = 1; } }
}
