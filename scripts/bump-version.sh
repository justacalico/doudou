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

if [[ ! -f server/Cargo.toml ]] || [[ ! -f server/Cargo.lock ]]; then
  echo "server/Cargo.toml and server/Cargo.lock are required" >&2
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

sed -i "s/^version = \".*\"$/version = \"${VERSION}\"/" server/Cargo.toml

if ! grep -q "^version = \"${VERSION}\"$" server/Cargo.toml; then
  echo "server/Cargo.toml version not updated" >&2
  exit 1
fi

lock_tmp=$(mktemp)
if ! awk -v version="$VERSION" '
  $0 == "name = \"doudou-server\"" { in_server = 1; print; next }
  in_server && /^version = / {
    print "version = \"" version "\""
    updated = 1
    in_server = 0
    next
  }
  { print }
  END { if (!updated) exit 1 }
' server/Cargo.lock > "$lock_tmp"; then
  rm -f "$lock_tmp"
  echo "server/Cargo.lock doudou-server version not updated" >&2
  exit 1
fi
mv "$lock_tmp" server/Cargo.lock
