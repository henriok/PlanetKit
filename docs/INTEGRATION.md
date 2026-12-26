# Integrating PlanetKit

What a host app (PlanetGen, Galaxy Simulator) wires up for each feature.
Depend on `.upToNextMinor(from: "0.30.0")` until 1.0 (see below). The rendering basics (renderers, host mode,
surface view) are in the [README](../README.md); what each feature looks
like is in [ASTRONOMY.md](ASTRONOMY.md).

## API stability (#139)

- **0.x:** a patch release (0.30.x) never breaks source. A minor release
  (0.31) may; every break is listed under "Changed" or "Removed" in the
  [changelog](../CHANGELOG.md) with a migration note, and CI checks the
  public API against the previous tag (`docs/api/*.txt`,
  `diagnose-api-breaking-changes`). Pin with `.upToNextMinor(from:)`:
  SwiftPM's `from:` alone accepts every 0.x minor.
- **1.x:** Semantic Versioning. No source breaks before 2.0; depend on
  `from: "1.0.0"`.
- **File formats:** every `.planet` and `.planetsystem` version stays
  readable, already in 0.x ([PLANET_FORMAT.md](PLANET_FORMAT.md#stability-10)).
- **Enums that grow:** cases may be added in minor releases, also in 1.x.
  That is not counted as a break, so switch over them with
  `@unknown default`, or show the name PlanetKit provides instead of
  switching: `Biome.name`, and `displayName` on `StellarStage`,
  `NeutronStarKind`, `Nebula.Shape`, `Nebula.Centre`, `StarWind.Kind`,
  `CloseBinary.Kind`, `StarVariability.Kind`, `AsteroidBelt.Composition`,
  `PlanetFeature.Kind` and `GiantStormStyle`. Their doc comments say so.
- `@_spi(Diagnostics)` symbols are test and benchmark hooks with no
  stability promise.

## Renderer contract (#131, #132)

Every renderer conforms to `PlanetKitRenderer`, so one integration path
works for all eight:

| Step | Call |
|---|---|
| Create | `try XRenderer(device:)` (planet and system also take the spec / system) |
| `MTKView` mode | `try r.configure(view:)`; the renderer advances its own clock |
| Host mode | `try r.prepareHost(format:)` once, then per frame `try r.encode(into:pass:size:options:)` and `r.advance(dt:)` |
| Clock | `r.time` in display seconds (`Double`) |
| Quality | `r.quality`: `.battery`, `.balanced`, `.high` (default, golden look), `.ultra` |
| Look | `r.presentation` (exposure, bloom; never stored in documents) |
| Capture | `try r.capture(width:height:)` → 8-bit sRGB `CGImage`; `capturePNG(to:width:height:)` |

What each level costs, at 640×400 on an M-series Mac (capture wall time,
`RendererContractTests.qualityLadderLowersCost`):

| Renderer | battery | balanced | high | ultra |
|---|---|---|---|---|
| Planet | 8 ms | 10 ms | 10 ms | 13 ms |
| System | 2 ms | 2 ms | 2 ms | 2 ms |
| Star surface | 5 ms | 5 ms | 6 ms | 9 ms |
| Black hole | 8 ms | 12 ms | 15 ms | 14 ms |
| Neutron star | 17 ms | 15 ms | 17 ms | 16 ms |
| Close binary | 8 ms | 10 ms | 13 ms | 15 ms |
| Nebula | 10 ms | 16 ms | 30 ms | 42 ms |
| Protoplanetary disk | 16 ms | 20 ms | 26 ms | 35 ms |

At PlanetGen's window size (1425 × 845, GPU time on M1,
`CloseUpPerfTests`):

| Renderer | battery | balanced | high | ultra |
|---|---|---|---|---|
| Protoplanetary disk (HL Tauri) | 8 ms | 25 ms | 55 ms | 80 ms |
| Neutron star (Vela) | 10 ms | 22 ms | 37 ms | 37 ms |
| Close binary (W UMa) | 9 ms | 13 ms | 18 ms | 25 ms |

Small frames are dominated by fixed cost; the ray marchers (black hole,
nebula, disk) save most at full-screen sizes. Planets save most from
orbit, where `.balanced` and `.battery` also drop per-pixel roads and city
lights on far patches.

## File format at a glance

| Feature | Key in `system` | File version |
|---|---|---|
| Star and bodies | `bodies` | 1 |
| Moons and binary pairs | `parentId`, `barycentres` | 2 |
| Black holes | `blackHole` | 3 |
| Belts and debris disks | `belts` | any (additive) |
| Variable stars | `variability` | any (additive) |
| Shared format: ids, names, poles, descriptions, features, extensions (#94) | `id`, `starName`, `features`, … | any (additive) |

Files are written with the lowest version that holds their content.
Details: [`PLANET_FORMAT.md`](PLANET_FORMAT.md).

## Shared format (#94)

- `.planetsystem` is the native format of all three apps. A stored `spec` is
  what every app renders; app-private state goes in `extensions` under an
  app prefix, and is written back unchanged.
- Galaxy Simulator converts its `data/systems/*.json` once with
  `GalaxySimulatorLegacy.system(from:)` (`PlanetForge`); PlanetGen can use
  the same call to open old files.
- `spec.features`, band palettes, ring colours and gaps are drawn (render
  contract version 2). Galaxy Simulator's Sol converts and renders with its
  continents, ranges, regions, storms and rings.
- Review a converted file: `FEATURE_MAPS=<file> swift run planet-shots
  builds/feature-maps` writes one albedo map per body.

## Neutron stars and pulsars (#75)

- `PlanetSystem.neutronStar` (`NeutronStarSystem`: kind, mass, radius,
  spin, magnetic tilt, temperature, beam width, optional companion). Files
  with one are `.planetsystem` version 4; other files keep their version.
- Presets: `PlanetSystem.velaPulsar`, `.magnetarSGR1806`,
  `.millisecondBinary`, `.psrB1257` (three planets); build your own with
  `PlanetSystem.neutronStar(_:name:)`.
- Close-up: `NeutronStarRenderer` (`star = system.neutronStar`, `camera`,
  `spinTimeScale`, `receivedPulse`), same view, host and capture API as
  `BlackHoleRenderer`.
- System view: the central point flashes with `pulseIntensity` on
  `time`. QuickLook shows a lone neutron star as the close-up.

## Comets (#115)

- `PlanetSystem.comets` (`[Comet]`: perihelion, eccentricity, angles,
  phase, nucleus size, activity). Version 4 when non-empty.
- `Comet.positionAU(years:)`, `activity(au:luminositySolar:)`,
  `tailLength(au:)` for host UIs; presets `Comet.halley`, `.haleBopp`,
  `.sungrazer`, `PlanetSystem.solWithComets`.
- Drawn by `SystemRenderer` with the belts; `showOrbits` also shows
  comet orbits.

## Young stars (#114)

- `PlanetSystem.protoplanetaryDisk` (`ProtoplanetaryDisk`: radii, H/R,
  flaring, gaps, inclination, dust colour, jets, flicker). Version 4.
- Presets: `PlanetSystem.hlTauri`, `.twHydrae`, `.transitionDisk`.
- Close-up: `ProtoplanetaryDiskRenderer` (`apply(_:)`, `yaw`, `pitch`,
  `distance`, `steps`). The system view shows the flicker on the star.

## Massive stars (#112)

- `StellarStage.supergiant` (catalogue values only, like giants; the
  forge treats it as a giant). Compare stages with `==`; more may come.
- `PlanetSystem.starWind` (`StarWind`: kind, density, extent, terminal
  velocity, dust, pinwheel, outburst rate). Version 4 files.
  `StarSurfaceRenderer.apply(_:)` picks it up and frames the wind.
- Presets: `PlanetSystem.betelgeuseSupergiant`, `.antares`, `.rigel`,
  `.wr124` (with `Nebula.m167`), `.wr104`, `.etaCarinae` (with
  `Nebula.homunculus`); `PlanetSystem.massiveStarPresets`.

## Nebulae (#73, #111)

- `PlanetSystem.nebula` (`Nebula`: shape, centre, radius, thickness, axis,
  line strengths, turbulence, expansion, age). Version 4 files.
- Presets: `PlanetSystem.ringNebula`, `.helixNebula`, `.catsEyeNebula`,
  `.butterflyNebula`, `.cassiopeiaA`, `.veilNebula`, `.crabNebula` (with
  the Crab pulsar in `neutronStar`); `Nebula.allPresets`.
- Close-up: `NebulaRenderer` (`nebula`, `yaw`, `pitch`, `distance`,
  `steps`). The gas is light years across, so the system view draws only
  the central star; open the nebula renderer for the gas.

## Close binaries (#113)

- `PlanetSystem.closeBinary` (`CloseBinary`: kind, mass ratio, fill
  factors, temperatures, inclination, stream and disk). Version 4 files.
- Presets: `PlanetSystem.wUrsaeMajoris`, `.algolRoche`, `.betaLyrae`,
  `.spica`; `CloseBinary.awUMa` for an extreme contact pair.
- `CloseBinary.lightCurve()` is computed from the shapes; the system view
  uses it on `time`. Close-up: `CloseBinaryRenderer`.

## Black holes

- Render with `BlackHoleRenderer`; `system = planetSystem.blackHole`.
- Host sky lensing: `backgroundTexture` (cube or equirectangular, linear HDR)
  and `backgroundFrame`.
- Quality: `quality = .battery` (~8 ms at 1280×1060) for interactive views.
- Picking: `companionPosition`, `companionRadius`.
- Companions can be eccentric or fill their Roche lobe, with a
  mass-transfer stream and a hot spot on the disk.

## Star close-up

- `StarSurfaceRenderer.apply(system)` sets temperature, a typical surface
  (`StarSurface.typical`) and the star's variability. `style` picks the
  look: `.cinematic` (default), `.realistic`, or `.system`, the System
  view's glowing disc close up (same shader code), to show it is the same
  star. All `StarRenderStyle.allCases` work as a picker.
- Drive `advance(dt:)` from the frame clock (or set `time`).

## System view

| Property / call | Default | Purpose |
|---|---|---|
| `showBelts` | `true` | Belt particles and dust band |
| `showHabitableZone` | `false` | Habitable zone band and green markers on planets inside it |
| `showsHabitableMarkers` | `true` | The green markers alone; `false` keeps the zone, hides the rings |
| `habitableZoneIntensity` | `0.05` | Overlay strength |
| `body(at:viewSize:)` | — | Planet or moon under the cursor |
| `focus(on: SystemFocus?)` | — | Follow a body or a barycentre (`.barycentre("pluto-charon")`) |
| `barycentre(at:viewSize:)` | — | Barycentre under the cursor |
| `observedStarFlux` | — | Star flux as the camera sees it (eclipses depend on direction) |
| `belt(at:viewSize:)` | — | Belt index under the cursor (check bodies first) |
| `isInHabitableZone(at:viewSize:)` | — | Zone under the cursor (only when shown) |
| `eclipticAU(at:viewSize:)` | — | Distance from the star under the cursor, for labels |
| `time`, `starState` | — | Variable-star clock (advanced by `advance(dt:)`) and current state |

Data helpers in `PlanetCore`: `PlanetSystem.habitableZone`,
`habitability(of:)` (1 conservative, 0.5 optimistic, 0 outside),
`StarVariability.lightCurve(samples:)` for a small graph,
`BeltParticles.generate` for custom drawing.

## Stars

Use the shared stellar model instead of deriving star values in the host;
the adoption steps are in [STARS.md](STARS.md#adopting-the-stellar-model-planetgen-galaxy-simulator).

## Quick Look (previews and thumbnails)

The extensions themselves live in the host app (Quick Look extensions must
be embedded in an app); PlanetKit provides everything they draw:

- `PlanetFileContent.read(from:)` reads a `.planet` or a `.planetsystem`
  file (any version) and tells which it is.
- `DocumentSnapshot.render(_:width:height:purpose:)` returns a `CGImage`.
  A planet is framed whole (rings included); a system is seen from above at
  an angle with all orbits and belts in view and, in previews, a soft
  habitable zone; a system with `blackHole` shows the lensed hole and its
  companion. Fixed exposure, so a file always gives the same image.
- `purpose: .thumbnail` uses coarser planet maps and a faster black-hole
  march. Release build on an M1: a planet takes ~0.1 s as a 256 px
  thumbnail and ~0.8 s as a 1200×800 preview; systems take ~0.2 s and
  black holes well under 0.1 s.
- `content.facts` gives label/value rows (class, radius, seed, star, …
  for a planet; star, planets, moons, pairs, belts, habitable zone, black
  hole for a system), and `DocumentFact.bodyList(for:)` one row per body
  with moons indented.

```swift
// QLThumbnailProvider
let content = try PlanetFileContent.read(from: request.fileURL)
let image = try await MainActor.run {
    try DocumentSnapshot.render(content, width: w, height: h, purpose: .thumbnail)
}
// QLPreviewingController: render with .preview and list content.facts beside it.
```

The thumbnail and preview extensions must declare both UTIs in
`QLSupportedContentTypes`: `PlanetDocument.typeIdentifier`
(`se.wannheden.planetgen.planet`) and `PlanetSystemDocument.typeIdentifier`
(`se.wannheden.planetgen.system`).

## Suggested host work

**Galaxy Simulator**
- Map catalogue debris disks into `belts` (`AsteroidBelt` presets show the
  expected scale) and known variables into `variability` (`kind`,
  `periodDays`, `amplitudeMag` are enough; the rest has defaults).
- Map the `black-holes` pack onto `PlanetSystem.blackHole`.
- Show the habitable zone as a toggle next to the orbit toggle.

**PlanetGen**
- Pass `belts`, `variability` and `blackHole` through when saving
  `.planetsystem` files.
- Hover labels: body → belt → habitable zone, using the calls above.
- Optional: a light-curve sparkline for variable stars.

## Presets for testing

`PlanetSystem.sol`, `.solWithBelts`, `.plutoCharon`, `.fomalhaut`, `.vega`,
`.betaPictoris`, `.epsilonEridani`, `.deltaCephei`, `.rrLyrae`, `.mira`,
`.betelgeuse`, `.algol` and `.gaiaBH1`; `BlackHoleSystem` and
`BlackHoleSystemPreset` have further black-hole setups.

## Tests in the host

`RenderContractFixtures.check(try .bundled)` and
`StellarFixtures.check(try .bundled)` return `[]` when the host renders and
derives exactly what PlanetKit does.
