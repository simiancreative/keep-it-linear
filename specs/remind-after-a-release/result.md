# The result: Remind after a release, and ask for a project update

Built at e5c10f8 on December 26, 2026.

The outputs are real outputs of the hooks, with made-up names. A line in brackets is a write to Linear. Each reminder also ends with the line about no Linear tools, which is left out here.

### 1. Publish a release with work from several projects
The repo has 28 projects and no default project. The second command for v1.4.0 gives no reminder. The last command is in a new session: a push of the version tag gives the same text.

```text
$ gh release edit v1.4.0 --draft=false --latest
keep-it-linear: you published the release v1.4.0. It can hold the work of many branches and projects, not only this branch.
Find its tickets: read the release notes and the commits since the release before it. Then correct each wrong status, and each doc that is now wrong.
Post a project update for each project with notable work in this release.
Use the keep-it-linear update skill for each change.

$ gh release create v1.4.0
(no reminder)

$ git push origin v1.4.0
keep-it-linear: you published the release v1.4.0. It can hold the work of many branches and projects, not only this branch.
Find its tickets: read the release notes and the commits since the release before it. Then correct each wrong status, and each doc that is now wrong.
Post a project update for each project with notable work in this release.
Use the keep-it-linear update skill for each change.
```

### 2. Start a production deploy
The first command names a test environment. The second one does not say where it deploys.

```text
$ gh workflow run deploy.yml -f environment=dev
(no reminder)

$ gh workflow run release.yml -f platform=android
keep-it-linear: you started release.yml. If it ships to users, treat it as a release. If it does not, ignore this. It can hold the work of many branches and projects, not only this branch.
Find its tickets: read the release notes and the commits since the release before it. Then correct each wrong status, and each doc that is now wrong.
Post a project update for each project with notable work in this release.
Use the keep-it-linear update skill for each change.

$ gh workflow run deploy.yml -f environment=production
keep-it-linear: you started a production deploy (deploy.yml). It can hold the work of many branches and projects, not only this branch.
Find its tickets: read the release notes and the commits since the release before it. Then correct each wrong status, and each doc that is now wrong.
Post a project update for each project with notable work in this release.
Use the keep-it-linear update skill for each change.
```

### 3. Merge a pull request
The last line but one asks for the project update.

```text
$ gh pr merge 7 --squash
keep-it-linear: a pull request merged for ENG-12. Judge what Linear needs.
  project  Billing (default)    https://linear.app/x/project/billing
  doc      Rate limits    https://linear.app/x/document/rate
  ticket   ENG-12    last Linear update: none yet
Read the ticket first, and correct the status only if it is wrong: the GitHub integration can be first.
Check that the doc describes what shipped.
Post a project update: what changed and what is next. Skip it for a chore.
Use the keep-it-linear update skill for each change.
```

### 4. Merge just after a project update
The first line is a write to Linear. The merge does not ask again, and the release asks only for the projects with no update.

```text
[save_status_update {"project":"Billing"}]
(no reminder)

$ gh pr merge 7 --squash
keep-it-linear: a pull request merged for ENG-12. Judge what Linear needs.
  project  Billing (default)    https://linear.app/x/project/billing
  doc      Rate limits    https://linear.app/x/document/rate
  ticket   ENG-12    last Linear update: just now
Read the ticket first, and correct the status only if it is wrong: the GitHub integration can be first.
Check that the doc describes what shipped.
Use the keep-it-linear update skill for each change.

$ gh release create v1.4.0
keep-it-linear: you published the release v1.4.0. It can hold the work of many branches and projects, not only this branch.
Find its tickets: read the release notes and the commits since the release before it. Then correct each wrong status, and each doc that is now wrong.
A project update was just made. Post one only for a project in this release that has none.
Use the keep-it-linear update skill for each change.
```

### 5. Work becomes blocked
The first line is from the start reminder. The second part comes after the status "Blocked".

```text
Update Linear when you finish something notable or when a decision is made. When a project becomes blocked, post a project update. Use the keep-it-linear update skill for each change.
[save_issue {"id":"ENG-12","state":"Blocked"}]
keep-it-linear: ENG-12 is blocked. If this holds up its project, post a project update: what blocks, and what is needed.
Use the keep-it-linear update skill for each change.
```

### 6. Nothing to say
A draft, a release that failed (the tag exists), a change of the notes, a merge on a branch that needs no ticket, and a release in a repo with no setup.

```text
$ gh release create v1.4.0 --draft
(no reminder)

$ gh release create v1.4.0
(no reminder)

$ gh release edit v1.4.0 --notes new
(no reminder)

branch "chore"
  needs no ticket: no reminders, except after a release
$ gh pr merge 7
(no reminder)

$ gh release create v1.4.0
(no reminder)
```

## Evidence
- Tests: all 91 tests of `tests/run.sh` pass on a Mac. On GitHub, the tests pass on macOS and Ubuntu, and lint passes.
- Scenes: a script sent hook JSON to `hooks/post-tool.sh` and `hooks/session-start.sh` in temporary repos. No command reached GitHub or Linear.
- Real sessions: Claude Code (haiku) and Codex 0.169 each ran the command of scene 1 with a fake `gh`, on the final code. Both showed the same text as scene 1.
- Not tried: the merge and "Blocked" reminders in a real session, and a write to a real Linear project.

## Differences from the concept
- Scenes 3 and 5: the reminder also has the line "Use the keep-it-linear update skill for each change.", as each reminder had before. The concept left it out.
- Not in a scene: a possible release in the same command as a push or a merge gives both texts in one reminder, so that the text for the ticket is not lost.
- Not in a scene: for a branch that needs no ticket, the command now says "no reminders, except after a release". The spec asks for that release reminder.
