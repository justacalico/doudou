#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
SCRIPT="$REPO_ROOT/scripts/build-release-notes.sh"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }

cat > "$TMP/CHANGELOG.md" <<'EOF_CHANGELOG'
# Changelog

- - -
## v24.0.1 - 2026-12-29
#### Bug Fixes
- 修复更新检查 - (abc1234) - maintainer
- 修复发布说明 - (def5678) - maintainer

- - -

## 24.0.0

- Old entry.
EOF_CHANGELOG

bash "$SCRIPT" v24.0.1 "$TMP/CHANGELOG.md" "$TMP/notes.md"
grep -q '^## Doudou v24.0.1$' "$TMP/notes.md" || fail "release heading missing"
grep -q '^#### Bug Fixes$' "$TMP/notes.md" || fail "changelog group missing"
grep -q '^- 修复更新检查' "$TMP/notes.md" || fail "first changelog entry missing"
grep -q '^- 修复发布说明' "$TMP/notes.md" || fail "second changelog entry missing"
grep -q '^### Artifacts$' "$TMP/notes.md" || fail "artifact section missing"
grep -q '^### Verification$' "$TMP/notes.md" || fail "verification section missing"
grep -q '^- Server Linux: x86_64 + aarch64 zip$' "$TMP/notes.md" || fail "server linux artifact entry missing"
grep -q '^- Server Windows: x86_64 + aarch64 zip$' "$TMP/notes.md" || fail "server windows artifact entry missing"
grep -q '^- Server macOS: x86_64 + aarch64 zip$' "$TMP/notes.md" || fail "server macos artifact entry missing"
grep -q '^`docker pull registry.gitlab.com/openlyst/doudou/doudou-server:v24.0.1`$' "$TMP/notes.md" || fail "docker pull command missing"
grep -q '^The server image supports linux/amd64 and linux/arm64\.$' "$TMP/notes.md" || fail "docker platform note missing"
if grep -q 'Old entry' "$TMP/notes.md"; then
  fail "next changelog section leaked into notes"
fi

cat > "$TMP/CHANGELOG.md" <<'EOF_CHANGELOG'
# Changelog

## 24.0.0

- Legacy entry.
EOF_CHANGELOG
bash "$SCRIPT" v24.0.0 "$TMP/CHANGELOG.md" "$TMP/legacy.md"
grep -q '^- Legacy entry\.$' "$TMP/legacy.md" || fail "legacy section missing"

if bash "$SCRIPT" v99.0.0 "$TMP/CHANGELOG.md" "$TMP/missing.md" >/dev/null 2>&1; then
  fail "missing changelog section should fail"
fi

echo "All build-release-notes tests passed"
