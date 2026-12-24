"""City: an invented waterfront skyline made of surveyed New York buildings, mirrored and without the famous ones.

    blender -b --factory-startup --python-exit-code 1 -P tools/scenery/city.py -- ~/weather-assets <render folder> <image folder> [width] [samples]

The render folder keeps the raw layers (large; don't commit them). The image folder gets the app's files.
"""
import math
import re
import sys
import time
from pathlib import Path

import bpy
import numpy as np

sys.path.insert(0, str(Path(__file__).parent))
from scene import Nodes, pack, prepare, render, scatter  # noqa: E402

EYE, BANK = 46, 1050        # metres; the live water shader expects both
CENTRE = 3390, 5850         # metres east and north of the survey's corner: where the invented shore crosses the view
HEADING = math.radians(-61 + 24)    # clockwise from north; the avenues' grid is turned from it, so towers show two sides
FAMOUS = {24014, 23985, 24001, 23962, 24024, 318, 23968, 5470, 24013}
SEED = 14       # picks how each building is clad
start = time.time()


def log(text):
    print(f"[{time.time() - start:.0f}s] {text}", flush=True)


def survey(folder):
    """Corner positions in metres, and one row per outline: building, kind (0 ground, 1 roof, 2 wall), is a hole, first corner, corners."""
    saved = folder / "buildings.npz"
    if not saved.exists():
        kinds, building, kind, hole, count, points, rings = {b"Ground": 0, b"Roof": 1, b"Wall": 2}, -1, 0, 0, 0, [], []
        for m in re.finditer(rb"<bldg:(Building) |<bldg:(Ground|Roof|Wall)Surface|<gml:(interior)>|<gml:posList>([^<]*)", (folder / "manhattan.gml").read_bytes()):
            if m[1]:
                building += 1
            elif m[2]:
                kind = kinds[m[2]]
            elif m[3]:
                hole = 1
            else:
                p = ((np.array(m[4].split(), np.float64).reshape(-1, 3) - (980000, 195000, 0)) * .3048).astype(np.float32)[:-1]
                if len(p) > 2 and np.isfinite(p).all():
                    points.append(p)
                    rings.append((building, kind, hole, count, len(p)))
                    count += len(p)
                hole = 0
        np.savez(saved, points=np.concatenate(points), rings=np.array(rings, np.int32))
    data = np.load(saved)
    return data["points"], data["rings"]


def weathered(m, wall):
    """Stone, brick or metal with soot streaks, patches of repair and slightly uneven courses."""
    place = m.new("ShaderNodeNewGeometry").outputs["Position"]

    def cloud(across, up, detail):
        spot = m.new("ShaderNodeVectorMath", {0: place, 1: (across, across, up)}, operation="MULTIPLY").outputs[0]
        return m.noise(spot, 1.0, detail)
    worn = m.math("ADD", m.math("MULTIPLY", cloud(.30, .022, 6.0), .50), m.math("MULTIPLY", cloud(.045, .05, 4.0), .42))
    worn = m.math("ADD", worn, m.math("MULTIPLY", cloud(.9, 1.6, 2.0), .22))
    return m.blend(1.0, wall, m.new("ShaderNodeCombineColor", {i: m.math("ADD", .42, worn) for i in range(3)}).outputs[0], "MULTIPLY")


def facade_material(switches):
    m = Nodes("facade")
    glow_out = m.new("ShaderNodeOutputAOV", aov_name="glow")
    geometry = m.new("ShaderNodeNewGeometry")
    split = m.new("ShaderNodeSeparateXYZ", {0: m.new("ShaderNodeAttribute", attribute_name="UVMap").outputs["Vector"]})
    across, up = split.outputs[0], split.outputs[1]
    seed, wide, tall, busy, frost, bays, sheer = (m.number(n) for n in ("seed", "wide", "tall", "busy", "frost", "bays", "sheer"))
    wall = m.new("ShaderNodeAttribute", attribute_name="wall").outputs["Color"]
    glass = m.new("ShaderNodeAttribute", attribute_name="glass").outputs["Color"]

    def inside(x, share):       # 1 in the middle `share` of each repeat
        return m.math("LESS_THAN", m.math("ABSOLUTE", m.math("SUBTRACT", m.math("FRACT", x), .5)), m.math("MULTIPLY", share, .5))

    def chance(*parts):         # a random number for each combination of whole numbers
        spot = m.new("ShaderNodeCombineXYZ", {i: p for i, p in enumerate(parts)}).outputs[0]
        return m.new("ShaderNodeTexWhiteNoise", {"Vector": spot}, noise_dimensions="3D")

    def both(a, b):
        return m.math("MULTIPLY", a, b)
    bay, floor = m.math("FLOOR", across), m.math("FLOOR", up)
    number = m.math("MULTIPLY", seed, 977)
    # Plant floors have louvres in place of windows.
    plant = m.math("LESS_THAN", m.math("FLOORED_MODULO", m.math("ADD", floor, m.math("FLOOR", m.math("MULTIPLY", seed, 60))), 31), 1.5)
    plant = both(both(plant, m.math("GREATER_THAN", floor, 12)), sheer)
    on_wall = both(m.math("GREATER_THAN", across, 0), m.math("LESS_THAN", across, bays))
    window = both(both(inside(across, wide), inside(up, tall)), on_wall)
    pane = both(window, m.math("SUBTRACT", 1, plant))
    each = chance(bay, floor, number)
    # Frames: a rim around each window, one upright, and a rail across older sashes.
    rim = m.math("SUBTRACT", 1, both(inside(across, both(wide, .88)), inside(up, both(tall, .91))))
    upright = m.math("LESS_THAN", m.math("ABSOLUTE", m.math("SUBTRACT", m.math("FRACT", across), .5)), .022)
    rail = both(m.math("LESS_THAN", m.math("ABSOLUTE", m.math("SUBTRACT", m.math("FRACT", up), .52)), .014), m.math("SUBTRACT", 1, sheer))
    frame = both(m.math("MAXIMUM", rim, m.math("MAXIMUM", upright, rail)), both(pane, m.math("SUBTRACT", 1, both(sheer, .7))))
    drawn = m.math("GREATER_THAN", m.math("FRACT", up), m.math("ADD", .35, both(chance(floor, bay, number).outputs[0], .5)))
    blind = both(m.math("LESS_THAN", each.outputs[0], frost), drawn)
    dark = m.new("ShaderNodeHueSaturation", {"Color": glass, "Value": m.math("ADD", .55, both(each.outputs[0], .9))}).outputs[0]
    # Behind glass walls, the floor edge shows as a paler band.
    slab = both(sheer, m.math("LESS_THAN", m.math("FRACT", up), .27))
    dark = m.blend(both(slab, .55), dark, m.blend(.55, glass, wall))
    dark = m.blend(both(blind, .6), dark, (.24, .23, .21))
    dark = m.blend(both(frame, .75), dark, m.blend(m.math("GREATER_THAN", seed, .45), (.045, .045, .045), (.34, .33, .31)))
    solid = weathered(m, wall)
    colour = m.blend(pane, m.blend(plant, solid, m.blend(.75, wall, (.075, .078, .082))), dark)
    # No two panes hang quite straight, so each reflects a slightly different patch of its surroundings.
    lean = m.new("ShaderNodeVectorMath", {0: each.outputs[1], 1: (.5, .5, .5)}, operation="SUBTRACT").outputs[0]
    bulge = m.new("ShaderNodeVectorMath", {0: m.new("ShaderNodeTexNoise", {"Vector": geometry.outputs["Position"], "Scale": .22, "Detail": 2.0}).outputs[1], 1: (.5, .5, .5)}, operation="SUBTRACT").outputs[0]
    lean = m.new("ShaderNodeVectorMath", {0: m.new("ShaderNodeVectorMath", {0: lean, "Scale": .012}, operation="SCALE").outputs[0],
                                          1: m.new("ShaderNodeVectorMath", {0: bulge, "Scale": .030}, operation="SCALE").outputs[0]}, operation="ADD").outputs[0]
    lean = m.new("ShaderNodeVectorMath", {0: lean, "Scale": pane}, operation="SCALE").outputs[0]
    normal = m.new("ShaderNodeVectorMath", {0: geometry.outputs["Normal"], 1: lean}, operation="ADD").outputs[0]
    normal = m.new("ShaderNodeVectorMath", {0: normal}, operation="NORMALIZE").outputs[0]
    # Rooms, and sometimes most of a floor, are lit at night, brightest near the ceiling.
    room = chance(bay, floor, m.math("ADD", number, 31))
    working = m.math("LESS_THAN", chance(floor, number, 7).outputs[0], both(busy, .45))
    lit = m.math("LESS_THAN", room.outputs[0], m.math("ADD", busy, both(working, .6)))
    strength = m.math("ADD", .08, both(m.math("POWER", chance(floor, bay, 3).outputs[0], 2.5), .80))
    strength = both(strength, m.math("ADD", .45, both(m.math("FRACT", up), .75)))
    m.put(both(both(both(pane, m.math("SUBTRACT", 1, both(frame, .8))), lit), strength), glow_out.inputs["Value"])

    shine = both(both(pane, m.math("SUBTRACT", 1, both(frame, .8))), m.math("SUBTRACT", .95, both(blind, .25)))
    # The same strength at each angle as in the live shader.
    toward = m.new("ShaderNodeVectorMath", {0: geometry.outputs["Incoming"], 1: normal}, operation="DOT_PRODUCT").outputs["Value"]
    edge = m.math("POWER", m.math("SUBTRACT", 1, m.math("ABSOLUTE", toward)), 4)
    share = both(shine, m.math("ADD", .42, both(edge, .58)))
    matte = m.new("ShaderNodeBsdfDiffuse", {"Color": colour, "Normal": normal}).outputs[0]
    polish = m.new("ShaderNodeBsdfGlossy", {"Color": (1, 1, 1), "Roughness": .10, "Normal": normal}).outputs[0]
    mirror = m.new("ShaderNodeBsdfGlossy", {"Color": m.new("ShaderNodeCombineColor", {i: shine for i in range(3)}).outputs[0], "Roughness": .10, "Normal": normal}).outputs[0]
    switch = m.new("ShaderNodeValue")
    switches.append(switch.outputs[0])
    real = m.new("ShaderNodeMixShader", {0: share, 1: matte, 2: polish}).outputs[0]
    return m.finish(m.new("ShaderNodeMixShader", {0: switch.outputs[0], 1: real, 2: mirror}).outputs[0])


def matte_material(name, colour, switches, glow=0.0):
    """Plain surfaces, which turn black when windows turn into mirrors. `colour` builds the colour from the nodes."""
    m = Nodes(name)
    m.put(glow, m.new("ShaderNodeOutputAOV", aov_name="glow").inputs["Value"])
    switch = m.new("ShaderNodeValue")
    switches.append(switch.outputs[0])
    black = m.new("ShaderNodeBsdfDiffuse", {"Color": (0, 0, 0)}).outputs[0]
    return m.finish(m.new("ShaderNodeMixShader", {0: switch.outputs[0], 1: m.new("ShaderNodeBsdfDiffuse", {"Color": colour(m)}).outputs[0], 2: black}).outputs[0])


STONE = [(.40, .37, .315), (.35, .305, .24), (.31, .305, .295), (.41, .39, .35), (.24, .225, .205), (.46, .45, .43), (.28, .235, .19)]
BRICK = [(.23, .17, .13), (.15, .100, .080), (.31, .26, .205), (.18, .13, .105)]
METAL = [(.36, .38, .40), (.060, .052, .045), (.030, .031, .034), (.46, .47, .47), (.20, .22, .24), (.17, .13, .10)]
GLASS = [(.030, .048, .062), (.022, .030, .038), (.030, .055, .052), (.045, .062, .080), (.035, .030, .026)]


class Style:
    """How one building is clad: bay and floor size, each window's share of them, relief in metres, and colours."""

    def __init__(self, height, rng):
        def pick(colours):
            return np.array(colours[rng.integers(len(colours))])
        kind, u = rng.random(), rng.uniform
        modern = .15 + .60 * min(1, max(0, (height - 45) / 115)) + .22 * (height > 170)
        self.glass, self.balcony, self.band = pick(GLASS) * u(.8, 1.3), 0, u(.85, 1.1)
        self.sheer = kind < modern * .6
        if self.sheer:                  # curtain wall
            self.bay, self.storey, self.wide, self.tall, self.busy, self.frost = u(1.5, 2.2), u(3.8, 4.2), u(.90, .95), u(.92, .96), u(.10, .38), .06
            self.wall, self.pier, self.sill = pick(METAL), u(.10, .28), u(.05, .14)
        elif kind < modern * .85:        # deep piers from top to bottom
            self.bay, self.storey, self.wide, self.tall, self.busy, self.frost = u(1.5, 3.0), u(3.7, 4.1), u(.55, .70), u(.60, .74), u(.10, .38), .12
            self.wall, self.pier, self.sill = pick(METAL + STONE + STONE), u(.5, .95), u(.05, .15)
            self.band = u(.35, .8)
        elif kind < modern:             # ribbon windows
            self.bay, self.storey, self.wide, self.tall, self.busy, self.frost = u(1.8, 3.2), u(3.6, 4), .95, u(.44, .58), u(.10, .34), .20
            self.wall, self.pier, self.sill = pick(STONE + METAL), .06, u(.25, .5)
        else:                           # single windows in masonry
            masonry = STONE + BRICK if height < 95 else STONE + BRICK[2:3]
            self.bay, self.storey, self.wide, self.tall, self.busy, self.frost = u(1.9, 3.3), u(2.9, 3.7), u(.38, .56), u(.48, .62), u(.14, .36), .30
            self.wall, self.pier = pick(masonry) * u(.8, 1.1), u(.22, .45)
            self.sill = self.pier * u(.45, 1.0)
            self.band = u(.75, 1.0) if self.sill < self.pier * .8 else 1
            self.balcony = 1.4 if 30 < height < 150 and rng.random() < .16 else 0
        self.masonry = kind >= modern


class Blocks:
    """Collects boxes set against walls, and builds them as one mesh."""
    SIDES = np.array([(0, 1, 5, 4), (2, 6, 7, 3), (0, 4, 6, 2), (1, 3, 7, 5), (4, 5, 7, 6)])

    def __init__(self):
        self.corners, self.colours = [], []

    def add(self, start, along, out, spans, colours):
        """`spans` has a row for each box: from and to along the wall, up, and outward from it."""
        if not len(spans):
            return
        spans = np.asarray(spans, np.float32)
        pick = np.array([(i, 2 + j, 4 + k) for k in (0, 1) for j in (0, 1) for i in (0, 1)])
        s, z, d = (spans[:, pick[:, i]] for i in range(3))
        x = start[0] + s * along[0] + d * out[0]
        y = start[1] + s * along[1] + d * out[1]
        self.corners.append(np.stack([x, y, z], -1).astype(np.float32))
        self.colours.append(np.broadcast_to(np.asarray(colours, np.float32), (len(spans), 3)))

    def build(self, name, material):
        co, colours = np.concatenate(self.corners), np.concatenate(self.colours)
        mesh = bpy.data.meshes.new(name)
        mesh.vertices.add(len(co) * 8)
        mesh.vertices.foreach_set("co", co.ravel())
        faces = (np.arange(len(co), dtype=np.int32)[:, None, None] * 8 + self.SIDES).astype(np.int32)
        mesh.loops.add(faces.size)
        mesh.loops.foreach_set("vertex_index", faces.ravel())
        mesh.polygons.add(faces.size // 4)
        mesh.polygons.foreach_set("loop_start", np.arange(faces.size // 4, dtype=np.int32) * 4)
        mesh.update(calc_edges=True)
        mesh.shade_flat()
        paint = np.concatenate([colours, np.ones((len(colours), 1), np.float32)], 1).repeat(5, 0)
        mesh.attributes.new("wall", "FLOAT_COLOR", "FACE").data.foreach_set("color", paint.ravel())
        mesh.materials.append(material)
        bpy.context.scene.collection.objects.link(bpy.data.objects.new(name, mesh))
        log(f"{name}: {len(co) / 1e6:.2f}M boxes")


def relief(blocks, wall, look, rng):
    """Gives one flat wall its depth: piers, spandrels, belt courses, balconies and a parapet."""
    start, along, out, width, low, high, bays, margin = wall
    colour, storey, step = look.wall, look.storey, (width - 2 * margin) / max(bays, 1)
    boxes, paint = [], []

    def put(s0, s1, z0, z1, depth, shade, back=0.0):
        z0, z1 = max(z0, low), min(z1, high + 1.3)
        if z1 > z0 and s1 > s0:
            boxes.append((s0, s1, z0, z1, back, depth))
            paint.append(np.minimum(colour * shade, .62))
    if bays:
        half = (1 - look.wide) * step / 2
        for i in range(bays + 1):
            at = margin + i * step
            put(0 if i == 0 else at - half, width if i == bays else at + half, low, high, look.pier, 1)
        gap = (1 - look.tall) * storey / 2
        for k in range(int((low - 3) // storey), int((high - 3) // storey) + 2):
            at = 3 + k * storey
            put(0, width, at - gap, min(at + gap, high), look.sill, look.band)
        if look.balcony and bays > 2:
            run = 2 if bays > 5 else 1
            for i in range(int(rng.integers(0, 2)), bays - run + 1, run + int(rng.integers(1, 3))):
                for k in range(3, int((high - 3) // storey)):
                    at = 3 + k * storey
                    if at > low + 2:
                        put(margin + i * step + half, margin + (i + run) * step - half, at - .2, at + .85, look.balcony, 1.12)
    if look.masonry:        # belt courses and a cornice
        for at in (3 + 3 * storey, high - 2 * storey if high - low > 9 * storey else -1):
            if low < at < high:
                put(-.2, width + .2, at - .45, at + .35, look.pier + .30, 1.12)
        put(-.4, width + .4, high - .9, high + .1, look.pier + .55, 1.10)
    put(0, width, high - .1, high + 1.1, look.pier * .8, .95, -.35)     # parapet
    blocks.add(start, along, out, boxes, paint)


def rooftops(blocks, outlines, looks, rng):
    """Penthouses on tall towers, and machinery on every large flat roof."""
    for number, (p, owner, is_top) in enumerate(outlines):
        q = np.roll(p, -1, 0)
        area = abs((p[:, 0] * q[:, 1] - q[:, 0] * p[:, 1]).sum()) / 2
        if area < 70 or np.ptp(p[:, 2]) > .6:
            continue
        z, edge = p[:, 2].max(), (q - p)[:, :2]
        along = edge[np.argmax(np.hypot(*edge.T))]
        along = along / np.hypot(*along)
        out = np.array([-along[1], along[0]])
        s, d = p[:, :2] @ along, p[:, :2] @ out

        def within(u, v):       # is the point over this roof?
            s1, d1 = np.roll(s, -1), np.roll(d, -1)
            cross = (d > v) != (d1 > v)
            return (u < (s1 - s)[cross] * (v - d[cross]) / (d1 - d)[cross] + s[cross]).sum() % 2 == 1
        wide, deep, ms, md = np.ptp(s), np.ptp(d), (s.min() + s.max()) / 2, (d.min() + d.max()) / 2
        spans, colours = [], []

        def put(u, v, w, h, tall, shade):
            if all(within(u + i * w / 2, v + j * h / 2) for i in (-1, 1) for j in (-1, 1)):
                spans.append((u - w / 2, u + w / 2, z - .2, z + tall, v - h / 2, v + h / 2))
                colours.append(shade)
        if is_top and area > 180:
            tall, look = rng.uniform(4, 9) * (1.3 if z > 130 else .8), looks[owner]
            put(ms + rng.uniform(-.06, .06) * wide, md, wide * rng.uniform(.45, .72), deep * rng.uniform(.45, .70), tall, look.wall * rng.uniform(.5, .95))
            put(ms + rng.uniform(-.1, .1) * wide, md, wide * .28, deep * .30, tall + rng.uniform(2, 4.5), look.wall * .7)
        for _ in range(min(16, int(area / 55))):
            grey = rng.choice([.08, .14, .22, .32]) * rng.uniform(.8, 1.2)
            put(ms + rng.uniform(-.48, .48) * wide, md + rng.uniform(-.48, .48) * deep, rng.uniform(1.2, 5), rng.uniform(1.2, 4), rng.uniform(1, 3.6), (grey, grey, grey * 1.02))
        blocks.add((0, 0), along, out, spans, colours)


def buildings(folder, switches):
    points, rings = survey(folder)
    f, r = np.array([math.sin(HEADING), math.cos(HEADING)]), np.array([math.cos(HEADING), -math.sin(HEADING)])
    flat = points[:, :2] - np.array(CENTRE)
    placed = np.stack([-(flat @ r), flat @ f + BANK, points[:, 2]], -1).astype(np.float32)      # mirrored left to right
    owner = np.repeat(rings[:, 0], rings[:, 4])
    count = rings[:, 0].max() + 1

    def extreme(f, fill, values):
        out = np.full(count, fill, np.float32)
        f.at(out, owner, values)
        return out
    nearest, top, low = extreme(np.minimum, 1e9, placed[:, 1]), extreme(np.maximum, -1e9, placed[:, 2]), extreme(np.minimum, 1e9, placed[:, 2])
    left, right = extreme(np.minimum, 1e9, placed[:, 0]), extreme(np.maximum, -1e9, placed[:, 0])
    keep = (nearest > BANK + 62) & (left < .86 * nearest + 60) & (right > -.86 * nearest - 60)
    keep[[b for b in FAMOUS if b < count]] = False
    # Stand every building on level ground.
    placed[:, 2] += (3 - low)[owner]
    rings = rings[keep[rings[:, 0]] & (rings[:, 1] > 0) & (rings[:, 2] == 0)]
    log(f"{keep.sum()} buildings, {len(rings)} surfaces, tallest {(top - low)[keep].max():.0f} m, {left[keep].min():.0f} to {right[keep].max():.0f} m across")

    sizes, first = rings[:, 4], np.cumsum(rings[:, 4]) - rings[:, 4]
    corners = np.repeat(rings[:, 3] - first, sizes) + np.arange(sizes.sum())
    co, face = placed[corners], np.repeat(np.arange(len(rings)), sizes)
    after = np.arange(len(co)) + 1
    after[first + sizes - 1] = first
    # Twice the area, facing outward. The mirroring turned every outline round.
    facing = -np.add.reduceat(np.cross(co, co[after]), first)
    # Metres along each wall from one end.
    run = co[after, :2] - co[:, :2]
    length = np.hypot(run[:, 0], run[:, 1])
    order = np.lexsort((-length, face))
    longest = order[np.unique(face[order], return_index=True)[1]]
    along = run[longest] / np.maximum(length[longest], 1e-6)[:, None]
    t = (co[:, :2] * along[face]).sum(-1)
    begin, bottom = np.minimum.reduceat(t, first), np.minimum.reduceat(co[:, 2], first)
    width, high = np.maximum.reduceat(t, first) - begin, np.maximum.reduceat(co[:, 2], first)
    rng = np.random.default_rng(SEED)
    looks = [Style(h, rng) for h in (top - low)]

    def each(name):
        return np.array([getattr(look, name) for look in looks], np.float32)
    bay, storey = each("bay"), each("storey")
    b = rings[:, 0]
    margin = np.clip(width * .06, .15, 1.3)
    bays = np.where(width > 1.6, np.maximum(1, np.round((width - 2 * margin) / bay[b])), 0)
    uv = np.stack([(t - (begin + margin)[face]) / np.maximum(width - 2 * margin, 1e-3)[face] * np.maximum(bays, 1)[face], (co[:, 2] - 3) / storey[b][face]], -1).astype(np.float32)

    mesh = bpy.data.meshes.new("buildings")
    mesh.vertices.add(len(co))
    mesh.vertices.foreach_set("co", co.ravel())
    mesh.loops.add(len(co))
    mesh.loops.foreach_set("vertex_index", np.arange(len(co), dtype=np.int32))
    mesh.polygons.add(len(rings))
    mesh.polygons.foreach_set("loop_start", first.astype(np.int32))
    mesh.polygons.foreach_set("material_index", (rings[:, 1] == 1).astype(np.int32))
    mesh.update(calc_edges=True)
    mesh.shade_flat()
    mesh.attributes.new("UVMap", "FLOAT2", "CORNER").data.foreach_set("vector", uv.ravel())
    chance = rng.random(count).astype(np.float32)
    for key, values in (("seed", chance[b]), ("bays", bays.astype(np.float32)), *((name, each(name)[b]) for name in ("wide", "tall", "busy", "frost", "sheer"))):
        mesh.attributes.new(key, "FLOAT", "FACE").data.foreach_set("value", values)
    for key in ("wall", "glass"):
        mesh.attributes.new(key, "FLOAT_COLOR", "FACE").data.foreach_set("color", np.concatenate([each(key)[b], np.ones((len(b), 1), np.float32)], 1).ravel())

    def roof(m):
        place, seed = m.new("ShaderNodeNewGeometry").outputs["Position"], m.number("seed")
        shade = m.math("MULTIPLY", m.math("ADD", .07, m.math("MULTIPLY", m.math("POWER", seed, 2), .33)), m.math("ADD", .6, m.math("MULTIPLY", m.noise(place, .12, 5.0), .8)))
        return m.new("ShaderNodeCombineColor", {0: shade, 1: shade, 2: m.math("MULTIPLY", shade, .97)}).outputs[0]
    mesh.materials.append(facade_material(switches))
    mesh.materials.append(matte_material("roof", roof, switches))
    bpy.context.scene.collection.objects.link(bpy.data.objects.new("buildings", mesh))

    # Relief goes on upright, oblong walls that face the viewer and are near enough for it to show.
    middle = np.add.reduceat(co, first) / sizes[:, None]
    out = facing[:, :2] / np.maximum(np.hypot(facing[:, 0], facing[:, 1]), 1e-6)[:, None]
    oblong = np.abs(np.linalg.norm(facing, axis=1) / 2 / np.maximum(width * (high - bottom), 1e-3) - 1) < .04
    seen = (rings[:, 1] == 2) & oblong & ((out * middle[:, :2]).sum(1) < 0) & (middle[:, 1] < 2300) & (width > 1.6) & (high - bottom > 2)
    blocks = Blocks()
    for w in np.flatnonzero(seen):
        base = middle[w, :2] - along[w] * (middle[w, :2] @ along[w] - begin[w])
        relief(blocks, (base, along[w], out[w], float(width[w]), float(bottom[w]), float(high[w]), int(bays[w]), float(margin[w])), looks[b[w]], rng)

    # Masts and water tanks stand on each building's highest roof.
    roofs = np.flatnonzero(rings[:, 1] == 1)
    best = roofs[np.lexsort((-middle[roofs, 2], b[roofs]))]
    best = best[np.unique(b[best], return_index=True)[1]]
    tops = set(best.tolist())
    rooftops(blocks, [(co[first[i]:first[i] + sizes[i]], b[i], i in tops) for i in roofs if middle[i, 1] < 3000], looks, rng)
    blocks.build("relief", matte_material("trim", lambda m: weathered(m, m.new("ShaderNodeAttribute", attribute_name="wall").outputs["Color"]), switches))
    spot, height, pick = middle[best], middle[best][:, 2], rng.random(len(best))
    steel = matte_material("steel", lambda m: (.22, .22, .23), switches)
    wood = matte_material("wood", lambda m: (.16, .115, .08), switches)
    for name, use, material, parts, size in (
            ("mast", (height > 150) & (pick < .13), steel, [(.022, .010, 0, .55), (.009, .004, .55, 1)], (28, 60)),
            ("tank", (height > 22) & (height < 95) & (pick < .33), wood, [(.30, .30, .30, .80), (.33, .01, .80, 1), (.22, .22, 0, .30)], (6.5, 9))):
        scatter(name + "s", turned(name, parts, material), spot[use] - (0, 0, .3), rng.uniform(*size, use.sum()), rng.uniform(0, 6, use.sum()))


def turned(name, parts, material):
    """A hidden pattern object made of cones: radius below, radius above, from and to height, as shares of its size."""
    corners, faces = [], []
    for low, high, z0, z1 in parts:
        n, at = 10, len(corners)
        for radius, z in ((low, z0), (high, z1)):
            corners += [(radius * math.cos(i / n * math.tau), radius * math.sin(i / n * math.tau), z) for i in range(n)]
        faces += [(at + i, at + (i + 1) % n, at + n + (i + 1) % n, at + n + i) for i in range(n)]
        faces.append(tuple(range(at + n, at + 2 * n)))
    mesh = bpy.data.meshes.new(name)
    mesh.from_pydata(corners, [], faces)
    mesh.materials.append(material)
    return bpy.data.objects.new(name, mesh)


def trees(cache, switches):
    rng = np.random.default_rng(3)
    n = 5200
    x, y = rng.uniform(-1500, 1500, n), BANK + 9 + 53 * rng.random(n)
    grove = np.sin(x / 71) + .8 * np.sin(x / 29 + 2) + .7 * np.sin(x / 11 + y / 9)
    keep = rng.random(n) < np.clip(.42 + .40 * grove, .05, 1)
    x, y, grove = x[keep], y[keep], grove[keep]
    kind = rng.integers(0, 2, len(x))
    tall = rng.triangular(5, 9, 17, len(x)) * (1 + .22 * grove)
    for i, name in enumerate(("tree_small_02", "island_tree_02")):
        with bpy.data.libraries.load(str(cache / "blend" / name / "model.blend")) as (_, wanted):
            wanted.objects = [f"{name}_LOD1"]
        tree = wanted.objects[0]
        for slot in tree.material_slots:
            pictures = {Path(node.image.filepath).name: Path(bpy.path.abspath(node.image.filepath)) for node in slot.material.node_tree.nodes if node.type == "TEX_IMAGE" and node.image}
            m = Nodes(f"matte {slot.material.name}")
            coords = m.new("ShaderNodeAttribute", attribute_name="UVMap").outputs["Vector"]
            colour = m.image(next(path for key, path in pictures.items() if "_diff_" in key), coords).outputs[0]
            alpha = next((path for key, path in pictures.items() if "_alpha_" in key), None)
            if alpha:
                tint = m.blend(m.new("ShaderNodeObjectInfo").outputs["Random"], (.70, .85, .60), (1.25, 1.15, .75))
                colour = m.new("ShaderNodeHueSaturation", {"Color": m.blend(1.0, colour, tint, "MULTIPLY"), "Saturation": .85, "Value": 1.2}).outputs[0]
            switch = m.new("ShaderNodeValue")
            switches.append(switch.outputs[0])
            colour = m.blend(switch.outputs[0], colour, (0, 0, 0))
            shader = m.new("ShaderNodeBsdfDiffuse", {"Color": colour}).outputs[0]
            if alpha:
                shader = m.new("ShaderNodeMixShader", {0: .35, 1: shader, 2: m.new("ShaderNodeBsdfTranslucent", {"Color": colour}).outputs[0]}).outputs[0]
                solid = m.math("GREATER_THAN", m.image(alpha, coords, colour=False).outputs[0], .35)
                shader = m.new("ShaderNodeMixShader", {0: solid, 1: m.new("ShaderNodeBsdfTransparent").outputs[0], 2: shader}).outputs[0]
            slot.material = m.finish(shader)
        pick = kind == i
        scatter(f"trees {i}", tree, np.stack([x, y, 2.6 - .16 * tall], -1)[pick], tall[pick] / tree.dimensions.z, rng.uniform(0, 6.3, pick.sum()))


def box(name, corner, size, material):
    x, y, z = corner
    w, d, h = size
    mesh = bpy.data.meshes.new(name)
    mesh.from_pydata([(x + i * w, y + j * d, z + k * h) for k in (0, 1) for j in (0, 1) for i in (0, 1)], [],
                     [(0, 2, 3, 1), (4, 5, 7, 6), (0, 1, 5, 4), (2, 6, 7, 3), (0, 4, 6, 2), (1, 3, 7, 5)])
    mesh.shade_flat()
    mesh.materials.append(material)
    thing = bpy.data.objects.new(name, mesh)
    bpy.context.scene.collection.objects.link(thing)
    return thing


def shore(switches):
    def paving(m):
        place = m.new("ShaderNodeNewGeometry").outputs["Position"]
        return m.blend(m.between(.45, .55, m.noise(place, .02)), (.085, .083, .08), (.070, .095, .035))

    def stone(m):
        place = m.new("ShaderNodeVectorMath", {0: m.new("ShaderNodeNewGeometry").outputs["Position"], 1: (.12, .12, .9)}, operation="MULTIPLY").outputs[0]
        return m.blend(m.noise(place, 1.0, 6.0), (.055, .052, .046), (.19, .18, .16))
    box("land", (-9000, BANK, -.6), (18000, 11000, 3.2), matte_material("paving", paving, switches))
    box("wall", (-9000, BANK - 1.5, -.6), (18000, 2.5, 3.9), matte_material("stone", stone, switches))


def lamps(switches):
    """A row of lamps along the promenade, which the live water mirrors at night."""
    x = np.arange(-1200, 1200, 27.0)
    foot = np.stack([x, np.full(len(x), BANK + 3.0), np.full(len(x), 2.6)], -1)
    one = np.ones(len(x))
    scatter("posts", turned("post", [(.10, .07, 0, 5)], matte_material("post", lambda m: (.06, .06, .06), switches)), foot, one, one * 0)
    scatter("lamps", turned("lamp", [(.30, .55, 5, 5.5), (.55, .15, 5.5, 6.1)], matte_material("lamp", lambda m: (.6, .6, .57), switches, 1.0)), foot, one, one * 0)


def build(cache):
    switches = []
    buildings(cache / "city", switches)
    shore(switches)
    trees(cache, switches)
    lamps(switches)
    log("built")
    return (0, 0, EYE), switches


if __name__ == "__main__":
    cache, renders, images, *rest = sys.argv[sys.argv.index("--") + 1:]
    renders, images = Path(renders).expanduser(), Path(images).expanduser()
    width, samples = (int(v) for v in (*rest, *("3600", "64")[len(rest):]))
    if width:       # 0 packs the last render again
        bpy.ops.wm.read_factory_settings(use_empty=True)
        eye, switches = build(Path(cache).expanduser())
        prepare(eye, width)
        glow = bpy.context.view_layer.aovs.add()
        glow.name, glow.type = "glow", "VALUE"
        render(renders, samples, samples * 2, switches)
        log("rendered")
    pack("city", renders, images)
    log("packed")
