# PlanetKit

Procedural planets, stars, planetary systems and black holes for macOS,
rendered with Metal. A planet is fully described by its data, mainly a FAB
code and a seed; everything else is computed by procedural shaders, so the
same file renders the same world in every app that uses PlanetKit, such as
[PlanetGen](https://github.com/henriok/PlanetGen) (the planet editor) and
Galaxy Simulator.

| | | |
| --- | --- | --- |
| ![Earth-like planet](docs/images/planet-earthlike.jpg) | ![Ringed gas giant](docs/images/planet-ringed-giant.jpg) | ![Sunset from the ground](docs/images/surface-sunset.jpg) |
| ![Active Sun-like star](docs/images/star-sun-active.jpg) | ![Habitable zone and belts](docs/images/system-habitable-zone.jpg) | ![Black hole with accretion disk](docs/images/bh-disk.jpg) |

## What is included

- **Planets and moons** from airless rocks to brown dwarfs: plate
  tectonics, craters, volcanism, oceans and rivers, climate and biomes,
  cities, clouds, scattering atmospheres, aurorae and rings. Seamless
  from orbit down to standing on the ground.
- **Planetary systems** with Keplerian orbits, moons and binary pairs, and
  deterministic systems for any star.
- **Stars** with physically based colour and light, and close-ups with
  granulation, sunspot cycles, faculae, flares, prominences and corona.
- **Variable stars**: Cepheids, RR Lyrae, Miras, semi-regular giants and
  eclipsing binaries with a drawn companion.
- **Asteroid belts and debris disks** with resonance gaps, and real disks
  such as β Pictoris, Vega and Fomalhaut.
- **The habitable zone** after Kopparapu et al. (2014).
- **Stellar-mass black holes** ray-traced through curved space, with
  accretion disks, lensed companions and mass transfer.
- **Neutron stars and pulsars**: a lensed hot surface (more than half of it
  in view), polar hot spots, sweeping beams and magnetar flares; Vela, a
  magnetar, a millisecond binary and PSR B1257+12 with its planets.
- **Close binaries** on Roche equipotentials: contact pairs (W UMa),
  mass transfer with streams and disks (Algol, β Lyrae).
- **Comets**: dust and ion tails that grow near perihelion (Halley, Hale–Bopp).
- **Young stars**: protoplanetary disks with rings, gaps and jets (HL Tauri,
  TW Hydrae).
- **Massive stars**: supergiants (Betelgeuse, Antares, Rigel), Wolf-Rayet
  stars in their winds (WR 124, the WR 104 pinwheel) and Eta Carinae.
- **Nebulae**: planetary nebulae (Ring, Helix, Cat's Eye, Butterfly) and
  supernova remnants (Cassiopeia A, Veil, Crab) in layered emission light.

See **[What PlanetKit renders](docs/ASTRONOMY.md)** for a tour of every
object and effect with images.

## Libraries

| Library | What it does | Depends on |
| --- | --- | --- |
| `PlanetCore` | FAB classification, `PlanetSpec`, the `.planet` and `.planetsystem` formats, the catalogue, `PlanetSystem` with orbits, belts, habitable zone and variability, the stellar model, black hole systems and the shared render contract | Foundation |
| `PlanetForge` | Deterministic planet systems for any star and the FAB classifier for real exoplanets | `PlanetCore` |
| `PlanetGen` | Global layer on the CPU: erosion, rivers, climate, biomes, settlements | `PlanetCore` |
| `PlanetRender` | `SystemRenderer`, `PlanetRenderer`, `StarSurfaceRenderer`, `BlackHoleRenderer`, `NeutronStarRenderer`, `CloseBinaryRenderer`, `NebulaRenderer`, `ProtoplanetaryDiskRenderer`, `PlanetSummary`, maps and offscreen capture | Metal |

Requires macOS 15 or later on Apple Silicon (Metal 3.2) and Swift 6.

## Use

```swift
// Package.swift
.package(url: "https://github.com/henriok/PlanetKit.git", .upToNextMinor(from: "0.31.0"))
```

```swift
import PlanetCore
import PlanetRender

// A star and its planets
let system = PlanetSystem(name: "Example", starTemperatureK: 5200, bodies: [
    SystemBody(spec: .preset(FABCode("FAC")!, seed: 0x61), orbitAU: 1.1)
])
let systemView = try SystemRenderer(device: device, system: system)
systemView.showHabitableZone = true
try systemView.configure(view: mtkView)

// One planet, up close
let planetView = try PlanetRenderer(device: device, spec: system.bodies[0].spec)
try planetView.configure(view: otherMTKView)

// The star, up close
let star = try StarSurfaceRenderer(device: device)
star.apply(system)                      // temperature, typical surface, variability
star.style = .cinematic                 // default; .realistic (physical) or .system (as in the System view)
try star.configure(view: starView)

// A black hole with its companion
let bh = try BlackHoleRenderer(device: device)
BlackHoleSystemPreset.cygnusX1Like.apply(to: bh)
bh.syncRadiusToMass(kmPerSceneUnit: 1e6)
bh.showAccretionDisk = true
try bh.configure(view: bhView)
```

Ready-made systems for testing: `PlanetSystem.sol`, `.solWithBelts`,
`.plutoCharon`, `.fomalhaut`, `.vega`, `.betaPictoris`, `.epsilonEridani`,
`.deltaCephei`, `.rrLyrae`, `.mira`, `.betelgeuse`, `.algol` and `.gaiaBH1`.

### Black holes

```swift
bh.placeCompanionBehindHole(offsetRadians: 0.035)  // lensed arcs…
bh.orbitTimeScale = 0                               // …that stay put in a live view
bh.backgroundTexture = hostSkyCubeMap               // lens the host's real sky (nil: star field)
bh.backgroundFrame = worldToICRS                    // simd_quatf, renderer world → texture frame
bh.quality = .battery                               // half-resolution ray march, about 3.5× cheaper
let label = bh.companionPosition                    // with cameraMatrices(size:) for labels and picking
bh.system = doc.system.blackHole!                   // from a .planetsystem file; bh.reset() for defaults
```

### One contract for every renderer

All eight renderers conform to `PlanetKitRenderer` (#131), so a host can
treat them alike: `configure(view:)` or `prepareHost` / `encode(into:)`,
`time` and `advance(dt:)` in display seconds, `presentation`, `quality`,
and `capture(width:height:)` for an sRGB `CGImage`.

```swift
func show(_ r: any PlanetKitRenderer, in view: MTKView, onBattery: Bool) throws {
    r.quality = onBattery ? .battery : .high   // .battery, .balanced, .high (default), .ultra
    try r.configure(view: view)
}
let thumbnail = try nebula.capture(width: 320, height: 200)
```

### Picking in the system view

```swift
if let i = systemView.body(at: point, viewSize: size) { … }          // a planet or moon
else if let b = systemView.belt(at: point, viewSize: size) { … }     // a belt
else if systemView.isInHabitableZone(at: point, viewSize: size) { … }
let au = systemView.eclipticAU(at: point, viewSize: size)            // distance from the star
```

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
`HostFrameOptions(drawStars: true)` is passed. `HostFrameOptions.output`
chooses whether PlanetKit tone maps or hands over linear HDR.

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
keep their depth. `SurfaceCamera.transition(from:to:t:)` takes a camera from
`surfaceCamera(below:)` down to the ground; between 20 and 1 km the surface
sky takes over from the orbital shell.

## Files

```json
{ "format": "planetgen.planet", "version": 1, "spec": { "fab": "FAC", "seed": 24301 } }
```

A `.planet` file holds one body; a `.planetsystem` file holds a star with
its bodies, moons, belts, variability or black hole. Missing fields take
the FAB preset's value and unknown fields are ignored. Full specification:
[docs/PLANET_FORMAT.md](docs/PLANET_FORMAT.md).

## Documentation

| Document | Contents |
| --- | --- |
| [ASTRONOMY.md](docs/ASTRONOMY.md) | Every object and effect PlanetKit renders, with images |
| [INTEGRATION.md](docs/INTEGRATION.md) | What a host app needs to wire up, feature by feature |
| [PLANET_FORMAT.md](docs/PLANET_FORMAT.md) | `.planet` and `.planetsystem` formats, coordinate frames, render contract |
| [STARS.md](docs/STARS.md) | Stellar physics, the stellar model, HDR and bloom, physical versus presentation values |
| [HISTORY.md](docs/HISTORY.md) | Where PlanetKit came from and how it grew |
| [CHANGELOG.md](CHANGELOG.md) | Changes per release |

## Development

```sh
swift test
```

The render tests need a Metal device. Reference images:
`swift run -c release planet-shots <dir> 1280 800` (see
[ASTRONOMY.md](docs/ASTRONOMY.md#making-the-images) for the other sets).

Before merging a PR, run `scripts/local-ci.sh` (a clean checkout of HEAD,
same steps as the GitHub workflow; about 4 minutes). With
`op run --env-file=github.env -- scripts/local-ci.sh --report` the result is
posted on the open PR. The hosted GitHub workflow is manual only
(`workflow_dispatch`), because macOS runners are often unavailable.
Maintenance commands load the GitHub token from 1Password; see
`github.env.example`.
