# Cantovellum security

## Report a vulnerability

[Report a vulnerability privately on GitHub](https://github.com/karl-mcclendon/Cantovellum/security/advisories/new).
Include the app version or commit, macOS version, impact and minimal steps
to reproduce. Keep details, files and proposed fixes out of public issues
and pull requests.

## Updates and tips

**Cantovellum → Check for Updates…** reads the current version from
[cantovellum.mcclendo.net](https://cantovellum.mcclendo.net/version.json).
The app compares versions locally. It sends no scores, account identifiers
or usage history. You choose whether to open the release on GitHub and
install it yourself.

The optional tip link opens GitHub Sponsors in your browser. Cantovellum
never handles payment details or checks whether you have contributed.

## Scores and plug-ins

Use only trusted scores, proposed edits and plug-ins when passing
`--trust-plugins` to `canto render`, `canto listen` or `canto compare`.
An audition can load an Audio Unit supplied by an edit even when the score
stays unchanged. Use `--builtin` to preview without loading Audio Units.

Open only trusted scores in the editor. Opening a score stops playback
without a confirmation prompt. Background preparation can run installed
Audio Units whose presets match the current Sound Library or were trusted
in this session.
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

MCP cannot authorize Audio Unit rendering. Use `builtin: true` to preview
scores that use plug-ins. A client can also use `canto_listen` with `source`
to extract audio from any supported PCM WAV in the root, regardless of
whether the recording came from the selected score. Keep private recordings
outside the shared folder. Sources and outputs must be plain file names
directly inside the root. Symbolic links are rejected.

`canto_listen` and `canto_compare` can send audio directly to the client.
Omitting `output` includes the clip in the tool response, which the client
may log. Supplying a new `.wav` output name writes the clip to that file and
returns metadata only. MCP 2024-11-05 clients must supply an output name.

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
