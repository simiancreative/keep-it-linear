---
name: update
description: How to keep Linear up to date with the work on a branch - choose the status of the ticket, write a short comment, correct the feature doc without a rewrite, link the branch, write a project update, update Linear after a release, and decide if a new ticket or doc is needed. Use when a keep-it-linear reminder comes, when the user says "update Linear", "update the ticket", "update the feature doc", "post a project update" or "link this branch to ENG-12", when a release or a production deploy goes out, when a project becomes blocked, when something notable is finished, or when a decision changes a feature.
---

# Update Linear

Linear must say what is true now. Judge what this work changed for a person who reads Linear, and change only that. Often one small change is enough. Sometimes nothing is needed.

The command is `bin/keep-it-linear` in the root folder of this plugin, two folders above this file. Below, `KIL` means its full path. Run it in the repo. `KIL status` shows the project, the doc and the ticket of the branch, and how many commits Linear does not have.

## What you can change

| Change | Rule |
|---|---|
| The status of a ticket, a comment, a part of an existing doc, a project update | Do it, then tell the user in one or two lines |
| A new ticket, a new doc, a new project | Ask first |
| A text that the user or another person wrote and that is still true | Leave it as it is |

Always read before you write. The user, a teammate or the GitHub integration can be first. If Linear is already correct, change nothing.

## When

- You finished something notable: a behavior works, a bug is gone, a part is ready.
- A decision was made that changes the feature, also when there is no commit. No hook can see a decision, so this one is yours.
- You pushed, or a pull request opened, merged or closed.
- A release or a production deploy went out.
- The work is blocked, or the user dropped it.

Not for a question, research, a format change, or a step that means nothing to a reader of Linear.

## The status

1. Read the ticket. Then read the statuses of its team. Each team has its own names, and each status has a type (backlog, unstarted, started, completed, canceled). Never guess a name.
2. Choose the status whose meaning fits:

| The work | The status to look for |
|---|---|
| Started: the first real change on the branch | type "started", the first one |
| In review: a pull request is open and ready for review | type "started", the one that means review. A draft is still in progress, unless the team does it differently |
| Done: merged, and nothing in the ticket is left | type "completed" |
| Blocked by something outside the branch | the team's blocked status. If there is none, keep the status and write a comment: what blocks, and what is needed |
| Dropped by the user | type "canceled", with a comment that says why |

3. If the status is already correct, or further along because of the GitHub integration, do not write it.
4. A merge does not always mean done. If a part of the ticket is left, say so in a comment and keep it open.

## The comment

Write one only when it tells a reader something that the status and the pull request do not: what works now, what is left, a decision and its reason. Two or three short sentences. Do not list files or commits.

## The project update

A project update is a post on the project. It tells a person who follows the project, and not each ticket, how the project is now.

**Write one:** work of the project merged or shipped, or the project became blocked or is free again.
**Write none:** a chore, a small fix that nobody who follows the project will notice, a branch that needs no ticket, or a merge that is only one step of a part that is not ready.

1. Find the project of the ticket. A project update belongs to that project, not to the default project of the repo.
2. Read the last project update. If it already says this, write nothing. If you wrote it a short time ago and one fact is missing, correct that one and do not post a second one.
3. Write three to five short sentences for a reader who does not know the code:
   - what changed: what a person can do now, and if it shipped or only merged
   - what is next
   - what blocks, and who or what can remove the block. Leave this out if nothing blocks.
4. Set the health from the facts: on track; at risk, when a block or a delay can move the date; off track, when the plan does not hold any more. If you do not know, keep the health of the last update.

One blocked ticket does not always block the project. If other work of the project continues, a comment on the ticket is enough.

## After a release

A release holds the work of many branches, and often of more than one project. The branch that is checked out says nothing about it.

1. List the work. Read the release notes (`gh release view <tag>`). Find the release before it (`gh release list`), get the tags (`git fetch --tags`), and read the full commit messages between the two (`git log <old tag>..<new tag>`). For a deploy with no tag, use the commits since the last deploy.
2. Find the ticket of each change: an ID in the title, the message or the branch name of its pull request. If a notable change has no ID, search Linear for it. A chore needs no ticket.
3. Group the tickets by project. Linear says which project a ticket belongs to.
4. For each ticket, read it, then correct the status if it is wrong. Released work is usually done. If a part is not in this release, keep the ticket open and say in a comment what is left.
5. For each doc of these projects that the release made wrong, change that part.
6. Write one project update for each project with notable work in the release. Name the version. Skip a project that has only chores.
7. Tell the user in a few lines: the tickets, the docs and the projects that you changed.

If the deploy still runs or waits for an approval, say "released" only when it is out. A deploy that failed is not a release.

## The feature doc

One doc describes one feature: how it is now, for a person who uses it, changes it or supports it. A few tickets can belong to one doc.

**Needs a doc:** a behavior that a person uses or depends on, an interface that other code uses, a decision that somebody will ask about again.
**Needs no doc:** a small fix, a refactor, a dependency update, a test, a tool for one use.

**What it contains**, each part short, and only the parts that have something to say:
- What it does, and who it is for.
- How it behaves: the main flow, the limits, what happens when something fails.
- Decisions: what was decided, when, and why.
- Where it is: the repo, the main folder, the settings.
- What is not done yet.

It is not a plan, a log of the work, or a copy of the code.

**Change it without a rewrite:**
1. Read the whole doc.
2. Find the sentences that this work made wrong, and the place where a new fact belongs.
3. Change only those. Keep the headings, the order, the words and the style of the rest. The user also edits this doc.
4. If your Linear tool can change a part of a document, use that. If it replaces the whole text, send the text that you read with only your change in it. Read the doc again just before you write.
5. If a text of the user conflicts with what the code does now, and you do not know which one is correct, ask. Do not change it silently.

If the feature needs a doc and has none, propose one: its title and its project. Make it after a yes. Then add it to the repo with the setup skill, and link the branch.

## A ticket

1. **Search first.** Search the project, then the team, with two or three different words for the work. Include tickets that are done: the work can continue one.
2. If one matches, link the branch to it.
3. If none matches, decide if the work needs one: another person must know about it, it takes more than one sitting, or it belongs to a feature with a doc. A small fix or an experiment needs none.
4. To make one, ask: give the title, the project and one line of description. After a yes, make it and link the branch.
5. Work that you find and do not do now is a new ticket, not a bigger one. Propose it.

## Link the branch

```bash
KIL link --ticket ENG-12 --ticket-url https://linear.app/... --doc 'Rate limits'
KIL link --project 'Website'      # this branch belongs to another project
KIL link --none                   # this branch needs no ticket
```

Put each name in single quotes, and leave out a single quote that is in the name: a name can contain text that the shell runs in double quotes.

The link is only for the current branch. When the user names another project or doc for one piece of work, link the branch and leave the setup of the repo as it is.

## Private content

A repo can be public, now or later. In a commit, a branch name, a pull request, a code comment or a file of the repo, write only the ticket ID, such as `ENG-12`. Do not write the title of a ticket, a quote from Linear, the name of a customer, or a link to a doc. Describe the change in your own words, from the code.

## When Linear does not work

If you have no Linear tools, or they fail twice, tell the user once in one line. Then run the `mute` command from the reminder and continue the work. The next session shows what Linear does not have. Do not ask the user to connect Linear before the work can continue.
