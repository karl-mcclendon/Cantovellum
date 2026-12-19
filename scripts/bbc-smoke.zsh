#!/bin/zsh
set -eu
cd "${0:A:h:h}"
work=$(mktemp -d "${TMPDIR:-/tmp}/cantovellum-bbc.XXXXXX")
trap 'rm -rf "$work"' EXIT
export TMPDIR="$work"
export CLANG_MODULE_CACHE_PATH="${CLANG_MODULE_CACHE_PATH:-$work/cache}"
resources="$work/Cantovellum_Orchestra.bundle/Contents/Resources"
mkdir -p "$resources"
cp -R Sources/Orchestra/Impulses "$resources/"
target="$(uname -m)-apple-macosx$(plutil -extract LSMinimumSystemVersion raw Resources/Info.plist)"
swiftc -target "$target" -swift-version 5 -package-name Cantovellum -parse-as-library -module-name ScoreCore -emit-library -static \
    -emit-module-path "$work/ScoreCore.swiftmodule" -o "$work/libScoreCore.a" Sources/ScoreCore/*.swift
swiftc -target "$target" -swift-version 5 -package-name Cantovellum -parse-as-library -I "$work" -L "$work" -lScoreCore \
    Sources/Orchestra/*.swift scripts/bbc-smoke.swift -o "$work/bbc-smoke"
"$work/bbc-smoke" "$work"
