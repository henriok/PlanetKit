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
