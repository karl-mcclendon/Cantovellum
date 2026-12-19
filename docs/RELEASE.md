# Releasing Cantovellum

## Source archive

Release from a reviewed checkout with no pending changes. The archive
uses the working tree, so review the source list before packaging.
Use macOS 27 or later with Xcode 27, Make and `jq`. The hosted
[macOS checks](../.github/workflows/ci.yml) use a read-only token and run
`make ci` on Xcode 27 without Developer ID credentials or artifact uploads.
CI verifies ad hoc signed debug packages, the unsigned release payload and
the source archive. Use `make source-archive` to repeat only the archive checks.

```zsh
./scripts/check-public-source.zsh --list
make ci
(cd dist && shasum -a 256 -c Cantovellum-source.zip.sha256)
```

Extract the ZIP into an empty directory. From its `Cantovellum/` directory,
verify the same source without a Git checkout or optional Audio Units.

```zsh
make check
make package
./scripts/cli-smoke.zsh dist/canto
codesign --verify --strict dist/Cantovellum.app
codesign --verify --strict dist/canto
```

Distribute `Cantovellum-source.zip` with its `.sha256` file. Keep the
[licenses and impulse response credits](../LICENSING.md) together. Exclude
personal scores, renders, plug-in presets and machine-specific files.

## Local builds

After editing `Resources/Cantovellum.svg`, run `swift scripts/icon.swift`
to regenerate `Resources/Cantovellum.icns` before packaging.

`make package` builds for the current Mac architecture. It places an
ad hoc signed app and CLI in `dist/` alongside `LICENSE`, `LICENSING.md`
and `Examples/LICENSE.txt`. The app contains the same license files.
Keep `Cantovellum_Orchestra.bundle` next to `canto` when moving the CLI.
The app carries its own copy in `Contents/Resources/`. Each bundle
contains the five impulse responses and their attribution notice.

CI verifies that the app metadata and both executables require macOS 27.0.
Packaging checks both executables for local build paths. It updates the
app directory in place so Finder keeps opening the current build.
The previous build is saved under `.build/package.*/previous/` with
the app's signed `Contents` directory named `Cantovellum.contents`.
To restore it, copy that directory to `Cantovellum.app/Contents`
inside a new, empty app directory. Quit and reopen Cantovellum after
rebuilding to run the new executable.

`make package CONFIG=debug` uses a separate app identifier. Local
signatures do not establish publisher identity or provide notarization.

## Optional Developer ID distribution

Use a clean checkout and a fresh release build. Set the app version, build
number and publisher-controlled bundle identifier before packaging.
Verify any corresponding changes in the package checks. Confirm rights to
redistribute every included asset. Prepare a dedicated disk image folder
containing only the app, CLI, `Cantovellum_Orchestra.bundle` and three
license files.

Sign both executables with a Developer ID Application certificate, a secure
timestamp and the hardened runtime. The app signature covers its enclosed
executable. Use a signing identity configured on your own Mac. From the
dedicated folder, with `DEVELOPER_ID` set to the certificate name, run

```zsh
codesign --force --sign "$DEVELOPER_ID" --timestamp --options runtime canto
codesign --force --sign "$DEVELOPER_ID" --timestamp --options runtime Cantovellum.app
codesign --verify --strict --verbose=2 canto
codesign --verify --strict --verbose=2 Cantovellum.app
```

Test the signed app and CLI with the intended Audio Units. Hardened runtime
library validation can affect third-party plug-ins. Follow Apple's
[packaging guide](https://developer.apple.com/documentation/xcode/packaging-mac-software-for-distribution)
to create and sign a read-only disk image.

Submitting the disk image sends it to Apple. Only a release maintainer
with an existing Keychain profile should perform this step. From the
folder containing the signed image, run

```zsh
xcrun notarytool submit Cantovellum.dmg --keychain-profile "$NOTARY_PROFILE" --wait
```

Require an `Accepted` result and review the submission log. Then attach
and verify the ticket.

```zsh
xcrun stapler staple Cantovellum.dmg
xcrun stapler validate Cantovellum.dmg
spctl --assess --type open --context context:primary-signature -vv Cantovellum.dmg
shasum -a 256 Cantovellum.dmg > Cantovellum.dmg.sha256
```

Test a downloaded copy on a clean Mac before announcing a binary release.
See Apple's [notarization workflow](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow).
