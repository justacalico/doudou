#!/usr/bin/env bash
set -euo pipefail

VERSION="${1:-}"

if [[ -z "$VERSION" ]]; then
  echo "version is required" >&2
  exit 1
fi

if [[ ! "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  echo "version must be semantic: $VERSION" >&2
  exit 1
fi

build=1
if grep -q '^version: .*+' pubspec.yaml; then
  build=$(grep '^version: ' pubspec.yaml | sed 's/.*+//')
  if [[ ! "$build" =~ ^[0-9]+$ ]]; then
    echo "pubspec build number is not numeric: $build" >&2
    exit 1
  fi
  build=$((build + 1))
fi

sed -i "s/^version: .*/version: ${VERSION}+${build}/" pubspec.yaml

if ! grep -q "^version: ${VERSION}+${build}\$" pubspec.yaml; then
  echo "pubspec.yaml version not updated" >&2
  exit 1
fi
