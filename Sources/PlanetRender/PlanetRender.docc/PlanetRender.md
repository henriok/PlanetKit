# ``PlanetRender``

Metal renderers for planets, planetary systems, stars and exotic objects.

## Overview

Every renderer draws values from `PlanetCore` and follows one contract,
``PlanetKitRenderer``: let it drive an `MTKView`, or encode it into your own
frame in host mode; set ``RenderQuality`` and ``PresentationSettings``; move
its clock with `advance(dt:)`; capture a `CGImage` offscreen.

Start with <doc:GettingStarted>.

## Topics

### Essentials

- <doc:GettingStarted>
- ``PlanetKitRenderer``
- ``RenderQuality``
- ``PresentationSettings``
- ``RenderError``

### Renderers

- ``PlanetRenderer``
- ``SystemRenderer``
- ``StarSurfaceRenderer``
- ``BlackHoleRenderer``
- ``NeutronStarRenderer``
- ``CloseBinaryRenderer``
- ``NebulaRenderer``
- ``ProtoplanetaryDiskRenderer``

### Host mode

- ``RenderTargetFormat``
- ``HostFrameOptions``
- ``HDROutput``
- ``CameraMatrices``
- ``SkyState``

### Cameras

- ``OrbitCamera``
- ``SurfaceCamera``
- ``SystemCamera``
- ``SystemFocus``
- ``StarCamera``
- ``BlackHoleCamera``
- ``NeutronStarCamera``

### Stars and black holes

- ``StarRenderStyle``
- ``BlackHolePhysics``
- ``BlackHoleSystemPreset``
- ``BlackHoleCompanionConfig``

### Summaries, previews and fields

- ``SummaryBuilder``
- ``SummaryOptions``
- ``PlanetSummary``
- ``DocumentSnapshot``
- ``GlobalFields``
- ``RenderPass``
