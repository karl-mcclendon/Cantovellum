#!/bin/zsh
set -euo pipefail
repo=${0:A:h:h}
binary=${1:-$repo/.build/debug/canto}
binary=${binary:A}
scratch=$(mktemp -d "${TMPDIR:-/tmp}/canto-form.XXXXXXXX")
trap 'rm -rf -- "$scratch"' EXIT
mkdir "$scratch/root"
cd "$scratch/root"
export CANTOVELLUM_SOUND_LIBRARY="$scratch/library.json"
export CANTOVELLUM_SESSION="form-smoke-$$"

function reject_structure {
    local expected=$1
    shift
    if "$binary" "$@" >out 2>err; then
        print -u2 "Unexpected success $*"
        exit 1
    fi
    jq -e --arg code "$expected" '.ok == false and .error.code == $code' err >/dev/null || { cat err >&2; exit 1; }
}

"$binary" skill >skill.json
jq -e '.ok and (.skill | type == "string" and length > 0 and length <= 360 and contains("structure")
    and contains("A/B") and contains("blind") and contains("brief") and contains("sketch directions"))' skill.json >/dev/null
project=$("$binary" new study.canto --blank --tempo 120 --bars 8 | jq -er .id)
"$binary" edit study.canto --revision 1 --json '[
    {"op":"track.add","id":"keys","sound":"builtin","program":0,"reverb":0},
    {"op":"note.add","track":"keys","id":"opening","start":0,"pitch":48,"duration":240},
    {"op":"marker.set","tick":"5:1:0","name":"Entry"},
    {"op":"motif.define","id":"theme","name":"Reply","notes":[
        {"id":"rise","start":0,"pitch":62,"duration":360},{"id":"land","start":480,"pitch":65,"duration":720}]},
    {"op":"spot.add","id":"hit","tick":"5:1:0","motif":"theme","text":"Private note."},
    {"op":"motif.place","id":"theme","track":"keys","spot":"hit","passageIDs":["reply"]}
]' >/dev/null
cp study.canto saved
guard=(--project-id "$project" --revision 2)
plan='1-2,5-6,5-6,1-2,7-8'
sections='[{"bars":"1-2","name":"A"},{"bars":"3-6","name":"B"},{"bars":"7-10","name":"C"}]'
"$binary" structure study.canto "$guard[@]" >form.json
jq -e '.mode == "inferred" and .sections[0].firstBar == 1 and .sections[-1].lastBar == 8
    and (.linkedThemes | length > 0) and (tostring | contains("Private note.") | not)' form.json >/dev/null
"$binary" structure study.canto "$guard[@]" --arrangement 1-2,3-8 |
    jq -e --slurpfile form form.json '.arrangement.firstChange == null and .delivered == false
        and del(.arrangement, .delivered) == $form[0]' >/dev/null
"$binary" structure study.canto "$guard[@]" --arrangement "$plan" --sections "$sections" >draft.json
jq -e '.revision == 2 and .mode == "explicit" and [.sections[] | [.firstBar,.lastBar]] == [[1,2],[3,6],[7,10]]
    and (.arrangement | .sourceBars == 8 and .bars == 10 and .duration == 20 and .firstChange.bar == 3
        and .firstChange.seconds == 4 and (.segments | length == 5) and (.segments[1] | .sourceBars == "5-6" and .bars == "3-4"
        and .sourceStart == 7680 and .sourceEnd == 11520 and .start == 3840 and .end == 7680
        and .sourceStartSeconds == 8 and .sourceEndSeconds == 12 and .startSeconds == 4 and .endSeconds == 8))' draft.json >/dev/null
"$binary" structure study.canto "$guard[@]" --json '[{"op":"score.set","bars":10}]' |
    jq -e '.revision == 2 and .resultCount == 1 and .sections[-1].lastBar == 10' >/dev/null
"$binary" listen study.canto "$guard[@]" --bars 3 --arrangement '["1-2","5-6","5-6","1-2","7-8"]' |
    jq -e --slurpfile draft draft.json '.arrangement == $draft[0].arrangement and .start == 3840 and .end == 5760
        and .stats.samplePeak > 0 and (.audio | length > 0 and length <= 1000000)' >/dev/null
"$binary" render study.canto full.wav "$guard[@]" --arrangement "$plan" --builtin |
    jq -e '.revision == 2 and .arrangement.bars == 10 and .start == 0 and .end == 19200 and .samplePeak > 0' >/dev/null
"$binary" compare study.canto "$guard[@]" --arrangement "$plan" --bars 3 >pair.json
jq -e '.start == 3840 and .end == 5760 and .originalWindow.start == 3840 and .originalWindow.end == 5760
    and (.stats | .order == "ab" and .segments[0].sourcePeak == 0 and .segments[1].sourcePeak > 0)' pair.json >/dev/null
"$binary" compare study.canto "$guard[@]" --arrangement "$plan" --bars 3 --original-bars 5 --order ba |
    jq -e '.originalWindow.start == 7680 and .start == 3840 and .stats.order == "ba"
        and [.stats.segments[].sourceStartSeconds] == [4,8] and all(.stats.segments[]; .sourcePeak > 0)' >/dev/null
"$binary" compare study.canto "$guard[@]" --arrangement 1-8,5-6 |
    jq -e '.arrangement.firstChange.bar == 9 and .end > 15360 and .originalWindow.end == 15360' >/dev/null
"$binary" compare study.canto "$guard[@]" --arrangement 1-6 |
    jq -e '.arrangement.firstChange.bar == 7 and .end == 11520 and .originalWindow.end > 11520' >/dev/null

for cmd in structure listen compare render; do
    args=("$cmd" study.canto)
    if [[ $cmd == render ]]; then args+=(bad.wav); fi
    reject_structure usage "$args[@]" --arrangement 1-2
    reject_structure conflict "$args[@]" --arrangement 1-2 --revision 1
    reject_structure conflict "$args[@]" --arrangement 1-2 --revision 2 --project-id other
    reject_structure invalid "$args[@]" --arrangement 1-2 --revision 2 --json '[{"op":"score.set","bars":10}]'
done
reject_structure invalid structure study.canto "$guard[@]" --arrangement 1-2,7-9
jq -e '.error.path == "arrangement[1]"' err >/dev/null
reject_structure invalid compare study.canto "$guard[@]" --arrangement "$plan" --bars 9 --original-bars 9
jq -e '.error.path == "originalBars"' err >/dev/null
reject_structure invalid structure study.canto "$guard[@]" --arrangement 3-1
reject_structure invalid structure study.canto "$guard[@]" --arrangement '1,,3'
reject_structure usage edit study.canto "$guard[@]" --arrangement 1-3 </dev/null
reject_structure invalid compare study.canto "$guard[@]" --original-bars 1 </dev/null
reject_structure invalid structure study.canto "$guard[@]" --arrangement "$(jq -nc '[range(129)|"1"]')"
reject_structure invalid structure study.canto --sections '[{"bars":"1-3"},{"bars":"5-8"}]'
reject_structure invalid structure study.canto --sections '[{"bars":"1-8"}]' --limit 4
reject_structure invalid listen study.canto bad.wav "$guard[@]" --source full.wav --arrangement 1-2
reject_structure invalid compare study.canto "$guard[@]" --original-bars 1 --json '[{"op":"note.set","track":"keys","id":"opening","pitch":60}]'
cp study.canto plugin.canto
"$binary" edit plugin.canto --revision 2 --json '[
    {"op":"track.set","id":"keys","instrument":{"name":"Fixture","type":"aumu","subtype":"test","manufacturer":"demo"}}]' >/dev/null
reject_structure trust_required compare plugin.canto bad.wav --revision 3 --arrangement 1-3
cp full.wav before
reject_structure conflict render study.canto full.wav "$guard[@]" --arrangement 1-2
ln -s full.wav linked.wav
jq -cn --arg id "$project" --arg plan "$plan" --argjson sections "$sections" '
    {file:"study.canto",revision:2,projectId:$id} as $ref |
    ($ref + {arrangement:($plan|split(","))}) as $draft |
    {jsonrpc:"2.0",id:0,method:"initialize",params:{protocolVersion:"2025-11-25"}},
    {jsonrpc:"2.0",method:"notifications/initialized"},
    ([["skill",{}],["structure",$ref],["structure",$draft+{sections:$sections}],
      ["listen",$draft+{bars:"3"}],["compare",$draft+{bars:"3"}],
      ["render",$draft+{output:"alternative.wav",builtin:true}],
      ["compare",$draft+{bars:"3",originalBars:"5",order:"ba"}],
      ["structure",$draft+{revision:1}],["listen",$draft+{file:"../study.canto"}],
      ["compare",$draft+{output:"linked.wav"}],["render",$draft+{output:"../escape.wav"}],
      ["listen",{file:"plugin.canto",revision:3,arrangement:["1-3"]}],
      ["compare",$draft+{operations:[{op:"score.set",bars:10}]}]]
    | to_entries[] | {jsonrpc:"2.0",id:(.key+1),method:"tools/call",params:{name:("canto_"+.value[0]),arguments:.value[1]}})
' | "$binary" mcp --root "$PWD" --isolated-sounds >messages.jsonl
jq -se --slurpfile skill skill.json --slurpfile form form.json --slurpfile draft draft.json --slurpfile pair pair.json '
    map(.result) | .[1].structuredContent == $skill[0] and .[2].structuredContent == $form[0]
    and .[3].structuredContent.sections == $draft[0].sections
    and all(.[3:8][]; .structuredContent.arrangement == $draft[0].arrangement and .structuredContent.delivered == false)
    and all(.[4:6][]; .content[1].type == "audio" and .structuredContent.audio == null)
    and .[4].structuredContent.stats.samplePeak > 0 and .[5].structuredContent.originalWindow == $pair[0].originalWindow
    and .[6].structuredContent.end == 19200
    and (.[7].structuredContent | .originalWindow.start == 7680 and .start == 3840
        and .stats.order == "ba" and [.stats.segments[].sourceStartSeconds] == [4,8])
    and all(.[8:][]; .isError)
    and [.[8:][].structuredContent.error.code] == ["conflict","invalid","invalid","invalid","trust_required","invalid"]
' messages.jsonl >/dev/null
[[ -s alternative.wav && ! -e bad.wav && ! -e ../escape.wav && -L linked.wav ]]
cmp study.canto saved
cmp full.wav before
/bin/zsh "$repo/scripts/structure-music-smoke.zsh" "$binary"
print 'structure review smoke checks passed'
