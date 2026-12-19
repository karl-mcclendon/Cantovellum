#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"
[[ ${VERSION:-} =~ ^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$ &&
   ${BUILD:-} =~ ^[1-9][0-9]*$ ]] || { print -ru2 'Use make set-version VERSION=0.1.1 BUILD=2'; exit 1; }
plist=Resources/Info.plist
server=Sources/canto/MCP.swift
stage=$(mktemp -d "${TMPDIR:-/tmp}/cantovellum-version.XXXXXXXX")
trap 'rm -rf -- "$stage"' EXIT
awk -v version="$VERSION" -v build="$BUILD" '
    /<key>CFBundleShortVersionString<\/key>/ { print; getline; sub(/>[0-9.]+</, ">" version "<") }
    /<key>CFBundleVersion<\/key>/ { print; getline; sub(/>[0-9]+</, ">" build "<") }
    { print }
' "$plist" > "$stage/Info.plist"
[[ $(plutil -extract CFBundleShortVersionString raw "$stage/Info.plist") == "$VERSION" &&
   $(plutil -extract CFBundleVersion raw "$stage/Info.plist") == "$BUILD" ]] || exit 1
sed -E 's/("serverInfo": \["name": "cantovellum", "version": ")[0-9]+\.[0-9]+\.[0-9]+"/\1'"$VERSION"'"/' \
    "$server" > "$stage/MCP.swift"
grep -Fq "\"serverInfo\": [\"name\": \"cantovellum\", \"version\": \"$VERSION\"]" "$stage/MCP.swift" ||
    { print -ru2 'Could not locate the agent server version.'; exit 1; }
cp "$stage/Info.plist" "$plist"
cp "$stage/MCP.swift" "$server"
