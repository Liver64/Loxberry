# Prompt for the release notes

Writes `.github/release/notes/<version>.md` with Claude Code, following
[SCHEMA.md](SCHEMA.md).

1. Open Claude Code in your clone of this repository (a checkout that
   contains `.github/release/`; it reads
   the master of LoxBerry-Project/Loxberry itself and needs `git`, `gh` and
   Python 3 — on Windows `python` instead of `python3`, with `PYTHONUTF8=1`).
2. Paste the block below and replace `<VERSION>` with the new version, e.g. `4.0.1.8`.
3. Read the file Claude wrote, change what you like, commit and push it to `master`.
4. Run the workflow **Release vorbereiten** (Actions tab).

```text
Write the release notes for LoxBerry <VERSION>.

1. Find the git remote that points to LoxBerry-Project/Loxberry (`git remote -v`;
   often `origin`, in a fork `upstream`) and run `git fetch <remote> --tags`.
   Below, MASTER means `<remote>/master`. Do not switch or change branches.
2. Find the previous release:
     gh api --paginate repos/LoxBerry-Project/Loxberry/releases --jq '.[] | {id,tag_name,name,body,draft,prerelease}' > /tmp/releases.ndjson
     python3 .github/release/release.py previous --new <VERSION> --releases /tmp/releases.ndjson --out /tmp/prev.json
   It prints `previous=<tag>`.
   Check <VERSION> against the numbering in `.github/release/SCHEMA.md`
   ("Version numbers"):
     python3 .github/release/release.py check-version --new <VERSION> --releases /tmp/releases.ndjson --tags /dev/null
   If it fails or <VERSION> does not fit the numbering (e.g. a skipped build
   number), tell me and suggest the version that fits before you go on.
3. Collect what changed since that tag:
   - `git log --no-merges <tag>..MASTER` and, where a commit message is not
     clear, its diff (`git show <commit>`). This list is complete; use it as
     the main source.
   - The pull requests in it: `git log --merges --format=%s <tag>..MASTER`
     shows "Merge pull request #<n> ..."; read each with
     `gh pr view <n> -R LoxBerry-Project/Loxberry --json title,body`.
   - For issue numbers named in commits: `gh issue view <n> -R LoxBerry-Project/Loxberry`.
   - Changes to `sbin/loxberryupdate/update_v<VERSION>.pl` show what the
     update does on the LoxBerry.
4. Read `.github/release/SCHEMA.md` and follow it exactly. Write only the block
   for <VERSION> into `.github/release/notes/<VERSION>.md` (create the folder
   if needed). Several commits of one change make one bullet.
5. Check the file:
     python3 .github/release/release.py assemble --version <VERSION> --notes .github/release/notes/<VERSION>.md --previous /tmp/prev.json --prerelease true --out /tmp/body.md
   It must run without error. Fix the file until it does. Then show the
   numbering hints the workflow will show:
     python3 .github/release/release.py hints --version <VERSION> --releases /tmp/releases.ndjson --notes .github/release/notes/<VERSION>.md --prerelease true
6. Tell me whether `sbin/loxberryupdate/update_v<VERSION>.pl` exists, list
   commits you left out on purpose (tests, CI, refactorings) so I can check,
   and name claims you could not verify from commits, PRs or code.
7. Do not commit and do not push. Show me the file.
```
