# Changelog

All notable changes to PlanetKit are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and the project uses
[Semantic Versioning](https://semver.org/).

## [Unreleased]

### Added
- `Catalogue.register(_:)`, `Catalogue.load(from:)` and `Catalogue.decode(_:)`
  so apps can add their own bodies at runtime; `Catalogue.builtIn` lists the
  bundled ones. `CatalogueEntry` has a public initialiser.

### Removed
- The Koïnon world-building bodies are no longer bundled; the catalogue now
  holds Sol and the protoplanet examples. Apps that need them load them from
  their own data.

## [0.1.0] – 2026-12-14

### Added
- First standalone release, moved out of PlanGen3 with its history.
- PlanetCore, PlanetGen and PlanetRender, including `PlanetSummary`,
  `PlanetSystem` and `SystemRenderer`.

### Changed
- The `.planet` format identifier is now `planetgen.planet`; files with
  `plangen3.planet` still load.
