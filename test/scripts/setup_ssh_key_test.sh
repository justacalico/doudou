#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
SCRIPT="$REPO_ROOT/scripts/setup-ssh-key.sh"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }

mkdir -p "$TMP/bin" "$TMP/home"
cat > "$TMP/bin/ssh-keyscan" <<'EOF_SCAN'
#!/usr/bin/env bash
printf '%s fake-key\n' "$3"
EOF_SCAN
chmod +x "$TMP/bin/ssh-keyscan"
ssh-keygen -q -t ed25519 -N '' -f "$TMP/source-key"

run_setup() {
  (
    export PATH="$TMP/bin:$PATH"
    export HOME="$TMP/home"
    "$@"
  )
}

out=$(run_setup sh "$SCRIPT" MISSING_KEY gitlab.com 2>&1)
printf '%s\n' "$out" | grep -q 'skipping SSH key setup' || fail "missing key should skip"

rm -rf "$TMP/home" && mkdir -p "$TMP/home"
key_text=$(awk 'NR > 1 { printf "\\n" } { printf "%s", $0 }' "$TMP/source-key")
run_setup env TEST_KEY="$key_text" sh "$SCRIPT" TEST_KEY gitlab.com >/dev/null
[ -f "$TMP/home/.ssh/id_ed25519" ] || fail "key was not written"
[ "$(stat -c '%a' "$TMP/home/.ssh/id_ed25519")" = "600" ] || fail "key permissions are wrong"
ssh-keygen -y -f "$TMP/home/.ssh/id_ed25519" > "$TMP/derived.pub"
cut -d' ' -f1-2 "$TMP/source-key.pub" > "$TMP/expected.pub"
cut -d' ' -f1-2 "$TMP/derived.pub" > "$TMP/actual.pub"
cmp -s "$TMP/expected.pub" "$TMP/actual.pub" || fail "written key does not match source key"
grep -q 'gitlab.com fake-key' "$TMP/home/.ssh/known_hosts" || fail "known hosts missing"

rm -rf "$TMP/home" && mkdir -p "$TMP/home"
set +e
out=$(run_setup env TEST_KEY='not a key' sh "$SCRIPT" TEST_KEY gitlab.com 2>&1)
status=$?
set -e
[ "$status" -ne 0 ] || fail "invalid key should fail"
printf '%s\n' "$out" | grep -q 'not a loadable SSH private key' || fail "invalid key error missing: $out"

echo "All setup-ssh-key tests passed"
