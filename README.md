# PlanetKit

Procedural planets for macOS and Metal, shared by
[PlanetGen](https://github.com/henriok/PlanetGen) (the planet editor) and the
galaxy simulator. A planet is fully described by its data, mainly a FAB code
and a seed; everything else is computed by procedural shaders, so the same
`.planet` file renders the same planet in every app that uses PlanetKit.

Requires macOS 15 or later on Apple Silicon (Metal 3.2), Swift 6.

## Libraries

| Library | What it does | Depends on |
| --- | --- | --- |
| `PlanetCore` | FAB classification (codes, rules, findings), `PlanetSpec`, the versioned `.planet` and `.planetsystem` formats (`PlanetDocument`, `PlanetSystemDocument`), the catalogue (Sol, protoplanets, plus bodies apps register at runtime), `PlanetSystem` and the shared render contract (`RenderContract`, `PlanetSeed`, golden fixtures) | Foundation |
| `PlanetForge` | Deterministic planet systems for any star and the FAB classifier for real exoplanets (moved from Galaxy Simulator) | `PlanetCore` |
| `PlanetGen` | Global layer on the CPU: erosion, rivers, climate, biomes, settlements | `PlanetCore` |
| `PlanetRender` | `PlanetRenderer` (one planet, orbit to low flight), `SystemRenderer` (a star and its planets), `BlackHoleRenderer` (lensed black hole and accretion disk), `PlanetSummary`, maps and offscreen capture | Metal |

## Use

```swift
// Package.swift
.package(url: "https://github.com/henriok/PlanetKit.git", from: "0.11.0")
```

```swift
import PlanetCore
import PlanetRender

let system = PlanetSystem(name: "Example", starTemperatureK: 5200, bodies: [
    SystemBody(spec: .preset(FABCode("FAC")!, seed: 0x61), orbitAU: 1.1)
])
let systemView = try SystemRenderer(device: device, system: system)
try systemView.configure(view: mtkView)                       // a star and its planets

let planetView = try PlanetRenderer(device: device, spec: system.bodies[0].spec)
try planetView.configure(view: otherMTKView)                  // one planet, up close

let bh = try BlackHoleRenderer(device: device)
BlackHoleSystemPreset.cygnusX1Like.apply(to: bh)              // whole system: mass, disk, companion
bh.syncRadiusToMass(kmPerSceneUnit: 1e6)
bh.showAccretionDisk = true                                   // independent of the companion
bh.placeCompanionBehindHole(offsetRadians: 0.035)             // lensed arcs…
bh.orbitTimeScale = 0                                         // …that stay put in a live view
bh.backgroundTexture = hostSkyCubeMap                         // lens the host's real sky (or nil: star field)
bh.backgroundFrame = worldToICRS                              // simd_quatf, renderer world → texture frame
bh.quality = .fast                                            // half-res ray march, ~3.5× cheaper
let label = bh.companionPosition                              // + cameraMatrices(size:) for labels/picking
try bh.configure(view: bhView)                                // lensed black hole
// bh.system = doc.system.blackHole!  (from a .planetsystem file), bh.reset() for defaults

let star = try StarSurfaceRenderer(device: device)            // close-up star (#47)
star.apply(system)                                            // temperature + typical surface
star.surface.activity = 0.9                                   // spots, prominences, flares
try star.configure(view: starView)
```

Reference stills: `BLACKHOLE=1 swift run planet-shots builds/blackhole-demo 1280 800`
writes `bh-isolated-disk.png`, `bh-isolated-no-disk.png`, `bh-gaia-lensed.png`
(companion lensed behind the hole), `bh-gaia-side.png`, `bh-cygx1.png`,
`bh-rlof-stream.png` and `bh-gaia3-eccentric.png`, plus `blackhole.png` for your own setup
(`BH_PRESET=gaia|cygx1|rlof|bh3`, `BH_DISK=0|1`, `BH_MASS`, `BH_DIST`, `BH_INCL`).

### Host mode

An app that owns the frame (its own sky behind, labels on top, one command
buffer) skips `configure(view:)` and drives the renderers itself:

```swift
try planetView.prepareHost(format: RenderTargetFormat(color: .bgra8Unorm_srgb, depth: .depth32Float, sampleCount: 4))
planetView.sunDirection = systemView.sunDirection(forBody: 0)   // same lighting as the system view

// Each frame:
drawSky(into: cmd, camera: planetView.cameraMatrices(size: size))
pass.colorAttachments[0].loadAction = .load                     // keep the sky
try planetView.encode(into: cmd, pass: pass, size: size)         // no present, no commit
drawLabels(into: cmd)
cmd.present(drawable); cmd.commit()
planetView.advance(dt: paused ? 0 : dt)
```

Depth is reversed-Z (PlanetKit clears it to 0 and uses `greater`), so the
host's own geometry in the same pass should follow that convention or draw
in a separate pass. `PlanetRenderer.cameraMatrices` is camera-relative
(world points minus `position`, planet radii, planet centre at the origin);
`SystemRenderer.cameraMatrices` is in system units with the star at the
origin. PlanetKit's own star field is off in host mode unless
`HostFrameOptions(drawStars: true)` is passed.

### Surface view

Set `PlanetRenderer.surface` to stand on the ground (`nil` is the orbit view):

```swift
let site = planetView.geoCoordinate(below: planetView.camera)   // land where you look
planetView.surface = SurfaceCamera(coordinate: site, heightAboveGroundM: 2,
                                   headingDeg: 90, pitchDeg: 5)  // the host drives the camera
let sky = planetView.skyState(hostToOrbitFrame: icrsToOrbit)!
// Draw the host's stars, moons and planets first, culled with
// sky.isVisible(magnitude:altitudeDeg:), then:
try planetView.encode(into: cmd, pass: pass, size: size,
                      options: HostFrameOptions(skyTransmittance: true))
```

The sky pass dims what is in the target by the air's transmittance and adds
the sky light, at the far plane (depth 0), so objects drawn after `encode`
keep their depth. Exposure is fixed. `SurfaceCamera.transition(from:to:t:)`
takes a camera from `surfaceCamera(below:)` down to the ground; between 20
and 1 km the surface sky takes over from the orbital shell. Coordinates
follow `GeoCoordinate` (east positive, see `docs/PLANET_FORMAT.md`).

### Stars

`PlanetSystem` holds the star's physical inputs (temperature, radius,
luminosity, mass); how they become colour, light and a disc, which values are
presentation-only, and how inconsistent combinations are handled is in
[docs/STARS.md](docs/STARS.md). Sol's star id is `"Sol"`.

## The `.planet` format

```json
{ "format": "planetgen.planet", "version": 1, "spec": { "fab": "FAC", "seed": 24301 } }
```

Readers accept every version up to the current one; missing fields take the
FAB preset's value and unknown fields are ignored. Files written by PlanGen3
(`"format": "plangen3.planet"`) still load.

## Tests

```sh
swift test
```

The render tests need a Metal device.

Before merging a PR, run `scripts/local-ci.sh` (a clean checkout of HEAD,
same steps as the GitHub workflow; about 4 minutes). With
`op run --env-file=github.env -- scripts/local-ci.sh --report` the result is
posted on the open PR. The hosted GitHub workflow is manual only
(`workflow_dispatch`), because macOS runners are often unavailable.

## GitHub access

Maintenance commands load the GitHub token from 1Password; see
`github.env.example`:

```sh
op run --env-file=github.env -- gh issue list --repo henriok/PlanetKit
```
