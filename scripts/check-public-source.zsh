#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"
export LC_ALL=C

function reject {
    print -ru2 -- "$1"
    exit 1
}

[[ $# == 0 || ( $# == 1 && $1 == --list ) ]] || reject "Usage: $0 [--list]"
scores=(Examples/{Brookwake,Undertow,Waterside}.canto 'Examples/Lamps in the Bracken.canto' Examples/canon.json)
typeset -aU files=(
    .github/ISSUE_TEMPLATE/{bug_report,feature_request}.yml .github/pull_request_template.md
    .github/workflows/{ci,pages,verify-release}.yml .github/FUNDING.yml(N) .gitignore
    AGENTS.md CONTRIBUTING.md LICENSE LICENSING.md Makefile Package.swift README.md SECURITY.md
    Examples/LICENSE.txt Examples/README.md $scores
    Sources/Orchestra/Impulses/{chamber,stage,symphonic,hall,grand}.wav
    Sources/Orchestra/Impulses/NOTICE.txt scripts/prepare-impulses.py scripts/{instrument,percussion}-workflows.py
    Resources/{Cantovellum.svg,Cantovellum.icns,Info.plist} docs/images/score.png
    website/{LICENSE,Waterside.canto,icon.svg,index.html,knotwork.mp3,listen.js,score.png,site.css,staff.svg,version.json,wave.svg}
    docs/{API,AUDIO,CLI,COMPOSITION,FEATURES,GUI,INTERCHANGE,InstrumentWorkflows,Plugins,PUBLISHING,RELEASE}.md
    scripts/{bbc-smoke,icon}.swift scripts/{bbc-smoke,check-public-source,cli-smoke,package,package-smoke}.zsh
    scripts/{review-music-smoke,score-review-smoke,sketch-intent-smoke,sound-smoke,source-archive,source-archive-smoke,stage-package}.zsh
    scripts/{structure-music-smoke,structure-review-smoke}.zsh
)

if [[ -e .git ]]; then
    git ls-files -z --others --exclude-standard -- 'Sources/*/*.swift' 'Tests/*/*.swift' |
        while IFS= read -r -d '' item; do files+=("$item"); done
    git ls-files -z | while IFS= read -r -d '' item; do
        case $item in
            Sources/*/*.swift|Tests/*/*.swift|docs/*.md|scripts/*.swift|scripts/*.zsh) files+=("$item") ;;
            *) (( ${files[(Ie)$item]} )) || reject "Unexpected tracked file: $item" ;;
        esac
    done
else
    files+=(Sources/*/*.swift Tests/*/*.swift docs/*.md scripts/*.(swift|zsh))
fi

for item in $files; do
    [[ -f $item && ${item:A} == "$PWD/$item" && $item != *[[:cntrl:]]* ]] ||
        reject "Missing, linked or invalid public file: $item"
done

localPath='/(Users|home|Volumes)/[[:alnum:]_.-]'
if grep -ailE -e "$localPath" -e '-----BEGIN ([A-Z0-9]+ )*PRIVATE KEY-----' \
    -e '(github_pat_|gh[oprsu]_|sk-)[[:alnum:]_-]{20,}|(AKIA|ASIA)[A-Z0-9]{16}' \
    -e '(api[_-]?key|access[_-]?token|client[_-]?secret|password)"?[[:space:]]*[:=][[:space:]]*"?[[:alnum:]_./+-]{8,}' \
    -- $files >&2; then
    reject "Review these files for local paths or credentials."
else
    [[ $? == 1 ]] || exit 1
fi

cmp Examples/Waterside.canto website/Waterside.canto || reject "The website must offer the reviewed example score."
for score in $scores; do
    jq -es --arg pattern "$localPath" '
        length == 1 and all(.. | strings; test($pattern; "i") | not) and
        all(.. | objects; .state == null and .instrument == null and (.effects // []) == [])
    ' "$score" >/dev/null 2>&1 || reject "Invalid JSON, local path or Audio Unit in $score"
done

if [[ ${1-} == --list ]]; then
    print -rl -- ${(o)files}
fi
