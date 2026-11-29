#!/bin/sh
# Raise the Swift app version in swift/Config/Version.xcconfig, like
# `agvtool new-marketing-version` plus `agvtool next-version`: the marketing
# version changes as requested, the build number always goes up by one.
# Commits the change and tags it v<version>, like the former Python app's
# releases (2.0.0 and 2.1.0 were tagged swift-v<version>). Refuses to run on
# a dirty working tree or when the tag exists already.
#
# Usage: swift/Scripts/bump_version.sh [major|minor|patch|X.Y.Z]   (default patch)
#    or: make bump [PART=major|minor|patch] [VERSION=X.Y.Z]

set -eu
root=$(cd "$(dirname "$0")/../.." && pwd)
config="$root/swift/Config/Version.xcconfig"
part=${1:-patch}

cd "$root"
if [ -n "$(git status --porcelain --untracked-files=no)" ]; then
    echo "working tree has uncommitted changes; commit or stash them first" >&2
    exit 1
fi

current=$(sed -n 's/^MARKETING_VERSION = //p' "$config")
build=$(sed -n 's/^CURRENT_PROJECT_VERSION = //p' "$config")
major=${current%%.*}; rest=${current#*.}; minor=${rest%%.*}; patch=${rest#*.}

case "$part" in
    major) new="$((major + 1)).0.0" ;;
    minor) new="$major.$((minor + 1)).0" ;;
    patch) new="$major.$minor.$((patch + 1))" ;;
    *)
        if ! echo "$part" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+$'; then
            echo "usage: $0 [major|minor|patch|X.Y.Z]" >&2
            exit 2
        fi
        new=$part ;;
esac
if [ "$new" = "$current" ]; then
    echo "version is already $new" >&2
    exit 1
fi
new_build=$((build + 1))
if git rev-parse -q --verify "refs/tags/v$new" >/dev/null; then
    echo "tag v$new exists already" >&2
    exit 1
fi

sed -i '' -e "s/^MARKETING_VERSION = .*/MARKETING_VERSION = $new/" \
          -e "s/^CURRENT_PROJECT_VERSION = .*/CURRENT_PROJECT_VERSION = $new_build/" "$config"
git add "$config"
git commit -q -m "Bump Swift version: $current → $new (build $new_build)"
git tag "v$new"
echo "Swift PicDB $current ($build) -> $new ($new_build), tagged v$new"
