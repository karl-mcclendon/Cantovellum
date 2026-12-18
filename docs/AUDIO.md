# Playback and WAV export

Use **Space** to play or pause and **Return** to stop and rewind. Use
**⌘B** for the full mix. The File menu also bounces the current cycle or
selected part. The [CLI](CLI.md) supports inclusive bar ranges and can
combine a range or cycle with a single part.

## Written marks and playback

Playback, audition and WAV export use the part's saved
[articulation map](Plugins.md#map-a-patch). Edits to the library leave
that copy unchanged. Run `canto analyze FILE --playback` to inspect
effective attacks, triggers and conflicts without loading instruments.

- Tied segments join into one attack using the first note's marks. A
  slur applies Legato across separate attacks, including both endpoints.
  A Pizzicato direction applies across the part until Arco.
- Built-in Staccato plays 40% of the written length. Accent adds 18 to
  velocity. Together they give a 480-tick note at velocity 90 a 192-tick
  gate and velocity 108. The written note retains its length and velocity.
- Velocity offsets add and clamp to 1–127. Without a marked switch,
  playback uses the shortest length multiplier, excluding Accent when
  combined with other marks. An active marked switch supplies its own
  multiplier and disables simulated tremolo. Repeated attacks of the same
  pitch cut off the previous note.
- A confirmed keyswitch or CC selects a technique before its attack.
  The player skips redundant switches and restores Normal for ordinary
  notes. Lead time is limited by the previous attack. The first switch
  can run before the start of a seek or bounce. That preparation adds no
  frames to the WAV. Cycle playback prepares the next pass at the boundary.
- The instrument receives generated switches. Insert effects, the written
  score and [MIDI and MusicXML exports](INTERCHANGE.md) omit them.
  Explicit notes and automation remain. One part uses one switch channel.
  Conflicting simultaneous switches, reserved pitches and CC collisions
  stop playback. Split the part or change the map.

With playback paused, click a note to hear its markings and controller
context. **Audition** plays three notes, moving from Normal to the selected
technique and back. **Instrument Setup** uses a separate preview with the
default tempo and no controller, mix or insert settings from the score.
**Part Sound** uses the score tempo and controller values at the playhead.

## Orchestra API

`import Orchestra`, `import ScoreCore`, `import AVFoundation`.

```swift
@MainActor public final class Conductor: ObservableObject {
    public init()
    public let meter: MasterMeter
    @Published public private(set) var isPlaying: Bool
    @Published public private(set) var isLoading: Bool
    @Published public private(set) var tick: Int
    @Published public private(set) var errorMessage: String?
    public func play(_ score: Score, from tick: Int = 0)
    public func stop()
    public func seek(to tick: Int)
    public func audition(_ track: Track, pitch: Int, velocity: Int = 90)
    public func audition(_ track: Track, note: Note, in score: Score)
    public func auditionPassage(_ track: Track, articulation: Articulation,
                                in score: Score, pitch: Int = 72)
    public func update(_ score: Score)
    public func audioUnit(for track: Track,
                          effectIndex: Int? = nil) async throws -> AVAudioUnit
    public func invalidateAudioUnit(trackID: String, effectIndex: Int? = nil)
}
public enum AUHost {
    public static func available() -> [Plugin]
    public static func makeUnit(_ plugin: Plugin) async throws -> AVAudioUnit
    public static func snapshot(_ unit: AVAudioUnit) throws -> Data
}
public enum Mixdown {
    public static func render(_ score: Score, to url: URL,
                              trackID: String? = nil, loop: Bool = false)
        async throws -> RenderStats
}
```

Use `track.playbackPlan` for the resolved attacks and `track.playbackConflicts`
for incompatible mappings. Playback follows the score loop. `stop()` retains
position. Call `update` after editing during playback. The editor opens the
unit's view controller and saves its snapshot on close. A nil effect index
selects the instrument. WAV export covers the full score by default.
Pass `loop: true` for one fixed-length cycle or a track ID for a solo stem.

The result reports `duration` in seconds, linear `samplePeak`,
`peakDBFS` (nil for silence) and `clippedSamples`. The peak covers the stereo
output after clipping and fading, before conversion to 24-bit PCM. The
clipping count includes each channel sample exceeding ±0.99 before limiting.
Loop pre-roll is excluded.

## Playback and rendering

- The same 48 kHz stereo graph feeds the output device and the 24-bit PCM WAV
  writer. The playhead follows the output player's sample position. Playback
  queues roughly 64 ms of audio before device latency.
- Mixer volume, pan, mute, solo and reverb send change during playback. Note
  edits, tempo changes, seeking, routing changes and cycle edits restart the
  graph at the current position. Sustained notes restart their attacks. A
  short gap can occur while instruments reload.
- The default sampler uses the Apple General MIDI sound bank supplied by
  macOS. Pizzicato uses a separate patch for selected string programs.
  Unverified mappings use the standard timing and velocity adjustments.
  Verify patch assignments before enabling switches.
- Each part feeds its inserts, fader and a common hall. A stem renders one
  part with its effects and room send, regardless of mute or solo. Bypassing
  an instrument selects the part's General MIDI program and built-in map.
  Bypassed inserts are skipped. CLI `render --builtin` uses built-in sounds
  for all parts and removes inserts from the preview. The score is unchanged.
- Whole-score exports include two seconds of release. Longer tails fade out
  over the final 10 ms. Cycle exports use the configured range and include
  complete pre-roll passes to carry tails across the boundary, capped at 32
  passes. Both modes support up to one hour of score time per file. The final
  stereo output clips peaks at ±0.99. Reduce track levels for dense mixes.
- Audio Units must be installed, licensed and configured on the rendering Mac.
  Discovery covers instrument, effect and music-effect units. The host
  provides tempo, meter, transport, MIDI scheduling and document state. The
  graph uses the main stereo output and stereo insert input. Additional
  outputs, sidechains and per-plug-in latency compensation are unavailable.
- Audio Unit presets and sample references depend on the plug-in. Save the
  editor state before export. External sample libraries are not embedded in a
  score. Missing active units fail the render and leave existing output
  intact. Use only trusted plug-ins and projects.

## Stereo master meter

At window widths of 1,150 points or more, the transport shows left and right
sample peaks beside Sounds. The meter follows the output playhead during
playback and audition. Each bar covers −60 to 0 dBFS and falls 24 dB per
second. CLIP remains visible for 1.5 seconds after that channel exceeds ±0.99.
Stopping playback clears both readings. VoiceOver and the tooltip report each
channel separately.

The bounce notice reports the peak and total clipped channel samples across
the exported WAV. It excludes cycle pre-roll.
