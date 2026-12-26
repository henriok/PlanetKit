#!/bin/sh
# Runs the test suite, golden images included, on this Mac and packs the
# results for review on another (#134: golden images on a second GPU).
#
#   git clone https://github.com/henriok/PlanetKit.git && cd PlanetKit
#   git checkout gpu-check            # or the branch you were asked to test
#   scripts/gpu-check.sh              # all tests (about 10 minutes)
#   scripts/gpu-check.sh --golden     # golden images only (a minute or two)
#
# Writes builds/gpu-check-<chip>-<commit>.zip with the test log, per-scene
# ΔE metrics (golden.tsv), the diff images of failing scenes and the
# machine's GPU details. Bring that one file back; nothing is uploaded.
set -u

root=$(git rev-parse --show-toplevel)
cd "$root"
sha=$(git rev-parse --short HEAD)
chip=$(sysctl -n machdep.cpu.brand_string | sed 's/^Apple //' | tr ' ' '-' | tr -cd '[:alnum:]-')
name="gpu-check-$chip-$sha"
out="$root/builds/$name"
rm -rf "$out" "$root/builds/golden-diff" && mkdir -p "$out"

filter=""
[ "${1:-}" = "--golden" ] && filter="--filter GoldenImageTests"

{
  echo "commit: $(git rev-parse HEAD) ($(git rev-parse --abbrev-ref HEAD))"
  echo "dirty: $(git status --porcelain | wc -l | tr -d ' ') changed files"
  sw_vers
  xcrun swift --version 2>&1 | head -1
  system_profiler SPDisplaysDataType | grep -E "Chipset Model|Total Number of Cores|Metal"
} >"$out/machine.txt" 2>&1
cat "$out/machine.txt"

echo "gpu-check: building and testing $sha on $chip ..."
status=success
swift build --build-tests >"$out/test.log" 2>&1 &&
  GOLDEN_REPORT="$out/golden.tsv" swift test --skip-build $filter >>"$out/test.log" 2>&1 || status=failure
grep -E "Test run with|recorded an issue|error:" "$out/test.log" | tail -20

[ -d builds/golden-diff ] && cp -R builds/golden-diff "$out/"
[ -f "$out/golden.tsv" ] && column -t -s "$(printf '\t')" "$out/golden.tsv"

(cd builds && rm -f "$name.zip" && zip -qr "$name.zip" "$name")
echo "gpu-check: $status"
echo "gpu-check: send back builds/$name.zip"
