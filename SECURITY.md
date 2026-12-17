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

Playback and rendering can load installed Audio Units and restore settings
embedded in a score. The editor can reload external changes during playback.
Use only trusted scores and plug-ins in the editor or when passing
`--trust-plugins` to `canto render`.

Use `canto mcp --root DIRECTORY` with a dedicated folder containing working
copies. A connected client can read and edit scores there, including
plug-in settings. Only connect clients you trust.

## Sharing diagnostics

Reproduce with a bundled example or a new score when possible.
`canto read FILE --compact` omits saved Audio Unit state but still
includes the music and score metadata. Review excerpts, logs and screenshots
for private material, credentials and local paths before sharing. Exclude
proprietary presets and samples.
