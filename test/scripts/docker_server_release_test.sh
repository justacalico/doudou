#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
BUILD_SCRIPT="$ROOT/scripts/build-docker-server.sh"
MANIFEST_SCRIPT="$ROOT/scripts/publish-docker-server-manifest.sh"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }

mkdir -p "$TMP/bin" "$TMP/home"

cat > "$TMP/bin/executor" <<'EOF_EXECUTOR'
#!/usr/bin/env bash
printf 'call\n' >> "$KANIKO_CALLS"
printf '[%s]\n' "$@" >> "$KANIKO_CALLS"
EOF_EXECUTOR
chmod +x "$TMP/bin/executor"

export KANIKO_CALLS="$TMP/kaniko-calls"
export CI_REGISTRY=registry.example
export CI_REGISTRY_USER='ci-user'
export CI_REGISTRY_PASSWORD='pa"ss\word'
export CI_REGISTRY_IMAGE=registry.example/openlyst/doudou
export CI_COMMIT_TAG=v24.4.0
export CI_PROJECT_DIR=/repo
export KANIKO_CONFIG_DIR="$TMP/kaniko"
export KANIKO_EXECUTOR="$TMP/bin/executor"

bash "$BUILD_SCRIPT" > "$TMP/build-out"

cat > "$TMP/kaniko-expected" <<'EOF_EXPECTED'
call
[--context]
[/repo]
[--dockerfile]
[Dockerfile.server]
[--custom-platform]
[linux/amd64]
[--build-arg]
[SERVER_TARGET=x86_64-unknown-linux-gnu]
[--destination]
[registry.example/openlyst/doudou/doudou-server:v24.4.0-amd64]
[--destination]
[registry.example/openlyst/doudou/doudou-server:latest-amd64]
call
[--context]
[/repo]
[--dockerfile]
[Dockerfile.server]
[--custom-platform]
[linux/arm64]
[--build-arg]
[SERVER_TARGET=aarch64-unknown-linux-gnu]
[--destination]
[registry.example/openlyst/doudou/doudou-server:v24.4.0-arm64]
[--destination]
[registry.example/openlyst/doudou/doudou-server:latest-arm64]
EOF_EXPECTED

cmp "$TMP/kaniko-expected" "$KANIKO_CALLS" || fail "kaniko invocations differ"
[ "$(stat -c %a "$KANIKO_CONFIG_DIR/config.json")" = "600" ] || fail "kaniko docker config is not private"
python3 - "$KANIKO_CONFIG_DIR/config.json" <<'PY_AUTH'
import json, sys
with open(sys.argv[1], encoding='utf-8') as handle:
    auth = json.load(handle)['auths']['registry.example']
assert auth == {'username': 'ci-user', 'password': 'pa"ss\\word'}, auth
PY_AUTH

echo "ok docker build script"

cat > "$TMP/bin/crane" <<'EOF_CRANE'
#!/usr/bin/env bash
if [ "$1" = "index" ]; then
  printf 'call\n' >> "$CRANE_CALLS"
  printf '[%s]\n' "$@" >> "$CRANE_CALLS"
  exit 0
fi
if [ "$1" = "manifest" ]; then
  if [ "${CRANE_MISSING_ARM:-}" = "1" ]; then
    printf '%s\n' '{"manifests":[{"platform":{"architecture":"amd64","os":"linux"}}]}'
  else
    printf '%s\n' '{"manifests":[{"platform":{"architecture":"amd64","os":"linux"}},{"platform":{"architecture":"arm64","os":"linux"}}]}'
  fi
  exit 0
fi
exit 1
EOF_CRANE
chmod +x "$TMP/bin/crane"

export PATH="$TMP/bin:$PATH"
export HOME="$TMP/home"
export CRANE_CALLS="$TMP/crane-calls"

bash "$MANIFEST_SCRIPT" > "$TMP/manifest-out"
grep -q 'Published multi-arch registry.example/openlyst/doudou/doudou-server:v24.4.0' "$TMP/manifest-out" || fail "manifest success output missing"
grep -Fq '[registry.example/openlyst/doudou/doudou-server:v24.4.0-amd64]' "$CRANE_CALLS" || fail "amd64 image missing from index"
grep -Fq '[registry.example/openlyst/doudou/doudou-server:v24.4.0-arm64]' "$CRANE_CALLS" || fail "arm64 image missing from index"
grep -Fq '[registry.example/openlyst/doudou/doudou-server:v24.4.0]' "$CRANE_CALLS" || fail "version tag missing from index"
grep -Fq '[registry.example/openlyst/doudou/doudou-server:latest]' "$CRANE_CALLS" || fail "latest tag missing from index"
[ "$(stat -c %a "$HOME/.docker/config.json")" = "600" ] || fail "crane docker config is not private"
python3 - "$HOME/.docker/config.json" <<'PY_MANIFEST_AUTH'
import json, sys
with open(sys.argv[1], encoding='utf-8') as handle:
    auth = json.load(handle)['auths']['registry.example']
assert auth == {'username': 'ci-user', 'password': 'pa"ss\\word'}, auth
PY_MANIFEST_AUTH

echo "ok manifest publish script"

rm -f "$CRANE_CALLS"
set +e
out=$(CRANE_MISSING_ARM=1 bash "$MANIFEST_SCRIPT" 2>&1)
status=$?
set -e
[ "$status" -ne 0 ] || fail "missing arm64 manifest should fail"
printf '%s\n' "$out" | grep -q 'missing the linux/arm64 manifest' || fail "missing arm64 error absent: $out"

echo "ok manifest verification"

echo "All docker server release tests passed"
