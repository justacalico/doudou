#!/bin/bash
set -euo pipefail

_CI_DIR="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
[ -f "$_CI_DIR/ci.env" ] && . "$_CI_DIR/ci.env"

sh "$_CI_DIR/retry.sh" 5 git fetch origin main "+refs/tags/*:refs/tags/*"
git checkout -B main origin/main
git clean -fd

version=$(cog bump --dry-run --auto 2>/dev/null | grep -oE '^v?[0-9]+\.[0-9]+\.[0-9]+$' || true)
if [ -z "$version" ]; then
  echo "No version bump required, skipping release"
  exit 0
fi
echo "Bumping to $version"

cog bump --auto --hook-profile ci

TAG=$(git tag --points-at HEAD | head -n1)
if [ -z "$TAG" ]; then
  echo "cog bump did not create a tag" >&2
  exit 1
fi

push_bump() {
  sh "$_CI_DIR/retry.sh" 4 git push -o ci.skip origin HEAD:main
}

if ! push_bump; then
  echo "Main moved while bumping, rebasing onto latest origin/main"
  sh "$_CI_DIR/retry.sh" 5 git fetch origin main "+refs/tags/*:refs/tags/*"
  git rebase origin/main
  git tag -f "$TAG"
  push_bump
fi

sh "$_CI_DIR/retry.sh" 5 git push origin "$TAG"
echo "Released $TAG"
