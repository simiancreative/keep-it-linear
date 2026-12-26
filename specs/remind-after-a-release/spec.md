# Remind after a release, and ask for a project update

The plugin sees a push and a pull request, but it does not see a release, so Linear does not say what shipped. A project update is only one option in a list, so the agent often skips it. After this change, a release gives one reminder for all the work in it, and a merge, a release or a blocked project gives a plain request for a project update.

## Repos
- keep-it-linear (home): the hooks, the update skill, the tests and the README (`hooks/post-tool.sh` has no release event; `skills/update/SKILL.md` names a project update only in a list).

## Terms
- **Release event**: a command of the agent that publishes a release or starts a production deploy, and that worked.
- **Project update**: the post on a Linear project that says its health, what changed and what is next.
- **Repo config**, **branch link** and **reminder**: as in `specs/linear-reminders/spec.md`.

## What the research found
The past agent sessions on one Mac show which release commands agents run.

| Signal | Reliable? | Why |
|---|---|---|
| `gh release create`, not a draft | Yes | The command says it. The output has the link of the release |
| `gh release edit <tag> --draft=false` | Yes | The usual way to publish a prepared draft. The output has the link |
| `gh workflow run` with an input `prod` or `production` | Yes | The input names the target |
| `gh workflow run` of a workflow named for a release or a deploy, with no target | Partly | It can be a production deploy or a test. The agent must judge |
| `git push` of a version tag, such as `v1.4.0` | Yes, for a version tag | The most frequent signal. In many repos the tag starts the release |
| A merge that deploys by itself, or a release that a person publishes on github.com | No | No command of the agent shows it |

A release command often names its repo with `-R owner/name` and runs in another folder.

## Scope

### In scope
- A reminder after a release event, in Claude Code and in Codex.
- A plain request for a project update after a merge, after a release and when work becomes blocked.
- No second request just after a project update.
- The update skill: how to update Linear after a release, and when and how to write a project update.
- The README: the new reminder and its limits.

### Out of scope
- A call to GitHub or Linear from a hook. The agent finds the work in the release.
- A release that no command of the agent shows.
- Other deploy tools, such as `npm publish`, `wrangler deploy` or `terraform apply`.
- Linear's own release feature.
- A new plugin version. Ross decides that after the review.

## Requirements

### R1 A release event gives one reminder
When the agent publishes a release or starts a production deploy, it gets one short reminder to update Linear.

#### R1.S1 Publish a new release
- Given a repo with a repo config
- When the agent runs `gh release create v1.4.0 --generate-notes` and it works
- Then the agent gets one reminder that names v1.4.0

#### R1.S2 Publish a draft
- Given a repo with a repo config and a draft release v1.4.0
- When the agent runs `gh release edit v1.4.0 --draft=false` and it works
- Then the agent gets one reminder that names v1.4.0

#### R1.S3 Start a production deploy
- Given a repo with a repo config
- When the agent runs `gh workflow run deploy.yml -f environment=production` and it works
- Then the agent gets one reminder that names the workflow deploy.yml

#### R1.S4 A workflow that can be a release
- Given a repo with a repo config
- When the agent runs `gh workflow run release.yml -f platform=android`, which names no target environment
- Then the reminder says that this can be a release, and tells the agent to ignore it if it is not

#### R1.S5 Push a version tag
- Given a repo with a repo config
- When the agent runs `git push origin v1.4.0` and it works
- Then the agent gets one reminder that names v1.4.0

#### R1.S6 The same release again
- Given the agent had a reminder for v1.4.0 in this session
- When the agent runs another release command for v1.4.0
- Then there is no second reminder

#### R1.S7 The release of a repo in another folder
- Given the agent worked in a set-up repo in this session
- When the agent runs `gh release edit v1.4.0 --draft=false -R owner/name` for that repo from another folder
- Then the agent gets the reminder with the names of that repo

### R2 Other commands stay silent
A command that ships nothing gives no release reminder.

#### R2.S1 Not a release
- Given a repo with a repo config
- When the agent makes a draft release, edits only the notes, deletes a tag, uses `--help` or `--dry-run`, or only reads releases
- Then there is no release reminder

#### R2.S2 A failed release
- Given a repo with a repo config
- When a release command fails
- Then there is no release reminder

#### R2.S3 A deploy to a test environment
- Given a repo with a repo config
- When the agent runs `gh workflow run deploy.yml -f environment=dev`, or runs a workflow that is not named for a release or a deploy
- Then there is no release reminder

#### R2.S4 A repo with no setup
- Given a repo with no repo config
- When the agent publishes a release
- Then there is no text and no new file

#### R2.S5 A release of another repo
- Given a session in a set-up repo
- When the agent publishes a release of a repo that is not set up
- Then there is no reminder

### R3 The release reminder is about the release, not the branch
A release holds the work of many branches and projects.

#### R3.S1 Many projects and no default
- Given a repo config with 28 projects and no default project
- And a release with work from 3 tickets in several projects
- When the agent publishes the release
- Then the reminder tells the agent to find each ticket in the release, from the release notes and the commits since the release before it
- And it asks for the status of each ticket, the docs that the release made wrong, and a project update
- And it does not list the 28 projects

#### R3.S2 The current branch has a ticket
- Given the current branch belongs to ENG-12
- When the agent publishes a release
- Then the reminder does not say that the release belongs to ENG-12

#### R3.S3 The current branch needs no ticket
- Given the current branch is linked as "needs no ticket"
- When the agent publishes a release
- Then the agent still gets the release reminder

#### R3.S4 Short
- Given any repo config
- When a release reminder comes
- Then it has at most 6 lines before the last line about no Linear tools

### R4 A merge, a release or a blocked project asks for a project update
The reminder asks for the update plainly, and the agent keeps its judgment.

#### R4.S1 A merge
- Given a branch that belongs to ENG-12
- When its pull request merges
- Then the reminder has a separate line that asks for a project update, and says to skip it for a chore

#### R4.S2 A release
- Given a repo with a repo config
- When a release reminder comes
- Then it has a separate line that asks for a project update for the projects in the release

#### R4.S3 The agent marks a ticket as blocked
- Given a set-up repo
- When the agent sets a ticket to a status whose name contains "Blocked"
- Then the agent gets one reminder to post a project update if the block holds up the project: what blocks, and what is needed

#### R4.S4 A block that no hook can see
- Given a session in a set-up repo
- When the session starts
- Then the start reminder tells the agent to post a project update when a project becomes blocked

#### R4.S5 Work that needs no ticket
- Given a branch that is linked as "needs no ticket"
- When its pull request merges
- Then there is no reminder

#### R4.S6 A merge with no ticket
- Given a branch with no ticket and no link
- When its pull request merges
- Then the reminder is as today, with no separate line for a project update

#### R4.S7 Other moments
- Given a branch that belongs to ENG-12
- When the agent pushes, opens a pull request or ends a turn
- Then the reminder is as today: a project update is one option

### R5 No second request for an update that was just made
A project update that the agent just wrote stops the next request.

#### R5.S1 An update before the merge
- Given the agent wrote a project update for the project of ENG-12 in the last hour
- When the pull request of ENG-12 merges
- Then the reminder does not ask for a project update

#### R5.S2 A release after an update
- Given the agent wrote a project update in the last hour
- When a release reminder comes
- Then it says that a project update was just made, and asks only for projects in the release that have none

#### R5.S3 A failed update
- Given a project update that Linear refused
- When the pull request merges
- Then the reminder asks for the project update

#### R5.S4 A different project
- Given the agent wrote an update for another project
- When the pull request of ENG-12 merges
- Then the reminder asks for the project update

### R6 The skill says how
The update skill has the steps for a release and for a project update.

#### R6.S1 After a release
- Given a release reminder
- When the agent reads the update skill
- Then it finds how to list the tickets of the release, group them by project, and correct the statuses, the docs and the project updates

#### R6.S2 Write a project update
- Given a request for a project update
- When the agent reads the update skill
- Then it finds when to write one, when not to, to read the last update first, and what to write: the health, what changed, what is next, and what blocks

### R7 The two harnesses act the same
#### R7.S1 Codex
- Given the plugin in Codex, with trusted hooks
- When the agent publishes a release or merges a pull request
- Then it gets the same text as in Claude Code

## Edge cases
- One command merges a pull request and publishes a release: one reminder, for the release. The record still says that the pull request merged.
- One command publishes a release and starts its deploy: one reminder.
- A subagent publishes a release: the main agent gets the text at the end of the turn, as for a pull request.
- A muted session: no reminder.
- A release command in a quoted text, a heredoc or a comment: no reminder.
- A tag that is not a version, such as `backup-1`: no reminder.
- Linear gives a status only as an ID: the hook cannot see "Blocked". The start reminder and the skill cover it.
- Linear gives the project of an update only as an ID that the hook does not know: the update counts for the project of the branch, so there is no second request.
