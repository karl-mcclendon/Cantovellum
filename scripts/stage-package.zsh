#!/bin/zsh
set -euo pipefail
bin=${1:?Pass the SwiftPM binary directory}
config=${2:?Pass debug or release}
stage=${3:?Pass an empty staging directory}
[[ $config == debug || $config == release ]] || exit 2
[[ -d $stage && -z "$(ls -A "$stage")" ]] || exit 2
contents=$stage/Cantovellum.app/Contents
mkdir -p "$contents/MacOS" "$contents/Resources"

function copy_executable {
    local binary=$2 rpath
    install -m 755 "$1" "$binary"
    if codesign -d "$binary" 2>/dev/null; then
        codesign --remove-signature "$binary"
    fi
    while IFS= read -r rpath; do
        case "$rpath" in
            /System/*|/usr/lib/*) continue ;;
            /*) xcrun install_name_tool -delete_rpath "$rpath" "$binary" ;;
        esac
    done < <(otool -l "$binary" | sed -n 's/^ *path \(\/.*\) (offset [0-9][0-9]*)$/\1/p')
    xcrun strip -S "$binary"
    if LC_ALL=C grep -aqF -e /Users/ -e "$PWD/" "$binary"; then
        print -u2 "Local build path found in $binary"
        exit 1
    fi
}

copy_executable "$bin/canto" "$stage/canto"
copy_executable "$bin/Cantovellum" "$contents/MacOS/Cantovellum"
install -m 644 Resources/Info.plist "$contents/Info.plist"
if [[ $config == debug ]]; then
    plutil -replace CFBundleIdentifier -string local.cantovellum.app "$contents/Info.plist"
fi
install -m 644 Resources/Cantovellum.icns "$contents/Resources/Cantovellum.icns"
plutil -insert CFBundleIconFile -string Cantovellum.icns "$contents/Info.plist"
plutil -lint "$contents/Info.plist"
bundle=Cantovellum_Orchestra.bundle
if [[ -d "$bin/$bundle/Contents/Resources" ]]; then
    cp -R "$bin/$bundle" "$stage/"
else
    mkdir -p "$stage/$bundle/Contents"
    cp -R "$bin/$bundle" "$stage/$bundle/Contents/Resources"
fi
cp -R "$stage/$bundle" "$contents/Resources/"
for folder in "$stage" "$contents/Resources"; do
    mkdir -p "$folder/Examples"
    install -m 644 LICENSE LICENSING.md "$folder/"
    install -m 644 Examples/LICENSE.txt "$folder/Examples/"
done
