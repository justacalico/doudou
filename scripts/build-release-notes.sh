#!/usr/bin/env bash
set -euo pipefail

TAG="${1:-}"
CHANGELOG="${2:-CHANGELOG.md}"
OUTPUT="${3:-release-notes.md}"

if [ -z "$TAG" ]; then
  echo "usage: $0 <tag> [changelog] [output]" >&2
  exit 1
fi

if [ ! -f "$CHANGELOG" ]; then
  echo "changelog not found: $CHANGELOG" >&2
  exit 1
fi

VERSION="${TAG#v}"
SECTION=$(awk -v version="$VERSION" '
  $0 ~ "^## v?" version "([[:space:]-]|$)" { inside=1; next }
  inside && /^- - -/ { exit }
  inside && /^## / { exit }
  inside { print }
' "$CHANGELOG" | awk 'NF || started { started=1; print }')

if [ -z "$(printf '%s' "$SECTION" | tr -d '[:space:]')" ]; then
  echo "no changelog section found for $TAG in $CHANGELOG" >&2
  exit 1
fi

cat > "$OUTPUT" <<EOF_NOTES
## Doudou $TAG

$SECTION

### Artifacts
- Android Phone: APK + AAB
- Android Play Store: AAB
- Android TV: APK + AAB
- Android TV Play Store: APK + AAB
- Linux x64: zip + deb + rpm + AppImage
- Linux arm64: zip + deb + rpm + AppImage
- Windows: zip + installer
- macOS: zip (unsigned)
- iOS: IPA (unsigned)
- Server Linux: x86_64 + aarch64 zip
- Server Windows: x86_64 + aarch64 zip
- Server macOS: x86_64 + aarch64 zip

### Docker
\`docker pull registry.gitlab.com/openlyst/doudou/doudou-server:$TAG\`

The server image supports linux/amd64 and linux/arm64.

### Verification
SHA256 checksums are in \`SHA256SUMS.txt\`. Verify with:

\`\`\`
sha256sum -c SHA256SUMS.txt --ignore-missing
\`\`\`
EOF_NOTES
