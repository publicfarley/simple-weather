// Mountains: the Teton range from its real elevation data, above a forest of scanned firs.
import * as THREE from 'three';
import { model, impostor, forest, terrain, elevation, facing, material, ground, random, fbm, smooth } from './core.js';
const EYE = 58;
export async function build({ log }) {
  const scene = new THREE.Scene(), rnd = random(5), view = facing(await elevation('tetons'), 540, 352, 266), base = view(0, -300);
  const slopeAt = (x, z, h) => Math.hypot(view(x + 25, z) - h, view(x, z + 25) - h) / 25;
  const height = (x, z) => { const h = view(x, z), s = smooth(.25, 1.1, slopeAt(x, z, h)); const crag = 1 - Math.abs(2 * fbm(x / 210 + 5, z / 210, 5) - 1);
    return h - base + s * 95 * (crag - .75) + s * 22 * (fbm(x / 38, z / 38, 3) - .5) + (1 - s) * 10 * (fbm(x / 240, z / 240, 3) - .5); };
  const woods = (x, z) => fbm(x / 520 + 3, z / 520, 4);
  const [face, stone, floor_, grass] = await Promise.all(['rock_face_03', 'aerial_rocks_02', 'forest_floor', 'grass_ground'].map(ground));
  const land = material(/* glsl */`
    uniform sampler2D fC, fN, sC, sN, lC, gC; uniform float base;
    vec3 sides(sampler2D t, float k) { vec3 w = pow(abs(normalize(vN)), vec3(4.)); w /= w.x + w.y + w.z; return texture(t, vWorld.zy / k).rgb * w.x + texture(t, vWorld.xz / k).rgb * w.y + texture(t, vWorld.xy / k).rgb * w.z; }
    void surface(inout Surface s) {
      vec2 p = vWorld.xz; float slope = 1. - s.n.y, high = vWorld.y, ragged = fbm(p / 160., 5) - .5;
      vec3 rock = sides(fC, 190.) * .6 + sides(fC, 47.) * .5; rock = mix(vec3(dot(rock, vec3(.33))), rock, .28) * vec3(.86, .88, .94); rock *= .62 + .75 * vn(vec2(high / 26. + p.x / 160., p.y / 420.)) * vn(p / 60.) + .25;
      vec3 tN = sides(fN, 47.) * 2. - 1.; if (uJob != 0) s.n = normalize(s.n + vec3(tN.x, 0., tN.y) * .55 * smoothstep(.08, .3, slope));
      vec3 meadow = texture(gC, p / 21.).rgb * mix(vec3(.42, .55, .30), vec3(.78, .74, .46), fbm(p / 120., 4)) * (.7 + .6 * fbm(p / 13., 3));
      vec3 under = texture(lC, p / 11.).rgb * vec3(.20, .26, .13);
      vec3 low = mix(under, meadow, smoothstep(.47, .55, fbm(p / 520. + 3., 4)));
      float alpine = smoothstep(620., 900., high + ragged * 520.), bare = max(smoothstep(.15, .30, slope + ragged * .16), alpine);
      vec3 a = mix(low, rock, bare);
      // Summer snow lies in gullies and on ledges near the tops.
      float snow = smoothstep(900., 1500., high + ragged * 900.) * smoothstep(.50, .30, slope + (fbm(p / 45. + 9., 4) - .5) * .42); a = mix(a, vec3(.80, .84, .90), snow);
      s.albedo = a; s.gloss = 0.;
    }`, { fC: face.color, fN: face.normal, sC: stone.color, sN: stone.normal, lC: floor_.color, gC: grass.color, base: { value: base } });
  scene.add(terrain(height, land, { near: 120, far: 21000, half: 46, rows: 1700, cols: 1900 }));
  await log('range');
  const firs = await model('fir_sapling_medium', { thin: .4, color: [2.0, 2.35, 1.9] }); await log(`firs: ${firs.map(f => `${f.name} ${f.height.toFixed(0)} m`)}`);
  const pictures = []; for (const f of firs) { pictures.push(await impostor(f, { views: f.triangles > 3e6 ? 3 : 5, size: 512, sky: 48, samples: 10 })); for (const [g] of f.parts) g.dispose(); } await log('tree pictures');
  const lists = pictures.map(() => []); let count = 0;
  for (let i = 0; i < 420000; i++) { const d = 170 * Math.pow(13500 / 170, Math.pow(rnd(), .62)), x = (rnd() * 2 - 1) * d * .84, z = -d, h = view(x, z), up = h - base, slope = slopeAt(x, z, h);
    if (woods(x, z) > .50 + .08 * rnd() || rnd() < .32 || slope > .62 + .2 * rnd() || up > 620 + 420 * (fbm(x / 300, z / 300, 3)) * (.7 + .6 * rnd())) continue;
    const k = Math.floor(rnd() ** 1.3 * lists.length), g = .62 + .6 * rnd() * (.5 + fbm(x / 90, z / 90, 2)); lists[k].push({ x, z, y: height(x, z) - .5, height: (15 + 17 * rnd() ** 1.5) * (1 - .45 * smooth(300, 900, up)), tint: [g * (1 + .22 * rnd()), g, g * (.85 + .2 * rnd())] }); count++; }
  lists.forEach((l, k) => scene.add(forest(pictures[k], l, k + 1, { squeeze: .74 }))); await log(`${count} trees`);
  return { scene, eye: new THREE.Vector3(0, height(0, -150) + EYE, 0), near: 60, far: 26000,
    boxes: [{ centre: new THREE.Vector3(0, 0, -520), radius: 480 }, { centre: new THREE.Vector3(0, 100, -2900), radius: 2900 }, { centre: new THREE.Vector3(0, 900, -10500), radius: 11500 }] };
}
