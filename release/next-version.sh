#!/usr/bin/env bash
# Prints the version to release and the last version tag before HEAD, if any: "1.2.4 1.2.3".
# The version is the one given, or the next patch. Used by `just bump` and .github/workflows/prepare-release.yml.
#   release/next-version.sh [1.2.3]
set -euo pipefail
prev=$(git describe --tags --abbrev=0 --match '[0-9]*' 2>/dev/null || true)
version=${1:-}
if [ -z "$version" ]; then
    if [ -n "$prev" ]; then version="${prev%.*}.$((${prev##*.} + 1))"; else version=0.1.0; fi
fi
[[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "expected a version like 1.2.3, got $version" >&2; exit 1; }
! git rev-parse -q --verify "refs/tags/$version" >/dev/null || { echo "tag $version exists" >&2; exit 1; }
echo "$version${prev:+ $prev}"
