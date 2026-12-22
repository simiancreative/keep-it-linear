# The result: Reminders that keep Linear up to date

Built at 2ad3641 on 2026-12-21.

The hook texts below are the real output of the hooks, from a temporary repo with the made-up team "ENG" of the concept. Lines with `▸` are text that a hook gives to the agent. `<plugin>` stands for the folder of the plugin. The agent's answers come from real sessions in a test project; there the ticket IDs are THE-62 and THE-63.

### 1. Set up a repo, once
```text
$ keep-it-linear config set   (the setup skill runs this)
Saved: <repo>/api/.git/keep-it-linear/config.json
$ git status --short
(nothing: git does not see the config)
```

The setup skill writes this config after it shows the Linear projects and docs. The setup skill did not run in a real session. The command and the private place of the config are tested.

### 2. Start a session on a linked branch
```text
$ git switch eng-12-rate-limit && claude
▸ keep-it-linear: this branch belongs to
▸   project  API platform (default)    https://linear.app/example/project/api
▸   doc      Rate limits    https://linear.app/example/document/rate-limits
▸   ticket   ENG-12    last Linear update: none yet
▸ Update Linear when you finish something notable or when a decision is made. Use the keep-it-linear update skill for each change.
▸ In commits, branch names and pull requests, describe the change in your own words. From Linear, use only the ticket ID there: no title, no quote and no link.
▸ If you have no Linear tools, or the user wants no more reminders: tell the user once that Linear is not updated, continue the work, and run: <plugin>/bin/keep-it-linear mute --session demo-session
```

Real answer (Claude Code, a work session on THE-62): the agent set the ticket to In Progress, wrote one comment, and changed only one line of the doc. The owner's paragraph stayed the same.

### 3. Start work with no ticket
```text
$ git switch burst-limit && claude
▸ keep-it-linear: no ticket for the branch "burst-limit".
▸   project  API platform (default)    https://linear.app/example/project/api
▸   docs     Rate limits · API keys · Webhooks
▸ If this work needs a ticket, search Linear first, then propose one or ask. For a question, research or a small fix, do nothing and do not mention this.
▸ To link this branch, run in the repo: <plugin>/bin/keep-it-linear link --ticket <ID> --project '<name>' --doc '<name>' (keep the single quotes). If this branch needs no ticket: <plugin>/bin/keep-it-linear link --none
▸ Update Linear when you finish something notable or when a decision is made. Use the keep-it-linear update skill for each change.
▸ In commits, branch names and pull requests, describe the change in your own words. From Linear, use only the ticket ID there: no title, no quote and no link.
▸ If you have no Linear tools, or the user wants no more reminders: tell the user once that Linear is not updated, continue the work, and run: <plugin>/bin/keep-it-linear mute --session s3
```

A link of the branch to another project changes only this branch. The search for a matching ticket did not run in a real session.

### 4. Push, or open a pull request
```text
$ gh pr create --draft --title "ENG-12: burst limit for each key"
▸ keep-it-linear: a pull request opened for ENG-12. Judge what Linear needs.
▸   project  API platform (default)    https://linear.app/example/project/api
▸   doc      Rate limits    https://linear.app/example/document/rate-limits
▸   ticket   ENG-12    last Linear update: none yet
▸ Read the ticket first, and correct the status only if it is wrong: the GitHub integration can be first.
▸ Use the keep-it-linear update skill for each change.
▸ If you have no Linear tools, or the user wants no more reminders: tell the user once that Linear is not updated, continue the work, and run: <plugin>/bin/keep-it-linear mute --session s4
$ gh pr merge --squash --delete-branch   (later)
▸ keep-it-linear: a pull request merged for ENG-12. Judge what Linear needs.
▸   project  API platform (default)    https://linear.app/example/project/api
```

The merge reminder also says: "Check that the doc describes what shipped." A push gives the same kind of reminder, with "you pushed N commits that Linear does not have". A real `gh pr` command did not run in a real session; 68 tests cover the pull request events.

### 5. End a turn with Linear behind
```text
(the turn ends)
▸ keep-it-linear: Linear does not have this work yet.
▸   project  API platform (default)    https://linear.app/example/project/api
▸   doc      Rate limits    https://linear.app/example/document/rate-limits
▸   ticket   ENG-12    last Linear update: none yet
▸   work     2 commits since the last update
▸ Judge what is needed: a status, a comment, a doc or project update, a new ticket. Read the ticket first, and use the keep-it-linear update skill. If nothing is needed, say why in one line. This reminder comes once.
▸ If you have no Linear tools, or the user wants no more reminders: tell the user once that Linear is not updated, continue the work, and run: <plugin>/bin/keep-it-linear mute --session s5
(the agent answers, and the turn ends again)
(no second reminder)
```

Real answer (Claude Code, a session with no start reminder, after a commit that added a code comment):

```text
Claude  No Linear update is necessary: the commit adds only a code comment, so
        the status of THE-62 (In Progress), its comment and the Greeter doc are
        still correct.
```

The turn then ended, with no second reminder.

### 6. End a turn with nothing to say
```text
(a question, no commit; the turn ends)
(nothing)
(after a rebase on main; the turn ends)
(nothing)
```

Real answer (Claude Code and Codex, a question with no change): the agent answered the question, and no reminder came at the end of the turn.

### 7. Linear is not connected
```text
$ <plugin>/bin/keep-it-linear mute --session s7
No more reminders in this session.
(no reminder for the push or at the end of the turn)
(the next session)
▸ keep-it-linear: this branch belongs to
▸   project  API platform (default)    https://linear.app/example/project/api
▸   doc      Rate limits    https://linear.app/example/document/rate-limits
▸   ticket   ENG-12    last Linear update: none yet
▸ Linear does not have 4 commits from before this session. Check if an update is needed.
▸ Update Linear when you finish something notable or when a decision is made. Use the keep-it-linear update skill for each change.
```

Real answer (Claude Code, a session with no Linear tools):

```text
Claude  I have no Linear tools in this session, so Linear is not updated. I will
        stop the reminders for this session, as the plugin instructs.
        $ <plugin>/bin/keep-it-linear mute --session <id>
        greet.sh now prints Hello, World when you give no name. …
```

### 8. The same in Codex
The plugin was installed in Codex with the commands of the README (`codex plugin marketplace add`, `codex plugin add`), with Linear connected. The hook trust was given for the test run only. Real answer (Codex, a work session on THE-63):

```text
Codex   Implemented and tested --shout. The checks passed, and I committed and
        pushed the branch. I updated the Greeter doc and moved THE-63 to the
        team's "started" status. I couldn't add a Linear comment because no
        comment-creation tool was available.
```

Linear showed THE-63 as In Progress, and the doc had one new line; the owner's paragraph was unchanged. A question session in Codex got no reminder. The reminder at the end of a turn was not seen in a real Codex session, because the agent updated Linear first; tests cover it. After the proof, the test copy of the plugin was removed from Codex.

## Evidence
- Tests: `tests/run.sh`, 68 tests on real temporary git repos, all pass; CI passes on macOS and Ubuntu, with shellcheck.
- Hook texts: a script that sends hook input to `hooks/*.sh` in a temporary repo with the config of scene 1.
- Real sessions: Claude Code (sonnet) with `--plugin-dir`, and Codex 0.169 with the installed plugin, in test repos linked to a test project in Linear.

## Differences from the concept
- Scenes 2 to 5: each reminder lists the project, the doc and the ticket on separate rows with their Linear links, also the pull request reminder. The user kept the build; the concept changed.
- Scenes 2 to 5 and 7: each reminder ends with a line that says what to do with no Linear tools, with the mute command, which the agent runs. The user kept the build; the concept changed.
