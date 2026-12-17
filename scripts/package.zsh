#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"
bin=${1:?Pass the SwiftPM binary directory}
config=${2:?Pass debug or release}
mkdir -p .build
stage=$(mktemp -d .build/package.XXXXXXXX)
./scripts/stage-package.zsh "$bin" "$config" "$stage"
app=$stage/Cantovellum.app
codesign --force --sign - --timestamp=none "$stage/canto"
codesign --force --sign - --timestamp=none "$app"
codesign --verify --strict "$app"
codesign --verify --strict "$stage/canto"
"$stage/canto" --help >/dev/null

items=(Cantovellum.app canto LICENSE LICENSING.md Examples/LICENSE.txt)
for folder in dist dist/Examples; do
    [[ ! -L $folder ]] || { print -u2 "Refusing symbolic link at $folder"; exit 1; }
    mkdir -p "$folder"
done
mkdir -p "$stage/previous/Examples"
function restore_previous {
    for item in "${items[@]}"; do
        if [[ ! -e "$stage/$item" && -e "dist/$item" ]]; then
            mv "dist/$item" "$stage/$item"
        fi
        if [[ -e "$stage/previous/$item" || -L "$stage/previous/$item" ]]; then
            mv "$stage/previous/$item" "dist/$item"
        fi
    done
}
trap restore_previous EXIT
for item in "${items[@]}"; do
    if [[ -e "dist/$item" || -L "dist/$item" ]]; then
        mv "dist/$item" "$stage/previous/$item"
    fi
    mv "$stage/$item" "dist/$item"
done
trap - EXIT
rmdir "$stage/Examples"
if [[ -d "$stage/previous/Cantovellum.app" || -e "$stage/previous/canto" ]]; then
    print "Previous build saved in $stage/previous"
else
    rmdir "$stage/previous/Examples" "$stage/previous" "$stage" 2>/dev/null || true
fi
