#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"
export LC_ALL=C TZ=UTC COPYFILE_DISABLE=1
unset ZIP ZIPOPT

archive=Cantovellum-source.zip
[[ ! -L dist ]] || { print -u2 "Refusing to write through a dist symlink"; exit 1; }
mkdir -p dist
stage=$(mktemp -d dist/.source.XXXXXXXX)
trap 'rm -rf -- "$stage"' EXIT
./scripts/check-public-source.zsh --list > "$stage/files"

while IFS= read -r file; do
    target=$stage/Cantovellum/$file
    mkdir -p "${target:h}"
    mode=644
    if [[ $file == scripts/*.zsh ]]; then
        mode=755
    fi
    install -m "$mode" "$file" "$target"
done < "$stage/files"

(
    cd "$stage"
    find Cantovellum -type f -exec touch -t 200001010000 {} +
    sed 's,^,Cantovellum/,' files | zip -qX "$archive" -@
    shasum -a 256 "$archive" > "$archive.sha256"
)
mv -f "$stage/$archive" "$stage/$archive.sha256" dist/
