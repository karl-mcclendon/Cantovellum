# Editing an open Cantovellum score

Use the `canto` CLI or MCP for score edits. Keep the composer’s window
current throughout the work.

1. Start with `canto active`. Check `ready` and use the returned file,
   project ID and revision together. If the app is open but unavailable,
   check sandbox access or the MCP root. Run previews and saves with
   the same app access that worked for discovery.
2. At the start of multi-step work and between drafts, send a short
   `canto progress` message naming the musical task. Check `delivered`.
   If false, recheck the active project and connection. Tell the composer
   if live updates remain unavailable. Clear the message with `--done`.
3. Preview each sketch or section on the open file with
   `canto edit --dry-run` as it takes shape. Check `delivered` on each
   preview before reporting that the editor received it. A preview can
   succeed on a temporary copy without reaching the composer's window.
4. When asked to add independent sketches, save each verified sketch
   before starting the next so the composer can audition it. Refresh
   `canto active` after each save and reconcile any concurrent edits.
   For preview-only work or a requested single save, preview the
   accumulated edits after each sketch.

See [Editing a shared score](docs/CLI.md#editing-a-shared-score) for commands.
