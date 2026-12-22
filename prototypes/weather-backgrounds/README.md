# Weather background prototype

A browser prototype for choosing the look of live weather backgrounds. Nothing here ships in the
app: once the look is agreed, the shaders are ported to Metal and this folder can be deleted.

Open `index.html` in a browser. It needs a network connection the first time, to load Three.js
from a CDN.

## Decisions

- **Look:** a procedural sky with raymarched clouds, plus rain on glass for wet conditions. No photo
  backdrops: scenery is rendered from 3D scenes, some of whose surfaces and plants are photo scans.
- **Scenery:** baked in advance as relightable plates. Shader-drawn land looked too crude (boxy
  buildings, dots for scrub).
- **Region:** each place has its own weather, sun height and scenery: coast, mountains, desert,
  city or prairie. The scenery is generic, not a picture of the real place.
- **Cards:** fully clear, with no tint and no blur, and white text with a soft shadow in light and dark
  mode. Automatic contrast correction was tried and removed: it changed the look too much. Small
  text over bright cloud or snow can fall below the 4.5:1 contrast guideline.
- **Engine:** Three.js for the prototype only. The app uses Metal, so it keeps to system frameworks.
- **Prominence:** subtle, with the scenery low and mostly behind the cards. The Calm slider sets how far it recedes.

## How it works

`sceneValues(state)` is a pure function from condition, latitude, date and solar time to a plain
value. The shaders read only that value and the clock.

| Pass | Size | Runs |
|---|---|---|
| Noise: tiling 3D texture | 128³ | Once |
| Sky: atmospheric scattering | 96 × 192 | When the sun or haze changes |
| Clouds: raymarched into a still picture | Full, plus 10% margin | An eighth of the picture per frame |
| Land: relights the scenery plate | Full | Once after a change, then cached |
| Scene: sky, clouds, stars, sea, fog, rain, snow, lightning | Full | Every frame |
| Finish: glass drops, calm, tone mapping | Full | Every frame |

Everything is drawn at Retina scale: at least 2x, up to 3x. A cloud picture takes one to two seconds to
build; finished pictures slide with the wind and cross-fade, which stays sharp and costs little.

Rendering is capped at 30 fps, and Reduce Motion shows a still. Lightning is a soft pulse, at most
once every 7 seconds.

## Scenery plates

Each file in `plates/` holds one scene as compressed layers instead of a finished picture: colour, surface
direction, distance, coverage, sky light, lit windows, glass, and sunlight from three sun heights on
each side. The land shader combines them with the live sky, so one plate serves every hour and every
kind of weather: haze by distance, snow on what faces up, wet ground, glass that mirrors the sky,
windows that light up at dusk. It is a handful of texture reads, drawn only when something changes.

The scenes are in `tools/bake/`. To rebuild them (needs Google Chrome and ffmpeg; the cache takes
about 1 GB, so keep it outside the repo):

```bash
node tools/fetch_assets.mjs ~/weather-assets
node tools/bake.mjs ~/weather-assets city          # or desert, coast, mountains, prairie
node tools/bake.mjs ~/weather-assets city draft=1  # half size and noisy, for trying changes
```

Sources: scanned plants, rocks and ground from Poly Haven (CC0), building facades from ambientCG
(CC0), and elevation for the Tetons, Monument Valley and Point Sur from Terrain Tiles on AWS, whose
US data comes from the USGS. Check that set's attribution wording before shipping.

## URL options

Any state value can go in the hash, for example
`index.html#condition=storm&place=sydney&hour=19&darkMode=0`. Add `still=1` for one converged
frame and `bare=1` to hide the panel.

## Choosing scenery for any place

`pickBiome` looks a coordinate up in a world grid of 0.1 degree cells (about 11 km), stored as a
99 KB image. It works offline and needs only the coordinate `Place` already has. Highest priority first:

1. City, for places of 5 million people or more
2. Desert, by climate
3. City, for places over 1.5 million in the mountains
4. Mountains
5. Coast, for the sea and the great lakes
6. City, for places over 500,000
7. Prairie, for everything else (including forest and farmland)

On 70 places labelled by hand it agreed on 60. Most misses are arguable (Perth is city, not coast);
Queenstown and Lhasa are wrong, because the source data has no mountain range there. The priorities
are constants and order in `tools/build_biome_map.py`, which rebuilds `biome-map.js`.

Sources: Natural Earth (public domain) and Beck et al. (2023), Scientific Data 10, 724. Before
shipping, confirm the second one's licence and credit it in About.

## Porting to the app

- `pickBiome` becomes pure Swift in `WeatherCore`; the app target loads the grid and passes it in.
- `CONDITIONS`, `sunElevation` and `sceneValues` become pure Swift in `WeatherCore`, with tests.
- `WeatherSnapshot` should also copy cloud cover, visibility and daylight from WeatherKit. Cloud
  cover and visibility can then replace the preset `cover` and `fog` values.
- `Condition` merges flurries, snow and blizzard, so snow strength needs the raw condition or
  the precipitation intensity.
- The plates and biome map ship as plain image files in `SimpleWeather/Scenery/Images/`, loaded by
  `SceneryPlate.swift`. After rebuilding any of them, run `node tools/export_app_images.mjs`. The color
  and surface-direction layers are split into grey images there, because iOS enlarges AVIF's half-resolution
  color in 2x2 blocks.
- The GLSL passes become MSL in one Metal view behind the cards. Pause it when the app is inactive,
  and show a still for Reduce Motion and Low Power Mode.
- Measure frame time and battery use on a real iPhone. Desktop frame rates say nothing about either.

## Simplifications

- Trees and grass don't sway; only sky, water, rain and snow move.
- The moon is always full and opposite the sun.
- The camera pans to keep a low sun in view, so sun height is real but compass direction is not.
- The time slider is solar time, not the place's clock time.
