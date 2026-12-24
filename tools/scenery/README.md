# Scenery tools

Renders weather backgrounds in Blender as layers that the app's land shader relights.
Needs Blender 5.3 and ffmpeg with SVT-AV1. Keep the assets and renders outside the repo; they take about 3 GB.

```bash
blender=/Applications/Blender.app/Contents/MacOS/Blender
python3 tools/scenery/fetch_assets.py ~/weather-assets

# Draft: 900 px wide with 8 samples, about half a minute.
$blender -b --factory-startup -Y --python-exit-code 1 -P tools/scenery/mountains.py -- ~/weather-assets ~/weather-assets/draft ~/weather-assets/draft-images 900 8
$blender -b --python-exit-code 1 -P tools/scenery/preview.py -- ~/weather-assets/draft ~/weather-assets/draft.png

# Final: 3600 px wide with 64 samples, 5 to 7 minutes on an M5.
$blender -b --factory-startup -Y --python-exit-code 1 -P tools/scenery/mountains.py -- ~/weather-assets ~/weather-assets/final SimpleWeather/Scenery/Images
```

The city works the same way: use `city.py` in place of `mountains.py`. Its final render takes about a minute.
`SEED` in that file picks how each building is clad.

- A stopped render carries on from its last finished light. Use an empty render folder after changing a scene.
- On a 16 GB Mac, don't run a final render and the simulator together: memory runs out.
- After changing a plate, update its pixel samples in `SceneryTests.swift` and its pictures in `SimpleWeatherTests/References`.
