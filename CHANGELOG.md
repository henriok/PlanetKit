# Changelog

All notable changes to PlanetKit are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and the project uses
[Semantic Versioning](https://semver.org/).

The tags `v0.2.0`–`v0.4.0` are inherited from PlanGen3. They mark app
releases, have no `Package.swift` and are not PlanetKit package versions.
Depend on PlanetKit with `from: "0.5.0"`.

## [Unreleased]

### Changed

- Experimental final-render surfaces blend climate-dependent vegetation, soil and snow continuously, with regional material variation and footprint-filtered fine detail. Real-time biome colours remain unchanged.

### Fixed

- Sand detail now uses a geographic phase rather than a zero normal–wind dot product, and rock exposure blending no longer extrapolates beyond its material colours.

## [1.0.0] - 2026-12-28

PlanetKit 1.0: the public API of `PlanetCore`, `PlanetForge` and
`PlanetRender` is stable and follows Semantic Versioning, so no release
before 2.0 breaks source. Depend on it with
`.package(url: "https://github.com/henriok/PlanetKit.git", from: "1.0.0")`.
PlanetGen and Galaxy Simulator both verified the release candidates
(#138).

Same code as 1.0.0-rc.2. The changes since 0.31.0 are listed under
1.0.0-rc.2 and 1.0.0-rc.1 below. Summary cache version unchanged.

## [1.0.0-rc.2] - 2026-12-28

Second release candidate for 1.0, with the host-mode fix from Galaxy
Simulator's report (#153). Try it with
`.package(url: "https://github.com/henriok/PlanetKit.git", exact: "1.0.0-rc.2")`.
No API changes since rc.1; summary cache version unchanged.

### Fixed

- `fps` stayed 0 in host mode: it only counted frames in `draw(in:)`. Every
  renderer now counts `encode(into:pass:size:options:)` calls too, timed by
  the wall clock and never twice for one frame. It is the rate of encoded
  frames, close to presented frames while the GPU keeps up, and not GPU
  time. After a pause of more than a second it starts again from 0 (#153).

## [1.0.0-rc.1] - 2026-12-27

Release candidate for 1.0. The public API is frozen unless PlanetGen or
Galaxy Simulator find a problem with it (#138). Try it with
`.package(url: "https://github.com/henriok/PlanetKit.git", exact: "1.0.0-rc.1")`.
Summary cache version unchanged.

### Added

- A DocC API reference for `PlanetCore`, `PlanetForge` and `PlanetRender`,
  with a getting-started article (`scripts/docs.sh`). Local CI fails on any
  DocC warning and on any public symbol without a doc comment. Every public
  symbol is now documented (#136).
- `scripts/gpu-check.sh` runs the tests and golden images on another Mac and
  packs the per-scene ΔE metrics for review. On an M2 Pro every scene
  matches the M1 goldens (`docs/gpu-checks/M2-Pro.md`, #134).

### Fixed

- Close binaries: the march only covers the stars, disk rim and stream, and
  the stream is only searched near its path. On an M1 at 1425×845 `.high`
  Algol drops from 37 to 3 ms and β Lyrae from 38 to 3.4 ms. Every preset
  is now under 6 ms, so PlanetGen's adaptive view no longer has to lower the
  resolution, which made them look soft (#147).
- AW UMa: no more loose fragments past the companion. The bounds along the
  axis now stop at the stars instead of at L3/L2 (#147).
- Nebulae on `.high`: noise is skipped where the shape is empty, and the
  filament and wind-nebula shapes march fewer, jittered steps. On an M1 at
  713×423 Cassiopeia A drops from 40 to 21 ms, Veil from 43 to 20 ms and
  Crab from 55 to 21 ms (#148).
- `fps` on `NeutronStarRenderer` and `StarSurfaceRenderer` read high when
  frame times jittered. All eight renderers now count frames over the same
  60-frame window (#149).

### Removed

- Roche-geometry internals of `CloseBinary` are no longer public:
  `RocheShape`, `shape`, `inside(_:)`, `potential(_:)`,
  `potentialGradient(_:)`, `lagrangeX(_:)`, `potentialL1`/`potentialL2`,
  the lobe radii, `eggleton(_:)`, `surfacePotentials`, `polarRadius` and
  `rawFlux`. Use `lightCurve`, `amplitudeMag`, `observerDirection` and
  `streamPath` instead. Neither PlanetGen nor Galaxy Simulator used them
  (#130).
- `PlanetRenderer.qualityScale`, `gpuBudgetMs` and `cloudPatchCount` moved
  to `@_spi(Diagnostics)`, with the other tuning knobs (#130).

## [0.31.0] - 2026-12-26

### Added

- `fps` on every renderer and in `PlanetKitRenderer` (with a default of 0
  for outside conformers): close binaries, nebulae and protoplanetary disks
  now count their own frames too, so hosts no longer wrap the view delegate
  to drive adaptive resolution (#130, PlanetGen's audit note).
- PlanetGen's frozen sample files (`.planet` v1, `.planetsystem` v1–v4)
  are part of the format tests, so a change that breaks files written by
  PlanetGen fails in PlanetKit's own CI (#140).
- `docs/PLANET_FORMAT.md` has a complete version 4 example (HL Tauri), and
  every complete JSON sample in it is decoded by the tests (#140).
- `displayName` on the enums that grow (`StellarStage`, `NeutronStarKind`,
  `Nebula.Shape`, `Nebula.Centre`, `StarWind.Kind`, `CloseBinary.Kind`,
  `StarVariability.Kind`, `AsteroidBelt.Composition`, `PlanetFeature.Kind`,
  `GiantStormStyle`), so hosts can label them without an exhaustive switch.
  Their docs, and `Biome`'s, say that new cases may come in minor releases
  (#139).
- An "API stability" section in `docs/INTEGRATION.md`: what 0.x minor and
  patch releases may change, SemVer from 1.0, the file-format promise, and
  how to depend (`.upToNextMinor(from:)` in 0.x) (#139).
- `StartupTests` measure shader compile time (cold and warm) and time to
  first frame per renderer, with budgets (#137). On M1 in Release, a cold
  compile of all shaders takes about 1 s once after install, warm under
  1 ms; ray-marched renderers draw their first frame in 7–25 ms. The source
  path stays; a precompiled `.metallib` would only shorten the first launch.

### Changed

- Protoplanetary disks and neutron stars also render at a lower resolution
  on `.battery` (half) and `.balanced` (three quarters), like black holes
  and nebulae (#141). At PlanetGen's window size (1425 × 845) on M1 the
  HL Tauri disk takes 8 ms on `.battery` instead of 37 ms, and a neutron
  star 10 ms instead of 36 ms.
- Protoplanetary disks are about a quarter faster at every level, with
  the same picture: the ray march skips empty gas before the costly noise
  (`.high` 75 → 55 ms at 1425 × 845 on M1).

## [0.30.0] - 2026-12-26

### Changed

- Profiling and tuning hooks are no longer part of the stable API (#130).
  `PlanetRenderer.liveWeatherNear`, `cloudDetailFactor`, `grazingDetailFloor`,
  `geomorph`, `maxPatchGenerationsPerFrame`, `onFrame`, `debugSummary`,
  `simulateMove`, the `fallback…` counters and `lastMoveFrameMs`,
  `PlanetRenderer.cityCentres`, `ImageDiff`, `ReferenceScene` and the
  `CGImage` PNG helpers now need `@_spi(Diagnostics) import PlanetRender`.
  Neither PlanetGen nor Galaxy Simulator uses them.
  `PlanetRenderer.GlobalInputs` is internal.
- **Breaking:** one renderer contract (#131). All eight renderers conform
  to the new `PlanetKitRenderer` protocol: `time` (display seconds,
  `Double`), `advance(dt:)`, `quality`, `presentation`, `configure(view:)`,
  `prepareHost(format:)`, `encode(into:pass:size:options:)`,
  `capture(width:height:) -> CGImage` and `capturePNG(to:width:height:)`.
  To get there:
  - `BlackHoleRenderer.time` is `Double` (was `Float`).
  - `SystemRenderer.variabilityTime` is renamed `time`.
  - `SystemRenderer.capture` and `BlackHoleRenderer.capture` return a
    `CGImage` (were `(image:gpuMs:)`); the timed variant is
    `captureTimed(width:height:frames:)` under `@_spi(Diagnostics)`.
  - `PlanetRenderer.captureImage(width:height:sampleCount:maxFrames:)` is
    `capture(width:height:)` or `capture(width:height:maxFrames:)`;
    `capturePNG` drops `sampleCount` (it had no effect).
- **Breaking:** one quality setting (#132, part of #90). `RenderQuality`
  (`.battery`, `.balanced`, `.high`, `.ultra`; `.high` is the default and
  the golden-image look) replaces `BlackHoleQuality`, `NebulaQuality`,
  `SurfaceDetail`, `NebulaRenderer.steps`, `NeutronStarRenderer.maxSteps`
  and `ProtoplanetaryDiskRenderer.steps`. Migration: `.full` → `.high`,
  `.fast` → `.battery`, `BlackHoleQuality.balanced` → `.balanced`,
  `surfaceDetail = .low` → `quality = .balanced` (or `.battery` for
  coarser geometry too). `PlanetRenderer.pixelsPerCell` moves behind
  `@_spi(Diagnostics)` and follows `quality`. Battery and balanced also
  build fewer bloom levels. Each renderer documents its mapping on
  `quality`; `RendererContractTests` prints the cost of every level.
  `planet-shots` takes `QUALITY=battery|balanced|high|ultra` instead of
  `SURFACE_DETAIL=low`.

### Added

- `docs/api/*.txt`: the public API of each product, checked by
  `scripts/local-ci.sh` so every API change shows up in review (#130).
- `RenderError.allocationFailed`, `.missingFunction` and
  `.shaderCompilation`, with a readable `description` (#133).
- Format fixtures for `.planet` version 1 and every `.planetsystem` version
  and feature (1–4), and a written stability promise for 1.x in
  `docs/PLANET_FORMAT.md`, which now also documents version 4 (#135).

### Fixed

- Renderers no longer crash when Metal cannot allocate a buffer, command
  queue or depth state, or a shader function is missing: the initialisers
  throw `RenderError` instead (#133). `SummaryBuilder.buildSync` returns the
  placeholder summary on such a failure, and `PlanetRenderer.capture`,
  `benchmark` and `simulateMove` prepare their offscreen pipelines
  themselves instead of crashing when `prepareOffscreen()` was not called.
  `scripts/local-ci.sh` rejects new force-unwrapped Metal allocations.

## [0.29.0] - 2026-12-25

### Added

- Golden-image regression suite and gallery (#91). `ReferenceScene.all`
  is a fixed set of 45 views with a frozen clock and camera: planets, stars,
  black holes, neutron stars, close binaries, nebulae, disks and systems.
  `GoldenImageTests` compares each one with a committed 240 × 150 golden
  using `ImageDiff`, a perceptual difference in Lab colour (CIE76 ΔE, with
  one pixel of slack at sharp edges). Re-record with `RECORD_GOLDEN=1`.
  `GALLERY=1 planet-shots <dir>` writes a browsable gallery that marks the
  scenes that changed.
- Moving weather (#62): cyclones live about 12 planet days, drift west in
  the tropics and east and polewards beyond, then fade and respawn
  elsewhere, while the whole cloud pattern evolves. The weather clock
  follows the spin (one day per turn) or `PlanetRenderer.weatherDays`; a
  paused planet keeps a still sky, so snapshots and goldens are unchanged.
  Close cloud patches (`liveWeatherNear`) keep their cached clouds, so
  moving weather costs about +1.5 ms from orbit and +2 ms in low flight at
  2560 × 1600 on M1. Ground cloud shadows are still cached with the patch.
- `PlanetRenderer.surfaceDetail = .low` (#100): far patches also skip the
  per-pixel road line and per-pixel city lights. Orbit 27.3 → 24.2 ms and
  night 23.1 → 21.2 ms at 2560 × 1600 on M1, which brings Earth-like
  planets from orbit back below 0.15. The look barely changes: the night
  view is pixel-identical and the day view differs in 0.2 % of pixels
  (faint road lines). Close views are unchanged. `.full` stays the default.
- `NebulaRenderer.quality` (#123): `.full` (default), `.balanced`, `.fast`
  (half-resolution march, 72 steps, upsampled), like `BlackHoleQuality`.
  `.fast` renders the Ring Nebula at 960 × 600 in 12.7 ms instead of 49.8 ms
  with a mean ΔE of 0.4.
- `CloseBinary.lightCurve` is cached per binary and settings for the
  process, and `hasCachedLightCurve` tells whether it is ready (#123).
  `SystemRenderer` builds the curve in the background when a system with a
  close binary is loaded instead of on the main thread in the first frame.

### Changed

- Faster Earth-like planets from afar (#100), with identical images. Patches
  far enough away that every pixel is wider than ~0.8 km are drawn with a
  surface shader that has the city fabric and the exact road search compiled
  out (a function constant). City zones come from a cheap path there, and
  city-light texture octaves that the pixel cannot resolve are skipped. On an
  M1 at 2560 × 1600: orbit 26.8 → 25.6 ms, low flight 56.6 → 54.2 ms, city
  48.3 → 46.0 ms, coast 41.1 → 40.3 ms. All are pixel-identical to 0.28.0.
- Sun glint on oceans (#64) follows the Cox–Munk wave-slope distribution
  instead of a fixed highlight. Wind roughness comes from latitude bands
  (trade winds, calm horse latitudes, stormy westerlies) with regional
  variation. Calm seas give a tight, bright glint and windy seas a broad,
  softer one. Airless worlds have a mirror-calm surface. Planet goldens are
  re-recorded.

### Fixed

- Close binaries (#123), as reported by PlanetGen:
  - The star field no longer turns with the orbit; it is looked up in the
    inertial frame while the pair turns.
  - AW UMa lost its floating arcs of circles. Far off the axis the
    centrifugal term lifts the Roche potential above the surface value
    again; inside tests are now clipped to just beyond the real envelope
    (`RocheShape.crossRadius`, 0.68 for AW UMa) instead of a fixed 0.8.
  - β Lyrae: the stream ends in a hot spot on a thickened, glowing disk
    rim, so it visibly joins the disk.

The system-view summary cache version is unchanged (4): summaries use a
still sky, so they look as in 0.28.0.

## [0.28.0] - 2026-12-25

### Added

- Comets (#115): `Comet` on eccentric, inclined orbits
  (`PlanetSystem.comets`). In the system view each comet has a coma, a
  straight blue ion tail pointing directly away from the star and a curved
  yellowish dust tail lagging along the orbit. Both tails grow towards
  perihelion and fade far out. Activity switches on later around a dimmer
  star. Faint orbit lines are drawn, and framing covers the active inner
  arc. Presets: 1P/Halley, Hale–Bopp, a Kreutz sungrazer
  (`PlanetSystem.solWithComets`). Files with comets are `.planetsystem`
  version 4; systems without keep their earlier version.

## [0.27.0] - 2026-12-25

### Added

- Young stars with protoplanetary disks (#114): `ProtoplanetaryDisk`
  (`PlanetSystem.protoplanetaryDisk`) and a new disk close-up. The disk is
  flared and dusty, lit by its star, with a dark midplane, rings and gaps
  cut by forming planets, a warm inner rim and bipolar jets with moving
  knots. T Tauri stars flicker irregularly in both views. Presets: HL
  Tauri (five gaps), TW Hydrae (face-on) and a transition disk with one
  wide gap. QuickLook shows the disk; the files are `.planetsystem`
  version 4.

## [0.26.0] - 2026-12-25

### Added

- Massive stars (#112): a `supergiant` stellar stage and star winds
  (`PlanetSystem.starWind`). Red supergiants get an uneven, lumpy limb and a
  patchy dust envelope. Hot supergiants get a glowing wind. Wolf-Rayet
  stars hide their core in an optically thick wind (a soft glow with no
  sharp edge), and WR 104 winds a turning dust pinwheel. Luminous blue
  variables flare in irregular outbursts in both views. Presets:
  Betelgeuse, Antares, Rigel, WR 124 inside the M1-67 shell, WR 104, and
  Eta Carinae inside the Homunculus (nebula presets `m167`, `homunculus`).
  Files with a star wind are `.planetsystem` version 4.

## [0.25.0] - 2026-12-25

### Added

- Nebulae (#73, #111): planetary nebulae and supernova remnants as
  selectable states, with a new nebula close-up. The gas is ray-marched as
  thin glowing layers: [O III] teal inside, Hα and [N II] red towards the
  edge, and a blue-white synchrotron glow in remnants. Shapes: shell,
  ring, bipolar lobes, torn filaments and a pulsar wind nebula. The gas
  swells slowly over display time, and the central white dwarf or neutron
  star shows as a hot point. Presets: the Ring, Helix, Cat's Eye and
  Butterfly nebulae, Cassiopeia A, the Veil, and the Crab with its pulsar.
  QuickLook shows the nebula; files with one are `.planetsystem` version 4.

## [0.24.0] - 2026-12-25

### Added

- Close binaries (#113): pairs so close the stars change each other's
  shape, both drawn as surfaces of the Roche potential with gravity and
  limb darkening. Contact binaries share one peanut-shaped envelope;
  semi-detached pairs have one star filling its drop-shaped Roche lobe and
  feeding a gas stream, optionally into a disk round the other. The light
  curve follows the geometry (ellipsoidal swing and eclipses) and drives
  the star's brightness in the system view; QuickLook shows the close-up.
  Presets: W Ursae Majoris, an extreme-mass-ratio contact pair, Algol,
  β Lyrae and Spica. Files with a close binary are `.planetsystem`
  version 4.

## [0.23.0] - 2026-12-25

### Added

- Neutron stars and pulsars (#75). A system can have a neutron star at its
  centre: pulsar, magnetar or millisecond pulsar, with mass, radius, spin,
  magnetic tilt, temperature and an optional companion. The pulse profile
  follows the beam geometry (one pulse, two, or none when the beams miss),
  and magnetars have giant flares. Presets: the Vela pulsar, magnetar
  SGR 1806−20, a millisecond pulsar with a white-dwarf companion, and
  PSR B1257+12 with Draugr, Poltergeist and Phobetor.
- A neutron star close-up, ray-traced through curved space: light bending
  shows about 70 % of the hot surface, with polar hot spots, two beams
  sweeping like a lighthouse, a magnetosphere glow and flares. In the
  system view the central point flashes with the pulse; QuickLook shows a
  lone neutron star as the close-up.

### Changed

- `.planetsystem` files with a neutron star are written as version 4.
  Other files keep their version, so older apps still open them.

## [0.22.0] - 2026-12-24

### Added

- Fast rotators (#112, first part): `StarSurface.rotationFraction` (share
  of break-up spin, 0…0.95) flattens the star to its Roche shape
  (`oblateness`, 1.5 at break-up) and gravity-darkens it after von Zeipel
  (`gravityDarkening(latitude:)`): hot, bright, bluer poles and a cooler,
  dimmer equator. The close-up ray-casts the spheroid in every style.
  Presets `StarSurface.vega`, `.altair` and `.regulus`. Round stars write no
  new key, and older files load as round.

### Changed

- Giants (#112): granulation scales with the radius up to
  `StarSurface.maxGranulationScale` (30, a handful of cells across a red
  supergiant), with stronger contrast for large cells, and typical giant
  surfaces are quieter (less activity, no flares, slower spin). Surface
  detail stays visible from further out for large cells. Main-sequence
  stars are unchanged.

## [0.21.1] - 2026-12-22

### Fixed

- Moon orbits in the system layout no longer cross neighbouring planets'
  orbits. Local offsets were scaled only to the host's size, so the Moon's
  display orbit reached past Venus and Mars. A subsystem now fits inside
  `SystemLayout.subsystemReach` (two fifths of the gap to the nearest
  neighbouring orbit). The spread of its moons is compressed to fit, while
  their order and the clearance of the host's sphere and rings are kept.
  Pluto–Charon and other systems that already fit are unchanged.

## [0.21.0] - 2026-12-22

### Added

- `SystemRenderer.showsSmallBodyMarkers` (default on) turns off the faint
  rings around bodies under 5 px, for hosts that mark bodies in their own UI
  (#107). With the rings off, tiny bodies are drawn at least
  `smallBodyMinPixels` (1.5 px) in radius so none disappears, and picking
  still finds them.

### Changed

- QuickLook snapshots of systems no longer draw the tiny-body rings.

## [0.20.0] - 2026-12-22

### Added

- Magma-ocean geography for solid protoplanets (F:N, #105).
  `GlobalFields.melt` gives the melt share per cell (0 = cooled crust,
  1 = open melt) from the same pattern the shaders draw; the patch, summary
  and field code now share one `magmaOcean` definition, and a test checks the
  field against the summary emission map. On F:N worlds
  `climate.temperature` is the melt temperature (about 300 °C on crust to
  1 250 °C on open melt, `Biome.moltenTemperature(melt:)`), rain is zero, so
  no rivers or lakes form, and `biomes` are the new `Biome.magma` or
  `Biome.lavaCrust` (`Biome.classifyMolten(melt:)`), never desert. Planet
  facts for F:N list the surface as a magma ocean. Other worlds are
  unchanged.

### Changed

- `Biome` has two new cases, `.magma` and `.lavaCrust`. Exhaustive `switch`
  statements over `Biome` in hosts need them added.

## [0.19.0] - 2026-12-22

### Added

- Quick Look support for hosts: `PlanetFileContent` reads a `.planet` or a
  `.planetsystem` file and tells which it is, and `DocumentSnapshot` renders
  either one to a `CGImage` without a view. A planet is framed whole, a system
  from above at an angle with all orbits in view, and a black-hole system shows
  the lensed hole. `purpose: .thumbnail` trades detail for speed.
  `DocumentFact` gives preview fact rows for both kinds and a per-body list
  for systems. See `docs/INTEGRATION.md`.

## [0.18.2] - 2026-12-22

### Changed

- Trunk roads use a distance level of detail (#100). When a pixel covers more
  than about 0.6 km, the road network is drawn from the per-vertex distance as
  soft lines, as before 0.16, and the exact per-pixel road search is skipped.
  Below about 0.3 km the exact road is drawn, with a blend between the two.
  Earth-like planets seen from orbit render about 10 % faster on an M1
  (32 → 29 ms at 2560×1600). Close-up views are unchanged.

## [0.18.1] - 2026-12-22

### Fixed

- `SystemRenderer` no longer rebuilds every orbit line from the hierarchy on
  each frame in systems with moons or pairs (#101). Orbit shapes are cached
  per system; child orbits are only moved to their parent's current position.
  Sol in PlanetGen's System view drops from ~94 % to ~15 % CPU on an M1.
- Barycentres orbiting the star (Pluto–Charon) now get their own orbit ring;
  only bodies had one. `SystemLayout.orbitPath(ofId:)` returns the path for
  top-level barycentres too, and the ring highlights when the pair is focused.

## [0.18.0] - 2026-12-21

### Added
- The renderer draws authored features (#94, step 2):
  - landmasses raise land, and on ocean worlds they define the continents;
  - ranges raise ridges or cut trenches;
  - regions paint their biome;
  - storms sit where they are stored on giants;
  - ice caps reach down to their latitude.
- These shared-format fields now change the render: `bandColors`,
  `bandCount`, `bandTurbulence`, `ringColor`, `ringOpacity`, `ringGaps` and
  `highlandColor`. A spec without them looks as before.
- `planet-shots` has a new mode, `FEATURE_MAPS=<file>`. It writes an albedo
  map per body of a `.planetsystem` file or a Galaxy Simulator system file,
  for review.

### Changed
- `RenderContract.version` is now 2.
- `PlanetSummary.cacheVersion` is now 4.
- `GalaxySimulatorLegacy` changes:
  - It maps `atmosphere.thickness` to density as (thickness / 0.6)², so
    Earth's 0.6 becomes 1. The original value is kept in `extensions`.
  - It sets `iceCoverage` from `ice_caps`, or 0 when a body has no caps.

### Fixed
- Pluto–Charon: Pluto is now bright and warm, with its nitrogen heart, the
  dark Cthulhu Macula and Tenzing Montes. Charon is darker grey, with the
  red-brown cap Mordor Macula (#98).

## [0.17.0] - 2026-12-21

### Added
- `GiantStorms.storms(for:)` returns the storms of a gas or ice giant, each
  with its direction, size, colours, style (bright oval or dark spot) and
  `coordinate`. The shader draws from the same list, so markers that
  PlanetGen places from it always sit on the drawn storm (#95).
- New storm fields in `PlanetSpec`: `stormColor`, `ovalColor`,
  `hasGreatStorm` and `stormCount`. Each giant class has its own defaults:
  - Jupiter (T) gets the red Great Red Spot.
  - Saturn (S) gets pale white spots.
  - The ice giants (Q, R) get dark spots with bright companion clouds.
  - U, V and W have no great storm unless the spec asks for one.

### Changed
- The storms on giants are no longer placed by the shader itself. The
  renderer uploads the list from `GiantStorms` to the shader instead (#95).
- `PlanetSummary.cacheVersion` is now 3, so cached summaries of giants are
  rebuilt with the storm colours from the spec.

## [0.16.0] - 2026-12-21

### Added
- One shared file format for PlanetKit, PlanetGen and Galaxy Simulator,
  steps 1 and 3 of #94. These are new optional fields that are written only
  when set, so existing files are unchanged:
  - `PlanetSystem.id`, `starName`, `starNorthPole` and `extensions`.
  - `SystemBody.northPole`, `description`, `rotationHours` and `extensions`.
  - In `PlanetSpec`: `bandCount`, `bandColors`, `bandTurbulence`,
    `ringColor`, `ringOpacity`, `ringGaps`, `ringNote`, `roughness`,
    `highlandColor`, `shallowOceanColor` and `features`.
- `PlanetFeature`: named, located continents, mountain ranges and trenches,
  biome regions, storms and ice caps, each with a note. `CelestialPole`
  stores a spin pole as right ascension and declination. `JSONValue` holds
  app-private `extensions`, which are kept exactly as read.
- `GalaxySimulatorLegacy.system(from:)` in `PlanetForge` converts a Galaxy
  Simulator `data/systems/*.json` file (schema_version 1) into a
  `PlanetSystem` and keeps every value. Moons become child bodies. Their FAB
  code comes from the catalogue for Sol and from `PlanetForge.classify` for
  other systems. Tests check that Galaxy Simulator's `sol.json` keeps every
  value, that reading and writing loses nothing, and that `UInt64` seeds
  stay bit-exact.
- `docs/PLANET_FORMAT.md` documents the new fields, the features and how
  Galaxy Simulator fields map to PlanetKit fields.

The new look fields and features are stored but not drawn yet. Render
output and the render contract (version 1) are unchanged.

### Changed
- City fabric close up: street grids now lie in the local ground plane, so
  they form blocks everywhere on the planet instead of stripes or flat
  bands where the old 3-D lattice met the sphere at a slant. Dense cores get
  smaller blocks and fewer parks, suburbs larger lots with gardens, and some
  outer districts are industrial. Streets are anti-aliased (#93).
- City shapes follow the terrain: built-up areas grow from each centre by
  travel cost instead of as round discs, so cities run along roads, coasts
  and river valleys, thin out up steep slopes and across rivers, stop at
  the sea and lakes, and are available as `Settlements.urban` (#93).
- City districts close up: a downtown of tight blocks and pale towers around
  each large city's centre, industry of big sheds and yards along trunk
  roads and at ports, leafy suburbs with large lots at the edges, and wider
  avenues on trunk-road corridors. The setting changes the look: flat pale
  roofs and bare lots in deserts, more tree cover in forest and wet
  climates, dark roofs in cold climates, and streets that bend with the
  terrain on hills (#93).
- Night lights of cities are computed per pixel: downtowns burn brightest,
  industry and ports are evenly floodlit, suburbs a dim haze, with darker
  parks and gaps, and city edges stay crisp from orbit without shimmer.
  Close up the light sits on the streets and trunk avenues while blocks
  stay dark (#93).
- Trunk roads by day are drawn per pixel as sharp, anti-aliased lines with
  a real width: a pale line over the land from afar, a dark carriageway
  close up, and a lighter concrete deck where they bridge a river. Road
  lights at night stay deliberately loose and broken (#93).

### Removed
- Generated demo shots in `builds/` are no longer in the repository (they
  are output from `planet-shots` and test snapshots; `builds/` is ignored).
  The documentation's images stay in `docs/images`.

## [0.15.1] - 2026-12-21

### Fixed
- Giants of class Q, R and S no longer draw as Jupiter (#95). Ice giants
  get their dark spots with bright companion clouds and soft bands, Saturn
  its polar hexagon and own band count, and none of them a red spot.
- `PlanetSummary.cacheVersion` is now 2, so cached summaries of Q, R and S
  giants are rebuilt with the corrected look.

## [0.15.0] - 2026-12-20

### Added
- `StarRenderStyle.system`: the close-up drawn as the System view draws the
  star, a smooth glowing disc in the display colour with the same halo,
  with the close-up's camera, exposure, variability and eclipsing
  companion. Both views now use one shared shader function, so they stay
  the same (#58).
- `SystemRenderer.showsHabitableMarkers` (default `true`) hides the green
  rings around bodies in the habitable zone and keeps the zone (#57).
- Focus on a barycentre (#56): `SystemFocus` (`.body(i)` / `.barycentre(id)`),
  `focus(on: SystemFocus?, includeMoons:)` holds the camera on e.g.
  Pluto–Charon with a distance that fits the pair, `focusTarget`, and a
  `barycentre(at:viewSize:)` hit test. `focus(on: Int?)` is unchanged.
- Eclipse as seen from any direction (#54):
  `StarVariability.observedFlux(phase:viewDirection:primaryTemperatureK:)`
  and `lightCurve(samples:viewDirection:primaryTemperatureK:)` (disc overlap),
  `PlanetSystem.observedStarFlux(seconds:viewDirection:)`,
  `SystemRenderer.observedStarFlux` for the current camera, and
  `StarVariability.observerDirection` (+z) for the built-in light curve.

### Fixed
- System view, eclipsing binaries (#54): the companion now covers the
  primary when it is in front of it as seen from the camera, instead of
  adding light, and the primary is no longer dimmed by the +z light curve
  whatever the view. Planets are lit by the uneclipsed star.
- System view, pulsating stars (#55): brightness follows the light curve
  (disc and halo scale with flux), so the brightest frame is the light
  maximum; the radius pulsation is kept but softened.

## [0.14.1] - 2026-12-20

### Fixed
- A star now looks like the same star in every view. The system view, the
  realistic close-up and the cinematic close-up share one display colour,
  `StarColor.display(kelvin:)`: the blackbody hue pushed towards the
  familiar spectral-class colours (G yellow-white, K orange, M red-orange,
  A/B white-blue). Halo, corona, chromosphere, prominences, flames and
  embers are all derived from it (`starGlow`, `starEmber`), replacing the
  fixed red and orange used before. The Sun is yellow-white with a warm
  golden rim in all three; it was a grey disc with a red rim (realistic)
  and grey with red details (cinematic). The system-view disc keeps its
  hue through tone mapping instead of burning out white, and is drawn as
  an evenly glowing ball that runs smoothly into its halo (no dark limb
  ring). Planet lighting
  still uses the physical blackbody colour.

## [0.14.0] - 2026-12-20

### Added
- `StarSurfaceRenderer.style` (`StarRenderStyle`): `.cinematic` (new
  default) gives up realism for drama: domain-warped plasma with white-hot
  filaments and dark pockets, active regions as glowing scars, throbbing
  hot spots, a burning limb, flame tongues and coronal rays off the edge,
  bright loops and explosive flares, all tinted by the star's temperature.
  The flame halo is anchored on the rotating surface (with differential
  rotation), so flames ride in over one limb and out over the other, and
  flare up where an active region crosses the limb.
  Eclipsing companions become smouldering silhouettes. `.realistic` keeps
  the physical look (limb darkening, granulation, spots); use it for
  reference views. Brightness still follows variability.

### Changed
- Star close-up: prominences are 3D loops anchored on the surface instead
  of flat arches painted on the limb. Each is a bundle of three tilted,
  twisted field-line strands in the spot belts or the polar crown, turning
  with the differential rotation and slowly breathing. Above the limb they
  glow in H-alpha (bright plasma arcs in the cinematic style); in front of
  the disc they absorb and show as dark filaments. Up to 10 per star
  (was 6), since about half are on the far side.
- Documentation rewritten to describe the current state: a new README, a
  tour of every rendered object and effect with images
  (`docs/ASTRONOMY.md`, `docs/images/`), a feature-based
  `docs/INTEGRATION.md`, and the project's background moved to
  `docs/HISTORY.md`. The black-hole proposal (`docs/black-hole-rendering.md`)
  is folded into the history.

## [0.13.0] - 2026-12-20

Host integration guide for everything since 0.9: [`docs/INTEGRATION.md`](docs/INTEGRATION.md).
File-format notes for `belts` and `variability`: [`docs/PLANET_FORMAT.md`](docs/PLANET_FORMAT.md).

### Added

- Variable stars (#51): `StarVariability` on `PlanetSystem.variability`
  (additive key; an unknown kind from a newer writer loads as a steady star).
  Kinds: classical Cepheid and RR Lyrae (sawtooth: fast rise, slow decline),
  Mira (smooth, large amplitude), semi-regular (Betelgeuse: main period plus
  slower secondary) and eclipsing binary (Algol: deep primary, shallow
  secondary). `state(phase:)` gives flux, temperature offset and radius;
  `lightCurve(samples:)` feeds host graphs. Real periods are kept for labels;
  the views show one cycle per `displayCycleSeconds` (4–12 s), independent of
  the orbit clock. `SystemRenderer` scales the star's size, colour and the
  planets' light (`variabilityTime`, `starState`); `StarSurfaceRenderer`
  pulsates the photosphere's radius, temperature and surface brightness.
  Presets: `StarVariability.deltaCephei`, `.rrLyrae`, `.mira`, `.betelgeuse`,
  `.algol` and matching `PlanetSystem` systems.
- Eclipsing companions are drawn (#51): `StarVariability` gains
  `companionRadiusRatio`, `companionTemperatureK`, `separationRadii` and
  `inclinationDeg`, with `hasCompanion` and `companionOffset(phase:)`. The
  star close-up ray-traces the companion as a limb-darkened sphere that
  physically covers the primary (Algol's partial eclipse, i = 98.6°) with a
  faint reflection effect; the system view draws it as a second, cooler star
  billboard on its orbit. Algol B: K0IV, 3.48 R☉, 4500 K at a = 14 R☉.

## [0.12.0] - 2026-12-20

### Added

- Asteroid belts, Kuiper belts and debris disks (#46): `AsteroidBelt` on
  `PlanetSystem.belts` (inner/outer AU, composition rocky/icy/dusty,
  inclination and eccentricity spread, mass, display count) with Kirkwood gaps
  at mean-motion resonances with a named planet. `BeltParticles` samples
  deterministic Kepler orbits; `SystemRenderer` draws them as GPU-propagated
  points plus a faint dust band (`showBelts`, ~1 ms/frame for Sol's two
  belts). Presets: `AsteroidBelt.mainBelt`, `.kuiperBelt`, `.fomalhautRing`,
  `.epsilonEridaniInner`/`.epsilonEridaniOuter`, `.vegaDisk`,
  `.betaPictorisDisk`, and systems `PlanetSystem.solWithBelts`, `.fomalhaut`,
  `.vega`, `.betaPictoris`, `.epsilonEridani`. The `belts` key is
  additive: files stay at their current version and older readers ignore it.
- Habitable zone (`HabitableZone`, `PlanetSystem.habitableZone`) after
  Kopparapu et al. (2014): optimistic (recent Venus / early Mars) and
  conservative (runaway / maximum greenhouse) limits from L and T_eff, plus
  `habitability(au:)`. `SystemRenderer.showHabitableZone` draws it as a soft
  annulus in the ecliptic, warm→green→cool from the inner to the outer edge,
  with thin lines at the conservative limits (off by default;
  `habitableZoneIntensity`). Planets inside the zone get a thin green
  screen-space ring while it is shown (brighter in the conservative zone);
  `PlanetSystem.habitability(of:)` gives the same value to hosts.
- Picking for belts and the zone: `SystemRenderer.belt(at:viewSize:)`,
  `isInHabitableZone(at:viewSize:)` and `eclipticAU(at:viewSize:)` (distance
  from the star of the ecliptic point under the cursor), plus
  `SystemLayout.au(displayRadius:)`, the inverse of `orbitRadius(au:)`.

## [0.11.0] - 2026-12-20

### Added
- Black hole: the accretion disk is coupled to the companion (#45). The
  mass-transfer stream follows the ballistic path from L1 (restricted
  three-body problem with Coriolis force, Lubow & Shu 1975) and curves ahead
  of the hole; a hot spot lights the disk rim where it lands; the disk of a
  Roche-lobe-filling donor is truncated at ~0.9 of the hole's Roche lobe
  (`BlackHoleSystem.tidalDiskRadiusRs`, `effectiveDiskOuterRs`); the disk
  heats the donor's inner face. New helpers `l1DistanceRatio`,
  `circularisationRadiusRatio` and `ballisticStream` on `BlackHoleCompanion`.
- **`StarSurfaceRenderer`:** close-up stars (#47). Granulation (animated
  convection cells, larger in giants), sunspot groups with umbra and penumbra
  in belts that drift toward the equator over the cycle (Spörer's law), tilted
  pairs (Joy's law), faculae near the limb, differential rotation, flares,
  prominences on the limb, a red chromosphere rim and a streaky corona.
  Procedural, no textures; granulation fades out with distance. Radiative
  stars (A and hotter) have no granulation or spots.
- `StarSurface` in `PlanetCore`: activity, cycle phase, rotation period,
  differential rotation, convection, granulation scale and flare rate, with
  `StarSurface.typical(temperatureK:radiusSolar:seed:)` per spectral type
  (M dwarfs very active, the Sun moderate, A stars quiet).
- `STARSURFACE=1 swift run planet-shots builds/star-demo 1280 800` writes
  reference stills of the Sun (active, quiet, close-up), an M dwarf and an A star.

### Changed
- `bh-rlof-stream.png` and `bh-cygx1.png` reference stills: curved stream,
  hot spot, smaller tidally truncated disk, irradiated donor.

## [0.10.0] - 2026-12-20

### Added
- Black hole systems can be saved: `.planetsystem` version 3 carries an
  optional black hole (mass, accretion disk, companion) next to the visible
  star, as `BlackHoleSystem` in `PlanetCore`. Systems without one are still
  written as version 1 or 2, unchanged. Example:
  `docs/examples/gaia-bh1.planetsystem` (#39).
- Black hole view: the companion's orbit clock can be paused or scaled
  (`orbitTimeScale`, 0 = paused) or set directly (`orbitTime`), so the lensed
  arcs from `placeCompanionBehindHole` stay in a live view (#39).
- `BlackHoleRenderer.reset()` restores a new renderer's settings, and
  `system` gets or sets the whole black hole system as one value (#39).
- Black hole view: escaped rays can sample the host's own sky
  (`backgroundTexture`, a cube map or equirectangular HDR texture, with
  `backgroundFrame` and `backgroundIntensity`), so the real Milky Way is
  lensed instead of the procedural star field (#42).
- Eccentric companion orbits: `BlackHoleCompanion.eccentricity` and
  `argumentOfPeriapsisRadians`, solved with Kepler's equation, the hole at
  the focus. New preset `gaiaBH3Like` (e = 0.73) (#43).
- `BlackHoleRenderer.companionPosition` and `companionRadius` (scene units,
  current orbit time) for host labels and picking with `cameraMatrices` (#43).
- `BlackHoleRenderer.quality` (`BlackHoleQuality`: render scale and maximum
  ray-march steps; `.full`, `.balanced`, `.fast`). At 1280×1060 on Apple
  silicon `.fast` takes about 8.5 ms per frame instead of 30 ms (#44).
- `BlackHoleSystem.exposureBiasEV`, applied on top of `presentation`; the
  Cygnus X-1 preset uses −1 EV, which cuts white-clipped disk pixels from
  about 9.5 % to 2.3 % (#44).
- `BlackHoleCamera.distanceRange`, the range `zoom` keeps to (#44).

### Changed
- Black hole presets now set the whole system: mass and horizon size, disk
  on or off and its geometry, and the companion. Switching from Gaia BH1 to
  the isolated hole no longer keeps 9.6 M☉ and an 8° disk (#39).
- The companion type moved to `PlanetCore` as `BlackHoleCompanion`;
  `BlackHoleCompanionConfig` remains as an alias.

### Fixed
- Cygnus X-1 preset: the O-star companion is now ~41 M☉ (Miller-Jones et al.
  2021), and its note no longer says ~21 M☉ (#39).

## [0.9.0] - 2026-12-19

### Added
- **`BlackHoleRenderer`:** a stellar-mass black hole rendered by integrating
  Schwarzschild null geodesics per pixel. The photon sphere (1.5 Rs) and the
  shadow (b ≈ 2.6 Rs) come out of the integration itself, with no painted ring.
  Optional thin **accretion disk**: Novikov–Thorne temperature profile from
  ISCO, gravitational redshift and Doppler beaming (g⁴), so one side is bright
  and blue and the other dim and red. Optional **companion star** traced along
  the bent ray, so it is lensed into arcs when behind the hole. Presets:
  detached Gaia BH1–like, wind-fed Cygnus X-1–like, and Roche-lobe overflow
  with a mass-transfer stream. The disk and the companion toggle independently.
  `BlackHoleSystemPreset`, the Eggleton Roche-lobe helper and
  `placeCompanionBehindHole(offsetRadians:)`. Shared HDR bloom and host mode;
  `BLACKHOLE=1` in `planet-shots` writes a reference set.

## [0.8.2] - 2026-12-16

### Fixed
- System view: bodies inside a subsystem are now sized relative to their host
  or barycentre, using `SystemLayout.displayRadius(ofId:in:)`, instead of
  sharing the global 0.16 floor. Pluto, Charon and the four small moons now keep
  their size order and no longer intersect. Tiny bodies get a faint
  screen-space marker ring instead of an inflated sphere. Physical `radiusKm`
  and stored documents are unchanged
  ([#36](https://github.com/henriok/PlanetKit/issues/36)).
- Styx, Nix, Kerberos and Hydra in `PlanetSystem.plutoCharon` are now airless,
  cratered ice/rock bodies, no longer Earth-like worlds with oceans. The generic
  micro-body preset (F:M) also no longer inherits 68 % ocean, clouds or plates
  from the Earth defaults ([#37](https://github.com/henriok/PlanetKit/issues/37)).

## [0.8.1] - 2026-12-16

### Fixed
- Gas and ice giants no longer show a bright point at the poles that bloom
  spread into a large white glow. At the pole, `atan2(0, 0)` is undefined under
  Metal fast math, which drove the giant colour to fp16 max. The longitude is now
  guarded in giant colour, height, the storm swirl and the system view. The bloom
  prefilter also ignores non-finite values and clamps extreme ones, so a single
  bad pixel can never seed a bloom blob again
  ([#34](https://github.com/henriok/PlanetKit/issues/34)).

## [0.8.0] - 2026-12-16

### Added
- **HDR pipeline with occlusion-aware bloom (#24).** Both renderers draw the
  scene into a PlanetKit-owned linear `rgba16Float` target (4× MSAA) and tone
  map once in a shared final pass. Bloom is built from the finished, occluded
  scene, so a planet in front of the star also hides its bloom.
- `PresentationSettings` (`presentation` on `PlanetRenderer` and
  `SystemRenderer`): exposure EV, bloom on/off, intensity, threshold, soft
  knee, radius, and quality `off`/`low`/`high`. `.off` is deterministic for
  tests. Presentation only; never stored in documents.
- Host mode: `HostFrameOptions.output` (`.planetKitTonemapped` default,
  `.linearHDR` for a float target the host tone maps itself).
- `planet-shots`: `BLOOM=off|low|high` for image and GPU timing comparisons.
  Timings at 2560×1600 are in `docs/STARS.md`.
- **Moons and binary pairs (#26):** `SystemBody.parentId`, `orbitKm`,
  `massKg` and `component`, plus `Barycentre` with an optional `PairOrbit`.
  `PlanetSystem` resolves positions recursively (`positionAU(ofId:years:)`,
  `localPositionKm(ofId:relativeTo:years:)`), periods from enclosed mass
  (`orbitPeriodYears(ofId:)`, test particles for moons without a mass) and
  validates with typed `HierarchyError`s. `.planetsystem` version 2 stores
  the hierarchy; flat systems still write version 1 and version 1 files load
  unchanged. Insolation uses the top-level ancestor's distance. The system
  view draws subsystems around their barycentre with a local scale, and child
  orbits follow their parent. Sample: `PlanetSystem.plutoCharon` and
  `docs/examples/pluto-charon.planetsystem`.
- Shared stellar model (#27) in `PlanetCore`, see `docs/STARS.md`:
  `StellarRadiation` (exact L = R²·(T/5772 K)⁴ for any two of T, R, L, with
  validation), `StellarModel.resolve(stage:input:)` with an explicit
  `StellarStage` (versioned main-sequence and white-dwarf approximations,
  giants from a radiative pair plus mass), `StellarModel.check` for
  catalogue stars (warnings, never rewrites), `TemperatureClass`,
  `ResolvedStar`, `PlanetSystem.applying(_:input:)` and `checkStar()`.
- `PlanetSystem.starProvenance` (optional in files): catalogue or modelled,
  stage, inputs and model version. Older files load unchanged.
- `StellarFixtures` (bundled `stellar-model.json`, `StellarFixtures.check`) and
  `StellarModelError.code` for hosts' tests and field messages; adoption
  guide in `docs/STARS.md`.
- `StarProvenance.recompute()` with `unsupportedModelVersion`/`notModelled`
  errors; provenance from a newer PlanetKit reads as absent instead of
  failing the load.
- `StarInput(id:resolved:)` and an explicit `stage` that overrides the
  stage heuristic in PlanetForge.
- `docs/STARS.md`: which star values are physical and which are
  presentation, the schematic system view, and how inconsistent
  temperature/radius/luminosity data is handled (groundwork for #24).

### Changed
- **Rendered output (#24):** reference images change, since blending now
  happens in linear HDR before tone mapping and bloom is on by default.
  Without bloom the difference from 0.7 is small (mean < 1.5/255).
- Host mode: PlanetKit no longer draws scene geometry into the host's pass.
  It writes one premultiplied full-screen composite instead, so the host's
  depth attachment is neither required nor written, and `clearDepth` is no
  longer changed on the host's pass. `RenderTargetFormat.depth` and
  `sampleCount` must still match the pass.
- `configure(view:)` sets the `MTKView` to 1 sample and no depth; MSAA and
  depth live in PlanetKit's HDR target.
- `prepareOffscreen(sampleCount:)` ignores `sampleCount` (the scene always
  uses 4× MSAA).
- **Seeds of Sol bodies:** Sol's star id is now the language-neutral catalogue
  name `"Sol"` (exact case) instead of `"sun"` (#23). `PlanetSystem.solStarId`,
  `PlanetSystem.sol`, `CatalogueEntry.starId` and the render-contract fixtures
  use it, so `PlanetSeed.derive(starId:bodyId:)` gives new seeds for newly
  created Sol catalogue bodies (Earth: `fnv1a("Sol/earth")`). Existing
  `.planet`/`.planetsystem` files keep their stored seeds and look. Galaxy
  Simulator and PlanetGen should switch to `"Sol"` together.
- **Breaking:** the star id `"sun"` is no longer treated as Sol. Only `"Sol"`
  (exact case) gets the catalogue look in `RenderContract`; a host passing
  `"sun"` gets generic FAB presets with seeds derived from `"sun"`. Hosts must
  switch to `"Sol"`. Seeds stored in existing documents are still never
  re-derived.
- Star and star-glow presentation constants are collected in one place
  (`StarLook`, shared by the Swift code and both shader libraries). Rendered
  output is unchanged.

## [0.7.0] - 2026-12-15

### Added
- Surface view (#4), public API (the `@_spi(SurfaceSpike)` spike is gone):
  `SurfaceCamera` (`GeoCoordinate`, eye height, heading, pitch, field of
  view) via `PlanetRenderer.surface`; `SurfaceCamera.transition(from:to:t:)`
  and `skyWeight(heightAboveGroundM:)`; `PlanetRenderer.surfaceCamera(below:)`,
  `sunDirection(altitudeDeg:azimuthDeg:)` and `seaLevel`.
- `SkyState` from `PlanetRenderer.skyState(hostToOrbitFrame:)`:
  `celestialToLocal` (host frame → east/north/up), sun altitude, azimuth and
  transmittance, `limitingMagnitude` at PlanetKit's fixed exposure,
  `extinctionZenithMag`, `extinctionMag(altitudeDeg:)` (Kasten–Young
  airmass), `isVisible(magnitude:altitudeDeg:)`, `horizontal(ofHostDirection:)`.
- `HostFrameOptions.skyTransmittance` (default on) dims the host's
  background through the air before adding the sky; `hostToOrbitFrame`.

### Changed
- The surface sky pass blends premultiplied (it was purely additive) and
  still writes no depth, so host objects drawn after `encode` keep working.
- Patch selection follows the camera's field of view (it assumed 50°).

## [0.6.1] - 2026-12-15

### Added
- `GeoCoordinate`: the shared planet-fixed latitude/longitude convention
  (north positive, east positive in the spin direction, 0 on +x), with
  `direction`, `init(direction:)` and `eastNorth`.
- `PlanetRenderer.geoCoordinate(worldDirection:)`, `worldDirection(of:)`,
  `geoCoordinate(below:)` and `planetToWorld`, at the current tilt and spin.

### Fixed
- Orbits now run prograde: counter-clockwise seen from +y (+x → −z), the
  same sense as planet spin and Galaxy Simulator. 0.6.0 ran them the other
  way. Orbital elements follow the standard ecliptic definitions, mapped
  (X, Y, Z) → (X, Z, −Y); Sol's J2000 positions are now correct.
## [0.6.0] - 2026-12-15
### Added
- One render contract for PlanetKit, PlanetGen and Galaxy Simulator (#18):
  `RenderContract.spec(_:in:)` turns a star (`PlanetSystem`) and `BodyFacts`
  (FAB code, orbit, radius, tilt, rings, seed) into the spec every app renders,
  with documented rules for seed, catalogue look, civilisation, axial tilt
  and rings.
- `PlanetSeed.derive(starId:bodyId:)`: canonical, versioned FNV-1a seeds.
- `PlanetForge` library: deterministic systems for any star
  (`PlanetForge.forge`, `PlanetSystem(forging:name:)`) and the exoplanet
  classifier, moved from Galaxy Simulator's SystemForge with unchanged output.
- `.planetsystem` files (`PlanetSystemDocument`, format `planetgen.system`)
  and `read(from:)` / `write(to:)` for both file types, plus their uniform
  type identifiers.
- Stable ids: `SystemBody.id` and `PlanetSystem.starId` (`"sun"` for Sol).
- Golden fixtures (`RenderContractFixtures.bundled`, `check(_:)`) for hosts to
  assert they render the reference bodies the same way.
- Uranus has its narrow rings; Saturn and Neptune their real axial tilts.
- Keplerian orbits: `SystemBody` and `BodyFacts` gain `eccentricity`,
  `argumentOfPeriapsisDeg` and `longitudeOfAscendingNodeDeg` (`phase` is the
  mean anomaly). `Orbit.positionAU(of:in:years:)`, `distanceAU` and
  `eccentricAnomaly` give true positions; `SystemRenderer` draws and moves
  planets along their ellipses. `PlanetSystem.sol` carries real J2000
  elements for all eight planets. Missing elements read as 0 (circular).

### Changed
- **Sol's planets get new looks:** catalogue bodies no longer share the
  fixed seed `0x5EED`; each derives its seed like any other body, from star
  id `"sun"` and its body id (`PlanetSeed.derive(starId: "sun", bodyId: "earth")`).
  `CatalogueEntry.spec()` uses that seed; pass `spec(seed: PlanetSpec.defaultSeed)`
  for the old continents. `.planet` files keep the seed they store.
- `PlanetSystem` and `SystemBody` JSON gain `starId` and `id`; files from
  0.5.x still load (ids default to a slug of the body name).

## [0.5.1] – 2026-12-15

### Added
- Mercury and Uranus in the catalogue and in `PlanetSystem.sol`, which now
  holds all eight planets at their real semi-major axes and inclinations,
  with phases spread so neighbours don't line up at time 0. Uranus has its
  97.8° axial tilt and paler, nearly bandless haze.

## [0.5.0] – 2026-12-15

### Added
- Non-blocking planet setup (#12):
  `PlanetRenderer(device:spec:globalFieldResolution:globalLayerSynchronous:)`
  returns without running the global-layer simulation on the caller when
  `false`; the planet refines when it is ready. `isGlobalLayerPending` and
  `onGlobalLayerReady` report progress.
- Async, cacheable summaries (#5): `PlanetSummary.build(spec:device:options:)`
  and a reusable `SummaryBuilder` build summaries off the main actor;
  `SummaryOptions` (`.standard`, `.distant` = 128 px map, no global layer);
  `PlanetSummary.placeholder(spec:)` (preset colour, atmosphere, rings);
  `encoded()` / `init(cacheData:)` (versioned binary, `cacheVersion`) and
  `cacheKey(spec:options:)` (SHA-256) for a host disk cache.
  `SystemRenderer.loadSystem(_:options:optionsForBody:cached:built:)` shows
  placeholders at once and swaps in each summary as it finishes;
  `setSummary(_:at:)` replaces one body; `isBuildingSummaries`.
  `setSystem` no longer builds a full `PlanetRenderer` per body.
- Host mode for `PlanetRenderer` and `SystemRenderer` (#1):
  `prepareHost(format:)` with `RenderTargetFormat` (colour, depth, sample
  count), `encode(into:pass:size:options:)` that draws into the host's command
  buffer and pass without presenting or committing (use `loadAction = .load`
  to keep a host background), public `advance(dt:)`, `cameraMatrices(size:)`
  returning `CameraMatrices` (view, projection, position, `project`,
  `rayDirection`), and `SystemRenderer.sunDirection(forBody:)` /
  `position(ofBody:)` so the planet view is lit like the system view.
- `Catalogue.register(_:)`, `Catalogue.load(from:)`, `Catalogue.load(directory:)`
  and `Catalogue.decode(_:)` so apps can add their own bodies at runtime from a
  private folder outside the repository; `Catalogue.builtIn` lists the bundled
  ones. `CatalogueEntry` has a public initialiser. `planet-shots` reads the
  folder named by `PLANETKIT_CATALOGUE`.
- `PlanetSpec.preset(_:seed:civilisation:)`: `civilisation: false` gives a
  planet with life but no cities, roads or night lights.
  `applyCivilisationDefaults()` applies the B-code civilisation separately (#3).
- `PlanetSystem.starLuminositySolar`, `starMassSolar` and `spectralClass`
  (defaults: one solar unit; older JSON still loads) (#2).
- `PlanetSystem.periodYears(of:)` (Kepler III with the star mass),
  `insolation(of:)`, `starAngularDiameter(of:)` and `spec(of:)`, which applies
  the star to a body's spec for `PlanetRenderer`.
- `PlanetSpec.insolation` and `starAngularDiameterDeg`: daylight brightness
  and mean temperature follow the real flux, and the planet view draws the
  star's disc at its angular size.

### Changed
- `SystemRenderer` uses the star's mass for orbital periods and builds
  summaries with the star applied.

### Removed
- The Koïnon world-building bodies are no longer bundled; the catalogue now
  holds Sol and the protoplanet examples. Apps that need them load them from
  their own data.

### Fixed
- Patches finishing after a patch-cache invalidation (for example when the
  background global layer lands while frames are in flight) no longer mark
  the regenerated entry ready before it is filled (#12).
- Settlement generation no longer crashes when no city site qualifies.

## [0.1.0] – 2026-12-14

### Added
- First standalone release, moved out of PlanGen3 with its history.
- PlanetCore, PlanetGen and PlanetRender, including `PlanetSummary`,
  `PlanetSystem` and `SystemRenderer`.

### Changed
- The `.planet` format identifier is now `planetgen.planet`; files with
  `plangen3.planet` still load.

[Unreleased]: https://github.com/henriok/PlanetKit/compare/v1.0.0...main
[1.0.0]: https://github.com/henriok/PlanetKit/compare/v0.31.0...v1.0.0
[1.0.0-rc.2]: https://github.com/henriok/PlanetKit/compare/v1.0.0-rc.1...v1.0.0-rc.2
[1.0.0-rc.1]: https://github.com/henriok/PlanetKit/compare/v0.31.0...v1.0.0-rc.1
[0.31.0]: https://github.com/henriok/PlanetKit/compare/v0.30.0...v0.31.0
[0.30.0]: https://github.com/henriok/PlanetKit/compare/v0.29.0...v0.30.0
[0.29.0]: https://github.com/henriok/PlanetKit/compare/v0.28.0...v0.29.0
[0.28.0]: https://github.com/henriok/PlanetKit/compare/v0.27.0...v0.28.0
[0.27.0]: https://github.com/henriok/PlanetKit/compare/v0.26.0...v0.27.0
[0.26.0]: https://github.com/henriok/PlanetKit/compare/v0.25.0...v0.26.0
[0.25.0]: https://github.com/henriok/PlanetKit/compare/v0.24.0...v0.25.0
[0.24.0]: https://github.com/henriok/PlanetKit/compare/v0.23.0...v0.24.0
[0.23.0]: https://github.com/henriok/PlanetKit/compare/v0.22.0...v0.23.0
[0.22.0]: https://github.com/henriok/PlanetKit/compare/v0.21.1...v0.22.0
[0.21.1]: https://github.com/henriok/PlanetKit/compare/v0.21.0...v0.21.1
[0.21.0]: https://github.com/henriok/PlanetKit/compare/v0.20.0...v0.21.0
[0.20.0]: https://github.com/henriok/PlanetKit/compare/v0.19.0...v0.20.0
[0.19.0]: https://github.com/henriok/PlanetKit/compare/v0.18.2...v0.19.0
[0.18.2]: https://github.com/henriok/PlanetKit/compare/v0.18.1...v0.18.2
[0.18.1]: https://github.com/henriok/PlanetKit/compare/v0.18.0...v0.18.1
[0.18.0]: https://github.com/henriok/PlanetKit/compare/v0.17.0...v0.18.0
[0.17.0]: https://github.com/henriok/PlanetKit/compare/v0.16.0...v0.17.0
[0.16.0]: https://github.com/henriok/PlanetKit/compare/v0.15.1...v0.16.0
[0.15.1]: https://github.com/henriok/PlanetKit/compare/v0.15.0...v0.15.1
[0.15.0]: https://github.com/henriok/PlanetKit/compare/v0.14.1...v0.15.0
[0.14.1]: https://github.com/henriok/PlanetKit/compare/v0.14.0...v0.14.1
[0.14.0]: https://github.com/henriok/PlanetKit/compare/v0.13.0...v0.14.0
[0.13.0]: https://github.com/henriok/PlanetKit/compare/v0.12.0...v0.13.0
[0.12.0]: https://github.com/henriok/PlanetKit/compare/v0.11.0...v0.12.0
[0.11.0]: https://github.com/henriok/PlanetKit/compare/v0.10.0...v0.11.0
[0.10.0]: https://github.com/henriok/PlanetKit/compare/v0.9.0...v0.10.0
[0.9.0]: https://github.com/henriok/PlanetKit/compare/v0.8.2...v0.9.0
[0.8.2]: https://github.com/henriok/PlanetKit/compare/v0.8.1...v0.8.2
[0.8.1]: https://github.com/henriok/PlanetKit/compare/v0.8.0...v0.8.1
[0.8.0]: https://github.com/henriok/PlanetKit/compare/v0.7.0...v0.8.0
[0.7.0]: https://github.com/henriok/PlanetKit/compare/v0.6.1...v0.7.0
[0.6.1]: https://github.com/henriok/PlanetKit/compare/v0.6.0...v0.6.1
[0.6.0]: https://github.com/henriok/PlanetKit/compare/v0.5.1...v0.6.0
[0.5.1]: https://github.com/henriok/PlanetKit/compare/v0.5.0...v0.5.1
[0.5.0]: https://github.com/henriok/PlanetKit/compare/v0.1.0...v0.5.0
[0.1.0]: https://github.com/henriok/PlanetKit/releases/tag/v0.1.0
