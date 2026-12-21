#!/bin/bash
# keep-it-linear, Stop hook: when the turn made commits that Linear does not
# have, asks the agent once to judge what Linear needs. Never a loop: it is
# silent when a Stop hook already continued the turn, and it writes down the
# reminder before it gives it.
exec 2>/dev/null
command -v jq >/dev/null || exit 0
# shellcheck source=../lib/common.sh
. "$(dirname "${BASH_SOURCE[0]}")/../lib/common.sh"

INPUT=$(cat)
[ "$(kil_get "$INPUT" .stop_hook_active)" = true ] && exit 0
SESSION_ID=$(kil_get "$INPUT" .session_id)
CWD=$(kil_get "$INPUT" .cwd)
[ -n "$SESSION_ID" ] || exit 0

check_repo() {
  local count text
  kil_repo "$1" && kil_config && kil_lock || return 1
  kil_load_session "$SESSION_ID" "$(kil_transcript_start "$(kil_get "$INPUT" .transcript_path)" || date +%s)"
  kil_muted && return 1
  kil_load_commits
  kil_load_record
  [ "$(kil_get "$KIL_RECORD" .none)" = true ] && return 1

  text=$(kil_get "$KIL_SESSION" .pending)
  count=$(kil_count turn)
  if [ -z "$text" ]; then
    [ "${count:-0}" -gt 0 ] || return 1
    text=$(
      echo "keep-it-linear: Linear does not have this work yet."
      kil_describe
      printf '  work     %s since the last update\n' "$(kil_plural "$count" commit)"
      echo "Judge what is needed: a status, a comment, a doc or project update, a new ticket. Read the ticket first, and use the keep-it-linear update skill. If nothing is needed, say why in one line. This reminder comes once."
      [ -n "$(kil_ticket)" ] || kil_link_help
      kil_footer "$SESSION_ID"
    )
  fi
  kil_mark_reminded
  kil_session_set 'del(.pending)'
  # With no saved record the same reminder can come again, so stay silent.
  kil_save_record && kil_save_session || return 1
  jq -n --arg text "$text" '{decision: "block", reason: $text}'
}

active=$(kil_get_active "$SESSION_ID")
if [ -n "$active" ]; then
  check_repo "$active" && exit 0
  kil_unlock
fi
[ "$CWD" = "$active" ] || check_repo "$CWD"
exit 0
