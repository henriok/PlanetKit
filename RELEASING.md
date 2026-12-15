# Releasing PlanetKit

1. Run `swift test` on `main`; all tests must pass.
2. **Summary cache version:** if anything changed how planets look in the
   system view (summary shaders in `Sources/PlanetRender/Shaders`, colour or
   preset values in `PlanetCore`, `PlanetCompute`, `SummaryBuilder`) or the
   summary binary layout, bump `PlanetSummary.cacheVersion`. Otherwise hosts
   keep showing cached images of the old look. Mention the bump in the
   changelog.
3. Move the `[Unreleased]` entries in `CHANGELOG.md` to a new version section
   (Semantic Versioning: breaking API change = major, new API = minor,
   fixes = patch).
4. Merge to `main` with a merge commit, then tag `vX.Y.Z` and push the tag.
5. Tell the consumers (PlanetGen, Galaxy Simulator) via a GitHub issue or
   comment in their repositories, including any cache version bump.
