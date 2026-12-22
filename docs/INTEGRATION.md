# Integrating PlanetKit

What a host app (PlanetGen, Galaxy Simulator) wires up for each feature.
Depend on `from: "0.18.2"`. The rendering basics (renderers, host mode,
surface view) are in the [README](../README.md); what each feature looks
like is in [ASTRONOMY.md](ASTRONOMY.md).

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

## Black holes

- Render with `BlackHoleRenderer`; `system = planetSystem.blackHole`.
- Host sky lensing: `backgroundTexture` (cube or equirectangular, linear HDR)
  and `backgroundFrame`.
- Quality: `quality = .fast` (~8 ms at 1280×1060) for interactive views.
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
| `variabilityTime`, `starState` | — | Variable-star clock (advanced by `advance(dt:)`) and current state |

Data helpers in `PlanetCore`: `PlanetSystem.habitableZone`,
`habitability(of:)` (1 conservative, 0.5 optimistic, 0 outside),
`StarVariability.lightCurve(samples:)` for a small graph,
`BeltParticles.generate` for custom drawing.

## Stars

Use the shared stellar model instead of deriving star values in the host;
the adoption steps are in [STARS.md](STARS.md#adopting-the-stellar-model-planetgen-galaxy-simulator).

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
