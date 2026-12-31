#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
SCRIPT="$REPO_ROOT/scripts/sync-from-github.sh"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }

mkdir -p "$TMP/bin" "$TMP/project"

cat > "$TMP/bin/gh" <<'EOF_GH'
#!/usr/bin/env bash
if [ "$1" = "api" ]; then
  printf 'abc123\n'
  exit 0
fi
if [ "$1" = "release" ] && [ "$2" = "download" ]; then
  dir="release-assets"
  while [ $# -gt 0 ]; do
    if [ "$1" = "--dir" ]; then
      dir="$2"
      break
    fi
    shift
  done
  mkdir -p "$dir"
  count_file="${GH_DOWNLOAD_COUNT_FILE:?}"
  count=0
  [ -f "$count_file" ] && count=$(cat "$count_file")
  count=$((count + 1))
  printf '%s' "$count" > "$count_file"
  if [ "$count" -le "${GH_EMPTY_DOWNLOADS:-0}" ]; then
    exit 0
  fi
  printf 'apk' > "$dir/doudou-phone-24.0.1.apk"
  if [ "$count" -le "${GH_PARTIAL_DOWNLOADS:-0}" ]; then
    exit 0
  fi
  sum=$(sha256sum "$dir/doudou-phone-24.0.1.apk" | cut -d' ' -f1)
  printf '%s  %s\n' "$sum" "doudou-phone-24.0.1.apk" > "$dir/SHA256SUMS.txt"
  exit 0
fi
exit 1
EOF_GH

cat > "$TMP/bin/sleep" <<'EOF_SLEEP'
#!/usr/bin/env bash
exit 0
EOF_SLEEP

cat > "$TMP/bin/git" <<'EOF_GIT'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$GIT_CALLS"
if [ "$1" = "fetch" ]; then
  exit 0
fi
if [ "$1" = "show" ]; then
  cat <<'EOF_CHANGELOG'
# Changelog

- - -
## v24.0.1 - 2026-12-29
#### Bug Fixes
- 修复更新检查 - (abc1234) - maintainer

- - -
EOF_CHANGELOG
  exit 0
fi
if [ "$1" = "rev-parse" ]; then
  printf '%s\n' "${FAKE_TAG_COMMIT:-abc123}"
  exit 0
fi
exit 0
EOF_GIT

cat > "$TMP/bin/glab" <<'EOF_GLAB'
#!/usr/bin/env bash
if [ "$1" = "release" ] && [ "$2" = "delete" ]; then
  exit 0
fi
if [ "$1" = "release" ] && [ "$2" = "create" ]; then
  printf '%s\n' "$@" > "$GLAB_CREATE_ARGS"
  exit 0
fi
if [ "$1" = "api" ]; then
  case "$2" in
    *packages*)
      printf '[]\n'
      ;;
    *releases*)
      cat <<EOF_RELEASE
{"tag_name":"v24.0.1","description":"## Doudou v24.0.1\n\n#### Bug Fixes\n- 修复更新检查 - (abc1234) - maintainer","assets":{"links":[{"name":"doudou-phone-24.0.1.apk"}]}}
EOF_RELEASE
      ;;
    *)
      exit 1
      ;;
  esac
  exit 0
fi
exit 1
EOF_GLAB

chmod +x "$TMP/bin/gh" "$TMP/bin/git" "$TMP/bin/glab" "$TMP/bin/sleep"

run_sync() {
  (
    export PATH="$TMP/bin:$PATH"
    export GIT_CALLS="$TMP/git-calls"
    export GLAB_CREATE_ARGS="$TMP/glab-create-args"
    export CI_PROJECT_DIR="$TMP/project"
    export CI_PROJECT_PATH="Openlyst/doudou"
    export CI_PROJECT_ID="123"
    export RELEASE_TAG="v24.0.1"
    export GH_DOWNLOAD_COUNT_FILE="$TMP/gh-download-count"
    unset GITLAB_RELEASE_SSH_KEY GITHUB_RUN_ID
    rm -f "$TMP/git-calls" "$TMP/glab-create-args" "$TMP/gh-download-count"
    "$@"
  )
}

run_sync bash "$SCRIPT" > "$TMP/out"
grep -q 'confirmed (1 assets with changelog notes)' "$TMP/out" || fail "sync did not confirm release"
[ -f "$TMP/glab-create-args" ] || fail "glab release create was not called"
grep -A1 '^--ref$' "$TMP/glab-create-args" | tail -1 | grep -q '^abc123$' || fail "release did not use the GitHub tag commit"
grep -A1 '^--notes-file$' "$TMP/glab-create-args" | tail -1 | grep -q '^release-notes.md$' || fail "release did not use generated notes"
grep -q '^- 修复更新检查' "$TMP/project/release-notes.md" || fail "generated notes lack changelog entry"
[ -f "$TMP/project/release-assets/doudou-phone-24.0.1.apk" ] || fail "asset was not downloaded"
if grep -q 'SHA256SUMS.txt' "$TMP/project/SHA256SUMS.txt"; then
  fail "checksum file includes itself"
fi
grep -q 'doudou-phone-24.0.1.apk' "$TMP/project/SHA256SUMS.txt" || fail "artifact checksum missing"

run_sync env GH_EMPTY_DOWNLOADS=2 bash "$SCRIPT" > "$TMP/retry-out"
grep -q 'assets are not ready yet (attempt 1/8)' "$TMP/retry-out" || fail "first empty download was not retried"
grep -q 'assets are not ready yet (attempt 2/8)' "$TMP/retry-out" || fail "second empty download was not retried"
[ "$(cat "$TMP/gh-download-count")" -eq 3 ] || fail "asset download did not stop after files appeared"
[ -f "$TMP/project/release-assets/doudou-phone-24.0.1.apk" ] || fail "asset missing after retried download"

run_sync env GH_PARTIAL_DOWNLOADS=1 bash "$SCRIPT" > "$TMP/partial-out"
grep -q 'assets are not ready yet (attempt 1/8)' "$TMP/partial-out" || fail "incomplete download was not retried"
[ "$(cat "$TMP/gh-download-count")" -eq 2 ] || fail "incomplete asset set did not become complete"
[ -f "$TMP/project/release-assets/SHA256SUMS.txt" ] || fail "checksum asset missing after retried download"

rm -f "$TMP/glab-create-args"
set +e
out=$(run_sync env GH_EMPTY_DOWNLOADS=99 bash "$SCRIPT" 2>&1)
status=$?
set -e
[ "$status" -ne 0 ] || fail "persistently empty assets should fail"
printf '%s\n' "$out" | grep -q 'has no complete downloadable assets' || fail "empty asset error missing: $out"
[ ! -f "$TMP/glab-create-args" ] || fail "release created without assets"

rm -rf "$TMP/project"
mkdir -p "$TMP/project"
set +e
out=$(run_sync env FAKE_TAG_COMMIT=wrong123 bash "$SCRIPT" 2>&1)
status=$?
set -e
[ "$status" -ne 0 ] || fail "mismatched tag without a key should fail"
printf '%s\n' "$out" | grep -q 'expected abc123' || fail "mismatch error missing: $out"
[ ! -f "$TMP/glab-create-args" ] || fail "release created despite tag mismatch"

echo "All sync-from-github tests passed"
