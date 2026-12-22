// Downloads the source assets for bake.mjs into a cache folder outside the repo.
//   node tools/fetch_assets.mjs <cache folder>
// Poly Haven and ambientCG assets are CC0. Elevation is from the open Terrain Tiles set on AWS; the
// areas used are in the United States, where the source is USGS 3DEP (public domain).
import { mkdir, writeFile, access } from 'node:fs/promises';
import { execFileSync } from 'node:child_process';
import path from 'node:path';

const MODELS = `searsia_lucida searsia_burchellii othonna_cerarioides didelta_spinosa wild_rooibos_bush quiver_tree_01 quiver_tree_02
  namaqualand_boulder_02 namaqualand_boulder_03 namaqualand_boulder_05 namaqualand_cliff_01 namaqualand_cliff_02
  fir_sapling_medium grass_medium_01 grass_medium_02 grass_bermuda_01 island_tree_02 tree_small_02
  shrub_02 shrub_04 coast_rocks_01 coast_rocks_05 coast_land_rocks_04 coastal_cliff_01 coastal_cliff_02 flower_heliophila`.split(/\s+/);
const TEXTURES = `aerial_sand sand_01 gravelly_sand sandy_gravel_02 red_sand rock_face rock_face_03 cliff_side aerial_rocks_02 aerial_grass_rock
  snow_field_aerial forest_floor grass_ground rocky_terrain_02 coast_sand_01 terrain_red_01 dry_ground_01`.split(/\s+/);
const FACADES = '001 005 006 018B 019B 020B 021B 022B 023B 024B 025B'.split(' ');
// name: zoom, first tile x, first tile y, tiles across (Web Mercator)
const ELEVATION = { tetons: [12, 43.76, -110.76, 5], monument: [13, 36.98, -110.10, 5], bigsur: [13, 36.28, -121.87, 3] };

const cache = process.argv[2];
if (!cache) { console.error('usage: node fetch_assets.mjs <cache folder>'); process.exit(1); }
const headers = { 'user-agent': 'asset-fetch/1.0' };
const exists = file => access(file).then(() => true, () => false);
async function save(url, file) {
  if (await exists(file)) return;
  const response = await fetch(url, { headers });
  if (!response.ok) throw new Error(`${response.status} ${url}`);
  await mkdir(path.dirname(file), { recursive: true });
  await writeFile(file, Buffer.from(await response.arrayBuffer()));
}
const files = async id => (await fetch(`https://api.polyhaven.com/files/${id}`, { headers })).json();

const jobs = [
  ...MODELS.map(id => async () => {
    const { url, include } = (await files(id)).gltf['1k'].gltf, dir = path.join(cache, 'models', id);
    for (const [name, part] of Object.entries(include)) {
      const file = path.resolve(dir, name);
      if (!file.startsWith(path.resolve(dir) + path.sep)) throw new Error(`unsafe path ${name}`);
      await save(part.url, file);
    }
    await save(url, path.join(dir, 'model.gltf'));
  }),
  ...TEXTURES.map(id => async () => {
    const maps = await files(id);
    await save(maps.Diffuse['2k'].jpg.url, path.join(cache, 'textures', id, 'color.jpg'));
    await save(maps.nor_gl['2k'].jpg.url, path.join(cache, 'textures', id, 'normal.jpg'));
  }),
  ...FACADES.map(id => async () => {
    const dir = path.join(cache, 'facades', id), zip = path.join(dir, 'maps.zip');
    await save(`https://ambientcg.com/get?file=Facade${id}_1K-JPG.zip`, zip);
    execFileSync('unzip', ['-oqj', zip, '*.jpg', '-d', dir]);
  }),
  ...Object.entries(ELEVATION).flatMap(([name, [z, lat, lon, across]]) => {
    const n = 2 ** z, r = lat * Math.PI / 180;
    const x0 = Math.floor((lon + 180) / 360 * n) - (across >> 1), y0 = Math.floor((1 - Math.asinh(Math.tan(r)) / Math.PI) / 2 * n) - (across >> 1);
    const metres = 40075016.686 * Math.cos(r) / n / 256;
    return [async () => { await mkdir(path.join(cache, 'elevation', name), { recursive: true });
      await writeFile(path.join(cache, 'elevation', name, 'info.json'), JSON.stringify({ z, x0, y0, across, metres })); },
    ...Array.from({ length: across * across }, (_, i) => () => { const x = i % across, y = Math.floor(i / across);
      return save(`https://s3.amazonaws.com/elevation-tiles-prod/terrarium/${z}/${x0 + x}/${y0 + y}.png`, path.join(cache, 'elevation', name, `${x}-${y}.png`)); })];
  }),
  async () => {
    const zip = path.join(cache, 'three.tgz'); await save('https://registry.npmjs.org/three/-/three-0.170.0.tgz', zip);
    execFileSync('tar', ['-xzf', zip, '-C', cache, 'package/build', 'package/examples/jsm']);
  },
];
let next = 0, failed = 0;
await Promise.all(Array.from({ length: 10 }, async () => {
  while (next < jobs.length) { const i = next++; try { await jobs[i](); } catch (e) { failed++; console.error(`job ${i}: ${e.message}`); } }
}));
console.log(`${jobs.length - failed} of ${jobs.length} downloads ready in ${cache}`); process.exit(failed ? 1 : 0);
