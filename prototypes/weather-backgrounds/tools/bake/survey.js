// Contact sheets for choosing viewpoints and models: scene=survey what=tetons|monument|bigsur, or what=models ids=a,b,c
import * as THREE from 'three'; import { elevation, model, impostor } from './core.js';
export async function build({ options, save, log }) {
  if (options.what !== 'models') { const e = await elevation(options.what), n = e.n; let lo = 1e9, hi = -1e9; for (const v of e.data) { lo = Math.min(lo, v); hi = Math.max(hi, v); } await log(`${n} px, ${e.metres.toFixed(1)} m, ${lo.toFixed(0)}..${hi.toFixed(0)} m`);
    const at = (x, y) => e.data[Math.min(n - 1, y) * n + Math.min(n - 1, x)]; await save(options.what, n, n, 1, i => { const y = Math.floor(i / n), x = i % n, r = n - 1 - y; if (x % 128 === 0 || r % 128 === 0) return 1; return .15 + .5 * (at(x, r) - lo) / (hi - lo) + (at(x, r) - at(x + 1, r + 1)) / e.metres * .25; }); return; }
  for (const id of options.ids.split(',')) { const list = await model(id, { thin: .4 }); for (const [k, v] of list.entries()) { const m = await impostor(v, { views: 2, size: 256, sky: 32, samples: 6 }), { width, height, data } = m.colour.image, nd = m.normal.image.data; await log(`${id} ${k} ${v.name} ${v.height.toFixed(2)} m tall, radius ${v.radius.toFixed(2)}`);
    await save(`${id}-${k}`, width, height, 3, (i, c) => { const a = data[i * 4 + 3] / 255; return data[i * 4 + c] / 255 * a * Math.sqrt(nd[i * 4 + 3] / 255) * 1.3 + .25 * (1 - a); }); } }
}
