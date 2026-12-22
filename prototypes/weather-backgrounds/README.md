# Weather background prototype

A browser prototype for choosing the look of live weather backgrounds. Nothing here ships in the
app: once the look is agreed, the shaders are ported to Metal and this folder can be deleted.

Open `index.html` in a browser. It needs a network connection the first time, to load Three.js
from a CDN.

## Decisions

- **Look:** a procedural sky with raymarched clouds, plus rain on glass for wet conditions. No photos.
- **Region:** each place has its own weather, sun height and scenery: coast, mountains, desert,
  city or prairie. The scenery is generic, not a picture of the real place.
- **Cards:** fully clear until text needs help. `keepReadable` measures the picture behind every run
  of text five times a second. If any falls below 4.5:1 (7:1 with Increase Contrast), it picks white
  or dark text for the screen, then blurs the failing card and adds the smallest tint that passes.
  During lightning it checks every frame. Help arrives at once and fades slowly, so drifting cloud
  and lightning don't make cards flicker.
- **Engine:** Three.js for the prototype only. The app uses Metal, so it keeps to system frameworks.
- **Prominence:** subtle, with the scenery low and mostly behind the cards. The Calm slider sets how far it recedes.

## How it works

`sceneValues(state)` is a pure function from condition, latitude, date and solar time to a plain
value. The shaders read only that value and the clock.

| Pass | Size | Runs |
|---|---|---|
| Noise: tiling 3D texture | 128³ | Once |
| Sky: atmospheric scattering | 96 × 192 | When the sun or haze changes |
| Clouds: raymarched, averaged over frames | Half resolution | Every frame |
| Land: terrain, skyline, trees, grass | Full | 16 frames after the light or weather changes, then cached |
| Scene: sky, clouds, stars, sea, fog, rain, snow, lightning | Full | Every frame |
| Finish: glass drops, calm, tone mapping | Full | Every frame |

Rendering is capped at 30 fps, and Reduce Motion shows a still. Lightning is a soft pulse, at most
once every 7 seconds.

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

- `contrast` and `tintNeeded` become pure Swift too. The Metal view supplies the measurements by
  reading back a small copy of each frame, without waiting on the GPU.
- `pickBiome` becomes pure Swift in `WeatherCore`; the app target loads the grid and passes it in.
- `CONDITIONS`, `sunElevation` and `sceneValues` become pure Swift in `WeatherCore`, with tests.
- `WeatherSnapshot` should also copy cloud cover, visibility and daylight from WeatherKit. Cloud
  cover and visibility can then replace the preset `cover` and `fog` values.
- `Condition` merges flurries, snow and blizzard, so snow strength needs the raw condition or
  the precipitation intensity.
- The GLSL passes become MSL in one Metal view behind the cards. Pause it when the app is inactive,
  and show a still for Reduce Motion and Low Power Mode.
- Measure frame time and battery use on a real iPhone. Desktop frame rates say nothing about either.

## Simplifications

- The moon is always full and opposite the sun.
- The camera pans to keep a low sun in view, so sun height is real but compass direction is not.
- The time slider is solar time, not the place's clock time.
