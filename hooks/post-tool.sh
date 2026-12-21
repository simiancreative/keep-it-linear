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

# Finds the repo of a shell command: the last "cd" or "git -C" that names a
# folder with a set-up repo, else the folder of the hook. "gh" works in the
# folder of the shell, so for a pull request only "cd" counts, and a repo with
# no config is not replaced by another one.
use_command_repo() {
  local path dir words='cd|git -C'
  [ -z "$PR_LINE" ] || words="cd"
  while IFS= read -r path; do
    path=${path#[\"\']}
    path=${path%[\"\']}
    # shellcheck disable=SC2088  # the text of the command has a literal "~"
    case $path in "~" | "~/"*) path=$HOME${path#"~"} ;; esac
    dir=$(cd "$CWD" && cd "$path" && pwd) || continue
    kil_repo "$dir" || continue
    kil_config && return 0
    [ -z "$PR_LINE" ] || return 1
  done < <(printf '%s\n' "$COMMAND" |
    grep -oE "(^|[;&|([:space:]])($words)[[:space:]]+(\"[^\"]+\"|'[^']+'|[^[:space:];&|)]+)" |
    sed -E 's/^[;&|([:space:]]*(cd|git -C)[[:space:]]+//' | sed '1!G;h;$!d')
  kil_repo "$CWD" && kil_config
}

start_time() {
  kil_transcript_start "$(kil_get "$INPUT" .transcript_path)" || echo $(($(date +%s) - 300))
}

load_all() {
  [ -n "${KIL_LOCKED:-}" ] || kil_lock || exit 0
  kil_load_session "$SESSION_ID" "$(start_time)"
  kil_load_commits
  kil_load_record
}

# -------------------------------------------------------- a Linear tool call

# Loads the branch with this ticket, also when it is not checked out: the agent
# can update the ticket after it went back to main.
use_ticket_branch() { # ticket
  local file
  kil_lock || exit 0
  while IFS= read -r file; do
    KIL_RECORD=$(kil_read "$file")
    KIL_BRANCH=$(kil_get "$KIL_RECORD" .branch)
    [ -n "$KIL_BRANCH" ] && [ "$(kil_ticket)" = "$1" ] || continue
    load_all
    return 0
  done < <(ls -t "$KIL_STATE"/branches/*.json)
  kil_unlock
  return 1
}

# Which folder does the write belong to? The one with the ticket of the write.
# A write with no ticket belongs to the last folder with work that Linear does
# not have, else to the last folder. Loads the folder.
use_ticket_repo() { # ticket or ""
  local folder first="" branch current
  while IFS= read -r folder; do
    { [ -n "$folder" ] && kil_repo "$folder" && kil_config; } || continue
    first=${first:-$folder}
    load_all
    if [ -n "$1" ]; then
      [ "$(kil_ticket)" = "$1" ] && return
      kil_unlock
      use_ticket_branch "$1" && return
    else
      [ "$(kil_count behind)" -gt 0 ] && return
    fi
    kil_unlock
  done < <(
    kil_folders "$SESSION_ID"
    printf '%s\n' "$CWD"
  )
  [ -n "$first" ] && kil_repo "$first" && kil_config || return 1
  load_all
  [ -z "$1" ] || return 0
  # Else the last branch of this session with such work.
  current=$KIL_BRANCH
  while IFS= read -r branch; do
    [ -n "$branch" ] || continue
    KIL_BRANCH=$branch
    load_all
    [ "$(kil_count turn)" -gt 0 ] && return
  done <<<"$(kil_get "$KIL_SESSION" '(.visited // []) | reverse | .[]')"
  KIL_BRANCH=$current
  load_all
}

linear_write() {
  local action id="" ticket
  action=$(printf '%s' "${TOOL##*__}" | tr '[:upper:]' '[:lower:]' | tr -d '_-')
  action=${action#linear}
  printf '%s' "$action" |
    grep -qE '^(save|create|add|update|edit|post|bulkupdate)(issue|document|comment|project|projectupdate|statusupdate|milestone|projectmilestone)$' || return
  RESPONSE=$(response_text)
  response_failed && return
  printf '%s\n' "$RESPONSE" | head -n 1 | grep -qiE '^(MCP )?error' && return

  id=$(kil_get "$INPUT" '.tool_input | (.id // .issueId // .issue // .issueIdentifier) | strings')
  ticket=""
  [[ "$id" =~ ^[A-Za-z][A-Za-z0-9]*-[0-9]+$ ]] && ticket=$(printf '%s' "$id" | tr '[:lower:]' '[:upper:]')
  use_ticket_repo "$ticket" || return

  # A change to another ticket, or a new ticket beside the linked one, does
  # not say anything about the work on this branch.
  if [ -n "$(kil_ticket)" ]; then
    [ -n "$ticket" ] && [ "$ticket" != "$(kil_ticket)" ] && return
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

# Prints the command with no quoted text, no heredoc and no comment, and with
# each continued line joined. So a word of a message is never read as a part of
# the command. A quoted word with only simple characters stays.
plain_command() {
  printf '%s\n' "$COMMAND" | awk '
    function quoted(t) {
      if (t ~ /^\$\([[:space:]]*gh[[:space:]]/) return t
      return t ~ /^[A-Za-z0-9_.\/:#@=+,%~-]+$/ ? t : "TEXT"
    }
    end != "" { line = $0; gsub(/^[[:space:]]+|[[:space:]]+$/, "", line); if (line == end) end = ""; next }
    {
      line = $0
      if (match(line, /<<-?[[:space:]]*["\047\\]?[A-Za-z_][A-Za-z0-9_]*["\047]?/) && substr(line, RSTART, 3) != "<<<") {
        end = substr(line, RSTART, RLENGTH)
        gsub(/[^A-Za-z0-9_]/, "", end)
        line = substr(line, 1, RSTART - 1) substr(line, RSTART + RLENGTH)
      }
      all = all line "\n"
    }
    END {
      n = length(all); out = ""; last = "\n"
      for (i = 1; i <= n; i++) {
        c = substr(all, i, 1)
        if (c == "\\") {
          i++; c = substr(all, i, 1); c = (c == "\n") ? " " : "_"
        } else if (c == "#" && last ~ /[[:space:]]/) {
          while (i < n && substr(all, i + 1, 1) != "\n") i++
          c = ""
        } else if (c == "\"" || c == "\047") {
          q = c; text = ""
          for (i++; i <= n && (c = substr(all, i, 1)) != q; i++) {
            if (q == "\"" && c == "\\") { i++; c = c substr(all, i, 1) }
            text = text c
          }
          c = quoted(text)
        }
        out = out c
        if (c != "") last = substr(c, length(c), 1)
      }
      printf "%s", out
    }'
}

# Prints the last "gh pr" command that changes a pull request.
pull_request_line() {
  plain_command |
    grep -oE '(^|[;&|(])[[:space:]]*([A-Za-z_]+=[^[:space:]]* )*gh[[:space:]]+((-R|--repo)[[:space:]]+[^[:space:]]+[[:space:]]+)?pr[[:space:]]+(create|ready|merge|close|reopen)([^;&|]*)' |
    tail -n 1
}

# Is owner/name (or a link to it) a remote of this repo?
is_this_repo() {
  local name
  name=$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]' | sed -E 's#(\.git)?/*$##; s#.*[/:]([^/:]+/[^/]+)$#\1#')
  git -C "$KIL_TOP" remote -v | awk '{print tolower($2)}' |
    sed -E 's#(\.git)?/*$##; s#.*[/:]([^/:]+/[^/]+)$#\1#' | grep -qxF -- "$name"
}

# For a "gh pr" command that worked, sets PR_ACTION, PR_NUMBER and PR_ARG (the
# pull request that the command names: a number, a link or a branch), and
# PR_HEAD for a new one.
pull_request_event() {
  local rest word i repo=""
  local -a words
  PR_ACTION="" PR_NUMBER="" PR_ARG="" PR_HEAD=""
  [ -n "$PR_LINE" ] || return 1
  rest=$(printf '%s' "$PR_LINE" | sed -E 's/.*[[:space:]]pr[[:space:]]+(create|ready|merge|close|reopen)/\1/')
  printf '%s' "$rest" | grep -qE '(^|[[:space:]])(--help|-h|--disable-auto|--dry-run)([[:space:]]|$)' && return 1
  response_failed && return 1

  read -ra words <<<"${PR_LINE#*gh}"
  for ((i = 0; i < ${#words[@]}; i++)); do
    word=${words[i]%)}
    case $word in
    -R | --repo) i=$((i + 1)) repo=${words[i]:-} ;;
    --repo=*) repo=${word#*=} ;;
    -H | --head) i=$((i + 1)) PR_HEAD=${words[i]:-} ;;
    --head=*) PR_HEAD=${word#*=} ;;
    -b | --body | -F | --body-file | -t | --title | --subject | -A | --author-email | --match-head-commit | -c | --comment | *'>') i=$((i + 1)) ;;
    -* | *'>'* | '<'* | "" | pr) ;;
    create | ready | merge | close | reopen) [ -n "$PR_ACTION" ] && PR_ARG=${PR_ARG:-$word} || PR_ACTION=$word ;;
    *) PR_ARG=${PR_ARG:-$word} ;;
    esac
  done

  if [ "$PR_ACTION" = create ]; then
    PR_ARG=""
    PR_HEAD=${PR_HEAD%)}
    PR_HEAD=${PR_HEAD#*:}
    printf '%s\n' "$RESPONSE" | grep -qi 'already exists' && return 1
    PR_NUMBER=$(printf '%s\n' "$RESPONSE" | grep -oE 'https://[^[:space:]]+/pull/[0-9]+' | tail -n 1 | grep -oE '[0-9]+$')
    [ -n "$PR_NUMBER" ] || return 1
  else
    printf '%s\n' "$RESPONSE" |
      grep -qiE '^(X |GraphQL:|failed |could not |no pull requests? found|error|HTTP [45]|.*is not mergeable)' && return 1
    case $PR_ARG in
    https://*/pull/[0-9]*)
      repo=${PR_ARG%%/pull/*}
      PR_NUMBER=$(printf '%s' "${PR_ARG##*/pull/}" | grep -oE '^[0-9]+')
      ;;
    "") PR_NUMBER=$(printf '%s\n' "$RESPONSE" | grep -oiE '(pull request [^[:space:]]*#|/pull/)[0-9]+' | tail -n 1 | grep -oE '[0-9]+$') ;;
    *) PR_NUMBER=$(printf '%s' "$PR_ARG" | grep -oE '^#?[0-9]+$' | tr -d '#') ;;
    esac
    [ "$PR_ACTION" = ready ] && printf '%s' "$rest" | grep -q -- '--undo' && PR_ACTION=draft
    [ "$PR_ACTION" = merge ] && printf '%s' "$rest" | grep -q -- '--auto' && PR_ACTION=auto
  fi
  [ -z "$repo" ] || is_this_repo "$repo"
}

# The branch where the command ran: "gh pr merge -d" switches to main, so then
# it is the branch from before the command.
command_branch() {
  if [ -n "$BEFORE" ] && { [ "$KIL_BRANCH" = "$KIL_DEFAULT" ] ||
    printf '%s' "$PR_LINE" | grep -qE '[[:space:]](-d|--delete-branch)([[:space:]]|$)'; }; then
    printf '%s' "$BEFORE"
  else
    printf '%s' "$KIL_BRANCH"
  fi
}

# Prints the branch of a pull request, or nothing when it is not known. A "?"
# before the branch says that it is only possible: the plugin did not see the
# pull request open, and the branch has no other one.
pull_request_branch() {
  local file branch number
  if [ "$PR_ACTION" = create ]; then
    # The value of a variable is not known here. It is almost always the
    # current branch.
    case $PR_HEAD in "" | TEXT | *'$'* | *'`'*) PR_HEAD=$KIL_BRANCH ;; esac
    [ "$PR_HEAD" = "$KIL_BRANCH" ] || [ -f "$(kil_record_file "$PR_HEAD")" ] ||
      git -C "$KIL_TOP" show-ref --verify --quiet "refs/heads/$PR_HEAD" || return
    printf '%s' "$PR_HEAD"
    return
  fi
  if [ -n "$PR_NUMBER" ]; then
    for file in "$KIL_STATE"/branches/*.json; do
      jq -e --arg n "$PR_NUMBER" '(.pr.number | tostring) == $n' "$file" >/dev/null &&
        jq -r .branch "$file" && return
    done
  fi
  branch=$(command_branch)
  if [ -z "$PR_ARG" ]; then
    printf '%s' "$branch"
  elif [ -n "$PR_NUMBER" ]; then
    [ "$branch" != "$KIL_DEFAULT" ] || return
    number=$(kil_read "$(kil_record_file "$branch")" | jq -r '.pr | if . == null then "none" elif .number then "other" else .state end')
    case $number in
    open) printf '%s' "$branch" ;;
    none) printf '?%s' "$branch" ;;
    esac
  elif { [ -f "$(kil_record_file "$PR_ARG")" ] ||
    git -C "$KIL_TOP" show-ref --verify --quiet "refs/heads/$PR_ARG"; }; then
    printf '%s' "$PR_ARG"
  fi
}

# Sets PR_WHAT and PR_STATE from PR_ACTION.
pull_request_words() {
  PR_STATE=open
  case $PR_ACTION in
  create) PR_WHAT="opened" ;;
  ready) PR_WHAT="is ready for review" ;;
  draft) PR_WHAT="is a draft again" ;;
  reopen) PR_WHAT="opened again" ;;
  auto) PR_WHAT="merges when its checks pass" ;;
  merge) PR_WHAT="merged" PR_STATE=merged ;;
  close) PR_WHAT="closed with no merge" PR_STATE=closed ;;
  esac
}

# Writes the state of the pull request in the record.
save_pull_request() {
  PR_NUMBER=${PR_NUMBER:-$(kil_get "$KIL_RECORD" .pr.number)}
  # The default branch has no pull request of its own.
  [ "$KIL_BRANCH" = "$KIL_DEFAULT" ] ||
    kil_record_set '.pr = {number: ($n | tonumber? // null), state: $s}' --arg n "$PR_NUMBER" --arg s "$PR_STATE"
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
  if [ -n "$PR_MAYBE" ]; then
    printf 'keep-it-linear: a pull request %s (#%s). If it is the pull request%s, judge what Linear needs. If it is other work, ignore the names below.\n' "$PR_WHAT" "$PR_NUMBER" "$who"
  else
    printf 'keep-it-linear: a pull request %s%s. Judge what Linear needs.\n' "$PR_WHAT" "$who"
  fi
  kil_describe
  if [ -n "$TICKET" ]; then
    echo "Read the ticket first, and correct the status only if it is wrong: the GitHub integration can be first."
  fi
  [ "$PR_STATE" = merged ] && echo "Check that the doc describes what shipped."
}

# The mute command cannot write in a sandbox, and it knows only one repo. So
# the hook sees the command and stops the reminders of the whole session.
mute_command() {
  local line
  [[ "$SESSION_ID" =~ ^[A-Za-z0-9_-]+$ ]] || return
  line=$(printf '%s\n' "$COMMAND" | grep -oE '[^[:space:];&|]+[[:space:]]+mute[[:space:]][^;&|]*' |
    grep -E -- "--session[[:space:]]+[\"']?$SESSION_ID([\"'[:space:])]|\$)" | tail -n 1)
  [ -n "$line" ] || return
  if printf '%s' "$line" | grep -q -- '--off'; then
    kil_set_muted "$SESSION_ID" off
  else
    kil_set_muted "$SESSION_ID" on
  fi
}

# Writes down which commits belong to the branch, and to the branch that the
# agent just left. So they stay its work when another branch starts from it, or
# after a merge.
leave_branch() {
  local current=$KIL_BRANCH
  if [ -n "$BEFORE" ] && [ "$BEFORE" != "$KIL_BRANCH" ] && [ "$BEFORE" != "$KIL_DEFAULT" ] &&
    git -C "$KIL_TOP" show-ref --verify --quiet "refs/heads/$BEFORE"; then
    KIL_BRANCH=$BEFORE
    kil_load_commits
    kil_load_record
    kil_mark_own
    kil_save_record
    KIL_BRANCH=$current
    kil_load_commits
    kil_load_record
  fi
  kil_mark_own
  kil_visit
}

shell_command() {
  local text="" help="" before_sha branch
  COMMAND=$(kil_get "$INPUT" '.tool_input.command | if type == "array" then join(" ") else . end')
  RESPONSE=$(response_text)
  PR_LINE=$(pull_request_line)
  mute_command
  use_command_repo || return
  load_all
  BEFORE=$(printf '%s' "$KIL_SESSION" | jq -r --arg top "$KIL_TOP" '.dirs[$top] // empty')
  kil_session_set '.dirs[$top] = $branch' --arg top "$KIL_TOP" --arg branch "$KIL_BRANCH"
  kil_set_active "$SESSION_ID"
  leave_branch

  kil_load_remote
  before_sha=$(kil_get "$KIL_RECORD" .remote)
  kil_record_set '.remote = $r' --arg r "$KIL_REMOTE"

  pull_request_event || PR_ACTION=""
  if [ -n "$PR_ACTION" ]; then
    pull_request_words
    branch=$(pull_request_branch)
    PR_MAYBE=""
    case $branch in "?"*) PR_MAYBE=1 branch=${branch#"?"} ;; esac
    if [ -z "$branch" ]; then
      text="keep-it-linear: a pull request $PR_WHAT (${PR_NUMBER:+#}${PR_NUMBER:-$PR_ARG}). It is not known to belong to a branch of this repo. If it has a ticket or a doc in Linear, judge what they need."
    else
      if [ "$branch" != "$KIL_BRANCH" ]; then
        # The commits that came to main with this merge get no second reminder.
        [ "$PR_ACTION" = merge ] && [ "$KIL_BRANCH" = "$KIL_DEFAULT" ] && kil_mark_reminded
        kil_save_record
        KIL_BRANCH=$branch
        kil_load_commits
        kil_load_record
      fi
      [ -n "$PR_MAYBE" ] || save_pull_request
      text=$(pull_request_text)
      help=1
      kil_set_asked
      kil_mark_reminded
    fi
  elif [ -n "$KIL_REMOTE" ] && [ "$KIL_REMOTE" != "$before_sha" ] && [ "$(kil_count pushed)" -gt 0 ] &&
    [ "$KIL_REMOTE" = "$(git -C "$KIL_TOP" rev-parse HEAD)" ] && kil_was_pushed; then
    text=$(
      printf 'keep-it-linear: you pushed %s that Linear does not have.\n' "$(kil_plural "$(kil_count pushed)" commit)"
      kil_describe
      echo "Judge what is needed: a status, a comment, a doc or project update, a new ticket. Read the ticket first. If nothing is needed, continue."
    )
    help=1
    # A subagent does not get the text, so the end of the turn asks.
    if [ -z "$AGENT" ]; then
      kil_mark_reminded
      kil_set_asked
    fi
  elif [ "$KIL_BRANCH" != "$KIL_DEFAULT" ] && ! kil_asked; then
    text=$(
      if [ -n "$(kil_ticket)" ]; then
        printf 'keep-it-linear: the branch "%s" belongs to\n' "$KIL_BRANCH"
        kil_describe
        echo "If the work starts now, read the ticket and correct its status if it is wrong."
      else
        printf 'keep-it-linear: no ticket for the %sbranch "%s".\n' "${KIL_RECORD_NEW:+new }" "$KIL_BRANCH"
        kil_describe
        echo "If this work needs a ticket, search Linear first, then propose one or ask. If it needs none, say nothing about it."
      fi
    )
    help=1
    [ -n "$AGENT" ] || kil_set_asked
  fi

  if [ "$(kil_get "$KIL_RECORD" .none)" = true ]; then text=""; fi
  if [ -n "$text" ]; then
    [ -z "$help" ] || [ -n "$(kil_ticket)" ] || text="$text
$(kil_link_help)"
    text="$text
Use the keep-it-linear update skill for each change."
    if [ -n "$AGENT" ]; then
      # Only the main agent gets reminders. A pull request event has no other
      # trace, so the end of the turn gives its text.
      [ -n "$PR_ACTION" ] && kil_session_set '.pending = (if .pending then .pending + "\n\n" else "" end) + $t' --arg t "$text"
      text=""
    fi
  fi
  kil_save_record
  kil_save_session
  kil_muted "$SESSION_ID" && return
  [ -n "$text" ] && kil_emit_context PostToolUse "$text
$(kil_footer "$SESSION_ID")"
}

case $TOOL in
Bash) shell_command ;;
mcp__*[Ll]inear*) linear_write ;;
esac
exit 0
