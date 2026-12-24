"""Lights finished layers roughly as the app does, to judge a plate without running it.

    blender -b -P tools/scenery/preview.py -- <render folder> <out.png>
"""
import sys
from pathlib import Path

import numpy as np
import OpenImageIO as oiio

sys.path.insert(0, str(Path(__file__).parent))
from scene import passes  # noqa: E402

folder, out = sys.argv[sys.argv.index("--") + 1:]
folder, views = Path(folder), []
sky = passes(folder / "sky.exr")
cover = sky["Combined"]["A"][..., None]
haze = np.exp(-40 * np.clip(1 - (1 - sky["Mist"]["Z"])[..., None] / np.maximum(cover, 1e-4), 0, 1) * .028)


def rgb(p, name="Combined"):
    return np.stack([p[name][c] for c in "RGB"], -1)


for sun, beam, dome in ((2, (2.6, 2.4, 2.1), (.30, .42, .62)), (3, (2.6, 1.3, .55), (.25, .27, .42)), (None, (0, 0, 0), (.75, .8, .88))):
    lit = rgb(sky) * dome + (rgb(passes(folder / f"{sun}.exr")) * beam if sun is not None else 0)
    air = np.array(dome) * 1.2
    picture = (lit / np.maximum(cover, 1e-4) * haze + air * (1 - haze)) * cover + air * (1 - cover)
    views.append(np.clip(picture / (1 + picture * .35), 0, 1) ** (1 / 2.2))
views.append(np.clip(rgb(sky, "Diffuse Color"), 0, 1) ** (1 / 2.2))
result = np.concatenate(views).astype(np.float32)
buffer = oiio.ImageBuf(oiio.ImageSpec(result.shape[1], result.shape[0], 3, oiio.UINT8))
buffer.set_pixels(oiio.ROI(), result)
buffer.write(out)
