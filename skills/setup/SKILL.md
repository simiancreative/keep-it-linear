---
name: setup
description: Set up keep-it-linear in a repo, or change its setup. Shows the projects and feature docs that exist in Linear, lets the user choose which ones the repo uses, and saves the choice. Use when the user says "set up keep-it-linear", "connect this repo to Linear", "add a project or doc to this repo", "change the default project", or asks why there are no Linear reminders here.
---

# Set up a repo

The setup tells keep-it-linear which Linear projects and feature docs this repo uses. A repo with no setup gets no reminders. The user chooses; do not choose for them.

The command is `bin/keep-it-linear` in the root folder of this plugin, two folders above this file. Below, `KIL` means its full path. Run it in the repo.

## Steps

1. Run `KIL config show`. If a config exists, show it and ask what to change.
2. Check that you have Linear tools. If you have none, say so in one line, say how to connect (Claude Code: `/mcp`; Codex: `codex mcp add linear --url https://mcp.linear.app/mcp`, then `codex mcp login linear`), and stop.
3. Read from Linear: the teams, then the active projects of the teams that can fit this repo, then the documents of those projects. Change nothing. If there is more than one Linear connection, ask which workspace this repo belongs to.
4. Show a short numbered list of the projects, each with its docs. Ask:
   - which projects and which docs this repo uses;
   - which project is the default for new work, or none;
   - which doc is the default, or none. "None" is normal when a project has many docs.

   A repo can use many projects, and a project can have many docs. If the user wants a new project or doc, make it only after a clear yes.
5. Save the choice. `teams` has the keys of the teams, such as `ENG`, so that a branch name like `eng-12-rate-limit` gives the ticket.

   ```bash
   KIL config set <<'JSON'
   {
     "teams": ["ENG"],
     "default": { "project": "API platform", "doc": "" },
     "projects": [
       {
         "name": "API platform",
         "url": "https://linear.app/...",
         "docs": [{ "name": "Rate limits", "url": "https://linear.app/..." }]
       }
     ]
   }
   JSON
   ```

6. Show what is saved. Say that the config is private: it is in the git folder, and git does not commit it.

## A config that the team shares

Only when the user asks for a committed config: say that each reader of the repo will see the names and links of the projects and docs, and check if the repo is public. After a clear yes, run `KIL config set --committed`. It writes `.keep-it-linear.json` in the root of the repo. A private config, when one exists, wins over it.
