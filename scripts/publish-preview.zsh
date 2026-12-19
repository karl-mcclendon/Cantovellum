function check_release_main {
    git fetch origin main
    [[ $(git -C "$main" branch --show-current) == main &&
       -z $(git -C "$main" status --porcelain) &&
       $(git -C "$main" rev-parse HEAD) == "$revision" &&
       $(git -C "$main" rev-parse origin/main) == "$revision" ]] ||
        fail "Sync and clean the main checkout before publishing."
}

function wait_for_release_check {
    local workflow=$1 event=$2 branch=$3 commit=${4:-$revision} run attempt
    for attempt in {1..20}; do
        run=$(gh run list --repo "$repo" --workflow "$workflow" --commit "$commit" \
            --event "$event" --branch "$branch" --limit 1 --json databaseId --jq '.[0].databaseId // empty')
        [[ -z $run ]] || break
        sleep 5
    done
    [[ $run == <-> ]] || fail "No $workflow run found for $commit."
    gh run watch "$run" --repo "$repo" --exit-status --interval 15
}

function verify_release_assets {
    local draft=$1
    gh release view "$tag" --repo "$repo" \
        --json tagName,targetCommitish,isDraft,isPrerelease,isImmutable,assets |
        jq -e --arg tag "$tag" --arg commit "$revision" --argjson draft "$draft" \
            --arg zip "$zip" --arg digest "$digest" --arg checksum "$checksum" '
            .tagName==$tag and .targetCommitish==$commit and .isDraft==$draft and .isPrerelease
            and ($draft or .isImmutable) and (.assets|length)==2
            and all(.assets[]; .state=="uploaded")
            and any(.assets[]; .name==$zip and .digest==("sha256:"+$digest))
            and any(.assets[]; .name==($zip+".sha256") and .digest==("sha256:"+$checksum))
        ' >/dev/null || fail "Unexpected release, commit or assets. No files were replaced."
}

function publish_preview {
    local repo=karl-mcclendon/Cantovellum tag="v$version" zip="$name.zip"
    local main digest checksum file existing notes remote
    main=$(git worktree list --porcelain | sed -n '1s/^worktree //p')
    remote=$(git remote get-url --push origin)
    [[ ( $remote == "https://github.com/$repo.git" || $remote == "git@github.com:$repo.git" ) &&
       $(git -C "$main" remote get-url --push origin) == "$remote" ]] ||
        fail "Check the Cantovellum origin."
    check_release_main
    gh api "repos/$repo/immutable-releases" | jq -e '.enabled==true' >/dev/null ||
        fail "Enable immutable releases before publishing."
    cp "$main/website/index.html" "$main/website/version.json" "$main/README.md" "$work/"
    ./scripts/release-links.zsh "$work" "$version" "$build" "${revision[1,12]}"
    wait_for_release_check ci.yml push main

    digest=$(shasum -a 256 "dist/$zip" | cut -d' ' -f1)
    checksum=$(shasum -a 256 "dist/$zip.sha256" | cut -d' ' -f1)
    existing=$(gh release list --repo "$repo" --limit 100 --json tagName,isDraft |
        jq -r --arg tag "$tag" '.[] | select(.tagName==$tag) | .isDraft')
    if [[ -z $existing ]]; then
        [[ -z $(git ls-remote --tags origin "refs/tags/$tag") ]] || fail "The release tag already exists."
        notes=$(awk -v version="$version" '/^## / {show=($2==version); next} show' docs/CHANGES.md)
        [[ -n $notes ]] || fail "Add the release notes to docs/CHANGES.md."
        print -r -- "$notes" > "$work/notes.md"
        printf '\n**Mac ZIP SHA-256** `%s`\n' "$digest" >> "$work/notes.md"
        gh release create "$tag" "dist/$zip" "dist/$zip.sha256" --repo "$repo" --draft --prerelease \
            --latest=false --target "$revision" --title "Cantovellum $version · Mac preview" \
            --notes-file "$work/notes.md"
        existing=true
    fi
    verify_release_assets "$existing"
    if [[ $existing == true ]]; then
        gh release download "$tag" --repo "$repo" --dir "$work/draft"
        for file in "$zip" "$zip.sha256"; do cmp "dist/$file" "$work/draft/$file"; done
        if [[ $1 == draft-preview ]]; then
            print "Verified draft $tag. Review it before running make publish-preview."
            return 0
        fi
        check_release_main
        gh release edit "$tag" --repo "$repo" --draft=false --prerelease --latest=false --target "$revision"
    fi
    [[ $1 == publish-preview ]] || fail "$tag was already published."
    verify_release_assets false
    [[ $(gh api "repos/$repo/commits/$tag" --jq .sha) == "$revision" ]] || fail "Unexpected release tag."
    wait_for_release_check verify-release.yml release "$tag"
    for file in "$zip" "$zip.sha256"; do
        curl --proto '=https' -fsSL --retry 3 --max-time 120 \
            "https://github.com/$repo/releases/download/$tag/$file" -o "$work/$file"
        cmp "dist/$file" "$work/$file"
    done
    check_release_main
    cp "$work/index.html" "$work/version.json" "$main/website/"
    cp "$work/README.md" "$main/README.md"
    if ! git -C "$main" diff --quiet -- README.md website/index.html website/version.json; then
        git -C "$main" commit -m "docs: link the verified $tag Mac preview" -- README.md website/index.html website/version.json
        git -C "$main" push origin main
        wait_for_release_check pages.yml push main "$(git -C "$main" rev-parse HEAD)"
    fi
    print "Published https://github.com/$repo/releases/tag/$tag"
}
