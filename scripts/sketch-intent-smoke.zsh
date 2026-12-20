#!/bin/zsh
set -euo pipefail
binary=${1:A}
work=$(mktemp -d "${TMPDIR:-/tmp}/canto-sketch-intent.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
cd "$work"
export CANTOVELLUM_SOUND_LIBRARY="$work/library.json"
export CANTOVELLUM_SESSION="sketch-intent-$$"

project=$("$binary" new cue.canto --blank --bars 16 | jq -er .id)
"$binary" edit cue.canto --revision 1 --json '[{"op":"spot.add","id":"door","name":"Door opens","tick":"9:1:0"}]' >/dev/null
jq -e '.schemaVersion == 3' cue.canto >/dev/null
"$binary" edit cue.canto --revision 2 --full --json '[
  {"op":"motif.define","id":"arrival","name":"Arrival",
   "notes":[{"id":"a","start":0,"pitch":60},{"id":"b","start":480,"pitch":64}],
   "intent":{"scope":"global","defaults":{"prominence":"subtle","recurrence":"occasional"},
     "locations":[{"startBar":7,"endBar":7,"withhold":true},
                  {"startBar":8,"endBar":10,"values":{"fidelity":"faithful"}},
                  {"spotID":"door","values":{"prominence":"dominant"}}]}},
  {"op":"motif.define","id":"unused","name":"Unused"}
]' >saved.json
jq -e '.schemaVersion == 4 and .motifs[0].intent.scope == "global"
    and all(.motifs[]; has("guidance") | not)' cue.canto >/dev/null
cp cue.canto before
"$binary" overview cue.canto >index.json
"$binary" read cue.canto >whole.json
"$binary" read cue.canto --project-id "$project" --revision 3 --compact --motif arrival --note-ids '["a"]' >ref.json
"$binary" read cue.canto --motif arrival --note-ids '["a"]' --exact >exact.json
"$binary" read cue.canto --spot door --exact >spot.json
"$binary" read cue.canto --bars 9 --exact >bar.json
jq -se '
    def door: any(.[]; ascii_downcase | contains("door opens") and contains("dominant")
              and contains("faithful") and contains("occasional"));
    .[0].score.motifs[0] as $m |
    ($m.guidance | door) and $m.intent.defaults.prominence == "subtle"
    and any($m.guidance[]; test("bar 7.*withhold";"i"))
    and (.[0].score.motifs[1] | (has("intent") or has("guidance")) | not)
    and all(.[0:5][]; (.score // .).motifs[0] | .intent == $m.intent and .guidance == $m.guidance)
    and .[3].noteIDs == ["a"] and [.[4].score.motifs[0].notes[].id] == ["a"]
    and all(.[5:][]; any(.sketchGuidance[]; .id == "arrival" and (.guidance | door)))' \
    saved.json index.json whole.json ref.json exact.json spot.json bar.json >/dev/null

"$binary" edit cue.canto --revision 3 --dry-run --json '[{"op":"spot.set","id":"door","tick":"7:1:0"}]' |
    jq -e '.preview.motifChanges | .count == 1 and (.sample[0] |
        .id == "arrival" and .action == "updated" and .before.intent == .after.intent
        and any(.before.guidance[]; test("Door opens.*9[.]1.*Dominant.*Faithful"; "i"))
        and any(.after.guidance[]; test("Door opens.*7[.]1.*Withhold"; "i"))
        and (has("noteChanges") | not))' >/dev/null

cp cue.canto linked.canto
"$binary" edit linked.canto --revision 3 --json '[
    {"op":"motif.set","id":"arrival","intent":{"scope":"local"}},
    {"op":"motif.set","id":"unused","intent":{"scope":"local"}},
    {"op":"spot.set","id":"door","motif":"arrival"},
    {"op":"track.add","id":"solo","sound":"builtin","program":40},
    {"op":"note.add","track":"solo","id":"first","start":"9:1:0","pitch":60},
    {"op":"note.add","track":"solo","id":"second","start":"10:1:0","pitch":64},
    {"op":"passage.add","id":"entry","track":"solo","noteIDs":["first"],"spot":"door"},
    {"op":"passage.add","id":"echo","track":"solo","noteIDs":["second"],"motif":"arrival"}
]' >/dev/null
"$binary" read linked.canto --spot door --exact >linked-spot.json
"$binary" read linked.canto --passage entry --exact >linked-entry.json
"$binary" read linked.canto --passage echo --exact >linked-echo.json
"$binary" read linked.canto --bars 10 --exact >linked-bars.json
jq -se 'all(.[]; .score.motifs == [] and [.sketchGuidance[].id] == ["arrival"]
    and any(.sketchGuidance[0].guidance[]; test("Local only.*No locations"; "i")))' \
    linked-spot.json linked-entry.json linked-echo.json linked-bars.json >/dev/null
"$binary" edit linked.canto --revision 4 --json '[
    {"op":"motif.set","id":"arrival","intent":{"scope":"local",
     "locations":[{"startBar":12,"endBar":13,"values":{"prominence":"featured"}}]}}
]' >/dev/null
"$binary" read linked.canto --spot door --exact |
    jq -e '.score.motifs == [] and [.sketchGuidance[].id] == ["arrival"]
        and any(.sketchGuidance[0].guidance[]; test("Bars 12.*13.*Featured"; "i"))' >/dev/null
"$binary" read linked.canto --bars 1 --exact | jq -e 'has("sketchGuidance") | not' >/dev/null

replace='[{"op":"motif.set","id":"arrival","intent":{"scope":"local","locations":[{"spotID":"door","values":{"prominence":"featured"}}]}}]'
"$binary" edit cue.canto --revision 3 --dry-run --json "$replace" >preview.json
jq -e --slurpfile saved saved.json '.dryRun and .revision == 3 and
    (.preview.motifChanges.sample[0] | .before.guidance == $saved[0].score.motifs[0].guidance
    and .after.intent.scope == "local" and (.after.guidance | any(.[]; test("featured";"i"))))' preview.json >/dev/null
"$binary" mcp --root "$work" --isolated-sounds >rpc.jsonl <<RPC
{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25"}}
{"jsonrpc":"2.0","method":"notifications/initialized"}
{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"canto_read","arguments":{"file":"cue.canto","projectId":"$project","revision":3,"motif":"arrival","compact":true,"noteIDs":["a"]}}}
{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"canto_edit","arguments":{"file":"cue.canto","projectId":"$project","revision":3,"operations":$replace,"dryRun":true}}}
RPC
jq -se --slurpfile ref ref.json --slurpfile preview preview.json 'map(.result.structuredContent) |
    .[1].score == $ref[0].score and .[1].noteIDs == ["a"] and .[2].dryRun and .[2].preview == $preview[0].preview' rpc.jsonl >/dev/null
cmp before cue.canto

function reject_intent_edit {
    if "$binary" edit cue.canto --revision "$1" --json "$2" >out 2>err; then
        print -u2 "Unexpected success $2"
        exit 1
    fi
    jq -e --arg code "$3" '.error.code == $code' err >/dev/null
    cmp before cue.canto
}
reject_intent_edit 2 "$replace" conflict
for locations in \
    '{"values":{"prominence":"featured"}}' \
    '{"spotID":"door","startBar":1,"endBar":2,"values":{"prominence":"featured"}}' \
    '{"spotID":"missing","values":{"prominence":"featured"}}' \
    '{"startBar":8,"endBar":10,"withhold":true},{"startBar":10,"endBar":11,"withhold":true}' \
    '{"startBar":16,"endBar":17,"withhold":true}' \
    '{"spotID":"door","withhold":true,"values":{"prominence":"featured"}}' \
    '{"spotID":"door","values":{"recurrence":"continuous"}}'; do
    reject_intent_edit 3 '[{"op":"motif.set","id":"arrival","name":"Must not persist"},
        {"op":"motif.set","id":"arrival","intent":{"scope":"global","defaults":{"prominence":"subtle"},
         "locations":['"$locations"']}}]' invalid
done

"$binary" edit cue.canto --revision 3 --full --json '[
    {"op":"motif.set","id":"arrival","name":"Return"},{"op":"spot.set","id":"door","tick":"12:1:0","name":"Exit"}
]' | jq -e --slurpfile saved saved.json '.score.motifs[0] | .intent == $saved[0].score.motifs[0].intent
    and any(.guidance[]; ascii_downcase | contains("exit") and contains("dominant")
        and contains("occasional") and contains("12.1") and (contains("faithful") | not))' >/dev/null
"$binary" edit cue.canto --revision 4 --full --json "$replace" |
    jq -e '.score.motifs[0].intent | .scope == "local" and (.defaults // {}) == {} and [.locations[].spotID] == ["door"]' >/dev/null
"$binary" edit cue.canto --revision 5 --full --json '[{"op":"spot.remove","id":"door"}]' |
    jq -e '.score.motifs[0] | .intent.scope == "local" and (.intent.locations | length) == 0
        and (.guidance | length) > 0 and all(.guidance[]; test("exit";"i") | not)' >/dev/null
"$binary" edit cue.canto --revision 6 --full --json '[{"op":"motif.set","id":"arrival","intent":null}]' |
    jq -e '.score.motifs[0] | (has("intent") or has("guidance")) | not' >/dev/null
jq -e '.schemaVersion == 4 and .revision == 7 and all(.motifs[]; has("intent") | not)' cue.canto >/dev/null
