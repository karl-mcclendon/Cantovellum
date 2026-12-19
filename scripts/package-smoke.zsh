#!/bin/zsh
set -euo pipefail
bin=${1:?Pass the SwiftPM binary directory}
bin=${bin:A}
root=${0:A:h:h}
cd "$root"
impulses=$root/Sources/Orchestra/Impulses
work=$(mktemp -d "$root/.build/package-test.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
mkdir "$work/scripts" "$work/Examples"
cp scripts/{package,stage-package}.zsh "$work/scripts/"
cp -R Resources LICENSE LICENSING.md "$work/"
cp Examples/LICENSE.txt "$work/Examples/"
cd "$work"

function verify_payload {
    local folder=$1 expected=$2 file binary
    local contents=$folder/Cantovellum.app/Contents
    local plist=$contents/Info.plist cli=$folder/canto resources=$folder
    if [[ $expected == net.mcclendo.cantovellum ]]; then
        cli=$contents/MacOS/canto
        resources=$contents/Resources
        [[ $(ls -A "$folder") == Cantovellum.app ]]
    fi
    local minimum
    minimum=$(plutil -extract LSMinimumSystemVersion raw "$plist")
    [[ $minimum == 27.0 ]] || { print -u2 "Expected a macOS 27.0 minimum in $plist"; exit 1; }
    [[ $(plutil -extract CFBundleIdentifier raw "$plist") == "$expected" ]]
    [[ $(plutil -extract CFBundleDocumentTypes.0.LSItemContentTypes.0 raw "$plist") == net.mcclendo.cantovellum.score ]]
    [[ $(plutil -extract UTExportedTypeDeclarations.0.UTTypeIdentifier raw "$plist") == net.mcclendo.cantovellum.score ]]
    [[ $(/usr/libexec/PlistBuddy -c 'Print :UTExportedTypeDeclarations:0:UTTypeTagSpecification:public.filename-extension:0' "$plist") == canto ]]
    [[ $(plutil -extract CFBundleIconFile raw "$plist") == Cantovellum.icns ]]
    cmp Resources/Cantovellum.icns "$contents/Resources/Cantovellum.icns"
    for file in LICENSE LICENSING.md Examples/LICENSE.txt; do
        cmp "$file" "$resources/$file"
        cmp "$file" "$contents/Resources/$file"
    done
    for file in {chamber,stage,symphonic,hall,grand}.wav NOTICE.txt; do
        [[ -s "$impulses/$file" ]]
        cmp "$impulses/$file" "$resources/Cantovellum_Orchestra.bundle/Contents/Resources/Impulses/$file"
        cmp "$impulses/$file" "$contents/Resources/Cantovellum_Orchestra.bundle/Contents/Resources/Impulses/$file"
    done
    for binary in "$cli" "$contents/MacOS/Cantovellum"; do
        [[ $(xcrun vtool -show-build "$binary" | awk '$1 == "minos" {print $2}') == "$minimum" ]] ||
            { print -u2 "Expected a macOS $minimum minimum in $binary"; exit 1; }
        nm -a "$binary" > symbols
        if LC_ALL=C grep -aqF -e /Users/ -e "$root/" -e "$bin/" symbols "$binary"; then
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
    mkdir delivery
    ./scripts/stage-package.zsh "$bin" distribution delivery
    verify_payload delivery net.mcclendo.cantovellum
    app=delivery/Cantovellum.app
    cli=$app/Contents/MacOS/canto
    codesign --sign - --options runtime --timestamp=none "$cli"
    codesign --sign - --options runtime --timestamp=none "$app"
    codesign --verify --strict --deep "$app"
    export CANTOVELLUM_SOUND_LIBRARY="$work/sounds.json"
    "$cli" demo delivery.canto >/dev/null
    "$cli" render delivery.canto delivery.wav --builtin --bars 1 --bus wet | jq -e '.samplePeak > 0' >/dev/null
    print "Unsigned release payload checks passed"
    exit 0
fi

./scripts/package.zsh "$bin" debug
verify_signed_package dist local.cantovellum.app
appID=$(stat -f %i dist/Cantovellum.app)
old=$(stat -f %i dist/Cantovellum.app/Contents)
touch dist/Examples/keep.canto dist/keep.wav dist/Cantovellum.app/.DS_Store
./scripts/package.zsh "$bin" release
verify_signed_package dist local.cantovellum.studio
export CANTOVELLUM_SOUND_LIBRARY="$work/sounds.json"
dist/canto demo sample.canto >/dev/null
dist/canto render sample.canto wet.wav --bars 1 --bus wet | jq -e '.samplePeak > 0' >/dev/null
mkdir standalone
cp dist/canto standalone/
if standalone/canto render sample.canto missing.wav --bars 1 --bus wet 2>missing.json; then exit 1; fi
jq -e '.error.message | contains("impulse response")' missing.json >/dev/null
[[ ! -e missing.wav ]]
[[ $appID == $(stat -f %i dist/Cantovellum.app) ]]
[[ -z $(find .build -name '*.app' -print -quit) ]]
previous=(.build/package.*/previous/Cantovellum.contents)
[[ $old == $(stat -f %i "$previous[1]") ]]
[[ -f dist/Examples/keep.canto && -f dist/keep.wav && -f dist/Cantovellum.app/.DS_Store ]]
mv "${previous[1]:h}" restored
mkdir restored/Cantovellum.app
mv restored/Cantovellum.contents restored/Cantovellum.app/Contents
verify_signed_package restored local.cantovellum.app

mkdir fail
cat > fail/codesign <<'SH'
#!/bin/zsh
if [[ $* == '--verify --strict dist/Cantovellum.app' ]]; then
    touch fail/triggered
    exit 1
fi
exec /usr/bin/codesign "$@"
SH
chmod +x fail/codesign
payload=(dist/Cantovellum.app/Contents dist/canto dist/Cantovellum_Orchestra.bundle)
before=$(stat -f %i "${payload[@]}")
if PATH="$work/fail:$PATH" ./scripts/package.zsh "$bin" debug; then exit 1; fi
[[ -f fail/triggered && $before == "$(stat -f %i "${payload[@]}")" ]]
[[ -z $(find .build -name '*.app' -print -quit) ]]
verify_signed_package dist local.cantovellum.studio
print "Cantovellum package checks passed"
