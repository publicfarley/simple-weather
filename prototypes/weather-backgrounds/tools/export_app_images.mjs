// Writes the scenery plates and biome map as plain image files for the app. Needs ffmpeg.
//   node tools/export_app_images.mjs
// Run it again after rebuilding a plate or the map.
//
// The color and surface-direction layers are split into one grey image per channel. AVIF keeps color at
// half resolution, and iOS enlarges it in visible 2x2 blocks where browsers blend. Grey has no such loss.
import { execFile } from 'node:child_process'; import { mkdir, mkdtemp, readFile, rm, writeFile } from 'node:fs/promises'; import os from 'node:os'; import path from 'node:path'; import { promisify } from 'node:util'; import vm from 'node:vm'; import { fileURLToPath } from 'node:url';

const source = path.join(path.dirname(fileURLToPath(import.meta.url)), '..'), target = path.join(source, '../../SimpleWeather/Scenery/Images');
const load = async file => { const context = { window: {} }; vm.runInNewContext(await readFile(path.join(source, file), 'utf8'), context); return context.window; };
const decode = dataUrl => Buffer.from(dataUrl.slice(dataUrl.indexOf(',') + 1), 'base64'), run = promisify(execFile);
const work = await mkdtemp(path.join(os.tmpdir(), 'export-'));

// Lower is better. Lighting shows errors in surface direction more than in color.
const QUALITY = { colour: 12, normal: 6 };

async function split(name, bytes, crf) {
  const input = path.join(work, name + '.avif'); await writeFile(input, bytes);
  for (const channel of ['r', 'g', 'b']) {
    const filter = `scale=in_range=full:out_range=full:in_color_matrix=bt709:flags=bilinear+accurate_rnd+full_chroma_int,format=gbrp10le,extractplanes=${channel},scale=in_range=full:out_range=full`;
    await run('ffmpeg', ['-loglevel', 'error', '-y', '-i', input, '-vf', filter, '-pix_fmt', 'yuv420p10le', '-color_range', 'pc', '-colorspace', 'bt709', '-color_primaries', 'bt709', '-color_trc', 'iec61966-2-1',
      '-c:v', 'libsvtav1', '-crf', String(crf), '-preset', '4', '-svtav1-params', 'avif=1', '-frames:v', '1', path.join(target, `${name}-${channel}.avif`)], { env: { ...process.env, SVT_LOG: '1' } });
  }
}

await rm(target, { recursive: true, force: true }); await mkdir(target, { recursive: true });
try {
  await Promise.all(['city', 'coast', 'desert', 'mountains', 'prairie'].map(async biome => {
    const { layers } = (await load(`plates/${biome}.js`)).PLATES[biome];
    for (const [layer, dataUrl] of Object.entries(layers)) {
      if (layer in QUALITY) await split(`${biome}-${layer}`, decode(dataUrl), QUALITY[layer]);
      else await writeFile(path.join(target, `${biome}-${layer}.avif`), decode(dataUrl));
    }
  }));
  await writeFile(path.join(target, 'biome-map.png'), decode((await load('biome-map.js')).BIOME_MAP));
} finally { await rm(work, { recursive: true, force: true }); }
