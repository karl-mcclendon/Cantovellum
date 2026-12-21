import json
import os
from pathlib import Path
import re
import subprocess
import sys
from tempfile import TemporaryDirectory


def cli_options(name, arguments):
    options = [name]
    for key, value in arguments.items():
        if key in ("file", "output", "command") or (key == "source" and name == "import"):
            options.append(value)
            continue
        flag = re.sub("[A-Z]", lambda match: "-" + match.group().lower(), key)
        options.append("--json" if key == "operations" else "--" + flag)
        if value is not True:
            options.append(json.dumps(value) if isinstance(value, list) else str(value))
    return options


class Session:
    def __init__(self, binary, root, mcp):
        self.binary = binary
        self.root = root
        self.library = root / (".cantovellum-sounds.json" if mcp else "library.json")
        shared = root / "unused.json" if mcp else self.library
        self.env = dict(os.environ, CANTOVELLUM_SOUND_LIBRARY=str(shared), CANTOVELLUM_SESSION=root.parent.name)
        self.calls = 0
        self.server = None
        if mcp:
            self.server = subprocess.Popen(
                [binary, "mcp", "--root", root, "--isolated-sounds"], cwd=root, env=self.env,
                text=True, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
            )

    def rpc(self, method, **params):
        self.calls += 1
        request = dict(jsonrpc="2.0", id=self.calls, method=method, params=params)
        print(json.dumps(request), file=self.server.stdin, flush=True)
        reply = json.loads(self.server.stdout.readline())
        assert reply["id"] == self.calls and "result" in reply, reply
        return reply["result"]

    def close(self):
        if self.server:
            self.server.stdin.close()
            assert self.server.wait(timeout=10) == 0
            assert not (self.root / "unused.json").exists()

    def files(self):
        return {p.name: p.read_bytes() for p in self.root.iterdir() if p.is_file()}

    def __call__(self, name, /, *, error=None, **arguments):
        unchanged = error or arguments.get("dryRun")
        if unchanged:
            before = self.files()
        if self.server:
            tool = "canto_" + name.replace("-", "_")
            reply = self.rpc("tools/call", name=tool, arguments=arguments)
            result = reply["structuredContent"]
            assert reply["isError"] == (not result["ok"])
            assert json.loads(reply["content"][0]["text"]) == result
        else:
            self.calls += 1
            command = [self.binary, *cli_options(name, arguments)]
            reply = subprocess.run(command, cwd=self.root, env=self.env, text=True,
                                   capture_output=True, timeout=30)
            try:
                result = json.loads(reply.stderr if reply.returncode else reply.stdout)
            except json.JSONDecodeError as error:
                raise AssertionError((name, reply.returncode, reply.stderr[:800])) from error
            assert (reply.returncode == 0) == result["ok"]
        if unchanged:
            assert before == self.files(), (name, "modified files")
        if name != "schema":
            assert '"state":' not in json.dumps(result), name
        if error:
            assert not result["ok"] and result["error"]["code"] == error, (name, arguments, result)
            assert result["error"]["message"]
            return result["error"]
        assert result["ok"], (name, arguments, result)
        return result


def tool_catalog(call):
    if call.server:
        call.rpc("initialize", protocolVersion="2025-11-25")
        print('{"jsonrpc":"2.0","method":"notifications/initialized"}', file=call.server.stdin, flush=True)
        tools = call.rpc("tools/list")["tools"]
    else:
        tools = call("schema")["tools"]
    return {tool["name"]: tool for tool in tools}


def discover(call):
    catalog = tool_catalog(call)
    for command in ("instruments", "instrument_save", "instrument_remove", "palettes",
                    "palette_save", "palette_remove", "palette_capture", "plugins"):
        tool = catalog["canto_" + command]
        assert tool["annotations"]["readOnlyHint"] == command.endswith("s")
    assert "palette" in catalog["canto_new"]["inputSchema"]["properties"]
    assert "trustPlugins" not in catalog["canto_render"]["inputSchema"]["properties"]
    for operation in ("instrument.apply", "track.add", "sound.map", "sound.technique.set"):
        example = call("schema", command=operation)["example"]
        assert example["op"] == operation
    plugins = call("plugins")
    if any(item["name"] == "BBC Symphony Orchestra" for item in plugins["plugins"]):
        matches = call("plugins", search="BBCSO")
        assert any(item["name"] == "BBC Symphony Orchestra" for item in matches["plugins"])
        saved = call("instrument-save", name="BBC Draft", plugin="BBCSO", collection="Discover")
        assert saved["instrument"]["needsPatchCapture"]
        assert call("instruments", search="BBCSO Discover")["configured"][0]["id"] == saved["instrument"]["id"]
    sampler = next((item for item in plugins["sources"] if item["name"] == "AUSampler"), None)
    if sampler:
        uncaptured(call, sampler)
    assert call("instruments")["instruments"][40]["name"] == "Violin"
    assert call("instruments", instrument="Flute")["instrument"]["id"] == "builtin-73"
    call("instrument-save", name="Test", plugin="unregistered.aumu.test", error="not_found")
    if not call.server:
        call("instrument-save", name="--plugin", error="usage")


def uncaptured(call, sampler):
    saved = call("instrument-save", name="Sampler", plugin=sampler["id"], patch="Grand")
    source = saved["instrument"]
    assert source["sourceStatus"] == "available" and not source["hasState"]
    assert source["needsPatchCapture"] and "add" not in saved and "Instrument Setup" in saved["capture"]
    assert call("instruments", search="AUSampler")["configured"][0]["id"] == source["id"]
    revised = call("instrument-save", update=source["id"], instrumentRevision=1, collection="Draft")
    assert revised["instrument"]["needsPatchCapture"]
    target = dict(file="capture.canto", revision=1)
    initial = call("new", file=target["file"])["tracks"][0]["id"]
    for operation in (dict(op="track.add", instrument="Sampler"),
                      dict(op="track.set", id=initial, instrument=source["id"]),
                      dict(op="instrument.apply", track=initial, instrument=source["id"]),
                      dict(op="sound.apply", track=initial, sound="Sampler")):
        problem = call("edit", **target, operations=[operation], error="invalid")
        assert "capture" in problem["message"].lower(), problem
    problem = call("sound-default", sound=source["id"], soundRevision=2, error="invalid")
    assert "capture" in problem["message"].lower(), problem
    problem = call("palette-save", name="Draft", parts=[dict(instrument=source["id"])], error="invalid")
    assert "capture" in problem["message"].lower(), problem
    plugin = dict(name="Uncaptured", type="aumu", manufacturer="test", subtype="Demo")
    assert call("edit", **target, operations=[dict(op="track.add", id="raw", instrument=plugin)])["revision"] == 2
    published = call("sound-save", file=target["file"], revision=2, track="raw", name="Pending", fallback=73)
    assert published["sound"]["needsPatchCapture"] and "capture" in published and "apply" not in published


def configure(call):
    glass = call("instrument-save", name="Glass Tide")["instrument"]
    assert glass["program"] == 0 and glass["revision"] == 1
    revision = dict(update=glass["id"], instrumentRevision=1)
    glass = call("instrument-save", **revision, fallback="Violin", family="Synth",
                 collection="Homemade", partName="Glass", clef="bass",
                 rules=[dict(op="sound.map", written="staccato", gate=0.3)])["instrument"]
    assert glass["id"] == revision["update"] and glass["program"] == 40 and glass["revision"] == 2
    call("instrument-save", error="conflict", **revision, fallback="Flute")
    call("instrument-save", error="invalid", name="Glass Tide", fallback="Flute")
    call("instrument-save", error="invalid", name="Bad kit", fallback="Flute", **{"from": "builtin-drums"})
    call("instrument-save", error="invalid", name="No Score",
         rules=[dict(op="sound.map", track="fl", written="staccato", gate=0.3)])
    call("instrument-save", error="conflict", name="Outdated", **{"from": glass["id"]}, fromRevision=1)
    copy = call("instrument-save", name="Veil", **{"from": "Glass Tide"})["instrument"]
    assert copy["id"] != glass["id"] and copy["revision"] == 1 and copy["program"] == 40
    renamed = call("instrument-save", update=copy["id"], instrumentRevision=1, name="Bright Veil",
                   clear=["partName", "clef", "collection"])["instrument"]
    assert renamed["partName"] == "Bright Veil" and "collection" not in renamed
    for text in ("glass tide", "synth", "homemade"):
        assert glass["id"] in [item["id"] for item in call("instruments", search=text)["configured"]]
    source = call("new", file="source.canto", blank=True, bars=1)
    missing = dict(name="Missing Flutes", type="aumu", manufacturer="test", subtype="NoAU", state="YWJjZA==")
    call("edit", file="source.canto", projectId=source["id"], revision=1, operations=[
        dict(op="track.add", id="fl", program="Flute", instrument=missing),
        dict(op="track.add", id="pad", instrument=glass["id"], instrumentRevision=2),
        dict(op="sound.technique.set", track="fl", id="long", name="Long",
             trigger=dict(kind="keyswitch", number=12)),
        dict(op="sound.technique.set", track="fl", id="short", name="Short",
             trigger=dict(kind="keyswitch", number=13)),
        dict(op="sound.map", track="fl", written="normal", techniqueId="long"),
        dict(op="sound.map", track="fl", written="staccato", techniqueId="short"),
    ])
    original = (call.root / "source.canto").read_bytes()
    core = call("sound-save", file="source.canto", revision=2, track="fl", name="Core Flute",
                family="Winds", collection="Core", patch="First Desk")["sound"]
    assert (call.root / "source.canto").read_bytes() == original
    assert core["sourceStatus"] == "missing" and core["fallback"] == "Flute" and core["hasState"]
    assert call("instruments", search=core["sourceID"])["configured"][0]["id"] == core["id"]
    pad = call("read", file="source.canto", compact=True)["score"]["tracks"][1]
    assert pad["name"] == "Glass" and pad["clef"] == "bass"
    details = call("instruments", instrument="Core Flute")["instrument"]
    assert any(t["id"] == "short" and t["trigger"]["number"] == 13 for t in details["techniques"])
    assert {m["written"] for m in details["mappings"]} == {"normal", "staccato"}
    complete = call("instruments", instrument=core["id"], full=True)["instrument"]
    assert len(complete["mappings"]) > len(details["mappings"])
    remove = dict(op="sound.technique.remove", id="short")
    clear = dict(op="sound.map", written="staccato", techniqueId=None)
    duplicate = {"name": "Legato only", "from": core["id"]}
    problem = call("instrument-save", **duplicate, rules=[remove], error="invalid")
    assert problem["path"] == "rules[0]" and "track" not in problem
    call("instrument-save", **duplicate, rules=[remove, clear])
    short_removed = call("instruments", instrument=duplicate["name"])["instrument"]
    assert all(item["id"] != "short" for item in short_removed["techniques"])
    call("instrument-save", name="Discover Flute", **{"from": core["id"]}, collection="Discover",
         rules=[dict(op="sound.technique.set", id="short", name="Shorter",
                     trigger=dict(kind="keyswitch", number=17))])
    return glass, core


def palette(call, glass, core):
    parts = [dict(name="Flute I", instrument=core["id"], instrumentRevision=1),
             dict(name="Flute II", instrument="Core Flute", clef="treble"),
             dict(instrument="Bright Veil"), dict(instrument=glass["id"], name="Glass Atmosphere · Upper Harmonics"),
             dict(instrument="builtin-73", name="Bass Flute"), dict(instrument="builtin-drums")]
    palette = call("palette-save", name="Draft", parts=parts)["palette"]
    rows = [{"id": part["id"]} for part in palette["parts"]]
    assert len(set(row["id"] for row in rows)) == len(parts)
    rearranged = [rows[i] for i in (0, 1, 4, 2, 3)]
    revision = dict(update=palette["id"], paletteRevision=1)
    call("palette-save", **revision, parts=[rows[0], rows[0]], error="invalid")
    call("palette-save", **revision, parts=[dict(instrument="ghost")], error="not_found")
    call("palette-save", **revision, parts=rearranged, name="Chamber Glass")
    call("palette-save", **revision, name="Old", error="conflict")
    call("new", file="rejected.canto", palette=palette["id"], paletteRevision=1, error="conflict")
    call("new", file="rejected.canto", palette=palette["id"], blank=True, error="invalid")
    call("new", file="rejected.canto", palette=palette["id"], template="source.canto", error="invalid")
    current = call("palettes", palette="Chamber Glass")["palette"]
    assert current["revision"] == 2 and current["parts"][2]["name"] == "Bass Flute"
    for query in ("chamber", "Flute II", "Glass Tide", "Homemade", "Missing Flutes"):
        assert call("palettes", search=query)["palettes"][0]["id"] == current["id"], query
    assert not call("palettes", search="absent")["palettes"]
    conflict = call("instrument-remove", instrument=core["id"], instrumentRevision=1, error="invalid")
    assert "Chamber Glass" in conflict["message"]
    call("palettes", palette="Missing Palette", error="not_found")
    return current


def arrange(call, current, core):
    score = call("new", file="cue.canto", palette=current["name"], paletteRevision=2, bars=1)
    tracks = score["tracks"]
    assert [item["name"] for item in tracks] == [part["name"] for part in current["parts"]]
    assert len({t["id"] for t in tracks}) == 5
    assert tracks[0]["sound"]["id"] == tracks[1]["sound"]["id"] == core["id"]
    first, second = tracks[0]["id"], tracks[1]["id"]
    target = dict(file="cue.canto", projectId=score["id"])
    call("edit", **target, revision=1, operations=[
        dict(op="note.add", track=first, id="a", pitch="D5", start=0, playbackTechnique="short"),
        dict(op="note.add", track=second, id="b", pitch="E5", start=480, marks=["staccato", "accent"]),
        dict(op="track.set", id=second, pan=-0.4, volume=0.6, reverb=0.1,
             effects=[dict(type="aufx", subtype="NoFx", manufacturer="test", name="Delay", bypass=True)]),
        dict(op="cc.set", track=second, tick=0, number=11, value=77),
        dict(op="sound.map", track=second, written="staccato", gate=0.4),
    ])
    original = (call.root / "cue.canto").read_bytes()
    overview = call("overview", **target)["tracks"][0]
    assert overview["sourceStatus"] == "missing" and overview["soundRevision"] == 1 and overview["fallback"] == "Flute"
    analysis = call("analyze", **target, playback=True, track=first)["tracks"][0]
    assert analysis["sound"]["sourceStatus"] == "missing" and not analysis["sound"]["bypass"]
    assert analysis["playback"][0]["trigger"]["number"] == 13
    call("render", file="cue.canto", output="denied.wav", error="trust_required")
    audio = call("render", file="cue.canto", output="test.wav", builtin=True)
    assert audio["samplePeak"] > 0 and (call.root / "test.wav").read_bytes()[:4] == b"RIFF"
    trial = [dict(op="instrument.apply", track=first, instrument="Glass Tide")]
    comparison = call("compare", file="cue.canto", output="comparison.wav", revision=2, bars="1",
                      builtin=True, operations=trial)
    assert comparison["preview"]["trackChanges"] == 1 and comparison["builtin"]
    assert [s["side"] for s in comparison["stats"]["segments"] if s["sourcePeak"] > 0] == ["a", "b"]
    assert any(w["code"] == "unavailable_technique" for w in comparison["warnings"])
    rule = dict(op="sound.technique.set", id="short", name="Very Short", trigger=dict(kind="keyswitch", number=14))
    next_version = call("instrument-save", update=core["id"], instrumentRevision=1, fallback="Oboe", rules=[rule])
    assert next_version["instrument"]["revision"] == 2
    version = call("analyze", **target, playback=True, track=first)["tracks"][0]["sound"]
    assert version["revision"] == 1 and version["libraryStatus"] == "differentVersion"
    assert version["libraryRevision"] == 2 and version["fallback"] == "Flute"
    captured = call("palette-capture", **target, revision=2, name="Concert Draft")["palette"]
    assert all(p["snapshot"] and p["instrumentRevision"] == 1 for p in captured["parts"][:2])
    reordered = [dict(id=part["id"]) for part in reversed(captured["parts"])]
    reordered[0]["name"] = "Renamed"
    call("palette-save", update=captured["id"], paletteRevision=1, parts=reordered)
    restored = call("new", file="copy.canto", palette=captured["id"])["tracks"]
    assert restored[0]["name"] == "Renamed" and restored[-1]["sound"]["revision"] == 1
    assert restored[-1]["sound"]["hasState"] and restored[-1]["sound"]["sourceStatus"] == "missing"
    reload = call("read", file="copy.canto", compact=True)["score"]["tracks"]
    assert all(not t["notes"] for t in reload)
    assert any(m["written"] == "staccato" and m["gate"] == 0.4 for m in reload[-2]["sound"]["mappings"])
    latest = call("new", file="latest.canto", palette=current["id"])["tracks"]
    assert latest[0]["sound"]["revision"] == 2 and latest[0]["sound"]["fallback"] == "Oboe"
    replacement = dict(op="instrument.apply", track=latest[0]["id"], instrument="Violin")
    call("edit", file="latest.canto", revision=1, operations=[replacement])
    restored = call("edit", file="latest.canto", revision=2, operations=[
        dict(replacement, instrument=core["id"], instrumentRevision=2)])
    assert restored["results"][0]["sound"] == latest[0]["sound"]
    assert (call.root / "cue.canto").read_bytes() == original
    before = call("read", **target, compact=True)["score"]["tracks"]
    preview = [dict(op="instrument.apply", track=second, instrument="Discover Flute")]
    check = call("edit", **target, revision=2, operations=preview, dryRun=True)
    assert check["results"][0]["sound"]["name"] == "Discover Flute"
    change = [dict(op="instrument.apply", track=second, instrument="Glass Tide", instrumentRevision=2)]
    call("edit", **target, revision=1, operations=change, error="conflict")
    call("edit", file="cue.canto", projectId="wrong", revision=2, operations=change, error="conflict")
    call("edit", **target, revision=2, operations=[dict(change[0], instrumentRevision=1)], error="conflict")
    call("edit", **target, revision=2, operations=change, dryRun=True)
    call("edit", **target, revision=2, operations=change)
    after = call("read", **target, revision=3, compact=True)["score"]["tracks"]
    assert before[:1] + before[2:] == after[:1] + after[2:]
    assert after[1]["sound"]["name"] == "Glass Tide" and after[1]["program"] == 40
    for key in ("id", "name", "clef", "notes", "controls", "effects", "pan", "volume", "reverb"):
        assert before[1][key] == after[1][key], key
    assert before[0]["notes"][0]["playbackTechnique"] == "short"
    call("palette-capture", **target, revision=2, name="Stale", error="conflict")
    call("palette-remove", palette=current["id"], paletteRevision=1, error="conflict")
    call("palette-remove", palette=current["id"], paletteRevision=2)
    call("instrument-remove", instrument=core["id"], instrumentRevision=2)
    assert call("read", **target, compact=True)["score"]["tracks"] == after
    assert call("new", file="offline.canto", palette="Concert Draft")["tracks"][-1]["sound"]["hasState"]


def ambiguity(call):
    library = json.loads(call.library.read_text())
    library["sounds"][0]["name"] = "Shared"
    other = next(s for s in library["sounds"] if s["program"] != library["sounds"][0]["program"])
    other["name"] = "Shared"
    call.library.write_text(json.dumps(library))
    conflict = call("instruments", instrument="Shared", error="invalid")
    assert set(conflict["ids"]) == {library["sounds"][0]["id"], other["id"]}
    assert call("instruments", instrument=other["id"])["instrument"]["name"] == "Shared"


def exercise(binary, folder, mcp):
    root = folder / ("mcp" if mcp else "cli")
    root.mkdir()
    call = Session(binary, root, mcp)
    try:
        discover(call)
        glass, core = configure(call)
        current = palette(call, glass, core)
        arrange(call, current, core)
        if mcp:
            call("new", file="../outside.canto", palette="Concert Draft", error="invalid")
            assert not (folder / "outside.canto").exists()
            call("render", file="cue.canto", output="forbidden.wav", trustPlugins=True, error="invalid")
        ambiguity(call)
        print(f"{root.name.upper()} instrument workflows passed ({call.calls} requests)")
    finally:
        call.close()


if __name__ == "__main__":
    repository = Path(__file__).resolve().parents[1]
    executable = Path(sys.argv[1]).resolve() if len(sys.argv) > 1 else repository / ".build/debug/canto"
    staging = repository / ".build"
    with TemporaryDirectory(prefix="instrument-workflows.", dir=staging if staging.is_dir() else None) as folder:
        for mcp in (False, True):
            exercise(executable, Path(folder), mcp)
