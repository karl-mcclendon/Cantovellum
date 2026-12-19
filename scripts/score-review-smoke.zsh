#!/bin/zsh
set -euo pipefail
repo=${0:A:h:h}
binary=${1:-$repo/.build/debug/canto}
binary=${binary:A}
scratch=$(mktemp -d "${TMPDIR:-/tmp}/canto-review.XXXXXXXX")
trap 'rm -rf -- "$scratch"' EXIT
work="$scratch/scores"
mkdir "$work"
cd "$work"
export CANTOVELLUM_SOUND_LIBRARY="$work/library.json"
export CANTOVELLUM_SESSION="score-review-$$"

function reject_review {
    local expected=$1
    shift
    if "$binary" "$@" >out 2>err; then
        print -u2 "Unexpected success $*"
        exit 1
    fi
    jq -e --arg code "$expected" '.ok == false and .error.code == $code' err >/dev/null || { cat err >&2; exit 1; }
}

function review_client {
    local version=$1
    {
        print -r -- '{"jsonrpc":"2.0","id":0,"method":"initialize","params":{"protocolVersion":"'"$version"'"}}'
        print -r -- '{"jsonrpc":"2.0","method":"notifications/initialized"}'
        jq -c 'to_entries[] | {jsonrpc:"2.0",id:(.key+1),method:"tools/call",
            params:{name:("canto_"+.value[0]),arguments:.value[1]}}'
    } | "$binary" mcp --root "$work" --isolated-sounds
}

project=$("$binary" new study.canto --blank --bars 18 --tempo 120 | jq -er .id)
"$binary" edit study.canto --revision 1 --json '[
    {"op":"track.add","id":"keys","sound":"builtin","program":0,"volume":0.8,"reverb":0},
    {"op":"notes.add","track":"keys","notes":[
        {"id":"past","start":1440,"pitch":67,"duration":480,"velocity":80},
        {"id":"low","start":1680,"pitch":45,"duration":720,"velocity":80},
        {"id":"mid","start":1920,"pitch":60,"duration":480,"velocity":80},
        {"id":"top","start":1920,"pitch":65,"duration":480,"velocity":80}]},
    {"op":"motif.define","id":"theme","name":"Answer","notes":[{"id":"f","pitch":65,"start":0,"duration":480}]},
    {"op":"spot.add","id":"hit","tick":1920,"motif":"theme"},
    {"op":"passage.add","id":"entry","track":"keys","noteIDs":["top"],"motif":"theme","spot":"hit"}
]' >/dev/null
cp study.canto original
guard=(--project-id "$project" --revision 2)
ops='[{"op":"note.set","track":"keys","id":"top","pitch":66,"velocity":15},{"op":"track.set","id":"keys","volume":0.2}]'
print -r -- "$ops" >changes.json
"$binary" harmony study.canto --at 2:1:0 >point.json
jq -e '.frames[0] as $frame |
    ($frame | .tick == 1920 and .position == "2:1:0" and .seconds == 2 and .bass == "A2"
        and (.attacks | sort) == ["mid","top"] and .holds == ["low"] and .releases == ["past"] and (.candidates | index("F/A") != null))
    and (.notes.top | .track == "keys" and .pitch == 65 and .passageIDs == ["entry"] and .motifIDs == ["theme"] and .spotIDs == ["hit"])' point.json >/dev/null
"$binary" harmony study.canto --bars 2 --limit 1 | jq -e '.nextTick == 2400 and (.frames | length == 1)' >/dev/null
"$binary" harmony study.canto --start 2400 --end 3840 |
    jq -e '.frames[0] | .tick == 2400 and (.releases | sort) == ["low","mid","top"] and .holds == []' >/dev/null
"$binary" diagnose study.canto | jq -e '.total == 0' >/dev/null
"$binary" diagnose study.canto "$guard[@]" --input changes.json >diagnosis.json
jq -e '.revision == 2 and .delivered == false and .resultCount == 2 and .total == 1 and
    (.findings[0] | .kind == "quietAttack" and .noteIDs == ["top"] and .velocity == 15 and .medianVelocity == 80)' diagnosis.json >/dev/null
"$binary" harmony study.canto "$guard[@]" --tick 1920 --json "$ops" |
    jq -e '.revision == 2 and .delivered == false and .resultCount == 2 and .notes.top.pitch == 66' >/dev/null

"$binary" listen study.canto mix.wav --builtin >mix.json
jq -e '(has("delivered") | not) and .start == 0 and .end == 34560 and .output == "mix.wav" and .audio == null
    and (.stats | .sampleRate == 48000 and .channels == 2 and .frames == 1728000 and .samplePeak > 0)' mix.json >/dev/null
"$binary" listen study.canto --source mix.wav --spot hit >slice.json
jq -e '.source == "mix.wav" and .focusStart == 1920 and .focusEnd == 3840 and .context == 1
    and .start == 0 and .end == 5760 and .stats.channels == 1 and (.audio | length > 0 and length <= 1000000)
    and (.timeline | any(.tick == 1920 and .seconds == 2 and .offsetSeconds == 2))' slice.json >/dev/null
jq -r .audio slice.json | base64 -D >slice.wav
afinfo slice.wav | grep '1 ch' >/dev/null
"$binary" listen study.canto --source mix.wav >page.json
read -r resume end overlap <<< "$(jq -er '.next | [.start,.end,.context] | @tsv' page.json)"
"$binary" listen study.canto --source mix.wav --start "$resume" --end "$end" --context "$overlap" |
    jq -e --slurpfile first page.json '.focusStart == $first[0].focusEnd and .start < .focusStart
        and .end == 34560 and .next == null and .startSeconds == .start/960' >/dev/null
"$binary" listen study.canto --source mix.wav --seconds 4.25 --context 2 |
    jq -e '.point == 4080 and .pointOffsetSeconds == 4.25 and .start == 0 and .end == 9600
        and .focusStart == 3840 and .focusEnd == 5760' >/dev/null
"$binary" new long.canto --meter 32/1 --tempo 20 --bars 1 >/dev/null
"$binary" edit long.canto --revision 1 --json '[{"op":"spot.add","id":"range","tick":9600,"endTick":20000}]' >/dev/null
"$binary" listen long.canto --seconds 37.25 --builtin |
    jq -e '.point == 5960 and .start <= .point and .end > .point and .stats.duration <= 29.5
        and .pointOffsetSeconds > 0 and .pointOffsetSeconds < .stats.duration' >/dev/null
"$binary" listen long.canto --spot range --builtin |
    jq -e '.point == 9600 and .start <= .point and .end > .point and .next.start == .focusEnd' >/dev/null
"$binary" new fractional.canto --blank --tempo 97.5 --bars 3 --meter 7/8 >/dev/null
"$binary" edit fractional.canto --revision 1 --json '[
    {"op":"track.add","id":"held","sound":"builtin","program":40},
    {"op":"note.add","track":"held","pitch":67,"start":0,"duration":4200}]' >/dev/null
"$binary" render fractional.canto full24.wav --builtin >/dev/null
"$binary" listen fractional.canto source.wav --source full24.wav --bars 2 >fractional.json
"$binary" listen fractional.canto live.wav --builtin --bars 2 | jq -e --slurpfile saved fractional.json '
    .stats.frames == $saved[0].stats.frames and all(., $saved[0];
        .start == 1680 and .end == 3360 and .stats.samplePeak > 0
        and .stats.frames == ((.endSeconds * 48000 | round) - (.startSeconds * 48000 | round)))' >/dev/null
"$binary" compare study.canto "$guard[@]" --input changes.json --bars 2 --order ba --output pair.wav >pair.json
jq -e '.revision == 2 and .resultCount == 2 and .audio == null and .start == 1920 and .end == 3840
    and (.stats | .order == "ba" and .matched and .channels == 2 and .sampleRate == 48000 and .frames == 211200
        and .clippedSamples == 0 and .segments[0].side == "b" and .segments[1].side == "a"
        and .segments[0].gainDB == 0 and .segments[1].gainDB < 0
        and ((.segments[0].outputRMSDBFS - .segments[1].outputRMSDBFS) | fabs < 0.01)
        and [.segments[] | [.startFrame,.endFrame]] == [[0,96000],[115200,211200]])' pair.json >/dev/null
afinfo pair.wav | grep '2 ch,  48000 Hz' >/dev/null
"$binary" compare study.canto "$guard[@]" --bars 2 --json '[{"op":"notes.remove","track":"keys","bars":"1-2"}]' |
    jq -e '.stats | .matched == false and .segments[0].sourcePeak > 0 and .segments[1].sourcePeak == 0
        and all(.segments[]; .gainDB == 0)' >/dev/null
late='[{"op":"cc.set","track":"keys","number":11,"tick":"16:1:0","value":65}]'
"$binary" compare study.canto "$guard[@]" --json "$late" |
    jq -e '.autoFocused and .focusStart == 28800 and .focusEnd == 30720 and .context == 1
        and .start == 26880 and .end == 32640' >/dev/null
"$binary" compare study.canto "$guard[@]" --json "$late" --bars 2 |
    jq -e '(.autoFocused | not) and .start == 1920 and .end == 3840' >/dev/null

for tool in harmony diagnose listen compare; do
    reject_review usage "$tool" study.canto --json "$ops" --bars 2
    reject_review conflict "$tool" study.canto --revision 1 --json "$ops" --bars 2
    reject_review conflict "$tool" study.canto --revision 2 --project-id other --json "$ops" --bars 2
done
reject_review invalid harmony study.canto --at 0 --bars 1
reject_review invalid listen study.canto bad.wav --at 0 --bars 1
reject_review invalid listen study.canto bad.wav --seconds 36
reject_review invalid compare study.canto bad.wav "$guard[@]" --json "$ops" --tick 34560
reject_review invalid compare study.canto bad.wav "$guard[@]" --json "$ops" --seconds 0 --spot hit
reject_review invalid compare study.canto bad.wav "$guard[@]" --json '[]'
reject_review invalid listen study.canto bad.wav --source mix.wav --builtin
reject_review invalid listen study.canto bad.wav --source slice.wav --bars 8
printf RIFF >tiny.wav
reject_review invalid listen study.canto bad.wav --source tiny.wav --bars 1
reject_review invalid compare study.canto bad.wav --revision 2 --json '[{"op":"score.set","tempo":108}]'
cp pair.wav before
reject_review conflict listen study.canto pair.wav --bars 1
cmp pair.wav before
cp study.canto plugin.canto
"$binary" edit plugin.canto --revision 2 --json '[
    {"op":"track.set","id":"keys","instrument":{"name":"Fixture","type":"aumu","subtype":"test","manufacturer":"demo"}}]' >/dev/null
reject_review trust_required listen plugin.canto bad.wav --bars 1
reject_review trust_required compare plugin.canto bad.wav --bars 1 --revision 3 --json "$ops"
ln -s mix.wav linked.wav
jq -cn --arg id "$project" --argjson ops "$ops" '
    {file:"study.canto",projectId:$id,revision:2} as $ref |
    ($ref + {operations:$ops}) as $draft | [
    ["harmony",$ref+{seconds:2}],
    ["diagnose",$draft],
    ["listen",$ref+{source:"mix.wav",spot:"hit"}],
    ["compare",$draft+{bars:"2",unmatched:true,stereo:true}],
    ["listen",$ref+{output:"../bad.wav"}],
    ["listen",$ref+{source:"linked.wav"}],
    ["compare",$draft+{output:"linked.wav"}],
    ["listen",{file:"plugin.canto",bars:"2"}],
    ["compare",$draft+{revision:1}],
    ["listen",{file:"plugin.canto",trustPlugins:true}]
]' | review_client 2025-11-25 >responses.jsonl
jq -se --slurpfile point point.json --slurpfile diagnosis diagnosis.json --slurpfile slice slice.json '
    map(.result) | .[1].structuredContent.frames == $point[0].frames and .[1].structuredContent.notes == $point[0].notes
    and .[2].structuredContent == $diagnosis[0] and .[4].structuredContent.delivered == false
    and .[3].structuredContent == ($slice[0] | del(.audio)) and .[3].content[1].data == $slice[0].audio
    and all(.[3:5][]; .isError == false and (.structuredContent | has("audio") | not)
        and (.content[0].text | fromjson) == .structuredContent
        and (.content[1] | .type == "audio" and .mimeType == "audio/wav" and (.data | length > 0 and length <= 1000000)))
    and (.[4].structuredContent.stats | .order == "ab" and .matched == false and .channels == 2 and all(.segments[]; .gainDB == 0))
    and all(.[5:][]; .isError and (.content | length == 1))
    and [.[5:][].structuredContent.error.code] == ["invalid","invalid","invalid","trust_required","conflict","invalid"]
' responses.jsonl >/dev/null
print -r -- '[["listen",{"file":"study.canto","bars":"2"}]]' |
    review_client 2025-03-26 | jq -se '.[1].result | .isError == false and .structuredContent == null
        and (.content[0].text | fromjson | .audio == null) and .content[1].type == "audio"' >/dev/null
print -r -- '[["listen",{"file":"study.canto","bars":"2"}],["listen",{"file":"study.canto","bars":"2","output":"legacy.wav"}]]' |
    review_client 2024-11-05 | jq -se '.[1].result.isError and (.[2].result.isError == false)' >/dev/null
[[ -s legacy.wav && ! -e bad.wav && ! -e ../bad.wav && -L linked.wav ]]
cmp study.canto original
/bin/zsh "$repo/scripts/review-music-smoke.zsh" "$binary"
print 'score review smoke checks passed'
