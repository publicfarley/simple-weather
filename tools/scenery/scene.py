"""What every Blender scenery scene shares: numbers, camera, rendering and packing.

Blender's axes are x right, y ahead, z up, in metres.
"""
import math
import os
import subprocess
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import bpy
import numpy as np
import OpenImageIO as oiio

# These must match the live shader (Background.metal).
FOV, PITCH = math.radians(60), .30
ASPECT, TOP = 2400 / 1792, .5       # the full view, and how much of it from the bottom a plate covers
SUNS = [(3, -9), (14, -62), (26, -128), (3, 9), (14, 62), (26, 128)]    # elevation, azimuth
NEAR_KM, FAR_KM = .002, 40


# ───────── Numbers ─────────
def smooth(a, b, x):
    t = np.clip((x - a) / (b - a), 0, 1)
    return t * t * (3 - 2 * t)


def _hash(x, y):
    n = x.astype(np.uint32) * np.uint32(374761393) + y.astype(np.uint32) * np.uint32(668265263)
    n = (n ^ (n >> np.uint32(13))) * np.uint32(1274126177)
    return ((n ^ (n >> np.uint32(16))) / 4294967296).astype(np.float32)


def noise(x, y):
    i, j = np.floor(x).astype(np.int64), np.floor(y).astype(np.int64)
    u, v = (x - i).astype(np.float32), (y - j).astype(np.float32)
    u, v = (t * t * t * (t * (t * 6 - 15) + 10) for t in (u, v))
    low = _hash(i, j) * (1 - u) + _hash(i + 1, j) * u
    return low * (1 - v) + (_hash(i, j + 1) * (1 - u) + _hash(i + 1, j + 1) * u) * v


def fbm(x, y, octaves=5):
    total, a = 0, .5
    for _ in range(octaves):
        total = total + a * noise(x, y)
        x, y, a = (x * .8 - y * .6) * 2.03 + 7.1, (x * .6 + y * .8) * 2.03 + 3.3, a / 2
    return total


def read(path):
    buffer = oiio.ImageBuf(str(path))
    pixels = buffer.get_pixels(oiio.FLOAT)
    if pixels is None:
        raise RuntimeError(f"can't read {path}: {buffer.geterror()}")
    return pixels


class Elevation:
    """Metres above sea level, at metres east and south of the centre."""

    def __init__(self, folder):
        import json
        info = json.loads((folder / "info.json").read_text())
        across, self.metres = info["across"], info["metres"]
        self.n = across * 256
        self.data = np.empty((self.n, self.n), np.float32)

        def tile(i):
            x, y = i % across, i // across
            p = np.round(read(folder / f"{x}-{y}.png")[..., :3] * 255)
            self.data[y * 256:y * 256 + 256, x * 256:x * 256 + 256] = p[..., 0] * 256 + p[..., 1] + p[..., 2] / 256 - 32768
        with ThreadPoolExecutor() as pool:
            list(pool.map(tile, range(across * across)))

    def __call__(self, east, south):
        x, y = east / self.metres + self.n / 2, south / self.metres + self.n / 2
        i, j = np.floor(x).astype(np.int32), np.floor(y).astype(np.int32)

        def weights(t):
            t = t.astype(np.float32)
            return ((-t + 2 * t * t - t ** 3) / 2, (2 - 5 * t * t + 3 * t ** 3) / 2, (t + 4 * t * t - 3 * t ** 3) / 2, (t ** 3 - t * t) / 2)
        a, b, total, last = weights(x - i), weights(y - j), 0, self.n - 1
        for v in range(4):
            for u in range(4):
                total = total + a[u] * b[v] * self.data[np.clip(j + v - 1, 0, last), np.clip(i + u - 1, 0, last)]
        return total


# ───────── Objects ─────────
def grid(name, x, y, z, attributes, material):
    """A mesh from 2D arrays of positions, with one number per vertex for each attribute."""
    rows, cols = x.shape
    mesh = bpy.data.meshes.new(name)
    a = (np.arange(rows - 1)[:, None] * cols + np.arange(cols - 1)[None]).ravel()
    faces = np.stack([a, a + 1, a + cols + 1, a + cols], 1).astype(np.int32)
    mesh.vertices.add(rows * cols)
    mesh.vertices.foreach_set("co", np.stack([x, y, z], -1).astype(np.float32).ravel())
    mesh.loops.add(faces.size)
    mesh.loops.foreach_set("vertex_index", faces.ravel())
    mesh.polygons.add(len(faces))
    mesh.polygons.foreach_set("loop_start", np.arange(len(faces), dtype=np.int32) * 4)
    mesh.update(calc_edges=True)
    mesh.shade_smooth()
    for key, values in attributes.items():
        mesh.attributes.new(key, "FLOAT", "POINT").data.foreach_set("value", np.asarray(values, np.float32).ravel())
    mesh.materials.append(material)
    thing = bpy.data.objects.new(name, mesh)
    bpy.context.scene.collection.objects.link(thing)
    return thing


def scatter(name, source, places, scales, turns):
    """Copies of one object, which share its memory."""
    mesh = bpy.data.meshes.new(name)
    mesh.vertices.add(len(places))
    mesh.vertices.foreach_set("co", np.asarray(places, np.float32).ravel())
    for key, values in (("size", scales), ("turn", turns)):
        mesh.attributes.new(key, "FLOAT", "POINT").data.foreach_set("value", np.asarray(values, np.float32))
    thing = bpy.data.objects.new(name, mesh)
    bpy.context.scene.collection.objects.link(thing)
    tree = bpy.data.node_groups.new(name, "GeometryNodeTree")
    for way in ("INPUT", "OUTPUT"):
        tree.interface.new_socket("Geometry", in_out=way, socket_type="NodeSocketGeometry")
    n, link = tree.nodes, tree.links
    start, end, put = n.new("NodeGroupInput"), n.new("NodeGroupOutput"), n.new("GeometryNodeInstanceOnPoints")
    info, turn, size, around = n.new("GeometryNodeObjectInfo"), n.new("GeometryNodeInputNamedAttribute"), n.new("GeometryNodeInputNamedAttribute"), n.new("ShaderNodeCombineXYZ")
    info.inputs["Object"].default_value = source
    turn.inputs["Name"].default_value, size.inputs["Name"].default_value = "turn", "size"
    link.new(start.outputs[0], put.inputs["Points"])
    link.new(info.outputs["Geometry"], put.inputs["Instance"])
    link.new(turn.outputs["Attribute"], around.inputs["Z"])
    link.new(around.outputs[0], put.inputs["Rotation"])
    link.new(size.outputs["Attribute"], put.inputs["Scale"])
    link.new(put.outputs[0], end.inputs[0])
    thing.modifiers.new("scatter", "NODES").node_group = tree
    return thing


class Nodes:
    """Short names for building materials."""

    def __init__(self, name):
        self.material = bpy.data.materials.new(name)
        self.material.use_nodes = True
        self.tree = self.material.node_tree
        self.tree.nodes.clear()

    def new(self, kind, inputs=None, **settings):
        node = self.tree.nodes.new(kind)
        for key, value in settings.items():
            setattr(node, key, value)
        for key, value in (inputs or {}).items():
            self.put(value, node.inputs[key])
        return node

    def put(self, value, socket):
        if isinstance(value, bpy.types.NodeSocket):
            self.tree.links.new(value, socket)
        else:
            if socket.type == "RGBA" and len(value) == 3:
                value = (*value, 1)
            socket.default_value = value

    def math(self, operation, a, b=0.0, c=0.0):
        return self.new("ShaderNodeMath", {0: a, 1: b, 2: c}, operation=operation).outputs[0]

    def between(self, low, high, x):
        return self.new("ShaderNodeMapRange", {"Value": x, "From Min": low, "From Max": high}, interpolation_type="SMOOTHSTEP").outputs["Result"]

    def blend(self, factor, a, b, kind="MIX"):
        node = self.new("ShaderNodeMix", data_type="RGBA", blend_type=kind)
        self.put(factor, node.inputs[0]); self.put(a, node.inputs[6]); self.put(b, node.inputs[7])
        return node.outputs[2]

    def image(self, path, vector, colour=True, box=False):
        picture = bpy.data.images.load(str(path), check_existing=True)
        picture.colorspace_settings.name = "sRGB" if colour else "Non-Color"
        node = self.new("ShaderNodeTexImage", {"Vector": vector}, image=picture)
        if box:
            node.projection, node.projection_blend = "BOX", .35
        return node

    def number(self, name):
        return self.new("ShaderNodeAttribute", attribute_name=name).outputs["Fac"]

    def noise(self, vector, scale, detail=4.0):
        return self.new("ShaderNodeTexNoise", {"Vector": vector, "Scale": scale, "Detail": detail}).outputs[0]

    def finish(self, shader):
        self.new("ShaderNodeOutputMaterial", {"Surface": shader})
        return self.material


# ───────── Rendering ─────────
def prepare(eye, width):
    scene = bpy.context.scene
    camera = bpy.data.objects.new("camera", bpy.data.cameras.new("camera"))
    scene.collection.objects.link(camera)
    camera.location, camera.rotation_euler = eye, (math.pi / 2 + PITCH, 0, 0)
    camera.data.sensor_fit, camera.data.angle = "VERTICAL", FOV
    camera.data.clip_start, camera.data.clip_end = 1, 60000
    scene.camera = camera
    r = scene.render
    r.engine, r.resolution_x, r.resolution_y, r.resolution_percentage = "CYCLES", width, round(width / ASPECT), 100
    r.use_border, r.use_crop_to_border, r.border_max_y, r.film_transparent = True, True, TOP, True
    r.use_persistent_data = True
    r.image_settings.media_type = "MULTI_LAYER_IMAGE"
    r.image_settings.file_format, r.image_settings.color_depth = "OPEN_EXR_MULTILAYER", "32"
    gpu = bpy.context.preferences.addons["cycles"].preferences
    gpu.compute_device_type = "METAL"
    gpu.get_devices()
    for device in gpu.devices:
        device.use = device.type == "METAL"
    c = scene.cycles
    c.device, c.use_adaptive_sampling, c.use_denoising = "GPU", False, False
    c.max_bounces, c.diffuse_bounces, c.transparent_max_bounces = 3, 3, 32
    c.sample_clamp_indirect = 4
    world = scene.world = bpy.data.worlds.new("sky")
    world.use_nodes = True
    world.mist_settings.start, world.mist_settings.depth, world.mist_settings.falloff = 0, FAR_KM * 1000, "LINEAR"
    layer = bpy.context.view_layer
    layer.use_pass_diffuse_color = layer.use_pass_glossy_color = layer.use_pass_normal = layer.use_pass_mist = True


def light_with(which, reflected=False):
    """Lights the scene with one sun, or with "sky". A level, open, white surface gets exactly 1 from the sky or an overhead sun.
    Glass reflects the sky only if `reflected`: the app adds the live sky itself."""
    scene = bpy.context.scene
    for old in [o for o in scene.objects if o.type == "LIGHT"]:
        bpy.data.objects.remove(old)
    tree = scene.world.node_tree
    tree.nodes.clear()
    background, output = tree.nodes.new("ShaderNodeBackground"), tree.nodes.new("ShaderNodeOutputWorld")
    tree.links.new(background.outputs[0], output.inputs[0])
    background.inputs[1].default_value = 0
    if which == "sky":      # white above the horizon
        place, split, above = tree.nodes.new("ShaderNodeTexCoord"), tree.nodes.new("ShaderNodeSeparateXYZ"), tree.nodes.new("ShaderNodeMath")
        above.operation = "GREATER_THAN"
        above.inputs[1].default_value = 0
        tree.links.new(place.outputs["Generated"], split.inputs[0])
        tree.links.new(split.outputs["Z"], above.inputs[0])
        if reflected:
            tree.links.new(above.outputs[0], background.inputs[1])
        else:
            path, hidden = tree.nodes.new("ShaderNodeLightPath"), tree.nodes.new("ShaderNodeMath")
            hidden.operation = "SUBTRACT"
            hidden.use_clamp = True
            tree.links.new(above.outputs[0], hidden.inputs[0])
            tree.links.new(path.outputs["Is Glossy Ray"], hidden.inputs[1])
            tree.links.new(hidden.outputs[0], background.inputs[1])
        return
    from mathutils import Vector
    up, around = map(math.radians, SUNS[which])
    toward = Vector((math.sin(around) * math.cos(up), math.cos(around) * math.cos(up), math.sin(up)))
    data = bpy.data.lights.new("sun", "SUN")
    data.energy, data.angle = math.pi, math.radians(1.1)
    sun = bpy.data.objects.new("sun", data)
    sun.rotation_euler = toward.to_track_quat("Z", "Y").to_euler()
    sun.visible_glossy = False
    scene.collection.objects.link(sun)


def render(folder, samples, sky_samples, mirrors=()):
    """Renders one file per light. `mirrors` are material switches that turn windows into mirrors: with any, one more
    file shows how much open sky each window reflects. Finished files are kept, so a stopped run carries on: empty the folder after changing a scene."""
    scene = bpy.context.scene
    folder.mkdir(parents=True, exist_ok=True)
    for which in ["sky", *(["mirror"] if mirrors else []), *range(len(SUNS))]:
        done, part = folder / f"{which}.exr", folder / f"{which}-part.exr"
        if done.exists():
            continue
        for switch in mirrors:
            switch.default_value = which == "mirror"
        light_with("sky" if which == "mirror" else which, reflected=which == "mirror")
        scene.cycles.samples = samples if isinstance(which, int) else sky_samples
        scene.render.filepath = str(part)
        bpy.ops.render.render(write_still=True)
        part.rename(done)
        print(f"rendered {which}", flush=True)


# ───────── Packing ─────────
def passes(path):
    """Named passes of a multilayer file, as float arrays with the top row first."""
    found = {}
    for part in range(oiio.ImageBuf(str(path)).nsubimages):
        buffer = oiio.ImageBuf(str(path), part, 0)
        pixels = buffer.get_pixels(oiio.FLOAT)
        for i, name in enumerate(buffer.spec().channelnames):
            key, channel = name.split(".")[-2:]
            found.setdefault(key, {})[channel] = pixels[..., i]
    return found


def bleed(cover, layers):
    """Divides by coverage, and spreads values into empty pixels so edges filter and compress cleanly."""
    def shrink(a):
        a = np.pad(a, ((0, a.shape[0] % 2), (0, a.shape[1] % 2), (0, 0)))
        return a[::2, ::2] + a[1::2, ::2] + a[::2, 1::2] + a[1::2, 1::2]
    levels = [(cover[..., None], layers)]
    while max(levels[-1][0].shape[:2]) > 1:
        weight, values = map(shrink, levels[-1])
        k = 1 / np.maximum(weight, 1)
        levels.append((weight * k, values * k))
    filled = levels[-1][1] / np.maximum(levels[-1][0], 1e-6)
    for weight, values in reversed(levels[:-1]):
        h, w = weight.shape[:2]
        filled = values + (1 - weight) * filled.repeat(2, 0).repeat(2, 1)[:h, :w]
    return filled


# Lower is better. Lighting shows errors in surface direction more than in color.
QUALITY = {"colour": 12, "normal": 6}


def pack(name, renders, target):
    """Writes the grey AVIF layers the app reads."""
    sky = passes(renders / "sky.exr")
    cover = np.clip(sky["Combined"]["A"], 0, 1)
    albedo = np.stack([sky["Diffuse Color"][c] for c in "RGB"], -1)
    # Reflected buildings count as part of a window's own color, so that light divided by color stays in range.
    shine = np.stack([sky["Glossy Color"][c] for c in "RGB"], -1).mean(-1, keepdims=True) * .3
    seen = np.stack([sky["Combined"][c] for c in "RGB"], -1)
    albedo = albedo + shine * np.clip(seen / np.maximum(seen.mean(-1, keepdims=True), 1e-5), .5, 1.6)
    n = sky["Normal"]
    normal = np.stack([n["X"], n["Z"], n["Y"]], -1)      # the shader's axes are x right, y up, z ahead
    distance = FAR_KM * (cover - (1 - sky["Mist"]["Z"]))
    lights = []
    for which in ["sky", *range(len(SUNS))]:
        p = passes(renders / f"{which}.exr")
        lit = np.stack([p["Combined"][c] for c in "RGB"], -1).mean(-1)
        own = np.stack([p["Diffuse Color"][c] + p["Glossy Color"][c] * .3 for c in "RGB"], -1).mean(-1)
        lights.append(np.where(own > 1e-5, lit / np.maximum(own, 1e-5), 0) * cover)
    windows = []
    if (renders / "mirror.exr").exists():
        seen = passes(renders / "mirror.exr")["Combined"]
        windows = [np.stack([seen[c] for c in "RGB"], -1).mean(-1), next(iter(sky["glow"].values()))]
    full = bleed(cover, np.concatenate([albedo, normal, distance[..., None], np.stack(lights + windows, -1)], -1).astype(np.float32))
    direction = full[..., 3:6] / np.maximum(np.linalg.norm(full[..., 3:6], axis=-1, keepdims=True), 1e-6)
    out = {"cover": cover, "depth": np.log2(np.maximum(full[..., 6], NEAR_KM) / NEAR_KM) / math.log2(FAR_KM / NEAR_KM),
           "sky": np.sqrt(np.maximum(full[..., 7], 0)) * .9}
    for i, c in enumerate("rgb"):
        out[f"colour-{c}"] = np.sqrt(np.maximum(full[..., i], 0))
        out[f"normal-{c}"] = direction[..., i] * .5 + .5
    for i in range(len(SUNS)):
        out[f"sun{i}"] = np.sqrt(np.maximum(full[..., 8 + i], 0)) * .9
    if windows:
        out["gloss"], out["glow"] = full[..., -2], np.sqrt(np.maximum(full[..., -1], 0))
    target.mkdir(parents=True, exist_ok=True)

    def write(item):
        layer, values = item
        h, w = values.shape
        # Full range throughout, so data layers keep their exact zero and one.
        subprocess.run(["ffmpeg", "-loglevel", "error", "-y", "-f", "rawvideo", "-pix_fmt", "gray16le", "-s", f"{w}x{h}", "-i", "-",
                        "-vf", "scale=in_range=full:out_range=full", "-pix_fmt", "yuv420p10le", "-color_range", "pc", "-colorspace", "bt709",
                        "-color_primaries", "bt709", "-color_trc", "iec61966-2-1", "-c:v", "libsvtav1", "-crf", str(QUALITY.get(layer.split("-")[0], 20)),
                        "-preset", "4", "-svtav1-params", "avif=1", "-frames:v", "1", str(target / f"{name}-{layer}.avif")],
                       input=np.round(np.clip(values, 0, 1) * 65535).astype("<u2").tobytes(), check=True, env={**os.environ, "SVT_LOG": "1"})
    with ThreadPoolExecutor(3) as pool:
        list(pool.map(write, out.items()))
    print(f"{name}: {cover.shape[1]}x{cover.shape[0]}, {sum(f.stat().st_size for f in target.glob(f'{name}-*.avif')) / 1e6:.1f} MB", flush=True)
