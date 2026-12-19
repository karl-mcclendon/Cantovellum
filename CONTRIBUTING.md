# Contributing to Cantovellum

Cantovellum is built for composers and AI agents to write music together.
For changes to the score, consider both sides of the
[same session](README.md#work-with-an-agent). Can the agent read what
the composer wrote? Can the composer hear and revise what the agent adds?

Use macOS 27 or later with Xcode 27, Swift tools 6.4 and Make.
See the [build guide](README.md#build-and-open) for setup.
The default checks also require `jq`.

## Report a problem

For suspected vulnerabilities, follow [SECURITY.md](SECURITY.md).
For other bugs, give the commit, macOS version and steps to reproduce.
Start with a copy of a [bundled score](Examples/README.md) and built-in
General MIDI when possible. If the problem depends on an Audio Unit or
MIDI device, include its name and version.

## Verify a change

Run `make check` from the repository root for Swift tests, packaging
checks and the CLI and MCP smoke tests. These checks use macOS audio
components and automatically test [BBC Symphony Orchestra](docs/Plugins.md#local-verification)
when registered. Other third-party Audio Units and physical MIDI hardware
need separate testing.

For a change that crosses the editor and agent tools, try the
[violin example](docs/CLI.md#preview-the-violin-answer). Check the draft
against your selection, listen to both versions and verify that a saved
edit can be revised by hand and read back by the agent.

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
