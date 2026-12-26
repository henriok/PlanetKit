# ``PlanetCore``

Planet, star and system data for PlanetKit, with no GPU dependency.

## Overview

A planet is fully described by its data, mainly a FAB code and a seed.
`PlanetCore` holds that data, the `.planet` and `.planetsystem` file formats,
orbits, the habitable zone, stellar models and the descriptions of exotic
objects. The renderers in `PlanetRender` draw these values; the same file
renders the same world in every app.

The file formats are described in `docs/PLANET_FORMAT.md` in the repository.
Every `.planet` and `.planetsystem` version stays readable.

## Topics

### Planets

- ``PlanetSpec``
- ``FABCode``
- ``FABFinding``
- ``PlanetSeed``
- ``PlanetFeature``
- ``GeoCoordinate``
- ``CelestialPole``
- ``GiantStorm``
- ``GiantStorms``
- ``GiantStormStyle``
- ``RenderContract``

### Files

- ``PlanetDocument``
- ``PlanetSystemDocument``
- ``PlanetFileContent``
- ``DocumentFact``
- ``JSONValue``

### Systems and orbits

- ``PlanetSystem``
- ``SystemBody``
- ``Barycentre``
- ``PairComponent``
- ``PairOrbit``
- ``HierarchyError``
- ``Orbit``
- ``SystemLayout``
- ``Units``
- ``HabitableZone``
- ``BodyFacts``
- ``AsteroidBelt``
- ``BeltParticles``
- ``Comet``

### Stars

- ``StellarModel``
- ``StellarInput``
- ``StellarStage``
- ``StellarRadiation``
- ``StellarField``
- ``StellarWarning``
- ``StellarModelError``
- ``ResolvedStar``
- ``TemperatureClass``
- ``StarProvenance``
- ``StarSurface``
- ``StarVariability``
- ``StarWind``
- ``Catalogue``
- ``CatalogueEntry``

### Exotic objects

- ``BlackHoleSystem``
- ``BlackHoleCompanion``
- ``NeutronStarSystem``
- ``NeutronStarKind``
- ``CloseBinary``
- ``RocheShape``
- ``Nebula``
- ``ProtoplanetaryDisk``

### Test fixtures

- ``RenderContractFixtures``
- ``StellarFixtures``
