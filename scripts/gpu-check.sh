#!/bin/sh
# Runs the test suite, golden images included, on a second Mac over SSH (#134).
#
#   scripts/gpu-check.sh user@m2pro.local            # all tests
#   scripts/gpu-check.sh user@m2pro.local --golden   # golden images only
#
# Copies the committed HEAD (no uncommitted changes) to ~/PlanetKit-gpu-check
# on the remote Mac, runs the tests there and fetches any golden diffs to
# builds/gpu-check/<gpu>/. The remote Mac needs Remote Login and Xcode.
set -eu

host=${1:?usage: scripts/gpu-check.sh user@host [--golden]}
filter=""
[ "${2:-}" = "--golden" ] && filter="--filter GoldenImageTests"

root=$(git rev-parse --show-toplevel)
sha=$(git -C "$root" rev-parse --short HEAD)
remote='~/PlanetKit-gpu-check'

gpu=$(ssh "$host" "system_profiler SPDisplaysDataType | awk -F': ' '/Chipset Model/ {print \$2; exit}'")
slug=$(echo "$gpu" | tr ' ' '-' | tr -cd '[:alnum:]-')
out="$root/builds/gpu-check/$slug"
rm -rf "$out" && mkdir -p "$out"
echo "gpu-check: $sha on $host ($gpu)"

# Fresh source tree each run; the remote .build cache is kept between runs.
ssh "$host" "mkdir -p $remote && cd $remote && find . -mindepth 1 -maxdepth 1 ! -name .build -exec rm -rf {} +"
git -C "$root" archive HEAD | ssh "$host" "tar -x -C $remote"

status=0
ssh "$host" "cd $remote && swift build --build-tests && swift test --skip-build $filter" >"$out/test.log" 2>&1 || status=1
grep -E "Test run with|recorded an issue|error:|Golden mismatches|: ΔE" "$out/test.log" | tail -40 || true

scp -rq "$host:$remote/builds/golden-diff" "$out/" 2>/dev/null && echo "gpu-check: golden diffs in $out/golden-diff"
echo "gpu-check: $([ $status = 0 ] && echo success || echo failure) (log: $out/test.log)"
exit $status
