# Releasing PlanetKit

1. Run `swift test` on `main`; all tests must pass. `GoldenImageTests`
   compares every reference scene (`ReferenceScene.all`) with its golden in
   `Tests/PlanetRenderTests/Golden`. After an intended visual change, run
   `RECORD_GOLDEN=1 swift test --filter GoldenImageTests`, look at the
   changed PNGs in the diff and commit them with the change. Failures leave
   expected, actual and a ΔE heat map in `builds/golden-diff/`.
   For the release notes, `GALLERY=1 swift run -c release planet-shots
   builds/gallery 640 400` renders every scene into `builds/gallery/index.html`
   and flags the ones that differ from the goldens.
2. **Public API:** `scripts/local-ci.sh` fails when the public API differs
   from `docs/api/*.txt` (#130). After an intended API change, run
   `scripts/api-listing.py` and commit the updated listing with the change, so
   the diff shows exactly what hosts gain or lose. Tuning and profiling knobs
   go behind `@_spi(Diagnostics)` and are not part of the stable API.
3. **Summary cache version:** if anything changed how planets look in the
   system view (summary shaders in `Sources/PlanetRender/Shaders`, colour or
   preset values in `PlanetCore`, `PlanetCompute`, `SummaryBuilder`) or the
   summary binary layout, bump `PlanetSummary.cacheVersion`. Otherwise hosts
   keep showing cached images of the old look. Mention the bump in the
   changelog.
4. Move the `[Unreleased]` entries in `CHANGELOG.md` to a new version section
   (Semantic Versioning: breaking API change = major, new API = minor,
   fixes = patch).
5. Merge to `main` with a merge commit, then tag `vX.Y.Z` and push the tag.
6. Tell the consumers (PlanetGen, Galaxy Simulator) via a GitHub issue or
   comment in their repositories, including any cache version bump.
