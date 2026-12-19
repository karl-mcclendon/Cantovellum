#!/bin/zsh
set -euo pipefail
stage=${1:?Pass a staging directory with index.html, version.json and README.md}
version=${2:?Pass the version}
build=${3:?Pass the build}
commit=${4:?Pass the 12-character commit prefix}
cd "$stage"

[[ $version =~ ^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$ &&
   $build =~ ^[1-9][0-9]*$ && $commit =~ ^[a-f0-9]{12}$ ]] || exit 1
jq -e --arg version "$version" --argjson build "$build" --arg commit "$commit" '
    (.version | split(".") | map(tonumber)) as $old |
    ($version | split(".") | map(tonumber)) as $new |
    ($old < $new and .build < $build) or
    (.version == $version and .build == $build and .commit == $commit)
' version.json >/dev/null || { print -ru2 "Refusing an older or conflicting release."; exit 1; }

base=https://github.com/karl-mcclendon/Cantovellum
zip="Cantovellum-$version-$build-arm64-$commit.zip"
url="$base/releases/download/v$version/$zip"
number='[0-9]+\.[0-9]+\.[0-9]+'
for file in index.html README.md; do
    sed -E \
        -e "s|$base/releases/download/v$number/Cantovellum-$number-[0-9]+-arm64-[0-9a-f]{12}\.zip|$url|g" \
        -e "s#$base/(archive/refs/tags|releases/tag|tree)/v$number#$base/\\1/v$version#g" \
        -e "s|v$number preview|v$version preview|g" "$file" > "$file.new"
    grep -Fq "$url" "$file.new"
    grep -Fq "$base/releases/tag/v$version" "$file.new"
    grep -Fq "v$version preview" "$file.new"
    mv "$file.new" "$file"
done
grep -Fq "href=\"$url\"" index.html
grep -Fq "]($url)" README.md
grep -Fq "$url.sha256" index.html
grep -Fq "$base/archive/refs/tags/v$version.zip" index.html
grep -Fq "$base/tree/v$version#build-and-open" index.html
jq -cn --arg version "$version" --argjson build "$build" --arg commit "$commit" \
    '{version:$version,build:$build,commit:$commit}' > version.json
