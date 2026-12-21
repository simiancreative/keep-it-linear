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

# Adds the text for one folder to TEXT.
TEXT=""
check_repo() {
  local count part
  kil_repo "$1" && kil_config && kil_lock || return
  kil_load_session "$SESSION_ID" "$(kil_transcript_start "$(kil_get "$INPUT" .transcript_path)" || date +%s)"
  kil_muted "$SESSION_ID" && return
  kil_load_commits
  kil_load_record

  part=$(kil_get "$KIL_SESSION" .pending)
  count=$(kil_count turn)
  [ "$(kil_get "$KIL_RECORD" .none)" = true ] && count=0
  if [ "${count:-0}" -gt 0 ]; then
    part="${part:+$part

}$(
      echo "keep-it-linear: Linear does not have this work yet."
      kil_describe
      printf '  work     %s since the last update\n' "$(kil_plural "$count" commit)"
      echo "Judge what is needed: a status, a comment, a doc or project update, a new ticket. Read the ticket first, and use the keep-it-linear update skill. If nothing is needed, say why in one line. This reminder comes once."
      [ -n "$(kil_ticket)" ] || kil_link_help
    )"
    kil_mark_reminded
  fi
  [ -n "$part" ] || return
  kil_session_set 'del(.pending)'
  # With no saved record the same reminder can come again, so stay silent.
  kil_save_record && kil_save_session || return
  TEXT="${TEXT:+$TEXT

}$part"
}

# The work of the turn can be in more than one folder.
while IFS= read -r folder; do
  [ -n "$folder" ] || continue
  check_repo "$folder"
  kil_unlock
done < <(
  kil_folders "$SESSION_ID"
  printf '%s\n' "$CWD"
)

[ -n "$TEXT" ] || exit 0
jq -n --arg text "$TEXT
$(kil_footer "$SESSION_ID")" '{decision: "block", reason: $text}'
exit 0
