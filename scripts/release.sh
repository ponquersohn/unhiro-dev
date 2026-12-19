#!/usr/bin/env bash
set -euo pipefail

repo=${1:-}
bump=${2:-}
if [[ -z $repo ]]; then
  read -r -p "Repository to release [backend/frontend/cli]: " repo
fi
case "$repo" in
  backend|frontend|cli) ;;
  *) echo "Usage: make release[-minor|-major] REPO=backend|frontend|cli" >&2; exit 2 ;;
esac
case "$bump" in
  patch|minor|major) ;;
  *) echo "Invalid release type: $bump" >&2; exit 2 ;;
esac

cd "$(dirname "$0")/../unhiro-$repo"
if [[ $(git branch --show-current) != main ]]; then
  echo "Releases must be made from main in unhiro-$repo." >&2
  exit 1
fi
if [[ -n $(git status --porcelain) ]]; then
  echo "unhiro-$repo has uncommitted changes." >&2
  exit 1
fi

git fetch --quiet origin main --tags
if [[ $(git rev-parse HEAD) != $(git rev-parse origin/main) ]]; then
  echo "Local main must match origin/main in unhiro-$repo." >&2
  exit 1
fi

latest=$(git tag --list 'v[0-9]*' | grep -E '^v[0-9]+\.[0-9]+\.[0-9]+$' | sort -V | tail -n 1) || true
latest=${latest:-v0.0.0}
version=${latest#v}
IFS=. read -r major minor patch <<< "$version"
case "$bump" in
  patch) next="v$major.$minor.$((patch + 1))" ;;
  minor) next="v$major.$((minor + 1)).0" ;;
  major) next="v$((major + 1)).0.0" ;;
esac
if git rev-parse -q --verify "refs/tags/$next" >/dev/null; then
  echo "Tag $next already exists in unhiro-$repo." >&2
  exit 1
fi
if ! command -v gh >/dev/null || ! gh auth status >/dev/null 2>&1; then
  echo "Authenticate GitHub CLI with gh auth login before releasing." >&2
  exit 1
fi

echo "unhiro-$repo: $latest -> $next"
read -r -p "Create and publish GitHub release $next? [y/N] " confirm
if [[ $confirm != y ]]; then
  echo "Cancelled."
  exit 1
fi

git tag -a "$next" -m "Release $next"
git push origin "$next"
gh release create "$next" --verify-tag --title "$next" --generate-notes
echo "Published unhiro-$repo $next"
