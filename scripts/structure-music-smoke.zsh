#!/bin/zsh
set -euo pipefail
binary=${1:A}
work=$(mktemp -d "${TMPDIR:-/tmp}/canto-structure.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
cd "$work"
export CANTOVELLUM_SESSION="structure-music-$$"
export CANTOVELLUM_SOUND_LIBRARY="$work/library.json"

"$binary" new form.canto --blank --bars 12 --meter 6/8 --tempo 120 >/dev/null
jq -n '
    def line($b): [range(4) as $i | {
        id:"n-\($b)-\($i)", pitch:([60,67,66,69][$i] + (if $b >= 9 then 2 else 0 end)),
        start:(($b-1)*1440 + [0,360,480,720][$i]), duration:[360,120,240,720][$i]
    }];
    [
        {op:"track.add", id:"line", sound:"builtin", program:0},
        {op:"track.add", id:"lower", sound:"builtin", program:42},
        {op:"notes.add", track:"line", notes:[(1,2,3,4,9,10,11,12) as $b | line($b)[]]},
        {op:"notes.add", track:"lower", notes:[
            range(4;8) as $b | range(6) as $beat | (43,46,50) as $p |
            {pitch:$p, start:($b*1440+$beat*240), duration:240}
        ]},
        {op:"motif.define", id:"opening", name:"Private words", notes:line(1)},
        {op:"passage.add", id:"a", motif:"opening", track:"line", noteIDs:[line(1)[].id]},
        {op:"passage.add", id:"b", motif:"opening", track:"line", noteIDs:[line(9)[].id]},
        {op:"marker.set", tick:2880, name:"Private words"},
        {op:"spot.add", id:"cue", tick:8640, text:"Private words", name:"Private words"}
    ]' >form.json
"$binary" edit form.canto --revision 1 --input form.json >/dev/null
"$binary" structure form.canto >form-result.json
jq -e '[.sections[].bars] == ["1-4","5-8","9-12"] and .sections[1].startSeconds == 6
    and .sections[1].boundary.source == "inferred" and (.sections[1].boundary.evidence | length > 0)
    and .sections[0].activity.offBeatShare == 0.25 and .sections[1].activity.meanVoices == 3
    and .sections[1].harmony.centerCandidates[0].pitch == "G" and .sections[1].harmony.distanceFromPrevious > 0.5
    and .sections[2].similarTo.firstBar == 1 and .sections[2].similarTo.pitchClassShift == 2
    and (.linkedThemes[0] | .count == 2 and .entries[1].transpose == 2 and .entries[1].gapTicks == 11520)
    and (.landmarks | length == 2) and (tostring | contains("Private words") | not)' form-result.json >/dev/null
"$binary" structure form.canto --revision 2 --json '[
    {"op":"marker.remove","tick":2880},{"op":"spot.remove","id":"cue"},{"op":"motif.remove","id":"opening"}
]' | jq -e --slurpfile original form-result.json '.sections == $original[0].sections
    and .linkedThemes == [] and .landmarks == [] and .recurrences == $original[0].recurrences
    and any(.recurrences[].returns[]; .transpose == 2)' >/dev/null

"$binary" new voices.canto --blank --bars 6 >/dev/null
"$binary" edit voices.canto --revision 1 --json '[
    {"op":"track.add","id":"keys","sound":"builtin","program":0},
    {"op":"notes.add","track":"keys","notes":[
        {"pitch":"C3","start":0,"duration":1920,"tieToNext":true},
        {"pitch":"C3","start":1920,"duration":1920},
        {"pitch":"E4","start":0,"duration":1920},{"pitch":"G4","start":0,"duration":1920},
        {"pitch":"F4","start":1920,"duration":1920},{"pitch":"A4","start":1920,"duration":1920}
    ]},
    {"op":"track.add","id":"solo","sound":"builtin","program":40},
    {"op":"notes.add","track":"solo","notes":[
        {"pitch":60,"start":0},{"pitch":67,"start":240},{"pitch":66,"start":480},{"pitch":69,"start":960},
        {"pitch":67,"start":3840},{"pitch":60,"start":3960},{"pitch":61,"start":4080},{"pitch":58,"start":4320},
        {"pitch":64,"start":7680},{"pitch":71,"start":8000},{"pitch":70,"start":8160},{"pitch":73,"start":8420}
    ]},
    {"op":"track.add","id":"kit","sound":"builtin-drums","program":117},
    {"op":"notes.add","track":"kit","notes":[
        {"pitch":36,"start":0},{"pitch":38,"start":480},{"pitch":42,"start":960},{"pitch":49,"start":1440}
    ]}
]' >/dev/null
"$binary" structure voices.canto --track keys --bars 1-2 --limit 1 |
    jq -e '.sections[0] | .activity.attacks == 5 and .activity.meanVoices == 3 and .register.low == "C3"
        and (.harmony.bassPath | length == 1) and [.harmony.progression.frames[].candidates[0]] == ["C","F/C"]' >/dev/null
"$binary" structure voices.canto --track keys --bars 2 |
    jq -e '.sections[0] | .activity.attacks == 2 and .activity.meanVoices == 3 and .register.low == "C3"' >/dev/null
"$binary" structure voices.canto --track solo |
    jq -e '.linkedThemes == [] and (.recurrences[0] | .intervals == [7,-1,3] and .returnCount == 2
        and .returns[0].inverted and .returns[0].timeScale == 0.5
        and .returns[1].transpose == 4 and .returns[1].rhythmChanged)' >/dev/null
"$binary" structure voices.canto --track kit |
    jq -e '.recurrences == [] and all(.sections[]; .register == null and .harmony.ambiguous
        and .harmony.centerCandidates == [] and .harmony.progression == null)' >/dev/null
"$binary" new empty.canto --bars 10000 --blank >/dev/null
"$binary" structure empty.canto |
    jq -e '(.sections | length == 1) and .sections[0].lastBar == 10000
        and .sections[0].activity.silenceShare == 1 and .recurrences == []' >/dev/null

"$binary" new spread.canto --blank --bars 12 >/dev/null
jq -n '
    def dyads($from;$to): [
        range($from;$to) as $bar | range(4) as $beat |
        (if $bar < 4 then (60,64) else (48,76) end) as $pitch |
        {pitch:($pitch+12*($bar%2)), start:(1920*$bar+480*$beat), duration:480}
    ];
    [
        {op:"track.add", id:"low", sound:"builtin", program:0},
        {op:"track.add", id:"answer", sound:"builtin", program:40},
        {op:"notes.add", track:"low", notes:dyads(0;8)},
        {op:"notes.add", track:"answer", notes:dyads(8;12)}
    ]' | "$binary" edit spread.canto --revision 1 >/dev/null
"$binary" structure spread.canto |
    jq -e '[.sections[].firstBar] == [1,5,9] and [.sections[].register.meanMidi] == [68,68,68]
        and (.sections[1].boundary.evidence | index("register") != null)
        and (.sections[2].boundary.evidence | index("change of parts") != null)
        and .sections[2].activity.partIDs == ["answer"]' >/dev/null

"$binary" new returns.canto --bars 12 --blank >/dev/null
jq -n '[
    {op:"track.add", id:"solo", sound:"builtin", program:0},
    {op:"notes.add", track:"solo", notes:[
        range(12) as $bar | range(4) as $i |
        (if $bar == 3 then 120 elif $bar == 6 then 480 else 240 end) as $step |
        {pitch:([60,65,64,68][$i] + (if $bar == 9 then 12 else 0 end)),
         start:($bar*1920 + $i*$step), duration:$step}
    ]}
]' | "$binary" edit returns.canto --revision 1 >/dev/null
"$binary" structure returns.canto | jq -e '
    any(.recurrences[]; .intervals == [5,-1,4] and .returnCount == 11 and .omittedReturns == 5
        and (.returns | map(.tick) | . == sort)
        and any(.returns[]; .timeScale == 0.5)
        and any(.returns[]; .timeScale == 2)
        and any(.returns[]; .transpose == 12))' >/dev/null
