// The live weather background, ported from a browser prototype (see docs/decisions.md).
//
// `uv` runs from the bottom left, as in the prototype. Textures store the top row first, so read them
// through `at(uv)`.
#include <metal_stdlib>
using namespace metal;

constant float FOV = 0.5774;        // tan(60° / 2)
constant float PITCH = 0.30;        // looking up about 17°
constant float OVERSCAN = 1.10;     // cloud pictures are wider than the screen so they can slide
constant float CLOUD_BASE = 1.3;    // km
constant float HORIZON = 0.232;     // where that puts the horizon, in uv.y

constexpr sampler smooth(filter::linear, mip_filter::linear, address::clamp_to_edge);
constexpr sampler tiling(filter::linear, address::repeat);

/// Must match `SceneUniforms` in BackgroundRenderer.swift, field for field.
struct Scene {
    float3 sunDirection, moonDirection, lightDirection, lightColor, plateWeights;
    float2 slideFrom, slideTo, drift, size, flashPosition;
    float cloudMix, flash, night, exposure, aspect, plateSide, hasPlate, cover, dark, fog, rain, snow, windSpeed, glass, time, calm, dimming, water;     // water: 0 none, 1 beach, 2 harbor
};

/// Must match `CloudUniforms` in BackgroundRenderer.swift.
struct CloudPass {
    float2 drift, size;
    uint tile, round;
};

struct Fragment {
    float4 position [[position]];
    float2 uv;
};

vertex Fragment fullScreen(uint id [[vertex_id]]) {
    float2 uv = float2((id << 1) & 2, id & 2);
    return { float4(uv * 2 - 1, 0, 1), uv };
}

// MARK: - Shared

static float2 at(float2 uv) { return float2(uv.x, 1 - uv.y); }

static float3 rayDirection(float2 uv, float aspect) {
    float2 p = (uv * 2 - 1) * FOV * float2(aspect, 1);
    float c = cos(PITCH), s = sin(PITCH);
    return normalize(float3(p.x, p.y * c + s, c - p.y * s));
}

static float2 directionToUV(float3 r, float aspect) {
    float c = cos(PITCH), s = sin(PITCH);
    return float2(r.x, r.y * c - r.z * s) / max(r.y * s + r.z * c, .05) / (FOV * float2(aspect, 1)) * .5 + .5;
}

/// Where land meets water, or the horizon without any, in uv.y.
static float shorelineOf(constant Scene &scene) {
    if (scene.water < .5) return HORIZON;
    return scene.water < 1.5 ? HORIZON - .002 : directionToUV(normalize(float3(0, -.0434, 1)), scene.aspect).y;
}

static float hash(float2 p) {
    float3 q = fract(p.xyx * .1031);
    q += dot(q, q.yzx + 33.33);
    return fract((q.x + q.y) * q.z);
}

static float3 hash3(float2 p) {
    float3 q = fract(p.xyx * float3(.1031, .1030, .0973));
    q += dot(q, q.yxz + 33.33);
    return fract((q.xxy + q.yzz) * q.zyx);
}

/// Color of the air near the ground: what distance fades into.
static float3 airColor(float x, constant Scene &scene, texture2d<float> skyMap) {
    float3 horizon = skyMap.sample(smooth, at(float2(x, HORIZON + .02)), level(0)).rgb;
    float3 grey = dot(horizon, float3(.3, .5, .2)) * float3(.93, .98, 1.05);
    float3 air = mix(horizon, grey, smoothstep(.3, .9, scene.cover) * .8);
    return air * mix(1.0, .34, smoothstep(.55, 1.0, scene.cover) * (.45 + .55 * scene.dark));
}

static float hazePerKm(constant Scene &scene) { return .028 + scene.fog * scene.fog * 1.7 + scene.rain * .07 + scene.snow * .13; }

// MARK: - Noise, drawn once

static float3 noiseHash(float3 p) {
    p = fract(p * float3(.1031, .1030, .0973));
    p += dot(p, p.yxz + 33.33);
    return fract((p.xxy + p.yxx) * p.zyx);
}

static float worley(float3 p, float n) {
    p *= n;
    float3 i = floor(p), f = fract(p);
    float nearest = 1;
    for (int x = -1; x <= 1; x++) for (int y = -1; y <= 1; y++) for (int z = -1; z <= 1; z++) {
        float3 o = float3(x, y, z), cell = i + o;
        float3 r = o + noiseHash(cell - n * floor(cell / n) + n * 7) - f;
        nearest = min(nearest, dot(r, r));
    }
    return 1 - sqrt(nearest);
}

static float gradient(float3 i, float3 f, float3 o, float n) {
    float3 cell = i + o;
    return dot(noiseHash(cell - n * floor(cell / n) + n * 3) * 2 - 1, f - o);
}

static float perlin(float3 p, float n) {
    p *= n;
    float3 i = floor(p), f = fract(p), u = f * f * f * (f * (f * 6 - 15) + 10);
    float2 e = float2(0, 1);
    return mix(mix(mix(gradient(i, f, e.xxx, n), gradient(i, f, e.yxx, n), u.x),
                   mix(gradient(i, f, e.xyx, n), gradient(i, f, e.yyx, n), u.x), u.y),
               mix(mix(gradient(i, f, e.xxy, n), gradient(i, f, e.yxy, n), u.x),
                   mix(gradient(i, f, e.xyy, n), gradient(i, f, e.yyy, n), u.x), u.y), u.z);
}

static float fbm(float3 p, float n) {
    return (perlin(p, n) + .5 * perlin(p, n * 2) + .25 * perlin(p, n * 4) + .125 * perlin(p, n * 8)) * .75 + .5;
}

/// Tiling 3D noise. r: billowy base, g: fine detail, b: smooth and low frequency.
kernel void makeNoise(texture3d<float, access::write> noise [[texture(0)]], uint3 id [[thread_position_in_grid]]) {
    float3 p = (float3(id) + .5) / float(noise.get_width());
    float cells = worley(p, 4) * .6 + worley(p, 8) * .28 + worley(p, 16) * .12;
    float detail = worley(p, 6) * .55 + worley(p, 12) * .3 + worley(p, 24) * .15;
    noise.write(float4(saturate(mix(fbm(p, 4), cells, .55)), detail, saturate(fbm(p, 2)), 1), id);
}

// MARK: - Sky

constant float EARTH = 6360, AIR_TOP = 6430;    // km
constant float3 RAYLEIGH = float3(5.8e-3, 13.5e-3, 33.1e-3), OZONE = float3(.65e-3, 1.88e-3, .085e-3);

static float distanceToSphere(float3 origin, float3 ray, float radius) {
    float b = dot(origin, ray), h = b * b - dot(origin, origin) + radius * radius;
    return h < 0 ? -1 : -b + sqrt(h);
}

static bool hitsGround(float3 origin, float3 ray) {
    float b = dot(origin, ray), c = dot(origin, origin) - EARTH * EARTH;
    return b < 0 && b * b - c > 0;
}

/// Air, dust and ozone at a point.
static float3 airDensity(float3 p) {
    float height = max(length(p) - EARTH, 0.0);
    return float3(exp(-height / 8), exp(-height / 1.2), max(0.0, 1 - abs(height - 25) / 15));
}

/// Single-scattering atmosphere. Very smooth, so it is drawn tiny.
fragment float4 drawSky(Fragment in [[stage_in]], constant Scene &scene [[buffer(0)]]) {
    float3 sun = scene.sunDirection, d = rayDirection(in.uv, scene.aspect);
    d.y = max(d.y, .004);
    d = normalize(d);
    float dust = 4e-3 * (1 + 2 * scene.fog);
    float3 origin = float3(0, EARTH + .3, 0);
    float reach = distanceToSphere(origin, d, AIR_TOP), mu = dot(d, sun), g = .78;
    float airPhase = 3 / (16 * M_PI_F) * (1 + mu * mu);
    float dustPhase = 3 / (8 * M_PI_F) * ((1 - g * g) * (1 + mu * mu)) / ((2 + g * g) * pow(1 + g * g - 2 * g * mu, 1.5));
    float3 crossed = 0, fromAir = 0, fromDust = 0, ambient = 0;
    float previous = 0;
    for (int i = 0; i < 24; i++) {
        float t = reach * pow((float(i) + 1) / 24, 2.0), dt = t - previous;
        float3 p = origin + d * (previous + dt * .5);
        previous = t;
        float3 density = airDensity(p) * dt;
        crossed += density;
        float3 toSun = 0;
        float lit = hitsGround(p, sun) ? 0 : 1, stride = distanceToSphere(p, sun, AIR_TOP) / 8;
        for (int j = 0; j < 8; j++) toSun += airDensity(p + sun * stride * (float(j) + .5)) * stride;
        float3 viewDepth = RAYLEIGH * crossed.x + dust * 1.1 * crossed.y + OZONE * crossed.z;
        float3 sunDepth = RAYLEIGH * toSun.x + dust * 1.1 * toSun.y + OZONE * toSun.z;
        float3 kept = exp(-(viewDepth + sunDepth)) * lit;
        fromAir += kept * density.x;
        fromDust += kept * density.y;
        // Cheap stand-in for multiple scattering; keeps twilight and the horizon from going black.
        ambient += exp(-viewDepth * .6 - sunDepth * .35) * mix(.25, 1.0, lit) * density.x * smoothstep(-.2, .12, sun.y);
    }
    float3 color = 20 * (fromAir * RAYLEIGH * airPhase + fromDust * dust * dustPhase + ambient * RAYLEIGH * .045);
    float nearHorizon = exp(-max(d.y, 0.0) * 5), up = saturate(d.y);
    // Single scattering leaves a green cast at the horizon by day; real skies whiten there.
    color = mix(color, dot(color, float3(.25, .5, .25)) * float3(.90, 1, 1.14), smoothstep(.10, .45, sun.y) * nearHorizon * .9);
    // Dust reddens a low sun's horizon.
    color *= mix(float3(1), float3(1, .60, .30), (1 - smoothstep(.02, .17, sun.y)) * smoothstep(-.06, .01, sun.y) * nearHorizon);
    // Airglow and distant towns.
    color += scene.night * mix(float3(.0085, .0115, .020), float3(.0022, .0038, .0095), pow(up, .5));
    // Blue hour: light scattered many times over, which single scattering misses entirely.
    float blue = smoothstep(-.26, -.03, sun.y) * (1 - smoothstep(-.05, .07, sun.y));
    color = mix(color, float3(dot(color, float3(.33))), blue * .55);
    color += blue * mix(float3(.060, .042, .050), float3(.012, .022, .056), pow(up, .4)) * mix(1.0, 3.0, smoothstep(-.12, .0, sun.y));
    return float4(color, 1);
}

// MARK: - Clouds

static float cloudThickness(constant Scene &scene) { return mix(1.1, 2.3, max(scene.dark, scene.cover * .4)); }

/// How much cloud is at a point, 0...1. `fine` adds the billows, and returns in `crease` how deep between them the point is.
static float cloudDensity(float3 p, bool fine, float2 drift, constant Scene &scene, texture3d<float> noise, thread float &crease) {
    float h = (p.y - CLOUD_BASE) / cloudThickness(scene);
    crease = 0;
    if (h < 0 || h > 1) return 0;
    float3 q = p + float3(drift.x, 0, drift.y);
    float region = noise.sample(tiling, float3(q.xz * .055, .37)).b;
    float2 base = noise.sample(tiling, q * float3(.26, .34, .26)).rb;
    float n = smoothstep(.22, .74, base.x) * .68 + smoothstep(.25, .75, region) * .32;
    // Broken cloud has rounded tops; a full deck is flat and fills the layer.
    float deck = smoothstep(.6, .95, scene.cover);
    float top = mix(1 - smoothstep(.25, 1.0, h), 1 - smoothstep(.7, 1.0, h), deck);
    float shape = smoothstep(0.0, mix(.16, .04, deck), h) * top;
    float cut = mix(.86, .02, pow(scene.cover, .8));
    float d = saturate((n * mix(shape, 1.0, deck * .3) - cut) / mix(.30, .42, deck)) * shape;
    if (fine && d > 0) {
        // Bending the fine noise with the coarse keeps billows from looking stamped.
        float3 bent = q + (base.y - .5) * float3(.35, .20, -.35);
        float large = noise.sample(tiling, bent * float3(.38, .46, .38) + float3(0, drift.x * .05, 0)).g;
        float small = noise.sample(tiling, bent * 1.15).g, tiny = noise.sample(tiling, bent * 4.3).g;
        float billow = large * .56 + small * .29 + tiny * .15;
        billow = mix(1 - billow, billow, saturate(.35 + h * 5));     // wispy base, billowy top
        crease = 1 - smoothstep(.34, .66, large * .7 + small * .3);
        // Thin edges fray into wisps; the thick middle keeps its round shapes.
        // Under a mostly clear sky, lone clouds are thin and soft.
        float fair = smoothstep(.12, .44, scene.cover);
        float carve = (1 - billow) * mix(mix(1.45, 1.05, fair), .6, deck) + (.62 - tiny) * mix(.75, .2, deck) * (1 - d);
        d = saturate((d - carve * (1 - d * .55)) * mix(mix(1.0, 2.6, fair), 1.5, deck));
    }
    return d;
}

static float cloudDensity(float3 p, bool fine, float2 drift, constant Scene &scene, texture3d<float> noise) {
    float crease;
    return cloudDensity(p, fine, drift, scene, noise, crease);
}

static float phase(float mu, float g) { return (1 - g * g) / (4 * M_PI_F * pow(1 + g * g - 2 * g * mu, 1.5)); }

/// Light in rgb, and how much sky shows through in alpha.
static float4 marchClouds(float2 uv, float2 pixel, constant Scene &scene, constant CloudPass &pass,
                          texture3d<float> noise, texture2d<float> skyMap) {
    constexpr int steps = 56;
    float3 d = rayDirection((uv - .5) * OVERSCAN + .5, scene.aspect);
    if (d.y <= .012 || scene.cover <= .01) return float4(0, 0, 0, 1);

    float thickness = cloudThickness(scene), start = CLOUD_BASE / d.y, dt = min(thickness / d.y, 14.0) / float(steps);
    float jitter = fract(52.9829189 * fract(dot(pixel, float2(.06711056, .00583715))) + float(pass.round) * .61803399);
    float mu = dot(d, scene.lightDirection), sigma = mix(13.0, 24.0, scene.dark);
    float3 zenith = skyMap.sample(smooth, at(float2(.5, .97)), level(0)).rgb;
    float3 horizon = skyMap.sample(smooth, at(float2(.5, HORIZON + .07)), level(0)).rgb;
    float3 skyLight = mix(horizon, zenith, .45) * 1.25;
    // Diffuse daylight that a thick deck still passes down to its base.
    float3 deckLight = scene.lightColor * max(scene.lightDirection.y, .03) * .055 * mix(1.0, .30, scene.dark);
    deckLight = mix(float3(dot(deckLight, float3(.3, .5, .2))), deckLight, .55);
    // The deck's thickness varies, so its underside is mottled rather than flat grey.
    float3 q = d * (start + dt * 4) + float3(pass.drift.x, 0, pass.drift.y);
    float mottle = noise.sample(tiling, float3(q.x * .24, .61, q.z * .17)).r * .65
        + noise.sample(tiling, float3(q.x * .71, .13, q.z * .5)).b * .35;
    deckLight *= mix(.35, 1.9, 1 - smoothstep(.30, .68, mottle));

    float through = 1, distance = 0, weight = 0;
    float3 light = 0;
    for (int i = 0; i < steps; i++) {
        float t = start + (float(i) + jitter) * dt;
        float3 p = d * t;
        float crease, density = cloudDensity(p, true, pass.drift, scene, noise, crease);
        if (density <= .003) continue;
        float shade = 0, stride = .09;
        for (int j = 0; j < 5; j++) {
            float reach = float(j) * float(j) * .55 + .5;
            shade += cloudDensity(p + scene.lightDirection * stride * reach, j < 2, pass.drift, scene, noise) * stride * (float(j) + .6);
        }
        shade *= sigma;
        float direct = 0, a = 1, b = 1, g = 1;
        for (int k = 0; k < 4; k++) {           // octaves approximate multiple scattering
            direct += b * mix(phase(mu, .72 * g), phase(mu, -.22 * g), .38) * exp(-shade * a) * (k == 0 ? 1.35 : 1);
            a *= .38;
            b *= .58;
            g *= .5;
        }
        float h = saturate((p.y - CLOUD_BASE) / thickness);
        float3 ambient = skyLight * mix(mix(.52, .30, scene.dark), 1.0, h) * mix(1.0, .42, scene.dark * (1 - h))
            + deckLight * mix(1.35, .55, density);
        // Less sky reaches the creases between billows.
        ambient *= mix(1.22, .50, crease * (1 - .5 * smoothstep(.6, .95, scene.cover)));
        float kept = exp(-sigma * density * dt), added = through * (1 - kept);
        light += added * (scene.lightColor * direct * .95 + ambient);
        distance += added * t;
        weight += added;
        through *= kept;
        if (through < .01) {
            through = 0;
            break;
        }
    }
    if (weight <= 0) return float4(0, 0, 0, 1);
    // Aerial perspective: distant cloud dissolves into the sky behind it.
    float keep = exp(-pow(distance / weight / 21, 1.6));
    return float4(light * keep, mix(1.0, through, keep));
}

/// Covers every eighth 16-pixel tile of a cloud picture: those where (x + 3y) % 8 is the pass's tile.
vertex float4 cloudTiles(uint corner [[vertex_id]], uint id [[instance_id]], constant CloudPass &pass [[buffer(0)]]) {
    uint groups = (uint(pass.size.x) + 127) / 128, row = id / groups;
    float2 tile = float2(id % groups * 8 + (pass.tile + 5 * row) % 8, row);
    float2 place = (tile + float2(corner & 1, corner >> 1)) * 16 / pass.size;
    return float4(place.x * 2 - 1, 1 - place.y * 2, 0, 1);
}

/// Refines a still cloud picture. Blending averages each round with the ones before.
fragment float4 drawClouds(float4 position [[position]], constant Scene &scene [[buffer(0)]], constant CloudPass &pass [[buffer(1)]],
                           texture3d<float> noise [[texture(0)]], texture2d<float> skyMap [[texture(1)]]) {
    return marchClouds(at(position.xy / pass.size), position.xy, scene, pass, noise, skyMap);
}

// MARK: - Land

/// Relights the scenery plate for the current sun, sky and weather. Premultiplied.
fragment float4 drawLand(Fragment in [[stage_in]], constant Scene &scene [[buffer(0)]], texture2d<float> skyMap [[texture(0)]],
                         texture2d<float> colorMap [[texture(1)]], texture2d<float> normalMap [[texture(2)]],
                         texture2d<float> depthMap [[texture(3)]], texture2d<float> leftMap [[texture(4)]],
                         texture2d<float> rightMap [[texture(5)]]) {
    constexpr float plateAspect = 2400.0 / 1792.0, plateTop = .5;
    // A screen wider than the plate enlarges it to fill the width. It grows from the shoreline, so it stays on the water.
    float across = scene.aspect / plateAspect, zoom = max(across, 1.0), shoreline = shorelineOf(scene);
    float2 place = float2((in.uv.x - .5) * across / zoom + .5, (shoreline + (in.uv.y - shoreline) / zoom) / plateTop);
    // Sample before any early exit: leaving first breaks texture filtering along the plate's top edge.
    float4 base = colorMap.sample(smooth, at(place)), shape = normalMap.sample(smooth, at(place));
    float4 more = depthMap.sample(smooth, at(place));
    float3 keys = mix(leftMap.sample(smooth, at(place)).rgb, rightMap.sample(smooth, at(place)).rgb, scene.plateSide) / .9;
    float cover = saturate((base.a - .03) / .94);       // drops compression noise in the empty sky
    if (scene.hasPlate < .5 || place.y > .998 || cover <= 0) return 0;

    float3 d = rayDirection(in.uv, scene.aspect), n = normalize(shape.xyz * 2 - 1 + 1e-4), albedo = base.rgb * base.rgb;
    float sun = dot(keys * keys, scene.plateWeights), gloss = more.g, km = .002 * exp2(more.r * log2(40 / .002));
    float sky = more.b / .9;
    sky *= sky;

    // Snow settles on what faces up and is open to the sky, and dusts leaves and ledges.
    float settled = saturate(scene.snow * 2.4) * smoothstep(.30, .72, n.y + (hash(floor(in.uv * 900)) - .5) * .12) * smoothstep(.12, .45, sky);
    settled = max(settled, saturate(scene.snow * 2) * .85 * smoothstep(-.35, .55, n.y) * smoothstep(.0, .22, sky)
                  * (.6 + .8 * hash(floor(in.uv * float2(420, 700)))));
    albedo = mix(albedo, float3(.80, .84, .90), settled);
    gloss *= 1 - settled;
    // Rain darkens the ground and makes it shine.
    float wet = scene.rain * (1 - settled);
    albedo *= mix(1.0, .62, wet * smoothstep(-.2, .5, n.y));
    gloss = max(gloss, wet * .30 * smoothstep(.55, .95, n.y));

    float open = 1 - .97 * smoothstep(.45, .92, scene.cover);
    float3 dome = mix(skyMap.sample(smooth, at(float2(.5, .85)), level(0)).rgb, airColor(.5, scene, skyMap),
                      mix(.45, 1.0, smoothstep(.4, .9, scene.cover)));
    dome *= mix(1.0, 1.9, smoothstep(.5, .95, scene.cover));    // under full cloud the whole sky is the lamp
    dome *= 1 + 1.2 * scene.night;
    float3 beam = scene.lightColor / M_PI_F * open * (1 + 2.5 * scene.night);
    float3 bounce = (beam * max(scene.sunDirection.y, .08) * .8 + dome) * float3(.24, .21, .17) * (.5 - .5 * n.y)
        * smoothstep(.0, .5, sky + .15);
    float3 color = albedo * (beam * sun + dome * sky + bounce);

    if (gloss > .02) {      // glass and wet ground mirror the live sky
        float3 r = reflect(d, n);
        float up = smoothstep(-.12, .06, r.y);
        r.y = abs(r.y) + .02;
        r.z = abs(r.z) + .25;
        float2 to = clamp(directionToUV(normalize(r), scene.aspect), .02, .98);
        float3 above = mix(skyMap.sample(smooth, at(to), level(0)).rgb, airColor(to.x, scene, skyMap),
                           .25 + .65 * smoothstep(.4, .9, scene.cover));
        float3 seen = mix(airColor(.5, scene, skyMap) * .30, above, up);
        float facing = mix(.10, .42, smoothstep(.35, .85, gloss));       // coated glass reflects more than water
        float fresnel = facing + (1 - facing) * pow(1 - saturate(dot(-d, n)), 4.0);
        color = mix(color, seen, fresnel * gloss * smoothstep(.0, .35, sky + .1));
        color += beam * gloss * sun * .05;
    }
    // Windows light up at dusk and in gloom.
    float dusk = max(1 - smoothstep(-.06, .12, scene.sunDirection.y), .30 * smoothstep(.6, 1.0, scene.dark) + .15 * scene.fog);
    float3 lamp = mix(float3(1, .66, .34), float3(.92, .95, 1), step(.72, hash(floor(place * float2(240, 90)))));
    color += shape.w * shape.w * dusk * lamp * .55 / max(scene.exposure, .3) * 1.6;

    float3 air = airColor(in.uv.x, scene, skyMap) * mix(1.0, .66, smoothstep(.0, .16, d.y) * smoothstep(.5, .9, scene.cover));
    return float4(mix(air, color, exp(-km * hazePerKm(scene))), 1) * cover;
}

// MARK: - Scene

/// Where to look in a finished cloud picture, as the wind has moved it since it was drawn.
static float2 slid(float2 uv, float3 d, float2 slide, float aspect) {
    return d.y > .02 ? directionToUV(d * (CLOUD_BASE * 1.2 / d.y) + float3(slide.x, 0, slide.y), aspect) : uv;
}

static float4 cloudSample(texture2d<float> picture, float2 uv) {
    return picture.sample(smooth, at(clamp((uv - .5) / OVERSCAN + .5, .001, .999)), level(0));
}

/// The two cloud pictures on show, cross-faded.
static float4 cloudsAt(float2 uv, float3 d, constant Scene &scene, texture2d<float> from, texture2d<float> to) {
    return mix(cloudSample(from, slid(uv, d, scene.slideFrom, scene.aspect)), cloudSample(to, slid(uv, d, scene.slideTo, scene.aspect)), scene.cloudMix);
}

/// The sea below the horizon. It moves, so it is drawn every frame rather than kept with the land.
/// `pixel` only seeds noise.
static float3 sea(float2 uv, float3 d, float3 air, float2 pixel, constant Scene &scene, texture2d<float> skyMap,
                  texture2d<float> cloudsFrom, texture2d<float> cloudsTo, texture2d<float> landMap, texture3d<float> noise) {
    bool isBeach = scene.water < 1.5;
    float eye = isBeach ? .012 : .046, scale = isBeach ? 1 : .45;       // eye height in km
    float t = eye / max(-d.y, .0004), far = 1 / (1 + t * 1.4), foot = t * t / eye * .0006 * scale;
    float2 p = d.xz * t * scale, slope = 0;
    float chop = .5 + scene.windSpeed * .07, rough = .015;
    for (int k = 0; k < 5; k++) {
        constexpr float e = .016;
        float f = 6 * exp2(float(k) * 1.25), a = (fract(float(k) * .618) - .5) * .7, w = (.22 + .05 * float(k)) * chop;
        float seen = 1 / (1 + pow(foot * f * 14, 2.0));
        rough += w * .10 * (1 - seen);      // waves too small to draw blur the reflection instead
        if (seen < .02) continue;
        float2 along = float2x2(cos(a), sin(a), -sin(a), cos(a)) * p;
        float3 q = float3(along * float2(.36, 1) * f + scene.time * float2(.004, -.011) * sqrt(f), scene.time * .012 * sqrt(f) + float(k) * .3);
        slope += w * seen * float2(noise.sample(tiling, q + float3(e, 0, 0)).b - noise.sample(tiling, q - float3(e, 0, 0)).b,
                                   noise.sample(tiling, q + float3(0, e, 0)).b - noise.sample(tiling, q - float3(0, e, 0)).b) / e * .05;
    }
    slope *= mix(.40, 1.0, far);

    float3 n = normalize(float3(-slope.x, 1, -slope.y)), glint = 0, reflected = 0;
    float shoreline = shorelineOf(scene);
    for (int j = 0; j < 5; j++) {
        float o = (float(j) - 2 + .5 * (hash(pixel + float(j)) - .5)) * .5;
        float3 m = normalize(n + float3(o * .3, 0, o) * rough), r = reflect(d, m);
        r.y = sqrt(r.y * r.y + .0012) + .05 * chop * (1 - far);
        r = normalize(r);
        if (j == 2) glint = r;
        float2 to = clamp(directionToUV(r, scene.aspect), .01, .99);
        float4 clouds = cloudsAt(to, rayDirection(to, scene.aspect), scene, cloudsFrom, cloudsTo);
        float3 above = mix(skyMap.sample(smooth, at(to), level(0)).rgb * clouds.a + clouds.rgb, air, scene.fog * .7);
        // Land and skyline mirrored in the water, smeared vertically by the waves.
        float2 shoreAt = clamp(float2(uv.x + m.x * .10, 2 * shoreline - uv.y - m.z * .35), .003, .997);
        float4 shore = landMap.sample(smooth, at(shoreAt), level(0));
        reflected += (above * (1 - shore.a * .9) + shore.rgb * .9) / 5;
    }
    float fresnel = .02 + .75 * pow(1 - max(dot(-d, n), 0.0), 4.0);
    float3 color = mix(float3(.012, .050, .062) * (dot(air, float3(.33)) * 1.6 + .001), reflected, fresnel);

    float3 light = scene.night > .5 ? scene.moonDirection : scene.sunDirection;
    float open = 1 - smoothstep(.4, .85, scene.cover), glitter = max(dot(glint, light), 0.0);
    color += scene.lightColor * open * (pow(glitter, 420.0) * 1.6 + pow(glitter, 60.0) * .05) * fresnel;
    float crest = noise.sample(tiling, float3(p * float2(9, 26) + scene.time * float2(.01, -.035), scene.time * .02)).r;
    color = mix(color, air * 1.1, smoothstep(.74 - scene.windSpeed * .012, .84 - scene.windSpeed * .012, crest)
                * smoothstep(5.0, 13.0, scene.windSpeed) * .7 * far);

    if (isBeach) {      // sand at the viewer's feet, with a slow wash of foam
        float edge = .060 + .0035 * sin(scene.time * .45)
            + .010 * (noise.sample(tiling, float3(p.x * 9, .3, scene.time * .01)).b - .5) - p.y;
        float lace = noise.sample(tiling, float3(p * 34, scene.time * .03)).r;
        float3 sand = float3(.30, .25, .19) * (.85 + .3 * hash(floor(p * 9000))) * mix(.45, 1.0, smoothstep(.0, .008, edge))
            * mix(1.0, .6, scene.rain);
        sand = mix(sand, float3(.75, .79, .85), saturate(scene.snow * 2) * smoothstep(.003, .010, edge));
        float3 beam = scene.lightColor * open * max(light.y, 0.0);
        color = mix(color, sand * (air + beam / M_PI_F), smoothstep(-.0005, .0015, edge));
        color = mix(color, air * 1.15 + beam * .12, (1 - smoothstep(0.0, .006, abs(edge + .002))) * smoothstep(.42, .62, lace) * .85);
    }
    return mix(air, color, exp(-t * hazePerKm(scene)));
}

/// One layer of falling rain.
static float streaks(float2 uv, float scale, float speed, float amount, float seed, constant Scene &scene) {
    float slant = -scene.windSpeed * .022;
    float2 p = float2(uv.x * scene.aspect + uv.y * slant, uv.y) * float2(scale, scale * .055);
    float column = floor(p.x), r = hash(float2(column, seed));
    p.y += scene.time * speed * (.8 + .4 * r) + r * 31;
    float3 h = hash3(float2(column, floor(p.y) + seed * 17));
    if (h.x > amount) return 0;
    float2 f = fract(p);
    float length = mix(.25, .6, h.y), x = abs(f.x - mix(.25, .75, h.z));
    float y = smoothstep(0.0, length * .7, f.y) * (1 - smoothstep(length * .75, length, f.y));
    return (1 - smoothstep(0.0, .13, x)) * y * mix(.4, 1.0, h.y);
}

/// One layer of falling snow.
static float flakes(float2 uv, float scale, float speed, float drift, float amount, float softness, float seed, constant Scene &scene) {
    float2 p = float2(uv.x * scene.aspect, uv.y) * scale + float2(-drift, speed) * scene.time;
    p.x += sin(uv.y * 5 + scene.time * .5 + seed) * .25;
    // Flakes reach less than half a cell past their own, so only the four nearest cells matter.
    float2 cell = floor(p - .5);
    float sum = 0;
    for (int x = 0; x <= 1; x++) for (int y = 0; y <= 1; y++) {
        float2 c = cell + float2(x, y);
        float3 h = hash3(c + seed * 57);
        if (h.z > amount) continue;
        float2 sway = float2(sin(scene.time * (.6 + h.x) + h.y * 6.3), cos(scene.time * (.5 + h.y)));
        float2 q = c + .2 + .6 * h.xy + .16 * sway - p;
        q.x += q.y * drift / max(speed, .1) * .25;      // stretched along its path
        float r = mix(.05, .13, hash(c + seed));
        sum += (1 - smoothstep(r * (1 - softness * .9), r * (1 + softness), length(q))) * mix(.45, 1.0, h.x);
    }
    return sum;
}

/// Sky, clouds, stars, moon, sun, lightning, fog, sea, land, rain and snow. Linear HDR.
fragment float4 drawScene(Fragment in [[stage_in]], constant Scene &scene [[buffer(0)]], texture2d<float> skyMap [[texture(0)]],
                          texture2d<float> cloudsFrom [[texture(1)]], texture2d<float> cloudsTo [[texture(2)]],
                          texture2d<float> landMap [[texture(3)]], texture3d<float> noise [[texture(4)]]) {
    float2 uv = in.uv;
    float3 d = rayDirection(uv, scene.aspect), sky = skyMap.sample(smooth, at(uv), level(0)).rgb;
    float4 clouds = cloudsAt(uv, d, scene, cloudsFrom, cloudsTo);
    float broken = 1 - smoothstep(.6, .95, scene.cover);

    if (scene.night > .01) {
        // Stars, in direction space so they hold still.
        float2 p = d.xy / (1 + d.z) * 190;
        float3 h = hash3(floor(p));
        float star = step(.965, h.x) * (1 - smoothstep(.0, .16, length(fract(p) - .3 - .4 * h.yz))) * pow(h.y, 3.0);
        sky += star * scene.night * .30 * smoothstep(.02, .45, d.y) * (.85 + .15 * sin(scene.time * (1 + 3 * h.z) + h.x * 90))
            * mix(float3(1, .85, .7), float3(.75, .87, 1), h.z);
        float angle = acos(clamp(dot(d, scene.moonDirection), -1.0, 1.0));
        float mare = noise.sample(tiling, float3((d.xy - scene.moonDirection.xy) * 9 + .3, .2)).b;
        float disc = (1 - smoothstep(.0195, .0215, angle)) * mix(.16, .42, smoothstep(.3, .7, mare));
        sky += scene.night * float3(.85, .92, 1) * pow(clouds.a, 1.5) * broken * (disc + .010 * exp(-angle * 11));
    }
    float angle = acos(clamp(dot(d, scene.sunDirection), -1.0, 1.0));
    sky += scene.lightColor * (1 - scene.night) * smoothstep(-.03, .01, scene.sunDirection.y) * pow(clouds.a, 5.0) * broken
        * ((1 - smoothstep(.0095, .0125, angle)) * 3 + .10 * exp(-angle * 26));
    float3 color = sky * clouds.a + clouds.rgb;

    // Lightning lights the cloud from inside; its structure comes from the cloud itself.
    float2 away = (uv - scene.flashPosition) * float2(scene.aspect, .8);
    color += scene.flash * float3(.62, .72, 1) * (1 - clouds.a) * (exp(-dot(away, away) * 9) + .10)
        * (.25 + 2.2 * dot(clouds.rgb, float3(.33)) * scene.exposure) / scene.exposure;

    // Scattered light between here and the clouds.
    float3 air = airColor(uv.x, scene, skyMap);
    float wisps = noise.sample(tiling, float3(uv.x * scene.aspect * .32 + scene.drift.x * .22, uv.y * .5, scene.time * .006)).b;
    float amount = scene.fog * mix(1.0, .55 + .9 * wisps, scene.fog);
    color = mix(color, air, saturate(1 - exp(-amount * amount * 1.5 / (max(d.y, 0.0) + .10) - amount * .18)));

    float4 land = landMap.sample(smooth, at(uv), level(0));
    if (scene.water > 0 && d.y < 0 && land.a < .999) {
        color = sea(uv, d, air, in.position.xy, scene, skyMap, cloudsFrom, cloudsTo, landMap, noise);
    }
    color = color * (1 - land.a) + land.rgb * (1 + scene.flash * 1.2);
    // Mist in front of the land.
    color = mix(color, air, land.a * scene.fog * .35 * wisps);

    if (scene.rain > .01) {
        float falling = streaks(uv, 34, 1.9, scene.rain * .55, 1, scene) * .55 + streaks(uv, 62, 2.5, scene.rain * .65, 2, scene) * .36
            + streaks(uv, 110, 3.2, scene.rain * .75, 3, scene) * .22;
        color += falling * (air * .75 + color * .35);
    }
    if (scene.snow > .01) {
        float wind = scene.windSpeed * .11;
        float falling = flakes(uv, 38, 2.6, wind * 3, scene.snow * .8, .35, 1, scene) * .35
            + flakes(uv, 21, 1.9, wind * 2.2, scene.snow * .7, .35, 2, scene) * .5
            + flakes(uv, 11, 1.3, wind * 1.5, scene.snow * .5, .6, 3, scene) * .5
            + flakes(uv, 5, .8, wind, scene.snow * .25, .95, 4, scene) * .28;
        color = mix(color, (air * 1.25 + color * .35) * 1.25, clamp(falling, 0.0, .9));
    }
    return float4(max(color, 0.0), 1);
}

// MARK: - Finish

static float3 toneMap(float3 x) { return saturate((x * (2.51 * x + .03)) / (x * (2.43 * x + .59) + .14)); }

/// The round top of a drop: its height at `q` from the center, for radius `r`.
static float dome(float2 q, float r) { return sqrt(max(0.0, 1 - dot(q, q) / (r * r))) * r; }

/// Water on the glass. x: its height. y: how much a running drop has wiped the mist away.
static float2 water(float2 uv, constant Scene &scene) {
    float height = 0, wiped = 0;
    for (int k = 0; k < 2; k++) {       // still beads that swell and dry
        float scale = k == 0 ? 11 : 34;
        float2 p = uv * scale + float(k) * 7.3;
        float3 h = hash3(floor(p) + float(k) * 91);
        float life = fract(h.z + scene.time * .035 * (.5 + h.x));
        float on = step(fract(h.y * 5.3), scene.glass * .6) * smoothstep(0.0, .08, life) * (1 - smoothstep(.55, 1.0, life));
        float2 q = fract(p) - .3 - .4 * h.xy;
        q.y *= .88;
        float r = mix(.05, .27, pow(fract(h.x * 7.7), 3.0)) * on;
        if (r > .01) height += dome(q, r) / scale;
    }
    for (int k = 0; k < 2; k++) {       // drops that gather and run
        constexpr float cellHeight = 5.5;
        float scale = k == 0 ? 6 : 10;
        float2 p = uv * scale;
        float column = floor(p.x);
        float3 h = hash3(float2(column, 5 + float(k) * 13));
        float run = scene.time * mix(.10, .24, h.x) * (.6 + scene.glass) + h.y * 20;
        float y = p.y / cellHeight + floor(run) * .37 + h.z;
        float3 g = hash3(float2(column + floor(y) * 3.1, floor(run) + float(k)));
        if (g.x > scene.glass * .62) continue;
        // Stick, then slip.
        float t = fract(run), fall = 1 - (t + .10 * sin(t * 18.85));
        float wobble = .5 + .22 * (g.y - .5) + .07 * sin(p.y * 2.3 + g.z * 6) + .035 * sin(p.y * 6.1);
        float2 q = float2(fract(p.x) - wobble, (fract(y) - fall) * cellHeight);
        float r = mix(.13, .22, g.y), fade = smoothstep(0.0, .06, t) * (1 - smoothstep(.92, 1.0, t));
        height += dome(float2(q.x, q.y * (q.y > 0 ? .62 : .95)), r) / scale * fade;
        float behind = step(0.0, q.y) * (1 - smoothstep(0.0, 3.2, q.y));
        wiped = max(wiped, (1 - smoothstep(r * .45, r * .85, abs(q.x))) * behind * fade);
        // Beads left in the trail.
        float beads = p.y * 3.2, bead = .075 * hash(float2(floor(beads), column)) * behind * fade;
        if (bead > .01) height += dome(float2(q.x, (fract(beads) - .5) / 3.2), bead) / scale;
    }
    return float2(height, wiped);
}

/// The scene out of focus. `blur` is a mip level, and `start` turns the ring of samples.
static float3 blurred(texture2d<float> picture, float2 uv, float blur, int count, float start, float2 size) {
    float radius = exp2(blur);
    float3 sum = 0;
    for (int i = 0; i < count; i++) {
        float angle = start + float(i) * 2.39996;
        float2 offset = float2(cos(angle), sin(angle)) * sqrt((float(i) + .5) / float(count)) * radius * 1.3 / size;
        sum += picture.sample(smooth, at(uv + offset), level(blur - .7)).rgb;
    }
    return sum / float(count);
}

static float mistBlur(constant Scene &scene) { return 3.7 * smoothstep(0.0, .5, scene.glass); }

/// The scene through misted glass. It has no detail, so it is drawn small.
fragment float4 drawMist(Fragment in [[stage_in]], constant Scene &scene [[buffer(0)]], texture2d<float> picture [[texture(0)]]) {
    return float4(blurred(picture, in.uv, max(mistBlur(scene), .7), 20, 0, scene.size), 1);
}

/// Rain on glass, sharpening, calm, tone mapping and grain. The output is sRGB.
fragment float4 finish(Fragment in [[stage_in]], constant Scene &scene [[buffer(0)]], texture2d<float> picture [[texture(0)]],
                       texture2d<float> mist [[texture(1)]]) {
    float2 place = at(in.uv);
    float smallest = floor(log2(max(scene.size.x, scene.size.y)));
    float2 seen = in.uv, lens = 0;
    float blur = 0, drop = 0, clearing = 0;
    if (scene.glass > .01) {
        constexpr float nudge = .0007;
        float2 p = float2(in.uv.x * scene.aspect, in.uv.y) * 1.25, wet = water(p, scene);
        if (wet.x > 0) {        // only drops have a slope, and finding it is costly
            float2 slope = (float2(water(p + float2(nudge, 0), scene).x, water(p + float2(0, nudge), scene).x) - wet.x) / nudge;
            drop = smoothstep(.0, .0012, wet.x);
            lens = -slope / sqrt(1 + dot(slope, slope));    // 0 at a drop's center, 1 at its edge
            seen -= lens * float2(.20, .14) * drop;
        }
        clearing = max(drop, wet.y * .75);
        blur = mix(mistBlur(scene), 1.0, clearing);
    }
    seen = clamp(seen, .002, .998);
    float3 color;
    if (blur < .3) color = picture.sample(smooth, at(seen), level(0)).rgb;
    else if (clearing <= 0 && blur > 3) color = mist.sample(smooth, at(seen), level(0)).rgb;
    else color = blurred(picture, seen, blur, 10, hash(in.position.xy) * 6.283, scene.size);
    if (blur < .3) {
        // Limited so edges don't grow halos.
        float3 around = picture.sample(smooth, place, level(1.3)).rgb;
        color = max(color + clamp((color - around) * .55, -around * .25 / (1 + around * scene.exposure * 2), around * .25), 0.0);
    }
    if (drop > 0) {
        // A drop is a tiny fisheye: it shows the bright sky at its foot and the dark ground at its head.
        float3 around = picture.sample(smooth, at(float2(.5, .6)), level(smallest - 1)).rgb;
        float3 inside = mix(color, around, .5) * mix(1.55, .50, smoothstep(.10, .95, saturate(lens.y * .5 + .5)));
        float rim = smoothstep(.72, 1.0, length(lens)) * .38, glint = 1 - smoothstep(0.0, .30, length(lens - float2(-.38, .48)));
        color = mix(color, inside * (1 - rim) + around * glint * 1.6, drop);
    }
    // Calm: pull towards the scene's own soft average so the background stays behind the cards.
    color = mix(color, picture.sample(smooth, place, level(smallest - 2)).rgb, scene.calm * .38);
    color = toneMap(color * scene.exposure * scene.dimming);
    color = mix(float3(dot(color, float3(.2126, .7152, .0722))), color, 1.10 - scene.calm * .25);
    color = select(1.055 * pow(max(color, 0.0), 1 / 2.4) - .055, 12.92 * color, color < .0031308);
    color += (hash(in.position.xy + fract(scene.time) * 61) - .5) * .014;      // hides banding
    return float4(color, 1);
}
