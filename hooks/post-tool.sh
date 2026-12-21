#!/bin/bash
# keep-it-linear, PostToolUse hook: sees Linear writes, pushes, pull request
# events and new branches. It gives one reminder for a key moment.
exec 2>/dev/null
command -v jq >/dev/null || exit 0
# shellcheck source=../lib/common.sh
. "$(dirname "${BASH_SOURCE[0]}")/../lib/common.sh"

INPUT=$(cat)
SESSION_ID=$(kil_get "$INPUT" .session_id)
CWD=$(kil_get "$INPUT" .cwd)
TOOL=$(kil_get "$INPUT" .tool_name)
AGENT=$(kil_get "$INPUT" .agent_id)
[ -n "$SESSION_ID" ] || exit 0

# The output of the tool as text. A harness gives a string or an object.
response_text() {
  printf '%s' "$INPUT" | jq -r '
    def text: if type == "string" then . elif type == "array" then map(text) | join("\n")
      elif type == "object" then [.stdout, .stderr, .output, .text, .content, .error] | map(select(. != null) | text) | join("\n")
      else "" end;
    .tool_response | text'
}

response_failed() {
  printf '%s' "$INPUT" | jq -e '
    .tool_response | type == "object"
    and (.isError == true or .is_error == true or .interrupted == true
         or ((.exit_code // .exitCode // 0) != 0))' >/dev/null && return 0
  printf '%s\n' "$RESPONSE" | grep -qiE '^(Process exited with code|Exit code:?) [1-9]'
}

# Finds the folder of a shell command: the last "cd" or "git -C" that names a
# folder with a set-up repo, else the folder of the hook.
use_command_repo() {
  local path dir
  while IFS= read -r path; do
    path=${path#[\"\']}
    path=${path%[\"\']}
    # shellcheck disable=SC2088  # the text of the command has a literal "~"
    case $path in "~" | "~/"*) path=$HOME${path#"~"} ;; esac
    dir=$(cd "$CWD" && cd "$path" && pwd) || continue
    kil_repo "$dir" && kil_config && return 0
  done < <(printf '%s\n' "$1" |
    grep -oE "(^|[;&|([:space:]])(cd|git -C)[[:space:]]+(\"[^\"]+\"|'[^']+'|[^[:space:];&|)]+)" |
    sed -E 's/^[;&|([:space:]]*(cd|git -C)[[:space:]]+//' | sed '1!G;h;$!d')
  kil_repo "$CWD" && kil_config
}

start_time() {
  kil_transcript_start "$(kil_get "$INPUT" .transcript_path)" || echo $(($(date +%s) - 300))
}

load_all() {
  kil_lock || exit 0
  kil_load_session "$SESSION_ID" "$(start_time)"
  kil_load_commits
  kil_load_record
}

# -------------------------------------------------------- a Linear tool call

linear_write() {
  local action id ticket active
  action=$(printf '%s' "${TOOL##*__}" | tr '[:upper:]' '[:lower:]' | tr -d '_-')
  printf '%s' "$action" |
    grep -qE '^(save|create|update|edit|post|bulkupdate)(issue|document|comment|project|projectupdate|statusupdate|milestone|projectmilestone)$' || return
  RESPONSE=$(response_text)
  response_failed && return
  printf '%s\n' "$RESPONSE" | head -n 1 | grep -qiE '^(MCP )?error' && return

  active=$(kil_get_active "$SESSION_ID")
  { [ -n "$active" ] && kil_repo "$active" && kil_config; } ||
    { kil_repo "$CWD" && kil_config; } || return
  load_all

  # A change to another ticket, or a new ticket beside the linked one, does
  # not say anything about the work on this branch.
  ticket=$(kil_ticket)
  if [ -n "$ticket" ]; then
    id=$(kil_get "$INPUT" '.tool_input | (.id // .issueId // .issue // .issueIdentifier) | strings')
    [[ "$id" =~ ^[A-Za-z][A-Za-z0-9]*-[0-9]+$ ]] &&
      [ "$(printf '%s' "$id" | tr '[:lower:]' '[:upper:]')" != "$ticket" ] && return
    case $action in
    createissue) return ;;
    saveissue) [ -n "$id" ] || return ;;
    esac
  fi
  kil_mark_synced
  kil_session_set 'del(.pending)'
  kil_save_record
  kil_save_session
}

# --------------------------------------------------------- a shell command

# Sets PR_ACTION and PR_NUMBER for a "gh pr" command that worked.
pull_request_event() {
  local line rest
  PR_ACTION=""
  PR_NUMBER=""
  line=$(printf '%s\n' "$COMMAND" |
    grep -oE '(^|[;&|(])[[:space:]]*([A-Za-z_]+=[^[:space:]]* )*gh[[:space:]]+((-R|--repo)[[:space:]]+[^[:space:]]+[[:space:]]+)?pr[[:space:]]+(create|ready|merge|close|reopen)([^;&|]*)' |
    tail -n 1)
  [ -n "$line" ] || return 1
  rest=$(printf '%s' "$line" | sed -E 's/.*[[:space:]]pr[[:space:]]+(create|ready|merge|close|reopen)/\1/')
  printf '%s' "$rest" | grep -qE '(^|[[:space:]])(--help|-h|--disable-auto|--dry-run)([[:space:]]|$)' && return 1
  response_failed && return 1
  PR_ACTION=${rest%%[[:space:]]*}
  if [ "$PR_ACTION" = create ]; then
    printf '%s\n' "$RESPONSE" | grep -qi 'already exists' && return 1
    PR_NUMBER=$(printf '%s\n' "$RESPONSE" | grep -oE 'https://[^[:space:]]+/pull/[0-9]+' | tail -n 1 | grep -oE '[0-9]+$')
    [ -n "$PR_NUMBER" ] || return 1
  else
    printf '%s\n' "$RESPONSE" |
      grep -qiE '^(X |GraphQL:|failed |could not |no pull requests? found|error|HTTP [45]|.*is not mergeable)' && return 1
    PR_NUMBER=$(printf '%s' "$rest" | grep -oE '[[:space:]](#?[0-9]+|https://[^[:space:]]+/pull/[0-9]+)([[:space:]]|$)' | head -n 1 | grep -oE '[0-9]+[[:space:]]*$' | tr -d '[:space:]')
    [ "$PR_ACTION" = ready ] && printf '%s' "$rest" | grep -q -- '--undo' && PR_ACTION=draft
    [ "$PR_ACTION" = merge ] && printf '%s' "$rest" | grep -q -- '--auto' && PR_ACTION=auto
  fi
  return 0
}

# The branch of a pull request: the record with its number, else the branch
# from before the command, because "gh pr merge -d" switches to main.
pull_request_branch() {
  local file
  if [ -n "$PR_NUMBER" ] && [ "$PR_ACTION" != create ]; then
    for file in "$KIL_STATE"/branches/*.json; do
      jq -e --arg n "$PR_NUMBER" '(.pr.number | tostring) == $n' "$file" >/dev/null &&
        jq -r .branch "$file" && return
    done
  fi
  if [ "$PR_ACTION" != create ] && [ -n "$BEFORE" ]; then printf '%s' "$BEFORE"; else printf '%s' "$KIL_BRANCH"; fi
}

# Writes the state of the pull request in the record. Sets PR_WHAT and PR_STATE.
save_pull_request() {
  local what state=open number
  number=$(kil_get "$KIL_RECORD" .pr.number)
  number=${PR_NUMBER:-$number}
  case $PR_ACTION in
  create) what="opened" ;;
  ready) what="is ready for review" ;;
  draft) what="is a draft again" ;;
  reopen) what="opened again" ;;
  auto) what="merges when its checks pass" ;;
  merge) what="merged" state=merged ;;
  close) what="closed with no merge" state=closed ;;
  esac
  PR_WHAT=$what
  PR_STATE=$state
  PR_NUMBER=$number
  # The default branch has no pull request of its own.
  [ "$KIL_BRANCH" = "$KIL_DEFAULT" ] ||
    kil_record_set '.pr = {number: ($n | tonumber? // null), state: $s}' --arg n "$number" --arg s "$state"
}

pull_request_text() {
  local who
  TICKET=$(kil_ticket)
  if [ -n "$TICKET" ]; then
    who=" for $TICKET"
  elif [ "$KIL_BRANCH" != "$KIL_DEFAULT" ]; then
    who=" for the branch \"$KIL_BRANCH\", which has no ticket"
  else
    who="${PR_NUMBER:+ (#$PR_NUMBER)}"
  fi
  printf 'keep-it-linear: a pull request %s%s. Judge what Linear needs.\n' "$PR_WHAT" "$who"
  kil_describe
  if [ -n "$TICKET" ]; then
    echo "Read the ticket first, and correct the status only if it is wrong: the GitHub integration can be first."
  fi
  [ "$PR_STATE" = merged ] && echo "Check that the doc describes what shipped."
}

shell_command() {
  local text="" remote remote_name before_sha asked
  COMMAND=$(kil_get "$INPUT" '.tool_input.command | if type == "array" then join(" ") else . end')
  RESPONSE=$(response_text)
  use_command_repo "$COMMAND" || return
  load_all
  BEFORE=$(printf '%s' "$KIL_SESSION" | jq -r --arg top "$KIL_TOP" '.dirs[$top] // empty')
  kil_session_set '.dirs[$top] = $branch' --arg top "$KIL_TOP" --arg branch "$KIL_BRANCH"
  kil_set_active "$SESSION_ID"

  # The mute command cannot write in a sandbox, so do its work here too.
  if printf '%s' "$COMMAND" | grep -qE "keep-it-linear[\"']? +mute +--session +[\"']?$SESSION_ID"; then
    if printf '%s' "$COMMAND" | grep -qE 'mute .*--off'; then
      kil_session_set '.muted = false'
    else
      kil_session_set '.muted = true'
    fi
  fi

  remote_name=$(git -C "$KIL_TOP" config "branch.$KIL_BRANCH.remote")
  remote=$(git -C "$KIL_TOP" rev-parse --verify --quiet "refs/remotes/${remote_name:-origin}/$KIL_BRANCH")
  before_sha=$(kil_get "$KIL_RECORD" .remote)
  asked=$(kil_get "$KIL_RECORD" .asked)
  kil_record_set '.remote = $r' --arg r "$remote"

  if pull_request_event; then
    local branch
    branch=$(pull_request_branch)
    if [ "$branch" != "$KIL_BRANCH" ]; then
      kil_save_record
      KIL_BRANCH=$branch
      KIL_COMMITS='[]'
      kil_load_record
    fi
    save_pull_request
    text=$(pull_request_text)
    kil_record_set '.asked = true'
    [ "$KIL_COMMITS" = '[]' ] || kil_mark_reminded
  elif [ -n "$remote" ] && [ "$remote" != "$before_sha" ] && [ "$(kil_count pushed)" -gt 0 ] &&
    [ "$remote" = "$(git -C "$KIL_TOP" rev-parse HEAD)" ]; then
    text=$(
      printf 'keep-it-linear: you pushed %s that Linear does not have.\n' "$(kil_plural "$(kil_count pushed)" commit)"
      kil_describe
      echo "Judge what is needed: a status, a comment, a doc or project update, a new ticket. Read the ticket first. If nothing is needed, continue."
    )
    # A subagent does not get the text, so the end of the turn asks.
    [ -n "$AGENT" ] || kil_mark_reminded
    kil_record_set '.asked = true'
  elif [ "$BEFORE" != "$KIL_BRANCH" ] && [ "$KIL_BRANCH" != "$KIL_DEFAULT" ] && [ -z "$asked" ]; then
    TICKET=$(kil_ticket)
    text=$(
      if [ -n "$TICKET" ]; then
        printf 'keep-it-linear: the branch "%s" belongs to\n' "$KIL_BRANCH"
        kil_describe
        echo "If the work starts now, read the ticket and correct its status if it is wrong."
      else
        printf 'keep-it-linear: no ticket for the new branch "%s".\n' "$KIL_BRANCH"
        kil_describe
        echo "If this work needs a ticket, search Linear first, then propose one or ask. If it needs none, say nothing about it."
      fi
    )
    [ -n "$AGENT" ] || kil_record_set '.asked = true'
  fi

  if [ "$(kil_get "$KIL_RECORD" .none)" = true ]; then text=""; fi
  if [ -n "$text" ]; then
    [ -n "$(kil_ticket)" ] || text="$text
$(kil_link_help)"
    text="$text
Use the keep-it-linear update skill for each change.
$(kil_footer "$SESSION_ID")"
    if [ -n "$AGENT" ]; then
      # Only the main agent gets reminders. A pull request event has no other
      # trace, so the end of the turn gives its text.
      [ -n "$PR_ACTION" ] && kil_session_set '.pending = $t' --arg t "$text"
      text=""
    fi
  fi
  kil_save_record
  kil_save_session
  kil_muted && return
  [ -n "$text" ] && kil_emit_context PostToolUse "$text"
}

case $TOOL in
Bash) shell_command ;;
mcp__*[Ll]inear*) linear_write ;;
esac
exit 0
