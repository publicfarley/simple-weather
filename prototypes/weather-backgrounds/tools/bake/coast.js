// Coast: the headland and hills at Point Sur from real elevation data, with scanned rocks at the tide line. The sea itself is drawn live.
import * as THREE from 'three';
import { model, coarse, scatter, impostor, forest, terrain, elevation, facing, material, ground, random, fbm, smooth, mix } from './core.js';
const EYE = 12;
export async function build({ log }) {
  const scene = new THREE.Scene(), rnd = random(8), view = facing(await elevation('bigsur'), 252, 396, 9);
  const slopeAt = (x, z, h) => Math.hypot(view(x + 15, z) - h, view(x, z + 15) - h) / 15;
  const height = (x, z) => { const h = view(x, z), s = smooth(.2, .8, slopeAt(x, z, h)); return h + smooth(0, 6, h) * (s * 40 * (1 - Math.abs(2 * fbm(x / 70 + 5, z / 70, 4) - 1) - .7) + 5 * (fbm(x / 60, z / 60, 4) - .5)); };
  const [face, cliff, grass, sand] = await Promise.all(['rock_face_03', 'cliff_side', 'grass_ground', 'coast_sand_01'].map(ground));
  const land = material(/* glsl */`
    uniform sampler2D fC, fN, cC, gC, sC;
    vec3 sides(sampler2D t, float k) { vec3 w = pow(abs(normalize(vN)), vec3(4.)); w /= w.x + w.y + w.z; return texture(t, vWorld.zy / k).rgb * w.x + texture(t, vWorld.xz / k).rgb * w.y + texture(t, vWorld.xy / k).rgb * w.z; }
    void surface(inout Surface s) {
      vec2 p = vWorld.xz; float slope = 1. - s.n.y, high = vWorld.y; s.alpha = step(1.4, high + 1.2 * (vn(p / 9.) - .5)); if (uJob == 0) return;
      vec3 rock = sides(fC, 62.) * .7 + sides(fC, 17.) * .4; rock = mix(vec3(dot(rock, vec3(.33))), rock, .45) * vec3(.82, .80, .78); rock *= .6 + .7 * vn(vec2(high / 7., p.x / 90.));
      vec3 t = sides(fN, 17.) * 2. - 1.; s.n = normalize(s.n + vec3(t.x, 0., t.y) * .5 * smoothstep(.05, .2, slope));
      vec3 turf = texture(gC, p / 14.).rgb * mix(vec3(.62, .85, .42), vec3(1.35, 1.12, .62), smoothstep(.35, .65, fbm(p / 210., 5))) * (.75 + .5 * fbm(p / 24., 4));
      vec3 brush = vec3(.040, .055, .026) * (.6 + .9 * vn(p / 5.)); turf = mix(turf, brush, smoothstep(.50, .60, fbm(p / 130. + 5., 5) + slope * .35));
      float bare = max(smoothstep(.20, .34, slope + .1 * (fbm(p / 30., 3) - .5)), smoothstep(15., 5., high + 10. * vn(p / 25.)) * smoothstep(.03, .10, slope));
      vec3 beach = texture(sC, p / 6.).rgb * vec3(1.2, 1.12, 1.); turf = mix(turf, beach, smoothstep(6., 3., high + 2. * vn(p / 30.)));
      s.albedo = mix(turf, rock, bare) * mix(.45, 1., smoothstep(1.5, 4., high));
    }`, { fC: face.color, fN: face.normal, cC: cliff.color, gC: grass.color, sC: sand.color });
  scene.add(terrain(height, land, { near: 500, far: 9500, half: 46, rows: 1700, cols: 1900 })); await log('headland');
  // Weathered boulders, darkened where the tide keeps them wet.
  const wet = { color: [.50, .52, .54], grey: .75 }, sets = await Promise.all(['namaqualand_boulder_02', 'namaqualand_boulder_03', 'namaqualand_boulder_05', 'namaqualand_cliff_01'].map(id => model(id, wet))); await log('rocks');
  const put = sets.map(() => []), rock = (k, x, z, scale, turn, sink = .3) => put[k].push({ x, z, scale, turn, y: -sets[k][0].height * scale * sink, lean: (rnd() - .5) * .3 });
  for (const r of [[3, 31, -96, 1.15, .6, .35], [3, 39, -101, .8, 2.4, .4], [1, 22, -80, 2.3, 1.1], [0, 27.5, -86, 2.6, 3.3], [2, 17, -73, 2.6, .4], [1, 14.5, -69, 1.1, 5], [0, 19.5, -66, 1.4, 2], [1, 12.6, -62.5, .55, .3], [2, 15.6, -61, 1.0, 1.6], [3, 47, -122, 1.5, 4.0, .35], [1, -33, -132, 2.4, .9], [0, -28, -127, 1.8, 4.4], [2, -37, -140, 3.4, 2.2]]) rock(...r);
  for (let i = 0; i < 110; i++) { const t = rnd(), k = Math.floor(rnd() * 3); rock(k, mix(9, 44, t) + 7 * (rnd() - .5), -mix(60, 112, t) + 8 * (rnd() - .5), .35 + 1.1 * rnd() ** 2, rnd() * 6.28, .35); }
  put.forEach((l, k) => scene.add(scatter(k < 3 ? coarse(sets[k][0], 60) : sets[k][0], l)));
  const oak = await impostor((await model('island_tree_02', { thin: .5, color: [.8, .95, .7] }))[0], { views: 5, size: 192, sky: 32, samples: 10 }), list = [];
  for (let i = 0; i < 90000; i++) { const d = 700 * Math.pow(9000 / 700, rnd() ** .7), x = (rnd() * 2 - 1) * d * .84, z = -d, h = view(x, z); if (h < 14 || slopeAt(x, z, h) > .75 || fbm(x / 170 + 8, z / 170, 5) < .53) continue; const g = .55 + .5 * rnd(); list.push({ x, z, y: height(x, z) - .8, height: 5 + 8 * rnd(), tint: [g, g, g * .9] }); }
  scene.add(forest(oak, list, 3)); await log(`${list.length} trees`);
  return { scene, eye: new THREE.Vector3(0, EYE, 0), near: 18, far: 14000, info: { eyeHeight: EYE },
    boxes: [{ centre: new THREE.Vector3(20, 0, -100), radius: 110 }, { centre: new THREE.Vector3(0, 80, -2600), radius: 2300 }, { centre: new THREE.Vector3(0, 300, -5500), radius: 6500 }] };
}
