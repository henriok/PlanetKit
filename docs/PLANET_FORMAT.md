# Planet file format (`.planet`)

A planet is fully described by its FAB code, a seed and a set of parameters.
The same file renders the same planet in PlanetGen and in the galaxy viewer.
Implementation: `PlanetDocument` and `PlanetSpec` in `PlanetCore`.

## Envelope

```json
{ "format": "planetgen.planet", "version": 1, "spec": { "fab": "JDC", "seed": 1729 } }
```

| Field | Type | Required | Meaning |
| --- | --- | --- | --- |
| `format` | string | yes | `planetgen.planet` (files from PlanGen3 use `plangen3.planet`, still read) |
| `version` | integer | yes | Format version, currently `1` |
| `spec` | object | yes | Planet parameters, below |

## Spec (version 1)

Only `fab` is required. Every missing field takes the value of the FAB
preset for that code and seed, so a file can list just what differs from the
preset. See [`examples/super-earth.planet`](examples/super-earth.planet).

| Field | Type | Range | Meaning |
| --- | --- | --- | --- |
| `fab` | string | FAB code | Physical, atmosphere and biology type, e.g. `FAC` |
| `seed` | integer | 0…2⁶⁴−1 | Seed for all procedural detail (default 24301) |
| `name` | string | | Display name (default: the FAB code) |
| `radiusKm` | number | 100…300 000 | Radius in km |
| `waterCoverage` | number | 0…1 | Share of surface below sea level (solid bodies) |
| `vegetation` | number | 0…1 | Share of land with vegetation |
| `mountainHeightKm` | number | 0…30 | Peak height above sea level |
| `plateCount` | integer | 0…64 | Tectonic plates; 0 disables plate tectonics |
| `craterDensity` | number | 0…1 | Impact crater density |
| `cloudCoverage` | number | 0…1 | Cloud cover |
| `axialTiltDeg` | number | 0…180 | Axial tilt; shapes ice caps and climate bands |
| `iceCoverage` | number | 0…1 | Polar ice extent |
| `atmosphereDensity` | number | 0…10 | 0 vacuum, 1 Earth-like, above 1 thick |
| `rockColor`, `vegetationColor`, `oceanColor`, `atmosphereColor` | [r, g, b] | 0…1 each | Linear RGB |
| `bandColorA`, `bandColorB` | [r, g, b] | 0…1 each | Giant band palette, cool to warm |
| `hasRings` | boolean | | Ring system |
| `ringInnerRadii`, `ringOuterRadii` | number | 1 < inner < outer | Ring extent in planet radii |
| `starTemperatureK` | number | 2000…40 000 | Colour temperature of the star |
| `insolation` | number | 0…100 000 | Stellar flux relative to Earth (L / a²); daylight and climate (default 1) |
| `starAngularDiameterDeg` | number | 0…180 | Star disc seen from the planet (default 0.53, the Sun from Earth) |

## Validation

Loading fails on a wrong `format`, a newer `version`, malformed JSON or an
invalid FAB code (with the reason, for example reserved letters N–P and X–Z).
After loading, `PlanetSpec.findings` reports:

- **error:** a forbidden FAB combination or an out-of-range value;
- **unlikely:** allowed, but the FAB document asks for a sentence of lore;
- **note:** parameters that contradict the code, such as air on an A:C body.

## Versioning

- Adding a field does not change the version: older files get the preset value.
- Changing a field's meaning or unit, or removing it, bumps `version` and adds
  a migration step in `PlanetDocument.decode`.
- Readers reject versions newer than they support and ignore unknown fields.

## Star system files (`.planetsystem`)

A whole star system: the star and every body with its full spec, so a file
opens to exactly the planets the writer showed. Implementation:
`PlanetSystemDocument` in `PlanetCore`.

```json
{ "format": "planetgen.system", "version": 1,
  "system": { "name": "Sol", "starId": "Sol", "starTemperatureK": 5772, "starRadiusSolar": 1,
              "starLuminositySolar": 1, "starMassSolar": 1, "spectralClass": "G2V",
              "bodies": [ { "id": "earth", "orbitAU": 1, "phase": 0.4, "inclinationDeg": 0,
                            "spec": { "fab": "FAC", "seed": 3429852551241017134, "name": "Earth" } } ] } }
```

| Field | Meaning |
| --- | --- |
| `system.starId` | Stable catalogue id of the star; seeds of bodies derive from it |
| `system.bodies[].id` | Stable body id within the system (missing in 0.5.x files: slug of the name) |
| `system.bodies[].orbitAU` | Semi-major axis a, AU |
| `system.bodies[].eccentricity` | e, 0 ≤ e < 1 (default 0) |
| `system.bodies[].inclinationDeg` | i to the system plane, degrees (default 0) |
| `system.bodies[].longitudeOfAscendingNodeDeg` | Ω from the system's +x axis, degrees (default 0) |
| `system.bodies[].argumentOfPeriapsisDeg` | ω from the ascending node, degrees (default 0) |
| `system.bodies[].phase` | Mean anomaly M at time 0, **radians** (default 0) |
| `system.bodies[].spec` | A `.planet` spec, same rules as above |

Validation and versioning follow `.planet`.

### Moons and binary pairs (version 2, #26)

Version 2 adds an optional hierarchy. Flat systems (no moons or pairs) are
still written as version 1 with exactly the same keys, and version 1 files
load unchanged. A version 1 reader rejects version 2 files.

```json
{ "format": "planetgen.system", "version": 2,
  "system": { "name": "Pluto–Charon", "starId": "Sol",
    "barycentres": [ { "id": "pluto-charon", "name": "Pluto–Charon", "orbitAU": 39.482, "eccentricity": 0.2488,
                       "pairOrbit": { "separationKm": 19596, "inclinationDeg": 112.9, "longitudeOfAscendingNodeDeg": 227.4 } } ],
    "bodies": [ { "id": "pluto", "parentId": "pluto-charon", "component": "primary", "massKg": 1.3025e22, "spec": { } },
                { "id": "charon", "parentId": "pluto-charon", "component": "secondary", "massKg": 1.5897e21, "spec": { } },
                { "id": "hydra", "parentId": "pluto-charon", "orbitKm": 64738, "spec": { } } ] } }
```

| Field | Meaning |
| --- | --- |
| `bodies[].parentId`, `barycentres[].parentId` | Id of the body or barycentre orbited; missing: the star |
| `bodies[].orbitKm`, `barycentres[].orbitKm` | Semi-major axis around the parent, km (instead of `orbitAU`) |
| `bodies[].massKg` | Mass, kg. Required for pair components and for bodies other bodies orbit |
| `bodies[].component` | `primary` or `secondary` in the parent barycentre's pair; no distance of its own |
| `barycentres[]` | Non-rendered centre of mass of its children, with its own orbit (no spec, no seed) |
| `barycentres[].pairOrbit` | Relative orbit of the secondary around the primary (`separationKm`, e, i, Ω, ω, phase) |

Rules (`PlanetSystem.validateHierarchy()`, typed `HierarchyError` codes):

- Ids are unique across bodies and barycentres; parents exist; no cycles.
- Nodes around the star use `orbitAU`; nodes around a node use `orbitKm`.
- A barycentre's mass is never stored: `enclosedMassKg(of:)` sums its subtree.
- Pair components sit at r₁ = −r·m₂/(m₁+m₂) and r₂ = +r·m₁/(m₁+m₂) from the
  barycentre, where r is `pairOrbit`'s relative position; period from
  Kepler III with m₁ + m₂ (plus anything else under the barycentre).
- An ordinary moon without `massKg` is a test particle: its period uses the
  host's enclosed mass only (`orbitPeriodYears(ofId:)` reports this).
- All elements, at every level, are relative to the system reference plane
  (the same frame as below), not to the parent's orbital plane. Retrograde
  orbits use i > 90°.
- Seeds still derive from star id and body id only; the parent does not
  change a seed.
- Insolation and the star's angular size use the top-level ancestor's
  `orbitAU` (`heliocentricAU(of:)`).

Display: `SystemLayout.displayPosition(ofId:in:years:)` places top-level
nodes on the compressed AU layout and children around their parent with a
local scale referenced to the host's radius, so moons clear their host and
the pair's barycentre stays at its mass-weighted point. Sample:
[`docs/examples/pluto-charon.planetsystem`](examples/pluto-charon.planetsystem).

### Black holes (version 3, #39)

Version 3 adds an optional `system.blackHole`: the system's primary is then a
black hole, and the star fields describe its **visible companion**, as in
Galaxy Simulator's `black-holes` pack. Systems without a black hole are
still written as version 1 or 2 with exactly the same keys. Readers before
0.10 reject version 3 files instead of showing the companion as a lone
star, and a `blackHole` in a file marked version 1 or 2 is rejected.

```json
{ "format": "planetgen.system", "version": 3,
  "system": { "name": "Gaia BH1", "starTemperatureK": 5850, "starMassSolar": 0.93, "bodies": [],
    "blackHole": { "massSolar": 9.6, "showAccretionDisk": false, "diskInclinationDeg": 8,
                   "diskInnerRs": 3, "diskOuterRs": 22,
                   "companion": { "massSolar": 0.93, "temperatureK": 5780, "displayRadiusRs": 2.2,
                                  "separationRs": 120, "orbitPhaseRadians": 1.1, "orbitalPeriodSeconds": 321.4 } } } }
```

| Field | Meaning |
| --- | --- |
| `blackHole.massSolar` | Hole mass, M☉; sets the Schwarzschild radius Rs (default 10) |
| `blackHole.showAccretionDisk` | Thin disk on or off (default true) |
| `blackHole.diskInclinationDeg` | Disk plane tilt, degrees (default 17) |
| `blackHole.diskInnerRs`, `diskOuterRs` | Disk edges in Rs (default 3 = ISCO, and 22) |
| `blackHole.companion` | Optional companion as drawn by `BlackHoleRenderer`; missing: none |
| `companion.massSolar`, `temperatureK` | Mass (Eggleton Roche lobe) and colour |
| `companion.displayRadiusRs`, `separationRs` | Display size and distance, in Rs (not physical) |
| `companion.orbitPhaseRadians`, `orbitalPeriodSeconds` | Mean anomaly at time 0 and display period; orbit in the disk plane |
| `companion.eccentricity`, `argumentOfPeriapsisRadians` | Kepler orbit with the hole at the focus, `separationRs` = semi-major axis (default 0: circular; keys omitted then) |
| `blackHole.exposureBiasEV` | Exposure offset for bright disks, EV (default 0; omitted then) |
| `companion.fillsRocheLobe`, `showMassTransferStream`, `enabled` | Roche-lobe overflow look, gas stream, visibility |

Missing `blackHole` fields take the defaults, so minimal entries load. The
values are display values (Rs, display seconds); `BlackHoleSystem` in
`PlanetCore` is the type, and `BlackHoleRenderer.system` applies one in full.
Sample: [`docs/examples/gaia-bh1.planetsystem`](examples/gaia-bh1.planetsystem).

### Belts and variable stars (0.12–0.13, no version bump)

Both keys are optional additions: files keep the lowest version that holds
them (a Sol file with belts is still version 1), and older readers ignore
them and show the system without belts or with a steady star.

```json
{ "format": "planetgen.system", "version": 1,
  "system": { "name": "Algol", "starTemperatureK": 12500, "starRadiusSolar": 2.73, "bodies": [],
    "belts": [ { "id": "main-belt", "innerAU": 2.1, "outerAU": 3.3, "composition": "rocky",
                 "resonantBodyId": "jupiter", "gaps": [ { "p": 3, "q": 1, "width": 0.025 } ] } ],
    "variability": { "kind": "eclipsing", "periodDays": 2.867, "amplitudeMag": 1.3,
                     "primaryDepth": 0.68, "secondaryDepth": 0.05, "eclipseWidth": 0.08,
                     "companionRadiusRatio": 1.27, "companionTemperatureK": 4500,
                     "separationRadii": 5.13, "inclinationDeg": 98.6 } } }
```

| Field | Meaning |
|---|---|
| `belts[].id`, `innerAU`, `outerAU` | Required. Physical radii in AU |
| `belts[].composition` | `rocky` (default), `icy` or `dusty` |
| `belts[].inclinationSpreadDeg`, `eccentricitySpread` | 1σ orbit spreads (default 8°, 0.1) |
| `belts[].massEarth`, `displayCount` | Dust-band brightness; number of drawn bodies (default 6000, max 50 000) |
| `belts[].resonantBodyId`, `gaps[]` | Kirkwood gaps at p:q resonances with that body |
| `variability.kind` | `cepheid`, `rrLyrae`, `mira`, `semiRegular`, `eclipsing`; an unknown kind loads as a steady star |
| `variability.periodDays`, `amplitudeMag` | Required. Real period; peak-to-peak bolometric amplitude |
| `variability.temperatureSwingK`, `radiusSwing` | Pulsation swings (peak to peak) |
| `variability.primaryDepth`, `secondaryDepth`, `eclipseWidth` | Eclipsing: flux fractions and duration (fraction of period) |
| `variability.companion…`, `separationRadii`, `inclinationDeg` | Eclipsing: drawn companion, in primary radii |
| `variability.displayCycleSeconds` | Wall-clock seconds per cycle in the views (default 6) |

The habitable zone is not stored; it follows from the star
(`PlanetSystem.habitableZone`, Kopparapu et al. 2014).

Orbit frame (`Orbit` in `PlanetCore`): right-handed, y up, star at the
origin, the system plane is x–z. +y is north: planets orbit
counter-clockwise seen from +y, the same sense as they spin. Ecliptic
coordinates (X, Y, Z) map to (X, Z, −Y), so with Ω = ω = 0 the periapsis
lies on +x and bodies move from +x towards −z; Ω is measured from +x
towards −z. `Orbit.positionAU(of:in:years:)` gives the true position in AU,
and `SystemLayout` keeps that direction while compressing the distance for
display.

Planet frame and coordinates (`GeoCoordinate` in `PlanetCore`): +y is the
north pole (spin axis), the planet is tilted by `axialTiltDeg` about the
orbit frame's z axis and spins counter-clockwise about its pole. Latitude
is positive north, longitude positive east (the spin direction), 0 on +x:
direction = (cos φ cos λ, sin φ, −cos φ sin λ). `PlanetRenderer` converts
with `geoCoordinate(worldDirection:)`, `worldDirection(of:)` and
`geoCoordinate(below:)` at the current rotation.

Uniform type identifiers:
`se.wannheden.planetgen.planet` and `se.wannheden.planetgen.system`, both
conforming to `public.json`. Read and write with `PlanetDocument.read(from:)`
/ `write(to:)` and `PlanetSystemDocument.read(from:)` / `write(to:)`.

## Render contract

Every app turns a star and a body into a spec the same way, through
`RenderContract` (see the type documentation for the full rules):

- **Seed:** an explicit seed (for example from `PlanetForge`), else
  `PlanetSeed.derive(starId:bodyId:)` (FNV-1a 64 of `"<starId>/<bodyId>"`)
  for every body, Sol's planets included (`"sun/earth"`).
- **Look:** Sol bodies (matching name and FAB code) use the catalogue spec;
  every other body the FAB preset. Only catalogue bodies have civilisation
  unless the host asks for it.
- **Axial tilt:** 0…180° from the orbit normal, above 90 retrograde, applied
  as +tilt about the orbit-frame z axis.
- **Star:** temperature, insolation and star disc come from the system.

`PlanetForge` builds the same system for any star (`PlanetSystem(forging:name:)`)
and classifies real exoplanets (`PlanetForge.classify`). The golden fixtures
in `Sources/PlanetCore/Fixtures/render-contract.json` list reference bodies
and forged systems; `RenderContractFixtures.check(.bundled)` returns the
mismatches for the running build, so each host can assert it in its tests.

## Private catalogues

PlanetKit ships only Sol and the protoplanet examples. Apps add their own
bodies (for example world-building lore) at runtime from a folder outside
the repository:

```swift
try Catalogue.load(directory: privateFolder)   // every *.json in the folder
Catalogue.register([CatalogueEntry(name: "X", system: "Y", code: FABCode("FAC")!)])
```

Each JSON file is an array of bodies:

```json
[
  { "system": "Example", "name": "Alpha, Beta", "fab": "DCA" },
  { "system": "Example", "name": "Gamma", "fab": "ACA*", "note": "Lore is thin.", "radiusKm": 900, "debrisRing": false }
]
```

`name` may list several bodies separated by commas; a trailing `*` on `fab`
marks the code as uncertain. A registered body with the same name as a
built-in one replaces it in `Catalogue.entry(named:)`. `planet-shots` reads
the folder named by `PLANETKIT_CATALOGUE`.
