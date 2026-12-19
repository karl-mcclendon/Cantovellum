#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"
stage=$(mktemp -d "${TMPDIR:-/tmp}/cantovellum-links.XXXXXXXX")
trap 'rm -rf -- "$stage"' EXIT
repo=https://github.com/karl-mcclendon/Cantovellum
cp README.md "$stage/"
print -r -- '{"version":"0.9.1","build":12,"commit":"000000000000"}' > "$stage/version.json"
url=$repo/releases/download/v0.9.1/Cantovellum-0.9.1-12-arm64-000000000000.zip
print -rl -- "href=\"$url\"" "$url.sha256" "$repo/archive/refs/tags/v0.9.1.zip" \
    "$repo/releases/tag/v0.9.1" "v0.9.1 preview" "$repo/tree/v0.9.1#build-and-open" > "$stage/index.html"
./scripts/release-links.zsh "$stage" 0.10.0 13 012345abcdef
grep -Fq 'Cantovellum-0.10.0-13-arm64-012345abcdef.zip.sha256' "$stage/index.html"
grep -Fq 'Cantovellum-0.10.0-13-arm64-012345abcdef.zip)' "$stage/README.md"
jq -e '.version=="0.10.0" and .build==13 and .commit=="012345abcdef"' "$stage/version.json" >/dev/null
./scripts/release-links.zsh "$stage" 0.10.0 13 012345abcdef
if ./scripts/release-links.zsh "$stage" 0.9.9 14 012345abcdef 2>/dev/null; then exit 1; fi
if ./scripts/release-links.zsh "$stage" 0.10.0 13 987654abcdef 2>/dev/null; then exit 1; fi
if ./scripts/release-links.zsh "$stage" 0.11.0 13 012345abcdef 2>/dev/null; then exit 1; fi
print "Release links and version ordering verified"
