# PlanetKit

Procedural planets for macOS and Metal, shared by
[PlanetGen](https://github.com/henriok/PlanetGen) (the planet editor) and the
galaxy simulator. A planet is fully described by its data, mainly a FAB code
and a seed; everything else is computed by procedural shaders, so the same
`.planet` file renders the same planet in every app that uses PlanetKit.

Requires macOS 15 or later on Apple Silicon (Metal 3.2), Swift 6.

## Libraries

| Library | What it does | Depends on |
| --- | --- | --- |
| `PlanetCore` | FAB classification (codes, rules, findings), `PlanetSpec`, the versioned `.planet` format (`PlanetDocument`), the catalogue (Sol, protoplanets, plus bodies apps register at runtime) and `PlanetSystem` | Foundation |
| `PlanetGen` | Global layer on the CPU: erosion, rivers, climate, biomes, settlements | `PlanetCore` |
| `PlanetRender` | `PlanetRenderer` (one planet, orbit to low flight), `SystemRenderer` (a star and its planets), `PlanetSummary`, maps and offscreen capture | Metal |

## Use

```swift
// Package.swift
.package(url: "https://github.com/henriok/PlanetKit.git", from: "0.1.0")
```

```swift
import PlanetCore
import PlanetRender

let system = PlanetSystem(name: "Example", starTemperatureK: 5200, bodies: [
    SystemBody(spec: .preset(FABCode("FAC")!, seed: 0x61), orbitAU: 1.1)
])
let systemView = try SystemRenderer(device: device, system: system)
try systemView.configure(view: mtkView)                       // a star and its planets

let planetView = try PlanetRenderer(device: device, spec: system.bodies[0].spec)
try planetView.configure(view: otherMTKView)                  // one planet, up close
```

## The `.planet` format

```json
{ "format": "planetgen.planet", "version": 1, "spec": { "fab": "FAC", "seed": 24301 } }
```

Readers accept every version up to the current one; missing fields take the
FAB preset's value and unknown fields are ignored. Files written by PlanGen3
(`"format": "plangen3.planet"`) still load.

## Tests

```sh
swift test
```

The render tests need a Metal device.

## GitHub access

Maintenance commands load the GitHub token from 1Password; see
`github.env.example`:

```sh
op run --env-file=github.env -- gh issue list --repo henriok/PlanetKit
```
