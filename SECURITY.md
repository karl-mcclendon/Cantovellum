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
`--trust-plugins` to `canto render`. Opening a score stops playback and
accepts all Audio Unit assignments without confirmation. Playback, audition,
plug-in editing and audio export can run installed plug-ins and apply
settings embedded in the score.

The editor can reload external changes during playback. It accepts
[matching instruments and presets](docs/Plugins.md#reviewing-shared-scores)
from the current Sound Library without prompting. Adding or changing other
Audio Units externally pauses automatic reload for review.

Use `canto mcp --root DIRECTORY` with a dedicated folder containing working
copies. A connected client can read and edit scores there, including
plug-in settings. Only connect clients you trust.

## Sharing diagnostics

Reproduce with a bundled example or a new score when possible.
`canto read FILE --compact` omits saved Audio Unit state but still
includes the music and score metadata. Review excerpts, logs and screenshots
for private material, credentials and local paths before sharing. Exclude
proprietary presets and samples.
