// City: a waterfront skyline. Towers are massed from real parts (podium, shaft, setbacks, crown, plant rooms) and clad in scanned facades.
import * as THREE from 'three';
import { mergeGeometries } from 'three/addons/utils/BufferGeometryUtils.js';
import { model, impostor, forest, material, texture, ground, random, mix, smooth, clamp } from './core.js';
const EYE = 46, BANK = 1050;
// id, metres covered by one texture tile, floors per tile, windows across, glassiness, colour
const FACADES = [
  ['001', 40, 10, 14, .95, [.75, .85, 1.0]], ['005', 46, 12, 12, .95, [.8, 1, 1]], ['006', 34, 9, 14, .7, [1.05, 1.05, 1.05]], ['018B', 22, 6, 6, .5, [1.15, 1.08, 1.0]], ['019B', 23, 6, 6, .5, [1.35, 1.35, 1.35]], ['020B', 22, 6, 6, .5, [1.3, 1.1, 1]],
  ['021B', 45, 12, 18, .6, [1.35, 1.3, 1.22]], ['022B', 45, 12, 16, .6, [1.55, 1.35, 1.2]], ['023B', 30, 8, 16, .85, [1.2, 1.3, 1.4]], ['024B', 48, 13, 9, .55, [2.0, 2.05, 2.1]], ['025B', 46, 12, 11, .6, [1.9, 1.85, 1.8]]];
export async function build({ log }) {
  const scene = new THREE.Scene(), rnd = random(23);
  const black = new THREE.DataTexture(new Uint8Array([0, 0, 0, 255]), 1, 1); black.needsUpdate = true;
  const clad = await Promise.all(FACADES.map(async ([id, tile, floors, across, glass, colour]) => {
    const at = `facades/${id}/Facade${id}_1K-JPG_`, lit = Number(id.slice(0, 3)) > 10; const [c, n, r, e] = await Promise.all([texture(at + 'Color.jpg', true), texture(at + 'NormalGL.jpg'), texture(at + 'Roughness.jpg'), lit ? texture(at + 'Emission.jpg', true) : black]);
    return material(/* glsl */`
      uniform sampler2D map, nor, rough, glowMap; uniform vec3 colour; uniform vec4 grid; uniform float hasLights;
      void surface(inout Surface s) {
        vec2 uv = vUv / grid.x; vec3 c = texture(map, uv).rgb, e = hasLights > .5 ? texture(glowMap, uv).rgb : vec3(0.); float on = max(e.r, max(e.g, e.b));
        s.n = bump(s.n, texture(nor, uv).xyz, uv, 1.); float smoothness = 1. - texture(rough, uv).r;
        // By day an unlit pane is dark glass.
        c = mix(c * colour, vec3(.035, .045, .060), smoothstep(.02, .25, on) * hasLights);
        float pane = hasLights > .5 ? max(smoothstep(.02, .25, on), smoothstep(.45, .8, smoothness)) : smoothstep(.3, .7, smoothness);
        s.gloss = grid.w * pane; s.albedo = mix(c, c * .55, pane * grid.w);
        // Whole rooms switch on and off, so each floor differs.
        vec2 room = floor(vUv / vec2(grid.x / grid.z, grid.x / grid.y)); float shape = hasLights > .5 ? on : pane * smoothstep(.10, .16, fract(vUv.x / grid.x * grid.z)) * smoothstep(.15, .3, fract(vUv.y / grid.x * grid.y)) * .8;
        float floorOn = step(h1(vec2(room.y, vTint.b * 91.)), .22), roomOn = step(h1(room + vTint.r * 57.), mix(.20, .85, floorOn)); s.glow = clamp(shape * 1.6, 0., 1.) * roomOn * (.35 + .65 * h1(room * 1.3 + 9.));
        s.albedo *= .82 + .3 * vTint.r;
        s.albedo /= max(vTint, .01);
      }`, { map: { value: c }, nor: { value: n }, rough: { value: r }, glowMap: { value: e }, colour: { value: new THREE.Vector3(...colour) }, grid: { value: new THREE.Vector4(tile, floors, across, glass) }, hasLights: { value: lit ? 1 : 0 } }, { tint: true }); }));
  const roof = material(`void surface(inout Surface s) { s.albedo = vec3(.20, .195, .19) * (.6 + .7 * fbm(vWorld.xz / 6., 4)) * (.7 + .5 * vn(vWorld.xy / 3.)); }`);
  const metal = material(`void surface(inout Surface s) { float louvre = smoothstep(.2, .5, fract(vWorld.y / .9)); s.albedo = vec3(.30, .31, .32) * (.55 + .45 * louvre) * (.8 + .3 * vn(vWorld.xz / 5.)); s.gloss = .12; }`);
  const stone = material(`void surface(inout Surface s) { s.albedo = vec3(.36, .34, .31) * (.75 + .4 * fbm(vWorld.xz / 9. + vWorld.y / 3., 4)); }`);
  await log('facades');

  /** A vertical extrusion of a plan, with facade metres as texture coordinates. */
  const skins = new Map(), tops = [];
  const prism = (plan, y0, y1, skin, id) => {
    const p = [], n = [], uv = [], t = []; let run = 0;
    for (let i = 0; i < plan.length; i++) { const [ax, az] = plan[i], [bx, bz] = plan[(i + 1) % plan.length], L = Math.hypot(bx - ax, bz - az), nx = -(bz - az) / L, nz = (bx - ax) / L;
      for (const [x, y, z, u] of [[ax, y0, az, run], [bx, y0, bz, run + L], [bx, y1, bz, run + L], [ax, y0, az, run], [bx, y1, bz, run + L], [ax, y1, az, run]]) { p.push(x, y, z); n.push(nx, 0, nz); uv.push(u, y); t.push(...id); } run += L; }
    const list = skins.get(skin) ?? skins.set(skin, { p: [], n: [], uv: [], t: [] }).get(skin); for (const x of p) list.p.push(x); for (const x of n) list.n.push(x); for (const x of uv) list.uv.push(x); for (const x of t) list.t.push(x);
    const shape = new THREE.ShapeGeometry(new THREE.Shape(plan.map(([x, z]) => new THREE.Vector2(x, -z)))).rotateX(-Math.PI / 2).translate(0, y1, 0); tops.push(shape);
  };
  const boxes = new Map(), solid = (mat, g) => (boxes.get(mat) ?? boxes.set(mat, []).get(mat)).push(g);
  const box = (mat, x, y, z, w, h, d, turn = 0) => { solid(mat, new THREE.BoxGeometry(w, h, d).rotateY(turn).translate(x, y + h / 2, z)); };
  const mast = (x, y, z, h, r) => { solid(metal, new THREE.CylinderGeometry(r * .25, r, h, 8).translate(x, y + h / 2, z)); };
  const rect = (x, z, w, d, a, cut = 0) => { const q = cut ? [[-w + cut, d], [w - cut, d], [w, d - cut], [w, -d + cut], [w - cut, -d], [-w + cut, -d], [-w, -d + cut], [-w, d - cut]] : [[-w, d], [w, d], [w, -d], [-w, -d]]; return q.map(([u, v]) => [x + u * Math.cos(a) + v * Math.sin(a), z - u * Math.sin(a) + v * Math.cos(a)]); };
  const oval = (x, z, w, d, a, n = 36) => Array.from({ length: n }, (_, i) => { const t = -i / n * 2 * Math.PI, u = Math.sign(Math.cos(t)) * Math.abs(Math.cos(t)) ** .8 * w, v = Math.sign(Math.sin(t)) * Math.abs(Math.sin(t)) ** .8 * d; return [x + u * Math.cos(a) + v * Math.sin(a), z - u * Math.sin(a) + v * Math.cos(a)]; });
  const plant = (x, z, y, w, d, a) => { // roof clutter: plant room, coolers, parapet
    box(metal, x, y, z, w * 1.1, 4 + rnd() * 4, d * .9, a); for (let i = 0; i < 5; i++) box(metal, x + (rnd() - .5) * w * 1.6, y, z + (rnd() - .5) * d * 1.6, 2 + rnd() * 4, 1.5 + rnd() * 2.5, 2 + rnd() * 4, a); };
  function tower(x, z, w, d, H, style, skin, a) {
    H *= .84; const id = [.15 + rnd() * .8, 1, rnd()], facade = clad[skin];
    if (style === 'glass') { const cut = rnd() < .5 ? w * .22 : 0; prism(rect(x, z, w * 1.25, d * 1.2, a), 0, 16, clad[2], id); prism(rect(x, z, w, d, a, cut), 16, H, facade, id); prism(rect(x, z, w * .82, d * .82, a, cut * .8), H, H + 9, metal, id); if (rnd() < .4) mast(x, H + 9, z, 30, .8); }
    else if (style === 'round') { prism(rect(x, z, w * 1.2, d * 1.2, a), 0, 14, clad[6], id); prism(oval(x, z, w, d, a), 14, H, facade, id); prism(oval(x, z, w * .7, d * .7, a), H, H + 8, metal, id); }
    else if (style === 'steps') { const tiers = [[1.15, .22], [1, .55], [.78, .80], [.56, .94], [.34, 1]]; let y = 0; for (const [k, t] of tiers) { prism(rect(x, z, w * k, d * k, a, k < .9 ? w * .06 : 0), y, H * t, facade, id); y = H * t; } prism(rect(x, z, w * .18, d * .18, a), H, H + 8, stone, id); mast(x, H + 8, z, H * .16, 1.4); }
    else if (style === 'slab') { prism(rect(x, z, w * 1.35, d * .75, a), 0, H, facade, id); for (const s of [-1, 1]) prism(rect(x + s * w * 1.35 * Math.cos(a), z - s * w * 1.35 * Math.sin(a), 1.6, d * .8, a), 0, H + 4, stone, id); plant(x, z, H, w, d * .6, a); }
    else if (style === 'twin') { for (const s of [-1, 1]) { const X = x + s * w * .75 * Math.cos(a), Z = z - s * w * .75 * Math.sin(a), h = H * (s < 0 ? 1 : .88); prism(rect(X, Z, w * .58, d, a, w * .1), 0, h, facade, id); prism(rect(X, Z, w * .45, d * .8, a), h, h + 6, metal, id); } prism(rect(x, z, w * .4, d * .6, a), 0, H * .8, clad[0], id); }
    else { prism(rect(x, z, w, d, a), 0, H * .82, facade, id); prism(rect(x + w * .1, z, w * .72, d * .8, a), H * .82, H, facade, id); prism(rect(x, z, w * 1.01, d * 1.01, a), H * .82, H * .82 + 1.4, stone, id); plant(x, z, H, w * .6, d * .6, a); }
  }
  // Chosen landmarks: x, distance, half width, half depth, height. They peak near the middle and step down to the sides.
  const taken = [], hero = (x, near, w, d, H, style, skin, a = 0) => { const dist = near + 330; taken.push([x, -dist, Math.max(w, d) * 1.35]); tower(x, -dist, w, d, H, style, skin, a); };
  hero(-62, 1060, 24, 22, 262, 'glass', 0, .5); hero(38, 1180, 23, 23, 318, 'steps', 6, .5); hero(118, 1010, 22, 20, 214, 'round', 1, .3); hero(-150, 1120, 22, 22, 226, 'twin', 8, .5); hero(-8, 960, 19, 17, 168, 'glass', 2, .5);
  hero(-112, 930, 18, 16, 132, 'steps', 7, .5); hero(72, 930, 17, 17, 142, 'box', 10, .5); hero(182, 1090, 21, 19, 188, 'glass', 0, .55); hero(-232, 1050, 20, 18, 170, 'box', 9, .5); hero(-300, 1180, 22, 20, 205, 'glass', 1, .45); hero(262, 1000, 19, 17, 146, 'slab', 3, .5);
  hero(330, 1160, 22, 20, 196, 'steps', 10, .5); hero(-380, 1040, 20, 18, 128, 'slab', 5, .5); hero(420, 1080, 20, 18, 138, 'glass', 2, .5); hero(150, 1300, 24, 22, 262, 'glass', 8, .5); hero(-205, 1330, 23, 21, 250, 'box', 6, .5);
  const styles = ['box', 'box', 'slab', 'glass', 'steps', 'round', 'twin', 'glass'];
  for (let i = 0; i < 5200; i++) { const dist = BANK + 55 + 2500 * rnd() ** 1.4, x = (rnd() * 2 - 1) * (dist * .86), w = 9 + 13 * rnd(), d = 9 + 11 * rnd(); if (taken.some(([a, b, r]) => Math.hypot(a - x, b + dist) < r + Math.max(w, d) * 1.3)) continue; taken.push([x, -dist, Math.max(w, d) * 1.3]);
    const core = Math.exp(-(((x) / 430) ** 2) - ((dist - 1580) / 420) ** 2) + .5 * Math.exp(-(((x - 900) / 260) ** 2) - ((dist - 2000) / 500) ** 2) + .45 * Math.exp(-(((x + 1000) / 300) ** 2) - ((dist - 2300) / 500) ** 2), front = smooth(BANK + 40, BANK + 220, dist);
    const H = 11 + 20 * rnd() + front * core * (30 + 150 * rnd() ** 1.6); tower(x, -dist, w, d, H, H < 45 ? (rnd() < .7 ? 'box' : 'slab') : styles[Math.floor(rnd() * styles.length)], H < 45 ? [2, 3, 4, 5, 6, 7, 9, 10][Math.floor(rnd() * 8)] : Math.floor(rnd() * 11), .5 + (rnd() < .15 ? .4 : 0)); }
  for (const [skin, { p, n, uv, t }] of skins) { const g = new THREE.BufferGeometry(); for (const [k, v, s] of [['position', p, 3], ['normal', n, 3], ['uv', uv, 2], ['aTint', t, 3]]) g.setAttribute(k, new THREE.BufferAttribute(new Float32Array(v), s)); scene.add(new THREE.Mesh(g, skin)); }
  scene.add(new THREE.Mesh(mergeGeometries(tops), roof));
  await log(`${taken.length} buildings`);

  // Waterfront: sea wall, promenade, park trees, low pavilions.
  const grass = await ground('grass_ground'), earth = material(`uniform sampler2D c; void surface(inout Surface s) { vec2 p = vWorld.xz; float path = smoothstep(.0, .6, abs(fract(p.x / 47. + .3 * sin(p.y / 30.)) - .5) * 47. - 1.8) * smoothstep(8., 9., -p.y - ${BANK}.); s.albedo = -p.y > ${BANK + 48}. ? vec3(.10) * (.7 + .5 * fbm(p / 8., 4)) : mix(vec3(.38, .36, .33) * (.8 + .3 * vn(p)), texture(c, p / 9.).rgb * vec3(.8, 1., .6), path); }`, { c: grass.color });
  const level = new THREE.Mesh(new THREE.PlaneGeometry(9000, 6000).rotateX(-Math.PI / 2).translate(0, 2.5, -BANK - 3000), earth); scene.add(level);
  const wall = new THREE.Mesh(new THREE.PlaneGeometry(9000, 5).translate(0, 0, -BANK), material(`void surface(inout Surface s) { s.albedo = vec3(.27, .26, .24) * (.65 + .5 * fbm(vWorld.xy * vec2(.4, 1.5), 4)) * mix(.4, 1., smoothstep(.0, 1.2, vWorld.y)); }`)); scene.add(wall);
  const trees = await Promise.all([['tree_small_02', [1.05, 1.1, .8]], ['island_tree_02', [.95, 1.05, .75]]].map(async ([id, color]) => impostor((await model(id, { thin: .5, color }))[0], { views: 6, size: 256 })));
  trees.forEach((imp, k) => { const list = []; for (let i = 0; i < 1500; i++) { const z = -BANK - 5 - 48 * rnd(), x = (rnd() * 2 - 1) * 1000; if (Math.sin(x / 41) + Math.sin(x / 17 + 2) < -.5 && rnd() < .8) continue; const g = .7 + .5 * rnd(); list.push({ x, z, y: 2.3, height: 7 + 8 * rnd(), tint: [g * (1 + .2 * rnd()), g, g * .9] }); } for (let i = 0; i < 2500; i++) { const d = BANK + 60 + 900 * rnd(); list.push({ x: (rnd() * 2 - 1) * d * .8, z: -d, y: 2.3, height: 8 + 6 * rnd(), tint: [.9, .9, .85] }); } scene.add(forest(imp, list, k + 1)); });
  for (let i = 0; i < 80; i++) { const x = (i / 59 * 2 - 1) * 1000 + rnd() * 8; box(metal, x, 2.5, -BANK - 3, .25, 6, .25); }
  for (const [mat, list] of boxes) scene.add(new THREE.Mesh(mergeGeometries(list), mat));
  await log('waterfront');
  return { scene, eye: new THREE.Vector3(0, EYE, 0), near: 60, far: 9000, info: { eyeHeight: EYE, bank: BANK }, boxes: [{ centre: new THREE.Vector3(0, 90, -1420), radius: 460 }, { centre: new THREE.Vector3(0, 90, -2100), radius: 2300 }] };
}
