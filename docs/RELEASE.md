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

Run `make set-version VERSION=0.1.1 BUILD=2` with the next version and
build to update the app and MCP server together. Add the release notes,
review and commit the changes, then run `make ci` on a clean checkout.
If more than one Developer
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

Before signing, increment both version and build and add a
`## 0.1.1`-style heading with release notes to [CHANGES.md](CHANGES.md).
Push the reviewed commit to `main`. Keep the primary checkout clean and
on that commit on `main`. Use the GitHub CLI on the release Mac. Keep
the Xcode archive and distribution logs local.

After `make notarized-zip`, run these commands on the same commit.

1. `make draft-preview` checks the ZIP, signatures, notarization and
   Gatekeeper, previews the link changes locally and waits for source CI.
   It creates a draft containing the ZIP and checksum and downloads both
   for a byte comparison. Review the draft before publication.
2. `make publish-preview` repeats verification, then publishes the
   immutable pre-release. This locks the tag and assets. The command can
   also create the draft if you skipped the separate review step.
3. The command waits for **Verify Mac download** on a fresh Mac and checks
   the anonymous public downloads against the local files. After those
   checks pass, it updates `README.md`, `website/index.html` and
   `website/version.json` in one commit on `main`. It pushes the commit
   and waits for [Deploy website](../.github/workflows/pages.yml).

If download verification fails, fix the issue and rerun `make publish-preview`
from the same release commit with a clean, synced checkout. It checks existing
assets without overwriting them. If deployment fails after the link commit,
fix the website or rerun **Deploy website** on `main`. For a changed binary,
increment the version and build and sign a fresh archive.
