import Foundation
import ScoreCore
import XCTest

final class PatchTechniqueTests: XCTestCase {
    private func plugin(_ xml: String) throws -> Plugin {
        var blob = Data("VC2!".utf8)
        withUnsafeBytes(of: UInt32(xml.utf8.count).littleEndian) { blob.append(contentsOf: $0) }
        blob.append(contentsOf: xml.utf8)
        blob.append(0)
        let state = try PropertyListSerialization.data(fromPropertyList: ["jucePluginState": blob], format: .binary, options: 0)
        return Plugin(subtype: "Sant", manufacturer: "SpFi", state: state)
    }

    private func sound(_ names: [String], patch: String = "Solo", extra: String = "",
                       settings: [String] = []) throws -> SoundPreset {
        var xml = "<SPITFIREAUDIO_AUNTIE><ARTICS>"
        for (index, name) in names.enumerated() {
            xml += """
            <ARTIC>
              <SETTING id="a_name" value="x - \(patch) - \(name)"/>
              <SETTING id="a_active" value="\(index == 0 ? 2 : 0)"/>
              <SETTING id="t_type" value="1"/>
              <SETTING id="t_keyswitch" value="\(index)"/>
              <SETTING id="t_enabled" value="1"/>
              <SETTING id="t_latch" value="0"/>
              <SETTING id="t_midiChannel" value="1"/>
              <SETTING id="t_velFrom" value="1"/>
              <SETTING id="t_velTo" value="127"/>
              \(settings.indices.contains(index) ? settings[index] : "")
              <MIX><SETTING id="t_enabled" value="0"/></MIX>
            </ARTIC>
            """
        }
        xml += "</ARTICS>\(extra)</SPITFIREAUDIO_AUNTIE>"
        return SoundPreset(name: patch, program: 60, instrument: try plugin(xml))
    }

    private func bounds(_ low: Int, _ high: Int) -> String {
        #"<SETTING id="rr_neighbourMin" value="\#(low)"/><SETTING id="rr_neighbourMax" value="\#(high)"/>"#
    }

    func testWrittenMarksArePortableAndGroupedOnce() throws {
        let all = Articulation.allCases
        XCTAssertEqual(ArticulationGroup.allCases.flatMap(\.marks), all)
        XCTAssertEqual(ArticulationGroup.common.marks, [.normal, .legato, .staccato, .tenuto,
                                                       .accent, .marcato, .pizzicato, .tremolo])
        XCTAssertEqual(Set(all.map(\.title)).count, all.count)
        let generic = SoundPreset.builtIn(program: 40)
        let notes = all.enumerated().map { index, mark in
            let row = generic.mapping(for: mark)
            XCTAssertEqual(row.trigger.kind, .none)
            XCTAssertEqual(row.repeatTremolo, mark.usesRepeatedAttacks)
            XCTAssertEqual(row.match, mark == .normal ? .exact : .fallback)
            return Note(start: index * 480, articulation: mark)
        }
        let score = Score(tracks: [Track(program: 40, notes: notes)])
        try score.validate()
        let copy = try JSONDecoder().decode(Score.self, from: JSONEncoder().encode(score))
        XCTAssertEqual(copy.tracks[0].notes.map(\.articulation), all)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertEqual(try ScoreStore.save(score, to: file, expectedRevision: nil).schemaVersion, 2)
        XCTAssertEqual(try ScoreStore.load(file).tracks[0].notes, notes)
        XCTAssertLessThan(generic.mapping(for: .staccatissimo).gate, generic.mapping(for: .staccato).gate)
        XCTAssertEqual(generic.mapping(for: .legatoText).gate, generic.mapping(for: .legato).gate)
        XCTAssertGreaterThan(generic.mapping(for: .bartokPizzicato).velocity, generic.mapping(for: .pizzicato).velocity)
    }

    func testVerifiedNewMarkingsLeaveStoredRulesAndOldNotationIntact() throws {
        let cases: [(Articulation, String)] = [
            (.legatoText, "Legato"), (.staccatissimo, "Short Staccatissimo"), (.sforzando, "Long Sfz"),
            (.trill, "Long Trills"), (.trillMajorSecond, "Trill (Major 2nd)"), (.trillMinorSecond, "Trill (Minor 2nd)"),
            (.glissando, "Short Gliss"), (.flutterTongue, "Long Flutter"), (.multipleTonguing, "Multitongue"),
            (.fall, "Falls"), (.rip, "Rips"), (.cuivre, "Long Cuivre"), (.spiccato, "Short Spiccato"),
            (.flautando, "Long Flautando"), (.colLegno, "Short Col Legno"), (.sulTasto, "Long Sul Tasto"),
            (.harmonic, "Long Harmonics"), (.shortHarmonic, "Short Harmonics"),
            (.bartokPizzicato, "Short Pizzicato Bartok"), (.sulPonticello, "Long Sul Pont"),
            (.sulPonticelloTremolo, "Tremolo Sul Pont"), (.conSordino, "Long CS"),
            (.mutedMarcato, "Short Marcato (Muted)"), (.mutedStaccatissimo, "Short Staccatissimo (Muted)"),
            (.mutedTremolo, "Tremolo CS"), (.mutedSpiccato, "Short Spiccato CS"),
            (.damped, "Short Hits Damped"), (.halfDamped, "Short Damped Medium"),
            (.stoppedHit, "Short Hits Super Damped"), (.bisbigliando, "Long Bisbigliando Trem"),
            (.bowed, "Short Hits Bowed"), (.roll, "Long Rolls"), (.rods, "Short Hits Hotrods"),
            (.dampedRods, "Hotrods Hits Damped"), (.rodsRoll, "Long Rolls Hotrods"),
            (.softMallets, "Short Hits Soft"), (.dampedSoftMallets, "Short Hits Damped Soft"),
            (.softMalletRoll, "Long Rolls Soft")
        ]
        XCTAssertEqual(Set(cases.map { $0.0 }), Set(Articulation.allCases.filter { !$0.isLegacy }))
        var patch = try sound(["Long", "Legato (Extended)"] + cases.map { $0.1 })
        let items = patch.techniques
        patch.assignTechnique(items[0], to: .normal)
        patch.assignTechnique(items[1], to: .legato)
        patch.assignTechnique(items[3], to: .staccato)
        patch.revision = 1
        let stored = patch.mappings
        let copy = try JSONDecoder().decode(SoundPreset.self, from: JSONEncoder().encode(patch))
        for (offset, pair) in cases.enumerated() {
            let (mark, name) = pair
            let row = copy.mapping(for: mark)
            XCTAssertEqual(row.technique, name)
            XCTAssertEqual(row.match, .exact)
            XCTAssertEqual(row.trigger, items[offset + 2].trigger)
            XCTAssertEqual(row.gate, mark == .legatoText ? 1.04 : 1)
            XCTAssertFalse(row.repeatTremolo)
            XCTAssertEqual(copy.technique(for: mark), items[offset + 2])
        }
        XCTAssertEqual(copy.technique(for: .legato), items[1])
        XCTAssertEqual(copy.technique(for: .staccato), items[3])
        XCTAssertEqual(copy.mappings, stored)
        XCTAssertNil(copy.localMarks)
        XCTAssertEqual(copy, patch)
        try copy.validate()
        let alternatives = try sound(["Long", "Short Spicc CS", "Long (Muted)", "Short Damped"])
        XCTAssertEqual(alternatives.mapping(for: .mutedSpiccato).trigger.number, 1)
        XCTAssertEqual(alternatives.mapping(for: .conSordino).trigger.number, 2)
        XCTAssertEqual(alternatives.mapping(for: .damped).trigger.number, 3)
    }

    func testInferredRulesFollowIdentityAndRespectUnlinkEditsAndRestore() throws {
        var raw = try sound(["Long", "Long Flutter", "Multitongue"])
        var row = raw.mapping(for: .flutterTongue)
        XCTAssertTrue(raw.mappings.isEmpty)
        row.gate = 0.87
        raw.setMapping(row)
        XCTAssertEqual(raw.mapping(for: .normal).trigger.kind, .keyswitch)
        try raw.validate()
        raw.revision = 1
        var draft = raw
        var edited = draft.techniques[2]
        edited.name = "Repeated"
        edited.trigger.number = 36
        edited.trigger.leadTicks = 52
        try draft.upsertTechnique(edited)
        XCTAssertEqual(draft.technique(for: .multipleTonguing), edited)
        XCTAssertEqual(draft.mapping(for: .multipleTonguing).trigger, edited.trigger)
        XCTAssertNil(draft.localMarks)
        XCTAssertThrowsError(try draft.removeTechnique(id: edited.id))
        XCTAssertEqual(draft.technique(for: .multipleTonguing), edited)
        draft.removeMapping(for: .multipleTonguing)
        XCTAssertEqual(draft.localMarks, [.multipleTonguing])
        XCTAssertTrue(draft.mapping(for: .multipleTonguing).repeatTremolo)
        var part = Track(program: draft.program)
        try part.applySound(draft)
        draft = try JSONDecoder().decode(Track.self, from: JSONEncoder().encode(part)).currentSound
        XCTAssertNil(draft.technique(for: .multipleTonguing))
        draft.revertTechniques()
        XCTAssertNil(draft.technique(for: .multipleTonguing))
        try draft.restoreMapping(for: .multipleTonguing)
        XCTAssertEqual(draft, raw)
        draft.assignTechnique(draft.techniques[1], to: .multipleTonguing)
        XCTAssertEqual(draft.mapping(for: .multipleTonguing).technique, "Long Flutter")
        XCTAssertEqual(draft.mapping(for: .flutterTongue), row)
        try draft.removeTechnique(id: edited.id)
        draft.revertTechniques()
        try draft.restoreMappings()
        XCTAssertEqual(draft, raw)
        XCTAssertThrowsError(try draft.removeTechnique(id: edited.id)) { error in
            XCTAssertTrue(error.localizedDescription.contains("multipleTonguing"))
        }
        draft.removeMapping(for: .multipleTonguing)
        try draft.removeTechnique(id: edited.id)
        XCTAssertNil(draft.technique(for: .multipleTonguing))
        draft.revertTechniques()
        XCTAssertNil(draft.technique(for: .multipleTonguing))
        try draft.restoreMappings()
        XCTAssertEqual(draft, raw)
        draft.applyTemplate(.builtIn)
        XCTAssertTrue(Articulation.allCases.allSatisfy { !draft.mapping(for: $0).trigger.sendsMIDI })
        try draft.restoreMappings()
        XCTAssertEqual(draft, raw)
    }

    func testAmbiguousUnknownAndStaleTriggersNeverAutoSelect() throws {
        let aliases = try sound(["Long", "Short Spicc CS", "Short Spiccato CS", "Long CS", "Long (Muted)"])
        XCTAssertNil(aliases.automaticMapping(for: .mutedSpiccato))
        XCTAssertNil(aliases.automaticMapping(for: .conSordino))
        let partial = try sound(["Long", "Long Flutter"], settings: ["", #"<SETTING id="t_velTo" value="10"/>"#])
        XCTAssertNil(partial.automaticMapping(for: .flutterTongue))
        var raw = try sound(["Long", "Long Flutter"])
        var manual = SoundPreset(name: "Manual", program: 60, instrument: Plugin())
        for item in raw.techniques { try manual.upsertTechnique(item) }
        XCTAssertNil(manual.automaticMapping(for: .flutterTongue))
        manual.assignTechnique(manual.techniques[0], to: .normal)
        manual.assignTechnique(manual.techniques[1], to: .flutterTongue)
        XCTAssertEqual(manual.mapping(for: .flutterTongue).trigger.kind, .keyswitch)
        try manual.validate()
        raw.setMapping(.init(written: .normal, technique: "Manual", trigger: .init(kind: .controller, number: 21)))
        XCTAssertNil(raw.automaticMapping(for: .flutterTongue))
        raw.assignTechnique(raw.techniques[0], to: .normal)
        XCTAssertNotNil(raw.automaticMapping(for: .flutterTongue))
        raw.revision = 1
        raw.instrument = try sound(["Long", "Long Flutter"], extra: "<MIX/>").instrument
        XCTAssertNil(raw.automaticMapping(for: .flutterTongue))
        try raw.restoreMappings()
        XCTAssertFalse(raw.mapping(for: .flutterTongue).trigger.sendsMIDI)
        try raw.validate()
    }

    func testSpecificAndCombinedMarksChooseOnePlayableRuleWithoutRewritingNotes() throws {
        let patch = try sound(["Long", "Short Spicc CS", "Tremolo CS", "Short Harmonics",
                               "Tremolo Sul Pont", "Short Marcato (Muted)", "Long Rolls Soft"])
        for (first, second, combined): (Articulation, Articulation, Articulation) in [
            (.spiccato, .conSordino, .mutedSpiccato), (.tremolo, .conSordino, .mutedTremolo),
            (.harmonic, .staccato, .shortHarmonic), (.sulPonticello, .tremolo, .sulPonticelloTremolo),
            (.marcato, .conSordino, .mutedMarcato), (.softMallets, .roll, .softMalletRoll)
        ] {
            XCTAssertEqual(patch.playbackMarks(for: [first, second, .accent]), [combined, .accent])
            XCTAssertEqual(patch.playbackMarks(for: [second, first]), [combined])
            XCTAssertEqual(patch.playbackMarks(for: [combined, first, second]), [combined])
        }
        XCTAssertEqual(patch.playbackMarks(for: [.legato, .legatoText]), [.legatoText])
        XCTAssertEqual(patch.playbackMarks(for: [.pizzicato, .bartokPizzicato]), [.bartokPizzicato])
        XCTAssertEqual(patch.playbackMarks(for: [.roll, .rods]), [.roll, .rods])
        XCTAssertEqual(patch.playbackMarks(for: [.legato, .accent]), [.legato, .accent])
    }

    func testAuditionFollowsSelectedSwitchAndWrittenRuleWithInclusiveLimits() throws {
        var preset = try sound(["Held", "Repeated"], settings: [bounds(60, 96), bounds(60, 98)])
        preset.program = 73
        let held = preset.techniques[0], repeated = preset.techniques[1]
        XCTAssertEqual(preset.auditionRange().source, .patch)
        XCTAssertEqual(preset.auditionRange().playable, Set(60...96))
        let range = preset.auditionRange(for: repeated)
        XCTAssertEqual(range.playable, Set(60...98))
        XCTAssertEqual(range.selectedKeyswitch, 1)
        XCTAssertEqual([59, 60, 98, 99].map(range.canPlay), [false, true, true, false])
        preset.assignTechnique(repeated, to: .normal)
        preset.assignTechnique(held, to: .staccato)
        XCTAssertEqual(preset.auditionRange(for: .accent), range)
        XCTAssertEqual(preset.auditionRange(for: .staccato), preset.auditionRange(for: held))
        preset.setMapping(.init(written: .staccato, technique: "Manual", trigger: repeated.trigger))
        XCTAssertEqual(preset.auditionRange(for: .staccato), range)
        preset.instrument?.bypass = true
        XCTAssertEqual(preset.auditionRange(for: repeated), SoundPreset.builtIn(program: 73).auditionRange())
    }

    func testAuditionReservesPatchSwitchesAfterEditsAndSeparateManualRules() throws {
        var preset = try sound(["Held", "Accent"], settings: [bounds(0, 127), bounds(40, 80)])
        let removed = preset.techniques[1]
        try preset.removeTechnique(id: removed.id)
        try preset.upsertTechnique(.init(name: "Short", trigger: .init(kind: .keyswitch, number: 61)))
        try preset.upsertTechnique(.init(name: "Soft", trigger: .init(kind: .controller, number: 62)))
        preset.setMapping(.init(written: .accent, technique: "Switch", trigger: .init(kind: .keyswitch, number: 63)))
        let range = preset.auditionRange()
        XCTAssertEqual(range.keyswitches, [0, 1, 61, 63])
        XCTAssertEqual(range.playable, Set(0...127).subtracting([0, 1, 61, 63]))
        XCTAssertTrue(range.keyswitches.allSatisfy { !range.canPlay($0) })
        XCTAssertEqual(preset.auditionRange(for: .accent).source, .suggested)
        XCTAssertEqual(preset.auditionRange(for: .accent).selectedKeyswitch, 63)
        preset.setMapping(.init(written: .accent, technique: "Removed", trigger: removed.trigger))
        let remapped = preset.auditionRange(for: .accent)
        XCTAssertEqual(remapped.keyswitches, [0, 1, 61])
        XCTAssertEqual(remapped.playable, Set(40...80).subtracting([61]))
    }

    func testAuditionMalformedRangeLeavesCatalogAndAdvisoryRangeIntact() throws {
        for fields in ["", bounds(-1, 52), bounds(34, 128), bounds(80, 36), bounds(34, 68) + bounds(34, 68),
                       bounds(32, 70) + #"<SETTING id="r_transpose" value="12"/>"#] {
            let preset = try sound(["Main"], settings: [fields])
            XCTAssertEqual(preset.techniques.first?.trigger.kind, .keyswitch)
            let range = preset.auditionRange()
            XCTAssertEqual(range.source, .suggested)
            XCTAssertEqual(range.playable, Set(34...77))
            XCTAssertEqual([0, 1, 78, 127, 128].map(range.canPlay), [false, true, true, true, false])
        }
        let ambiguous = try sound(["Main", "Main"])
        XCTAssertTrue(ambiguous.techniques.isEmpty)
        XCTAssertEqual(ambiguous.auditionRange().keyswitches, [0, 1])
    }

    func testAuditionUnknownPatchAndUnrangedProgramsAllowAllMusicalKeys() throws {
        let builtin = SoundPreset.builtIn(program: 0).auditionRange()
        XCTAssertEqual(builtin.source, .midi)
        XCTAssertEqual(builtin.playable, Set(0...127))
        var unknown = SoundPreset(name: "Unknown", program: 117, instrument: Plugin())
        let key = PatchTechnique(name: "Main", trigger: .init(kind: .keyswitch, number: 40))
        try unknown.upsertTechnique(key)
        let range = unknown.auditionRange(for: key)
        XCTAssertEqual(range.source, .midi)
        XCTAssertEqual(range.playable, Set(0...127).subtracting([40]))
        XCTAssertEqual([-1, 0, 40, 127, 128].map(range.canPlay), [false, true, false, true, false])
    }

    func testAuditionNoSwitchAndUnverifiedSwitchUseDifferentReservations() throws {
        for type in [0, 1] {
            let unit = try plugin("""
                <SPITFIREAUDIO_AUNTIE><ARTICS><ARTIC>
                  <SETTING id="a_name" value="Main"/>
                  <SETTING id="a_active" value="2"/>
                  <SETTING id="t_type" value="\(type)"/>
                  <SETTING id="t_enabled" value="1"/>
                  <SETTING id="t_keyswitch" value="60"/>
                  \(bounds(60, 60))
                </ARTIC></ARTICS></SPITFIREAUDIO_AUNTIE>
                """)
            let preset = SoundPreset(name: "Voice", program: 0, instrument: unit)
            let range = preset.auditionRange()
            XCTAssertEqual(range.source, type == 0 ? .patch : .midi)
            XCTAssertEqual(range.canPlay(60), type == 0)
            XCTAssertEqual(range.canPlay(61), type == 1)
            XCTAssertNil(range.selectedKeyswitch)
        }
    }

    func testCapturingVerifiedBBCUntunedPercussionSelectsTheDrumBank() throws {
        let meta = #"<META family="Percussion" name="Core - Untuned Percussion"/>"#
        let kit = try sound(["Hits", "Anvil"], extra: meta, settings: [bounds(48, 74), bounds(48, 53)])
        let state = try XCTUnwrap(kit.instrument?.state)
        var patch = SoundPreset(name: "Core percussion", instrument: Plugin(subtype: "Sant", manufacturer: "SpFi", bypass: true))
        XCTAssertEqual(patch.program, 0)
        patch.capturePatch(state)
        XCTAssertEqual(patch.program, DrumKit.program)
        XCTAssertTrue(patch.isBBCDrumKit)
        XCTAssertEqual(patch.instrument?.bypass, false)
        XCTAssertEqual(try patch.makeTrack().clef, .bass)
        XCTAssertEqual(patch.auditionRange().hitNames[48], "Bass Drum")
        let fromState = SoundPreset(name: patch.name, instrument: kit.instrument)
        XCTAssertTrue(fromState.isBBCDrumKit)
        let pitched = try sound(["Hits"], settings: [bounds(48, 74)])
        patch.capturePatch(try XCTUnwrap(pitched.instrument?.state))
        XCTAssertFalse(patch.isBBCDrumKit)
        XCTAssertEqual(patch.program, 0)
        var other = SoundPreset(name: "Different plug-in", instrument: Plugin())
        other.capturePatch(state)
        XCTAssertEqual(other.program, 0)
        XCTAssertFalse(other.isBBCDrumKit)
    }

    func testAuditionUntunedGapsRequireMatchingPatchSwitchAndBounds() throws {
        let meta = #"<META family="Percussion" name="Core - Untuned Percussion"/>"#
        let settings = [bounds(48, 74), bounds(48, 53), bounds(48, 58), bounds(48, 59), bounds(48, 60)]
        let names = ["Hits", "Anvil", "Bass Drum 1", "Bass Drum 2", "Cymbal"]
        let kit = try sound(names, extra: meta, settings: settings)
        let ranges = kit.techniques.map { kit.auditionRange(for: $0) }
        XCTAssertEqual(ranges[0].playable.count, 16)
        XCTAssertEqual(ranges[1].playable, [48, 50, 52, 53])
        XCTAssertEqual(ranges[2].playable, [48, 50, 52, 53, 57, 58])
        XCTAssertTrue(ranges[3].canPlay(54))
        XCTAssertFalse(ranges[3].canPlay(55))
        XCTAssertEqual(ranges[4].playable, Set(48...60))
        for other in [
            try sound(["Hits"], settings: settings),
            try sound(["Anvil"], extra: meta, settings: [bounds(48, 53)]),
            try sound(["Hits"], extra: meta, settings: [bounds(48, 73)])
        ] {
            XCTAssertTrue(other.auditionRange().canPlay(49))
        }
    }

    func testPatchCatalogDoesNotCreateWrittenMappingsOrSwitchesOnLoad() throws {
        let labels = (0..<14).map { "Style \($0)" }
        var horn = try sound(labels)
        let other = try sound(labels, patch: "Ensemble")
        XCTAssertEqual(horn.techniques.map(\.name), labels)
        XCTAssertEqual(horn.techniques.map(\.trigger.number), Array(0...13))
        XCTAssertTrue(Set(horn.techniques.map(\.id)).isDisjoint(with: other.techniques.map(\.id)))
        XCTAssertTrue(horn.mappings.isEmpty)
        XCTAssertNil(horn.technique(for: .pizzicato))
        XCTAssertEqual(horn.mapping(for: .normal).trigger.kind, .none)
        XCTAssertEqual(horn.techniqueReset.trigger.kind, .keyswitch)
        let alternate = try XCTUnwrap(horn.techniques.last)
        horn.assignTechnique(alternate, to: .marcato)
        XCTAssertEqual(horn.technique(for: .marcato), alternate)
        XCTAssertEqual(horn.mapping(for: .normal).trigger.number, 0)
        try horn.validate()
        let ordinary = try XCTUnwrap(horn.techniques.dropFirst().first)
        horn.assignTechnique(ordinary, to: .normal)
        XCTAssertEqual(horn.techniqueReset.trigger.number, 1)
        horn.applyTemplate(.builtIn)
        XCTAssertTrue(horn.mappings.isEmpty)
        XCTAssertEqual(horn.mapping(for: .normal).trigger.kind, .none)
        XCTAssertEqual(horn.techniques.count, labels.count)
    }

    func testLinkedEditsOnlyAffectRelatedRowsAndPersistInLibraryAndScore() throws {
        var preset = try sound(["Ordinary", "Muted", "Short"])
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        var store = SoundLibrary(url: file)
        let original = try store.save(preset)
        preset = original
        var item = try XCTUnwrap(preset.techniques.last)
        let originalID = item.id
        preset.assignTechnique(item, to: .staccato)
        preset.assignTechnique(item, to: .marcato)
        item.name = "Damped"
        item.trigger.number = 6
        try preset.upsertTechnique(item)
        XCTAssertEqual(preset.localPatch, true)
        XCTAssertEqual(preset.technique(for: .staccato), item)
        XCTAssertEqual(preset.technique(for: .marcato), item)
        XCTAssertEqual(preset.technique(for: .normal)?.name, "Ordinary")
        XCTAssertThrowsError(try preset.removeTechnique(id: originalID))
        let saved = try store.save(preset)
        XCTAssertNil(saved.localPatch)
        XCTAssertEqual(try SoundLibrary.load(from: file).sounds, [saved])
        var part = Track(program: 60)
        try part.applySound(saved)
        let copy = try JSONDecoder().decode(Track.self, from: JSONEncoder().encode(part))
        XCTAssertEqual(copy.currentSound, saved)
        XCTAssertEqual(copy.currentSound.technique(for: .staccato), item)
        preset.removeMapping(for: .staccato)
        preset.removeMapping(for: .marcato)
        try preset.removeTechnique(id: originalID)
        XCTAssertEqual(preset.techniques.count, 2)
        preset.revertTechniques()
        XCTAssertNil(preset.localPatch)
        XCTAssertEqual(preset.techniques, original.techniques)
    }

    func testPatchReplacementInvalidatesManualTriggersWithoutChangingWrittenNotes() throws {
        var preset = try sound(["Long", "Muted"])
        let first = try XCTUnwrap(preset.techniques.first)
        preset.assignTechnique(first, to: .normal)
        let custom = PatchTechnique(name: "Flutter", trigger: .init(kind: .keyswitch, number: 12))
        try preset.upsertTechnique(custom)
        var part = Track(program: 60, notes: [Note(articulation: .accent)])
        try part.applySound(preset)
        let adjusted = try sound(["Long", "Muted"], extra: "<MIX/>")
        part.instrument = adjusted.instrument
        XCTAssertEqual(part.currentSound.techniques.map(\.id), preset.techniques.map(\.id))
        XCTAssertTrue(part.currentSound.techniques.allSatisfy { $0.trigger.kind == .unverified })
        XCTAssertEqual(part.currentSound.mapping(for: .normal).trigger.kind, .unverified)
        let other = try sound(["Open", "Short"], patch: "Section")
        part.instrument = other.instrument
        XCTAssertEqual(part.currentSound.techniques, other.techniques)
        XCTAssertFalse(part.currentSound.hasCustomTechniques)
        XCTAssertEqual(part.notes.first?.marks, [.accent])
    }

    func testMalformedUnsupportedOrAmbiguousMetadataCannotEnableTriggers() throws {
        let xml = "<SPITFIREAUDIO_AUNTIE><ARTICS><ARTIC><SETTING id=\"a_name\" value=\"Dry\"/>"
        let closing = "</ARTIC></ARTICS></SPITFIREAUDIO_AUNTIE>"
        let partial = try plugin(xml + "<SETTING id=\"t_type\" value=\"1\"/>" + closing)
        let disabled = try plugin(xml + "<SETTING id=\"t_enabled\" value=\"0\"/>" + closing)
        let doctype = try plugin("<!DOCTYPE foo>" + xml + closing)
        var unrelated = try sound(["Muted"])
        unrelated.instrument?.subtype = "Fake"
        XCTAssertTrue(unrelated.techniques.isEmpty)
        XCTAssertTrue(try sound(["Muted", "Muted"]).techniques.isEmpty)
        for instrument in [partial, disabled, doctype, Plugin(subtype: "Sant", manufacturer: "SpFi", state: Data([1]))] {
            let preset = SoundPreset(name: "Test", program: 60, instrument: instrument)
            XCTAssertFalse(preset.techniques.contains { $0.trigger.sendsMIDI })
            XCTAssertFalse(preset.techniqueReset.trigger.sendsMIDI)
        }
    }

    func testManualChoicesAndValidationAreIndependentOfSimulatedMarks() throws {
        var sound = SoundPreset(name: "Manual", program: 60, instrument: Plugin())
        let item = PatchTechnique(name: "Short", trigger: .init(kind: .controller, number: 7, value: 2))
        sound.setMapping(.init(written: .accent, technique: "Louder", match: .fallback))
        sound.setMapping(.init(written: .tenuto, technique: "Gentle", gate: 0.8))
        XCTAssertTrue(sound.techniques.isEmpty)
        sound.removeMapping(for: .tenuto)
        XCTAssertFalse(sound.hasCustomTechniques)
        try sound.upsertTechnique(item)
        XCTAssertEqual(sound.techniques, [item])
        for other in [
            PatchTechnique(id: " ", name: "Something", trigger: .init()),
            PatchTechnique(name: "short", trigger: .init()),
            PatchTechnique(name: "Duplicate", trigger: item.trigger),
            PatchTechnique(name: "CC", trigger: .init(kind: .controller, number: 120)),
            PatchTechnique(name: "Key", trigger: .init(kind: .keyswitch, number: 128))
        ] {
            XCTAssertThrowsError(try sound.upsertTechnique(other))
            XCTAssertEqual(sound.techniques, [item])
        }
        var builtin = SoundPreset.builtIn(program: 60)
        XCTAssertThrowsError(try builtin.upsertTechnique(item))
        XCTAssertThrowsError(try builtin.upsertTechnique(PatchTechnique(name: "Dry", trigger: .init())))
        builtin.setMapping(.init(written: .normal, technique: "Natural", gate: 1))
        XCTAssertTrue(builtin.techniques.isEmpty)
        XCTAssertEqual(builtin.mapping(for: .normal).gate, 1)
        try builtin.validate()
    }

    func testLegacyAssignmentAndRuleEditsKeepIndependentNoteChoices() throws {
        let long = ArticulationMapping(written: .normal, technique: "Long", trigger: .init(kind: .keyswitch))
        let short = ArticulationMapping(written: .staccato, technique: "Short", trigger: .init(kind: .keyswitch, number: 1))
        let legacy = SoundPreset(name: "Manual", program: 60, instrument: Plugin(), mappings: [long, short])
        let held = try XCTUnwrap(legacy.technique(for: .normal))
        let detached = try XCTUnwrap(legacy.technique(for: .staccato))
        var part = Track(program: 60, notes: [Note(playbackTechnique: detached.id)])
        var linked = legacy
        linked.assignTechnique(held, to: .staccato)
        XCTAssertEqual(linked.techniques, legacy.techniques)
        XCTAssertEqual(linked.technique(for: .staccato), held)
        try part.applySound(linked)
        XCTAssertTrue(part.currentSound.techniques.contains { $0.id == part.notes.first?.playbackTechnique })
        var manual = legacy
        var alternate = long
        alternate.written = .staccato
        manual.setMapping(alternate)
        XCTAssertEqual(manual.techniques, legacy.techniques)
        manual.setMapping(.init(written: .accent, technique: "Punch", trigger: .init(kind: .keyswitch, number: 2)))
        XCTAssertEqual(manual.techniques.map(\.name), ["Long", "Short", "Punch"])
        manual.removeMapping(for: .accent)
        XCTAssertEqual(manual.techniques.map(\.name), ["Long", "Short", "Punch"])
        try manual.validate()
    }

    func testDistinctManualPatchesAreIsolatedButSavingPreservesTargets() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        var library = SoundLibrary(url: file)
        let long = ArticulationMapping(written: .normal, technique: "Long", trigger: .init(kind: .keyswitch))
        let a = SoundPreset(id: "local-x", name: "First", program: 60, instrument: Plugin(), mappings: [long])
        let b = SoundPreset(name: "Other", program: 60, instrument: Plugin(), mappings: [long])
        XCTAssertNotEqual(a.techniques.first?.id, b.techniques.first?.id)
        let stored = try library.save(a)
        XCTAssertNotEqual(stored.id, a.id)
        XCTAssertEqual(stored.techniques, a.techniques)
        var copy = b
        copy.id = UUID().uuidString
        let new = try library.save(copy)
        XCTAssertEqual(new.techniques, b.techniques)
        XCTAssertNil(new.localPatch)
        XCTAssertEqual(try SoundLibrary.load(from: file).sounds.map(\.techniques), [a.techniques, b.techniques])
    }

    func testPatchResetRestoresLinkedTimingAndKeepsIndependentMarkings() throws {
        var sound = try sound(["Long", "Short", "Muted"])
        let original = sound.techniques
        let short = ArticulationMapping(written: .staccato, technique: "Short", match: .near,
                                        trigger: original[1].trigger, gate: 0.88, velocity: -5)
        sound.assignTechnique(original[0], to: .normal)
        sound.setMapping(short)
        sound.revision = 1
        var changed = original[1]
        changed.trigger.leadTicks = 72
        try sound.upsertTechnique(changed)
        sound.assignTechnique(original[2], to: .accent)
        sound = try JSONDecoder().decode(SoundPreset.self, from: JSONEncoder().encode(sound))
        XCTAssertEqual(sound.mapping(for: .staccato).trigger.leadTicks, 72)
        sound.revertTechniques()
        XCTAssertEqual(sound.techniques, original)
        XCTAssertEqual(sound.mapping(for: .staccato), short)
        XCTAssertEqual(sound.mapping(for: .accent).technique, "Muted")
        XCTAssertFalse(sound.hasCustomTechniques)
        XCTAssertEqual(sound.localMarks, [.accent])
        sound.assignTechnique(original[2], to: .staccato)
        try sound.restoreMapping(for: .staccato)
        XCTAssertEqual(sound.mapping(for: .staccato), short)
        XCTAssertEqual(sound.localMarks, [.accent])
        try sound.restoreMappings()
        XCTAssertNil(sound.localMarks)
        sound.setMapping(.init(written: .staccato, technique: "Short", trigger: .init(kind: .keyswitch, number: 1, leadTicks: 48)))
        XCTAssertEqual(sound.techniques[1].trigger.leadTicks, 24)
        XCTAssertEqual(sound.mapping(for: .staccato).trigger.leadTicks, 48)
        try sound.validate()
    }

    func testSavedGenericCatalogAndLegacyIDsRestoreAfterReload() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        var store = SoundLibrary(url: file)
        let trigger = SoundTrigger(kind: .keyswitch, number: 4, leadTicks: 24)
        let row = ArticulationMapping(written: .normal, technique: "Long", trigger: trigger, gate: 0.9)
        for id in ["manual", "local-part", "curated"] {
            var original = SoundPreset(id: id, name: "Sound \(id)", program: 60,
                                       instrument: Plugin(), mappings: [row])
            if id == "curated" {
                original = SoundPreset(id: id, name: "Sound \(id)", program: 60, instrument: Plugin())
                try original.upsertTechnique(PatchTechnique(name: "Long", trigger: trigger))
                original.setMapping(row)
            }
            let saved = try store.save(original)
            var draft = saved
            var edited = try XCTUnwrap(draft.techniques.first)
            edited.name = "Held"
            edited.trigger.leadTicks = 72
            edited.trigger.number = 12
            try draft.upsertTechnique(edited)
            var part = Track(program: 60)
            try part.applySound(draft)
            draft = try JSONDecoder().decode(Track.self, from: JSONEncoder().encode(part)).currentSound
            XCTAssertTrue(draft.canRevertTechniques)
            XCTAssertEqual(draft.mapping(for: .normal).technique, "Held")
            draft.revertTechniques()
            XCTAssertEqual(draft.mapping(for: .normal), row)
            XCTAssertEqual(draft.techniques, saved.techniques)
            XCTAssertEqual(draft, saved)
            draft.revertTechniques()
            XCTAssertEqual(draft, saved)
        }
    }

    func testRestoringAssignmentsCannotEnableOldPatchSwitches() throws {
        var preset = try sound(["Long", "Short"])
        preset.assignTechnique(preset.techniques[0], to: .normal)
        preset.assignTechnique(preset.techniques[1], to: .staccato)
        preset.revision = 1
        preset.instrument = try sound(["Open", "Stopped"], patch: "Other").instrument
        try preset.restoreMapping(for: .normal)
        try preset.restoreMappings()
        XCTAssertTrue(preset.mappings.allSatisfy { $0.trigger.kind == .unverified })
        try preset.validate()
    }

    func testLegacyOverrideKeepsItsNameOnRemovalAndSoundChangeUntilCleared() throws {
        var preset = try sound(["Long", "Flutter"])
        let flutter = preset.techniques[1]
        var part = Track(program: 60)
        try part.applySound(preset)
        part.notes = [Note(playbackTechnique: flutter.id), Note(start: 480)]
        XCTAssertNil(part.notes[0].playbackTechniqueName)
        var removed = part
        try preset.removeTechnique(id: flutter.id)
        try removed.applySound(preset)
        XCTAssertEqual(removed.notes[0].playbackTechniqueName, "Flutter")
        var raw = part
        raw.instrument = Plugin()
        XCTAssertEqual(raw.notes[0].playbackTechniqueName, "Flutter")
        try part.applySound(.builtIn(program: 60))
        part = try JSONDecoder().decode(Track.self, from: JSONEncoder().encode(part))
        XCTAssertEqual(part.notes[0].playbackTechnique, flutter.id)
        XCTAssertEqual(part.notes[0].playbackTechniqueName, "Flutter")
        let long = preset.techniques[0]
        part.reassignPlaybackTechnique(id: flutter.id, to: long)
        XCTAssertEqual(part.notes[0].playbackTechniqueName, "Long")
        XCTAssertNil(part.notes[1].playbackTechniqueName)
        part.notes[0].playbackTechnique = nil
        XCTAssertNil(part.notes[0].playbackTechniqueName)
        removed.reassignPlaybackTechnique(id: flutter.id, to: nil)
        XCTAssertNil(removed.notes[0].playbackTechniqueName)
        XCTAssertNil(removed.notes[0].playbackTechnique)
        try Score(tracks: [removed]).validate()
    }

    func testTieOwnershipUsesInitialAttackAcrossMultipleBars() {
        let part = Track(notes: [Note(id: "tail", start: 3840), Note(id: "other", pitch: 63, start: 1920),
                                 Note(id: "middle", start: 1920, duration: 1920, tieToNext: true),
                                 Note(id: "head", duration: 1920, tieToNext: true)])
        XCTAssertEqual(part.articulationControllerIDs, ["middle": "head", "tail": "head"])
        XCTAssertEqual(part.performanceNotes.first?.duration, 4320)
    }

    func testInvalidKeysIdentifyRangeOrOwnerAndFreeChoice() throws {
        var horn = try sound(["Long", "Short", "Muted"])
        XCTAssertEqual(horn.firstFreeKeyswitch, 3)
        var edited = horn.techniques[0]
        edited.trigger.number = 2
        XCTAssertThrowsError(try horn.upsertTechnique(edited)) {
            XCTAssertTrue($0.localizedDescription.contains("Muted"))
            XCTAssertTrue($0.localizedDescription.contains("key 3"))
        }
        edited.trigger.number = 200
        XCTAssertThrowsError(try horn.upsertTechnique(edited)) {
            XCTAssertTrue($0.localizedDescription.contains("0 to 127"))
        }
        let cc = SoundTrigger(kind: .controller, number: 12, value: 0)
        try horn.upsertTechnique(PatchTechnique(name: "Flutter", trigger: cc))
        XCTAssertThrowsError(try horn.upsertTechnique(PatchTechnique(name: "Other", trigger: cc))) {
            XCTAssertTrue($0.localizedDescription.contains("Flutter"))
            XCTAssertTrue($0.localizedDescription.contains("value 1"))
        }
    }

    func testFreeKeySuggestionsReserveSeparateWrittenRulesAndAllowLinking() throws {
        var horn = try sound((0..<14).map { "Style \($0)" })
        horn.assignTechnique(horn.techniques[0], to: .normal)
        XCTAssertEqual(horn.firstFreeKeyswitch, 14)
        let custom = PatchTechnique(name: "Separate", trigger: .init(kind: .keyswitch, number: 14))
        horn.setMapping(.init(written: .staccato, technique: custom.name, trigger: custom.trigger))
        XCTAssertEqual(horn.firstFreeKeyswitch, 15)
        XCTAssertThrowsError(try horn.upsertTechnique(.init(name: "Other", trigger: horn.techniques[3].trigger))) {
            XCTAssertTrue($0.localizedDescription.contains("key 15"))
        }
        try horn.upsertTechnique(custom)
        XCTAssertEqual(horn.technique(for: .staccato), custom)
        XCTAssertEqual(horn.firstFreeKeyswitch, 15)
        try horn.validate()
    }

    func testSavedRuleRestoreRejectsReusedKeyWithoutPartiallyRestoringOtherRules() throws {
        var horn = try sound(["Long", "Muted", "Flutter", "Short"])
        let original = horn.techniques
        horn.assignTechnique(original[0], to: .normal)
        horn.assignTechnique(original[3], to: .staccato)
        horn.revision = 1
        var moved = original[3]
        moved.trigger.number = 14
        moved.trigger.leadTicks = 72
        try horn.upsertTechnique(moved)
        try horn.upsertTechnique(.init(name: "Ice", trigger: original[3].trigger))
        horn.assignTechnique(original[0], to: .staccato)
        horn.assignTechnique(original[2], to: .accent)
        let before = horn
        XCTAssertThrowsError(try horn.restoreMapping(for: .staccato)) {
            for term in ["MIDI key 3", "Ice", "Short", "Restore the articulation list"] {
                XCTAssertTrue($0.localizedDescription.contains(term))
            }
        }
        XCTAssertThrowsError(try horn.restoreMappings())
        XCTAssertEqual(horn, before)
        var batch = before
        try batch.restoreMappings(checkCatalog: false)
        XCTAssertThrowsError(try batch.validateRestoredMappings([.staccato]))
        batch.revertTechniques()
        try batch.validateRestoredMappings([.staccato])
        horn.revertTechniques()
        try horn.restoreMappings()
        XCTAssertEqual(horn, batch)
        XCTAssertEqual(horn.technique(for: .staccato), original[3])
    }

    func testRestoreRejectsMissingLinkAcrossReloadButAllowsIndependentSwitch() throws {
        var horn = try sound(["Long", "Short"])
        let short = horn.techniques[1]
        horn.assignTechnique(horn.techniques[0], to: .normal)
        horn.assignTechnique(short, to: .staccato)
        let manual = ArticulationMapping(written: .accent, technique: "Manual", trigger: .init(kind: .keyswitch, number: 18))
        horn.setMapping(manual)
        horn.revision = 1
        horn.removeMapping(for: .accent)
        horn.removeMapping(for: .staccato)
        try horn.removeTechnique(id: short.id)
        horn = try JSONDecoder().decode(SoundPreset.self, from: JSONEncoder().encode(horn))
        try horn.restoreMapping(for: .accent)
        XCTAssertEqual(horn.mapping(for: .accent), manual)
        XCTAssertThrowsError(try horn.restoreMapping(for: .staccato))
        XCTAssertThrowsError(try horn.restoreMappings())
        var modified = short
        modified.trigger.leadTicks = 72
        try horn.upsertTechnique(modified)
        try horn.restoreMappings()
        XCTAssertEqual(horn.mapping(for: .staccato).trigger.leadTicks, 24)
        XCTAssertEqual(horn.technique(for: .staccato)?.trigger.leadTicks, 72)
    }

    func testRestoreProtectsSavedCustomControllerWithAndWithoutPatchMetadata() throws {
        for var source in [try sound(["Long", "Short"]), SoundPreset(name: "Aux", program: 60, instrument: Plugin())] {
            let long = PatchTechnique(name: "Custom long", trigger: .init(kind: .controller, number: 17, value: 0))
            let short = PatchTechnique(name: "Custom short", trigger: .init(kind: .controller, number: 17, value: 1))
            try source.upsertTechnique(long)
            try source.upsertTechnique(short)
            source.assignTechnique(long, to: .normal)
            source.assignTechnique(short, to: .staccato)
            source.revision = 1
            source.removeMapping(for: .staccato)
            try source.removeTechnique(id: short.id)
            source = try JSONDecoder().decode(SoundPreset.self, from: JSONEncoder().encode(source))
            XCTAssertThrowsError(try source.restoreMappings())
            try source.upsertTechnique(.init(name: "Ice", trigger: short.trigger))
            XCTAssertThrowsError(try source.restoreMapping(for: .staccato)) {
                XCTAssertTrue($0.localizedDescription.contains("CC 17 value 1"))
                XCTAssertTrue($0.localizedDescription.contains("Ice"))
            }
            try source.validate()
        }
    }
}
