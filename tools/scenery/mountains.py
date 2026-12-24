"""Mountains: the Teton range from its real elevation data, above a forest of scanned firs.

    blender -b --factory-startup --python-exit-code 1 -P tools/scenery/mountains.py -- ~/weather-assets <render folder> <image folder> [width] [samples]

The render folder keeps the raw layers (large; don't commit them). The image folder gets the app's files.
"""
import math
import sys
import time
from pathlib import Path

import bpy
import numpy as np

sys.path.insert(0, str(Path(__file__).parent))
from scene import Elevation, Nodes, fbm, grid, noise, pack, prepare, render, scatter, smooth  # noqa: E402

EYE = 58        # metres above the ground
start = time.time()


def log(text):
    print(f"[{time.time() - start:.0f}s] {text}", flush=True)


def land_material(textures):
    m = Nodes("land")
    place = m.new("ShaderNodeNewGeometry").outputs["Position"]
    snow, bare, open_ = m.number("snow"), m.number("bare"), m.number("open")

    def tile(name, layer, metres, colour=True, box=True):
        spot = m.new("ShaderNodeVectorMath", {0: place, 1: (1 / metres,) * 3}, operation="MULTIPLY").outputs[0]
        return m.image(textures / name / f"{layer}.jpg", spot, colour, box).outputs[0]
    rock = m.blend(.45, tile("rock_face_03-4k", "color", 170), tile("aerial_rocks_02-4k", "color", 61))
    rock = m.new("ShaderNodeHueSaturation", {"Color": rock, "Saturation": .45, "Value": 1.15}).outputs[0]
    # Bands of darker and rustier rock, stretched along the strata.
    band = m.new("ShaderNodeVectorMath", {0: place, 1: (.0035, .0035, .016)}, operation="MULTIPLY").outputs[0]
    rock = m.blend(m.between(.35, .68, m.noise(band, 1.0, 6.0)), rock, m.blend(1.0, rock, (.62, .57, .54), "MULTIPLY"))
    meadow = m.blend(m.noise(place, .011), (.095, .125, .042), (.25, .215, .092))
    meadow = m.blend(.75, meadow, m.blend(1.0, meadow, tile("grass_ground-2k", "color", 23, box=False), "OVERLAY"))
    under = m.blend(1.0, tile("forest_floor-2k", "color", 13, box=False), (.30, .34, .20), "MULTIPLY")
    grain = m.math("ADD", m.math("MULTIPLY", m.noise(place, .035, 6.0), .6), m.math("MULTIPLY", m.noise(place, .16, 5.0), .4))
    ragged = m.math("SUBTRACT", grain, .5)
    low = m.blend(m.between(.42, .58, m.math("ADD", open_, m.math("MULTIPLY", ragged, .5))), under, meadow)
    ground = m.blend(m.between(.40, .60, m.math("ADD", bare, m.math("MULTIPLY", ragged, .9))), low, rock)
    white = m.between(.44, .56, m.math("ADD", snow, m.math("MULTIPLY", ragged, 1.0)))
    colour = m.blend(white, ground, (.80, .84, .90))
    rough = m.math("ADD", m.math("MULTIPLY", tile("rock_face_03-4k", "height", 170, False), 9.0), m.math("MULTIPLY", tile("aerial_rocks_02-4k", "height", 61, False), 3.0))
    rough = m.math("MULTIPLY", rough, m.math("MULTIPLY", m.math("ADD", bare, .08), m.math("SUBTRACT", 1.0, m.math("MULTIPLY", white, .85))))
    bump = m.new("ShaderNodeBump", {"Height": rough, "Distance": 1.0, "Strength": .8}).outputs[0]
    return m.finish(m.new("ShaderNodeBsdfDiffuse", {"Color": colour, "Normal": bump}).outputs[0])


def tree_materials(tree, folder):
    """Matte copies of a tree's materials. The app adds its own shine, so a plate holds only matte light."""
    for slot in tree.material_slots:
        name = slot.material.name.removeprefix("fir_tree_01_")
        m = Nodes(f"matte {name}")
        coords = m.new("ShaderNodeAttribute", attribute_name="UVMap").outputs["Vector"]
        chance = m.new("ShaderNodeObjectInfo").outputs["Random"]
        twig = name.startswith("twig")
        colour = m.image(folder / f"fir_tree_01_{'bark' if name == 'dead_branches' else name}_diff_1k.png", coords).outputs[0]
        if twig:
            tint = m.blend(chance, (.62, .74, .60), (1.30, 1.16, .78))
            colour = m.new("ShaderNodeHueSaturation", {"Color": m.blend(1.0, colour, tint, "MULTIPLY"), "Saturation": .8, "Value": 1.95}).outputs[0]
        shader = m.new("ShaderNodeBsdfDiffuse", {"Color": colour}).outputs[0]
        if twig:
            through = m.new("ShaderNodeBsdfTranslucent", {"Color": colour}).outputs[0]
            shader = m.new("ShaderNodeMixShader", {0: .4, 1: shader, 2: through}).outputs[0]
            alpha = m.image(folder / f"fir_tree_01_{name}_alpha_1k.png", coords, colour=False).outputs[0]
            solid = m.math("GREATER_THAN", alpha, .35)
            shader = m.new("ShaderNodeMixShader", {0: solid, 1: m.new("ShaderNodeBsdfTransparent").outputs[0], 2: shader}).outputs[0]
        slot.material = m.finish(shader)


def build(cache, detail):
    elevation = Elevation(cache / "elevation" / "tetons-14")
    k, heading = elevation.n * elevation.metres / 660, math.radians(266)
    east, south, c, s = (540 - 330) * k, (352 - 330) * k, math.cos(heading), math.sin(heading)

    def view(x, y):
        return elevation(east + x * c + y * s, south + x * s - y * c)

    def slope(x, y, step=14):
        return np.hypot(view(x + step, y) - view(x - step, y), view(x, y + step) - view(x, y - step)) / (2 * step)
    base = float(view(np.array([0.]), np.array([300.]))[0])

    def height(x, y, steep):
        # The survey has a point every 7 to 10 m; noise adds what is smaller.
        s = smooth(.35, 1.2, steep)
        crag = 1 - np.abs(2 * fbm(x / 95 + 5, y / 95, 5) - 1)
        return view(x, y) - base + s * 34 * (crag - .75) + s * 7 * (fbm(x / 19, y / 19, 3) - .5) + (1 - s) * 5 * (fbm(x / 240, y / 240, 3) - .5)

    def woods(x, y):
        return fbm(x / 520 + 3, -y / 520, 4)
    # Most rows go where the range is, since it is seen face on.
    near, far = round(500 * detail), round(1900 * detail)
    ahead = np.concatenate([np.geomspace(120, 2500, near, endpoint=False), np.geomspace(2500, 21000, far)])
    side = np.tan(np.linspace(-1, 1, round(2900 * detail)) * math.radians(43))
    y = np.repeat(ahead[:, None], len(side), 1)
    x = y * side[None]
    steep = slope(x, y)
    z = height(x, y, steep)
    tilt = 1 - 1 / np.sqrt(1 + steep ** 2)
    # Above zero in gullies, where snow lasts.
    hollow = np.clip(((view(x + 70, y) + view(x - 70, y) + view(x, y + 70) + view(x, y - 70)) / 4 - view(x, y)) / 14, -1, 1)
    patchy = fbm(x / 160, y / 160, 5) - .5
    bare = np.maximum(smooth(.13, .30, tilt + patchy * .16), smooth(620, 900, z + patchy * 520))
    snow = smooth(650, 1400, z + patchy * 700) * np.clip(.98 - 1.55 * tilt + .6 * hollow, 0, 1)
    grid("range", x, y, z, {"snow": snow, "bare": bare, "open": smooth(.42, .56, woods(x, y))}, land_material(cache / "textures"))
    log(f"range: {x.size / 1e6:.1f}M points, highest {z.max():.0f} m")

    folder = cache / "blend" / "fir_tree_01"
    names = [f"fir_tree_01_{v}_LOD{d}" for d in (1, 2) for v in "abc"]
    with bpy.data.libraries.load(str(folder / "model.blend")) as (_, wanted):
        wanted.objects = names
    trees = {o.name: o for o in wanted.objects}
    for o in trees.values():
        tree_materials(o, folder / "textures")
    rng = np.random.default_rng(5)
    spots = []
    for closest, farthest, area in ((165, 1300, 42), (1300, 4200, 75), (4200, 12500, 330)):     # square metres each
        reach = math.tan(math.radians(42))
        count = int(reach * (farthest ** 2 - closest ** 2) / area)
        ty = np.sqrt(rng.uniform(closest ** 2, farthest ** 2, count))
        tx = rng.uniform(-reach, reach, count) * ty
        rise, up = slope(tx, ty), view(tx, ty) - base
        chance = rng.random((4, count))
        line = 620 + 420 * fbm(tx / 300, ty / 300, 3) * (.7 + .6 * chance[0])
        keep = (woods(tx, ty) < .50 + .07 * chance[1]) & (rise < .75 + .25 * chance[2]) & (up < line)
        # Lone trees out in the meadows.
        keep |= (chance[3] < .025) & (rise < .5) & (up < line)
        tx, ty, rise, up = tx[keep], ty[keep], rise[keep], up[keep]
        tall = (13 + 17 * rng.random(len(tx)) ** 1.4) * (1 - .45 * smooth(300, 900, up)) * (1.25 if closest > 4000 else 1)
        spots.append((tx, ty, height(tx, ty, rise) - .4, tall, np.full(len(tx), 1 if closest < 1000 else 2)))
    tx, ty, tz, tall, lod = (np.concatenate(p) for p in zip(*spots))
    kind = rng.integers(0, 3, len(tx))
    for d in (1, 2):
        for i, v in enumerate("abc"):
            pick, source = (lod == d) & (kind == i), trees[f"fir_tree_01_{v}_LOD{d}"]
            scatter(f"firs {v}{d}", source, np.stack([tx, ty, tz], -1)[pick], tall[pick] / source.dimensions.z, rng.uniform(0, 2 * math.pi, pick.sum()))
    log(f"{len(tx)} firs")
    spot = np.array([0.]), np.array([150.])
    return 0, 0, float(height(*spot, slope(*spot))[0]) + EYE


if __name__ == "__main__":
    cache, renders, images, *rest = sys.argv[sys.argv.index("--") + 1:]
    renders, images = Path(renders).expanduser(), Path(images).expanduser()
    width, samples = (int(v) for v in (*rest, *("3600", "64")[len(rest):]))
    if width:       # 0 packs the last render again
        bpy.ops.wm.read_factory_settings(use_empty=True)
        eye = build(Path(cache).expanduser(), min(1, max(.45, width / 3600)))
        prepare(eye, width)
        render(renders, samples, samples * 2)
        log("rendered")
    pack("mountains", renders, images)
    log("packed")
