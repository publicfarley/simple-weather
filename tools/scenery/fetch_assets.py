"""Downloads the source assets for the Blender scenery into a cache folder outside the repo.

    python3 tools/scenery/fetch_assets.py ~/weather-assets

Poly Haven assets are CC0. Elevation is from Terrain Tiles on AWS; the area is in the United States,
where the source is USGS 3DEP (public domain).
Buildings are the 3-D Building Model on NYC Open Data, surveyed in 2014.
"""
import io
import json
import math
import shutil
import sys
import urllib.request
import zipfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

MODELS = {"fir_tree_01": "1k", "tree_small_02": "1k", "island_tree_02": "1k"}
TEXTURES = {"rock_face_03": "4k", "aerial_rocks_02": "4k", "forest_floor": "2k", "grass_ground": "2k"}
# name: zoom, latitude, longitude, and tiles across at zoom 12 (Web Mercator), which fixes the area covered.
ELEVATION = {"tetons": (14, 43.76, -110.76, 5)}


BUILDINGS = "https://maps.nyc.gov/download/3dmodel/DA_WISE_GML.zip"


def get(url, part=None):
    request = urllib.request.Request(url, headers={"User-Agent": "asset-fetch/1.0", **({"Range": f"bytes={part[0]}-{part[1]}"} if part else {})})
    with urllib.request.urlopen(request, timeout=120) as response:
        return response.read()


def save(job):
    url, file = job
    if file.exists():
        return
    file.parent.mkdir(parents=True, exist_ok=True)
    part = file.with_name(file.name + ".part")
    part.write_bytes(get(url))
    part.rename(file)


class Remote(io.RawIOBase):
    """A file on a server, read in parts."""

    def __init__(self, url):
        self.url, self.at = url, 0
        request = urllib.request.Request(url, method="HEAD", headers={"User-Agent": "asset-fetch/1.0"})
        with urllib.request.urlopen(request, timeout=60) as response:
            self.size = int(response.headers["Content-Length"])

    def readable(self):
        return True

    seekable = readable

    def tell(self):
        return self.at

    def seek(self, offset, whence=0):
        self.at = (0, self.at, self.size)[whence] + offset
        return self.at

    def readinto(self, buffer):
        if self.at >= self.size:
            return 0
        data = get(self.url, (self.at, min(self.size, self.at + len(buffer)) - 1))
        buffer[:len(data)] = data
        self.at += len(data)
        return len(data)


def save_buildings(cache):
    """Central Manhattan only: 40 MB out of a 900 MB archive."""
    file = cache / "city" / "manhattan.gml"
    if file.exists():
        return
    file.parent.mkdir(parents=True, exist_ok=True)
    part = file.with_name(file.name + ".part")
    with zipfile.ZipFile(io.BufferedReader(Remote(BUILDINGS), 1 << 23)) as archive, \
            archive.open("DA_WISE_GMLs/DA12_3D_Buildings_Merged.gml") as source, part.open("wb") as target:
        shutil.copyfileobj(source, target, 1 << 20)
    part.rename(file)


def inside(folder, name):
    file = (folder / name).resolve()
    if not file.is_relative_to(folder.resolve()):
        raise ValueError(f"unsafe path {name}")
    return file


def jobs(cache):
    for name, size in MODELS.items():
        blend = json.loads(get(f"https://api.polyhaven.com/files/{name}"))["blend"][size]["blend"]
        folder = cache / "blend" / name
        yield blend["url"], folder / "model.blend"
        for path, part in blend.get("include", {}).items():
            yield part["url"], inside(folder, path)
    for name, size in TEXTURES.items():
        maps = json.loads(get(f"https://api.polyhaven.com/files/{name}"))
        for layer, file in (("Diffuse", "color"), ("nor_gl", "normal"), ("Displacement", "height")):
            yield maps[layer][size]["jpg"]["url"], cache / "textures" / f"{name}-{size}" / f"{file}.jpg"
    for name, (zoom, latitude, longitude, across) in ELEVATION.items():
        n, r = 2 ** 12, math.radians(latitude)
        x0 = math.floor((longitude + 180) / 360 * n) - across // 2
        y0 = math.floor((1 - math.asinh(math.tan(r)) / math.pi) / 2 * n) - across // 2
        finer = 2 ** (zoom - 12)
        folder = cache / "elevation" / f"{name}-{zoom}"
        folder.mkdir(parents=True, exist_ok=True)
        metres = 40075016.686 * math.cos(r) / (n * finer) / 256
        (folder / "info.json").write_text(json.dumps({"across": across * finer, "metres": metres}))
        for y in range(across * finer):
            for x in range(across * finer):
                yield (f"https://s3.amazonaws.com/elevation-tiles-prod/terrarium/{zoom}/{x0 * finer + x}/{y0 * finer + y}.png",
                       folder / f"{x}-{y}.png")


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit("usage: fetch_assets.py <cache folder>")
    cache = Path(sys.argv[1]).expanduser()
    work = list(jobs(cache))
    with ThreadPoolExecutor(16) as pool:
        list(pool.map(save, work))
    save_buildings(cache)
    print(f"{len(work) + 1} files ready")
