#!/bin/bash
set -euo pipefail

_CI_DIR="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
[ -f "$_CI_DIR/ci.env" ] && . "$_CI_DIR/ci.env"

API="${GITLAB_API:-https://gitlab.com/api/v4}"
REF="${GITLAB_REF:-main}"
POLL="${SYNC_POLL_SECONDS:-20}"
TIMEOUT="${SYNC_TIMEOUT_SECONDS:-10800}"

uri_encode() {
  printf '%s' "$1" | jq -sRr @uri
}

request() {
  local out="$1"
  local url="$2"
  shift 2
  curl -sS -o "$out" -w "%{http_code}" "$@" "$url"
}

trigger_pipeline() {
  local project="$1"
  local body="$2"
  local code
  code=$(request "$body" "$API/projects/$project/trigger/pipeline" \
    --request POST \
    --form "token=${GITLAB_TRIGGER_TOKEN}" \
    --form "ref=${REF}" \
    --form "variables[RELEASE_TAG]=${RELEASE_TAG}" \
    --form "variables[GITHUB_RUN_ID]=${GITHUB_RUN_ID:-}") || return 1
  printf '%s' "$code"
}

pipeline_request() {
  local project="$1"
  local pipeline_id="$2"
  local body="$3"
  local code
  code=$(request "$body" "$API/projects/$project/pipelines/$pipeline_id") || return 1
  printf '%s' "$code"
}

jobs_request() {
  local project="$1"
  local pipeline_id="$2"
  local body="$3"
  local code
  code=$(request "$body" "$API/projects/$project/pipelines/$pipeline_id/jobs?per_page=100") || return 1
  printf '%s' "$code"
}

release_request() {
  local project="$1"
  local tag="$2"
  local body="$3"
  local code
  code=$(request "$body" "$API/projects/$project/releases/$tag") || return 1
  printf '%s' "$code"
}

print_jobs() {
  local body="$1"
  if ! jq -e 'type == "array"' "$body" >/dev/null 2>&1; then
    echo "Could not read GitLab job list" >&2
    cat "$body" >&2 || true
    return 0
  fi
  jq -r '.[] | select(.status != "success") | "\(.name) \(.status) \(.failure_reason // "-") \(.web_url)"' "$body" >&2
}

release_ready() {
  local project="$1"
  local body code name links
  body=$(mktemp)
  code=$(release_request "$project" "$(uri_encode "$RELEASE_TAG")" "$body") || {
    echo "GitLab release lookup failed" >&2
    rm -f "$body"
    return 1
  }
  if [ "$code" = "404" ]; then
    echo "GitLab release $RELEASE_TAG does not exist" >&2
    rm -f "$body"
    return 1
  fi
  if [ "$code" != "200" ]; then
    echo "GitLab release lookup failed: HTTP $code" >&2
    cat "$body" >&2 || true
    rm -f "$body"
    return 1
  fi
  name=$(jq -r '.tag_name // empty' "$body")
  links=$(jq -r '(.assets.links // []) | length' "$body")
  rm -f "$body"
  if [ "$name" != "$RELEASE_TAG" ]; then
    echo "GitLab release tag mismatch: expected $RELEASE_TAG got ${name:-none}" >&2
    return 1
  fi
  if [ "${links:-0}" -lt 1 ]; then
    echo "GitLab release $RELEASE_TAG has no assets" >&2
    return 1
  fi
  echo "GitLab release $RELEASE_TAG confirmed ($links assets)"
  return 0
}

dump_failure() {
  local project="$1"
  local pipeline_id="$2"
  local web_url="$3"
  local status="$4"
  local jobs
  jobs=$(mktemp)
  echo "GitLab pipeline $pipeline_id finished: $status" >&2
  echo "$web_url" >&2
  local jobs_code
  jobs_code=$(jobs_request "$project" "$pipeline_id" "$jobs") || jobs_code="000"
  if [ "$jobs_code" = "200" ]; then
    print_jobs "$jobs"
  else
    echo "Job list request failed: HTTP $jobs_code" >&2
  fi
  rm -f "$jobs"
  if release_ready "$project"; then
    echo "GitLab release $RELEASE_TAG exists, but pipeline $pipeline_id is $status" >&2
  fi
}

main() {
  : "${GITLAB_TRIGGER_TOKEN:?GITLAB_TRIGGER_TOKEN is required}"
  : "${GITLAB_PROJECT_ID:?GITLAB_PROJECT_ID is required}"
  RELEASE_TAG="${RELEASE_TAG:-${1:-}}"
  if [ -z "$RELEASE_TAG" ]; then
    echo "RELEASE_TAG is required" >&2
    exit 1
  fi
  case "$RELEASE_TAG" in
    v[0-9]*.[0-9]*.[0-9]*) ;;
    *)
      echo "Refusing release tag: $RELEASE_TAG" >&2
      exit 1
      ;;
  esac

  command -v jq >/dev/null 2>&1 || {
    echo "jq is required" >&2
    exit 1
  }

  local project body code pipeline_id web_url status last="" last_print=0
  project=$(uri_encode "$GITLAB_PROJECT_ID")
  body=$(mktemp)

  code=$(trigger_pipeline "$project" "$body") || code="000"
  if [ "$code" -lt 200 ] || [ "$code" -ge 300 ]; then
    echo "GitLab trigger failed: HTTP $code" >&2
    jq -r '.message // .' "$body" >&2 || cat "$body" >&2
    rm -f "$body"
    exit 1
  fi

  pipeline_id=$(jq -r '.id // empty' "$body")
  web_url=$(jq -r '.web_url // empty' "$body")
  rm -f "$body"
  if [ -z "$pipeline_id" ]; then
    echo "GitLab trigger response had no pipeline id" >&2
    exit 1
  fi
  echo "Triggered GitLab pipeline $pipeline_id for $RELEASE_TAG"
  [ -n "$web_url" ] && echo "$web_url"

  local deadline=$((SECONDS + TIMEOUT))
  while :; do
    body=$(mktemp)
    code=$(pipeline_request "$project" "$pipeline_id" "$body") || code="000"
    if [ "$code" != "200" ]; then
      echo "Pipeline status request failed: HTTP $code" >&2
      cat "$body" >&2 || true
      rm -f "$body"
      if [ "$SECONDS" -ge "$deadline" ]; then
        echo "Timed out waiting for GitLab pipeline $pipeline_id" >&2
        exit 1
      fi
      sleep "$POLL"
      continue
    fi
    status=$(jq -r '.status // empty' "$body")
    if [ -z "${web_url}" ]; then
      web_url=$(jq -r '.web_url // empty' "$body")
    fi
    rm -f "$body"

    if [ "$status" != "$last" ] || [ $((SECONDS - last_print)) -ge 60 ]; then
      echo "GitLab pipeline $pipeline_id status: $status"
      last="$status"
      last_print=$SECONDS
    fi

    case "$status" in
      success)
        if release_ready "$project"; then
          echo "GitLab pipeline $pipeline_id succeeded: ${web_url:-$pipeline_id}"
          exit 0
        fi
        echo "GitLab pipeline $pipeline_id succeeded but release $RELEASE_TAG is missing" >&2
        [ -n "$web_url" ] && echo "$web_url" >&2
        exit 1
        ;;
      failed | canceled | cancelled | skipped | manual)
        dump_failure "$project" "$pipeline_id" "${web_url:-}" "$status"
        exit 1
        ;;
      created | waiting_for_resource | preparing | pending | running | scheduled | "")
        if [ "$SECONDS" -ge "$deadline" ]; then
          echo "Timed out waiting for GitLab pipeline $pipeline_id (last status: ${status:-unknown})" >&2
          dump_failure "$project" "$pipeline_id" "${web_url:-}" "${status:-timeout}"
          exit 1
        fi
        sleep "$POLL"
        ;;
      *)
        if [ "$SECONDS" -ge "$deadline" ]; then
          echo "Timed out on unexpected pipeline status: $status" >&2
          dump_failure "$project" "$pipeline_id" "${web_url:-}" "$status"
          exit 1
        fi
        sleep "$POLL"
        ;;
    esac
  done
}

if [ "${SYNC_GITLAB_RELEASE_SOURCE_ONLY:-}" != 1 ]; then
  main "$@"
fi
