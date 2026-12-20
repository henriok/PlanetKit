# History

How PlanetKit came to be and how it grew. For the precise change list per
release see [CHANGELOG.md](../CHANGELOG.md); the current state is described
in the [README](../README.md) and [ASTRONOMY.md](ASTRONOMY.md).

## Origins

PlanetKit began inside **PlanGen3**, a Mac app for designing planets from a
FAB code, built in phases during December 2026: a geometry-only Metal
renderer, the FAB rules and catalogue, the versioned `.planet` format,
plate tectonics, giants, oceans, night side and cities, and protoplanets.

In 0.1.0 the rendering and data code moved out of PlanGen3 into this
standalone Swift package, with its history, so that the planet editor
(now **PlanetGen**) and **Galaxy Simulator** could share one renderer. The
tags `v0.2.0`–`v0.4.0` are inherited from PlanGen3: they mark app releases,
have no `Package.swift` and are not PlanetKit package versions. The package
starts at 0.5.0 for dependants. Files written by PlanGen3
(`"format": "plangen3.planet"`) still load.

## Milestones

| Version | Highlights |
| --- | --- |
| 0.1 | Standalone package: PlanetCore, PlanetGen, PlanetRender, `SystemRenderer` |
| 0.5 | Host mode (render into the host's frame), non-blocking planet setup, cached summaries, Mercury and Uranus |
| 0.6 | One render contract for PlanetKit, PlanetGen and Galaxy Simulator; canonical seeds; `PlanetForge` moved from Galaxy Simulator's SystemForge; shared `GeoCoordinate` convention; prograde orbits |
| 0.7 | Surface view: standing on the ground under a physical sky |
| 0.8 | HDR pipeline with occlusion-aware bloom; moons and binary pairs (`.planetsystem` version 2); shared stellar model |
| 0.9 | `BlackHoleRenderer`: Schwarzschild ray tracing, accretion disk, companions |
| 0.10 | Black holes in `.planetsystem` files (version 3), host sky lensing, eccentric companions |
| 0.11 | Accretion disk coupled to the companion (Roche-lobe overflow, stream, hot spot); `StarSurfaceRenderer` close-up stars |
| 0.12 | Asteroid belts, Kuiper belts and debris disks; the habitable zone |
| 0.13 | Variable stars and drawn eclipsing companions |

## File format versions

| `.planetsystem` version | Since | Adds |
| --- | --- | --- |
| 1 | 0.5 | Star and bodies; later, additive keys such as `belts` and `variability` (0.12–0.13) |
| 2 | 0.8 | Moons, barycentres and binary pairs |
| 3 | 0.10 | `blackHole` |

Files from 0.5.x have no body ids; readers fall back to the slug of the
name. Before 0.8.0 Sol's star id was `"sun"`; only `"Sol"` is treated as
Sol now.

## Black hole proposal

The black hole work started from a proposal driven by Galaxy Simulator's
`black-holes` star pack (Gaia DR4 dormant binaries and nearby X-ray
systems, where each catalogue entry is the visible companion). It was
planned in four phases: shadow, accretion disk, lensing of the sky, and a
shared contract in `PlanetCore`. All four shipped in 0.9–0.11. The pack
fields Galaxy Simulator maps onto `PlanetSystem.blackHole` are
`colony_class` (`Dormant black hole` or `X-ray black hole`), `description`
and `affiliation`.

References: Gaia Collaboration, Mazeh et al. 2026, arXiv:2612.04279
(26 dormant black holes in DR4); ESA Cosmos, Gaia DR4 black holes.

## Performance notes

GPU time at 2560×1600 on Apple Silicon (release build, converged view),
measured when the HDR pipeline replaced per-shader tone mapping in 0.8:

| Shot | 0.7 (per-shader tone map) | HDR, bloom off | HDR, bloom low | HDR, bloom high |
| --- | --- | --- | --- | --- |
| Planet in orbit (`A1-FAC-orbit`) | 10.3 ms | 9.2 ms | 9.7 ms | 9.7 ms |
| Ringed giant (`B3-SFA-rings`) | 4.9 ms | 4.0 ms | 4.6 ms | 4.4 ms |
