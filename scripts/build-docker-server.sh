#!/usr/bin/env bash
set -euo pipefail

: "${CI_REGISTRY:?CI_REGISTRY is required}"
: "${CI_REGISTRY_USER:?CI_REGISTRY_USER is required}"
: "${CI_REGISTRY_PASSWORD:?CI_REGISTRY_PASSWORD is required}"
: "${CI_REGISTRY_IMAGE:?CI_REGISTRY_IMAGE is required}"
: "${CI_COMMIT_TAG:?CI_COMMIT_TAG is required}"

json_escape() {
  local value="$1"
  value="${value//\\/\\\\}"
  value="${value//\"/\\\"}"
  printf '%s' "$value"
}

config_dir="${KANIKO_CONFIG_DIR:-/kaniko/.docker}"
mkdir -p "$config_dir"
printf '{"auths":{"%s":{"username":"%s","password":"%s"}}}\n' \
  "$(json_escape "$CI_REGISTRY")" \
  "$(json_escape "$CI_REGISTRY_USER")" \
  "$(json_escape "$CI_REGISTRY_PASSWORD")" > "$config_dir/config.json"
chmod 600 "$config_dir/config.json"

image="$CI_REGISTRY_IMAGE/doudou-server"
context="${CI_PROJECT_DIR:-$PWD}"
executor="${KANIKO_EXECUTOR:-/kaniko/executor}"

build_platform() {
  local platform="$1"
  local rust_target="$2"
  local arch="$3"
  "$executor" \
    --context "$context" \
    --dockerfile Dockerfile.server \
    --custom-platform "$platform" \
    --build-arg "SERVER_TARGET=$rust_target" \
    --destination "$image:$CI_COMMIT_TAG-$arch" \
    --destination "$image:latest-$arch"
}

build_platform linux/amd64 x86_64-unknown-linux-gnu amd64
build_platform linux/arm64 aarch64-unknown-linux-gnu arm64
