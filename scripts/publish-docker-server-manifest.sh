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

version="${CRANE_VERSION:-0.22.1}"
case "$(uname -m)" in
  x86_64)
    crane_arch=x86_64
    crane_sha256=0ab7a1d6932a213aed964ce97666c3077fe691c8606413674a8b3e0b9ec4cda0
    ;;
  aarch64 | arm64)
    crane_arch=arm64
    crane_sha256=898c0cff975f898a33e8c4580bdafb0e7c02c7faa33374e946762f97c4ab7110
    ;;
  *)
    echo "unsupported crane architecture: $(uname -m)" >&2
    exit 1
    ;;
esac

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
if command -v crane >/dev/null 2>&1; then
  crane="$(command -v crane)"
else
  wget -q -O "$tmp/crane.tar.gz" "https://github.com/google/go-containerregistry/releases/download/v$version/go-containerregistry_Linux_$crane_arch.tar.gz"
  printf '%s  %s\n' "$crane_sha256" "$tmp/crane.tar.gz" | sha256sum -c -
  tar -xzf "$tmp/crane.tar.gz" -C "$tmp" crane
  crane="$tmp/crane"
fi

mkdir -p "$HOME/.docker"
printf '{"auths":{"%s":{"username":"%s","password":"%s"}}}\n' \
  "$(json_escape "$CI_REGISTRY")" \
  "$(json_escape "$CI_REGISTRY_USER")" \
  "$(json_escape "$CI_REGISTRY_PASSWORD")" > "$HOME/.docker/config.json"
chmod 600 "$HOME/.docker/config.json"

image="$CI_REGISTRY_IMAGE/doudou-server"
publish_index() {
  local tag="$1"
  "$crane" index append --docker-empty-base \
    -m "$image:$CI_COMMIT_TAG-amd64" \
    -m "$image:$CI_COMMIT_TAG-arm64" \
    -t "$image:$tag"
  local manifest
  manifest="$("$crane" manifest "$image:$tag")"
  if [[ "$manifest" != *'"architecture":"amd64","os":"linux"'* ]]; then
    echo "$image:$tag is missing the linux/amd64 manifest" >&2
    exit 1
  fi
  if [[ "$manifest" != *'"architecture":"arm64","os":"linux"'* ]]; then
    echo "$image:$tag is missing the linux/arm64 manifest" >&2
    exit 1
  fi
}

publish_index "$CI_COMMIT_TAG"
publish_index latest
echo "Published multi-arch $image:$CI_COMMIT_TAG and $image:latest"
