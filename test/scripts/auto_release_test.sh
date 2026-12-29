#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
SCRIPT="$REPO_ROOT/scripts/auto-release.sh"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }

mkdir -p "$TMP/bin"

cat > "$TMP/bin/cog" <<'EOF_COG'
#!/usr/bin/env bash
if [ "$FAKE_COG_MODE" = "none" ]; then
  exit 1
fi
if [ "$1" = "bump" ] && [ "${2:-}" = "--dry-run" ]; then
  echo "v24.0.1"
  exit 0
fi
if [ "$1" = "bump" ]; then
  echo "bump" >> "$FAKE_CALLS"
  exit 0
fi
exit 1
EOF_COG

cat > "$TMP/bin/git" <<'EOF_GIT'
#!/usr/bin/env bash
printf 'git %s\n' "$*" >> "$FAKE_CALLS"
if [ "$1" = "tag" ] && [ "$2" = "--points-at" ]; then
  if [ "$FAKE_GIT_TAG" = "missing" ]; then
    exit 0
  fi
  echo "v24.0.1"
fi
exit 0
EOF_GIT
chmod +x "$TMP/bin/cog" "$TMP/bin/git"

run_auto() {
  (
    export PATH="$TMP/bin:$PATH"
    export FAKE_CALLS="$TMP/calls"
    rm -f "$FAKE_CALLS"
    "$@"
  )
}

out=$(run_auto env FAKE_COG_MODE=bump FAKE_GIT_TAG=present bash "$SCRIPT")
printf '%s\n' "$out" | grep -q 'Released v24.0.1' || fail "release output missing: $out"
grep -q '^git push -o ci.skip origin HEAD:main$' "$TMP/calls" || fail "bump commit was not pushed with ci.skip"
grep -q '^git push origin v24.0.1$' "$TMP/calls" || fail "release tag was not pushed"
grep -q '^bump$' "$TMP/calls" || fail "cog bump did not run"

out=$(run_auto env FAKE_COG_MODE=none FAKE_GIT_TAG=present bash "$SCRIPT")
printf '%s\n' "$out" | grep -q 'No version bump required' || fail "no bump output missing: $out"
if grep -q '^bump$' "$TMP/calls" 2>/dev/null; then
  fail "cog bump ran when no version was needed"
fi

set +e
out=$(run_auto env FAKE_COG_MODE=bump FAKE_GIT_TAG=missing bash "$SCRIPT" 2>&1)
status=$?
set -e
[ "$status" -ne 0 ] || fail "missing tag should fail"
printf '%s\n' "$out" | grep -q 'did not create a tag' || fail "missing tag error absent: $out"

echo "All auto-release tests passed"
