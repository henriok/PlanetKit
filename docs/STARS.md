# Stars: physical inputs and presentation values

How PlanetKit turns a star into light, colour and a visible disc, and which
numbers mean something physical versus which are tuned for the screen.
Background for the HDR/bloom work in
[#24](https://github.com/henriok/PlanetKit/issues/24).

## Physical inputs (`PlanetSystem`)

These are real quantities. Hosts set them from a catalogue or an editor;
PlanetKit never adjusts them.

| Field | Unit | Used for |
| --- | --- | --- |
| `starTemperatureK` | kelvin (effective temperature) | Star colour (blackbody fit, `StarColor.rgb`), colour of the planets' daylight |
| `starRadiusSolar` | solar radii | Angular diameter of the disc seen from a planet: 2·atan(R / a) |
| `starLuminositySolar` | solar luminosities | Insolation at a body: L / a² (1 = Earth), climate and daylight brightness |
| `starMassSolar` | solar masses | Orbital periods (Kepler III) |
| `spectralClass` | text label | Display only; never overrides colour or brightness |
| `starId` | text | Stable catalogue id; seeds derive from it. The Solar System is exactly `"Sol"`; no other id (such as the former `"sun"`) is treated as Sol |

Derived per body by `PlanetSystem.spec(of:)` and stored in `PlanetSpec`:
`starTemperatureK`, `insolation` and `starAngularDiameterDeg`. These are
physical too, computed from the orbit's semi-major axis.

## Presentation values (`StarLook`)

Everything that maps the physical inputs to pixels is a presentation
choice. Since 0.8.0 (#24) every scene shader writes linear HDR radiance and
one shared final pass applies exposure, bloom and the ACES tone map once
(see [HDR pipeline](#hdr-pipeline-and-bloom-24)). The constants live in one
place, `Sources/PlanetRender/StarLook.swift`; the Metal shaders read the same values
(they are prepended to both shader libraries at compile time).

| Value | What it does |
| --- | --- |
| Blackbody colour normalisation | `StarColor.rgb` keeps hue only: the brightest channel is 1, so temperature changes colour, not brightness |
| `sunLightGain` | Gain on the star colour for light reaching a planet |
| `daylightExponent`, `daylightMin`, `daylightMax` | Daylight brightness = clamp(insolation^0.4, 0.02, 3): a partly adapted eye, so dim and bright stars both stay readable |
| `sunDiscGain`, `sunLimb*`, `sunGlow*`, `sunQuad` | Star disc and near halo seen from a planet (HDR gain before tone mapping, limb darkening, glow falloff and extent) |
| `surfaceSkySunIntensity` | Brightness of scattered sunlight in the surface sky (the Rayleigh/Mie/ozone coefficients and scale heights are physical) |
| `systemStar*` | Star disc and halo in the system view |
| `PresentationSettings` | Exposure (EV), bloom on/off, intensity, threshold, soft knee, radius and quality, per renderer (`presentation`) |

What this means in practice:

- Brightness on screen is **not** proportional to luminosity. Luminosity
  reaches the image only through insolation and the compressed daylight
  curve; the star's own disc brightness does not depend on it.
- The near halo around the disc is a presentation glow painted with the
  star sprite. Camera bloom (#24) is separate: it is built from the
  finished, depth-tested scene, so a planet in front of the star removes
  the bloom with the disc. The painted halo outside the planet's silhouette
  stays (the planet only covers what it covers).
- PlanetSpec, PlanetSeed and BodyFacts never contain presentation values;
  changing the look of stars does not change any planet.

## HDR pipeline and bloom (#24)

Per frame, in both `PlanetRenderer` and `SystemRenderer`:

1. The scene is drawn with 4× MSAA into a PlanetKit-owned `rgba16Float`
   target with its own reversed-Z depth, in linear light at the reference
   exposure. Scene shaders never tone map.
2. Bloom is built from the resolved scene (soft-knee bright pass with a
   Karis average, then a downsample/upsample chain). Because the input is
   the occluded image, a transiting planet darkens the bloom as well.
3. One composite pass multiplies by `2^exposureEV`, adds bloom and applies
   ACES with display dither, written premultiplied over the destination
   (scene alpha = coverage), so a host background stays visible.

`PresentationSettings.off` (no bloom, fixed exposure) is deterministic and
cheapest; use it for tests and thumbnails. `.low` limits bloom to 4 levels
(distant systems). None of these values is stored in documents.

Host mode: `HostFrameOptions.output` chooses who tone maps.
`.planetKitTonemapped` (default) writes the finished image into the host's
pass. `.linearHDR` writes linear radiance × exposure plus bloom (no ACES)
into a float pass (`RenderTargetFormat(color: .rgba16Float, …)`) for a host
that composites and tone maps itself. Either way tone mapping and bloom
happen exactly once, and `encode` never commits or presents.

GPU time at 2560×1600, Apple Silicon, release build, converged view:

| Shot | 0.7 (per-shader tone map) | HDR, bloom off | HDR, bloom low | HDR, bloom high |
| --- | --- | --- | --- | --- |
| Planet in orbit (`A1-FAC-orbit`) | 10.3 ms | 9.2 ms | 9.7 ms | 9.7 ms |
| Ringed giant (`B3-SFA-rings`) | 4.9 ms | 4.0 ms | 4.6 ms | 4.4 ms |

Bloom costs about 0.5 ms; the HDR target itself costs nothing measurable.
Measure with `BLOOM=off|low|high SHOT=<name> planet-shots <dir> 2560 1600`.

## The system view is schematic

`SystemLayout` compresses distances (logarithmic) and sizes (square root),
and clamps the star's display radius to 0.6–3 scene units. Lighting
direction is right, but sizes and separations are not to scale, so transits
and eclipses in the system view are illustrative only. Physical eclipse
geometry belongs to the close planet view, where the star's angular size is
real.

## Inconsistent star data

Temperature, radius and luminosity are related (L ∝ R²·T⁴), but hosts may
pass any combination: catalogue rows disagree, editors change one value at a
time. PlanetKit's rule is **no reconciliation**:

- Each input is used for its own purpose only (table above). Temperature sets
  colour, radius sets disc size, luminosity sets insolation, mass sets
  periods. None is derived from or corrected by another.
- A star whose L does not match R²·T⁴ renders with exactly the colour, size
  and light it was given. This keeps edits predictable (changing the radius
  never changes the light) and keeps output deterministic for every host.
- `spectralClass` is a label; it does not override temperature-based colour.
- Out-of-range values: a body spec's `starTemperatureK` outside
  2000–40 000 K and `starAngularDiameterDeg` outside 0–180° are reported by
  `PlanetSpec.findings`. Orbits are clamped to at least 1e-4 AU and star mass
  to at least 1e-3 M☉ where they are used, and negative insolation gives the
  minimum daylight. Radius and luminosity must be positive; non-positive
  values are not supported (no validation on `PlanetSystem` yet).
- Hosts that want physically consistent stars (for example an editor) should
  use the shared stellar model below instead of deriving values themselves.

## Stellar model (#27)

`StellarModel` (in `PlanetCore`) is the one place where star values are
derived. PlanetGen and Galaxy Simulator use it instead of their own physics.

**Catalogue mode** — `StellarModel.check(...)` / `PlanetSystem.checkStar()`
returns the given values unchanged, with a `radiativeMismatch` warning when L
differs from R²·(T/T☉)⁴ by more than `catalogueTolerance` (10 %). Nothing
is rewritten.

**Modelled mode** — `StellarModel.resolve(stage:input:)` with an explicit
`StellarStage` and one `StellarInput`:

| Input | Stages | Authoritative | Derived |
| --- | --- | --- | --- |
| `.radiative(pair, first, second, massSolar)` | any | the pair + mass | the third of T, R, L (exact) |
| `.mainSequenceMass(massSolar)` | main sequence | mass (0.1–20 M☉) | R, L, T (approximate) |
| `.whiteDwarfMass(massSolar, temperatureK)` | white dwarf | mass (0.15–1.3 M☉), T | R (approximate), L |

- Radiative relation (`StellarRadiation`): L/L☉ = (R/R☉)²·(T/5772 K)⁴, effective
  temperature. Inputs must be finite and positive; results that overflow or
  underflow are rejected. Nothing is updated circularly.
- Main sequence (model v1): L = M⁴ for 0.43–2 M☉, continuous power laws
  M^2.3 below and M^3.5 above; R = M^0.8 below 1 M☉, M^0.57 above. One
  representative mid-main-sequence star at solar metallicity; mass does not
  encode age or metallicity. No extrapolation outside the range.
- Giants: no mass–radius relation. Use a radiative pair plus mass.
- White dwarfs: Nauenberg (1972) mass–radius, cold C/O interior, M_Ch = 1.44
  M☉, rejected near the limit. DA/DB is never inferred.
- `ResolvedStar` lists `derived` fields, `approximate` warnings,
  `temperatureClass` and `modelVersion`.

**Temperature class** — `TemperatureClass(temperatureK:)`: approximate
O–M class and subclass from a main-sequence Teff table (Pecaut & Mamajek),
`nil` outside 2400–41 400 K. Not an MK type or luminosity class. Keep it
apart from the stage and the observed `spectralClass` label.

**Applying an edit** — `PlanetSystem.applying(_:input:)` replaces only star
values and `starProvenance`. Bodies, ids, specs, seeds and orbits stay;
regeneration is a separate explicit action. Drafts are values, so cancel
means dropping the copy.

**Forging** — `StarInput(id:resolved:)` passes the same values to
PlanetForge with an explicit stage, which overrides the stage heuristic.

**Files** — `starProvenance` is an optional field in `.planetsystem`
(`mode`, `stage`, `input`, `modelVersion`). Absent means catalogue values as
stored. Stored values are always the resolved ones; loading never re-runs a
model, so a later `StellarModel.version` does not change saved systems.

- `StarProvenance.recompute()` rebuilds the modelled draft from the stored
  stage and input (an editor reopening a star). It throws
  `unsupportedModelVersion` for a version this build does not have and
  `notModelled` for catalogue provenance. The stored values still display.
- The assumptions of each approximation (main-sequence power laws, cold C/O
  white-dwarf interior with M_Ch = 1.44 M☉) are fixed per model version, so
  `input` plus `modelVersion` is enough to reconstruct a draft.
- Provenance written by a newer PlanetKit (unknown mode, stage or input case)
  reads as absent, i.e. catalogue values as stored, and the system still
  loads. Re-saving it with an older build drops that provenance; the
  physical values are kept.

## Adopting the stellar model (PlanetGen, Galaxy Simulator)

1. **Editor draft.** Let the user pick `StellarStage` and an input case
   (`StellarInput`). On every change call
   `StellarModel.resolve(stage:input:)` and show the `ResolvedStar`: the
   input fields are editable, `derived` fields are read-only, and
   `warnings` with kind `.approximate` are shown as approximation labels.
   Errors map to field messages via `StellarModelError.code`
   (`outOfRange.mass`, `inputNotForStage.giant`, `notFinitePositive.radius`, …).
2. **Apply.** `system.applying(resolved, input: input)` returns the new
   system; bodies, ids, seeds, specs and orbits are unchanged. Cancel drops
   the draft. Regenerating planets stays a separate explicit action
   (`PlanetSystem(forging: StarInput(id:resolved:), …)`).
3. **Catalogue stars.** Do not resolve them. Use `system.checkStar()` to show
   `radiativeMismatch` warnings; converting to modelled mode is an explicit
   user action that creates a new `StellarInput`.
4. **Labels.** Show `temperatureClass` (approximate, from Teff), the stage
   and the observed `spectralClass` as three separate things.
5. **Tests.** Run `StellarFixtures.check(try .bundled)` and expect `[]`. It
   covers resolved values, temperature classes, derived fields, rejected
   inputs and downstream insolation, angular diameter and period at 1 AU.
   `RenderContractFixtures.check(try .bundled)` still covers body specs.
