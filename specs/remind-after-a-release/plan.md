# Plan: Remind after a release, and ask for a project update

## Approach
All the work is in the scripts that both harnesses already call. The hook files `hooks/claude.json` and `hooks/codex.json` do not change, because a release is a `Bash` tool call.

`hooks/post-tool.sh` already removes quotes, heredocs and comments from a command (`plain_command`). A new part finds release commands in that text: `gh release create`, `gh release edit`, `gh workflow run` and `git push` of a version tag. It decides from the command and the output only, with no network call.

- **Release**: the command must publish (no `--draft` on create, `--draft=false` on edit). A link `/releases/tag/` in the output proves success and gives the tag. With no link, known error lines or a bad exit status mean failure.
- **Workflow**: an environment input decides first. Then a `prod` or `production` value, then the name of the workflow. The result is production, "can be a release", or silent.
- **Version tag**: the name must look like a version, and the tag must exist in the local repo. A branch can have the name `version-1.0.2`, so the name alone is not a proof.

The repo of a release command is the one that `-R` names, from the folders of this session. With no `-R`, it is the folder of the command, and a repo with no setup is not replaced by another one.

The session file keeps the releases that had a reminder. A workflow run in the hour after a release reminder gives none, because it is almost always the deploy of that release.

The time and the project of each project update go in a small file for the session in the plugin's data folder, beside the mute file. So the hour also counts when the update and the release belong to different folders.

`linear_write` in `hooks/post-tool.sh` sees the writes to Linear. There it records a project update, and there it sees a status with "Blocked".

## Repos
| Repo | Why it changes | Merge order |
|---|---|---|
| keep-it-linear | The hooks, the skill, the tests and the README | 1 |

## Steps
1. keep-it-linear: find release events in `hooks/post-tool.sh` and give the release reminder, with tests in `tests/run.sh`. Covers R1, R2, R3, R7.
2. keep-it-linear: record project updates (`lib/common.sh`), ask for one after a merge, a release and a blocked ticket (`hooks/post-tool.sh`), and add the line to the start reminder (`hooks/session-start.sh`), with tests. Covers R4, R5.
3. keep-it-linear: add "After a release" and "The project update" to `skills/update/SKILL.md`, and the reminder and its limits to `README.md`. Covers R6.

## Tests
Each test is a function in `tests/run.sh` that sends hook JSON to the scripts. The JSON is the same for both harnesses, and Codex gives `tool_response` as a string.

- R1.S1, R1.S2: `t_release_published`: create and edit, with a link in the output and with hidden output.
- R1.S3, R1.S4: `t_release_workflow`.
- R1.S5: `t_release_tag_push`: a tag, `--tags`, `refs/tags/`, a branch with a version name.
- R1.S6: `t_release_once`: a second command for the tag, and the workflow after the release.
- R1.S7, R2.S5: `t_release_in_another_folder`.
- R2.S1, R2.S2, R2.S3: `t_release_not_an_event`.
- R2.S4: `t_no_config_is_silent`, with release commands added.
- R3.S1, R3.S4: `t_release_many_projects`: 28 projects, no default, at most 6 lines.
- R3.S2, R3.S3: `t_release_is_not_the_branch`.
- R4.S1, R4.S5, R4.S6, R4.S7: `t_merge_asks_for_a_project_update`.
- R4.S2, R5.S2: `t_release_after_a_project_update`.
- R4.S3: `t_blocked_ticket`.
- R4.S4: `t_start_linked`, with the new line.
- R5.S1, R5.S3, R5.S4: `t_project_update_just_made`.
- R6.S1, R6.S2: read the skill beside the reminder text; `t_skill_has_the_steps` checks the two headings.
- R7.S1: `t_harness_files` and the tests above with a string response; one real session in each harness, with `gh` replaced by a local script so that nothing is published.
- Edge cases: `t_release_edge_cases`: merge and release in one command, a subagent, a muted session, quoted text, a tag that is no version.

## Risks
- A false reminder costs the agent time. The hook needs a clear form of the command and no error in the output.
- An agent can hide the output (`>/dev/null`), so a failure is not always visible. The exit status is then the only sign.
- The hook runs after each shell command. It does the new work only when the command has the word "release", "workflow" or "push".
- `studio` runs, tests and the proof must not publish a real release or write in a real Linear project.
