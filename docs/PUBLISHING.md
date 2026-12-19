# Publishing the source preview

## Before publishing

- [ ] Confirm the GitHub owner and repository name. Check the Cantovellum
  name and icon for brand conflicts.
- [ ] Verify rights to the code, documentation, artwork, screenshots and
  music under the [project terms](../LICENSING.md). Review any employer,
  former employer or client agreements and the sources of third-party
  and AI-generated material.
- [ ] Check `git var GIT_AUTHOR_IDENT` and `git var GIT_COMMITTER_IDENT`
  before committing. For email privacy, use a [GitHub no-reply address][email]
  in this repository. Review existing commits with `git log --format=fuller`
  for names, addresses and messages that would become public.
- [ ] Inspect `./scripts/check-public-source.zsh --list` and review the
  files and history for secrets, personal paths, private scores, plug-in
  state and samples. Check screenshots and logs manually. Run `make ci`
  on the revision to publish and review the results.
- [ ] If offering a source ZIP, run `make source-archive` in a clean checkout.
  It packages the working tree. Inspect `dist/Cantovellum-source.zip` and
  run `(cd dist && shasum -a 256 -c Cantovellum-source.zip.sha256)` before
  sharing the ZIP and its `.sha256` file.

## On GitHub

- [ ] Set `main` as the default branch. Enable Issues for bug reports and
  feature requests. Verify the forms and [contribution guide](../CONTRIBUTING.md).
  Enable Discussions only if someone will moderate them.
- [ ] Keep [private vulnerability reporting][reports] and
  [release immutability][immutable] enabled. Check the
  [reporting instructions](../SECURITY.md).
- [ ] Verify that the website, app, README and [repository Sponsor
  button][funding] open the one-time tip form with an editable amount.
  Keep tips optional and independent of access to features.

## Project website

Edit [website/](../website/) on `main`. Preview the site with
`python3 -m http.server 8000 --bind 127.0.0.1 --directory website`.
Keep the downloadable score identical to `Examples/Waterside.canto`.
Run `./scripts/check-public-source.zsh` and `./scripts/release-links-smoke.zsh`
before pushing.

The [Deploy website workflow](../.github/workflows/pages.yml) publishes
only `website/` to [cantovellum.mcclendo.net](https://cantovellum.mcclendo.net/)
when the site or workflow changes on `main`. Set the Pages source to GitHub
Actions and restrict the `github-pages` environment to the `main` branch.
Keep the custom domain and HTTPS enforcement in Pages settings. Keep the
verification TXT record at the DNS provider. Before disabling Pages or
changing hosts, remove the `cantovellum` CNAME to avoid a dangling record.

## Binary distribution

Keep local builds and renders out of the source release. Follow the
[binary release checklist](RELEASE.md) before distributing the app or CLI.

[email]: https://docs.github.com/en/account-and-profile/how-tos/email-preferences/setting-your-commit-email-address
[reports]: https://docs.github.com/en/code-security/how-tos/report-and-fix-vulnerabilities/configure-vulnerability-reporting/configure-for-a-repository
[immutable]: https://docs.github.com/en/code-security/how-tos/secure-your-supply-chain/establish-provenance-and-integrity/prevent-release-changes
[funding]: https://docs.github.com/en/repositories/managing-your-repositorys-settings-and-features/customizing-your-repository/displaying-a-sponsor-button-in-your-repository
