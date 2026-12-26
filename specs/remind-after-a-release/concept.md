# The concept

The examples use a made-up team "ENG", because this repo is public. Lines with `▸` are text that a hook gives to the agent. Each reminder also ends with today's line about no Linear tools.

## The walkthrough

### 1. Publish a release with work from several projects

The repo has 28 projects and no default project.

```text
Claude  $ gh release edit v1.4.0 --draft=false --latest

▸ keep-it-linear: you published the release v1.4.0. It can hold the work of
▸ many branches and projects, not only this branch.
▸ Find its tickets: read the release notes and the commits since the release
▸ before it. Then correct each wrong status, and each doc that is now wrong.
▸ Post a project update for each project with notable work in this release.
▸ Use the keep-it-linear update skill for each change.

Claude  v1.4.0 is out. I updated Linear for its 3 tickets:
          ENG-12, ENG-31   now "Done"
          ENG-40           still open: the import screen is not in this release
          Billing          project update: burst limit shipped in v1.4.0
          Imports          project update: the API shipped, the screen is next
        The 8 other changes are chores, so they need no update.
```

`gh release create v1.4.0` and `git push origin v1.4.0` give the same reminder. A second command for v1.4.0 gives none.

### 2. Start a production deploy

```text
Claude  $ gh workflow run deploy.yml -f environment=production

▸ keep-it-linear: you started a production deploy (deploy.yml). It can hold …
```

With `environment=dev` there is no reminder. When the command does not say where it deploys:

```text
Claude  $ gh workflow run release.yml -f platform=android

▸ keep-it-linear: you started release.yml. If it ships to users, treat it as a
▸ release. If it does not, ignore this. It can hold …
```

### 3. Merge a pull request

```text
Claude  $ gh pr merge 7 --squash

▸ keep-it-linear: a pull request merged for ENG-12. Judge what Linear needs.
▸   project  Billing    https://linear.app/…
▸   doc      Rate limits    https://linear.app/…
▸   ticket   ENG-12    last Linear update: 2 hours ago
▸ Read the ticket first, and correct the status only if it is wrong: the
▸ GitHub integration can be first.
▸ Check that the doc describes what shipped.
▸ Post a project update: what changed and what is next. Skip it for a chore.
```

Before, the project update was only a word in the list of a push or of the end of a turn.

### 4. Merge just after a project update

```text
Claude  Posted a project update on Billing.
Claude  $ gh pr merge 7 --squash

▸ keep-it-linear: a pull request merged for ENG-12. Judge what Linear needs.
▸   …
▸ Check that the doc describes what shipped.
```

The last line of scene 3 is not there. A release says: "A project update was just made. Post one only for a project in this release that has none."

### 5. Work becomes blocked

```text
Claude  ENG-12 waits for the new payment account. I set it to "Blocked".

▸ keep-it-linear: ENG-12 is blocked. If this holds up its project, post a
▸ project update: what blocks, and what is needed.

Claude  Billing: project update "At risk", waits for the payment account.
```

A hook cannot see each block. So the start reminder also says: "When a project becomes blocked, post a project update."

### 6. Nothing to say

A draft release, a failed release, a change of the release notes, a release of a repo with no setup, and a merge of a branch that needs no ticket give no reminder.

## What does not change
- A repo with no setup stays silent.
- The reminders for a push, a new branch, an open pull request and the end of a turn.
- A hook opens no network connection, and the plugin has no key.
- The agent changes statuses, comments, docs and project updates, and tells you. It asks before it makes a ticket, a doc or a project.
- The mute command, and the link "needs no ticket".
- The plugin version, until you approve a new one.

## Decisions

### Which commands count as a release?
- Options: releases, production workflows and version tags; only releases and production workflows.
- Recommended: releases, production workflows and version tags, because a version tag push is the most frequent release command in your past sessions.
- Answer: releases, production workflows and version tags.

### What happens when a workflow named for a release or a deploy does not say where it deploys?
- Options: a reminder that says "if it ships to users"; no reminder.
- Recommended: a reminder that says "if it ships to users", because your mobile app releases use such a command, and the agent can judge it.
- Answer: a reminder that says "if it ships to users".

### How many project updates does the agent post after a release with several projects?
- Options: one for each project with notable work; one only for the project with the most important change; it shows you the drafts first.
- Recommended: one for each project with notable work, because a person who follows one project reads only that project.
- Answer: one for each project with notable work.

### How long does a project update stop the next request?
- Options: one hour; the rest of the session; until the next merge or release.
- Recommended: one hour, because a merge and its release usually come together, and later work is new news.
- Answer: one hour.

### Does the agent post a project update without a question?
- Options: yes, then it tells you; no, it asks first.
- Recommended: yes, then it tells you, because the plugin works like this today.
- Answer: yes, then it tells you (from the first spec, which allows project updates with no question).

### Which work gets no request for a project update?
- Options: a chore and a branch that needs no ticket; no exception.
- Recommended: a chore and a branch that needs no ticket, because such an update tells a reader nothing.
- Answer: a chore and a branch that needs no ticket (from the description).
