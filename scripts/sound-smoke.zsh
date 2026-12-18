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
"$binary" schema sound.technique.set | jq -e '.example.trigger.number == 14' >/dev/null
"$binary" schema sound.map.reset | jq -e '.example.written == "staccato"' >/dev/null
"$binary" sounds --sound builtin-drums | jq -e '
    .sound | .scope == "builtin" and .percussionBank and (.drumHits | length == 47)
    and (.drumHits | any(.pitch == 38 and .name == "Acoustic Snare"))' >/dev/null
"$binary" new drums.canto --blank >/dev/null
"$binary" edit drums.canto --revision 1 --json '[
    {"op":"track.add","id":"kit","sound":"builtin-drums"},
    {"op":"track.add","id":"tom","program":117,"sound":"builtin"},
    {"op":"notes.add","track":"kit","notes":[{"pitch":38,"start":0},{"pitch":84,"start":480}]},
    {"op":"note.add","track":"tom","pitch":84,"start":0}]' >/dev/null
"$binary" analyze drums.canto --playback | jq -e '
    (.tracks[0].writtenInstrument == "Drum Kit") and .tracks[1].writtenInstrument == "Melodic Tom" and
    (.warnings | length == 1 and .[0].track == "kit" and .[0].code == "range"
        and (.[0].playablePitches == [range(35;82)]))' >/dev/null
"$binary" schema note.set |
    jq -e '(.inputSchema.properties.marks | .uniqueItems and (.items.enum | index("normal") == null))
        and .example.marks == ["staccato","accent"]' >/dev/null
"$binary" schema markings >markings.json
"$binary" schema sound.map | jq -e --slurpfile catalog markings.json '
    .inputSchema.properties.written.enum as $options |
    ($catalog[0].markings | map(.written) == $options and all(.title != "" and .group != "")) and
    (["trillMinorSecond","spiccato","mutedSpiccato","flutterTongue","bisbigliando","softMalletRoll"] - $options == [])' >/dev/null
"$binary" new marks.canto --blank >/dev/null
"$binary" edit marks.canto --revision 1 --json '[
    {"op":"track.add","id":"vn","program":"Violin","sound":"builtin"},
    {"op":"note.add","track":"vn","id":"a","pitch":64,"start":0,"articulation":"spiccato"},
    {"op":"notes.add","track":"vn","notes":[
        {"id":"b","pitch":65,"start":480,"marks":["trillMinorSecond"]},
        {"id":"c","pitch":67,"start":960,"marks":["sulPonticelloTremolo"]}]}
]' >/dev/null
"$binary" analyze marks.canto --playback | jq -e '
    (.warnings | any(.written == "trillMinorSecond" and .match == "fallback" and .playsAs == "Ordinary note")) and
    (.tracks[0] | (.sound.mappings | all(.written != "rods")) and
        .playback[0].duration < 192 and .playback[1].repeatTremolo == false and .playback[2].repeatTremolo)' >/dev/null
jq -c . <<'RPC' | "$binary" mcp --root "$work" >marks.jsonl
{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25"}}
{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"canto_schema","arguments":{"command":"markings"}}}
{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"canto_edit","arguments":{"file":"marks.canto","revision":2,"operations":[
{"op":"track.set","id":"vn","instrument":{"name":"Strings","type":"aumu","manufacturer":"test","subtype":"demo"}},
{"op":"sound.technique.set","track":"vn","id":"long","name":"Long","trigger":{"kind":"keyswitch","number":0}},
{"op":"sound.technique.set","track":"vn","id":"mute","name":"Short Spiccato CS","trigger":{"kind":"keyswitch","number":1}},
{"op":"sound.map","track":"vn","written":"normal","techniqueId":"long"},
{"op":"sound.map","track":"vn","written":"mutedSpiccato","techniqueId":"mute"},
{"op":"note.set","track":"vn","id":"a","marks":["conSordino","spiccato","accent"]}]}}}
{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"canto_analyze","arguments":{"file":"marks.canto","playback":true}}}
{"jsonrpc":"2.0","id":5,"method":"tools/call","params":{"name":"canto_read","arguments":{"file":"marks.canto","compact":true}}}
RPC
jq -se --slurpfile catalog markings.json 'map(.result.structuredContent) |
    .[1].markings == $catalog[0].markings and .[2].revision == 3 and
    (.[3].tracks[0] | (.sound.techniques | any(.suggestedMark == "mutedSpiccato" and .written == ["mutedSpiccato"])) and
        .playback[0].trigger.number == 1 and .playback[0].duration == 480 and .playback[1].trigger.number == 0) and
    .[4].score.tracks[0].notes[0].marks == ["conSordino","spiccato","accent"]' marks.jsonl >/dev/null
(
    xml='<SPITFIREAUDIO_AUNTIE><ARTICS>'
    for key in 0 1; do
        label=Long
        if (( key )); then label='Long Flutter'; fi
        xml+="<ARTIC><SETTING id=\"a_name\" value=\"$label\"/><SETTING id=\"a_active\" value=\"$((2 - 2 * key))\"/>"
        xml+="<SETTING id=\"t_keyswitch\" value=\"$key\"/>"
        xml+='<SETTING id="t_type" value="1"/><SETTING id="t_enabled" value="1"/><SETTING id="t_latch" value="0"/>'
        xml+='<SETTING id="t_midiChannel" value="1"/><SETTING id="t_velFrom" value="1"/><SETTING id="t_velTo" value="127"/></ARTIC>'
    done
    xml+='</ARTICS></SPITFIREAUDIO_AUNTIE>'
    printf -v header 'VC2!\\x%02x\\x%02x\\0\\0' $(( ${#xml} % 256 )) $(( ${#xml} / 256 ))
    plutil -create binary1 automatic.plist
    plutil -insert jucePluginState -data "$(printf '%b%s\0' "$header" "$xml" | base64)" automatic.plist
    "$binary" new automatic.canto --blank >/dev/null
    jq -n --arg state "$(base64 <automatic.plist)" '[
        {op:"track.add",id:"fl",program:73,instrument:{name:"Flute",type:"aumu",manufacturer:"SpFi",subtype:"Sant",state:$state}},
        {op:"note.add",track:"fl",pitch:"D5",start:0,articulation:"flutterTongue"}]' |
        "$binary" edit automatic.canto --revision 1 >/dev/null
    "$binary" analyze automatic.canto --playback >automatic.json
    jq -e '.tracks[0] | (.sound.mappings | any(.written == "flutterTongue" and .automatic))
        and .playback[0].trigger.number == 1 and .playback[0].repeatTremolo == false' automatic.json >/dev/null
    remove=$(jq -cer '.tracks[0].sound.techniques[] | select(.name == "Long Flutter") |
        {op:"sound.technique.remove",track:"fl",id}' automatic.json)
    clear='{"op":"sound.map","track":"fl","written":"flutterTongue","techniqueId":null}'
    cp automatic.canto before
    sound_error invalid edit automatic.canto --revision 2 --json "[$remove]"
    jq -e '.error | .written == ["flutterTongue"] and (.message | contains("Long Flutter"))' err >/dev/null
    cmp automatic.canto before
    jq --argjson remove "$remove" '[.tracks[0].sound.techniques[] | select(.name == "Long") |
        {op:"sound.map",track:"fl",written:"flutterTongue",techniqueId:.id},$remove]' automatic.json |
        "$binary" edit automatic.canto --revision 2 --dry-run >/dev/null
    "$binary" mcp --root "$work" >automatic.jsonl <<RPC
{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25"}}
{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"canto_edit","arguments":{"file":"automatic.canto","revision":2,"operations":[$remove]}}}
{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"canto_edit","arguments":{"file":"automatic.canto","revision":2,"operations":[$remove,$clear]}}}
RPC
    jq -se 'map(.result.structuredContent) | .[1].error.written == ["flutterTongue"] and .[2].revision == 3' automatic.jsonl >/dev/null
    "$binary" analyze automatic.canto --playback |
        jq -e '.tracks[0].playback[0] | .repeatTremolo and .trigger == null' >/dev/null
)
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
    {"op":"sound.map","track":"fl","written":"staccato","trigger":{"kind":"keyswitch","number":22,"leadTicks":24}},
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
(
    export CANTOVELLUM_SOUND_LIBRARY="$work/techniques.json"
    cp dawn.canto techniques.canto
    sound_error invalid edit techniques.canto --revision 3 --json '[
        {"op":"note.set","track":"fl","id":"a","playbackTechnique":"missing"}]'
    sound_error invalid edit techniques.canto --revision 3 --json '[
        {"op":"sound.map","track":"fl","written":"tenuto","techniqueId":"missing"}]'
    "$binary" edit techniques.canto --revision 3 --json '[
        {"op":"sound.technique.set","track":"fl","id":"flutter","name":"Flutter","trigger":{"kind":"keyswitch","number":23}},
        {"op":"note.set","track":"fl","id":"a","playbackTechnique":"flutter"},
        {"op":"notes.add","track":"fl","notes":[{"id":"d","pitch":64,"start":3840,"playbackTechnique":"flutter"}]},
        {"op":"note.add","track":"fl","id":"e","pitch":67,"start":4800,"playbackTechnique":"flutter"}
    ]' | jq -e '.results[0].techniqueId == "flutter" and ([..|objects|has("state")] | any | not)' >/dev/null
    "$binary" analyze techniques.canto --playback |
        jq -e '.tracks[0] | (.sound.techniques | any(.id == "flutter" and .playable and .written == []))
            and (.playback[0] | .marks == ["staccato","accent"] and .playbackTechnique == "flutter"
                and .playbackTechniqueName == "Flutter" and .trigger.number == 23) and .playback[1].trigger.number == 21
            and ([..|objects|has("state")] | any | not)' >/dev/null
    "$binary" read techniques.canto --compact |
        jq -e '([.score.tracks[0].notes[] | select(.playbackTechnique == "flutter" and .playbackTechniqueName == "Flutter") | .id] == ["a","d","e"])
            and ([..|objects|has("state")] | any | not)' >/dev/null
    sound_error invalid edit techniques.canto --revision 4 --json '[
        {"op":"sound.technique.set","track":"fl","id":"new","name":"New","trigger":{"kind":"keyswitch","number":200}}]'
    jq -e '.error.message | contains("0...127")' err >/dev/null
    sound_error invalid edit techniques.canto --revision 4 --json '[
        {"op":"sound.technique.set","track":"fl","id":"new","name":"New","trigger":{"kind":"keyswitch","number":23}}]'
    jq -e '.error | .ownerID == "flutter" and .ownerName == "Flutter" and .firstFreeKeyswitch == 0
        and (.message | contains("Flutter") and contains("23"))' err >/dev/null
    sound_error tie_continuation edit techniques.canto --revision 4 --json '[
        {"op":"note.set","track":"fl","id":"c","playbackTechnique":"flutter"}]'
    jq -e '.error | .note == "c" and .controllingNoteID == "b" and .bar == 3 and .beat == 1' err >/dev/null
    sound_error tie_continuation edit techniques.canto --revision 4 --dry-run --json '[
        {"op":"notes.add","track":"fl","notes":[{"id":"g","pitch":70,"start":6000,"tieToNext":true},
            {"id":"h","pitch":70,"start":6480,"playbackTechnique":"flutter"}]}]'
    jq -e '.error | .note == "h" and .controllingNoteID == "g"' err >/dev/null
    jq '(.tracks[0].notes[] | select(.id == "c")).playbackTechnique = "flutter"' techniques.canto >latent.canto
    "$binary" validate latent.canto |
        jq -e '.warnings | any(.code == "tie_continuation" and .controllingNoteID == "b")' >/dev/null
    "$binary" analyze latent.canto --bars 3 --playback |
        jq -e '(.warnings | any(.code == "tie_continuation" and .note == "c"))
            and .tracks[0].playback[0].noteID == "b"' >/dev/null
    "$binary" edit latent.canto --revision 4 --dry-run --json '[
        {"op":"note.set","track":"fl","id":"c","playbackTechnique":null}]' | jq -e '.warnings == []' >/dev/null
    "$binary" edit latent.canto --revision 4 --dry-run --json '[
        {"op":"sound.technique.remove","track":"fl","id":"flutter"},
        {"op":"note.set","track":"fl","id":"a","playbackTechnique":null},
        {"op":"note.set","track":"fl","id":"c","playbackTechnique":null},
        {"op":"note.set","track":"fl","id":"d","playbackTechnique":null},
        {"op":"note.set","track":"fl","id":"e","playbackTechnique":null}
    ]' | jq -e '.warnings == [] and .preview.noteChanges.updated == 4' >/dev/null
    "$binary" edit latent.canto --revision 4 --json '[
        {"op":"note.set","track":"fl","id":"c","playbackTechnique":"flutter"},
        {"op":"note.set","track":"fl","id":"b","tieToNext":false}]' | jq -e '.warnings == []' >/dev/null
    sound_error invalid edit techniques.canto --revision 4 --json '[
        {"op":"sound.map","track":"fl","written":"tenuto","techniqueId":"flutter","trigger":{"kind":"none"}}]'
    "$binary" mcp --root "$work" >techniques.jsonl <<'RPC'
{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25"}}
{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"canto_edit","arguments":{"file":"techniques.canto","revision":4,"operations":[{"op":"sound.map","track":"fl","written":"tenuto","techniqueId":"flutter"},{"op":"sound.technique.set","track":"fl","id":"flutter","name":"Flutter revised","trigger":{"kind":"keyswitch","number":24}},{"op":"note.set","track":"fl","id":"a","playbackTechnique":null}]}}}
{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"canto_analyze","arguments":{"file":"techniques.canto","playback":true}}}
RPC
    jq -se '.[1].result.structuredContent.revision == 5 and (.[2].result.structuredContent.tracks[0] |
        .playback[0].trigger.number == 22 and .playback[2].trigger.number == 24 and
        .playback[2].playbackTechniqueName == "Flutter revised" and
        (.sound.mappings | any(.written == "tenuto" and .configured.trigger.number == 24)))
        and ([..|objects|has("state")] | any | not)' techniques.jsonl >/dev/null
    id=$("$binary" sound-save techniques.canto --revision 5 --track fl --name "Custom flute" | jq -er '.sound.id')
    "$binary" sounds --sound "$id" |
        jq -e '(.sound.techniques | any(.id == "flutter" and .written == ["tenuto"] and .name == "Flutter revised"))
            and ([..|objects|has("state")] | any | not)' >/dev/null
    sound_error invalid edit techniques.canto --revision 5 --json '[
        {"op":"sound.technique.remove","track":"fl","id":"flutter"}]'
    jq -e '.error | .count == 2 and .noteIDs == ["d","e"] and .written == ["tenuto"]
        and .notes[0].bar == 3 and .notes[0].beat == 5 and .notes[1].bar == 4' err >/dev/null
    sound_error invalid edit techniques.canto --revision 5 --dry-run --json '[
        {"op":"sound.technique.reset","track":"fl"}]'
    jq -e '.error | .count == 2 and .noteIDs == ["d","e"]' err >/dev/null
    "$binary" mcp --root "$work" >checks.jsonl <<'RPC'
{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25"}}
{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"canto_edit","arguments":{"file":"techniques.canto","revision":5,"operations":[{"op":"note.set","track":"fl","id":"c","playbackTechnique":"flutter"}]}}}
{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"canto_edit","arguments":{"file":"techniques.canto","revision":5,"operations":[{"op":"sound.map","track":"fl","written":"tenuto","techniqueId":null},{"op":"sound.technique.remove","track":"fl","id":"flutter"}]}}}
{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"canto_edit","arguments":{"file":"techniques.canto","revision":5,"dryRun":true,"operations":[{"op":"sound.apply","track":"fl","sound":"builtin"}]}}}
{"jsonrpc":"2.0","id":5,"method":"tools/call","params":{"name":"canto_edit","arguments":{"file":"techniques.canto","revision":5,"operations":[{"op":"sound.technique.set","track":"fl","id":"new","name":"New","trigger":{"kind":"keyswitch","number":24}}]}}}
RPC
    jq -se 'map(.result.structuredContent) |
        (.[1].error | .code == "tie_continuation" and .controllingNoteID == "b")
        and (.[2].error | .noteIDs == ["d","e"] and .written == [])
        and (.[3].warnings | any(.code == "unavailable_technique" and .requestedTechniqueName == "Flutter revised"))
        and (.[4].error | .ownerID == "flutter" and .firstFreeKeyswitch == 0)' checks.jsonl >/dev/null
    cp techniques.canto other.canto
    "$binary" edit other.canto --revision 5 --json '[
        {"op":"sound.apply","track":"fl","sound":"builtin"}]' |
        jq -e '.warnings | any(.note == "d" and .code == "unavailable_technique" and .requestedTechniqueName == "Flutter revised")' >/dev/null
    "$binary" analyze other.canto --playback |
        jq -e '(.warnings | any(.code == "unavailable_technique" and .note == "d" and .requested == "flutter"))
            and (.tracks[0].playback[2] | .requestedTechnique == "flutter" and .playbackTechnique == null
                and .requestedTechniqueName == "Flutter revised" and .playbackTechniqueName == null)' >/dev/null
    "$binary" edit other.canto --revision 6 --json "[{\"op\":\"sound.apply\",\"track\":\"fl\",\"sound\":\"$id\"}]" |
        jq -e '.warnings == []' >/dev/null
    "$binary" analyze other.canto --playback | jq -e '.tracks[0].playback[2].playbackTechniqueName == "Flutter revised"' >/dev/null
    "$binary" edit techniques.canto --revision 5 --dry-run --json '[
        {"op":"sound.technique.set","track":"fl","id":"alt","name":"Air","trigger":{"kind":"keyswitch","number":25}},
        {"op":"sound.technique.remove","track":"fl","id":"flutter"},
        {"op":"sound.map","track":"fl","written":"tenuto","techniqueId":"alt"},
        {"op":"note.set","track":"fl","id":"d","playbackTechnique":"alt"},
        {"op":"note.set","track":"fl","id":"e","playbackTechnique":null}
    ]' | jq -e '.warnings == []' >/dev/null
    "$binary" edit techniques.canto --revision 5 --json '[
        {"op":"sound.map","track":"fl","written":"tenuto","techniqueId":null},
        {"op":"note.set","track":"fl","id":"d","playbackTechnique":null},
        {"op":"sound.technique.remove","track":"fl","id":"flutter"},
        {"op":"sound.technique.reset","track":"fl"},
        {"op":"note.set","track":"fl","id":"e","playbackTechnique":null}
    ]' >/dev/null
    "$binary" analyze techniques.canto --playback |
        jq -e '(.warnings | all(.code != "unavailable_technique"))
            and (.tracks[0].sound.hasCustomTechniques == false)
            and (.tracks[0].playback[2] | .requestedTechnique == null and .playbackTechnique == null
                and .playbackTechniqueName == null and .trigger.number == 21)' >/dev/null
)
cp dawn.canto switched.canto
"$binary" edit switched.canto --revision 3 --json '[
    {"op":"sound.map","track":"fl","written":"normal","trigger":{"kind":"controller","number":32,"value":1}},
    {"op":"sound.map","track":"fl","written":"staccato","trigger":{"kind":"controller","number":32,"value":2}}
]' >/dev/null
"$binary" analyze switched.canto --playback |
    jq -e '.tracks[0].playback | .[0].trigger.value == 2 and .[1].trigger.value == 1' >/dev/null
sound_error playback_conflict edit switched.canto --revision 4 --json '[
    {"op":"cc.set","track":"fl","tick":1560,"number":32,"value":20}]'
jq -e '.error | .kind == "controller_overlap" and .controller == 32 and .tick == 1560' err >/dev/null
jq '.tracks[0].controls = [{"tick":1560,"number":32,"value":20}]' switched.canto >overlap.canto
"$binary" analyze overlap.canto --playback |
    jq -e '.warnings | any(.code == "playback_conflict" and .kind == "controller_overlap"
        and .controller == 32 and .tick == 1560)' >/dev/null
sound_error invalid edit switched.canto --revision 4 --json '[
    {"op":"sound.map","track":"fl","written":"normal","trigger":{"kind":"keyswitch","number":21}}]'
jq -e '.error.operationIndices == [0] and .error.track == "fl"' err >/dev/null
sound_error playback_conflict edit switched.canto --revision 4 --json '[
    {"op":"sound.map","track":"fl","written":"accent","trigger":{"kind":"controller","number":32,"value":3}}
]'
"$binary" edit switched.canto --revision 4 --json '[
    {"op":"sound.map","track":"fl","written":"accent","trigger":{"kind":"controller","number":32,"value":3}},
    {"op":"note.set","track":"fl","id":"a","marks":["staccato"]}
]' >/dev/null
jq '.tracks[0].notes[0].additionalMarks = ["accent"]' switched.canto >legacy.canto
for order in first reversed; do
    if [[ "$order" == reversed ]]; then
        "$binary" edit legacy.canto --revision 5 --json '[
            {"op":"note.set","track":"fl","id":"a","marks":["accent","staccato"]}]' >/dev/null
    fi
    "$binary" analyze legacy.canto --playback |
        jq -e '(.warnings | any(.code == "playback_conflict" and .kind == "incompatible_techniques" and
            .tick == 1680 and .bar == 2 and .beat == 2 and .noteIDs == ["a"]))
            and (.tracks[0].playback[0] | .blocked and (has("trigger") | not))' >/dev/null
done
"$binary" new chord.canto --blank --bars 2 >/dev/null
"$binary" edit chord.canto --revision 1 --json '[
    {"op":"track.add","id":"hn","program":60,"instrument":{"name":"Sampler","type":"aumu","manufacturer":"appl","subtype":"samp"}},
    {"op":"sound.technique.set","track":"hn","id":"long","name":"Long","trigger":{"kind":"keyswitch","number":0}},
    {"op":"sound.technique.set","track":"hn","id":"short","name":"Short","trigger":{"kind":"keyswitch","number":1}},
    {"op":"sound.map","track":"hn","written":"normal","techniqueId":"long"},
    {"op":"notes.add","track":"hn","notes":[{"id":"intro","pitch":"G4","start":0},
        {"id":"root","pitch":"C4","start":2400,"playbackTechnique":"long"},
        {"id":"third","pitch":"E4","start":2400,"playbackTechnique":"long"}]}
]' >/dev/null
cp chord.canto before
change='[{"op":"note.set","track":"hn","id":"third","playbackTechnique":"short"}]'
sound_error playback_conflict edit chord.canto --revision 2 --dry-run --json "$change"
sound_error playback_conflict edit chord.canto --revision 2 --json "$change"
jq -e '.error | .noteIDs == ["root","third"] and .tick == 2400 and .bar == 2 and .beat == 2
    and (.message | contains("note.set"))' err >/dev/null
cmp before chord.canto
jq '.tracks[0].notes[2] += {playbackTechnique:"short",playbackTechniqueName:"Short"}' chord.canto >conflict.canto
sound_error playback_conflict validate conflict.canto
sound_error playback_conflict render conflict.canto blocked.wav --bars 2 --trust-plugins
jq -e '.error | .bar == 2 and .beat == 2 and .noteIDs == ["root","third"]' err >/dev/null
[[ ! -e blocked.wav ]]
"$binary" render conflict.canto clear.wav --bars 1 --trust-plugins | jq -e '.start == 0 and .end == 1920' >/dev/null
"$binary" analyze conflict.canto --bars 1 --playback | jq -e '.tracks[0].playbackBlocked == false' >/dev/null
"$binary" mcp --root "$work" >chord.jsonl <<'RPC'
{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25"}}
{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"canto_edit","arguments":{"file":"chord.canto","revision":2,"operations":[{"op":"note.set","track":"hn","id":"third","playbackTechnique":"short"}]}}}
{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"canto_validate","arguments":{"file":"conflict.canto"}}}
{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"canto_edit","arguments":{"file":"chord.canto","revision":2,"operations":[{"op":"note.set","track":"hn","id":"third","playbackTechnique":"short"},{"op":"note.set","track":"hn","id":"root","playbackTechnique":"short"}]}}}
RPC
jq -se 'map(.result.structuredContent) |
    (.[1:3] | all(.error.code == "playback_conflict" and .error.noteIDs == ["root","third"] and .error.beat == 2))
    and .[3].revision == 3' chord.jsonl >/dev/null
"$binary" edit conflict.canto --revision 2 --json '[
    {"op":"note.set","track":"hn","id":"root","playbackTechnique":"short"}]' >/dev/null
"$binary" validate conflict.canto | jq -e '.revision == 3' >/dev/null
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
cp dawn.canto reset.canto
"$binary" analyze reset.canto --track fl --playback |
    jq '[.tracks[0].sound.techniques[] | select(.name == "Staccatissimo")
        | {op:"sound.technique.set",track:"fl",id,name,trigger:(.trigger + {leadTicks:72})}]' |
    "$binary" edit reset.canto --revision 4 >/dev/null
"$binary" analyze reset.canto --track fl --playback | jq -e '.tracks[0].playback[0].trigger.leadTicks == 72' >/dev/null
"$binary" edit reset.canto --revision 5 --json '[
    {"op":"sound.technique.reset","track":"fl"}]' >/dev/null
"$binary" analyze reset.canto --track fl --playback | jq -e '.tracks[0].playback[0].trigger.leadTicks == 24' >/dev/null
"$binary" edit reset.canto --revision 6 --json '[
    {"op":"sound.map","track":"fl","written":"staccato","techniqueId":null},
    {"op":"sound.map","track":"fl","written":"normal","velocity":10}]' >/dev/null
"$binary" analyze reset.canto --track fl --playback |
    jq -e '.tracks[0].sound.mappings | any(.written == "staccato" and .configured.match == "fallback")' >/dev/null
"$binary" mcp --root "$work" >reset.jsonl <<'RPC'
{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25"}}
{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"canto_edit","arguments":{"file":"reset.canto","revision":7,"operations":[{"op":"sound.map.reset","track":"fl","written":"staccato"}]}}}
RPC
jq -se '.[1].result.structuredContent.results[0] | .mapping.match == "near" and .mapping.trigger.number == 22
    and .mapping.trigger.leadTicks == 24 and .sound.localMarks == ["normal"]' reset.jsonl >/dev/null
"$binary" edit reset.canto --revision 8 --json '[{"op":"sound.map.reset","track":"fl"}]' |
    jq -e '.results[0].sound.localMarks == null' >/dev/null
"$binary" analyze reset.canto --track fl --playback |
    jq '.tracks[0].sound.techniques | [
        (.[] | select(.name == "Staccatissimo") | {op:"sound.technique.set",track:"fl",id,name,
            trigger:(.trigger + {number:14,leadTicks:72})}),
        {op:"sound.technique.set",track:"fl",id:"ice",name:"Ice",trigger:{kind:"keyswitch",number:22}},
        {op:"sound.map",track:"fl",written:"staccato",techniqueId:(.[] | select(.name == "Long").id)}
    ]' | "$binary" edit reset.canto --revision 9 >/dev/null
sound_error invalid edit reset.canto --revision 10 --json '[
    {"op":"sound.map.reset","track":"fl","written":"staccato"}]'
jq -e '.error.message | contains("Ice") and contains("22") and contains("sound.technique.reset")' err >/dev/null
"$binary" mcp --root "$work" >collision.jsonl <<'RPC'
{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25"}}
{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"canto_edit","arguments":{"file":"reset.canto","revision":10,"dryRun":true,"operations":[{"op":"sound.map.reset","track":"fl"}]}}}
RPC
jq -se '.[1].result.structuredContent.error.message | contains("Ice") and contains("sound.technique.reset")' collision.jsonl >/dev/null
"$binary" edit reset.canto --revision 10 --dry-run --json '[
    {"op":"sound.technique.reset","track":"fl"},{"op":"sound.map.reset","track":"fl"}]' >/dev/null
"$binary" edit reset.canto --revision 10 --json '[
    {"op":"sound.map.reset","track":"fl","written":"staccato"},{"op":"sound.technique.reset","track":"fl"}]' >/dev/null
"$binary" analyze reset.canto --track fl --playback |
    jq -e '.tracks[0].playback[0].trigger | .number == 22 and .leadTicks == 24' >/dev/null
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
