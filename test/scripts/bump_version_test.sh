#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
SCRIPT="$REPO_ROOT/scripts/bump-version.sh"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }

cd "$TMP"
mkdir -p server
cat > server/Cargo.toml <<'EOF_CARGO'
[package]
name = "doudou-server"
version = "24.0.0"
EOF_CARGO
cat > server/Cargo.lock <<'EOF_LOCK'
[[package]]
name = "doudou-server"
version = "24.0.0"
EOF_LOCK

assert_server_version() {
  grep -q "^version = \"$1\"$" server/Cargo.toml || fail "server Cargo.toml version is not $1"
  grep -A1 '^name = "doudou-server"$' server/Cargo.lock | grep -q "^version = \"$1\"$" || fail "server Cargo.lock version is not $1"
}

printf 'name: doudou\nversion: 24.0.0\n' > pubspec.yaml
bash "$SCRIPT" 24.0.1
grep -q '^version: 24.0.1+1$' pubspec.yaml || fail "plain version did not gain build 1"
assert_server_version 24.0.1

printf 'name: doudou\nversion: 24.0.0+41\n' > pubspec.yaml
bash "$SCRIPT" 24.1.0
grep -q '^version: 24.1.0+42$' pubspec.yaml || fail "build number did not increment"
assert_server_version 24.1.0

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

mkdir -p missing-server
cd missing-server
printf 'name: doudou\nversion: 24.0.0+4\n' > pubspec.yaml
set +e
missing_out=$(bash "$SCRIPT" 24.1.0 2>&1)
missing_status=$?
set -e
[ "$missing_status" -ne 0 ] || fail "missing server files should fail"
printf '%s\n' "$missing_out" | grep -q 'server/Cargo.toml and server/Cargo.lock are required' || fail "missing server error absent: $missing_out"
grep -q '^version: 24.0.0+4$' pubspec.yaml || fail "pubspec changed when server files were missing"
cd ..

echo "All bump-version tests passed"
