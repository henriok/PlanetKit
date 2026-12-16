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
choice, tuned for a readable SDR image with the current per-shader tone
mapping (ACES fit). All of these constants live in one place,
`Sources/PlanetRender/StarLook.swift`; the Metal shaders read the same values
(they are prepended to both shader libraries at compile time).

| Value | What it does |
| --- | --- |
| Blackbody colour normalisation | `StarColor.rgb` keeps hue only: the brightest channel is 1, so temperature changes colour, not brightness |
| `sunLightGain` | Gain on the star colour for light reaching a planet |
| `daylightExponent`, `daylightMin`, `daylightMax` | Daylight brightness = clamp(insolation^0.4, 0.02, 3): a partly adapted eye, so dim and bright stars both stay readable |
| `sunDiscGain`, `sunLimb*`, `sunGlow*`, `sunQuad` | Star disc and near halo seen from a planet (HDR gain before tone mapping, limb darkening, glow falloff and extent) |
| `surfaceSkySunIntensity` | Brightness of scattered sunlight in the surface sky (the Rayleigh/Mie/ozone coefficients and scale heights are physical) |
| `systemStar*` | Star disc and halo in the system view |
| `SystemRenderer.exposure` | Overall system-view exposure |

What this means in practice:

- Brightness on screen is **not** proportional to luminosity. Luminosity
  reaches the image only through insolation and the compressed daylight
  curve; the star's own disc brightness does not depend on it.
- The halo around the disc is a presentation glow, not a physical corona and
  not camera bloom. It is currently painted per star sprite, so a planet in
  front covers the disc (depth order) but the halo outside the planet's
  silhouette stays. Occlusion-aware bloom is planned for 0.8.0 (#24).
- PlanetSpec, PlanetSeed and BodyFacts never contain presentation values;
  changing the look of stars does not change any planet.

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
  derive the missing value themselves before passing it in; PlanetKit does not
  guess.
