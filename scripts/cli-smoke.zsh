#!/bin/zsh
set -euo pipefail
repo=${0:A:h:h}
binary=${1:-$repo/.build/debug/canto}
binary=${binary:A}
fixture=$repo/Examples/canon.json
appVersion=$(/usr/bin/plutil -extract CFBundleShortVersionString raw -o - "$repo/Resources/Info.plist")
work=$(mktemp -d "${TMPDIR:-/tmp}/canto-smoke.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
cd "$work"
export CANTOVELLUM_SOUND_LIBRARY="$work/sounds.json"

function expect_error {
    local statusCode=$1 code=$2
    shift 2
    if "$binary" "$@" >out 2>err; then
        print -u2 "Unexpected success $*"
        exit 1
    else
        [[ $? == "$statusCode" ]] || { cat err >&2; exit 1; }
    fi
    jq -e --arg code "$code" '.ok == false and .error.code == $code' err >/dev/null
}

"$binary" --help | grep 'canto edit' >/dev/null
"$binary" --help | grep -- '--isolated-sounds' >/dev/null
expect_error 2 usage mcp --shared-sounds --isolated-sounds </dev/null
expect_error 2 usage mcp --isolated-sounds --shared-sounds </dev/null
expect_error 2 usage mcp --shared-sounds --shared-sounds </dev/null
expect_error 2 usage mcp --isolated-sounds --isolated-sounds </dev/null
"$binary" schema edit | jq -e '.tools[0].inputSchema.properties.operations.items.oneOf | length >= 18' >/dev/null
"$binary" schema operations | jq -e '.operations | length == 30 and has("sound.map.reset")
    and has("aux.add") and has("aux.set") and has("aux.remove") and has("aux.move") and has("send.set")
    and has("sound.technique.set") and has("sound.technique.remove") and has("sound.technique.reset")' >/dev/null
"$binary" schema motif.place | jq -e '.example.op == .operation and .inputSchema.properties.count.minimum == 1' >/dev/null
"$binary" instruments | jq -e '.instruments[40].name == "Violin"' >/dev/null
"$binary" new minor.canto --bars 1 --tempo 120 --key -1 --mode minor |
    jq -e '.mode == "minor" and .key == -1' >/dev/null
expect_error 2 invalid new bad.canto --mode dorian
"$binary" render minor.canto silence.wav |
    jq -e '.duration > 4 and .samplePeak == 0 and .peakDBFS == null and .clippedSamples == 0' >/dev/null
"$binary" new canon.canto --blank | jq -e '.revision == 1 and .tracks == []' >/dev/null
ln -s canon.canto linked.canto
mkdir folder.canto
touch .hidden.canto
"$binary" list "$work" | jq -e '.files == ["canon.canto","minor.canto"]' >/dev/null
expect_error 2 invalid new bad.canto --meter 6/3
expect_error 2 invalid new bad.canto --meter 33/8
expect_error 2 invalid new bad.canto --meter 7/8/4
"$binary" new winds.canto --blank --bars 4 --meter 6/8 |
    jq -e '.meter == "6/8" and .ticksPerBar == 1440' >/dev/null
"$binary" edit winds.canto --revision 1 --json '[
  {"op":"track.add","id":"fl","program":"Flute"},
  {"op":"notes.add","track":"fl","notes":[
    {"id":"tail","start":1920,"pitch":"F4","duration":120},
    {"id":"second","start":1680,"pitch":"D4","duration":240},
    {"id":"first","start":1440,"pitch":"C4","duration":360},
    {"id":"z","start":1920,"pitch":"E4","duration":120},
    {"id":"a","start":1920,"pitch":"E4","duration":120}
  ]},
  {"op":"marker.set","tick":1440,"name":"Flute"}
]' | jq -e '.results[2].name == "Flute"' >/dev/null
"$binary" edit winds.canto --revision 2 --dry-run --json '[{"op":"marker.remove","tick":1440}]' |
    jq -e '.results[0].name == "Flute" and .results[0].tick == 1440' >/dev/null
"$binary" analyze winds.canto --bars 2 |
    jq -e '.warnings[] | select(.code == "multiple_voices") |
        .tick == 1680 and .bar == 2 and .noteIDs == ["first","second"] and .peakVoices == 3' >/dev/null
jq '.tracks[0].controls = [{"tick":1920,"number":1,"value":55},{"tick":1440,"number":11,"value":65},
                           {"tick":1440,"number":1,"value":75}]' winds.canto >unsorted.canto
"$binary" read unsorted.canto |
    jq -e '.score.loopEnd == 5760 and .score.tracks[0].notes[0].id == "tail" and .score.tracks[0].controls[0].tick == 1920' >/dev/null
"$binary" read unsorted.canto --bars 2 |
    jq -e '.score.tracks[0] | [.notes[].id] == ["first","second","a","z","tail"]
           and [.controls[].value] == [75,65,55]' >/dev/null
expect_error 2 invalid edit canon.canto --revision 1 --json '[
  {"op":"score.set","bars":8,"numerator":7,"denominator":8},
  {"op":"track.add","id":"p"},
  {"op":"notes.add","track":"p","notes":[{"pitch":60,"start":0},{"pitch":64,"start":"8:7:0"}]}
]'
jq -e '.error.path == "operations[2].notes[1].duration" and .error.maxDuration == 240' err >/dev/null
"$binary" edit canon.canto --revision 1 --dry-run --json '[
  {"op":"score.set","bars":8,"numerator":7,"denominator":8},
  {"op":"track.add","id":"p"},
  {"op":"cc.ramp","track":"p","start":"8:7:0","end":"9:1:0","from":10,"to":100}
]' | jq -e '.results[2].end == 13439' >/dev/null
expect_error 3 conflict new canon.canto
expect_error 2 usage edit canon.canto --input "$fixture"
"$binary" edit canon.canto --revision 1 --dry-run --input "$fixture" |
    jq -e '.dryRun and .revision == 1 and .preview.noteChanges.added == 26 and .preview.mode == "minor"
           and (.preview.tracks | length == 3) and (.preview.notes | length == 16)' >/dev/null
"$binary" edit canon.canto --revision 1 --dry-run --full --input "$fixture" |
    jq -e '.full and ([.preview.tracks[].notes[]] | length == 26)' >/dev/null
"$binary" validate canon.canto | jq -e '.revision == 1 and .tracks == []' >/dev/null
"$binary" edit canon.canto --revision 1 <"$fixture" | jq -e '.revision == 2' >/dev/null
"$binary" read canon.canto --track lead | jq -e '[.score.tracks[0].notes[].start] | . == sort' >/dev/null
cp canon.canto ensemble.canto
jq -n '[
  {"op":"score.set","numerator":6,"denominator":8,"bars":8},
  {"op":"track.set","id":"lead","mute":true,"volume":0.7,
   "instrument":{"name":"Strings","type":"aumu","subtype":"test","manufacturer":"demo","state":("QUJD"*16384)},
   "effects":[{"name":"Room","type":"aufx","subtype":"room","manufacturer":"demo","state":"AAEC","bypass":true},
              {"name":"EQ","type":"aufx","subtype":"tone","manufacturer":"demo"}]},
  {"op":"track.set","id":"echo","solo":true}
]' | "$binary" edit ensemble.canto --revision 2 >edited.json
jq -e '.revision == 3 and (has("score") | not)' edited.json >/dev/null
[[ $(wc -c < edited.json) -lt 1024 ]]
cp ensemble.canto source-copy
expect_error 2 invalid new rejected.canto --blank --template ensemble.canto
"$binary" new variation.canto --template ensemble.canto --title Variation --tempo 91 --bars 2 --key 2 --mode major |
    jq -e --slurpfile old ensemble.canto '.revision == 1 and .id != $old[0].id and .title == "Variation"
        and .key == 2 and .mode == "major" and .bars == 2 and .ticksPerBar == 1440' >/dev/null
"$binary" new remetered.canto --template ensemble.canto --meter 7/8 >/dev/null
"$binary" read remetered.canto --compact |
    jq -e '.score.numerator == 7 and .score.denominator == 8 and .score.loopEnd == 13440' >/dev/null
cmp ensemble.canto source-copy
"$binary" read ensemble.canto >ensemble.json
"$binary" read variation.canto |
    jq -e --slurpfile old ensemble.json '.score | .tempo == 91 and .markers == [] and .motifs == []
        and (.loopEnabled | not) and .loopStart == 0 and .loopEnd == 2880
        and .tracks == ($old[0].score.tracks | map(.notes=[] | .controls=[] | .mute=false | .solo=false))' >/dev/null
"$binary" read variation.canto --compact --track lead --bars 1 |
    jq -e '.compact and (.score.tracks | length == 1) and (.score.tracks[0] |
        .instrument.hasState and .instrument.name == "Strings" and (.instrument | has("state") | not)
        and .effects[0].hasState and .effects[0].bypass and (.effects[0] | has("state") | not)
        and .effects[1].hasState == false)' >/dev/null
"$binary" edit variation.canto --revision 1 --dry-run --json '[{"op":"track.set","id":"lead","volume":0.6}]' >preview.json
[[ $(wc -c < preview.json) -lt 2048 ]]
"$binary" edit variation.canto --revision 1 --dry-run --full --json '[{"op":"track.set","id":"lead","volume":0.6}]' |
    jq -e '.preview.tracks[0].instrument.state | length == 65536' >/dev/null
cp canon.canto unchanged.canto
expect_error 3 conflict edit canon.canto --revision 1 --input "$fixture"
expect_error 2 invalid edit canon.canto --revision 2 --json '[{"op":"score.set","tempo":120},{"op":"note.add","track":"bass","pitch":"C3","start":7679}]'
expect_error 2 invalid edit canon.canto --revision 2 --json '[{"op":"track.set","id":"bass","mute":1}]'
expect_error 2 invalid edit canon.canto --revision 2 --json '[{"op":"score.set","temop":120}]'
expect_error 2 invalid edit canon.canto --revision 2 --json '[{"op":"marker.set","tick":"1:5:0","name":"outside meter"}]'
cmp canon.canto unchanged.canto
"$binary" read canon.canto --track echo --bars 3 |
    jq -e '.start == 3840 and .end == 5760 and .score.tracks[0].notes[0].pitch == 69' >/dev/null
"$binary" read canon.canto --compact --track lead --bars 3 |
    jq -e '.openingControls == {"lead":{"11":{"tick":3720,"value":116}}}
        and .score.tracks[0].controls == [{"tick":3840,"number":11,"value":118}]' >/dev/null
"$binary" analyze canon.canto --bars 1-3 | jq -e '.warnings == [] and .tracks[0].peakVoices == 1' >/dev/null
for format in mid musicxml; do
    "$binary" export canon.canto "canon.$format" >/dev/null
    expect_error 3 conflict export canon.canto "canon.$format"
    "$binary" import "canon.$format" "$format.canto" >/dev/null
    "$binary" read "$format.canto" | jq -e '[.score.tracks[].notes[]] | length == 26' >/dev/null
done
expect_error 2 invalid render canon.canto rejected.wav --loop --bars 2
expect_error 2 invalid render canon.canto rejected.wav --bars 2-5
"$binary" render canon.canto excerpt.wav --bars 2-3 |
    jq -e '.start == 1920 and .end == 5760 and (.duration * 48000 | round == 213333) and .samplePeak > 0' >/dev/null
[[ ! -e rejected.wav && $(head -c 4 excerpt.wav) == RIFF ]]
cmp canon.canto unchanged.canto
"$binary" render canon.canto lead.wav --track lead --loop |
    jq -e '.duration > 8.88 and .duration < 8.90 and .samplePeak > 0 and .peakDBFS < 0 and .clippedSamples >= 0' >/dev/null
[[ $(head -c 4 lead.wav) == RIFF && $(wc -c < lead.wav) -gt 1024 ]]
"$binary" new aux.canto --blank --bars 1 --tempo 120 |
    jq -e '[.auxes[] | [.id,.name,.space]] == [["hall","Symphonic Hall","symphonic"]]' >/dev/null
"$binary" edit aux.canto --revision 1 --json '[
  {"op":"track.add","id":"stage","program":"Harp","sound":"builtin"},
  {"op":"note.add","track":"stage","start":0,"pitch":"C4"},
  {"op":"aux.add","id":"echo","name":"Echo","effects":[{"name":"Delay","type":"aufx","subtype":"test","manufacturer":"demo","state":"AAEC"}]},
  {"op":"aux.set","id":"hall","space":"grand","preDelay":45,"decay":0.75,"lowCut":150,"highCut":7800},
  {"op":"aux.move","id":"echo","index":0},
  {"op":"send.set","track":"stage","aux":"echo","level":0.4},
  {"op":"send.set","track":"stage","aux":"hall","level":0.25}
]' | jq -e '.revision == 2 and (.results[0].sends | with_entries(.value |= (. * 100 | round))) == {"hall":20}' >/dev/null
"$binary" read aux.canto --compact | jq -e '.score |
    .auxes[0].id == "echo" and .auxes[0].effects[0].hasState and (.auxes[0].effects[0] | has("state") | not)
    and .auxes[1].preDelay == 45 and .auxes[1].space == "grand" and .tracks[0].reverb == 0.25' >/dev/null
expect_error 1 trust_required render aux.canto rejected.wav
expect_error 2 invalid render aux.canto rejected.wav --bus hall
expect_error 1 not_found render aux.canto rejected.wav --bus aux:missing
"$binary" render aux.canto stripped.wav --builtin --bus aux:echo |
    jq -e '.bus == "aux:echo" and .samplePeak == 0 and .peakDBFS == null' >/dev/null
"$binary" render aux.canto isolated.wav --builtin --bus aux:hall |
    jq -e '.bus == "aux:hall" and .duration > 4 and .samplePeak > 0' >/dev/null
"$binary" edit aux.canto --revision 2 --json '[
  {"op":"aux.remove","id":"echo"},
  {"op":"aux.set","id":"hall","impulse":"excerpt.wav"}
]' | jq -e '.revision == 3 and .results[1].customImpulse.frames == 213333' >/dev/null
"$binary" read aux.canto --compact | jq -e '.score |
    (.tracks[0].sends | has("echo") | not) and .auxes[0].space == "custom"
    and (.auxes[0].customImpulse | .channels == 2 and (has("samples") | not))' >/dev/null
"$binary" render aux.canto dry.wav --bus dry --loop |
    jq -e '.bus == "dry" and .duration == 2 and .samplePeak > 0' >/dev/null
"$binary" render aux.canto wet.wav --bus wet --loop |
    jq -e '.bus == "wet" and .duration == 2 and .samplePeak > 0' >/dev/null
ln -s excerpt.wav linked.wav
"$binary" mcp --root "$work" >aux.jsonl <<'RPC'
{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25"}}
{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"canto_edit","arguments":{"file":"aux.canto","revision":3,"operations":[{"op":"aux.set","id":"hall","impulse":"linked.wav"}]}}}
{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"canto_edit","arguments":{"file":"aux.canto","revision":3,"operations":[{"op":"aux.set","id":"hall","impulse":"../excerpt.wav"}]}}}
RPC
jq -se 'length == 3 and (.[1:] | all(.result.isError and .result.structuredContent.error.code == "invalid"))' aux.jsonl >/dev/null
"$binary" edit canon.canto --revision 2 --json '[
  {"op":"track.set","id":"bass","mute":true,"pan":0.4},
  {"op":"track.move","id":"bass","index":0},
  {"op":"note.set","track":"lead","id":"cadence","pitch":"C#4"},
  {"op":"cc.remove","track":"lead","number":11,"tick":"4:1:0"},
  {"op":"marker.remove","tick":0},
  {"op":"motif.remove","id":"subject"}
]' | jq -e '.revision == 3' >/dev/null
"$binary" read canon.canto |
    jq -e '.score.tracks[0].mute and .score.tracks[1].notes[-1].pitch == 61 and .score.motifs == []' >/dev/null
"$binary" mcp --root "$work" >rpc.jsonl <<'RPC'
{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25"}}
{"jsonrpc":"2.0","method":"notifications/initialized"}
{"jsonrpc":"2.0","id":2,"method":"tools/list"}
{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"canto_read","arguments":{"file":"../canon.canto"}}}
{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"canto_edit","arguments":{"file":"canon.canto","revision":3,"operations":[{"op":"note.remove","track":"lead","id":"cadence"},{"op":"track.remove","id":"echo"}]}}}
{"jsonrpc":"2.0","id":5,"method":"tools/call","params":{"name":"canto_edit","arguments":{"file":"canon.canto","revision":3,"operations":[{"op":"score.set","tempo":36}]}}}
{"jsonrpc":"2.0","id":6,"method":"tools/call","params":{"name":"canto_list","arguments":{}}}
{"jsonrpc":"2.0","id":7,"method":"tools/call","params":{"name":"canto_new","arguments":{"file":"copy.canto","template":"ensemble.canto"}}}
{"jsonrpc":"2.0","id":8,"method":"tools/call","params":{"name":"canto_read","arguments":{"file":"copy.canto","compact":true}}}
{"jsonrpc":"2.0","id":9,"method":"tools/call","params":{"name":"canto_new","arguments":{"file":"rejected.canto","template":"linked.canto"}}}
{"jsonrpc":"2.0","id":10,"method":"tools/call","params":{"name":"canto_new","arguments":{"file":"rejected.canto","template":"../ensemble.canto"}}}
{"jsonrpc":"2.0","id":11,"method":"tools/call","params":{"name":"canto_new","arguments":{"file":"rejected.canto","template":"source-copy"}}}
{"jsonrpc":"2.0","id":12,"method":"tools/call","params":{"name":"canto_read","arguments":{"file":"canon.canto","bars":"3","track":"lead"}}}
{"jsonrpc":"2.0","id":13,"method":"tools/call","params":{"name":"canto_render","arguments":{"file":"canon.canto","output":"preview.wav","bars":"2-3","track":"lead"}}}
{"jsonrpc":"2.0","id":14,"method":"tools/call","params":{"name":"canto_new","arguments":{"file":"triple.canto","template":"ensemble.canto","meter":"3/4"}}}
{"jsonrpc":"2.0","id":15,"method":"tools/call","params":{"name":"canto_analyze","arguments":{"file":"winds.canto","bars":"2"}}}
RPC
jq -se --arg appVersion "$appVersion" '.[0].result.serverInfo.version == $appVersion
    and .[0].result.protocolVersion == "2025-11-25" and length == 15 and (.[1].result.tools | any(.name == "canto_edit")) and .[2].result.isError
    and .[13].result.structuredContent.meter == "3/4"
    and (.[14].result.structuredContent.warnings | any(.code == "multiple_voices" and .tick == 1680))
    and .[11].result.structuredContent.openingControls.lead["11"].value == 116
    and (.[12].result.structuredContent | .start == 1920 and .end == 5760 and .samplePeak > 0)
    and (.[6].result.structuredContent | .revision == 1 and .bars == 8 and .mode == "minor" and .key == -1)
    and (.[7].result.structuredContent.score | .tempo == 108 and .tracks[0].instrument.hasState
        and (.tracks[0].instrument | has("state") | not) and .tracks[0].notes == [])
    and (.[8:11] | all(.result.isError and .result.structuredContent.error.code == "invalid"))
    and (.[5].result.structuredContent.files | contains(["canon.canto"]) and (contains(["linked.canto"]) | not))
    and .[3].result.structuredContent.revision == 4 and .[4].result.structuredContent.error.code == "conflict"' rpc.jsonl >/dev/null
[[ ! -e rejected.canto ]]
"$binary" validate canon.canto | jq -e '.revision == 4 and (.tracks | length == 2)' >/dev/null
"$binary" demo demo.canto | jq -e '.revision == 1 and (.tracks | length > 1)' >/dev/null

"$binary" new shared.canto --blank >/dev/null
previous=$("$binary" read shared.canto | jq -er 'select(.id == .score.id and .revision == 1) | .id')
mv shared.canto previous.canto
current=$("$binary" new shared.canto --template previous.canto | jq -er 'select(.revision == 1) | .id')
[[ "$previous" != "$current" ]]
cp shared.canto before-edit
batch='[{"op":"score.set","title":"Variation"}]'
expect_error 3 conflict edit shared.canto --revision 1 --project-id "$previous" --json "$batch"
jq -e --arg old "$previous" --arg new "$current" '.error | .expectedProjectId == $old and .actualProjectId == $new
    and .expected == 1 and .actual == 1' err >/dev/null
expect_error 3 conflict edit shared.canto --revision 1 --project-id "$previous" --dry-run --json "$batch"
"$binary" edit shared.canto --revision 1 --project-id "$current" --dry-run --json "$batch" |
    jq -e --arg id "$current" '.id == $id and .preview.id == $id and .preview.title == "Variation"' >/dev/null
cmp shared.canto before-edit

"$binary" mcp --root "$work" >identity.jsonl <<RPC
{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25"}}
{"jsonrpc":"2.0","method":"notifications/initialized"}
{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"canto_edit","arguments":{"file":"shared.canto","projectId":"$previous","revision":1,"operations":$batch}}}
{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"canto_edit","arguments":{"file":"shared.canto","projectId":"$current","revision":1,"operations":$batch}}}
RPC
jq -se --arg old "$previous" --arg new "$current" '.[1].result.isError and
    (.[1].result.structuredContent.error | .code == "conflict" and .expectedProjectId == $old and .actualProjectId == $new)
    and (.[2].result.structuredContent | .ok and .id == $new and .revision == 2)' identity.jsonl >/dev/null
expect_error 3 conflict edit shared.canto --project-id "$current" --revision 1 --json "$batch"
"$binary" edit shared.canto --project-id "$current" --revision 2 --json '[{"op":"score.set","tempo":120}]' |
    jq -e --arg id "$current" '.id == $id and .revision == 3' >/dev/null
"$binary" schema loop.set | jq -e '.inputSchema.properties.intro.type == "boolean"' >/dev/null
"$binary" new intro.canto --blank --bars 70 --tempo 80 >/dev/null
cycle='[{"op":"loop.set","start":"31:1:0","end":"71:1:0","enabled":true,"intro":true}]'
"$binary" edit intro.canto --revision 1 --dry-run --json "$cycle" |
    jq -e '.preview.loop == {"start":57600,"end":134400,"enabled":true,"intro":true}' >/dev/null
"$binary" mcp --root "$work" >intro.jsonl <<RPC
{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25"}}
{"jsonrpc":"2.0","method":"notifications/initialized"}
{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"canto_edit","arguments":{"file":"intro.canto","revision":1,"operations":$cycle}}}
RPC
jq -se '.[1].result.structuredContent.results[0] | .intro and .enabled' intro.jsonl >/dev/null
"$binary" read intro.canto --compact | jq -e '.score.loopIntro and .score.loopEnabled' >/dev/null
"$binary" analyze intro.canto | jq -e '.loop | .intro and .start == 57600 and .end == 134400' >/dev/null
expect_error 2 invalid edit intro.canto --revision 2 --json '[{"op":"loop.set","intro":1}]'
/bin/zsh "$repo/scripts/sound-smoke.zsh" "$binary"
print 'canto smoke checks passed'
