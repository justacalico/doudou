#!/usr/bin/env bash
set -euo pipefail

_CI_DIR="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
[ -f "$_CI_DIR/ci.env" ] && . "$_CI_DIR/ci.env"

export PATH="$HOME/.local/bin:$PATH"

RELEASE_TAG="${RELEASE_TAG:-}"
GITHUB_RUN_ID="${GITHUB_RUN_ID:-}"
PROJECT_DIR="${CI_PROJECT_DIR:-$PWD}"
GITHUB_REPO="${GITHUB_REPO:?set GITHUB_REPO in scripts/ci.env}"

cd "$PROJECT_DIR"

if [ -z "$RELEASE_TAG" ]; then
  RELEASE_TAG=$(gh release view -R "$GITHUB_REPO" --json tagName -q .tagName)
fi

echo "Syncing GitHub release: $RELEASE_TAG"

RELEASE_COMMIT=$(gh api "repos/$GITHUB_REPO/commits?sha=$RELEASE_TAG&per_page=1" -q '.[0].sha' 2>/dev/null || true)
if [ -z "$RELEASE_COMMIT" ]; then
  echo "Could not resolve tag $RELEASE_TAG on GitHub" >&2
  exit 1
fi

rm -rf release-assets SHA256SUMS.txt release-changelog.md release-notes.md

download_assets() {
  rm -rf release-assets || return 1
  mkdir -p release-assets || return 1
  gh release download "$RELEASE_TAG" -R "$GITHUB_REPO" --dir release-assets --clobber || return 1
  (cd release-assets && sha256sum -c SHA256SUMS.txt >/dev/null 2>&1)
}

attempt=1
while ! download_assets; do
  if [ "$attempt" -ge 8 ]; then
    echo "GitHub release $RELEASE_TAG has no complete downloadable assets" >&2
    exit 1
  fi
  echo "GitHub release $RELEASE_TAG assets are not ready yet (attempt $attempt/8)"
  attempt=$((attempt + 1))
  sleep 15
done

if [ -n "$GITHUB_RUN_ID" ]; then
  gh run view "$GITHUB_RUN_ID" -R "$GITHUB_REPO" --log > github-logs.txt 2>/dev/null || true
  if [ -s github-logs.txt ]; then
    cp github-logs.txt release-assets/
  fi
fi

git fetch origin "+refs/tags/$RELEASE_TAG:refs/tags/$RELEASE_TAG" 2>/dev/null || true
if ! git show "$RELEASE_TAG:CHANGELOG.md" > release-changelog.md 2>/dev/null; then
  echo "Could not read CHANGELOG.md at $RELEASE_TAG" >&2
  exit 1
fi
bash "$_CI_DIR/build-release-notes.sh" "$RELEASE_TAG" release-changelog.md release-notes.md

cd release-assets
: > "$PROJECT_DIR/SHA256SUMS.txt"
for file in *; do
  [ "$file" = "SHA256SUMS.txt" ] && continue
  [ -f "$file" ] || continue
  sha256sum "$file" >> "$PROJECT_DIR/SHA256SUMS.txt"
done
cd "$PROJECT_DIR"
cp SHA256SUMS.txt release-assets/
ls -la release-assets/

glab release delete "$RELEASE_TAG" -R "$CI_PROJECT_PATH" -y 2>/dev/null || true
PKG_ID=$(glab api "projects/$CI_PROJECT_ID/packages?package_name=release-assets&package_version=$RELEASE_TAG" 2>/dev/null | jq -r '.[0].id // empty')
if [ -n "$PKG_ID" ] && [ "$PKG_ID" != "null" ]; then
  glab api --method DELETE "projects/$CI_PROJECT_ID/packages/$PKG_ID" 2>/dev/null || true
  LEFT="$PKG_ID"
  for _ in 1 2 3 4 5; do
    LEFT=$(glab api "projects/$CI_PROJECT_ID/packages?package_name=release-assets&package_version=$RELEASE_TAG" 2>/dev/null | jq -r '.[0].id // empty')
    if [ -z "$LEFT" ] || [ "$LEFT" = "null" ]; then
      break
    fi
    sleep 2
  done
  if [ -n "$LEFT" ] && [ "$LEFT" != "null" ]; then
    echo "Could not remove existing package $LEFT for $RELEASE_TAG" >&2
    exit 1
  fi
fi

LOCAL_TAG_COMMIT=$(git rev-parse "$RELEASE_TAG^{commit}" 2>/dev/null || true)
if [ "$LOCAL_TAG_COMMIT" != "$RELEASE_COMMIT" ]; then
  if [ -z "${GITLAB_RELEASE_SSH_KEY:-}" ]; then
    echo "Tag $RELEASE_TAG is at ${LOCAL_TAG_COMMIT:-missing}, expected $RELEASE_COMMIT" >&2
    exit 1
  fi
  git remote add gitlab-ssh "git@gitlab.com:${CI_PROJECT_PATH}.git" 2>/dev/null || true
  git tag -f "$RELEASE_TAG" "$RELEASE_COMMIT"
  sh "$_CI_DIR/retry.sh" 5 git push -f gitlab-ssh "$RELEASE_TAG"
fi

glab release create "$RELEASE_TAG" \
  --name "${APP_NAME:-Doudou} $RELEASE_TAG" \
  --notes-file release-notes.md \
  --ref "$RELEASE_COMMIT" \
  --use-package-registry \
  "$PROJECT_DIR/release-assets"/*

RELEASE_JSON=$(glab api "projects/$CI_PROJECT_ID/releases/$RELEASE_TAG")
RELEASE_NAME=$(printf '%s' "$RELEASE_JSON" | jq -r '.tag_name // empty')
RELEASE_LINKS=$(printf '%s' "$RELEASE_JSON" | jq -r '(.assets.links // []) | length')
RELEASE_NOTES=$(printf '%s' "$RELEASE_JSON" | jq -r '.description // empty')
FIRST_CHANGE=$(awk '/^### Artifacts/ { exit } /^- / { print; exit }' release-notes.md)
if [ "$RELEASE_NAME" != "$RELEASE_TAG" ] || [ "${RELEASE_LINKS:-0}" -lt 1 ]; then
  echo "GitLab release $RELEASE_TAG is missing or has no assets" >&2
  exit 1
fi
if ! printf '%s' "$RELEASE_NOTES" | grep -q '^## Doudou '; then
  echo "GitLab release $RELEASE_TAG does not contain the generated changelog notes" >&2
  exit 1
fi
if [ -z "$FIRST_CHANGE" ]; then
  echo "Generated release notes for $RELEASE_TAG contain no changelog entries" >&2
  exit 1
fi
if ! printf '%s' "$RELEASE_NOTES" | grep -Fq -- "$FIRST_CHANGE"; then
  echo "GitLab release $RELEASE_TAG notes do not match the release notes file" >&2
  exit 1
fi
echo "GitLab release $RELEASE_TAG confirmed ($RELEASE_LINKS assets with changelog notes)"
