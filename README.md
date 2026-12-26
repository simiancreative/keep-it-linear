# keep-it-linear

Your coding agent does the work and forgets Linear. Statuses become wrong, and feature docs become old.

keep-it-linear is a plugin for Claude Code and Codex. It reminds the agent at the right moment, and a skill says how to do the update. The agent makes each change through the Linear connection that you already have. There is no API key, no server, and no sync.

## What you see

```text
Claude  The burst limit works, and the tests pass. Committed.

▸ keep-it-linear: Linear does not have this work yet.
▸   project  API platform (default)
▸   doc      Rate limits
▸   ticket   ENG-12    last Linear update: 2 hours ago
▸   work     2 commits since the last update
▸ Judge what is needed: a status, a comment, a doc or project update, a new
▸ ticket. If nothing is needed, say why in one line. This reminder comes once.

Claude  I updated Linear:
          ENG-12        comment: burst limit done, dashboard not started
          Rate limits   the section "Limits for each key" now has the burst limit
```

## The reminders

| Moment | What the agent gets |
|---|---|
| A session starts | The project, the doc and the ticket of this branch, and what Linear does not have yet |
| A push, a new branch, or a pull request that opens, becomes ready, merges or closes | One reminder to judge what Linear needs |
| A release: `gh release create`, a draft that you publish, a push of a version tag, or a production deploy with `gh workflow run` | One reminder to find the tickets in the release, and to update them, their docs and their projects |
| A ticket gets a "Blocked" status | One reminder to post a project update if the block holds up the project |
| A turn ends with new commits | One reminder, once for each piece of work |

A merge and a release also ask plainly for a project update. They do not ask again in the hour after the agent wrote one.

A question, research, a rebase, or a turn that already updated Linear gives no reminder. A repo that you did not set up gives no reminder at all.

The agent changes statuses, comments, existing docs and project updates, and tells you. It asks before it makes a ticket, a doc or a project.

## Install

You need `git`, `jq`, and Linear connected to your agent ([the Linear MCP server](https://linear.app/docs/mcp)). The reminders for pull requests and releases need the GitHub CLI, `gh`. A push of a version tag needs only `git`.

**Claude Code**

```text
/plugin marketplace add simiancreative/keep-it-linear
/plugin install keep-it-linear@keep-it-linear
```

**Codex**

```bash
codex plugin marketplace add simiancreative/keep-it-linear
codex plugin add keep-it-linear@keep-it-linear
```

Then open `/hooks` in Codex and trust the three hooks of keep-it-linear. **Codex skips the hooks until you trust them, and again after each update that changes them.**

## Set up a repo

Ask the agent, in the repo:

> Set up keep-it-linear here.

It shows your Linear projects and docs, and you choose the ones for this repo. A project can have many docs. A branch can use another project or doc: say so, and the agent links only that branch.

A branch name with a ticket ID, such as `eng-12-rate-limit`, gives the ticket with no question.

## Privacy

- The setup and the records are in the git folder of the repo (`.git/keep-it-linear/`). Git never commits them.
- A team can share one setup in a committed file, `.keep-it-linear.json`. The agent makes it only when you ask, because each reader of the repo then sees the names and links of the projects and docs.
- The agent is told to write only the ticket ID in commits, branch names and pull requests.
- The hooks open no network connection.

## Stop the reminders

- For one session: tell the agent that you want no more Linear reminders.
- For one branch: tell the agent that this branch needs no ticket. A release still gives a reminder, because it holds the work of other branches.
- For one repo: delete `.git/keep-it-linear/config.json`.

## Limits

- A hook cannot see a merge on github.com. The next session on that branch tells the agent to check the open pull request.
- A hook cannot see a release that a person publishes on github.com, a merge that deploys by itself, or a deploy with another tool.
- When a workflow named for a release or a deploy does not say where it deploys, the reminder asks the agent to judge. In the hour after a release, a workflow gives no second reminder.
- A hook cannot see a decision in the conversation. The start reminder and the skill tell the agent to record it.
- The plugin finds Linear by the name of the connection. The name must have "linear" in it.

## Work on the plugin

```bash
tests/run.sh          # all tests
tests/run.sh push     # the tests with "push" in the name
claude --plugin-dir . # try it in Claude Code
```

`hooks/claude.json` and `hooks/codex.json` are the only files that belong to one harness. Both call the same scripts in `hooks/`, which use `lib/common.sh`.
