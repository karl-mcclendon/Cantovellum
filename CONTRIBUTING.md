# Contributing to Cantovellum

Cantovellum is an independently maintained open-source project. The
maintainer sets the roadmap and decides which changes to merge.

## Share feedback

For suspected vulnerabilities, follow the [private reporting instructions](SECURITY.md).
For other feedback, use [GitHub Issues](https://github.com/karl-mcclendon/Cantovellum/issues).

- When **requesting a feature** or sharing feedback on a composition,
  describe your musical goal, where you got stuck and what you wanted
  to hear or change.
- When **reporting a bug**, include the commit, macOS version and steps
  to reproduce. Try a [bundled score](Examples/README.md) and built-in
  General MIDI when possible.
- When **testing compatibility**, include the Audio Unit or MIDI device
  name, version and what you tested. Reports of working setups are welcome too.

## Propose a change

The maintainer accepts code contributions selectively. If you plan to
contribute a bug fix or new feature, discuss your approach with the
maintainer in a new or existing issue before writing code. Architectural
changes are by invitation only.

Documentation corrections can go straight to a pull request. For an
example composition, describe the technique or workflow it demonstrates
so the maintainer can decide whether it fits the collection.

## Verify a change

For code changes, use macOS 27 or later with Xcode 27, Swift tools 6.4,
Make and `jq`. See the [build guide](README.md#build-and-open) for setup.

Run `make check` from the repository root for Swift tests, packaging
checks and the CLI and MCP smoke tests. These checks use macOS audio
components and automatically test [BBC Symphony Orchestra](docs/Plugins.md#local-verification)
when registered. Other third-party Audio Units and physical MIDI hardware
need separate testing.

For changes to the score, test both sides of the
[same session](README.md#work-with-an-agent). Can the agent read what
the composer wrote? Can the composer hear and revise what the agent adds?

For changes that cross the editor and agent tools, try the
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
