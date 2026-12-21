from base64 import b64encode
from importlib import import_module
from pathlib import Path
import plistlib
import sys
from tempfile import TemporaryDirectory
import xml.etree.ElementTree as ET


workflows = import_module("instrument-workflows")
GM = "builtin-drums"
BBC = "Core Battery"
CUSTOM = "Kontakt Percussion"
BELL = dict(id="steel-bell", name="Steel Bell", pitch=72, fallback=81, position=-8, head="diamond")
BLOCK = dict(id="block", name="Block", pitch=73, fallback=76, position=8, head="cross")
HITS = ["Bass Drum", "Snare", "Crash", "Triangle"]
PHRASE = [(0, 0), (0, 2), (480, 1), (960, 0), (1440, 1), (1440, 3)]
SOURCE = [48, 52, 55, 64]
FALLBACK = [35, 38, 49, 81]


def bbc_fixture():
    root = ET.Element("SPITFIREAUDIO_AUNTIE")
    ET.SubElement(root, "META", family="Percussion", name="Core - Untuned Percussion")
    bank = ET.SubElement(root, "ARTICS")
    for key, (name, high) in enumerate([("Hits", 74), ("Anvil", 53)]):
        row = ET.SubElement(bank, "ARTIC")
        fields = dict(a_name=name, a_active=2 * key, t_type=1, t_keyswitch=key, t_enabled=1, t_latch=0,
                      t_midiChannel=1, t_velFrom=1, t_velTo=127, rr_neighbourMin=48, rr_neighbourMax=high)
        for field, value in fields.items():
            ET.SubElement(row, "SETTING", id=field, value=str(value))
    xml = ET.tostring(root, encoding="utf-8")
    data = b"VC2!" + len(xml).to_bytes(4, "little") + xml + b"\0"
    state = plistlib.dumps(dict(jucePluginState=data), fmt=plistlib.FMT_BINARY)
    return dict(type="aumu", manufacturer="SpFi", subtype="Sant", name="BBC Symphony Orchestra",
                state=b64encode(state).decode())


def sources(call):
    tools = workflows.tool_catalog(call)
    assert "drumHits" in tools["canto_instrument_save"]["inputSchema"]["properties"]
    for op, field in [("note.add", "hit"), ("note.set", "hit"), ("track.add", "hits"),
                      ("track.set", "hits"), ("instrument.apply", "hits")]:
        assert field in call("schema", command=op)["inputSchema"]["properties"]
    call("new", file="sources.canto", blank=True)
    missing = dict(type="aumu", manufacturer="test", subtype="NoAU", name="Missing Kontakt", state="AQ==")
    call("edit", file="sources.canto", revision=1, operations=[
        dict(op="track.add", id="bbc", program=117, instrument=bbc_fixture()),
        dict(op="track.add", id="kit", instrument=missing),
        dict(op="sound.map", track="kit", written="normal", trigger=dict(kind="keyswitch", number=12))])
    call("sound-save", file="sources.canto", revision=2, track="bbc", name=BBC)
    custom = call("sound-save", file="sources.canto", revision=2, track="kit", name=CUSTOM,
                  drumHits=[BELL, BLOCK])["sound"]
    assert custom["sourceStatus"] == "missing" and custom["hasState"]
    duplicate = call("instrument-save", name="Unmapped", **{"from": CUSTOM})["instrument"]
    cleared = call("instrument-save", update=duplicate["id"], instrumentRevision=1, clear=["drumHits"])
    assert not cleared["instrument"].get("hitCount")
    for invalid in (dict(pitch=12), dict(pitch=73), dict(name="Block"), dict(position=9),
                    dict(fallback=34), dict(head="star"), dict(name=" ")):
        call("instrument-save", update=custom["id"], instrumentRevision=1,
             drumHits=[dict(BELL, **invalid), BLOCK], error="invalid")
    gm = call("instruments", instrument=GM)["instrument"]["drumHits"]
    assert len(gm) == 47 and [h["pitch"] for h in gm[:2]] == [35, 36]
    bbc = call("instruments", instrument=BBC)["instrument"]["drumHits"]
    assert len(bbc) == 16
    hits = {h["name"]: h for h in bbc}
    assert [hits[name]["pitch"] for name in HITS] == SOURCE
    assert [hits[name]["fallback"] for name in HITS] == FALLBACK
    search = call("instruments", search="snare")
    assert any(h["id"] == "snare" for h in search["drumKit"]["matchedHits"])
    assert any(i["name"] == BBC and i["matchedHits"] for i in search["configured"])
    crowded = dict(instrument=GM, hits=[h["id"] for h in gm[:18]])
    call("palette-save", name="Too many", parts=[crowded], error="invalid")
    split = call("palette-save", name="All separately", parts=[dict(crowded, split=True)])["palette"]["parts"]
    assert len(split) == 18 and all(p["staffLines"] == 1 for p in split)
    return custom


def revise(call, palette, parts, error=None):
    result = call("palette-save", update=palette["id"], paletteRevision=palette["revision"],
                  parts=parts, error=error)
    return result if error else result["palette"]


def layouts(call):
    palette = call("palette-save", name="Concert Draft", parts=[
        dict(instrument="Flute", name="Flute I"), dict(instrument=BBC, name="Battery", hits=HITS),
        dict(instrument=CUSTOM, hits=["Steel Bell"]),
        dict(instrument=GM, name="Acoustic", hits=["Acoustic Bass Drum", "Acoustic Snare", "crash", "triangle"])
    ])["palette"]
    assert any(p["id"] == palette["id"] for p in call("palettes", search="Steel Bell")["palettes"])
    assert not call("palettes", search="Anvil")["palettes"]
    flute, shared, bell, drums = [dict(id=p["id"]) for p in palette["parts"]]
    assert palette["parts"][1]["staffLines"] == 5 and palette["parts"][2]["staffLines"] == 1
    steel = palette["parts"][2]["hits"][0]
    assert steel["position"] == -8 and steel["displayPosition"] == 0
    for wrong in (dict(shared, hits=[]), dict(shared, hits=["Snare", "snare"]),
                  dict(combine=[shared["id"], shared["id"]]),
                  dict(flute, hits=["Snare"]), dict(combine=[shared["id"], drums["id"]]),
                  dict(combine=[shared["id"], flute["id"]])):
        revise(call, palette, [wrong], error="invalid")
    collision = [dict(id=name, position=1) for name in HITS[:2]]
    problem = revise(call, palette, [flute, dict(shared, hits=collision)], error="invalid")
    assert all(name in problem["message"] for name in HITS[:2])
    layout = [dict(id="bass-drum", position=1), dict(id="snare", position=-3, head="diamond"),
              dict(id="crash", position=8, head="cross"), dict(id="triangle", position=-8, head="triangle")]
    pal = revise(call, palette, [flute, dict(shared, name="Battery I", hits=layout), bell, drums])
    revise(call, palette, [flute], error="conflict")
    reopened = call("palettes", palette=pal["id"])["palette"]
    hits = reopened["parts"][1]["hits"]
    assert [h["position"] for h in hits] == [1, -3, 8, -8] and [h["pitch"] for h in hits] == SOURCE
    shared_score = call("new", file="shared.canto", palette=pal["id"], paletteRevision=2, bars=1)
    custom = shared_score["tracks"][2]
    assert custom["writtenInstrument"] == "Steel Bell" and custom["sound"]["writtenInstrument"] == CUSTOM
    move = dict(copy=shared["id"], hits=["Triangle"], name="Triangle")
    pal = revise(call, pal, [flute, dict(shared, hits=HITS[:3]), move, bell, drums])
    triangle = pal["parts"][2]
    assert triangle["id"] != shared["id"] and triangle["staffLines"] == 1
    join = dict(combine=[shared["id"], triangle["id"]], name="Battery I")
    pal = revise(call, pal, [flute, join, bell, drums])
    assert pal["parts"][1]["id"] == shared["id"] and pal["parts"][1]["hits"] == hits
    pal = revise(call, pal, [flute, dict(shared, split=True), bell, drums])
    rows = pal["parts"][1:5]
    assert [p["name"] for p in rows] == HITS and all(p["staffLines"] == 1 for p in rows)
    assert rows[0]["id"] == shared["id"] and pal["parts"][0]["name"] == "Flute I"
    split_score = call("new", file="split.canto", palette=pal["name"], bars=1)
    pair = dict(combine=[p["id"] for p in rows[:2]], name="Drums")
    long_title = "High metals and prepared steel · outer balcony"
    pal = revise(call, pal, [flute, dict(bell, name=long_title), pair, drums,
                             dict(id=rows[2]["id"]), dict(id=rows[3]["id"])])
    assert pal["parts"][1]["name"] == long_title and len(pal["parts"][2]["hits"]) == 2
    assert len(call("overview", file="shared.canto")["tracks"]) == 4
    return shared_score, split_score, pal


def read(call, file):
    return call("read", file=file, compact=True)["score"]["tracks"]


def write(call, shared, split):
    target = dict(file="shared.canto", projectId=shared["id"], revision=1)
    flute, staff, bell, acoustic = [p["id"] for p in shared["tracks"]]
    notes = [dict(id=f"hit{i}", hit=HITS[key], start=tick, velocity=12 if i == 2 else 80)
             for i, (tick, key) in enumerate(PHRASE)]
    kit = ["Acoustic Bass Drum", "snare", "crash", "triangle"]
    operations = [
        dict(op="note.add", track=flute, id="wind", pitch="C5", start=0),
        dict(op="notes.add", track=staff, notes=notes),
        dict(op="note.add", track=bell, start=240, duration=120),
        dict(op="notes.add", track=acoustic, notes=[dict(hit=kit[k], start=t) for t, k in PHRASE])]
    bad = dict(op="notes.add", track=staff, notes=[notes[0], dict(start=240, hit="Cowbell")])
    problem = call("edit", **target, operations=[operations[0], bad], error="invalid")
    assert problem["path"] == "operations[1].notes[1].hit", problem
    assert problem["availableHits"] == ["bass-drum", "snare", "crash", "triangle"]
    preview = call("edit", **target, operations=operations, dryRun=True)["preview"]
    assert any(n["note"].get("hit") == "snare" for n in preview["notes"])
    assert call("edit", **target, operations=operations)["revision"] == 2
    call("edit", **target, operations=operations, error="conflict")
    overview = call("overview", file=target["file"])["tracks"]
    assert overview[1]["hits"] == ["bass-drum", "snare", "crash", "triangle"]
    assert overview[2]["staffLines"] == 1 and overview[3]["staffLines"] == 5
    parts = read(call, target["file"])
    assert parts[2]["notes"][0]["hitName"] == "Steel Bell" and parts[2]["notes"][0]["pitch"] == 72
    for index, keys in [(1, SOURCE), (3, FALLBACK)]:
        assert sorted((n["start"], n["pitch"]) for n in parts[index]["notes"]) == [(t, keys[k]) for t, k in PHRASE]
    playback = call("analyze", file=target["file"], track=staff, playback=True)
    assert not any(w["code"] == "range" for w in playback["warnings"])
    events = playback["tracks"][0]["playback"]
    assert len(events) == 6 and all(n["hitName"] and n["trigger"]["number"] == 0 for n in events)
    exact = call("read", file=target["file"], track=staff, exact=True, compact=True, bars="1")
    assert {n["hitName"] for n in exact["score"]["tracks"][0]["notes"]} == set(HITS)
    harmony = call("harmony", file=target["file"], bars="1")
    assert harmony["notes"]["hit2"]["hit"] == "snare" and harmony["frames"][0]["voicing"] == ["C5"]
    last = next(f for f in harmony["frames"] if f["tick"] == 1440)
    assert last["kind"] == "unpitched" and last["voicing"] == last["candidates"] == []
    assert any("hit2" in f["noteIDs"] for f in call("diagnose", file=target["file"])["findings"])
    separate = split["tracks"][1:5]
    ops = [dict(op="note.add", track=separate[k]["id"], start=t) for t, k in PHRASE]
    ops.append(dict(op="track.set", id=separate[1]["id"], pan=0.6, volume=0.4))
    call("edit", file="split.canto", revision=1, operations=ops)
    rows = read(call, "split.canto")[1:5]
    assert rows[0]["volume"] != rows[1]["volume"]
    assert all(n["pitch"] == SOURCE[i] for i, row in enumerate(rows) for n in row["notes"])
    return staff


def exports(call):
    audio = call("render", file="shared.canto", output="fallback.wav", builtin=True, bars="1")
    assert audio["samplePeak"] > 0 and audio["builtin"]
    assert call("listen", file="shared.canto", output="listen.wav", builtin=True, bars="1")["stats"]["samplePeak"] > 0
    if call.server:
        call("render", file="shared.canto", output="forbidden.wav", trustPlugins=True, error="invalid")
    for ext in ("mid", "musicxml"):
        call("export", file="shared.canto", output="shared." + ext)
        call("import", source="shared." + ext, file=ext + ".canto")
        rows = read(call, ext + ".canto")
        assert sorted((n["start"], n["pitch"]) for n in rows[1]["notes"]) == [(t, FALLBACK[k]) for t, k in PHRASE]
        assert rows[2]["notes"][0]["pitch"] == BELL["fallback"]
    tree = ET.parse(call.root / "shared.musicxml")
    battery = tree.findall("part")[1]
    assert len(battery.findall(".//unpitched")) == 6 and len(battery.findall(".//chord")) == 2
    assert {"diamond", "triangle", "x"} <= {el.text for el in battery.findall(".//notehead")}
    assert tree.findall("part")[2].findtext(".//staff-lines") == "1"
    assert "39" in [item.text for item in tree.findall(".//midi-unpitched")]
    call("export", file="split.canto", output="split.mid")
    midi = (call.root / "split.mid").read_bytes()
    assert all(b"\xff\x21\x01" + bytes([port]) in midi for port in range(4))
    call("import", source="split.mid", file="ports.canto")
    split = read(call, "ports.canto")[1:5]
    assert [t["notes"][0]["pitch"] for t in split] == FALLBACK
    assert all(t["sound"]["id"] == GM for t in split)


def edits(call, staff):
    target = dict(file="shared.canto", revision=2)
    addition = dict(op="note.add", track=staff, start=240)
    for invalid in (addition, dict(addition, pitch=50), dict(addition, hit="Snare", pitch=52),
                    dict(addition, hit="Snare", playbackTechnique="Anvil"),
                    dict(op="track.set", id=staff, hits=None), dict(op="instrument.apply", track=staff, instrument="Flute"),
                    dict(op="track.set", id=staff, hits=["Snare"]),
                    dict(op="notes.set", track=staff, noteIDs=["hit2"], transpose=1)):
        call("edit", **target, operations=[invalid], error="invalid")
    issue = call("edit", **target, operations=[dict(addition, start=0, hit="crash")], error="invalid")
    assert issue["path"] == "operations[0].hit" and issue["hit"] == "crash" and "hit1" in issue["noteIDs"]
    retarget = dict(op="notes.set", track=staff, noteIDs=["hit2", "hit4"], hit="Crash")
    preview = call("edit", **target, operations=[retarget], dryRun=True)["preview"]
    assert [n["note"]["hit"] for n in preview["notes"]] == ["crash", "crash"]
    call("edit", **target, operations=[
        dict(op="motif.define", id="m", name="Wrong key", notes=[dict(pitch=66, start=0)]),
        dict(op="motif.place", track=staff, id="m", start=0)], error="invalid")
    call("edit", **target, operations=[
        dict(op="note.set", track=staff, id="hit2", start=600, hit="Crash", velocity=75, marks=["accent"]),
        dict(op="note.remove", track=staff, id="hit0")])
    notes = {n["id"]: n for n in read(call, "shared.canto")[1]["notes"]}
    assert len(notes) == 5 and "hit1" in notes and notes["hit2"]["pitch"] == 55
    assert notes["hit2"]["marks"] == ["accent"] and notes["hit2"]["velocity"] == 75
    call("new", file="roles.canto", blank=True)
    call("edit", file="roles.canto", revision=1, operations=[
        dict(op="track.add", id="snare", instrument=BBC, hits=["Snare"]),
        dict(op="note.add", track="snare", id="copy-me", start=0),
        dict(op="track.add", id="copy", instrument=GM, hits=["Snare", "Chinese Cymbal"]),
        dict(op="notes.duplicate", track="snare", target="copy", noteIDs=["copy-me"], start=240),
        dict(op="note.add", track="copy", id="cymbal", hit="Chinese Cymbal", start=720),
        dict(op="track.add", id="iron", instrument=BBC, hits=["Anvil", "Cowbell"]),
        dict(op="notes.add", track="iron", notes=[dict(start=0, hit=h) for h in ("Anvil", "Cowbell")]),
        dict(op="track.add", id="tom", program=117), dict(op="track.add", id="all", instrument=GM)])
    call("edit", file="roles.canto", revision=2, error="invalid", operations=[
        dict(op="notes.duplicate", track="copy", target="snare", noteIDs=["cymbal"], start=960)])
    call("edit", file="roles.canto", revision=2, operations=[
        dict(op="instrument.apply", track="snare", instrument=GM, hits=["Snare", "Chinese Cymbal"]),
        dict(op="track.set", id="all", hits=["Triangle"])])
    snare, copied, iron, tom, triangle = read(call, "roles.canto")
    assert sorted((n["pitch"], n["hit"]) for n in copied["notes"]) == [(38, "snare"), (52, "chinese-cymbal")]
    assert snare["notes"][0]["pitch"] == 38 and snare["notes"][0]["hit"] == "snare"
    assert {n["pitch"] for n in iron["notes"]} == {57, 67} and {h["fallback"] for h in iron["hits"]} == {56}
    assert not tom.get("hits") and triangle["staffLines"] == 1
    offline = call.library.rename(call.root / "archived.json")
    try:
        call("edit", file="roles.canto", revision=3, operations=[dict(op="track.set", id="all", hits=None)])
        reopened = read(call, "roles.canto")
        assert not reopened[-1].get("hits") and reopened[2] == iron
    finally:
        offline.rename(call.library)


def snapshots(call, custom, palette):
    original = (call.root / "shared.canto").read_bytes()
    version = dict(update=custom["id"], instrumentRevision=1)
    call("instrument-save", **version, drumHits=[BLOCK], error="invalid")
    call("instrument-save", **version, clear=["drumHits"], error="invalid")
    call("instrument-save", **version, drumHits=[BLOCK, dict(BELL, pitch=74)])
    revised = call("palettes", palette=palette["id"])["palette"]
    assert revised["revision"] == palette["revision"] + 1 and revised["parts"][1]["hits"][0]["pitch"] == 74
    assert original == (call.root / "shared.canto").read_bytes()
    saved = call("palette-capture", file="shared.canto", revision=3, name="Recorded")["palette"]
    bell = saved["parts"][2]
    assert bell["snapshot"] and bell["hits"][0]["pitch"] == 72
    revise(call, saved, [dict(id=bell["id"]), dict(instrument=CUSTOM, hits=["Block"])])
    pinned = call("palettes", palette="Recorded")["palette"]
    revise(call, pinned, [dict(combine=[row["id"] for row in pinned["parts"]])], error="invalid")
    call("new", file="restored.canto", palette="Recorded")
    restored = read(call, "restored.canto")[0]
    assert restored["hits"] == bell["hits"] and not restored["notes"]
    call("edit", file="shared.canto", revision=3, operations=[
        dict(op="instrument.apply", track=read(call, "shared.canto")[2]["id"], instrument=CUSTOM)])
    assert read(call, "shared.canto")[2]["notes"][0]["pitch"] == 74


def exercise(binary, folder, mcp):
    root = folder / ("mcp" if mcp else "cli")
    root.mkdir()
    call = workflows.Session(binary, root, mcp)
    try:
        custom = sources(call)
        shared, split, palette = layouts(call)
        staff = write(call, shared, split)
        exports(call)
        edits(call, staff)
        snapshots(call, custom, palette)
        print(f"{root.name.upper()} percussion workflows passed ({call.calls} requests)")
    finally:
        call.close()


if __name__ == "__main__":
    repository = Path(__file__).resolve().parents[1]
    executable = Path(sys.argv[1]).resolve() if len(sys.argv) > 1 else repository / ".build/debug/canto"
    staging = repository / ".build"
    with TemporaryDirectory(prefix="percussion-workflows.", dir=staging if staging.is_dir() else None) as folder:
        for mcp in (False, True):
            exercise(executable, Path(folder), mcp)
