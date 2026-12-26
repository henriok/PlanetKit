#!/bin/sh
# Builds the DocC API reference for each library product (#136).
#
#   scripts/docs.sh             # build into builds/docc/<Module>.doccarchive
#   scripts/docs.sh --check     # also fail on any DocC warning (local CI)
#
# Uses the Swift symbol graphs, so only public, non-SPI API is documented.
set -eu

root=$(git rev-parse --show-toplevel)
cd "$root"
out="$root/builds/docc"
graphs="$root/.build/out/symbolgraph"
swift package dump-symbol-graph --minimum-access-level public >/dev/null

status=0
for m in PlanetCore PlanetForge PlanetRender; do
  dir="$out/graphs/$m"
  rm -rf "$dir" && mkdir -p "$dir"
  # The module's own graph plus its extensions of other modules (Module@Other).
  cp "$graphs/$m.symbols.json" "$dir/"
  for f in "$graphs/$m@"*.symbols.json; do [ -e "$f" ] && cp "$f" "$dir/"; done
  log="$out/$m.log"
  xcrun docc convert "Sources/$m/$m.docc" \
    --additional-symbol-graph-dir "$dir" \
    --fallback-display-name "$m" --fallback-bundle-identifier "com.henriok.$m" \
    --output-dir "$out/$m.doccarchive" >"$log" 2>&1 || status=1
  n=$(grep -c "warning:" "$log" || true)
  echo "docs: $m, $n warnings ($log)"
  [ "${1:-}" = "--check" ] && [ "$n" -gt 0 ] && status=1
done
exit $status
