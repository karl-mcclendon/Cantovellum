# Contributing to Cantovellum

The deployment target is macOS 14 and the package declares Swift tools
5.10. See the [build guide](README.md#build-and-open) for the tested
macOS and Xcode versions. The default checks also require `jq`.

## Report a problem

For suspected vulnerabilities, follow [SECURITY.md](SECURITY.md).
For other bugs, give the commit, macOS version and steps to reproduce.
Start with a copy of a [bundled score](Examples/README.md) and built-in
General MIDI when possible. If the problem depends on an Audio Unit or
MIDI device, include its name and version.

## Verify a change

Run `make check` from the repository root for Swift tests, packaging
checks and the CLI and MCP smoke tests. These checks use macOS audio
components. Third-party Audio Units and physical MIDI hardware need
separate testing.

Keep the pull request focused on one outcome. Describe what changed,
what you tested and any gaps. For a bug fix, add a regression test
when practical. For editor changes, include the steps you tried in the app.

## Contribution terms

Contribute under the [same terms as the project](LICENSING.md).
Apache-2.0 covers software and documentation. CC0-1.0 covers example music.

Submit only material you have the right to contribute under those terms.
Identify third-party sources and their licenses. Describe any AI-generated
material you include and how you reviewed it.

Keep proprietary plug-ins, presets, samples and private scores out of
changes and reports. A `.canto` file can embed plug-in state.
See [how to share diagnostics](SECURITY.md#sharing-diagnostics).
