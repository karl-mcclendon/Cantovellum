#!/bin/zsh
set -euo pipefail
bin=${1:?Pass the SwiftPM binary directory}
config=${2:?Pass debug, release or distribution}
stage=${3:?Pass an empty staging directory}
[[ $config == debug || $config == release || $config == distribution ]] || exit 2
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

copy_executable "$bin/Cantovellum" "$contents/MacOS/Cantovellum"
install -m 644 Resources/Info.plist "$contents/Info.plist"
folders=("$contents/Resources")
if [[ $config == distribution ]]; then
    copy_executable "$bin/canto" "$contents/MacOS/canto"
else
    copy_executable "$bin/canto" "$stage/canto"
    folders+=("$stage")
    identifier=local.cantovellum.studio
    if [[ $config == debug ]]; then identifier=local.cantovellum.app; fi
    plutil -replace CFBundleIdentifier -string "$identifier" "$contents/Info.plist"
fi
install -m 644 Resources/Cantovellum.icns "$contents/Resources/Cantovellum.icns"
plutil -insert CFBundleIconFile -string Cantovellum.icns "$contents/Info.plist"
plutil -lint "$contents/Info.plist"
for folder in "${folders[@]}"; do
    mkdir -p "$folder/Examples"
    cp -R "$bin/Cantovellum_Orchestra.bundle" "$folder/"
    install -m 644 LICENSE LICENSING.md "$folder/"
    install -m 644 Examples/LICENSE.txt "$folder/Examples/"
done
