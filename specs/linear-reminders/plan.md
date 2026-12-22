# Plan: Reminders that keep Linear up to date

## Approach

**The shape.** The plugin has the structure of `simiancreative/stillman`: `hooks/claude.json` and `hooks/codex.json` are thin, and both call the same scripts. The scripts are bash 3.2 (the macOS version) with `jq` and `git`. No script opens a network connection.

| Part | File | Job |
|---|---|---|
| Start hook | `hooks/session-start.sh` | Gives the branch link, the projects and docs, and what Linear does not have |
| Tool hook | `hooks/post-tool.sh` | Sees Linear writes, pushes, pull request events and branch changes |
| End hook | `hooks/stop.sh` | Asks once when there are new commits |
| Core | `lib/common.sh` | Config, record, session file, lock, commit list, reminder texts |
| Command | `bin/keep-it-linear` | `config`, `link`, `status`, `mute`, for the agent |
| Skills | `skills/setup/SKILL.md`, `skills/update/SKILL.md` | How to set up a repo, and how to update Linear |

**Where the state is.** All files are in `<git common dir>/keep-it-linear/`, so all worktrees share them and git never commits them:
- `config.json`: the repo config. `.keep-it-linear.json` in the repo root is the optional committed file. The private one wins.
- `branches/<encoded branch>.json`: the Linear record.
- `sessions/<session id>.json`: the start time, the last branch of each folder, and the "mute" mark. The start hook deletes session files older than 14 days.

**How the plugin knows that Linear is behind.** The record holds the patch IDs of the commits (`git patch-id --stable`), not their hashes. A rebase changes the hash and keeps the patch ID, so a rebase is not new work. The list of a branch is its commits without merges and without the commits of the default branch (local and `origin`). On the default branch itself, the list is the user's own last 50 commits.
- `synced`: the commits that existed at the last Linear write.
- `reminded`: the commits that already had a reminder.
- A new record puts each commit from before the session start into `synced`. So old work gives no reminder.
- The end hook asks when a commit is in neither list and is not older than the session.

**How the tool hook sees events.**
- A push: the remote-tracking ref of the branch moved and is equal to HEAD. This looks at the state and not at the command, so a wrapper around `git push` works too, and a failed push gives nothing.
- A branch change: the branch of the folder is different from the last one in the session file.
- A pull request event: `gh pr create|ready|merge|close|reopen` in the command. `create` counts only when the output has a pull request URL.
- A Linear write: the tool name has "linear", and its last part is a write to an issue, a document, a comment, a project or a status update. Both name styles count (`save_issue` and `UpdateIssue`). A write that names a different ticket ID does not count.
- The folder is the `cd` or `git -C` path in the command, else the `cwd` of the hook. So work in a worktree goes to the correct branch.

**Never a loop.** The end hook writes `reminded` before it prints, and it prints nothing when `stop_hook_active` is true. Each hook ends with status 0 for each error.

**Subagents.** A hook call with an `agent_id` updates the record and prints nothing. The end of the main turn gives the reminder.

**Untrusted text.** A committed config comes from the repo. The core removes control characters, limits the length of names, and accepts only `https://linear.app/` links before it puts them in a reminder.

## Repos
| Repo | Why it changes | Merge order |
|---|---|---|
| keep-it-linear | The whole plugin | 1 |

## Steps
1. keep-it-linear: the core, `lib/common.sh`, and the command `bin/keep-it-linear` (`config set|show`, `link`, `status`, `mute`), with the test runner `tests/run.sh`. Covers R1, R2, R7, R8.
2. keep-it-linear: `hooks/session-start.sh` and its tests. Covers R1, R2, R7, R8.
3. keep-it-linear: `hooks/post-tool.sh` and its tests. Covers R3, R5, R7.
4. keep-it-linear: `hooks/stop.sh` and its tests. Covers R4, R7.
5. keep-it-linear: the skills `setup` and `update`. Covers R1, R4, R6, R8.
6. keep-it-linear: the plugin files `.claude-plugin/plugin.json`, `.claude-plugin/marketplace.json`, `.codex-plugin/plugin.json`, `hooks/claude.json`, `hooks/codex.json`, and the CI workflow `.github/workflows/test.yml` (tests on macOS and Linux, `shellcheck`). Covers R9.
7. keep-it-linear: `README.md`: install, setup, the reminders, privacy, trust in Codex, limits. Covers R8, R9.
8. keep-it-linear: the proof: real sessions in Claude Code and Codex, in a test repo in the scratch folder, with a new Linear project "keep-it-linear test". Write what happened in the pull request, with no private Linear content. Correct what the sessions show. Covers R9.

## Tests
`tests/run.sh` makes temporary git repos with a local bare remote, sends hook JSON to the scripts, and reads the output. "Hook test" below means a case in it. "Real session" means step 8.

- R1.S1: hook test: all three hooks print nothing and make no folder in `.git`.
- R1.S2: real session: the setup skill in Claude Code. Command test: `config set` saves and shows the config, and refuses bad JSON.
- R1.S3: hook test: the start text names the project and three docs.
- R1.S4: command test: `git status --porcelain` is empty after `config set`; `--committed` makes the file and prints the warning.
- R2.S1: hook test: the start text for the sources startup, resume and compact has the three names and the time.
- R2.S2: hook test: `eng-12-rate-limit` gives ENG-12; `utf-8-fix` gives no ticket.
- R2.S3: hook test: the text for a branch with no ticket.
- R2.S4: command test: `link --project` changes one record; the config and a second branch stay the same.
- R2.S5: hook test: a second session names the commits that Linear does not have, and the open pull request.
- R3.S1: hook test: `gh pr create` with a URL in the output. Real session.
- R3.S2: hook test: `gh pr merge` and `gh pr close`, also when `gh` deleted the branch and switched to main.
- R3.S3: hook test: no text at the end of the turn after a pull request reminder. The text and the skill say to read first.
- R3.S4: hook test: a failed `gh pr create` and a rejected push.
- R3.S5: hook test: `git switch -c` gives one text, and a second command gives none.
- R3.S6: hook test: a push gives one text; a push with `gh pr create` in one command gives one text.
- R4.S1: hook test: a commit gives `decision: block` with the ticket, the doc and the count. Real session.
- R4.S2: hook test: a commit, a Linear write, then no text.
- R4.S3: hook test: `stop_hook_active` true gives no text, and a second end gives no text.
- R4.S4: hook test: no commit gives no text; a commit that had a push reminder gives no text. Real session with only a question.
- R4.S5: hook test: a rebase on main and a merge from main give no text.
- R4.S6: hook test: a branch with old commits gives no text.
- R4.S7: hook test: the start text has the rule about decisions. Read the skill text.
- R5.S1: hook test: `save_issue`, `save_comment`, `save_document` set the time and `synced`.
- R5.S2: hook test: `get_issue` and an error response change nothing.
- R5.S3: hook test: `mcp__claude_ai_Linear__save_issue`, `mcp__linear__save_issue`, `mcp__plugin_x_linear__update_issue` and `UpdateIssue` count.
- R6.S1: read the skill text in the review; the real session shows a doc update.
- R6.S2: real session: the test doc has a text from the user, and it stays the same.
- R6.S3: real session: the agent reads the statuses of the team.
- R6.S4: read the skill text in the review.
- R6.S5: real session: the agent searches before it proposes a ticket.
- R7.S1: hook test: each text has the "mute" command, and a muted session gets no text; the next session names the commits. Real session with no Linear tools.
- R7.S2: hook test: no `jq`, a damaged record, a damaged config, no git repo, a detached HEAD: status 0 and no text.
- R7.S3: command test: `mute` stops all three hooks for one session only.
- R8.S1: hook test: the start text has the rule about ticket IDs. Read the skill text.
- R8.S2: hook test: a worktree reads the config of the main checkout and has its own record.
- R9.S1: the hook tests run with the payload of each harness; a test checks that both hook files name the same scripts and events.
- R9.S2: read the README.
- R9.S3: real sessions in both harnesses.

## Risks
- **The real payloads can be different from the docs**, mostly the output of a failed command in Codex. Step 8 records real payloads, and the tests then use their shape.
- **The Codex sandbox can protect the `.git` folder.** Then `link`, `mute` and `config set` need an approval, as `git commit` does. Step 8 tests this, and the README says it.
- **A Linear connection with a name that has no "linear" in it is not visible.** The README says so.
- **Two hooks can write one record at the same time.** A lock folder and an atomic rename protect it. A hook waits at most two seconds.
- **A large branch makes the commit list slow.** The list stops at 200 commits.
- **Codex has no Linear connection yet.** The user must sign in once, in step 8.
