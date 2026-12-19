#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"
export LC_ALL=C TZ=UTC
unset ZIPINFO ZIPINFOOPT UNZIP UNZIPOPT

archive=Cantovellum-source.zip
(cd dist && shasum -a 256 "$archive" | diff -u "$archive.sha256" -)
work=$(mktemp -d dist/.source-test.XXXXXXXX)
trap 'rm -rf -- "$work"' EXIT
./scripts/check-public-source.zsh --list > "$work/files"
sed 's,^,Cantovellum/,' "$work/files" > "$work/expected"
zipinfo -1 "dist/$archive" | diff -u "$work/expected" -
if grep -E '(^|/)(\.git|\.build|\.swiftpm|dist|DerivedData|xcuserdata|\.env|\.DS_Store|__MACOSX)(/|$)' "$work/files"; then
    print -u2 "Unexpected private or generated files in source archive"
    exit 1
fi
zipinfo -lT-h-t "dist/$archive" | awk '
    $1 !~ /^-/ || $5 !~ /^[bt]-$/ || $8 != "20000101.000000" {
        print "Unexpected ZIP metadata", $0
        exit 1
    }'
unzip -q "dist/$archive" -d "$work"
root=$work/Cantovellum
for file in LICENSE Examples/LICENSE.txt LICENSING.md Package.swift Makefile \
    Sources/Orchestra/Impulses/{chamber,stage,symphonic,hall,grand}.wav \
    Sources/Orchestra/Impulses/NOTICE.txt scripts/prepare-impulses.py \
    .github/workflows/ci.yml Resources/Cantovellum.{svg,icns} scripts/icon.swift scripts/distribute.zsh docs/RELEASE.md; do
    [[ -s "$root/$file" ]] || { print -u2 "Missing $file in source archive"; exit 1; }
done
while IFS= read -r file; do
    cmp "$file" "$root/$file"
    if [[ $file == scripts/*.zsh && ! -x "$root/$file" ]]; then
        print -u2 "Missing execute permission for $file"
        exit 1
    fi
done < "$work/files"
print "Cantovellum source archive and checksum verified"
