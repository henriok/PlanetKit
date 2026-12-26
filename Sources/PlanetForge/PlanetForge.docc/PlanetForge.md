# ``PlanetForge``

Deterministic planetary systems for any star, and the exoplanet FAB classifier.

## Overview

`PlanetForge` turns a star into the same system of planets every time: the
star's catalogue id seeds the formation, so every app that forges a system
for a star gets the same bodies. It also classifies measured exoplanets into
FAB codes. It has no GPU dependency.

## Topics

### Forging systems

- ``PlanetForge/PlanetForge``
- ``StarInput``
- ``ForgedSystem``
- ``ForgedPlanet``
- ``Formation``
- ``systemSeed(starId:version:)``
- ``planetForgeVersion``

### Classifying exoplanets

- ``Classify``

### Determinism

- ``SplitMix64``
- ``fnv1a(_:)``
- ``GalaxySimulatorLegacy``
