#!/bin/zsh
set -euo pipefail
binary=${1:A}
work=$(mktemp -d "${TMPDIR:-/tmp}/canto-musical-review.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
cd "$work"
export CANTOVELLUM_SOUND_LIBRARY="$work/library.json"
export CANTOVELLUM_SESSION="musical-review-$$"

"$binary" new phrase.canto --blank --bars 10 --meter 6/8 --tempo 120 >/dev/null
jq -n '[
    {op:"track.add", id:"keys", sound:"builtin", program:0},
    {op:"notes.add", track:"keys", notes:[
        {id:"anchor", pitch:"C4", start:1200, duration:240, tieToNext:true},
        {id:"linked", pitch:"C4", start:1440, duration:240, velocity:1},
        {id:"third", pitch:"E4", start:1200, duration:480},
        {id:"fifth", pitch:"G4", start:1200, duration:480},
        {id:"sixth", pitch:"A4", start:1200, duration:240},
        {id:"again", pitch:"A4", start:1440, duration:240},
        {id:"flat", pitch:"Db5", start:1680, duration:240},
        {id:"last", pitch:"D5", start:14160, duration:240}
    ]},
    {op:"spot.add", id:"scene", tick:1440},
    {op:"passage.add", id:"continuation", track:"keys", noteIDs:["linked"], spot:"scene"},
    {op:"track.add", id:"soft", sound:"builtin", program:0},
    {op:"notes.add", track:"soft", notes:[
        {id:"pp1", pitch:70, start:0, duration:120, velocity:14},
        {id:"pp2", pitch:72, start:120, duration:120, velocity:15},
        {id:"pp3", pitch:74, start:240, duration:120, velocity:16}
    ]},
    {op:"track.add", id:"bass", sound:"builtin", program:42},
    {op:"notes.add", track:"bass", notes:(
        [ (3,4,5,6,7,9,10) as $bar | (0,540,1080) as $offset |
            {id:"n-\($bar)-\($offset)", pitch:(36+$bar), start:(($bar-1)*1440+$offset),
             duration:(120+12*$bar), velocity:(if $bar == 5 and $offset == 0 then 15 else 80 end)} ]
        + [{id:"double", pitch:53, start:5760, duration:120, velocity:80}]
    )}
]' >notes.json
"$binary" edit phrase.canto --revision 1 --input notes.json >/dev/null
"$binary" harmony phrase.canto --at 2:1 |
    jq -e '(.frames[0] | .position == "2:1:0" and .tick == 1440 and .seconds == 1.5
        and .attacks == ["again"] and .holds == ["anchor","third","fifth"] and .releases == ["sixth"]
        and .ambiguous and .candidates == ["C6","Am7/C"])
        and (.notes.anchor | .tiedNoteIDs == ["linked"] and .end == 1680
             and .passageIDs == ["continuation"] and .spotIDs == ["scene"])' >/dev/null
"$binary" harmony phrase.canto --start 2:1:1 --end 2:3 --limit 1 |
    jq -e '.nextTick == 1680 and (.frames[0] | .tick == 1441 and .attacks == [] and .releases == []
        and .holds == ["anchor","third","fifth","again"])' >/dev/null
"$binary" harmony phrase.canto --start 1680 --end 2:3 |
    jq -e '(.frames | length == 1) and (.frames[0] | .tick == 1680 and .pitchClasses == ["Db"]
        and .releases == ["anchor","third","fifth","again"]) and .notes.flat.pitchName == "Db5"' >/dev/null
"$binary" harmony phrase.canto --bars 10 --track keys |
    jq -e '.frames[-1] | .kind == "silence" and .tick == 14400 and .releases == ["last"]' >/dev/null
"$binary" harmony phrase.canto --track keys --start 10:6 --end 11:1 --revision 2 --json '[
    {"op":"note.set","track":"keys","id":"last","start":"10:5:0","pitch":"Bb-1","tieToNext":true},
    {"op":"note.add","track":"keys","id":"tail","start":"10:6:0","pitch":10,"duration":240}
]' | jq -e '(.frames[0] | .pitchClasses == ["Bb"] and .bass == "Bb-1" and .holds == ["last"])
    and .notes.last.tiedNoteIDs == ["tail"] and .frames[1].releases == ["last"]' >/dev/null
"$binary" harmony phrase.canto --track chords --start 1:1 --end 1:4 --revision 2 --json '[
    {"op":"track.add","id":"chords","sound":"builtin","program":0},
    {"op":"notes.add","track":"chords","notes":[
        {"pitch":"F2","start":0,"duration":240},{"pitch":"C3","start":0,"duration":720},
        {"pitch":"E4","start":0,"duration":240},{"pitch":"B4","start":0,"duration":720},
        {"pitch":"C4","start":240,"duration":240},{"pitch":"G4","start":240,"duration":480},
        {"pitch":"F2","start":480,"duration":240}
    ]}
]' | jq -e '(.frames | length == 3 and all(.ambiguous))
    and .frames[1].voicing == ["C3","C4","G4","B4"] and .frames[1].pitchClasses == ["C","G","B"]
    and [.frames[].intervalsAboveBass] == [[0,7,11,6],[0,7,11],[0,7,2,6]]
    and [.frames[].candidates[0]] == ["Fmaj7(#11,no3)","Cmaj7(no3)","F(add9,#11,no3)"]' >/dev/null
"$binary" diagnose phrase.canto --limit 1 |
    jq -e '.total == 2 and .nextOffset == 1 and (.findings[0] | .kind == "repeatedRhythm" and .track == "bass"
        and .firstBar == 3 and .lastBar == 7 and .barCount == 5 and .offsets == [0,540,1080]
        and .unitTicks == 180 and .grouping == "3+3+2" and .noteCount == 16)' >/dev/null
"$binary" diagnose phrase.canto --bars 5 --offset 1 |
    jq -e '.total == 2 and .nextOffset == null and (.findings[0] | .kind == "quietAttack"
        and .noteIDs == ["n-5-0"] and .position == "5:1:0" and .velocity == 15 and .medianVelocity == 80)' >/dev/null
"$binary" diagnose phrase.canto --bars 8-10 | jq -e '.findings == []' >/dev/null
jq -n '[
    {op:"track.add", id:"levels", sound:"builtin", program:0},
    {op:"notes.add", track:"levels", notes:[
        range(36) as $i | {id:"l-\($i)", pitch:60, start:($i*120), duration:120, velocity:
            (if $i == 5 then 112 elif $i >= 10 and $i <= 14 then 15
             elif $i >= 21 and $i <= 26 then 116 elif $i == 35 then 110 else 80 end)}
    ]}
]' >levels.json
"$binary" diagnose phrase.canto --track levels --revision 2 --input levels.json |
    jq -e '.total == 1 and (.findings[0] | .kind == "loudAttack" and .velocity == 112
        and .medianVelocity == 80 and .localMedianVelocity == 80 and .noteIDs == ["l-5"])' >/dev/null
