import AVFoundation
@testable import Orchestra
import ScoreCore
import XCTest

final class PlaybackPlanTests: XCTestCase {
    private func keys(_ notes: [Note], delay: Int = 0) throws -> Track {
        let normal = SoundTrigger(kind: .keyswitch, number: 1, value: 96, leadTicks: delay)
        let short = SoundTrigger(kind: .keyswitch, number: 2, value: 96, leadTicks: delay)
        let pulse = SoundTrigger(kind: .keyswitch, number: 3, value: 96, leadTicks: delay)
        let preset = SoundPreset(name: "Flute", program: 73, revision: 1, instrument: Plugin(), mappings: [
            ArticulationMapping(written: .normal, technique: "Long", trigger: normal),
            ArticulationMapping(written: .staccato, technique: "Short", trigger: short),
            ArticulationMapping(written: .tremolo, technique: "Flutter", trigger: pulse)
        ])
        var track = Track(name: "Bob", program: 73, notes: notes)
        try track.applySound(preset)
        return track
    }

    private func performance(_ track: Track, from tick: Int = 0, end: Int = 1920) throws -> Performance {
        try Performance([track], range: tick..<end, time: MusicalTime(Score(tempo: 120), cycling: false))
    }

    func testKeyswitchesReturnToNormalAndSampledShortKeepsWrittenGate() throws {
        let track = try keys([Note(), Note(start: 480, articulation: .staccato), Note(start: 960)])
        let events = try performance(track).events
        let switches = events.filter { $0.generated }
        XCTAssertEqual(switches.map(\.key), [1, 1, 2, 2, 1, 1])
        XCTAssertEqual(switches.map(\.status), [0x90, 0x80, 0x90, 0x80, 0x90, 0x80])
        XCTAssertEqual(events.filter { $0.frame == 24_000 }.map(\.key), [60, 2, 60])
        XCTAssertEqual(events.filter { !$0.generated && $0.status == 0x80 }.map(\.frame), [24_000, 48_000, 72_000])
        XCTAssertEqual(try performance(track, from: 500).events.first?.key, 2)
        XCTAssertEqual(try performance(track, from: 960).events.first?.key, 1)
        XCTAssertEqual(track.notes.count, 3)
    }

    func testLeadAtSeekAndLoopRestartHonorsPreviousAttack() throws {
        let track = try keys([Note(), Note(start: 480, articulation: .staccato)], delay: 20)
        let loop = try performance(track, end: 960)
        XCTAssertEqual(loop.events.first?.frame, -1000)
        let prepared = loop.preparing(loop)
        XCTAssertEqual(prepared.events.filter { $0.generated && $0.status == 0x90 }.map(\.frame),
                       [-1000, 23_000, 47_000])
        let seek = try performance(track, from: 955, end: 960)
        let events = seek.preparing(loop).events
        XCTAssertEqual(events.filter { $0.generated && $0.status == 0x90 }.map(\.frame), [-1000, 1])
        XCTAssertEqual(events.filter { !$0.generated && $0.status == 0x90 }.map(\.frame), [0])
    }

    func testIntroArmsTheFirstRepeatAndRestoresControllersAtTheCycleStart() throws {
        var track = try keys([Note(articulation: .tremolo), Note(start: 480, articulation: .staccato),
                              Note(start: 960)], delay: 20)
        track.controls = [Control(tick: 240, number: 11, value: 74),
                          Control(tick: 960, number: 11, value: 42),
                          Control(tick: 1200, number: 64, value: 127)]
        let score = Score(tempo: 120, bars: 1, tracks: [track], loopStart: 480, loopEnd: 1440,
                          loopEnabled: true, loopIntro: true)
        let time = MusicalTime(score, cycling: true)
        let first = try Performance([track], range: 0..<1440, time: time)
        let loop = try Performance([track], range: 480..<1440, time: time)
        let switches = first.preparing(loop).events.filter { $0.generated && $0.status == 0x90 }
        XCTAssertEqual(switches.map(\.key), [3, 2, 1, 2])
        XCTAssertEqual(switches.map(\.frame), [-1000, 23_000, 47_000, 71_000])
        let repeated = loop.preparing(loop).events
        XCTAssertEqual(repeated.filter { $0.generated && $0.status == 0x90 }.map(\.frame), [-1000, 23_000, 47_000])
        XCTAssertEqual(repeated.filter { $0.status == 0xb0 && $0.key == 11 }.map(\.value), [74, 42])
        XCTAssertEqual(repeated.filter { $0.status == 0xb0 && $0.key == 64 }.map(\.value), [0, 127, 0])
    }

    func testChasedZeroDynamicsArePrimedOnlyOnTheBBCInstrumentBeforePlayback() throws {
        var track = try keys([Note(duration: 960)], delay: 24)
        var sound = track.currentSound
        sound.instrument = Plugin(subtype: "Sant", manufacturer: "SpFi")
        try track.applySound(sound)
        track.controls = [
            Control(number: 1, value: 50), Control(tick: 120, number: 1, value: 0),
            Control(tick: 600, number: 1, value: 70)
        ]
        let other = Track(notes: [Note(duration: 960)], controls: track.controls)
        let score = Score(tempo: 120, tracks: [other, track], loopStart: 240, loopEnd: 960, loopEnabled: true)
        let loop = try Performance(score.tracks, range: score.loopStart..<score.loopEnd,
                                   time: MusicalTime(score, cycling: true))
        let cycle = loop.preparing(loop)
        let first = cycle.primingBBCDynamics(on: [1])
        let controllers = first.events.filter { $0.status == 0xb0 && $0.track == 1 }
        let lead = try XCTUnwrap(controllers.first)
        XCTAssertTrue(lead.generated)
        XCTAssertLessThanOrEqual(lead.frame, -AudioGraph.block)
        XCTAssertEqual(controllers.map(\.key), [1, 1, 1])
        XCTAssertEqual(controllers.map(\.value), [1, 0, 70])
        XCTAssertEqual(controllers.dropFirst().first?.frame, 0)
        XCTAssertEqual(first.events.filter { $0 != lead }, cycle.events)
        XCTAssertEqual(first.events.map(\.frame), first.events.map(\.frame).sorted())
        XCTAssertEqual(first.frames, cycle.frames)
    }

    func testBBCPrimingLeavesOtherControlsAndLaterZeroDynamicsAlone() throws {
        let plugin = Plugin(subtype: "Sant", manufacturer: "SpFi")
        var track = Track(notes: [Note()], controls: [
            Control(number: 1, value: 38), Control(number: 7, value: 0), Control(number: 11, value: 0),
            Control(tick: 120, number: 1, value: 0)
        ], instrument: plugin)
        let plan = try performance(track)
        XCTAssertEqual(plan.primingBBCDynamics(on: [0]).events, plan.events)

        track.controls = []
        let selector = SoundTrigger(kind: .controller, number: 1, value: 0)
        let normal = ArticulationMapping(written: .normal, technique: "Long", trigger: selector)
        try track.applySound(SoundPreset(name: "Piano", program: 0, instrument: plugin, mappings: [normal]))
        let switched = try performance(track)
        XCTAssertEqual(switched.primingBBCDynamics(on: [0]).events, switched.events)
    }

    func testOneSampledTremoloAndCompatibleAccent() throws {
        var note = Note(velocity: 90)
        note.marks = [.accent, .tremolo]
        let track = try keys([note])
        let events = try performance(track).events
        let attacks = events.filter { !$0.generated && $0.status == 0x90 }
        XCTAssertEqual(attacks.map(\.value), [108])
        XCTAssertEqual(events.filter { !$0.generated && $0.status == 0x80 }.map(\.frame), [24_000])
        XCTAssertEqual(events.first?.key, 3)
    }

    func testPitchControllerAndChordConflictsAreActionable() throws {
        let reserved = try keys([Note(pitch: 1)])
        XCTAssertTrue(reserved.playbackConflicts.first?.contains("MIDI 1") == true)
        XCTAssertThrowsError(try performance(reserved))
        let chord = try keys([Note(), Note(pitch: 62, articulation: .staccato)])
        XCTAssertTrue(chord.playbackConflicts.first?.contains("tick 0") == true)
        XCTAssertThrowsError(try performance(chord))
        var combined = Note()
        combined.marks = [.staccato, .tremolo]
        XCTAssertThrowsError(try performance(keys([combined])))
        var controller = Track(controls: [Control(number: 11, value: 94)])
        try controller.applySound(pressure(Plugin()))
        XCTAssertTrue(controller.playbackConflicts.first?.contains("CC 11") == true)
        XCTAssertEqual(controller.playbackIssues(in: controller.playbackPlan).first?.controller, 11)
        XCTAssertThrowsError(try performance(controller))
    }

    func testSimulatedTremoloConflictsOnlyAtActiveRepeatedAttacks() throws {
        let pulse = Note(id: "pulse", pitch: 60, duration: 480, articulation: .tremolo)
        let short = Note(id: "short", pitch: 62, start: 240, articulation: .staccato)
        var track = try keys([pulse, short])
        var preset = track.currentSound
        preset.mappings.removeAll { $0.written == .tremolo }
        try track.applySound(preset)
        let issues = track.playbackIssues(in: track.playbackPlan)
        XCTAssertEqual(issues.map(\.kind), ["incompatible_techniques"])
        XCTAssertEqual(issues.first?.tick, 240)
        XCTAssertEqual(issues.first?.noteIDs, ["pulse", "short"])
        XCTAssertThrowsError(try performance(track)) { error in
            XCTAssertEqual(error.localizedDescription, issues.first?.message)
        }
        for start in [241, 480] {
            track.notes[1].start = start
            XCTAssertTrue(track.playbackConflicts.isEmpty)
            XCTAssertNoThrow(try performance(track))
        }
        track.notes[1].start = 240
        track.notes[1].pitch = pulse.pitch
        XCTAssertTrue(track.playbackConflicts.isEmpty)
        XCTAssertNoThrow(try performance(track))
    }

    func testSeekChecksOnlyNotesStillHeldAtTheRestart() throws {
        let track = try keys([Note(id: "long", pitch: 60, duration: 480),
                              Note(id: "short", pitch: 62, start: 120, duration: 240, articulation: .staccato)])
        XCTAssertTrue(track.playbackConflicts.isEmpty)
        XCTAssertNoThrow(try performance(track))
        for tick in [120, 240] {
            let issues = track.playbackIssues(in: track.playbackPlan, from: tick)
            XCTAssertEqual(issues.map(\.tick), [tick])
            XCTAssertEqual(issues.first?.noteIDs, ["long", "short"])
            XCTAssertThrowsError(try performance(track, from: tick)) { error in
                XCTAssertEqual(error.localizedDescription, issues.first?.message)
            }
        }
        XCTAssertNoThrow(try performance(track, from: 360))
    }

    func testBypassAndUnverifiedPatchUseSoftwareWithoutSendingSwitches() throws {
        let track = try keys([Note(articulation: .staccato)])
        var bypassed = track
        bypassed.instrument?.bypass = true
        var changed = track
        changed.instrument?.state = Data([0, 1])
        var bbc = track.currentSound
        bbc.applyTemplate(.bbcsoCoreFlute)
        var suggested = track
        try suggested.applySound(bbc)
        for preview in [bypassed, changed, suggested] {
            let events = try performance(preview).events
            XCTAssertFalse(events.contains(where: \.generated))
            XCTAssertEqual(events.last?.frame, 9_600)
            XCTAssertEqual(preview.playbackPlan.first?.mappings.first?.technique, "Shorten note")
        }
        XCTAssertEqual(suggested.currentSound.mapping(for: .staccato).trigger.kind, .unverified)
    }

    func testAuditionPreservesControlsTempoDirectionAndMarks() throws {
        var target = Note(pitch: 74, start: 480, duration: 240)
        target.marks = [.staccato, .accent]
        let track = Track(program: 40, notes: [Note(direction: .pizzicato), target],
                          controls: [Control(tick: 60, number: 11, value: 72)])
        let score = Score(tempo: 88, numerator: 6, denominator: 8, tracks: [track])
        let preview = Audition.note(target, on: track, in: score)
        try preview.validate()
        let original = try XCTUnwrap(track.playbackPlan.last)
        XCTAssertEqual(preview.tracks[0].playbackPlan, [original])
        XCTAssertEqual(preview.tempo, score.tempo)
        XCTAssertEqual(Audition.end(of: preview), 576)
        let events = try performance(preview.tracks[0], from: 480).events
        XCTAssertEqual(events.first?.value, 72)
        XCTAssertEqual(events.filter { $0.status == 0x90 }.map(\.key), [74])
        XCTAssertTrue(events.last?.pizzicato == true)
    }

    func testSlurAndTiesPreserveOnlyIntendedAttacks() throws {
        let track = Track(notes: [
            Note(pitch: 70, slurStart: true),
            Note(pitch: 72, start: 480, slurEnd: true, tieToNext: true),
            Note(pitch: 72, start: 960)
        ])
        let events = try performance(track).events
        XCTAssertEqual(events.filter { $0.status == 0x90 }.map(\.key), [70, 72])
        let release = try XCTUnwrap(events.first { $0.status == 0x80 })
        XCTAssertGreaterThan(release.frame, 24_000)
        XCTAssertEqual(track.playbackPlan.map(\.marks), [[.legato], [.legato]])
    }

    private func pressure(_ instrument: Plugin) -> SoundPreset {
        let on = SoundTrigger(kind: .controller, number: 11, value: 127, leadTicks: 16)
        let off = SoundTrigger(kind: .controller, number: 11, value: 0, leadTicks: 16)
        return SoundPreset(name: "CC expression", program: 0, revision: 1, instrument: instrument, mappings: [
            ArticulationMapping(written: .normal, technique: "Open", trigger: on),
            ArticulationMapping(written: .staccato, technique: "Silent", trigger: off)
        ])
    }

    func testWindowIgnoresLaterControllerAutomationButChasesEarlierValues() throws {
        var part = Track(notes: [Note(start: 480)], controls: [Control(tick: 960, number: 11, value: 0)])
        try part.applySound(pressure(Plugin()))
        XCTAssertNoThrow(try performance(part, from: 480, end: 960))
        XCTAssertEqual(AUHost.preparationNotes(for: part, in: 480..<960).count, 1)
        part.controls.append(Control(tick: 240, number: 11, value: 0))
        XCTAssertTrue(AUHost.preparationNotes(for: part, in: 480..<960).isEmpty)
        XCTAssertThrowsError(try performance(part, from: 480, end: 960)) { error in
            let issue = error as? PlaybackIssue
            XCTAssertEqual(issue?.controller, 11)
            XCTAssertEqual(issue?.tick, 480)
        }
    }

    @MainActor
    func testSamplerCanRenderBarOneDespiteAConflictInBarTwo() async throws {
        let sampler = AVAudioUnitSampler()
        let bank = URL(fileURLWithPath: "/System/Library/Components/CoreAudio.component/Contents/Resources/gs_instruments.dls")
        try sampler.loadSoundBankInstrument(at: bank, program: 0, bankMSB: UInt8(kAUSampler_DefaultMelodicBankMSB), bankLSB: 0)
        let sound = pressure(Plugin(state: try AUHost.snapshot(sampler)))
        let short = try XCTUnwrap(sound.technique(for: .staccato))
        var part = Track(notes: [
            Note(duration: 960),
            Note(id: "C", pitch: 60, start: 2400),
            Note(id: "E", pitch: 64, start: 2400, playbackTechnique: short.id)
        ])
        try part.applySound(sound)
        var score = Score(tempo: 120, bars: 2, tracks: [part], loopEnd: 1920)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: url) }
        let stats = try await Mixdown.render(score, to: url, loop: true)
        XCTAssertEqual(stats.duration, 2)
        XCTAssertGreaterThan(stats.samplePeak, 0.001)
        let original = try Data(contentsOf: url)
        score.loopStart = 1920
        score.loopEnd = 3840
        do {
            try await Mixdown.render(score, to: url, loop: true)
            XCTFail("Bar two contains incompatible techniques.")
        } catch let issue as PlaybackIssue {
            XCTAssertEqual(issue.kind, "incompatible_techniques")
            XCTAssertEqual(issue.noteIDs, ["C", "E"])
            XCTAssertEqual(issue.tick, 2400)
            XCTAssertEqual(issue.bar(in: score), 2)
            XCTAssertEqual(issue.beat(in: score), 2)
        }
        XCTAssertEqual(try Data(contentsOf: url), original)
    }

    @MainActor
    func testAppleSamplerMappedExpressionIsAudibleRestoredAndConsistentOffline() async throws {
        let sampler = AVAudioUnitSampler()
        let bank = URL(fileURLWithPath: "/System/Library/Components/CoreAudio.component/Contents/Resources/gs_instruments.dls")
        try sampler.loadSoundBankInstrument(at: bank, program: 0, bankMSB: UInt8(kAUSampler_DefaultMelodicBankMSB), bankLSB: 0)
        let plugin = Plugin(state: try AUHost.snapshot(sampler))
        var track = Track(reverb: 0)
        try track.applySound(pressure(plugin))
        let score = Audition.passage(track, articulation: .staccato, pitch: 60, in: Score(tempo: 120), at: 0)
        let session = try await RenderSession(score, start: 0, cycling: false, rack: UnitRack(), offline: false)
        let buffer = try RenderSession.buffer()
        var live = [Float]()
        while try session.next(buffer) {
            live.append(contentsOf: UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength)))
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: url) }
        let stats = try await Mixdown.render(score, to: url)
        XCTAssertEqual(stats.clippedSamples, 0)
        let file = try AVAudioFile(forReading: url)
        let read = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
        try file.read(into: read)
        XCTAssertEqual(Int(read.frameLength), live.count)
        let bounce = Array(UnsafeBufferPointer(start: read.floatChannelData![0], count: Int(read.frameLength)))
        for signal in [live, bounce] {
            let peaks = [0, 24_000, 48_000].map { offset in
                signal[(offset + 2_400)..<(offset + 14_400)].map(abs).max() ?? 0
            }
            XCTAssertGreaterThan(peaks[0], 0.001)
            XCTAssertLessThan(peaks[1], peaks[0] * 0.02)
            XCTAssertGreaterThan(peaks[2], 0.001)
        }
    }
}
