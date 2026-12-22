# Weather background prototype

A browser prototype for choosing the look of live weather backgrounds. Nothing here ships in the
app: once the look is agreed, the shaders are ported to Metal and this folder can be deleted.

Open `index.html` in a browser. It needs a network connection the first time, to load Three.js
from a CDN.

## Decisions

- **Look:** a procedural sky with raymarched clouds, plus rain on glass for wet conditions. No photos.
- **Region:** each place has its own weather and sun height. Per-place scenery (coast, mountains,
  city) comes later; `biome()` in the scene shader and `biome` in the scene values are its slot.
- **Engine:** Three.js for the prototype only. The app uses Metal, so it keeps to system frameworks.
- **Prominence:** subtle, behind the cards. The Calm slider sets how far it recedes.

## How it works

`sceneValues(state)` is a pure function from condition, latitude, date and solar time to a plain
value. The shaders read only that value and the clock.

| Pass | Size | Runs |
|---|---|---|
| Noise: tiling 3D texture | 128³ | Once |
| Sky: atmospheric scattering | 96 × 192 | When the sun or haze changes |
| Clouds: raymarched, averaged over frames | Half resolution | Every frame |
| Scene: sky, clouds, stars, fog, rain, snow, lightning | Full | Every frame |
| Finish: glass drops, calm, tone mapping | Full | Every frame |

Rendering is capped at 30 fps, and Reduce Motion shows a still. Lightning is a soft pulse, at most
once every 7 seconds.

## URL options

Any state value can go in the hash, for example
`index.html#condition=storm&place=sydney&hour=19&darkMode=0`. Add `still=1` for one converged
frame and `bare=1` to hide the panel.

## Porting to the app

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
