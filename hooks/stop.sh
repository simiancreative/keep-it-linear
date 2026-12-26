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

# Adds the text for one branch to TEXT.
TEXT=""
check_branch() { # folder, branch, checked-out branch
  local count part
  kil_repo "$1" && kil_config && kil_lock || return
  KIL_BRANCH=$2
  kil_load_session "$SESSION_ID" "$(kil_transcript_start "$(kil_get "$INPUT" .transcript_path)" || date +%s)"
  kil_muted "$SESSION_ID" && return
  kil_load_commits
  kil_load_record

  part=$(kil_get "$KIL_SESSION" '[.pending, .kept[]?.text | strings] | join("\n\n")')
  count=$(kil_count turn)
  [ "$(kil_get "$KIL_RECORD" .none)" = true ] && count=0
  if [ "${count:-0}" -gt 0 ]; then
    part="${part:+$part

}$(
      echo "keep-it-linear: Linear does not have this work yet."
      [ "$KIL_BRANCH" = "$3" ] || printf '  branch   "%s", not checked out now\n' "$KIL_BRANCH"
      kil_describe
      printf '  work     %s since the last update\n' "$(kil_plural "$count" commit)"
      echo "Judge what is needed: a status, a comment, a doc or project update, a new ticket. Read the ticket first, and use the keep-it-linear update skill. If nothing is needed, say why in one line. This reminder comes once."
      [ -n "$(kil_ticket)" ] || [ "$KIL_BRANCH" != "$3" ] || kil_link_help
    )"
    kil_mark_reminded
  fi
  [ -n "$part" ] || return
  kil_session_set 'del(.pending, .kept)'
  # With no saved record the same reminder can come again, so stay silent.
  kil_save_record && kil_save_session || return
  TEXT="${TEXT:+$TEXT

}$part"
}

# The work of the turn can be in more than one folder, and on a branch that the
# agent left. The oldest branch is first, so that a branch that starts from it
# does not get its commits.
DONE=$'\n'
check_folder() {
  local branch current branches
  kil_repo "$1" && kil_config || return
  current=$KIL_BRANCH
  branches=$(kil_get "$(kil_read "$KIL_STATE/sessions/$(kil_encode "$SESSION_ID").json")" '.visited[]?')
  while IFS= read -r branch; do
    [ -n "$branch" ] || continue
    case $DONE in *$'\n'"$KIL_STATE $branch"$'\n'*) continue ;; esac
    DONE="$DONE$KIL_STATE $branch"$'\n'
    [ "$branch" = "$current" ] || git -C "$KIL_TOP" show-ref --verify --quiet "refs/heads/$branch" ||
      [ -f "$(kil_record_file "$branch")" ] || continue
    check_branch "$1" "$branch" "$current"
    kil_unlock
  done <<<"$branches"$'\n'"$current"
}
while IFS= read -r folder; do
  [ -z "$folder" ] || check_folder "$folder"
done < <(
  kil_folders "$SESSION_ID"
  printf '%s\n' "$CWD"
)

[ -n "$TEXT" ] || exit 0
jq -n --arg text "$TEXT
$(kil_footer "$SESSION_ID")" '{decision: "block", reason: $text}'
exit 0
