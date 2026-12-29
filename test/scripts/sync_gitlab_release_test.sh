#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SCRIPT="$ROOT/scripts/sync-gitlab-release.sh"

fail() {
  echo "FAIL: $*" >&2
  exit 1
}

# Reads the curl invocation used by sync-gitlab-release.sh and sets
# CURL_OUT and CURL_URL for the caller. The body file is written in this
# process, so it still lands when curl runs inside a command substitution.
read_curl() {
  CURL_OUT=""
  CURL_URL=""
  local arg
  while [ $# -gt 0 ]; do
    arg="$1"
    shift
    case "$arg" in
      -o)
        CURL_OUT="$1"
        shift
        ;;
      -w | --request | --form)
        shift
        ;;
      -sS) ;;
      http*)
        CURL_URL="$arg"
        ;;
    esac
  done
}

run_main() {
  local out status
  set +e
  out=$(
    export SYNC_GITLAB_RELEASE_SOURCE_ONLY=1
    export GITLAB_API="https://gitlab.example/api/v4"
    export GITLAB_TRIGGER_TOKEN="${GITLAB_TRIGGER_TOKEN:-token}"
    export GITLAB_PROJECT_ID="${GITLAB_PROJECT_ID:-72565373}"
    export GITLAB_REF="main"
    export RELEASE_TAG="${RELEASE_TAG:-v0.62.0}"
    export SYNC_POLL_SECONDS="${SYNC_POLL_SECONDS:-0}"
    export SYNC_TIMEOUT_SECONDS="${SYNC_TIMEOUT_SECONDS:-30}"
    # shellcheck disable=SC1090
    source "$SCRIPT"
    main 2>&1
  )
  status=$?
  set -e
  printf '%s\n' "$status"
  printf '%s\n' "$out"
}

check() {
  local name="$1"
  local expect="$2"
  local needle="$3"
  local status out
  out=$(run_main)
  status=$(printf '%s\n' "$out" | head -n1)
  out=$(printf '%s\n' "$out" | tail -n +2)
  [ "$status" = "$expect" ] || fail "$name: exit $status, want $expect. output: $out"
  printf '%s\n' "$out" | grep -q "$needle" || fail "$name: missing '$needle' in: $out"
  echo "ok $name"
}

# v0.62.0: the trigger is accepted, android-build dies on a missing zip,
# github-release-sync is skipped, and no GitLab release is created.
curl() {
  read_curl "$@"
  case "$CURL_URL" in
    */trigger/pipeline)
      printf '%s' '{"id":3141283352,"web_url":"https://gitlab.example/p/3141283352","status":"created"}' >"$CURL_OUT"
      printf '201'
      ;;
    */pipelines/3141283352/jobs*)
      printf '%s' '[{"name":"android-build","status":"failed","failure_reason":"script_failure","web_url":"https://gitlab.example/j/android"},{"name":"github-release-sync","status":"skipped","failure_reason":null,"web_url":"https://gitlab.example/j/sync"}]' >"$CURL_OUT"
      printf '200'
      ;;
    */pipelines/3141283352)
      printf '%s' '{"id":3141283352,"status":"failed","web_url":"https://gitlab.example/p/3141283352"}' >"$CURL_OUT"
      printf '200'
      ;;
    */releases/*)
      printf '%s' '{"message":"404 Not found"}' >"$CURL_OUT"
      printf '404'
      ;;
    *)
      echo "unexpected url $CURL_URL" >&2
      return 1
      ;;
  esac
}

check "v0.62.0 pipeline failure" 1 "android-build failed"
check "v0.62.0 sync skipped" 1 "github-release-sync skipped"
check "v0.62.0 release missing" 1 "does not exist"

unset -f curl
POLL_FILE=$(mktemp)
echo 0 >"$POLL_FILE"
curl() {
  read_curl "$@"
  case "$CURL_URL" in
    */trigger/pipeline)
      printf '%s' '{"id":9,"web_url":"https://gitlab.example/p/9","status":"created"}' >"$CURL_OUT"
      printf '201'
      ;;
    */pipelines/9)
      local n
      n=$(cat "$POLL_FILE")
      n=$((n + 1))
      echo "$n" >"$POLL_FILE"
      if [ "$n" -lt 3 ]; then
        printf '%s' '{"id":9,"status":"running","web_url":"https://gitlab.example/p/9"}' >"$CURL_OUT"
      else
        printf '%s' '{"id":9,"status":"success","web_url":"https://gitlab.example/p/9"}' >"$CURL_OUT"
      fi
      printf '200'
      ;;
    */releases/*)
      printf '%s' '{"tag_name":"v0.62.0","assets":{"links":[{"name":"doudou.apk"},{"name":"sha"}]}}' >"$CURL_OUT"
      printf '200'
      ;;
    *)
      echo "unexpected url $CURL_URL" >&2
      return 1
      ;;
  esac
}

check "release confirmed" 0 "confirmed (2 assets)"
echo 0 >"$POLL_FILE"
check "second sync still confirms" 0 "confirmed (2 assets)"
rm -f "$POLL_FILE"

unset -f curl
curl() {
  read_curl "$@"
  case "$CURL_URL" in
    */trigger/pipeline)
      printf '%s' '{"id":3,"web_url":"https://gitlab.example/p/3"}' >"$CURL_OUT"
      printf '201'
      ;;
    */pipelines/3)
      printf '%s' '{"id":3,"status":"success","web_url":"https://gitlab.example/p/3"}' >"$CURL_OUT"
      printf '200'
      ;;
    */releases/*)
      printf '%s' '{"tag_name":"v0.62.0","assets":{"links":[]}}' >"$CURL_OUT"
      printf '200'
      ;;
    *)
      echo "unexpected url $CURL_URL" >&2
      return 1
      ;;
  esac
}
check "success without assets" 1 "has no assets"

unset -f curl
curl() {
  read_curl "$@"
  printf '%s' '{"message":"401 Unauthorized"}' >"$CURL_OUT"
  printf '401'
}
check "trigger rejected" 1 "HTTP 401"

unset -f curl
curl() {
  read_curl "$@"
  case "$CURL_URL" in
    */trigger/pipeline)
      printf '%s' '{"id":7,"web_url":"https://gitlab.example/p/7"}' >"$CURL_OUT"
      printf '201'
      ;;
    */pipelines/7/jobs*)
      printf '%s' '[{"name":"android-build","status":"running","failure_reason":null,"web_url":"https://gitlab.example/j/android"}]' >"$CURL_OUT"
      printf '200'
      ;;
    */pipelines/7)
      printf '%s' '{"id":7,"status":"running","web_url":"https://gitlab.example/p/7"}' >"$CURL_OUT"
      printf '200'
      ;;
    */releases/*)
      printf '%s' '{"message":"404 Not found"}' >"$CURL_OUT"
      printf '404'
      ;;
    *)
      echo "unexpected url $CURL_URL" >&2
      return 1
      ;;
  esac
}
SYNC_TIMEOUT_SECONDS=0
check "wait timeout" 1 "Timed out"
unset SYNC_TIMEOUT_SECONDS

unset -f curl
RELEASE_TAG="not-a-release"
check "bad tag" 1 "Refusing release tag"
unset RELEASE_TAG

set +e
out=$(
  export SYNC_GITLAB_RELEASE_SOURCE_ONLY=1
  export GITLAB_PROJECT_ID=72565373
  export RELEASE_TAG=v0.62.0
  unset GITLAB_TRIGGER_TOKEN
  # shellcheck disable=SC1090
  source "$SCRIPT"
  main 2>&1
)
status=$?
set -e
[ "$status" = "1" ] || fail "missing token exit $status"
printf '%s\n' "$out" | grep -q "GITLAB_TRIGGER_TOKEN" || fail "missing token message: $out"
echo "ok missing token"

echo "sync-gitlab-release tests passed"
