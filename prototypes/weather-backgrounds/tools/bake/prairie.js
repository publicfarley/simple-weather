// Prairie: scanned grasses at your feet, hay bales, shelter belts and long low hills.
import * as THREE from 'three';
import { model, scatter, impostor, forest, terrain, material, ground, random, fbm, noise, smooth, mix } from './core.js';
const EYE = 1.75;
export async function build({ log }) {
  const scene = new THREE.Scene(), rnd = random(31);
  const height = (x, z) => { const d = Math.hypot(x, z); return .25 * (fbm(x / 11, z / 11, 3) - .5) * smooth(2, 9, d) + 5 * (fbm(x / 260 + 2, z / 260, 3) - .5) * smooth(30, 400, d) + smooth(1500, 7000, d) * 130 * (fbm(x / 2600 + 1.3, z / 1500, 4) - .22) + smooth(300, 1500, d) * 14 * (fbm(x / 700 + 4, z / 420, 3) - .5); };
  const [turf, rough] = await Promise.all(['grass_ground', 'rocky_terrain_02'].map(ground));
  // Fields are a patchwork further out; each has its own crop colour.
  const land = material(/* glsl */`
    uniform sampler2D gC, gN, rC; uniform vec3 eye;
    void surface(inout Surface s) { vec2 p = vWorld.xz; float d = length(vWorld - eye); vec3 near = texture(gC, p / 2.3).rgb * vec3(.95, .85, .48) * (.6 + .7 * fbm(p / 1.7, 4));
      vec2 q = p + 60. * vec2(vn(p / 500.), vn(p / 500. + 7.)), cell = floor(q / vec2(620., 380.)); float k = h1(cell + 3.); q /= vec2(620., 380.); vec2 e = abs(fract(q) - .5);
      vec3 crop = k < .34 ? vec3(.38, .285, .115) : k < .56 ? vec3(.135, .165, .055) : k < .78 ? vec3(.28, .245, .10) : vec3(.17, .20, .07);
      crop *= .72 + .55 * fbm(p / vec2(90., 34.), 5); crop *= .86 + .28 * vn(vec2(dot(p, vec2(.8, .6)) / 5., 2.)) * smoothstep(1800., 500., d); crop *= mix(1., .55, smoothstep(.485, .497, max(e.x, e.y)));
      vec3 pasture = mix(vec3(.27, .245, .11), vec3(.40, .335, .17), fbm(p / 30., 4)) * (.65 + .7 * fbm(p / 3., 4)); s.albedo = mix(mix(near, pasture, smoothstep(15., 60., d)), crop, smoothstep(260., 420., d)); }`,
    { gC: turf.color, gN: turf.normal, rC: rough.color, eye: { value: new THREE.Vector3(0, EYE, 0) } });
  scene.add(terrain(height, land, { near: 3, far: 16000, half: 47, rows: 1500, cols: 1500 })); await log('ground');
  const [green, dry, flower] = await Promise.all([model('grass_medium_01', { thin: .8, up: .55, color: [1.95, 1.6, 1.25] }), model('grass_medium_02', { thin: .8, up: .55, color: [2.4, 2.0, 1.5] }), model('flower_heliophila', { thin: .5 })]);
  const tufts = [[green[1], 2.4, .8], [green[2], 2.2, 1], [green[3], 2.3, 1.2], [green[4], 2.2, 1.2], [green[5], 2.4, 1], [green[8], 2.4, 1], [green[9], 2.3, .8], [dry[0], 3.2, 2.2], [dry[1], 3.4, 2.4], [dry[2], 2.9, 2.4], [dry[3], 2.8, 2.4], [dry[4], 1.9, 2.6]], total = tufts.reduce((n, t) => n + t[2], 0);
  const pick = () => { let r = rnd() * total; return tufts.findIndex(t => (r -= t[2]) < 0); }, near = tufts.map(() => []), away = tufts.map(() => []);
  const tint = (x, z) => { const g = .7 + .5 * rnd(), ripe = smooth(.35, .65, fbm(x / 6 + 9, z / 6, 3)); return [g * mix(1.0, 1.30, ripe), g * mix(1.1, 1.28, ripe), g * mix(.95, 1.0, ripe)]; };
  for (let i = 0; i < 21000; i++) { const d = 4.6 * Math.pow(24 / 4.6, Math.sqrt(rnd())), x = (rnd() * 2 - 1) * d * .86, z = -d, k = pick(), [, s] = tufts[k]; near[k].push({ x, z, y: height(x, z) - .02, scale: s * (.55 + .7 * rnd()) * (.7 + .6 * fbm(x / 3, z / 3, 2)), turn: rnd() * 6.28, lean: .10 + .22 * rnd(), tint: tint(x, z) }); }
  near.forEach((l, k) => scene.add(scatter(tufts[k][0], l)));
  const blooms = []; for (let i = 0; i < 420; i++) { const d = 5 * Math.pow(26 / 5, Math.sqrt(rnd())), x = (rnd() * 2 - 1) * d * .86, z = -d; if (fbm(x / 4 + 30, z / 4, 2) < .5) continue; blooms.push({ x, z, y: height(x, z), scale: .9 + .8 * rnd(), turn: rnd() * 6.28 }); } scene.add(scatter(flower[2], blooms));
  for (let i = 0; i < 150000; i++) { const d = 21 * Math.pow(420 / 21, rnd() ** .8), x = (rnd() * 2 - 1) * d * .84, z = -d, k = 7 + Math.floor(rnd() * 5); if (rnd() > 1.15 - d / 420) continue; away[k].push({ x, z, y: height(x, z) - .03, height: (.35 + .45 * rnd()) * (.7 + .6 * fbm(x / 9, z / 9, 2)), tint: tint(x, z) }); }
  for (let k = 7; k < 12; k++) scene.add(forest(await impostor(tufts[k][0], { views: 4, size: 128, sky: 24, samples: 12 }), away[k], k, { open: .25 })); await log('grass');
  const hay = material(`void surface(inout Surface s) { vec3 q = vWorld; float round_ = abs(vN.y) + .3 * abs(vN.z); s.albedo = vec3(.40, .30, .135) * (.45 + .8 * vn(vec2(q.y * 34. + vn(q.xz * 9.) * 4., q.x * 5.)) * (.6 + .6 * vn(q.xy * 21.))); s.n = normalize(s.n + .35 * (vec3(vn(q.yz * 30.), vn(q.xz * 30.), vn(q.xy * 30.)) - .5)); }`);
  for (const [x, z, a] of [[-7.5, -58, .5], [11, -83, -.4], [-19, -118, 1.0], [27, -140, .2], [2, -172, .7], [-44, -190, -.2], [52, -215, .9], [18, -262, .4]]) { const g = new THREE.CylinderGeometry(.78, .78, 1.35, 72, 12).rotateZ(Math.PI / 2), p = g.attributes.position; for (let i = 0; i < p.count; i++) { const k = 1 + .05 * (noise(p.getX(i) * 9 + x, Math.atan2(p.getY(i), p.getZ(i)) * 7) - .5); p.setXYZ(i, p.getX(i) * k, p.getY(i) * k, p.getZ(i) * k); } g.computeVertexNormals(); const m = new THREE.Mesh(g, hay); m.position.set(x, height(x, z) + .70, z); m.rotation.y = a; scene.add(m); }
  const crowns = []; for (const [id, color] of [['tree_small_02', [.95, 1.0, .7]], ['island_tree_02', [.85, .95, .65]]]) crowns.push(await impostor((await model(id, { thin: .5, color }))[0], { views: 6, size: 384, sky: 40, samples: 12 }));
  const lines = [[], []], plant = (x, z, h) => { const g = .6 + .45 * rnd(); lines[Math.floor(rnd() * 2)].push({ x, z, y: height(x, z) - h * .08, height: h, tint: [g * (1 + .15 * rnd()), g, g * .9] }); };
  for (const [x0, x1, z0, z1, n] of [[-330, -95, -520, -600, 60], [60, 420, -760, -700, 90], [-700, -180, -1150, -1250, 150], [-60, 260, -1500, -1430, 90], [500, 1300, -1700, -1500, 220], [-1600, -500, -2300, -2500, 300], [-200, 1200, -3000, -2900, 360]]) for (let i = 0; i < n * 2; i++) { const t = rnd(); if (noise(t * 9 + x0, 1) < .22) continue; plant(mix(x0, x1, t) + 8 * rnd(), mix(z0, z1, t) + 26 * rnd(), 7 + 7 * rnd()); }
  for (let i = 0; i < 9000; i++) { const d = 1800 + 7000 * rnd(), x = (rnd() * 2 - 1) * d * .84, z = -d; if (fbm(x / 420, z / 260, 4) > .57) plant(x, z, 8 + 6 * rnd()); }
  for (const [x, z, h] of [[-62, -330, 11], [-52, -338, 8.5], [84, -405, 12]]) plant(x, z, h);
  lines.forEach((l, k) => scene.add(forest(crowns[k], l, k + 40))); await log('trees');
  return { scene, eye: new THREE.Vector3(0, height(0, -4) + EYE, 0), near: 1.2, far: 18000, info: { eyeHeight: EYE },
    boxes: [{ centre: new THREE.Vector3(0, 0, -15), radius: 18 }, { centre: new THREE.Vector3(0, 0, -170), radius: 210 }, { centre: new THREE.Vector3(0, 40, -3500), radius: 4600 }] };
}
