# Playback and audio export

Use **Space** to play or pause and **Return** to stop and rewind. Use
**⌘B** for the full mix. The File menu also bounces the current cycle or
selected part. The [CLI](CLI.md) supports inclusive bar ranges and can
combine a range or cycle with a single part.

Opening a score prepares [trusted sounds](Plugins.md#reviewing-shared-scores)
in the background. Pressing **Play** starts playback as soon as the parts
are ready. If preparation is still running, the editor dims and shows the
current part and progress. **Esc** or **Cancel** returns to editing without
rewinding. Preparation can continue in the background.

## Auxiliary channels

Open **Mixer** with **⌘3**. New scores start with one **Symphonic Hall**
return at −8 dB with 25 ms of pre-delay. Each new part sends to it at
−14 dB. Scores with saved aux channels keep their routing. Scores that
predate aux channels use Symphonic Hall with their saved reverb levels.

Each part feeds its inserts, fader and pan before splitting to the dry mix
and the sends. Adjust one instrument's send in the mixer to
change its depth. Change the return fader to adjust the room for everyone.
Mute a return to compare the mix without it. Solo a return to hear its
output alone. Combine part solo and return solo to isolate one contribution.

The destination above the faders selects the send displayed on every part
and pins its return on the right. Switching destinations preserves all send
levels. **Add Aux** creates and selects a stereo return with its sends off.
Use **Choose room** or **Edit room** to rename it and select a space. The
return's **…** menu lets you move, bounce or remove it. A score supports
eight returns. Choose **Effects Only** and open **FX** for a parallel
Audio Unit chain. Set a third-party reverb to fully wet in its own editor
to avoid adding a second copy of the direct signal. A return with no
processor passes its input through.

### Rooms

| Space | Measurement | Stereo paths | Estimated decay |
| --- | --- | --- | --- |
| Chamber | Detmold Brahmssaal | Two | 1.40 s |
| Stage | St. Paul's, Huddersfield | Four | 2.17 s |
| Symphonic Hall | Detmold Konzerthaus, enhanced | Two | 2.67 s |
| Hall | Saints Marcellino and Pietro, Cremona | Four | 4.18 s |
| Grand Hall | Detmold Konzerthaus, enhanced | Two | 5.05 s |

These are broadband decay estimates from the prepared responses, before
the return controls. The [recording credits](../Sources/Orchestra/Impulses/NOTICE.txt)
identify the sources and processing. The four-path rooms capture both
microphones from each of two stage positions. Two-path responses process
left and right independently.

The built-in convolver feeds the return's insert chain. Adjust pre-delay
from 0 to 250 ms, decay from 25% to 200%, low cut from 20 to 2,000 Hz
and high cut from 2,000 to 20,000 Hz. Decay changes the later reflections
while retaining the first 43 ms of the response.

In the room editor, use **Space → Import Impulse…** to embed a WAV or AIFF
of up to 12 seconds. Choose a wet response with the direct arrival removed.
Mono applies the same response on both sides. Stereo uses left and right.
Four-channel files must use LL, LR, RL, RR in source-first order.
Import resamples to 48 kHz and
normalizes gain. The score stores the audio, so the original path is no
longer required. Check redistribution rights before sharing the score.

### Bounce formats

Press **⌘B** and choose **Format** in the save dialog. All four choices use
the same 48 kHz stereo mix.

| Format | Encoding | Extension |
| --- | --- | --- |
| WAV | 24-bit PCM, the default | `.wav` |
| M4A · AAC | Lossy, 256 kbps | `.m4a` |
| M4A · Apple Lossless | 24-bit ALAC | `.m4a` |
| MP3 | Lossy, 320 kbps | `.mp3` |

Use WAV or Apple Lossless for stems and sample-accurate loops. Some players
include encoder delay or padding when playing AAC and MP3 files.

MP3 uses a local `lame` executable or falls back to `ffmpeg` with
`libmp3lame`. Cantovellum checks `/opt/homebrew/bin`, `/usr/local/bin`,
`/opt/local/bin` and `/usr/bin`. If neither executable is present, the
dialog disables MP3. Allow space for a temporary 24-bit WAV beside the
destination during MP3 export.

### Delivering stems

Choose **Bounce** and select the full mix, dry parts, wet returns, or
one named return. **Cycle only** exports one pass of the saved range.
The bounce button on a part limits the source to that part. The button on
a return preselects that output. A dry stem retains the part's own inserts
and any room sound already present in its samples. An individual return
bounce ignores that return's mute and solo state and retains its gain.

For an adaptive mix, bounce the dry parts and wet returns separately in
WAV or Apple Lossless with identical cycle settings. With deterministic
sources and no clipping, the
two sum to the full mix within PCM rounding. Disable return solo first.
Separate renders of randomized instruments can differ.

## Percussion

Choose [named percussion staves](Plugins.md#untuned-percussion) for
independent one-line parts or a shared five-line staff. Each staff has
one mixer strip. A mapped BBCSO staff uses the **Hits** keyswitch, even
when playback starts in the middle of a passage. A captured custom kit
uses the source keys saved with the instrument. Changing kits matches
hits by ID and rewrites their source keys. An incompatible kit leaves
the part unchanged.

Bypassing a mapped instrument, opening it without the plug-in or using
`--builtin` plays the selected fallback for each hit. A fallback may
approximate several sounds. The original keys, names and layout stay in
the score.

### Whole kits

Choose **Add Part** and search for **Built-in Drum Kit** for General MIDI.
Select a note, press **⌘I** and use **Drum** to change hits. The keyboard in
**Instrument Setup** names the hit under the pointer. The kit uses the
[General MIDI drum map](https://www.somascape.org/midi/basic/gmins.html)
from MIDI 35 to 81. The separate Melodic Tom sound keeps its pitched bank.

To play BBCSO Core, choose **BBCSO Core · Untuned Percussion** in
**Instrument Setup**. **Hits** uses the white keys from C3 to D5. To use
the individual drums, choose a patch articulation such as **Bass Drum 1**
on a note, then choose a pitch highlighted for that articulation in
**Instrument Setup**. Simultaneous hits requiring different switches need
separate parts. Timpani has its own pitched part.

The two kits use different notes. With an unrestricted part, selecting
another sound keeps the MIDI keys. **Use Built-in Temporarily** and CLI
`--builtin` approximate BBCSO hits and selectors with General MIDI drums.
The saved notes and triggers stay intact.

## Written marks and playback

Playback, audition and audio export use the part's saved
[articulation map](Plugins.md#map-a-patch). Edits to the library leave
that copy unchanged. Run `canto analyze FILE --playback` to inspect
effective attacks, triggers and conflicts without loading instruments.

For a recognized BBCSO patch, the player can match a written mark to a
unique, verified switch in the saved preset. The switch must have a
compatible reset. Saved mapping edits take precedence. For example,
Spiccato and Con sordino together select muted spiccato when the patch
has that rule. The score retains both marks. See
[BBCSO Core techniques](https://support.spitfireaudio.com/en/articles/16390288-bbc-symphony-orchestra-core-user-manual)
and [find a written mark](CLI.md#find-a-written-mark).

Generic playback approximates short attacks with shorter gates and
rolls, flutter tongue and multiple tonguing with repeated attacks.
Trills, glissandi, falls, rips and bowed percussion use an ordinary
note without a matching sound. The player preserves the written pitch.
Use a mapped patch to hear the recorded technique.

- Tied segments join into one attack using the first note's marks and
  articulation. A slur applies Legato across separate attacks, including
  both endpoints. A Pizzicato direction applies across the part until Arco.
- Built-in Staccato plays 40% of the written length. Accent adds 18 to
  velocity. Together they give a 480-tick note at velocity 90 a 192-tick
  gate and velocity 108. The written note retains its length and velocity.
- Velocity offsets add and clamp to 1–127. Without a marked switch,
  playback uses the shortest length multiplier, excluding Accent when
  combined with other marks. An active marked switch supplies its own
  multiplier and disables simulated tremolo. Repeated attacks of the same
  pitch cut off the previous note.
- A selected patch articulation replaces written switches and plays the
  full duration without simulated repeats. Velocity offsets still apply.
  If the technique is missing, bypassed, unverified or lacks a compatible
  reset, playback follows the written marks and retains the saved ID and
  last known name.
- A confirmed keyswitch or CC selects a technique before its attack.
  The player skips redundant switches and restores Normal for ordinary
  notes. Lead time is limited by the previous attack. The first switch
  can run before the start of a seek or bounce. That preparation adds no
  frames to the bounce. Cycle playback prepares the next pass at the boundary.
- The instrument receives generated switches. Insert effects, the written
  score and [MIDI and MusicXML exports](INTERCHANGE.md) omit them.
  Explicit notes and automation remain. One part uses one switch channel.
  Conflicting simultaneous switches, reserved pitches and CC collisions
  stop playback. Use **Select Chord** to assign one technique to all
  conflicting notes, split the part or change the map.

Bar ranges and cycles check only the requested passage. Earlier directions,
ties and controller values still apply. The conflict check includes notes
already sounding at the start, so seeking can expose an overlap. The alert
identifies the bar and beat. An existing score can be repaired one conflict at
a time. Use `canto analyze FILE --playback --bars 1` to check the first bar.

With playback paused, click a note to hear its markings and controller
context. **Audition** plays three notes, moving from Normal to the selected
technique and back. **Instrument Setup** uses a separate preview with the
default tempo and no controller, mix or insert settings from the score.
Opening the panel from a part uses the score tempo and controller values
at the playhead.

## Orchestra API

`import Orchestra`, `import ScoreCore`, `import AVFoundation`.

```swift
public struct InstrumentLoadingProgress: Sendable, Equatable {
    public let completed: Int
    public let total: Int
    public let name: String
}
@MainActor public final class Conductor: ObservableObject {
    public init()
    public let meter: MasterMeter
    @Published public private(set) var isPlaying: Bool
    @Published public private(set) var isLoading: Bool
    @Published public private(set) var loadingProgress: InstrumentLoadingProgress?
    @Published public private(set) var tick: Int
    @Published public private(set) var errorMessage: String?
    public func preload(_ score: Score,
                        allowing: (Plugin) -> Bool = { _ in true })
    public func reset()
    public func play(_ score: Score, from tick: Int = 0)
    public func stop()
    public func seek(to tick: Int)
    public func audition(_ track: Track, pitch: Int, velocity: Int = 90)
    public func audition(_ track: Track, note: Note, in score: Score)
    public func auditionPassage(_ track: Track, articulation: Articulation,
                                in score: Score, pitch: Int = 72,
                                playbackTechnique: String? = nil)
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
public enum MixOutput: Equatable, Sendable {
    case mix, dry, wet, aux(String)
}
public enum BounceFormat: String, CaseIterable, Sendable {
    case wav, aac, alac, mp3
}
public enum ImpulseLoader {
    public static func load(_ url: URL) throws -> CustomImpulse
}
public enum Mixdown {
    public static func render(_ score: Score, to url: URL,
                              trackID: String? = nil, loop: Bool = false,
                              output: MixOutput = .mix,
                              format: BounceFormat? = nil,
                              progress: ((Int) -> Void)? = nil)
        async throws -> RenderStats
}
```

The optional render callback reports the percentage of audio frames written
at most once per second. Short bounces can finish without a callback. Use
the returned statistics to confirm the export completed.

Call `preload` on open and after edits while stopped. By default this can
start every enabled plug-in. Pass `allowing` to limit background preparation
to trusted presets. Explicit `play` prepares any remaining parts.
`loadingProgress` reports only a pending playback request. Silent preparation
leaves it nil and `isLoading` false. Use `stop` to cancel pending playback
and `reset` to discard the score and its prepared audio.

Use `track.playbackPlan` for resolved attacks and `score.playbackIssues` for
conflicts. For a half-open tick range, pass `track.playbackPlan(in: range)`
to `track.playbackIssues(in: plan, range: range)`. Each issue includes the
track, affected note IDs, tick and a `message(in: score)` with bar and beat.
`score.newPlaybackIssues(comparedTo: original)` checks edits against the
original score. Compare an attack’s `requestedTechnique` and
`playbackTechnique` to detect a fallback. Playback follows the score loop.
`stop()` retains position. Call `update` after editing during playback.
The editor opens the unit's view controller and saves its snapshot on close.
A nil effect index selects the instrument. Audio export covers the full
score by default. The destination extension selects the format, with AAC
as the default for `.m4a`. Pass `format: .alac` for Apple Lossless.
Pass `loop: true` for one fixed-length cycle or a track ID for a solo stem.

The result reports `duration` in seconds, linear `samplePeak`,
`peakDBFS` (nil for silence) and `clippedSamples`. The peak covers the stereo
output after clipping and fading, before encoding. The
clipping count includes each channel sample exceeding ±0.99 before limiting.
Loop pre-roll is excluded.

## Playback and rendering

- The same 48 kHz stereo graph feeds the output device and the audio file
  writer. The playhead follows the output player's sample position. Playback
  queues roughly 64 ms of audio before device latency.
- With `loopIntro` enabled, playback can start before the cycle. The first
  pass continues through the cycle end. Later passes start at the cycle
  start using the same audio graph, so reverb tails carry across the wrap.
  [Cached BBC Symphony Orchestra parts](Plugins.md#bbc-symphony-orchestra)
  play a separate recording of the repeat. Subsequent repeats crossfade
  for up to 250 ms at the boundary.
  Cycle exports still contain just one pass of the repeating region.
- Mixer volume, pan, mute, solo, sends and return gains change during playback.
  Note edits, tempo changes, seeking, routing, room and cycle edits restart the
  graph at the current position. Live instruments retrigger sustained notes.
  Cached parts resume audio at the exact playhead position. A short gap can
  occur while instruments reload.
- The default sampler uses the Apple General MIDI sound bank supplied by
  macOS. Pizzicato and Bartók pizzicato use a separate plucked patch for
  selected string programs.
  Unverified mappings use the standard timing and velocity adjustments.
  Verify patch assignments before enabling switches.
- A part stem uses the part's inserts and sends regardless of part mute or
  solo. Bypassing its instrument selects the General MIDI program and map.
  Bypassed inserts are skipped. CLI `render --builtin` uses built-in sounds
  for all parts and removes inserts from the preview. It silences any
  effects-only return that relied on those inserts. The score is unchanged.
- Whole-score exports include two seconds of instrument release plus the
  longest active return tail. Each return includes pre-delay, the processed
  response and up to 30 seconds of reported tail per active return insert.
  A 10 ms fade ends the file. Cycle exports use complete pre-roll passes
  covering the release window and append no extra frames. Both modes support
  up to one hour of score time per file. The final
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
the mix before encoding. It excludes cycle pre-roll.
