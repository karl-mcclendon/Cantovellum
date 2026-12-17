#!/bin/zsh
set -euo pipefail
bin=${1:?Pass the SwiftPM binary directory}
bin=${bin:A}
cd "${0:A:h:h}"
work=$(mktemp -d "$PWD/.build/package-test.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
mkdir "$work/scripts" "$work/Examples"
cp scripts/{package,stage-package}.zsh "$work/scripts/"
cp -R Resources LICENSE LICENSING.md "$work/"
cp Examples/LICENSE.txt "$work/Examples/"
cd "$work"

function verify_payload {
    local folder=$1 expected=$2 file binary
    local contents=$folder/Cantovellum.app/Contents
    local plist=$contents/Info.plist
    [[ $(plutil -extract CFBundleIdentifier raw "$plist") == "$expected" ]]
    [[ $(plutil -extract CFBundleDocumentTypes.0.LSItemContentTypes.0 raw "$plist") == local.cantovellum.score ]]
    [[ $(plutil -extract UTExportedTypeDeclarations.0.UTTypeIdentifier raw "$plist") == local.cantovellum.score ]]
    [[ $(/usr/libexec/PlistBuddy -c 'Print :UTExportedTypeDeclarations:0:UTTypeTagSpecification:public.filename-extension:0' "$plist") == canto ]]
    [[ $(plutil -extract CFBundleIconFile raw "$plist") == Cantovellum.icns ]]
    cmp Resources/Cantovellum.icns "$contents/Resources/Cantovellum.icns"
    for file in LICENSE LICENSING.md Examples/LICENSE.txt; do
        cmp "$file" "$folder/$file"
        cmp "$file" "$contents/Resources/$file"
    done
    for binary in "$folder/canto" "$contents/MacOS/Cantovellum"; do
        nm -a "$binary" > symbols
        if LC_ALL=C grep -aqF -e /Users/ -e "$bin/" symbols "$binary"; then
            print -u2 "Local build path found in $binary"
            exit 1
        fi
    done
}

function verify_signed_package {
    local folder=$1 expected=$2
    verify_payload "$folder" "$expected"
    codesign --verify --strict "$folder/canto"
    codesign --verify --strict "$folder/Cantovellum.app"
    codesign -dv "$folder/Cantovellum.app" 2>&1 | grep -Fx "Identifier=$expected"
}

if [[ ${2:-} == --unsigned ]]; then
    mkdir check
    ./scripts/stage-package.zsh "$bin" release check
    verify_payload check local.cantovellum.studio
    print "Unsigned release payload checks passed"
    exit 0
fi

./scripts/package.zsh "$bin" debug
verify_signed_package dist local.cantovellum.app
old=$(stat -f %i dist/Cantovellum.app)
touch dist/Examples/keep.canto dist/keep.wav
./scripts/package.zsh "$bin" release
verify_signed_package dist local.cantovellum.studio
previous=(.build/package.*/previous/Cantovellum.app)
[[ $old == $(stat -f %i "$previous[1]") ]]
[[ -f dist/Examples/keep.canto && -f dist/keep.wav ]]
verify_signed_package "${previous[1]:h}" local.cantovellum.app
print "Cantovellum package checks passed"
