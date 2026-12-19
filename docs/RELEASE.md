# Releasing Cantovellum

## Source archive

Release from a reviewed checkout with no pending changes. The archive
uses the working tree, so review the source list before packaging.
Use macOS 27 or later with Xcode 27, Make and `jq`. The hosted
[macOS checks](../.github/workflows/ci.yml) use a read-only token and run
`make ci` on Xcode 27 without Developer ID credentials or artifact uploads.
CI verifies local packages, the bundled agent tool in the release app and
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

## Developer ID distribution

Use a Mac signed in to Xcode with the release team's Apple Account.
Keep the Developer ID Application private key in the login Keychain.
GitHub Pages and CI need no signing credentials. The release commands
use Xcode's account session and require no app-specific password or
App Store Connect API key.

Set the version and build in `Resources/Info.plist`. Review the commit,
run `make ci` and start with a clean checkout. If more than one Developer
ID Application identity is installed, set `DEVELOPER_ID` to the full
certificate name shown by `security find-identity -v -p codesigning`.

1. Run `make signed-archive`. This builds a fresh copy of the commit,
   signs the embedded CLI and the app with the hardened runtime and Apple
   timestamps, verifies both signatures and renders an excerpt. The
   resulting Xcode archive in `dist/` stays on the Mac.
2. Test the signed app in `Products/Applications` inside the archive.
   Check playback and export with the intended Audio Units. Confirm
   **Cantovellum → Copy Agent Command Path** identifies the embedded
   `Contents/MacOS/canto` executable. Review the archive contents.
3. Run `make notarize` to submit the signed app to Apple through Xcode
   for [notarization](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution).
   This step sends a copy to Apple. It does not publish a release.
4. Once Apple accepts the submission, run `make notarized-zip` on the
   same revision. Xcode exports the app with its ticket. The script
   verifies the signatures, ticket and Gatekeeper assessment before
   creating a ZIP and SHA-256 checksum in `dist/`. If Apple is still
   processing the app, retry the export without submitting again.

## Publish the Mac preview

Create a draft GitHub Release for the exact signed commit. Use a tag
such as `v0.1.0` matching the app version. Attach only the verified ZIP
and its checksum, preserving both filenames. Keep the Xcode archive
and distribution logs local.

Publish the draft as a pre-release. Wait for **Verify Mac download** to
pass before linking the ZIP from the website. On a fresh Mac, the job
downloads both assets anonymously, checks the commit, checksum, publisher,
version, notarization ticket and Gatekeeper assessment, then renders a bar
of the demo. It requires no signing credentials.

Use the tag-specific download URL on `gh-pages`. Keep the source link
and show the minimum macOS version and supported processor beside the
download. Verify the link and checksum through the public site.
