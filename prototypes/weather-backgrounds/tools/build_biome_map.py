"""Builds biome-map.js: a world grid (0.1 degree cells) of scenery types.

Usage: python3 -I build_biome_map.py <source folder> <output .js>

The source folder needs:
- ne_10m_geography_regions_polys, ne_10m_coastline, ne_10m_lakes and ne_10m_populated_places_simple
  (.geojson) from Natural Earth, public domain: https://www.naturalearthdata.com
- koppen_geiger_0p1.tif for 1991-2020, from Beck et al. (2023), Scientific Data 10, 724:
  https://doi.org/10.6084/m9.figshare.21789074

Priority, highest first: very large city, desert climate, large city in the mountains, mountains,
coast (sea or great lake), city, then prairie for everything else.
"""
import base64, json, math, struct, sys, zlib

CELL, W, H = 0.1, 3600, 1800
PRAIRIE, COAST, MOUNTAINS, DESERT, CITY = 0, 1, 2, 3, 4
VERY_LARGE, LARGE, CITY_MIN = 5_000_000, 1_500_000, 500_000
ARID_DESERT = (4, 5)     # Koppen-Geiger BWh and BWk

def load(folder, name):
    with open(f"{folder}/{name}.geojson", encoding="utf-8") as f:
        return json.load(f)["features"]

def lzw(data):
    """TIFF-flavoured LZW: most significant bit first, codes widen one early."""
    out, table, width, bits, held, prev = bytearray(), [], 9, 0, 0, None
    for byte in data:
        bits = bits << 8 | byte; held += 8
        if held < width:
            continue
        held -= width; code = bits >> held; bits &= (1 << held) - 1
        if code == 256:
            table, width, prev = [bytes([i]) for i in range(256)] + [b"", b""], 9, None; continue
        if code == 257:
            break
        entry = table[code] if code < len(table) else prev + prev[:1]
        out += entry
        if prev is not None:
            table.append(prev + entry[:1])
        prev = entry
        width = 12 if len(table) >= 2047 else 11 if len(table) >= 1023 else 10 if len(table) >= 511 else 9
    return out

def climate(path):
    """Reads the one TIFF layout this dataset uses: 3600 x 1800, 8-bit, 256-pixel LZW tiles."""
    with open(path, "rb") as f:
        d = f.read()
    e = "<" if d[:2] == b"II" else ">"
    u = lambda fmt, at: struct.unpack_from(e + fmt, d, at)
    start, tags = u("I", 4)[0], {}
    for i in range(u("H", start)[0]):
        tag, kind, count = u("HHI", start + 2 + i * 12); size = {3: "H", 4: "I"}.get(kind)
        if size:
            at = start + 10 + i * 12
            if count * struct.calcsize(size) > 4: at = u("I", at)[0]
            tags[tag] = u(f"{count}{size}", at)
    assert (tags[256][0], tags[257][0], tags[259][0], tags[322][0], tags[323][0]) == (W, H, 5, 256, 256)
    assert tags.get(317, (1,))[0] == 1
    grid, across = bytearray(W * H), math.ceil(W / 256)
    for i, (at, size) in enumerate(zip(tags[324], tags[325])):
        tile, top, left = lzw(d[at:at + size]), i // across * 256, i % across * 256
        assert len(tile) >= 65536
        for y in range(min(256, H - top)):
            n = min(256, W - left); grid[(top + y) * W + left:(top + y) * W + left + n] = tile[y * 256:y * 256 + n]
    return grid

def fill(grid, polygon, value):
    """Even-odd scanline fill through cell centres."""
    lats = [y for ring in polygon for _, y, *_ in ring]
    for row in range(max(0, int((90 - max(lats)) / CELL) - 1), min(H, int((90 - min(lats)) / CELL) + 2)):
        lat, xs = 90 - (row + .5) * CELL, []
        for ring in polygon:
            for (x1, y1, *_), (x2, y2, *_) in zip(ring, ring[1:]):
                if (y1 > lat) != (y2 > lat):
                    xs.append(x1 + (lat - y1) * (x2 - x1) / (y2 - y1))
        xs.sort()
        for a, b in zip(xs[::2], xs[1::2]):
            c1, c2 = max(0, math.ceil((a + 180) / CELL - .5)), min(W, math.floor((b + 180) / CELL - .5) + 1)
            if c2 > c1:
                grid[row * W + c1:row * W + c2] = bytes([value]) * (c2 - c1)

def disc(grid, lon, lat, km, value):
    ry = km / 111.2; rx = ry / max(.1, math.cos(math.radians(lat)))
    for row in range(max(0, int((90 - lat - ry) / CELL)), min(H, int((90 - lat + ry) / CELL) + 1)):
        for col in range(int((lon - rx + 180) / CELL), int((lon + rx + 180) / CELL) + 1):
            dy, dx = 90 - (row + .5) * CELL - lat, (col + .5) * CELL - 180 - lon
            if (dx / rx) ** 2 + (dy / ry) ** 2 <= 1 or (row == int((90 - lat) / CELL) and col == int((lon + 180) / CELL)):
                grid[row * W + col % W] = value

def build(folder):
    grid = bytearray(W * H)
    places = [f["properties"] for f in load(folder, "ne_10m_populated_places_simple")]
    def cities(low, high, km):
        for p in places:
            if low <= p["pop_max"] < high:
                disc(grid, p["longitude"], p["latitude"], km, CITY)
    cities(CITY_MIN, VERY_LARGE, 15)
    lines = []
    for f in load(folder, "ne_10m_coastline"):
        g = f["geometry"]; lines += [g["coordinates"]] if g["type"] == "LineString" else g["coordinates"]
    for f in load(folder, "ne_10m_lakes"):
        if f["properties"]["scalerank"] == 0:
            g = f["geometry"]
            for polygon in ([g["coordinates"]] if g["type"] == "Polygon" else g["coordinates"]): lines.append(polygon[0])
    seen = set()
    for line in lines:
        for (x1, y1, *_), (x2, y2, *_) in zip(line, line[1:]):
            n = max(1, math.ceil(max(abs(x2 - x1), abs(y2 - y1)) / .05))
            for i in range(n):
                x, y = x1 + (x2 - x1) * i / n, y1 + (y2 - y1) * i / n
                key = (round(x * 20), round(y * 20))
                if key not in seen:
                    seen.add(key); disc(grid, x, y, 9, COAST)
    for f in load(folder, "ne_10m_geography_regions_polys"):
        if f["properties"]["FEATURECLA"] == "Range/mtn" and f["geometry"]:
            g = f["geometry"]
            for polygon in ([g["coordinates"]] if g["type"] == "Polygon" else g["coordinates"]):
                fill(grid, polygon, MOUNTAINS)
    # A big city at the foot of a range reads as a city, but not one that is also on the coast.
    for p in places:
        at = int((90 - p["latitude"]) / CELL) * W + int((p["longitude"] + 180) / CELL) % W
        if LARGE <= p["pop_max"] < VERY_LARGE and grid[at] == MOUNTAINS:
            disc(grid, p["longitude"], p["latitude"], 15, CITY)
    for i, zone in enumerate(climate(f"{folder}/koppen_geiger_0p1.tif")):
        if zone in ARID_DESERT:
            grid[i] = DESERT
    cities(VERY_LARGE, 10 ** 12, 25)
    return grid

def png(grid):
    """Greyscale PNG, 4 bits per cell."""
    rows = b"".join(b"\0" + bytes(a << 4 | b for a, b in zip(grid[r * W:(r + 1) * W:2], grid[r * W + 1:(r + 1) * W:2])) for r in range(H))
    chunk = lambda t, d: struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d))
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", W, H, 4, 0, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(rows, 9)) + chunk(b"IEND", b"")

if __name__ == "__main__":
    data = png(build(sys.argv[1]))
    with open(sys.argv[2], "w", encoding="utf-8") as f:
        f.write("// Generated by tools/build_biome_map.py from Natural Earth (public domain). Do not edit.\n")
        f.write(f'window.BIOME_MAP = "data:image/png;base64,{base64.b64encode(data).decode()}";\n')
    print(f"{len(data) / 1024:.0f} KB PNG")
