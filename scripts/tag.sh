#!/usr/bin/env bash
# Give every commit since the last version tag its own tag. Each one raises the
# patch version, or the minor or major one when its message contains [minor] or
# [major]. The first run tags only the current commit, as v0.1.0.
# With --push the new tags are pushed to origin.
set -euo pipefail

last=$(git tag --merged HEAD --sort=-v:refname | grep -E '^v[0-9]+\.[0-9]+\.[0-9]+$' | sed -n 1p || true)
new=()

if [ -z "$last" ]; then
  git tag --no-sign v0.1.0
  new+=(v0.1.0)
else
  IFS=. read -r major minor patch <<<"${last#v}"
  for commit in $(git rev-list --reverse --first-parent "$last..HEAD"); do
    message=$(git log -1 --format=%B "$commit" | tr '[:upper:]' '[:lower:]')
    case $message in
      *"[major]"*) major=$((major + 1)) minor=0 patch=0 ;;
      *"[minor]"*) minor=$((minor + 1)) patch=0 ;;
      *) patch=$((patch + 1)) ;;
    esac
    git tag --no-sign "v$major.$minor.$patch" "$commit"
    new+=("v$major.$minor.$patch")
  done
fi

if [ ${#new[@]} -eq 0 ]; then
  echo "Nothing to tag"
  exit
fi
echo "Tagged ${new[*]}"
if [ "${1:-}" = --push ]; then
  git push origin "${new[@]/#/refs/tags/}"
fi
