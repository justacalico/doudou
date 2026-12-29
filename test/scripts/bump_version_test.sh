#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
SCRIPT="$REPO_ROOT/scripts/bump-version.sh"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }

cd "$TMP"
printf 'name: doudou\nversion: 24.0.0\n' > pubspec.yaml
bash "$SCRIPT" 24.0.1
grep -q '^version: 24.0.1+1$' pubspec.yaml || fail "plain version did not gain build 1"

printf 'name: doudou\nversion: 24.0.0+41\n' > pubspec.yaml
bash "$SCRIPT" 24.1.0
grep -q '^version: 24.1.0+42$' pubspec.yaml || fail "build number did not increment"

printf 'name: doudou\nversion: 24.0.0+abc\n' > pubspec.yaml
if bash "$SCRIPT" 24.1.0 >/dev/null 2>&1; then
  fail "non numeric build number should fail"
fi
grep -q '^version: 24.0.0+abc$' pubspec.yaml || fail "file changed after invalid build number"

printf 'name: doudou\nversion: 24.0.0+4\n' > pubspec.yaml
if bash "$SCRIPT" v24.1.0 >/dev/null 2>&1; then
  fail "prefixed version should fail"
fi
if bash "$SCRIPT" >/dev/null 2>&1; then
  fail "missing version should fail"
fi
grep -q '^version: 24.0.0+4$' pubspec.yaml || fail "file changed after invalid version"

echo "All bump-version tests passed"
