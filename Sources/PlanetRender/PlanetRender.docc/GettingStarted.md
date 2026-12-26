# Getting started

Add PlanetKit, show a system and a planet, and drive any renderer through
one contract.

## Add the package

Before 1.0 a minor release may break source, so pin the minor version:

```swift
.package(url: "https://github.com/henriok/PlanetKit.git", .upToNextMinor(from: "0.31.0"))
```

Patch releases never break source. Breaking changes in a minor release are
listed in the changelog with a migration note. From 1.0, PlanetKit follows
Semantic Versioning.

## Show a system and a planet

```swift
import PlanetCore
import PlanetRender

let system = PlanetSystem(name: "Example", starTemperatureK: 5200, bodies: [
    SystemBody(spec: .preset(FABCode("FAC")!, seed: 0x61), orbitAU: 1.1)
])
let systemView = try SystemRenderer(device: device, system: system)
systemView.showHabitableZone = true
try systemView.configure(view: mtkView)

let planetView = try PlanetRenderer(device: device, spec: system.bodies[0].spec)
try planetView.configure(view: otherMTKView)
```

`PlanetSystem.sol`, `.plutoCharon`, `.gaiaBH1`, `.velaPulsar`, `.hlTauri`
and other ready-made systems are useful for testing.

## One contract for every renderer

All eight renderers conform to ``PlanetKitRenderer``:

| Step | Call |
|---|---|
| Create | `try XRenderer(device:)` (planet and system also take the spec or system) |
| `MTKView` mode | `try r.configure(view:)`; the renderer advances its own clock |
| Host mode | `try r.prepareHost(format:)` once, then per frame `try r.encode(into:pass:size:options:)` and `r.advance(dt:)` |
| Clock | `r.time` in display seconds |
| Quality | `r.quality`: ``RenderQuality/battery``, ``RenderQuality/balanced``, ``RenderQuality/high`` (default), ``RenderQuality/ultra`` |
| Look | `r.presentation` (exposure, bloom; never stored in documents) |
| Frame rate | `r.fps` in the renderer's own view |
| Capture | `try r.capture(width:height:)` returns an 8-bit sRGB `CGImage` |

```swift
func show(_ r: any PlanetKitRenderer, in view: MTKView, onBattery: Bool) throws {
    r.quality = onBattery ? .battery : .high
    try r.configure(view: view)
}
```

## Host mode

An app that owns the frame (its own sky behind, labels on top, one command
buffer) skips `configure(view:)` and drives the renderer itself:

```swift
try planetView.prepareHost(format: RenderTargetFormat(color: .bgra8Unorm_srgb,
                                                      depth: .depth32Float, sampleCount: 4))
// Each frame:
pass.colorAttachments[0].loadAction = .load      // keep what the host drew
try planetView.encode(into: cmd, pass: pass, size: size)
cmd.present(drawable); cmd.commit()
planetView.advance(dt: paused ? 0 : dt)
```

Depth is reversed-Z: PlanetKit clears it to 0 and tests with `greater`.
``HostFrameOptions`` chooses whether PlanetKit draws its star field and
whether it tone maps or hands over linear HDR.

## Enums that grow

New cases may be added to enums such as `StellarStage` or `Nebula.Shape` in
minor releases. Switch over them with `@unknown default`, or show their
`displayName` instead of switching.
