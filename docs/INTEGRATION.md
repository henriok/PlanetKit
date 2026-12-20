# Integrating PlanetKit 0.10–0.13

Everything added since 0.9 for PlanetGen and Galaxy Simulator, with the
smallest host changes that pick it up. Depend on `from: "0.13.0"`; every
change is source compatible and every file from 0.9 still loads.

## File format at a glance

| Feature | Key in `system` | File version |
|---|---|---|
| Black holes (0.9–0.11) | `blackHole` | 3 |
| Belts and debris disks (0.12) | `belts` | unchanged (additive) |
| Variable stars (0.13) | `variability` | unchanged (additive) |

Details: [`PLANET_FORMAT.md`](PLANET_FORMAT.md).

## Black holes (0.10–0.11)

- Render with `BlackHoleRenderer`; `system = planetSystem.blackHole`.
- Host sky lensing: `backgroundTexture` (cube or equirectangular, linear HDR)
  and `backgroundFrame`.
- Quality: `quality = .fast` (~8 ms at 1280×1060) for interactive views.
- Picking: `companionPosition`, `companionRadius`.
- Eccentric companions, Roche-lobe overflow with mass-transfer stream and hot spot.

## Star close-up (0.11, 0.13)

- `StarSurfaceRenderer.apply(system)` sets temperature, a typical surface
  (`StarSurface.typical`) and, from 0.13, the star's variability.
- Drive `advance(dt:)` from the frame clock (or set `time`).

## System view (0.12–0.13)

| Property / call | Default | Purpose |
|---|---|---|
| `showBelts` | `true` | Belt particles and dust band |
| `showHabitableZone` | `false` | Habitable zone annulus and green markers on planets inside it |
| `habitableZoneIntensity` | `0.05` | Overlay strength |
| `belt(at:viewSize:)` | — | Belt index under the cursor (planets first via `body(at:viewSize:)`) |
| `isInHabitableZone(at:viewSize:)` | — | Zone under the cursor (only when shown) |
| `eclipticAU(at:viewSize:)` | — | Distance from the star under the cursor, for labels |
| `variabilityTime`, `starState` | — | Variable-star clock (advanced by `advance(dt:)`) and current state |

Data helpers in `PlanetCore`: `PlanetSystem.habitableZone`,
`habitability(of:)` (1 conservative, 0.5 optimistic, 0 outside),
`StarVariability.lightCurve(samples:)` for a small graph,
`BeltParticles.generate` for custom drawing.

## Suggested host work

**Galaxy Simulator**
- Map catalogue debris disks into `belts` (`AsteroidBelt` presets show the
  expected scale) and known variables into `variability` (`kind`,
  `periodDays`, `amplitudeMag` are enough; the rest has defaults).
- Show the habitable zone as a toggle next to the orbit toggle.

**PlanetGen**
- Pass `belts` / `variability` through when saving `.planetsystem` files.
- Hover labels: body → belt → habitable zone, using the calls above.
- Optional: a light-curve sparkline for variable stars.

## Presets for testing

`PlanetSystem.solWithBelts`, `.fomalhaut`, `.vega`, `.betaPictoris`,
`.epsilonEridani`, `.deltaCephei`, `.rrLyrae`, `.mira`, `.betelgeuse`,
`.algol` and `.gaiaBH1`; `BlackHoleSystem` has further black-hole presets.
