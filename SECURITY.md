# Cantovellum security

## Report a vulnerability

This source preview tracks `main`. Include the affected commit, macOS
version, impact and minimal steps to reproduce in your **private** report.

On GitHub, use **Security and quality → Report a vulnerability** if
[private reporting](https://docs.github.com/en/code-security/how-tos/report-and-fix-vulnerabilities/report-privately)
is enabled. If the option is missing, open an issue asking only for a
private security contact. Keep technical details, files and proposed
fixes out of public issues and pull requests.

## Scores and plug-ins

Use only trusted scores and plug-ins in the editor or when passing
`--trust-plugins` to `canto render`. Opening a score stops playback without
a confirmation prompt. Background preparation can run installed Audio Units
whose presets match the current Sound Library or were trusted in this session.
Unrecognized presets and inserts wait for an audio action. Playback, audition,
plug-in editing and audio export can run these plug-ins and apply settings
embedded in the score.

The editor can reload external changes during playback. It accepts
[matching instruments and presets](docs/Plugins.md#reviewing-shared-scores)
from the current Sound Library without prompting. Adding or changing other
Audio Units externally pauses automatic reload for review.

## MCP access

Only connect clients you trust. Use `canto mcp --root DIRECTORY` with a
dedicated folder of working copies. The root restricts scores, imports
and exports. Clients can read and edit scores there, including presets.
Importing an impulse copies the audio into the project. Full reads and
previews can include those samples. Only share scores with recordings you
have permission to redistribute.

By default, a trusted MCP client can save a sound in the shared library
and assign it in a score. The editor accepts that instrument and preset
without further confirmation. Clients can also read, update and remove sounds
and change defaults for future parts. Full edit previews and score reads can
expose Audio Unit preset data. Library changes leave copies in scores intact.

Use [`--isolated-sounds`](docs/CLI.md#mcp-over-stdio) to restrict library
operations to `.cantovellum-sounds.json` in the root. This also preserves
the previous MCP behavior. Restart the server after updating `canto` or
changing its arguments.

## Sharing diagnostics

Reproduce with a bundled example or a new score when possible.
`canto read FILE --compact` omits impulse samples and saved Audio Unit state.
It includes music and score metadata. Review excerpts, logs and screenshots
for private material, credentials and local paths before sharing. Exclude
proprietary presets and samples.
