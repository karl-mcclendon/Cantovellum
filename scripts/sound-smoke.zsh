#!/bin/zsh
set -euo pipefail
binary=${1:-${0:A:h:h}/.build/debug/canto}
binary=${binary:A}
work=$(mktemp -d "${TMPDIR:-/tmp}/canto-sounds.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
cd "$work"
export CANTOVELLUM_SOUND_LIBRARY="$work/library.json"

function sound_error {
    local code=$1
    shift
    if "$binary" "$@" >out 2>err; then
        print -u2 "Unexpected success $*"
        exit 1
    fi
    jq -e --arg code "$code" '.error.code == $code' err >/dev/null
}

"$binary" schema sound.map | jq -e '.example.written == "staccato"' >/dev/null
"$binary" schema note.set |
    jq -e '(.inputSchema.properties.marks | .uniqueItems and (.items.enum | index("normal") == null))
        and .example.marks == ["staccato","accent"]' >/dev/null
"$binary" new dawn.canto --blank --meter 6/8 --key 2 >/dev/null
"$binary" edit dawn.canto --revision 1 --json '[
    {"op":"track.add","id":"fl","name":"Bob","program":"Flute","volume":0.6,"instrument":
        {"name":"Test Flute","type":"aumu","manufacturer":"test","subtype":"demo","state":"QUJD"}},
    {"op":"sound.template","track":"fl","template":"bbcsoCoreFlute"},
    {"op":"notes.add","track":"fl","notes":[
        {"id":"a","pitch":"F4","start":"2:2:0","duration":720,"marks":["staccato","accent"]},
        {"id":"b","pitch":"F#4","start":"2:6:0","duration":240,"tieToNext":true},
        {"id":"c","pitch":"F#4","start":"3:1:0","duration":240}]}
]' | jq -e '.results[0].name == "Bob" and .revision == 2' >/dev/null
sound_error invalid edit dawn.canto --revision 2 --json '[
    {"op":"note.set","track":"fl","id":"a","marks":["normal"]}]'
sound_error invalid edit dawn.canto --revision 2 --json '[
    {"op":"note.set","track":"fl","id":"a","marks":["accent","accent"]}]'
"$binary" edit dawn.canto --revision 2 --dry-run --full --json '[
    {"op":"note.set","track":"fl","id":"a","marks":[]}]' |
    jq -e '.preview.tracks[0].notes[0] | .marks == [] and .articulation == "normal"' >/dev/null
"$binary" analyze dawn.canto --playback |
    jq -e '(.warnings | any(.code == "unverified_trigger" and .requested == "Staccatissimo")) and
        (.tracks[0].sound.mappings | any(.written == "staccato" and .substituted
          and .configured.technique == "Staccatissimo" and .effective.technique == "Shorten note")) and
        (.tracks[0].playback | length == 2)' >/dev/null
sound_error invalid edit dawn.canto --revision 2 --json '[
    {"op":"sound.map","track":"fl","written":"staccato","trigger":{"kind":"keyswitch","number":22}}]'
"$binary" edit dawn.canto --revision 2 --json '[
    {"op":"sound.map","track":"fl","written":"normal","trigger":{"kind":"keyswitch","number":21}},
    {"op":"sound.map","track":"fl","written":"staccato","trigger":{"kind":"keyswitch","number":22}},
    {"op":"note.set","track":"fl","id":"a","pitch":"Db5"}
]' >/dev/null
"$binary" analyze dawn.canto --playback |
    jq -e '.tracks[0].playback | .[0].trigger.number == 22 and .[0].duration == 720
        and .[0].start == 1680 and .[1].trigger.number == 21' >/dev/null
"$binary" read dawn.canto --compact |
    jq -e '.score.tracks[0] | .notes[0].spelling == "Db5" and .notes[0].additionalMarks == ["accent"]
        and .notes[0].marks == ["staccato","accent"] and .notes[1].marks == []
        and .instrument.hasState and .sound.mappings[0].trigger.number == 21
        and ([..|objects|has("state")] | any | not)' >/dev/null
"$binary" edit dawn.canto --revision 3 --dry-run --full --json '[
    {"op":"note.set","track":"fl","id":"a","marks":["tenuto","accent"]}]' |
    jq -e '.score == null and .preview.tracks[0].notes[0].marks == ["tenuto","accent"]' >/dev/null
cp dawn.canto switched.canto
"$binary" edit switched.canto --revision 3 --json '[
    {"op":"sound.map","track":"fl","written":"normal","trigger":{"kind":"controller","number":32,"value":1}},
    {"op":"sound.map","track":"fl","written":"staccato","trigger":{"kind":"controller","number":32,"value":2}}
]' >/dev/null
"$binary" analyze switched.canto --playback |
    jq -e '.tracks[0].playback | .[0].trigger.value == 2 and .[1].trigger.value == 1' >/dev/null
cp switched.canto overlap.canto
"$binary" edit overlap.canto --revision 4 --json '[
    {"op":"cc.set","track":"fl","tick":1560,"number":32,"value":20}]' >/dev/null
"$binary" analyze overlap.canto --playback |
    jq -e '.warnings | any(.code == "playback_conflict" and .kind == "controller_overlap"
        and .controller == 32 and .tick == 1560)' >/dev/null
sound_error invalid edit switched.canto --revision 4 --json '[
    {"op":"sound.map","track":"fl","written":"normal","trigger":{"kind":"keyswitch","number":21}}]'
jq -e '.error.operationIndices == [0] and .error.track == "fl"' err >/dev/null
"$binary" edit switched.canto --revision 4 --json '[
    {"op":"sound.map","track":"fl","written":"accent","trigger":{"kind":"controller","number":32,"value":3}}
]' >/dev/null
for order in first reversed; do
    if [[ "$order" == reversed ]]; then
        "$binary" edit switched.canto --revision 5 --json '[
            {"op":"note.set","track":"fl","id":"a","marks":["accent","staccato"]}]' >/dev/null
    fi
    "$binary" analyze switched.canto --playback |
        jq -e '(.warnings | any(.code == "playback_conflict" and .kind == "incompatible_techniques" and
            .tick == 1680 and .noteIDs == ["a"])) and (.tracks[0].playback[0] | .blocked and (has("trigger") | not))' >/dev/null
done
"$binary" new setup.canto --blank >/dev/null
"$binary" edit setup.canto --revision 1 --json '[
    {"op":"track.add","program":"Flute","id":"fl","sound":"Built-in Flute"},
    {"op":"sound.map","track":"fl","written":"staccato","gate":0.2},
    {"op":"sound.template","track":"fl","template":"bbcsoCoreFlute"},
    {"op":"track.set","id":"fl","instrument":{"name":"Test","type":"aumu","manufacturer":"test","subtype":"demo"}}
]' | jq -e '.results[0].sound.scope == "builtin" and .results[1].sound.scope == "local"' >/dev/null
"$binary" analyze setup.canto --playback |
    jq -e '.tracks[0].sound.mappings | any(.written == "staccato" and .configured.match == "near"
        and .configured.trigger.kind == "unverified")' >/dev/null
sound_error trust_required render dawn.canto rejected.wav
"$binary" render dawn.canto sample.wav --builtin --bars 2 | jq -e '.builtin and .samplePeak > 0' >/dev/null
"$binary" sound-save dawn.canto --revision 3 --track fl --name "Test Solo" --patch "Core · Solo Flute" --default >saved.json
id=$(jq -er 'select(.sound.default and .revision == 3) | .sound.id' saved.json)
jq '[.apply,{"op":"track.add","id":"second","program":"Flute"}]' saved.json |
    "$binary" edit dawn.canto --revision 3 | jq -e '.results[1].sound.revision == 1' >/dev/null
"$binary" sounds --sound "Test Solo" |
    jq -e '.sound.default and .sound.instrument.hasState and (.sound.instrument | has("state") | not)' >/dev/null
sound_error invalid sounds --program Oboe --sound "Test Solo"
jq -e '.error.message | contains("Flute") and contains("Oboe")' err >/dev/null
sound_error invalid sound-save dawn.canto --track fl --revision 4 --name "Built-in Flute"
cp dawn.canto local.canto
"$binary" edit local.canto --revision 4 --json '[
    {"op":"sound.map","track":"fl","written":"staccato","velocity":4}]' >/dev/null
"$binary" analyze local.canto --track fl --playback |
    jq -e '.tracks[0].sound | .libraryStatus == "modified" and .localMarks == ["staccato"]
        and .changedMappings == ["staccato"]' >/dev/null
"$binary" edit local.canto --revision 5 --json '[
    {"op":"sound.map","track":"fl","written":"staccato","velocity":0},
    {"op":"track.set","id":"fl","patch":"Alternate flute"}]' >/dev/null
"$binary" analyze local.canto --track fl --playback |
    jq -e '.tracks[0].sound | .libraryStatus == "modified" and .localPatch
        and .localMarks == null and .changedMappings == []' >/dev/null
"$binary" edit local.canto --revision 6 --json '[
    {"op":"track.set","id":"fl","patch":"Core · Solo Flute"}]' >/dev/null
"$binary" analyze local.canto --track fl --playback |
    jq -e '.tracks[0].sound | .libraryStatus == "current" and .localPatch == null
        and .localMarks == null and .changedMappings == []' >/dev/null
sound_error invalid edit local.canto --revision 7 --json '[
    {"op":"track.set","id":"fl","clearPatch":true,"patch":"Conflicting label"}]'
"$binary" edit local.canto --revision 7 --full --json '[
    {"op":"track.set","id":"fl","clearPatch":true}]' |
    jq -e --slurpfile old dawn.canto '.score.tracks[0] | .sound.patch == "" and .instrument.state == "QUJD"
        and .sound.mappings == $old[0].tracks[0].sound.mappings' >/dev/null
"$binary" sound-save dawn.canto --track fl --revision 4 --update "$id" --sound-revision 1 --name "Revised" |
    jq -e '.sound.revision == 2' >/dev/null
sound_error conflict sound-remove --sound "$id" --sound-revision 1
sound_error conflict sound-save dawn.canto --track fl --revision 4 --update "$id" --sound-revision 1
"$binary" analyze dawn.canto --track fl --playback |
    jq -e '.tracks[0].sound | .libraryStatus == "differentVersion" and .libraryRevision == 2 and .revision == 1' >/dev/null
sound_error conflict edit dawn.canto --revision 4 --json '[{"op":"sound.apply","track":"fl","sound":"Revised","soundRevision":1}]'
"$binary" sound-default --program Flute --sound builtin | jq -e '.default.revision == 0' >/dev/null
"$binary" edit dawn.canto --revision 4 --json '[
    {"op":"track.set","id":"fl","bypass":true},
    {"op":"sound.apply","track":"second","sound":"Revised"},
    {"op":"track.add","id":"third","program":"Flute"}
]' | jq -e '[.results[].sound.revision] == [1,2,0]' >/dev/null
"$binary" sound-remove --sound "$id" --sound-revision 2 |
    jq -e '.removed.scope == "library" and .default.scope == "builtin"' >/dev/null
"$binary" analyze dawn.canto --track fl --playback |
    jq -e '(.tracks[0].sound | .libraryStatus == "missing" and .revision == 1)
        and (.warnings | any(.code == "missing_instrument" and .bypass and (.message | contains("bypass to true") | not)))' >/dev/null
"$binary" read dawn.canto --track fl | jq -e '.score.tracks[0] | .sound.revision == 1
    and .name == "Bob" and ((.volume - 0.6) | fabs) < 0.000001 and .instrument.bypass and .instrument.state == "QUJD"' >/dev/null
"$binary" mcp --isolated-sounds --root "$work" >rpc.jsonl <<'RPC'
{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25"}}
{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"canto_sound_save","arguments":{"file":"dawn.canto","revision":5,"track":"second","name":"Scoped","default":true}}}
{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"canto_sounds","arguments":{"program":"Flute"}}}
{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"canto_edit","arguments":{"file":"dawn.canto","revision":5,"operations":[{"op":"sound.apply","track":"third","sound":"Scoped"},{"op":"track.remove","id":"fl"}]}}}
RPC
jq -se '(.[0].result.instructions | contains("isolated")) and .[1].result.structuredContent.sound.default
    and (.[2].result.structuredContent.sounds | length == 2)
    and .[3].result.structuredContent.results[1].removedNotes == 3' rpc.jsonl >/dev/null
scoped=$(jq -ser '.[1].result.structuredContent.sound.id' rpc.jsonl)
"$binary" sounds | jq -e '.sounds == []' >/dev/null
cp .cantovellum-sounds.json isolated-original.json
fromCLI=$("$binary" sound-save dawn.canto --revision 6 --track second --name "Shared Solo" --default | jq -er '.sound.id')
"$binary" mcp --root "$work" >common.jsonl <<'RPC'
{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25"}}
{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"canto_sounds","arguments":{"program":"Flute"}}}
{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"canto_new","arguments":{"file":"part.canto","blank":true}}}
{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"canto_edit","arguments":{"file":"part.canto","revision":1,"operations":[{"op":"track.add","id":"fl","program":"Flute"}]}}}
{"jsonrpc":"2.0","id":5,"method":"tools/call","params":{"name":"canto_read","arguments":{"file":"part.canto","compact":true}}}
{"jsonrpc":"2.0","id":6,"method":"tools/call","params":{"name":"canto_sound_save","arguments":{"file":"part.canto","track":"fl","revision":2,"name":"Agent Solo","default":true}}}
{"jsonrpc":"2.0","id":7,"method":"tools/call","params":{"name":"canto_sound_save","arguments":{"file":"../part.canto","track":"fl","revision":2,"name":"Out of bounds"}}}
{"jsonrpc":"2.0","id":8,"method":"tools/call","params":{"name":"canto_render","arguments":{"file":"part.canto","output":"untrusted.wav"}}}
RPC
jq -se --arg id "$fromCLI" '(.[0].result.instructions | contains("shared with the Mac app"))
    and (.[1].result.structuredContent.sounds | length == 2 and any(.default and .id == $id))
    and .[3].result.structuredContent.results[0].sound.id == $id
    and (.[4].result.structuredContent.score.tracks[0] | .instrument.hasState
        and (.sound.mappings | any(.written == "staccato" and .trigger.number == 22)))
    and .[5].result.structuredContent.sound.default and .[6].result.structuredContent.error.code == "invalid"
    and .[7].result.structuredContent.error.code == "trust_required"
    and ([..|objects|has("state")] | any | not)' common.jsonl >/dev/null
fromMCP=$(jq -ser '.[5].result.structuredContent.sound.id' common.jsonl)
"$binary" sounds --program Flute --sound default |
    jq -e --arg id "$fromMCP" '.sound.id == $id and .sound.name == "Agent Solo"' >/dev/null
"$binary" new next.canto --blank >/dev/null
"$binary" edit next.canto --revision 1 --full --json '[{"op":"track.add","program":"Flute"}]' |
    jq -e --arg id "$fromMCP" '.score.tracks[0] | .sound.id == $id and .instrument.state == "QUJD"
        and (.sound.mappings | any(.written == "staccato" and .trigger.number == 22))' >/dev/null
cmp .cantovellum-sounds.json isolated-original.json
cp "$CANTOVELLUM_SOUND_LIBRARY" shared-original.json
"$binary" mcp --root "$work" --isolated-sounds >scoped.jsonl <<RPC
{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25"}}
{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"canto_sound_default","arguments":{"sound":"$scoped"}}}
{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"canto_sound_remove","arguments":{"sound":"$scoped","soundRevision":2}}}
{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"canto_sound_remove","arguments":{"sound":"$scoped","soundRevision":1}}}
RPC
jq -se 'map(.result.structuredContent) | .[1].default.scope == "library"
    and .[2].error.code == "conflict" and (.[2].error.message | contains("same library"))
    and .[3].removed.scope == "library" and .[3].default.scope == "builtin"' scoped.jsonl >/dev/null
cmp "$CANTOVELLUM_SOUND_LIBRARY" shared-original.json
"$binary" mcp --shared-sounds --root "$work" >shared.jsonl <<'RPC'
{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25"}}
{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"canto_sounds","arguments":{}}}
{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"canto_sound_save","arguments":{"file":"../dawn.canto","revision":6,"track":"third","name":"Out of bounds"}}}
RPC
jq -se --arg id "$fromMCP" '(.[1].result.structuredContent.sounds | length == 2 and any(.id == $id and .default))
    and .[2].result.isError' shared.jsonl >/dev/null
mkdir restricted
ln -s "$work/.cantovellum-sounds.json" restricted/.cantovellum-sounds.json
"$binary" mcp --root restricted --isolated-sounds >restricted.jsonl <<'RPC'
{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25"}}
{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"canto_sounds","arguments":{}}}
RPC
jq -se '.[1].result.isError and .[1].result.structuredContent.error.code == "invalid"' restricted.jsonl >/dev/null
print 'sound library smoke checks passed'
