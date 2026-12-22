# Reminders that keep Linear up to date

A coding agent does the work and forgets Linear, so statuses become wrong and feature docs become old. This plugin gives the agent a short reminder at the right moment, and a skill that says how to do the update. It works in Claude Code and Codex, from one repo, with no API key and no server.

## Repos
- keep-it-linear (home): the whole plugin: the hooks, the shared scripts, the skills, the tests and the README (`README.md` is the only product file today).
- stillman: no change. It is the model for the structure (`hooks/claude.json`, `hooks/codex.json`, shared scripts).

## Terms
- **Repo config**: the Linear projects and feature docs that a repo uses, with the defaults.
- **Branch link**: the project, the feature doc and the ticket of one branch.
- **Linear record**: a small local file for each branch. It holds the branch link, the last Linear update, and the work since then.
- **Reminder**: a text that a hook gives to the agent. A hook never calls Linear.

## Scope

### In scope
- A plugin for Claude Code and Codex, with one hook file for each harness and shared scripts.
- Three reminders: at the start of a session, at a key moment (a push or a pull request event), and at the end of a turn.
- A setup skill, which makes the repo config with the user.
- An update skill: docs, statuses and tickets.
- A small command that the agent uses to link a branch, to show the record, and to stop the reminders for a session.
- A README: install, setup, privacy, and how to trust the hooks in Codex.
- The proof: one real session in Claude Code and one in Codex, and one session that gets no reminder.

### Out of scope
- A sync service, an API key, a server, or a call to Linear or GitHub from a hook.
- Harnesses other than Claude Code and Codex.
- Any dependency on Spec Studio.
- Changes to the Linear GitHub integration or to the settings of a Linear team.
- A public release or a marketplace listing.

## Requirements

### R1 Only a repo that the user set up gets reminders
The user chooses the projects and the docs of a repo. A repo with no config stays silent.

#### R1.S1 A repo with no config
- Given a repo with no repo config
- When a session starts, the agent commits, and the turn ends
- Then the plugin gives no reminder and writes no file

#### R1.S2 Set up a repo
- Given a repo with no repo config and a connected Linear
- When the user asks the agent to set up keep-it-linear
- Then the agent shows the projects and docs that exist in Linear, and the user chooses the ones for this repo and the defaults
- And the agent saves the repo config and shows it

#### R1.S3 A project with many docs
- Given a repo config with one project and three feature docs
- When a session starts on a branch with no link
- Then the reminder names the project and the three docs, so that the agent can choose or ask

#### R1.S4 The config stays private
- Given a repo that the user sets up
- When the setup ends
- Then the config is in the repo's git folder, and `git status` shows no new file
- And a committed config file is made only when the user asks for one, after a warning that it shows the project and doc names

### R2 At the start of a session, the agent knows the branch link
The start reminder names the project, the feature doc and the ticket of the branch.

#### R2.S1 A linked branch
- Given a branch with a project, a doc and a ticket
- When a session starts, resumes, or continues after a compaction
- Then the agent gets the three names and links, and the time of the last Linear update

#### R2.S2 The branch name has the ticket
- Given a repo config with the team key ENG, and the branch `eng-12-rate-limit` with no link
- When a session starts
- Then the reminder names ENG-12 as the ticket
- And a branch such as `utf-8-fix` gives no ticket

#### R2.S3 No ticket
- Given a branch with no link and no ticket in its name
- When a session starts
- Then the reminder tells the agent to propose or ask for a ticket only if the work needs one, and to say nothing for a question or research

#### R2.S4 One piece of work uses another project or doc
- Given a repo config with a default project
- When the user says that this branch belongs to another project or doc
- Then the agent links the branch to it, and each later reminder on this branch names it
- And the repo config and the other branches do not change

#### R2.S5 Linear was left behind
- Given a branch whose last session ended with commits after the last Linear update, or with an open pull request
- When a new session starts on it
- Then the reminder says so, and tells the agent to check whether the pull request merged

### R3 A key moment gives a reminder at once
Key moments are a push to the remote, a new branch, and a pull request that opens, becomes ready, merges or closes. The agent judges what Linear needs: a status, a comment, a doc update, a project update, a new ticket, or nothing.

#### R3.S1 A pull request opens
- Given a linked branch
- When the agent opens a pull request with `gh`
- Then the agent gets a reminder to check the ticket's status and to correct it if it is wrong

#### R3.S2 A pull request merges or closes
- Given a linked branch with an open pull request
- When the agent merges or closes it with `gh`
- Then the agent gets a reminder to check the status, and to check that the doc describes what shipped

#### R3.S3 The Linear GitHub integration was first
- Given a team where the integration moves the ticket when a pull request opens
- When the agent follows the reminder
- Then the agent reads the ticket first, sees the correct status, and does not write it again
- And the end of the turn gives no second reminder for that pull request

#### R3.S4 The command failed
- Given a linked branch
- When `git push` or `gh pr create` fails
- Then the agent gets no reminder

#### R3.S5 A new branch in a session
- Given a set-up repo
- When the agent makes a new branch or switches to one with no link
- Then the agent gets one reminder to link it, or to say nothing if the work needs no ticket

#### R3.S6 A push
- Given a linked branch with commits that Linear does not have
- When the agent pushes them
- Then the agent gets one reminder to judge what Linear needs
- And a push and a new pull request in one command give one reminder, not two

### R4 At the end of a turn, one reminder when Linear is behind
The agent updates Linear when it finished something notable or when a new decision was made. The hook is the safety net: it compares the commits on the branch with the Linear record, and reminds once for each piece of new work.

#### R4.S1 Work and no update
- Given a turn with new commits, and no reminder for them yet
- When the turn ends with no Linear update after those commits
- Then the agent continues once, with a reminder that names the ticket, the doc and the new commits
- And the agent judges: it updates Linear, or says in one line why no update is needed

#### R4.S2 Linear is up to date
- Given a turn with commits and then a Linear update
- When the turn ends
- Then there is no reminder

#### R4.S3 Never a loop
- Given a turn that already continued because of a reminder
- When it ends again, with or without a Linear update
- Then the turn ends, and there is no second reminder for the same work

#### R4.S4 No nagging
- Given a turn with no new commit, for example a question or research
- When the turn ends
- Then the hook gives no reminder
- And commits that already had a reminder at a push get no second one

#### R4.S5 Commits that are not new work
- Given a branch that only merged or rebased on the main branch
- When the turn ends
- Then there is no reminder

#### R4.S6 Old commits
- Given a branch with commits from before the plugin, or from an earlier session
- When a turn with no new commit ends
- Then there is no reminder

#### R4.S7 A new decision with no commit
- Given a linked branch, and a turn in which the user and the agent make a decision that changes the feature
- When the agent wraps the turn
- Then the agent records the decision in the ticket or the doc, because the start reminder and the skill tell it to
- And no hook checks this, because a hook cannot see a decision

### R5 The plugin sees each Linear update, with any Linear connection
A hook sees the agent's Linear tool calls and writes the time in the Linear record.

#### R5.S1 A write
- Given a linked branch that is behind
- When a Linear tool call changes a ticket, a doc or a comment and succeeds
- Then the record shows Linear as up to date for the work until then

#### R5.S2 A read or a failed call
- Given a linked branch with new commits
- When the agent only reads from Linear, or a write fails
- Then the record still shows the commits as not in Linear

#### R5.S3 Different connection names
- Given a Linear connection from claude.ai, from a plugin or from the user's own config
- When the agent writes through it
- Then the plugin sees the write

### R6 The skill says how to update Linear
The update skill gives the rules for docs, statuses and tickets.

#### R6.S1 Which work needs a doc
- Given a finished piece of work
- When the agent reads the skill
- Then the skill says that a behavior that a person uses or depends on needs a feature doc, and that a small fix, a refactor or a dependency update does not

#### R6.S2 A doc update is not a rewrite
- Given a feature doc with text from the user
- When the work changes one behavior
- Then the agent changes only what its work made wrong, and the other text stays as it was

#### R6.S3 The team's own statuses
- Given a team with the statuses "Building" and "Checking"
- When a pull request opens
- Then the agent reads the team's statuses and chooses the one that means "in review"
- And it does not guess a name

#### R6.S4 Blocked or dropped
- Given work that stops because of something outside the branch, or work that the user drops
- When the agent updates the ticket
- Then it sets the status that matches, or adds a comment with the reason when the team has no such status

#### R6.S5 Search before a new ticket
- Given work with no ticket
- When the agent decides that a ticket is needed
- Then it searches the project first, and uses a matching ticket when one exists
- And it asks the user before it makes a new ticket, doc or project

### R7 The plugin never blocks the work
#### R7.S1 Linear is not connected
- Given a session with no Linear tools
- When the first reminder comes
- Then the agent tells the user once that Linear is not connected, and continues the work
- And no other reminder comes in that session
- And the next session starts with the work that Linear does not have yet

#### R7.S2 A hook cannot do its job
- Given a missing tool, a damaged record, a folder that is not a git repo, or a detached HEAD
- When a hook runs
- Then it ends with no error and no reminder, and the session continues

#### R7.S3 The user stops the reminders
- Given a set-up repo
- When the user asks for no more reminders in this session
- Then no other reminder comes in this session

### R8 Private Linear content stays private
#### R8.S1 A pull request in a public repo
- Given a ticket and a doc with private content
- When the agent writes a commit, a branch name or a pull request
- Then the start reminder and the skill tell it to use only the ticket ID, with no title, no quote and no link of a private doc

#### R8.S2 The record
- Given a set-up repo with worktrees
- When the plugin writes a Linear record
- Then the record is in the repo's git folder, which git never commits, and each worktree sees the record of its own branch

### R9 One core, two harnesses
#### R9.S1 The same behavior
- Given the same repo, branch and work
- When the session runs in Claude Code or in Codex
- Then the same reminders come at the same moments

#### R9.S2 Codex has not trusted the hooks yet
- Given a new install in Codex
- When the user reads the README
- Then it says that Codex skips the hooks until the user trusts them in `/hooks`, and again after an update

#### R9.S3 The proof
- Given a test repo and a new test project in the Linear workspace that the user approved
- When a real session in each harness does work
- Then each one receives the reminder and updates the ticket and the doc
- And a session with only a question gets no reminder

## Edge cases
- Two sessions on one branch share one record: an update from one counts for both.
- A subagent's Linear update counts. Only the main agent gets the reminder at the end of a turn.
- A merge on github.com is not visible to a hook. The next session start tells the agent to check the open pull request.
- A deleted or renamed branch leaves a record that does nothing.
- The hook files are quick: a session does not wait for the network.
