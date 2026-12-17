# Orchestra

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
    public func update(_ score: Score)
    public func audioUnit(for track: Track,
                          effectIndex: Int? = nil) async throws -> AVAudioUnit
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

Playback uses the score loop. Stop retains position. Call update after editing
the score during playback. The editor opens the returned unit's view
controller, then saves its snapshot into the matching plugin state on close. A
nil effect index selects the instrument. Default WAV export covers the full
score and adds a two-second release. Set loop to true for a fixed-length
repeat of the loop region with release tails carried over from a pre-roll.
Pass a track ID for a solo stem.

The discardable result reports duration in seconds, linear samplePeak,
peakDBFS (nil for silence) and clippedSamples. The peak covers the stereo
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
  macOS. It provides a fast orchestration preview. Articulations adjust
  duration, attack velocity or repetitions. Pizzicato uses a separate patch
  for built-in bowed strings. Third-party libraries receive notes and MIDI
  controller values, with no automatic library-specific keyswitch mapping.
- Each part feeds its inserts, fader and a common hall. A stem renders one
  part with its effects and room send, regardless of mute or solo. Bypassing
  an instrument selects the part's General MIDI program. Bypassed inserts are
  skipped.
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

At window widths of 1,060 points or more, the transport shows left and right
sample peaks beside Bounce. The meter follows the output playhead during
playback and audition. Each bar covers −60 to 0 dBFS and falls 24 dB per
second. CLIP remains visible for 1.5 seconds after that channel exceeds ±0.99.
Stopping playback clears both readings. VoiceOver and the tooltip report each
channel separately.

The bounce notice reports the peak and total clipped channel samples across
the exported WAV. It excludes cycle pre-roll.
