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
export CANTOVELLUM_SESSION="smoke-$$"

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
editHelp=$("$binary" edit --help)
noteHelp=$("$binary" help note.set)
[[ "$editHelp" == *--revision* && "$editHelp" == *--dry-run* && "$editHelp" != *--isolated-sounds* ]]
[[ "$noteHelp" == *note.set* && "$noteHelp" == *pitch* && "$noteHelp" != *--isolated-sounds* ]]
expect_error 2 usage mcp --shared-sounds --isolated-sounds </dev/null
expect_error 2 usage mcp --isolated-sounds --shared-sounds </dev/null
expect_error 2 usage mcp --shared-sounds --shared-sounds </dev/null
expect_error 2 usage mcp --isolated-sounds --isolated-sounds </dev/null
"$binary" schema >catalog.json
"$binary" sketch-delete --help | grep -- '--id ID' >/dev/null
jq -e '.tools | any(.name == "canto_sketch_delete" and .annotations.destructiveHint
    and .annotations.readOnlyHint == false and .inputSchema.required == ["file","id","revision"])' catalog.json >/dev/null
"$binary" schema edit | jq '.tools[0].inputSchema.properties.operations.items.oneOf | INDEX(.properties.op.enum[0])' >strict.json
jq 'keys' strict.json >operations.json
"$binary" schema operations >summaries.json
jq -e --slurpfile names operations.json '.operations | keys == $names[0] and has("sound.map.reset")
    and has("spot.add") and has("motif.note.set") and has("passage.add") and has("cc.curve")
    and has("notes.set") and has("notes.remove") and has("motif.capture") and has("notes.duplicate") and has("loop.selection")
    and has("aux.add") and has("aux.set") and has("aux.remove") and has("aux.move") and has("send.set")
    and has("sound.technique.set") and has("sound.technique.remove") and has("sound.technique.reset")' summaries.json >/dev/null
{
    print -r -- '{"jsonrpc":"2.0","id":0,"method":"initialize","params":{"protocolVersion":"2025-03-26"}}'
    print -r -- '{"jsonrpc":"2.0","method":"notifications/initialized"}'
    jq -c '.[] | {jsonrpc:"2.0",id:.,method:"tools/call",params:{name:"canto_schema",arguments:{command:.}}}' operations.json
} | "$binary" mcp --root "$work" --isolated-sounds >guides.jsonl
jq -se --slurpfile strict strict.json --slurpfile summaries summaries.json '
    .[1:] | (map(.id) | sort) == ($strict[0] | keys) and all(.[];
        .id as $op | (.result.content[0].text | fromjson) as $guide | ($guide.example | keys) as $fields |
        (.result | has("structuredContent") | not) and $guide.operation == $op and $guide.example.op == $op
        and $guide.description == $summaries[0].operations[$op] and $guide.inputSchema == $strict[0][$op]
        and ($guide.inputSchema.required - $fields) == [] and ($fields - ($guide.inputSchema.properties | keys)) == []
        and ($guide.inputSchema.oneOf == null or ([$guide.inputSchema.oneOf[] | select((.required - $fields) == [])] | length == 1))
    )' guides.jsonl >/dev/null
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
]' | jq -e '.results[2] | .end == 13439 and .number == 11 and .from == 10 and .to == 100
    and .step == 120 and .replacedPoints == 0' >/dev/null
expect_error 3 conflict new canon.canto
expect_error 2 usage edit canon.canto --input "$fixture"
"$binary" edit canon.canto --revision 1 --dry-run --input "$fixture" |
    jq -e '.dryRun and .delivered == false and .revision == 1 and .preview.noteChanges.added == 26 and .preview.mode == "minor"
           and (.preview.tracks | length == 3) and (.preview.notes | length == 16)' >/dev/null
"$binary" edit canon.canto --revision 1 --dry-run --full --input "$fixture" |
    jq -e '.full and .delivered == false and ([.preview.tracks[].notes[]] | length == 26)' >/dev/null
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
jq -e '.preview.tracks[0].volume * 100 | round == 60' preview.json >/dev/null
"$binary" edit variation.canto --revision 1 --dry-run --full --json '[{"op":"track.set","id":"lead","volume":0.6}]' |
    jq -e '.preview.tracks[0].instrument.state | length == 65536' >/dev/null
expect_error 2 invalid edit variation.canto --revision 1 --json '[{"op":"effect.remove","track":"lead","aux":"hall","index":0}]'
expect_error 2 invalid edit variation.canto --revision 1 --json '[{"op":"effect.remove","index":0}]'
expect_error 2 invalid edit variation.canto --revision 1 --json '[{"op":"effect.set","track":"lead","index":2,"bypass":true}]'
expect_error 1 not_found edit variation.canto --revision 1 --json '[{"op":"effect.remove","aux":"missing","index":0}]'
inserts='[
  {"op":"effect.add","track":"lead","index":1,"plugin":{"name":"Limiter","type":"aufx","subtype":"limt","manufacturer":"demo","state":"AgME"}},
  {"op":"effect.move","track":"lead","index":1,"to":0},
  {"op":"effect.set","track":"lead","index":0,"bypass":true},
  {"op":"effect.remove","track":"lead","index":2},
  {"op":"effect.add","aux":"hall","plugin":{"name":"Filter","type":"aufx","subtype":"filt","manufacturer":"demo","state":"AQID"}}
]'
"$binary" edit variation.canto --revision 1 --dry-run --json "$inserts" |
    jq -e '.preview.tracks[0].effects[0].hasState and .preview.auxes[0].effects[0].hasState
        and all(.. | objects; has("state") | not)' >/dev/null
"$binary" edit variation.canto --revision 1 --json "$inserts" |
    jq -e '.revision == 2 and all(.. | objects; has("state") | not)' >/dev/null
"$binary" analyze variation.canto --track lead | jq -e '.tracks[0] as $part |
    ($part.volume * 100 | round == 70) and ($part.pan * 100 | round == -35) and $part.mute == false and $part.solo == false
    and $part.effects[0].hasState and $part.effects[0].bypass and .auxes[0].effects[0].hasState
    and all(.. | objects; has("state") | not)' >/dev/null
"$binary" read variation.canto | jq -e --slurpfile old ensemble.json '.score | .tracks[0] as $part |
    [$part.effects[].name] == ["Limiter","Room"] and $part.effects[0].state == "AgME" and .auxes[0].effects[0].state == "AQID"
    and $part.instrument == $old[0].score.tracks[0].instrument and $part.effects[1] == $old[0].score.tracks[0].effects[0]' >/dev/null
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
expect_error 2 invalid render canon.canto rejected.wav --codec aac
expect_error 2 invalid render canon.canto rejected.mp3 --codec alac
expect_error 2 invalid render canon.canto rejected.m4a --codec mp3
expect_error 2 invalid render canon.canto rejected.ogg
"$binary" schema render | jq -e '.tools[0].inputSchema.properties.codec.enum | sort == ["aac","alac"]' >/dev/null
"$binary" render canon.canto excerpt.wav --bars 2-3 |
    jq -e '.format == "wav" and .codec == "pcm" and .start == 1920 and .end == 5760
        and (.duration * 48000 | round == 213333) and .samplePeak > 0' >/dev/null
[[ ! -e rejected.wav && ! -e rejected.mp3 && ! -e rejected.m4a && ! -e rejected.ogg && $(head -c 4 excerpt.wav) == RIFF ]]
"$binary" render canon.canto excerpt.M4A --bars 2-3 |
    jq -e '.format == "m4a" and .codec == "aac" and (.duration * 48000 | round == 213333) and .samplePeak > 0' >/dev/null
afinfo excerpt.M4A | grep 'aac ' >/dev/null
cp excerpt.M4A saved-audio
expect_error 3 conflict render canon.canto excerpt.M4A --codec alac
cmp excerpt.M4A saved-audio
if "$binary" render canon.canto excerpt.mp3 --bars 2-3 >mp3.json 2>mp3-error.json; then
    jq -e '.format == "mp3" and .codec == "mp3" and (.duration * 48000 | round == 213333) and .samplePeak > 0' mp3.json >/dev/null
    afinfo excerpt.mp3 | grep 'MPG3' >/dev/null
else
    [[ $? == 1 && ! -e excerpt.mp3 ]]
    jq -e '.error.code == "io" and (.error.message | contains("requires LAME or FFmpeg"))' mp3-error.json >/dev/null
fi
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
"$binary" render aux.canto wet.m4a --bus wet --loop --codec alac |
    jq -e '.format == "m4a" and .codec == "alac" and .bus == "wet" and .duration == 2 and .samplePeak > 0' >/dev/null
afinfo wet.m4a | grep 'alac' >/dev/null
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
{"jsonrpc":"2.0","id":16,"method":"tools/call","params":{"name":"canto_render","arguments":{"file":"canon.canto","output":"preview.m4a","codec":"alac","bars":"2-3","track":"lead"}}}
{"jsonrpc":"2.0","id":17,"method":"tools/call","params":{"name":"canto_render","arguments":{"file":"canon.canto","output":"rejected.wav","codec":"aac"}}}
{"jsonrpc":"2.0","id":18,"method":"tools/call","params":{"name":"canto_render","arguments":{"file":"canon.canto","output":"excerpt.M4A","codec":"alac"}}}
RPC
jq -se --arg appVersion "$appVersion" --slurpfile names operations.json --slurpfile catalog catalog.json '
    .[0].result.serverInfo.version == $appVersion and .[1].result.tools == $catalog[0].tools
    and .[0].result.protocolVersion == "2025-11-25" and length == 18 and .[2].result.isError
    and ([.[1].result.tools[] | select(.name == "canto_edit" or .name == "canto_render" or .name == "canto_analyze") |
        .inputSchema.properties.operations.items] |
        length == 3 and all(.[]; (has("oneOf") | not) and (.properties.op.enum | sort) == $names[0]))
    and (.[15].result.structuredContent | .format == "m4a" and .codec == "alac" and .samplePeak > 0 and .end == 5760)
    and (.[16].result | .isError and .structuredContent.error.code == "invalid")
    and (.[17].result | .isError and .structuredContent.error.code == "conflict")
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
[[ ! -e rejected.canto && ! -e rejected.wav && -s preview.m4a ]]
cmp excerpt.M4A saved-audio
"$binary" validate canon.canto | jq -e '.revision == 4 and (.tracks | length == 2)' >/dev/null
"$binary" demo demo.canto | jq -e '.revision == 1 and (.tracks | length > 1)' >/dev/null
"$binary" read demo.canto --track flute --bars 1-2 --exact |
    jq -e '.score | [.tracks[].id] == ["flute"] and (.tracks[0].notes | length > 0 and all(.[]; .start < 2880))
        and .motifs == [] and .spots == [] and .passages == []' >/dev/null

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

project=$("$binary" new return.canto --blank --bars 16 --tempo 60 | jq -er .id)
"$binary" edit return.canto --project-id "$project" --revision 1 --json '[
  {"op":"score.set","brief":"Hold back the bass."},
  {"op":"motif.define","id":"mara","name":"Mara","text":"Land on A."},
  {"op":"spot.add","id":"look","name":"Recognition","seconds":47,"motif":"mara"},
  {"op":"spot.add","id":"swell","tick":"10:1:0","endTick":"12:1:0","text":"Start swell here."},
  {"op":"spot.add","id":"after","name":"After cut","seconds":64.001},
  {"op":"spot.add","id":"cut","name":"Cut","tick":"17:1:0"},
  {"op":"spot.add","id":"late","name":"End credits","seconds":72}
]' | jq -e '.revision == 2' >/dev/null
"$binary" read return.canto --motif mara --compact |
    jq -e '.score | .brief == "Hold back the bass." and .tracks == [] and .motifs[0].notes == []
        and [.spots[].id] == ["look"] and .spots[0].position == "12:4:0"' >/dev/null
"$binary" read return.canto --spot late | jq -e '.score | .motifs == [] and .spots[0].outsideScore' >/dev/null
"$binary" read return.canto --compact | jq -e '.score.spots | map(.id)[-3:] == ["cut","after","late"] and .[-2].outsideScore' >/dev/null
"$binary" read return.canto --bars 16 | jq -e '[.score.spots[].id] == ["cut"]' >/dev/null
expect_error 2 invalid render return.canto empty.wav --motif mara
"$binary" read return.canto --bars 11 | jq -e '.score.spots | map(.id) == ["swell"] and .[0].endElapsedSeconds == 44
    and .[0].name == "" and .[0].text == "Start swell here."' >/dev/null
expect_error 2 invalid read return.canto --motif mara --spot look
expect_error 1 not_found read return.canto --spot missing
expect_error 2 invalid edit return.canto --revision 2 --json '[{"op":"spot.set","id":"look","tick":0,"seconds":1}]'
expect_error 1 not_found edit return.canto --revision 2 --json '[{"op":"spot.set","id":"look","motif":"missing"}]'
"$binary" edit return.canto --revision 2 --dry-run --json '[
  {"op":"score.set","brief":"Stay quiet."},{"op":"motif.set","id":"mara","text":"Hold A."},
  {"op":"spot.set","id":"look","text":"Wait."}
]' | jq -e '.preview | .briefChange.before == "Hold back the bass." and .briefChange.after == "Stay quiet."
    and .motifChanges.sample[0].after.text == "Hold A." and .spotChanges.sample[0].after.text == "Wait."
    and .trackChanges == 0' >/dev/null
"$binary" edit return.canto --revision 2 --json '[
  {"op":"track.add","id":"vla","program":"Viola"},
  {"op":"motif.note.add","motif":"mara","id":"e","pitch":"E4","start":0,"duration":240},
  {"op":"motif.note.add","motif":"mara","id":"g","pitch":"G4","start":240,"duration":240},
  {"op":"motif.note.add","motif":"mara","id":"a","pitch":"A4","start":480,"duration":960},
  {"op":"motif.set","id":"mara","length":1920},
  {"op":"motif.place","id":"mara","track":"vla","spot":"look","alignNote":"a"},
  {"op":"note.add","track":"vla","pitch":"D3","start":0,"id":"echo"},
  {"op":"passage.add","id":"answer","track":"vla","noteIDs":["echo"],"spot":"look"}
]' | jq -e '.revision == 3 and .results[5].start == 22080 and (.results[5].passageIDs|length) == 1' >/dev/null
"$binary" read return.canto --bars 1 |
    jq -e '.score | [.spots[].id] == ["look"] and [.passages[].id] == ["answer"]' >/dev/null
"$binary" read return.canto --passage answer |
    jq -e '.score | [.tracks[].notes[].id] == ["echo"] and [.motifs[].id] == ["mara"]' >/dev/null
jq '.motifs[0].notes |= reverse' return.canto >unsorted-sketch.canto
"$binary" read unsorted-sketch.canto --motif mara --exact |
    jq -e '[.score.motifs[0].notes[].id] == ["e","g","a"]' >/dev/null
cp unsorted-sketch.canto phrasing.canto
expect_error 1 not_found edit phrasing.canto --revision 3 --json '[
    {"op":"motif.place","id":"mara","track":"vla","spot":"look","noteIDs":["a"],"overrides":[{"id":"g","pitch":61}]}]'
jq -e '.error.path == "operations[0].overrides[0].id"' err >/dev/null
expect_error 1 not_found edit phrasing.canto --revision 3 --json '[
    {"op":"motif.place","id":"mara","track":"vla","spot":"look","noteIDs":["e"],"alignNote":"a"}]'
expect_error 2 invalid edit phrasing.canto --revision 3 --json '[
    {"op":"motif.place","id":"mara","track":"vla","spot":"look","noteIDs":["e","e"]}]'
expect_error 2 invalid edit phrasing.canto --revision 3 --json '[
    {"op":"motif.place","id":"mara","track":"vla","spot":"look","count":2,"passageIDs":["one","one"]}]'
cmp unsorted-sketch.canto phrasing.canto
"$binary" edit phrasing.canto --revision 3 --json '[
    {"op":"motif.place","id":"mara","track":"vla","spot":"look","alignNote":"a","noteIDs":["e","a"],
     "retrograde":true,"stretch":0.5,"transpose":2,"count":2,"interval":1920,"passageIDs":["one","two"],
     "overrides":[{"id":"a","start":120,"duration":420,"velocity":74,"slurStart":true},
                  {"id":"e","marks":["tenuto"],"slurEnd":true}]},
    {"op":"notes.set","track":"vla","passage":"two","velocityDelta":5}
]' | jq -e '.results[0] | .start == 22440 and .passageIDs == ["one","two"] and (.ids | unique | length == 4)' >/dev/null
jq -e --slurpfile before unsorted-sketch.canto '.motifs == $before[0].motifs and .passages[:2] == $before[0].passages
    and .tracks[0].notes[:4] == $before[0].tracks[0].notes' phrasing.canto >/dev/null
"$binary" read phrasing.canto | jq -e '
    .score | (.tracks[0].notes | INDEX(.id)) as $notes |
    [.passages[2:][] | [.noteIDs[] | $notes[.]] | sort_by(.start)] as $copies |
    (.passages[2:] | length == 2
        and all(.[]; .spotID == "look" and .trackID == "vla" and .motifID == "mara" and (.noteIDs | length == 2)))
    and ($copies | map(map([.start,.pitch,.duration]))) == [[[22560,71,420],[23280,66,120]],[[24480,71,420],[25200,66,120]]]
    and $copies[0][0].velocity == 74 and $copies[1][0].velocity == 79
    and all($copies[]; .[0].slurStart and .[1].slurEnd and .[1].marks == ["tenuto"])
' >/dev/null
"$binary" render return.canto sketch.wav --motif mara --loop |
    jq -e '.motif == "mara" and .builtin and .start == 0 and .end == 1920 and .duration == 4 and .samplePeak > 0' >/dev/null
"$binary" read return.canto --track vla --note-ids '["echo"]' --project-id "$project" --revision 3 |
    jq -e '.start == 0 and .end == 1920 and .noteIDs == ["echo"] and [.score.tracks[].notes[].id] == ["echo"]' >/dev/null
expect_error 3 conflict read return.canto --project-id "$project" --revision 2 --spot look
expect_error 1 not_found read return.canto --motif mara --note-ids '["echo"]'
expect_error 1 not_found edit return.canto --revision 3 --json '[{"op":"passage.set","id":"answer","noteIDs":["missing"]}]'
cp return.canto delete-cli.canto
cp return.canto delete-mcp.canto
expect_error 2 invalid sketch-delete delete-cli.canto --id mara
expect_error 2 usage sketch-delete delete-cli.canto --revision 3 --id --dry-run
expect_error 3 conflict sketch-delete delete-cli.canto --id mara --revision 2
expect_error 3 conflict sketch-delete delete-cli.canto --id mara --project-id different --revision 3
expect_error 1 not_found sketch-delete delete-cli.canto --id missing --revision 3
"$binary" sketch-delete delete-cli.canto --id mara --revision 3 --project-id "$project" --dry-run |
    jq -e '.dryRun and .revision == 3 and .results[0].id == "mara"
        and (.preview | .motifChanges.sample[0].action == "removed" and .spotChanges.count == 1
            and .passageChanges.count == 1 and .trackChanges == 0)' >/dev/null
cmp return.canto delete-cli.canto
"$binary" sketch-delete delete-cli.canto --id mara --revision 3 --project-id "$project" --full |
    jq -e '.revision == 4 and .score.motifs == [] and .results == [{"op":"motif.remove","id":"mara"}]' >/dev/null
jq -e --slurpfile before return.canto '.tracks == $before[0].tracks and .brief == $before[0].brief
    and .spots == ($before[0].spots | map(del(.motifID)))
    and .passages == ($before[0].passages | map(del(.motifID)))' delete-cli.canto >/dev/null
"$binary" mcp --root "$work" --isolated-sounds >delete.jsonl <<RPC
{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25"}}
{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"canto_sketch_delete","arguments":{"file":"../delete-mcp.canto","id":"mara","revision":3}}}
{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"canto_sketch_delete","arguments":{"file":"delete-mcp.canto","id":"mara","revision":3,"projectId":"$project","dryRun":true,"full":true}}}
{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"canto_sketch_delete","arguments":{"file":"delete-mcp.canto","id":"mara","revision":3,"projectId":"$project"}}}
{"jsonrpc":"2.0","id":5,"method":"tools/call","params":{"name":"canto_sketch_delete","arguments":{"file":"delete-mcp.canto","id":"mara","revision":3}}}
RPC
jq -se 'map(.result.structuredContent) | .[1].error.code == "invalid"
    and (.[2] | .dryRun and .preview.motifs == [] and .revision == 3)
    and (.[3] | .ok and .revision == 4 and .results[0].id == "mara")
    and .[4].error.code == "conflict"' delete.jsonl >/dev/null
cmp delete-cli.canto delete-mcp.canto
"$binary" mcp --root "$work" --isolated-sounds >composition.jsonl <<RPC
{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25"}}
{"jsonrpc":"2.0","method":"notifications/initialized"}
{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"canto_schema","arguments":{"command":"motif.note.set"}}}
{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"canto_edit","arguments":{"file":"return.canto","projectId":"$project","revision":3,"operations":[{"op":"motif.note.set","motif":"mara","id":"a","pitch":"A3","staff":"bass"},{"op":"spot.set","id":"look","text":"Wait until A."}]}}}
{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"canto_read","arguments":{"file":"return.canto","spot":"look","compact":true}}}
{"jsonrpc":"2.0","id":5,"method":"tools/call","params":{"name":"canto_edit","arguments":{"file":"return.canto","projectId":"$project","revision":3,"operations":[{"op":"motif.remove","id":"mara"}]}}}
{"jsonrpc":"2.0","id":6,"method":"tools/call","params":{"name":"canto_read","arguments":{"file":"return.canto","projectId":"$project","revision":4,"field":"brief"}}}
{"jsonrpc":"2.0","id":7,"method":"tools/call","params":{"name":"canto_read","arguments":{"file":"return.canto","projectId":"$project","revision":4,"motif":"mara","noteIDs":["a"]}}}
{"jsonrpc":"2.0","id":8,"method":"tools/call","params":{"name":"canto_read","arguments":{"file":"return.canto","projectId":"$project","revision":4,"track":"vla","tick":22560}}}
RPC
jq -se '.[1].result.structuredContent.example.op == "motif.note.set" and .[2].result.structuredContent.revision == 4
    and (.[3].result.structuredContent.score | .brief == "Hold back the bass." and .spots[0].text == "Wait until A."
        and .motifs[0].durationTicks == 1920 and .motifs[0].notes[2].staff == "bass" and .motifs[0].notes[2].pitch == 57
        and .tracks[0].notes[2].pitch == 69 and .tracks[0].notes[2].start == 22560 and (.passages|length) == 2)
    and .[4].result.structuredContent.error.code == "conflict"
    and (.[5].result.structuredContent.score | .brief == "Hold back the bass." and .tracks == [])
    and (.[6].result.structuredContent | .noteIDs == ["a"] and .score.motifs[0].id == "mara")
    and (.[7].result.structuredContent | .tick == 22560 and .start == 21120 and .end == 23040)' composition.jsonl >/dev/null
"$binary" read return.canto --motif mara --note-ids '["a"]' --exact |
    jq -e '.score | .tracks == [] and [.motifs[].notes[].id] == ["a"]' >/dev/null
"$binary" read return.canto --motif mara --exact |
    jq -e '.score | .tracks == [] and .passages == [] and .spots == [] and [.motifs[].notes[].id] == ["e","g","a"]' >/dev/null
"$binary" read return.canto --spot look --exact |
    jq -e '.score | .tracks == [] and .motifs == [] and .passages == [] and [.spots[].id] == ["look"]' >/dev/null
"$binary" read return.canto --passage answer --exact |
    jq -e '.score | [.tracks[].id] == ["vla"] and [.tracks[].notes[].id] == ["echo"]
        and (.tracks[0].notes[0] | .pitchName == "D3" and .position == "1:1:0")' >/dev/null
"$binary" render return.canto placed.wav --revision 4 --motif mara --spot look --builtin |
    jq -e '.motif == "mara" and .spot == "look" and .start == 21600 and .end == 24960 and .samplePeak > 0' >/dev/null
"$binary" render return.canto cue.wav --spot swell --builtin |
    jq -e '.spot == "swell" and .start == 15360 and .end == 23040 and .samplePeak > 0' >/dev/null
expect_error 2 invalid render return.canto rejected.wav --spot swell --loop
expect_error 2 invalid render return.canto rejected.wav --spot swell --bars 10
"$binary" new reuse.canto --template return.canto >/dev/null
"$binary" read reuse.canto | jq -e '.score | .brief == "" and .motifs == [] and .spots == [] and .passages == []' >/dev/null
"$binary" edit return.canto --revision 4 --json '[
  {"op":"score.set","tempo":80},{"op":"note.remove","track":"vla","id":"echo"},
  {"op":"motif.note.remove","motif":"mara","id":"a"}
]' >/dev/null
"$binary" read return.canto --spot look | jq -e '.score | .spots[0].tick == 30080 and .spots[0].elapsedSeconds == 47
    and (.passages|length) == 1 and .motifs[0].bassNoteIDs == [] and .tracks[0].notes[2].start == 22560' >/dev/null
"$binary" edit return.canto --revision 5 --json '[{"op":"spot.remove","id":"look"},{"op":"motif.remove","id":"mara"}]' >/dev/null
"$binary" read return.canto | jq -e '.score | .passages == [] and (.tracks[0].notes|length) == 3' >/dev/null

"$binary" new agent.canto --blank --bars 2 --tempo 120 >/dev/null
"$binary" edit agent.canto --revision 1 --json '[
  {"op":"score.set","brief":"Leave room for the reply."},
  {"op":"track.add","id":"cl","program":"Clarinet","sound":"builtin"},
  {"op":"notes.add","track":"cl","notes":[
    {"id":"held","start":1680,"pitch":60,"duration":480,"velocity":120},
    {"id":"reply","start":2400,"pitch":62,"duration":240},
    {"id":"tail","start":3000,"pitch":65,"duration":240}]},
  {"op":"motif.capture","id":"answer","name":"Answer","track":"cl","noteIDs":["held","reply"]},
  {"op":"spot.add","id":"hit","tick":0,"motif":"answer"}
]' | jq -e '.revision == 2' >/dev/null
"$binary" overview agent.canto >overview.json
jq -e '.reference.file == "agent.canto" and .reference.projectId == .id and .reference.revision == .revision
    and .revision == 2 and .ppq == 480 and .brief == "Leave room for the reply."
    and (.tracks[0] | .id == "cl" and .noteCount == 3 and .controlCount == 0)
    and (.motifs[0] | .id == "answer" and .noteCount == 2)
    and (.spots[0] | .id == "hit" and .position == "1:1:0")
    and .passages[0].noteCount == 2 and all(.tracks[], .motifs[]; has("notes") | not)' overview.json >/dev/null
{
    print -r -- 'Reply · Clarinet · Bar 2'
    jq -c '.reference + {track:"cl",bars:"2-2",compact:true,noteIDs:["tail"]}' overview.json
} | "$binary" read --reference - --exact |
    jq -e '.score | [.tracks[].notes[].id] == ["tail"] and .motifs == []' >/dev/null
expect_error 2 invalid read agent.canto --track cl --exact
expect_error 2 invalid edit agent.canto --revision 2 --json '[{"op":"notes.add","track":"cl","notes":[{"start":0,"pitch":60,"bad":1}]}]'
jq -e '.error | .path == "operations[0].notes[0].bad" and .operationIndex == 0 and .schema == "notes.add"' err >/dev/null

project=$(jq -er .id overview.json)
passage=$(jq -er '.passages[0].id' overview.json)
cp agent.canto before-preview
expect_error 2 invalid edit agent.canto --revision 2 --json '[{"op":"notes.set","track":"cl","bars":"2","noteIDs":["reply"],"shift":10}]'
expect_error 1 not_found edit agent.canto --revision 2 --json '[{"op":"notes.remove","track":"cl","noteIDs":["reply","missing"]}]'
expect_error 2 invalid edit agent.canto --revision 2 --json '[{"op":"notes.duplicate","track":"cl","bars":"2","transpose":80}]'
expect_error 2 invalid edit agent.canto --revision 2 --json '[{"op":"notes.set","track":"cl","bars":"1-2","velocityDelta":10}]'
expect_error 2 invalid edit agent.canto --revision 2 --json '[{"op":"notes.set","track":"cl","bars":"2","velocity":90,"velocityDelta":-5}]'
expect_error 2 usage render agent.canto rejected.wav --json '[{"op":"notes.remove","track":"cl","bars":"1"}]'
[[ ! -e rejected.wav ]]
"$binary" edit agent.canto --revision 2 --dry-run --full --json '[
  {"op":"track.add","id":"fl","program":"Flute","sound":"builtin"},
  {"op":"loop.selection","track":"cl","noteIDs":["reply","held"]},
  {"op":"notes.duplicate","track":"cl","noteIDs":["held","reply"],"start":0,"target":"fl","transpose":12},
  {"op":"notes.duplicate","track":"cl","noteIDs":["reply"]}
]' | jq -e '.preview | .loopEnabled and .loopStart == 1680 and .loopEnd == 2640
    and (.tracks[1].notes | sort_by(.start) | map([.pitch,.start,.duration]) == [[72,0,480],[74,720,240]])
    and (.tracks[0].notes | any(.start == 2640 and .pitch == 62))
    and ([.tracks[].notes[].id] | unique | length == 6)' >/dev/null
"$binary" edit agent.canto --revision 2 --dry-run --full --json '[
  {"op":"track.duplicate","source":"cl","id":"cl2"},{"op":"motif.duplicate","source":"answer","id":"variation"}
]' | jq -e '.preview | [.tracks[].id] == ["cl","cl2"] and ([.tracks[].notes[].id] | unique | length == 6)
    and [.motifs[].id] == ["answer","variation"] and ([.motifs[].notes[].id] | unique | length == 4)
    and (.passages | length == 1)' >/dev/null
draft='[{"op":"notes.remove","track":"cl","bars":"1"}]'
"$binary" edit agent.canto --revision 2 --dry-run --json "$draft" >draft.json
"$binary" render agent.canto draft.wav --revision 2 --builtin --bars 1 --json "$draft" |
    jq -e --slurpfile edit draft.json '.preview == $edit[0].preview and .preview.noteChanges.removed == 1
        and .revision == 2 and .samplePeak == 0' >/dev/null
cmp agent.canto before-preview
jq -c . <<RPC | "$binary" mcp --root "$work" --isolated-sounds >agent.jsonl
{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25"}}
{"jsonrpc":"2.0","method":"notifications/initialized"}
{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"canto_overview","arguments":{"file":"agent.canto"}}}
{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"canto_edit","arguments":{"file":"agent.canto","projectId":"$project","revision":2,"operations":[
  {"op":"notes.set","track":"cl","bars":"2","shift":120,"transpose":2,"velocity":64,"duration":180},
  {"op":"notes.set","track":"cl","passage":"$passage","marks":["tenuto"],"velocityDelta":-8},
  {"op":"notes.remove","track":"cl","noteIDs":["tail"]}]}}}
{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"canto_read","arguments":{"file":"agent.canto","track":"cl","noteIDs":["reply"],"exact":true}}}
RPC
jq -se --slurpfile overview overview.json 'map(.result.structuredContent) |
    .[1].reference == $overview[0].reference and .[2].revision == 3
    and [.[3].score.tracks[].notes[].id] == ["reply"]' agent.jsonl >/dev/null
"$binary" read agent.canto | jq -e '.score.tracks[0].notes | length == 2
    and (.[0] | .id == "held" and .start == 1680 and .pitch == 60 and .duration == 480 and .velocity == 112 and .marks == ["tenuto"])
    and (.[1] | .id == "reply" and .start == 2520 and .pitch == 64 and .duration == 180 and .velocity == 56 and .marks == ["tenuto"])' >/dev/null
cp agent.canto before-conflicts
reference=$(jq -c .reference overview.json)
expect_error 3 conflict read --reference "$reference"
jq -e '.error | .expected == 2 and .actual == 3' err >/dev/null
expect_error 2 invalid read --reference "$reference" --revision 3
expect_error 3 conflict read --reference "$(jq -c --arg id "$previous" '.reference + {projectId:$id,revision:3}' overview.json)"
jq -e --arg id "$project" '.error.actualProjectId == $id' err >/dev/null
expect_error 3 conflict validate agent.canto --project-id "$project" --revision 2
expect_error 3 conflict analyze agent.canto --project-id "$project" --revision 2
expect_error 3 conflict render agent.canto stale.wav --project-id "$project" --revision 2
expect_error 3 conflict export agent.canto stale.mid --project-id "$project" --revision 2
[[ ! -e stale.wav && ! -e stale.mid ]]
cmp agent.canto before-conflicts

project=$("$binary" new proposal.canto --blank --bars 2 | jq -er .id)
cp proposal.canto before-proposal
"$binary" active | jq -e '.ok and .active == false and .ready == false and .status == "unavailable" and .reference == null' >/dev/null
"$binary" progress proposal.canto --revision 1 --project-id "$project" --message "Voicing timpani" |
    jq -e '.ok and .delivered == false' >/dev/null
expect_error 2 invalid progress proposal.canto --revision 1 --message "Done" --done
expect_error 2 usage progress proposal.canto --revision 1 --message --done
expect_error 3 conflict progress proposal.canto --revision 2 --message "Stale"
active=$(jq -cn --arg file "$work/proposal.canto" --arg id "$project" '{ready:true,reference:{file:$file,projectId:$id,revision:1}}')
"$binary" read --reference - <<<"$active" | jq -e --arg id "$project" '.score.id == $id and .revision == 1' >/dev/null
expect_error 2 invalid read --reference "$(jq -c '.ready=false' <<<"$active")"
expect_error 2 invalid read agent.canto --reference "$active"

xml='<SPITFIREAUDIO_AUNTIE><ARTICS><ARTIC><SETTING id="a_name" value="Hits"/><SETTING id="a_active" value="2"/>'
xml+='<SETTING id="t_enabled" value="1"/><SETTING id="t_type" value="0"/>'
xml+='<SETTING id="rr_neighbourMin" value="36"/><SETTING id="rr_neighbourMax" value="55"/></ARTIC></ARTICS></SPITFIREAUDIO_AUNTIE>'
printf -v header 'VC2!\\x%02x\\x%02x\\0\\0' $(( ${#xml} % 256 )) $(( ${#xml} / 256 ))
plutil -create binary1 timpani.plist
plutil -insert jucePluginState -data "$(printf '%b%s\0' "$header" "$xml" | base64)" timpani.plist
jq -n --arg state "$(base64 <timpani.plist)" '[
    {op:"track.add",id:"ti",program:47,instrument:{name:"Timpani",type:"aumu",manufacturer:"SpFi",subtype:"Sant",state:$state}},
    {op:"notes.add",track:"ti",notes:[range(30) | {id:"hit-\(.)",pitch:(if . == 29 then 55 else 60 end),start:(120*.),duration:60}]},
    {op:"cc.set",track:"ti",number:1,tick:360,value:71},
    {op:"cc.set",track:"ti",number:11,tick:0,value:12},
    {op:"cc.set",track:"ti",number:11,tick:500,value:23},
    {op:"cc.set",track:"ti",number:11,tick:1080,value:93},
    {op:"cc.curve",track:"ti",step:240,points:[{tick:120,value:10,step:120},{tick:360,value:40},{tick:"1:3:0",value:100}]}
]' >proposal.json
expect_error 2 usage analyze proposal.canto --input proposal.json
expect_error 3 conflict analyze proposal.canto --revision 2 --input proposal.json
"$binary" analyze proposal.canto --revision 1 --input proposal.json --track ti --playback >proposed.json
"$binary" edit proposal.canto --revision 1 --input proposal.json --dry-run >preflight.json
jq -e --slurpfile preview preflight.json '
    .ok and .delivered == false and .revision == 1 and .preview == $preview[0].preview
    and .resultCount == 7 and .tracks[0].notes == 30 and .editWarnings == []
    and (.warnings | map(select(.code == "range")) | . == $preview[0].warnings and length == 29
        and all(.[]; .source == "patch" and .track == "ti" and .playablePitches == [range(36;56)])
        and map(.note) == [range(29) | "hit-\(.)"])
    and (.results[-1] | .number == 11 and .step == 240 and .anchors == 3 and .points == 6 and .replacedPoints == 1)
' proposed.json >/dev/null
"$binary" mcp --root "$work" --isolated-sounds >proposal.jsonl <<RPC
{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25"}}
{"jsonrpc":"2.0","method":"notifications/initialized"}
{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"canto_active","arguments":{}}}
{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"canto_progress","arguments":{"file":"proposal.canto","revision":1,"done":true}}}
{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"canto_analyze","arguments":{"file":"proposal.canto","revision":1,"track":"ti","bars":"2","operations":$(jq -c . proposal.json)}}}
RPC
jq -se 'map(.result.structuredContent) | (.[1] | .active == false and .ready == false and .status == "unavailable")
    and .[2].delivered == false and (.[3] | .ok and .delivered == false and .revision == 1 and .tracks[0].notes == 14
        and [.editWarnings[] | select(.code == "range") | .note] == [range(16) | "hit-\(.)"]
        and [.warnings[] | select(.code == "range") | .note] == [range(16;29) | "hit-\(.)"])' proposal.jsonl >/dev/null
cmp proposal.canto before-proposal
"$binary" edit proposal.canto --revision 1 --input proposal.json |
    jq -e --slurpfile preview preflight.json '.revision == 2 and .warnings == $preview[0].warnings' >/dev/null
"$binary" read proposal.canto | jq -e '.score.tracks[0].controls |
    (map(select(.number == 11) | [.tick,.value]) | sort) == [[0,12],[120,10],[240,25],[360,40],[600,64],[840,88],[960,100],[1080,93]]
    and (map(select(.number == 1) | [.tick,.value]) == [[360,71]])' >/dev/null
cp proposal.canto before-curve
expect_error 2 invalid edit proposal.canto --revision 2 --json '[
    {"op":"cc.remove","track":"ti","number":11,"tick":0},
    {"op":"cc.curve","track":"ti","points":[{"tick":3839,"value":0},{"tick":3840,"value":5}]}]'
jq -e '.error.path == "operations[1].points[1].tick"' err >/dev/null
expect_error 2 invalid edit proposal.canto --revision 2 --json '[
    {"op":"cc.curve","track":"ti","points":[{"tick":0,"value":0},{"tick":120,"value":5,"step":120}]}]'
jq -e '.error.path == "operations[0].points[1].step"' err >/dev/null
cmp proposal.canto before-curve
/bin/zsh "$repo/scripts/sketch-intent-smoke.zsh" "$binary"
/bin/zsh "$repo/scripts/sound-smoke.zsh" "$binary"
python3 -B "$repo/scripts/instrument-workflows.py" "$binary"
python3 -B "$repo/scripts/percussion-workflows.py" "$binary"
/bin/zsh "$repo/scripts/score-review-smoke.zsh" "$binary"
/bin/zsh "$repo/scripts/structure-review-smoke.zsh" "$binary"
print 'canto smoke checks passed'
