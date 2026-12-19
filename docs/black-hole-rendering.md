# Black hole rendering (proposal)

Galaxy Simulator now ships a `black-holes` star pack with Gaia DR4 dormant binaries and nearby X-ray systems. Each catalogue entry is the **optically visible companion**; the black hole itself is dark. PlanetKit should render the pair in system view.

## Goals

1. **System layout** — Two-body orbit from pack metadata (period, eccentricity, masses). BH at barycenter focus; companion on Keplerian orbit (exact ephemeris can wait; circular or eccentric ring is fine for v1).
2. **Black hole body** — New `StellarStage.blackHole` (or compact `BodyKind.blackHole`) with:
   - Schwarzschild radius \(R_s = 2GM/c^2\) scaled for visualization (not 1:1 AU; use a minimum screen size like we do for stars).
   - **Photon sphere / shadow** — dark disk with optional thin luminous ring (lensing at 1.5 \(R_s\)).
   - **Accretion disk** — optional thin disk for X-ray systems (`X-ray black hole` tag); absent or extremely faint for dormant (`Dormant black hole`).
3. **Gravitational lensing** — Post-process or shader distortion of background star field behind the BH (can be exaggerated for education, as in ESA Gaia Sky visuals).
4. **Companion star** — Reuse existing stellar radiative model; white dwarfs and sdB already classified via `StellarStage.whiteDwarf` / spectra.

## Data contract (Galaxy Simulator → PlanetKit)

From the `black-holes` pack world fields on the companion:

| Field | Meaning |
| --- | --- |
| `colony_class` | `Dormant black hole` or `X-ray black hole` |
| `description` | Human text with \(M_\mathrm{BH}\), period, companion type |
| `affiliation` | `Gaia DR4 (vilande)` vs `Röntgendubbelstjärna` |

Suggested `PlanetSystem` extension:

- `companion` — existing star body (catalog Teff, radius).
- `blackHole` — mass in \(M_\odot\), disk state (`dormant` / `accreting`), optional X-ray tint for accretion.

Galaxy Simulator bridge: when `colony_class` is a black-hole tag, `ensureSystem` already uses `starOnly` (no forged planets). Next step: pass pack metadata into a dedicated `StarSystem.blackHoleBinary(...)` factory.

## Phasing

| Phase | Deliverable |
| --- | --- |
| A | `StellarStage.blackHole`, shadow mesh, no disk |
| B | Accretion disk material, X-ray vs dormant variants |
| C | Weak lensing on sky backdrop in `SystemRenderer` |
| D | Shared contract in `PlanetCore` fixtures + Galaxy Simulator 0.13+ |

## Status (PlanetKit, unreleased)

`BlackHoleRenderer` now covers phases A–C as a standalone renderer (not yet
inside `SystemRenderer`):

- Schwarzschild null geodesics integrated per pixel
  (\(\ddot{\mathbf{x}} = -\tfrac{3}{2} R_s h^2 \mathbf{x}/r^5\)), so the
  photon sphere, shadow and lensed star field follow from the metric itself.
- Novikov–Thorne thin disk with gravitational and Doppler shift (g⁴), toggled
  by `showAccretionDisk`.
- Companion star (`BlackHoleCompanionConfig`), lensed along the bent ray;
  presets for dormant (Gaia BH1), wind-fed (Cyg X-1) and Roche-lobe overflow
  systems.

What remains of phase D is on the Galaxy Simulator side: mapping the
`black-holes` pack fields above onto `PlanetSystem.blackHole`
(`BlackHoleSystem`, `.planetsystem` version 3, see `PLANET_FORMAT.md`).
Showing holes inside `SystemRenderer` will need a minimum screen size: a
10 M☉ horizon is about 30 km, far below a pixel at system scale.

## References

- Gaia Collaboration, Mazeh et al. 2026 — arXiv:2612.04279 (26 dormant BHs in DR4).
- ESA Cosmos: Gaia DR4 black holes (Gaia BH21 at ~650 ly).