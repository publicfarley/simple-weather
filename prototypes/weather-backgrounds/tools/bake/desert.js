// Desert: gravelly sand, scanned scrub and boulders, quiver trees, and real buttes from Monument Valley.
import * as THREE from 'three';
import { model, coarse, scatter, impostor, forest, terrain, elevation, facing, material, ground, random, fbm, noise, smooth, mix } from './core.js';
const EYE = 3.2;
export async function build({ log }) {
  const scene = new THREE.Scene(), rnd = random(11), dem = await elevation('monument'), far = facing(dem, 548, 272, 274), base = far(0, -600);
  const [gravel, sand, red, cliff, face] = await Promise.all(['gravelly_sand', 'sandy_gravel_02', 'terrain_red_01', 'cliff_side', 'rock_face'].map(ground));
  // The near ground is made up; past half a kilometre it hands over to the real valley.
  const height = (x, z) => { const d = Math.hypot(x, z), t = smooth(250, 1100, d);
    const near = 2.6 * (fbm(x / 85 + 3, z / 85, 4) - .5) + .35 * (fbm(x / 9, z / 9, 3) - .5) + .10 * (noise(x / 1.6, z / 1.6) - .5);
    if (t === 0) return near;
    const h = far(x, z), slope = Math.hypot(far(x + 12, z) - h, far(x, z + 12) - h) / 12, wall = smooth(.35, 1.1, slope);
    return mix(near, (h - base) * 1.12 - 4 + wall * 26 * (fbm(x / 34 + 9, z / 34, 4) - .5) + 1.5 * (fbm(x / 60, z / 60, 3) - .5), t); };
  const land = material(/* glsl */`
    uniform sampler2D gC, gN, sC, sN, rC, rN, cC, cN, fC, fN; uniform vec3 eye;
    void surface(inout Surface s) {
      vec2 p = vWorld.xz; float d = length(vWorld - eye), slope = 1. - s.n.y, patches = smoothstep(.40, .62, fbm(p / 14., 4)), stones = smoothstep(.56, .70, fbm(p / 5.5 + 40., 4));
      vec3 a = mix(texture(gC, p / 3.1).rgb, texture(sC, p / 4.3 + .3).rgb, patches), nn = mix(texture(gN, p / 3.1).xyz, texture(sN, p / 4.3 + .3).xyz, patches);
      vec3 stone = texture(rC, p / 2.7).rgb; a = mix(a, stone * vec3(1.8, 1.7, 1.6), stones * .65); nn = mix(nn, texture(rN, p / 2.7).xyz, stones);
      a *= mix(vec3(.80, .74, .70), vec3(1.12, 1.06, 1.), fbm(p / 38., 5)); a = mix(vec3(dot(a, vec3(.33))), a, .72) * vec3(1.12, 1.0, .90);
      s.n = bump(s.n, nn, p, 1.4 * smoothstep(160., 20., d));
      if (d > 500.) {   // buttes: banded walls above scree
        float along = p.x * .8 + p.y * .6, wall = smoothstep(.10, .34, slope); vec2 q = vec2(along / 95., vWorld.y / 80.);
        vec3 w = texture(cC, q).rgb * .55 + texture(fC, vec2(along / 41., vWorld.y / 120.)).rgb * .6; w = mix(vec3(dot(w, vec3(.33))), w, .8) * vec3(1.05, .88, .78);
        w *= .72 + .5 * smoothstep(.3, .7, vn(vec2(vWorld.y / 9., along / 700.))); w *= .7 + .6 * vn(vec2(along / 11., vWorld.y / 160.));
        vec3 floor_ = mix(vec3(.32, .21, .135), vec3(.23, .175, .11), smoothstep(.42, .62, fbm(p / 130., 5))) * (.75 + .5 * fbm(p / 17., 4));
        float specks = smoothstep(.60, .70, vn(p / 5.)) * smoothstep(.35, .6, fbm(p / 90. + 7., 3)); floor_ = mix(floor_, vec3(.060, .062, .032), specks * .7 * smoothstep(.25, .1, slope));
        a = mix(a, mix(floor_, w, wall), smoothstep(500., 900., d));
      }
      s.albedo = a;
    }`, Object.fromEntries([['g', gravel], ['s', sand], ['r', red], ['c', cliff], ['f', face]].flatMap(([k, t]) => [[k + 'C', t.color], [k + 'N', t.normal]]).concat([['eye', { value: new THREE.Vector3(0, EYE, 0) }]])));
  scene.add(terrain(height, land, { near: 6, far: 11000, half: 48, rows: 1700, cols: 1700 }));
  await log('ground');

  const greyer = { thin: .45, color: [1.05, .95, .78] };
  const [lucida, othonna, didelta, rooibos, quiver, boulderA, boulderB, boulderC] = await Promise.all([model('searsia_lucida', greyer), model('othonna_cerarioides', { thin: .4, color: [1.15, 1.02, .85] }), model('didelta_spinosa', { thin: .4, color: [.85, .8, .62] }), model('wild_rooibos_bush', { thin: .4, color: [1.1, .95, .75] }),
    model('quiver_tree_01', { thin: .15 }), model('namaqualand_boulder_02'), model('namaqualand_boulder_03'), model('namaqualand_boulder_05')]);
  await log('models');
  const taken = []; const free = (x, z, r) => { if (taken.some(([a, b, s]) => Math.hypot(a - x, b - z) < r + s)) return false; taken.push([x, z, r]); return true; };
  const place = (variant, x, z, size, extra = {}) => ({ x, z, y: height(x, z) - .03 * size, scale: size, turn: rnd() * 6.28, ...extra });
  const put = new Map(), drop = (v, p) => (put.get(v) ?? put.set(v, []).get(v)).push(p);
  // A few chosen pieces first, then a natural scatter around them.
  for (const [x, z, s, turn] of [[-7.6, -38, 2.1, .4], [15.5, -72, 2.4, 2.2], [-31, -96, 2.2, 4]]) { free(x, z, 1.5); drop(quiver[0], place(quiver[0], x, z, s, { turn })); }
  for (const [v, x, z, s] of [[boulderB[0], 3.9, -21, .62], [boulderA[0], -2.6, -27.5, .8], [boulderC[0], 5.6, -23, .75], [boulderB[0], -14, -52, 1.3], [boulderA[0], 13, -47, 1.5]]) { free(x, z, v.radius * s * .8); const p = place(v, x, z, s); p.y -= v.height * s * .16; drop(v, p); }
  for (const [v, x, z, s] of [[othonna[6], -3.6, -16.5, 1.3], [lucida[4], 2.0, -30, .95], [rooibos[0], .9, -17.2, 1.2], [didelta[2], -5.2, -23, .8]]) if (free(x, z, .4)) drop(v, place(v, x, z, s));
  const distant = [], stones = [boulderA, boulderB, boulderC].map(b => coarse(b[0]));
  const scrub = [[othonna[4], 1], [othonna[5], 1.1], [othonna[6], 1.3], [othonna[6], .9], [lucida[4], .8], [lucida[5], 1], [rooibos[0], 1.1], [rooibos[1], 1.2], [rooibos[2], 1.2], [rooibos[3], 1.3], [didelta[2], .7]];
  for (let i = 0; i < 2600; i++) { const d = 13 * Math.pow(170 / 13, Math.sqrt(rnd())), x = (rnd() * 2 - 1) * d * .85, z = -d; if (rnd() > smooth(.44, .66, fbm(x / 13 + 20, z / 13, 3)) * .85 + .03) continue;
    const [v, s] = scrub[Math.floor(rnd() * scrub.length)], size = s * (.45 + .75 * rnd()); if (!free(x, z, v.radius * size * .8)) continue; const g = .75 + .4 * rnd(); const p = place(v, x, z, size, { tint: [g * (1 + .25 * rnd()), g, g * .9] }); if (d < 48) drop(v, p); else distant.push({ ...p, v, height: v.height * size }); }
  for (let i = 0; i < 1500; i++) { const d = 12 * Math.pow(90 / 12, rnd()), x = (rnd() * 2 - 1) * d * .85, z = -d; if (fbm(x / 5.5 + 40, z / 5.5, 4) < .50) continue; const v = stones[Math.floor(rnd() * 3)], s = .05 + .22 * Math.pow(rnd(), 4); const p = place(v, x, z, s); p.y -= v.height * s * .2; drop(v, p); }
  for (const [v, places] of put) scene.add(scatter(v, places));
  for (const [k, [v]] of scrub.filter(([v], i) => scrub.findIndex(([o]) => o === v) === i).entries()) scene.add(forest(await impostor(v, { views: 4, size: 192, sky: 40, samples: 12 }), distant.filter(p => p.v === v), k + 20));
  let triangles = 0; for (const [v, places] of put) triangles += places.length * v.parts.reduce((n, [g]) => n + (g.index?.count ?? g.attributes.position.count) / 3, 0);
  await log(`${(triangles / 1e6).toFixed(1)}M triangles, ${taken.length} plants and rocks`);
  const far1 = await impostor(othonna[4], { views: 4, size: 128 }), far2 = await impostor(lucida[4], { views: 4, size: 128 });
  for (const [k, imp] of [far1, far2].entries()) { const list = []; for (let i = 0; i < 26000; i++) { const d = 150 * Math.pow(1500 / 150, Math.sqrt(rnd())), x = (rnd() * 2 - 1) * d * .85, z = -d; if (rnd() > smooth(.40, .62, fbm(x / 40 + 20, z / 40, 4)) * .8 + .03) continue; const g = .75 + .5 * rnd(); list.push({ x, z, y: height(x, z) - .05, height: .5 + .9 * rnd(), tint: [g * 1.1, g, g * .9] }); } scene.add(forest(imp, list, k + 5)); }
  await log('scrub');
  return { scene, eye: new THREE.Vector3(0, height(0, -8) + EYE, 0), near: 2, far: 14000, info: { eyeHeight: EYE },
    boxes: [{ centre: new THREE.Vector3(0, 0, -34), radius: 42 }, { centre: new THREE.Vector3(0, 0, -190), radius: 230 }, { centre: new THREE.Vector3(0, 100, -5000), radius: 7600 }] };
}
