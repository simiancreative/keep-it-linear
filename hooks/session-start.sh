#!/bin/bash
# keep-it-linear, SessionStart hook: tells the agent which project, doc and
# ticket this branch belongs to, and what Linear does not have yet.
# A hook never stops the work: each problem ends with status 0 and no text.
exec 2>/dev/null
command -v jq >/dev/null || exit 0
# shellcheck source=../lib/common.sh
. "$(dirname "${BASH_SOURCE[0]}")/../lib/common.sh"

INPUT=$(cat)
SESSION_ID=$(kil_get "$INPUT" .session_id)
CWD=$(kil_get "$INPUT" .cwd)
SOURCE=$(kil_get "$INPUT" .source)
[ -n "$SESSION_ID" ] || exit 0
kil_repo "${CWD:-$PWD}" || exit 0
kil_config || exit 0

kil_lock || exit 0
find "$KIL_STATE/sessions" -type f -mtime +14 -delete
pointer=$(kil_pointer_file "$SESSION_ID")
[ -d "${pointer%/*}" ] && find "${pointer%/*}" -type f -mtime +14 -delete

kil_load_session "$SESSION_ID" "$(date +%s)"
kil_load_commits
kil_load_record
# Work from before this session is in the text below, so the end of a turn
# does not ask for it again. A compaction can come in the middle of a turn, so
# there the work of the turn is not old.
if [ -n "$KIL_SESSION_NEW" ] || [ "$SOURCE" != compact ]; then
  kil_session_set '.known = ((.known // []) + [$c[].id] | unique)' --argjson c "$KIL_COMMITS"
fi
kil_session_set '.dirs[$top] = $branch' --arg top "$KIL_TOP" --arg branch "$KIL_BRANCH"
kil_set_asked
kil_visit
kil_load_remote
kil_record_set '.remote = $r' --arg r "$KIL_REMOTE"
kil_save_session
kil_save_record
kil_set_active "$SESSION_ID"

kil_muted "$SESSION_ID" && exit 0
[ "$(kil_get "$KIL_RECORD" .none)" = true ] && exit 0

ticket=$(kil_ticket)
behind=$(kil_count behind)
pr=$(kil_get "$KIL_RECORD" '.pr | select(.state == "open") | if .number then "Pull request #\(.number)" else "The pull request of this branch" end')
text=$(
  if [ -n "$ticket" ]; then
    echo "keep-it-linear: this branch belongs to"
  else
    printf 'keep-it-linear: no ticket for the branch "%s".\n' "$KIL_BRANCH"
  fi
  kil_describe
  if [ "${behind:-0}" -gt 0 ]; then
    printf 'Linear does not have %s from before this session. Check if an update is needed.\n' "$(kil_plural "$behind" commit)"
  fi
  if [ -n "$pr" ]; then
    printf '%s was open when last seen. Check if it merged, then check the status of the ticket.\n' "$pr"
  fi
  if [ -z "$ticket" ]; then
    echo "If this work needs a ticket, search Linear first, then propose one or ask. For a question, research or a small fix, do nothing and do not mention this."
    kil_link_help
  fi
  echo "Update Linear when you finish something notable or when a decision is made. When a project becomes blocked, post a project update. Use the keep-it-linear update skill for each change."
  echo "In commits, branch names and pull requests, describe the change in your own words. From Linear, use only the ticket ID there: no title, no quote and no link."
  kil_footer "$SESSION_ID"
)
kil_emit_context SessionStart "$text"
exit 0
