#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"
export PATH=/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin:/usr/local/bin

function fail {
    print -ru2 -- "$1"
    exit 1
}

case ${1:-} in
    signed-archive|notarize|notarized-zip|draft-preview|publish-preview) ;;
    *) fail "Unknown distribution step." ;;
esac
[[ -z ${CI:-} && -z ${GITHUB_ACTIONS:-} ]] || fail "Use a local release Mac."
revision=$(git rev-parse --verify HEAD)
changes=$(git status --porcelain --untracked-files=normal)
[[ -z $changes ]] || fail "Review and commit changes before distributing."
[[ ! -L dist && ! -L .build ]] || fail "Refusing symlinked output directories."
mkdir -p dist .build
identity=$(security find-identity -v -p codesigning |
    awk -F'"' -v requested="${DEVELOPER_ID:-}" '$2 ~ /^Developer ID Application: / && (requested == "" || requested == $2) {print $2}')
[[ -n $identity && $identity != *$'\n'* ]] ||
    fail "Select a single valid Developer ID Application certificate by name with DEVELOPER_ID."
team=${identity##*\(}
team=${team%\)}
[[ $team =~ ^[A-Z0-9]{10}$ ]] || fail "Invalid Developer ID team."

version=$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist)
build=$(plutil -extract CFBundleVersion raw Resources/Info.plist)
identifier=$(plutil -extract CFBundleIdentifier raw Resources/Info.plist)
[[ $version == <->.<->.<-> && $build == <-> && $identifier == net.mcclendo.cantovellum ]] ||
    fail "Check the app version, build and identifier."
name="Cantovellum-$version-$build-$(uname -m)-${revision[1,12]}"
archive="$PWD/dist/$name.xcarchive"
product=Products/Applications/Cantovellum.app
work=$(mktemp -d "$PWD/.build/distribution.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT

function verify_app {
    local app=$1 cli=$1/Contents/MacOS/canto file metadata
    local requirement="anchor apple generic and certificate leaf[subject.OU] = \"$team\" and certificate leaf[field.1.2.840.113635.100.6.1.13] exists"
    codesign --verify --strict --deep -R="$requirement and identifier \"$identifier\"" "$app"
    codesign --verify --strict -R="$requirement and identifier \"$identifier.canto\"" "$cli"
    for file in "$cli" "$app"; do
        metadata=$(codesign -dvv "$file" 2>&1)
        [[ $metadata == *'(runtime)'* && $metadata == *'Timestamp='* ]] ||
            fail "Missing hardened runtime or secure timestamp on $file."
    done
}

if [[ $1 == draft-preview || $1 == publish-preview ]]; then
    [[ $team == HU8X9ND592 && $(uname -m) == arm64 ]] || fail "Unexpected publisher or architecture."
    for file in "$name.zip" "$name.zip.sha256"; do
        [[ -f dist/$file && ! -L dist/$file ]] || fail "Run make notarized-zip for this commit first."
    done
    (cd dist && shasum -a 256 "$name.zip" | diff -u "$name.zip.sha256" -)
    zipinfo -1 "dist/$name.zip" | awk '!/^Cantovellum[.]app\// || /\/\.\.\// {bad=1} END {exit bad}' ||
        fail "Unexpected ZIP contents."
    ditto -x -k "dist/$name.zip" "$work/contents"
    app=$work/contents/Cantovellum.app
    verify_app "$app"
    [[ $(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist") == "$version" &&
       $(plutil -extract CFBundleVersion raw "$app/Contents/Info.plist") == "$build" ]] ||
        fail "The ZIP does not match this version and build."
    xcrun stapler validate "$app"
    spctl --assess --type execute -vv "$app"
    source ./scripts/publish-preview.zsh
    publish_preview "$1"
    exit 0
fi

if [[ $1 == signed-archive ]]; then
    [[ ! -e $archive && ! -L $archive ]] || fail "Refusing to replace $archive."
    mkdir "$work/source" "$work/Cantovellum.xcarchive"
    git archive "$revision" | tar -xf - -C "$work/source"
    stage=$work/Cantovellum.xcarchive
    mkdir -p "$stage/Products/Applications"
    (
        cd "$work/source"
        ./scripts/check-public-source.zsh
        make release
        ./scripts/package-smoke.zsh .build/release --unsigned
        ./scripts/stage-package.zsh .build/release distribution "$stage/Products/Applications"
    )
    app=$stage/$product
    cli=$app/Contents/MacOS/canto
    codesign --timestamp --options runtime --identifier "$identifier.canto" --sign "$identity" "$cli"
    codesign --timestamp --options runtime --sign "$identity" "$app"
    verify_app "$app"
    export CANTOVELLUM_SOUND_LIBRARY="$work/sounds.json"
    "$cli" render "$work/source/Examples/Waterside.canto" "$work/demo.wav" --bars 2-4 --builtin |
        jq -e '.samplePeak > 0 and .clippedSamples == 0' >/dev/null

    info=$stage/Info.plist
    plutil -create xml1 "$info"
    plutil -insert ArchiveVersion -integer 2 "$info"
    plutil -insert Name -string Cantovellum "$info"
    plutil -insert SchemeName -string Cantovellum "$info"
    plutil -insert CreationDate -date "$(date -u +'%Y-%m-%dT%H:%M:%SZ')" "$info"
    plutil -insert ApplicationProperties -dictionary "$info"
    plutil -insert ApplicationProperties.ApplicationPath -string Applications/Cantovellum.app "$info"
    plutil -insert ApplicationProperties.SigningIdentity -string "$identity" "$info"
    plutil -insert ApplicationProperties.Team -string "$team" "$info"
    for key in CFBundleIdentifier CFBundleShortVersionString CFBundleVersion; do
        plutil -insert ApplicationProperties."$key" -string "$(plutil -extract "$key" raw "$app/Contents/Info.plist")" "$info"
    done
    mv "$stage" "$archive"
    print "Signed $archive locally. No app was uploaded."
    exit 0
fi

[[ -d $archive && ! -L $archive ]] || fail "Run make signed-archive for this revision first."
verify_app "$archive/$product"
if [[ $1 == notarize ]]; then
    exportPlist=$work/ExportOptions.plist
    plutil -create xml1 "$exportPlist"
    plutil -insert method -string developer-id "$exportPlist"
    plutil -insert destination -string upload "$exportPlist"
    plutil -insert teamID -string "$team" "$exportPlist"
    plutil -insert signingStyle -string manual "$exportPlist"
    plutil -insert signingCertificate -string "$identity" "$exportPlist"
    xcodebuild -exportArchive -archivePath "$archive" -exportOptionsPlist "$exportPlist" -exportPath "$work/export"
    exit 0
fi

for file in "dist/$name.zip" "dist/$name.zip.sha256"; do
    [[ ! -e $file && ! -L $file ]] || fail "Refusing to replace $file."
done
xcodebuild -exportNotarizedApp -archivePath "$archive" -exportPath "$work/export"
app=$work/export/Cantovellum.app
verify_app "$app"
xcrun stapler validate "$app"
spctl --assess --type execute -vv "$app"
ditto -c -k --keepParent "$app" "$work/$name.zip"
(cd "$work" && shasum -a 256 "$name.zip" > "$name.zip.sha256")
mv "$work/$name.zip" "$work/$name.zip.sha256" dist/
print "Verified dist/$name.zip"
