# Changelog

All notable changes to PlanetKit are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and the project uses
[Semantic Versioning](https://semver.org/).

## [Unreleased]

### Added
- `PlanetSpec.preset(_:seed:civilisation:)`: `civilisation: false` gives a
  planet with life but no cities, roads or night lights.
  `applyCivilisationDefaults()` applies the B-code civilisation separately (#3).

## [0.1.0] – 2026-12-14

### Added
- First standalone release, moved out of PlanGen3 with its history.
- PlanetCore, PlanetGen and PlanetRender, including `PlanetSummary`,
  `PlanetSystem` and `SystemRenderer`.

### Changed
- The `.planet` format identifier is now `planetgen.planet`; files with
  `plangen3.planet` still load.
