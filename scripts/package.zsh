#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"
bin=${1:?Pass the SwiftPM binary directory}
config=${2:?Pass debug or release}
for folder in .build dist dist/Examples; do
    [[ ! -L $folder ]] || { print -u2 "Refusing symbolic link at $folder"; exit 1; }
    mkdir -p "$folder"
done
target=dist/Cantovellum.app
if [[ -e $target || -L $target ]]; then
    [[ ! -L $target && -d $target/Contents && ! -L $target/Contents ]] ||
        { print -u2 "Invalid app directory at $target"; exit 1; }
    for entry in "$target"/*(DN); do
        [[ $entry == "$target/Contents" ]] && continue
        [[ $entry == "$target/.DS_Store" && -f $entry && ! -L $entry ]] ||
            { print -u2 "Unexpected file at $entry"; exit 1; }
    done
fi
stage=$(mktemp -d .build/package.XXXXXXXX)
./scripts/stage-package.zsh "$bin" "$config" "$stage"
app=$stage/Cantovellum.app
codesign --force --sign - --timestamp=none "$stage/canto"
codesign --force --sign - --timestamp=none "$app"
codesign --verify --strict "$app"
codesign --verify --strict "$stage/canto"
"$stage/canto" --help >/dev/null

items=(canto Cantovellum_Orchestra.bundle LICENSE LICENSING.md Examples/LICENSE.txt)
backup=$stage/previous/Cantovellum.contents
mkdir -p "$stage/previous/Examples"
function restore_previous {
    if [[ -d $app/Contents ]]; then
        mv "$app/Contents" "$stage/Cantovellum.contents"
    else
        mv "$target/Contents" "$stage/Cantovellum.contents"
    fi
    if [[ -d $backup && ! -e $target/Contents && ! -L $target/Contents ]]; then
        mv "$backup" "$target/Contents"
    fi
    if [[ -d $app ]]; then rmdir "$app"; else rmdir "$target"; fi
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
if [[ -d $target ]]; then
    mv "$target/Contents" "$backup"
    mv "$app/Contents" "$target/Contents"
else
    mv "$app" "$target"
fi
codesign --verify --strict "$target"
trap - EXIT
if [[ -d $app ]]; then rmdir "$app"; fi
rmdir "$stage/Examples"
if [[ -d $backup || -e "$stage/previous/canto" ]]; then
    print "Previous build saved in $stage/previous"
else
    rmdir "$stage/previous/Examples" "$stage/previous" "$stage" 2>/dev/null || true
fi
