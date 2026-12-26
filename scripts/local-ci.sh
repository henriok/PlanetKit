#!/bin/sh
# Local CI: the same steps as .github/workflows/tests.yml, on this Mac.
#
#   scripts/local-ci.sh            # test HEAD
#   scripts/local-ci.sh --report   # also post the result as a comment on the open PR
#
# Tests a clean checkout of the committed HEAD (uncommitted changes are not
# included), so the result matches what GitHub would test.
# Reporting posts a PR comment with the result and needs a GitHub token: run
# it via `op run --env-file=github.env -- scripts/local-ci.sh --report`.
set -eu

root=$(git rev-parse --show-toplevel)
sha=$(git -C "$root" rev-parse HEAD)
dir=$(mktemp -d "${TMPDIR:-/tmp}/planetkit-ci.XXXXXX")
log="$dir.log"
trap 'git -C "$root" worktree remove --force "$dir" >/dev/null 2>&1 || rm -rf "$dir"' EXIT

git -C "$root" worktree add --detach -q "$dir" "$sha"
# Reuse the main build cache so a run takes minutes, not a full rebuild.
[ -d "$root/.build" ] && cp -Rc "$root/.build" "$dir/.build" 2>/dev/null || true

echo "local-ci: testing ${sha} (log: $log)"
status=success
( cd "$dir" && swift build --build-tests && swift test --skip-build ) >"$log" 2>&1 || status=failure
grep -E "Test run with|recorded an issue|error:" "$log" | tail -20 || true
# Public API (#130): any change must be deliberate and committed in docs/api/.
( cd "$dir" && python3 scripts/api-listing.py --check ) >>"$log" 2>&1 || status=failure
grep -E "^api-listing:" "$log" | tail -20 || true
# Doc comments (#136): no new undocumented public symbol; DocC builds without warnings.
( cd "$dir" && python3 scripts/doc-coverage.py --check && scripts/docs.sh --check ) >>"$log" 2>&1 || status=failure
grep -E "^(doc-coverage|docs):" "$log" | tail -20 || true
# No force-unwrapped Metal allocations (#133): use the throwing helpers in
# Sources/PlanetRender/RenderError.swift instead.
if grep -rnE 'make(CommandQueue|Buffer|DepthStencilState|Texture|Function|Library)\(.*\)!' "$dir/Sources" --include='*.swift'; then
  echo "lint: force-unwrapped Metal allocation in Sources (see RenderError.swift)"
  status=failure
fi
echo "local-ci: $status"

if [ "${1:-}" = "--report" ]; then
  host=$(scutil --get ComputerName 2>/dev/null || hostname)
  summary=$(grep -E "Test run with" "$log" | sed 's/^[^T]*//' | tr '\n' ' ')
  pr=$(gh pr list -R henriok/PlanetKit --search "$sha" --state open --json number --jq '.[0].number' 2>/dev/null || true)
  if [ -n "$pr" ]; then
    gh pr comment "$pr" -R henriok/PlanetKit --body "**local-ci: $status** for \`$sha\` on $host. $summary" >/dev/null
    echo "local-ci: reported $status on PR #$pr"
  else
    echo "local-ci: no open PR for $sha, nothing reported"
  fi
fi
[ "$status" = success ]
