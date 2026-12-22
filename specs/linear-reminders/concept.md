# The concept

The examples use a made-up team "ENG" and a made-up feature, because this file can become public. Lines with `▸` are text that a hook gives to the agent. Each reminder also ends with a line that says what to do with no Linear tools. The user sees the agent's answer.

## The walkthrough

### 1. Set up a repo, once

```text
You     Set up keep-it-linear here.

Claude  Your Linear has these projects for team ENG:
          1. API platform    docs: Rate limits, API keys, Webhooks
          2. Website         docs: none
        Which ones does this repo use, and which one is the default?

You     1, all three docs. No default doc.

Claude  Saved. This repo uses:
          project  API platform (default)
          docs     Rate limits · API keys · Webhooks
          team     ENG
        The config is private: git does not commit it.
```

A repo without this step stays silent.

### 2. Start a session on a linked branch

```text
$ git switch eng-12-rate-limit && claude

▸ keep-it-linear: this branch belongs to
▸   project  API platform
▸   doc      Rate limits    https://linear.app/…
▸   ticket   ENG-12         last Linear update: 2 days ago
▸ Use the keep-it-linear:update skill to change Linear. In commits and pull
▸ requests, write only the ticket ID.
▸ Update Linear when you finish something notable or when a decision is made.

You     Add a burst limit for each key.
Claude  ENG-12 is still "Todo", so I set it to "In Progress". Now the code…
```

### 3. Start work with no ticket

```text
▸ keep-it-linear: no ticket for the branch "burst-limit".
▸   project  API platform (default)
▸   docs     Rate limits · API keys · Webhooks
▸ If this work needs a ticket, search first, then propose one. For a
▸ question, research or a small fix, do nothing.

You     Add a burst limit for each key.
Claude  I found ENG-12 "Burst limit" in API platform. It matches this work, so
        I linked this branch to it and to the doc "Rate limits".
```

"This one belongs to the Website project" links only this branch to the other project.

### 4. Push, or open a pull request

```text
Claude  $ gh pr create --draft --title "ENG-12: burst limit for each key"

▸ keep-it-linear: a pull request opened for ENG-12. Judge what Linear needs.
▸   project  API platform (default)    https://linear.app/…
▸   doc      Rate limits    https://linear.app/…
▸   ticket   ENG-12    last Linear update: 2 days ago
▸ Read the ticket first, and correct the status only if it is wrong: the
▸ GitHub integration can be first.

Claude  The pull request is open. ENG-12 is already "In Review", so I changed
        nothing in Linear.
```

A push, a merge and a close give the same kind of reminder. It also asks if the doc describes what shipped.

### 5. End a turn with Linear behind

```text
Claude  The burst limit works, and the tests pass. Committed.

▸ keep-it-linear: Linear does not have this work yet.
▸   project  API platform (default)    https://linear.app/…
▸   doc      Rate limits    https://linear.app/…
▸   ticket   ENG-12    last Linear update: 2 days ago
▸   work     2 commits since the last update
▸ Judge what is needed: a status, a comment, a doc or project update, a new
▸ ticket. If nothing is needed, say why in one line. This reminder comes once.

Claude  I updated Linear:
          ENG-12        comment: burst limit done, dashboard not started
          Rate limits   the section "Limits for each key" now has the burst limit
```

Or: "No Linear update is needed: these commits only rename test files." The turn then ends.

### 6. End a turn with nothing to say

```text
You     How does the token bucket refill?
Claude  It adds tokens at a fixed rate…
```

There is no reminder. The same is true for research, a rebase, a turn that already updated Linear, or commits that already had a reminder at a push.

A hook cannot see a decision. When you and the agent decide something with no commit, the agent records it because the start reminder tells it to.

### 7. Linear is not connected

```text
Claude  Linear is not connected, so I cannot update ENG-12. I continue with the
        code. The next session will show what Linear does not have.
```

The agent says this once and runs the mute command from the last line of the reminder. The session gets no more reminders.

### 8. The same in Codex

Codex shows the same reminders at the same moments. After an install or an update, Codex skips the hooks until you trust them:

```text
$ codex
/hooks    → keep-it-linear: trust
```

## What does not change
- A repo with no config: no reminder and no file.
- The Linear GitHub integration and the team's statuses.
- Your connection to Linear: the plugin has no key and no server, and a hook never calls Linear.
- The tracked files of your repo.
- Spec Studio: the plugin does not use it.

## Decisions

### How much does each reminder show? (asked after the build)
- Options: keep the build: rows for the project, the doc and the ticket with their links in each reminder, and a last line with the mute command; fix the build to the shorter form of the first concept.
- Recommended: keep the build, because the rows give the agent the links it needs, and the last line is how the agent stops the reminders when Linear is not connected.
- Answer: Keep the build.

### What does the plugin do when Linear is not connected?
- Options: say it once and continue; ask the user to connect before the work.
- Recommended: say it once and continue, because Linear must not block the work.
- Answer: say it once and do not block the work (from the description).

### What does the agent do when the Linear GitHub integration already changed the status?
- Options: read the ticket first and write only a wrong status; always write the status.
- Recommended: read the ticket first and write only a wrong status, because then no work is done twice.
- Answer: do not do the same work twice, so read first and write only a wrong status (from the description).

### Who can edit a feature doc?
- Options: you and the agent, and the agent changes only what its work made wrong; you and the agent, and the agent shows each doc change before it writes; only the agent.
- Recommended: you and the agent, and the agent changes only what its work made wrong, because your text stays and the doc stays correct with no extra step.
- Answer: you and the agent, and the agent changes only what its work made wrong.

### What can the agent change in Linear without a question?
- Options: statuses, comments and doc updates, but it asks for a new ticket, doc or project; also new tickets, but it asks for a new doc or project; nothing, it asks each time.
- Recommended: statuses, comments and doc updates, but it asks for a new ticket, doc or project, because a wrong status is easy to correct and an unwanted ticket or doc is clutter.
- Answer: statuses, comments and doc updates, but it asks for a new ticket, doc or project.

### Where is the repo config?
- Options: private in the git folder, and a committed file only when you ask for it; always a committed file; always private.
- Recommended: private in the git folder, and a committed file only when you ask for it, because project and doc names can be private, but a team with a private repo can share one config.
- Answer: private in the git folder, and a committed file only when you ask for it.

### Which work causes the reminder at the end of a turn?
- Options: commits with more than 20 changed lines in total, and pull request events; each commit; each file change, also without a commit.
- Recommended: commits with more than 20 changed lines in total, and pull request events, because a commit marks finished work and the limit keeps small fixes silent.
- Answer: the agent uses its best judgment when a doc or project update, a ticket status or a new ticket is needed. It judges at key moments: a push to the remote, an open pull request, or the end of a turn when something notable was accomplished or a new decision was made.

### Where does the proof run?
- Options: a new test project in your personal workspace; a new test project in your work workspace; you name another place.
- Recommended: a new test project in your personal workspace, because it is almost empty and no other person sees the test tickets.
- Answer: a new test project in your personal workspace.
