#!/bin/bash
# keep-it-linear, PostToolUse hook: sees Linear writes, pushes, pull request
# events, releases and new branches. It gives one reminder for a key moment.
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
# folder of the shell, so for a pull request only "cd" counts. For a pull
# request and a release, a repo with no config is not replaced by another one.
use_command_repo() {
  local path dir words='cd|git -C' strict="$PR_LINE$REL_KIND"
  case $PR_LINE$REL_KIND in "" | tag) ;; *) words="cd" ;; esac
  while IFS= read -r path; do
    path=${path#[\"\']}
    path=${path%[\"\']}
    # shellcheck disable=SC2088  # the text of the command has a literal "~"
    case $path in "~" | "~/"*) path=$HOME${path#"~"} ;; esac
    dir=$(cd "$CWD" && cd "$path" && pwd) || continue
    kil_repo "$dir" || continue
    kil_config && return 0
    [ -z "$strict" ] || return 1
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

# The project of a project update: a name of the config, another text from the
# write, or nothing when the write has only an ID that nobody can read.
update_project() {
  printf '%s' "$INPUT" | jq -r --argjson c "$KIL_CONFIG" --arg response "$RESPONSE" '
    def texts: strings, (objects | .name, .id | strings);
    ([.tool_input | .project, .projectName, .projectId, .project_id | texts | select(. != "")]
      + [$response | fromjson? | .. | objects | .project? | texts]) as $given
    | [$given[] as $g | $c.projects[]
        | select((.name | ascii_downcase) == ($g | ascii_downcase)
          or (($g | length) > 7 and (.url | ascii_downcase | contains($g | ascii_downcase)))) | .name][0]
      // [$given[] | select(test("^[0-9a-fA-F]{8}-[0-9a-fA-F-]{27}$") | not)][0] // ""'
}

# Gives a text about a Linear write. A subagent does not get it, so the end of
# the turn gives it. Needs the session, and saves it.
linear_text() {
  local text="$1
Use the keep-it-linear update skill for each change."
  [ -z "$AGENT" ] || kil_session_set '.pending = (if .pending then .pending + "\n\n" else "" end) + $t' --arg t "$text"
  kil_save_session
  [ -n "$AGENT" ] || kil_muted "$SESSION_ID" || kil_emit_context PostToolUse "$text
$(kil_footer "$SESSION_ID")"
}

# Sets BLOCKED to a text when this write gave a ticket a "blocked" status. Once
# for each ticket, until the ticket gets another status.
blocked_ticket() { # ticket or ""
  local status key project=""
  BLOCKED=""
  # With only the ID of a status, the answer of Linear can have its name.
  status=$(printf '%s' "$INPUT" | jq -r --arg response "$RESPONSE" '
    def names: strings, (objects | .name | strings);
    [.tool_input | .. | objects | .state, .status, .stateName, .statusName | names] as $names
    | if any($names[]; test("^[0-9a-fA-F-]{36}$") | not) then $names
      elif any(.tool_input | .. | objects; .stateId or .statusId or .state or .status)
      then [$response | fromjson? | .. | objects | .state, .status | names] else [] end | .[]')
  [ -n "$status" ] || return
  key=${1:-$(kil_get "$INPUT" '.tool_input | (.id // .issueId // .issue.id // .issue // "") | strings')}
  if ! printf '%s\n' "$status" | grep -qi 'blocked' || printf '%s\n' "$status" | grep -qiE '(un|not )blocked'; then
    kil_session_set '.blocked = ((.blocked // []) - [$k])' --arg k "$key"
    return
  fi
  printf '%s' "$KIL_SESSION" | jq -e --arg k "$key" '(.blocked // []) | index([$k])' >/dev/null && return
  kil_session_set '.blocked = ((.blocked // []) + [$k])[-50:]' --arg k "$key"
  [ -z "$1" ] || [ "$1" != "$(kil_ticket)" ] || project=$(branch_project)
  kil_updated "$SESSION_ID" "$project" && return
  BLOCKED="keep-it-linear: ${1:-a ticket} is blocked. If this holds up its project, post a project update: what blocks, and what is needed."
}

branch_project() {
  jq -rn --argjson c "$KIL_CONFIG" --argjson r "$KIL_RECORD" '$r.project // $c.default.project // ""'
}

is_other_work() {
  [ -n "$(kil_ticket)" ] || return 1
  [ -n "$ticket" ] && [ "$ticket" != "$(kil_ticket)" ] && return
  case $action in
  createissue) return ;;
  saveissue) [ -z "$id" ] && return ;;
  esac
  return 1
}

linear_write() {
  local action id="" ticket BLOCKED=""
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
  case $action in
  *projectupdate | *statusupdate)
    [ "$(kil_get "$INPUT" '.tool_input.type | strings')" = initiative ] ||
      kil_add_update "$SESSION_ID" "$(update_project)"
    ;;
  *issue) blocked_ticket "$ticket" ;;
  esac

  # A change to another ticket, or a new ticket beside the linked one, does
  # not say anything about the work on this branch.
  if ! is_other_work; then
    kil_mark_synced
    kil_session_set 'del(.pending)'
    kil_save_record
  fi
  if [ -n "$BLOCKED" ]; then linear_text "$BLOCKED"; else kil_save_session; fi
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
  [ "$PR_STATE" = merged ] || return
  echo "Check that the doc describes what shipped."
  # Work with no ticket and no project of its own can be a chore.
  [ -n "$TICKET$(kil_get "$KIL_RECORD" '.project // .doc')" ] || return
  kil_updated "$SESSION_ID" "$(branch_project)" ||
    echo "Post a project update: what changed and what is next. Skip it for a chore."
}

# --------------------------------------------------------------- a release

# Prints each command that can ship something, one on a line.
release_lines() {
  case $COMMAND in *release* | *workflow* | *push*) ;; *) return ;; esac
  plain_command |
    grep -oE '(^|[;&|(])[[:space:]]*(([A-Za-z_][A-Za-z0-9_]*=[^[:space:]]*|then|do|else|if|!|time)[[:space:]]+)*(gh[[:space:]]+((-R|--repo)[[:space:]=]+[^[:space:]]+[[:space:]]+)?(release[[:space:]]+(create|new|edit)|workflow[[:space:]]+run)|git([[:space:]]+-[cC][[:space:]]+[^[:space:]]+)*[[:space:]]+push)([[:space:]][^;&|]*)?'
}

# A name that is safe in the text of a reminder, or nothing for a variable.
plain_name() {
  case $1 in TEXT | *'$'* | *'`'*) return ;; esac
  printf '%s' "$1" | tr -cd 'A-Za-z0-9._/@+-' | cut -c1-80
}

gh_failed() {
  response_failed || printf '%s\n' "$RESPONSE" |
    grep -qiE '^(X |GraphQL:|HTTP [45]|failed |could not |error|fatal:|release not found|a release with the same tag|unknown (flag|command|shorthand)|To get started with GitHub CLI)'
}

# Where does a "gh workflow run" deploy? Prints deploy, maybe or nothing.
workflow_kind() { # workflow name, then its inputs as key=value
  local name input key value unclear="" target=""
  name=$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]')
  shift
  for input in "$@"; do
    input=$(printf '%s' "$input" | tr '[:upper:]' '[:lower:]')
    key=${input%%=*} value=${input#*=}
    case $key=$value in dry_run=true | dry-run=true | dryrun=true) return ;; esac
    case $key in
    env | environment | target | target_env | target_environment | deploy_env | stage)
      case $value in
      prod | production) target=prod ;;
      text | *'$'* | *'`'*) unclear=1 ;;
      *) return ;;
      esac
      ;;
    *) case $value in prod | production) target=${target:-prod} ;; esac ;;
    esac
  done
  if [ -n "$target" ]; then
    echo deploy
  elif printf '%s' "$name" | grep -qE '(^|[^a-z])(dev|development|staging|preview|test|draft|drafter)([^a-z]|$)'; then
    return
  elif [ -z "$unclear" ] && printf '%s' "$name" | grep -qE '(^|[^a-z])(prod|production)([^a-z]|$)'; then
    echo deploy
  elif printf '%s' "$name" | grep -qE '(^|[^a-z])(release|deploy|publish|prod|production)([^a-z]|$)'; then
    echo maybe
  fi
}

# Reads one "gh release" or "gh workflow run" command that worked.
gh_release_event() { # line
  local word i what="" name="" draft="" repo="" url="" kind=""
  local -a words fields=()
  read -ra words <<<"${1#*gh}"
  for ((i = 0; i < ${#words[@]}; i++)); do
    word=${words[i]%)}
    case $what:$word in
    *:--help | *:-h | *:--dry-run) return ;;
    *:-R | *:--repo) i=$((i + 1)) repo=${words[i]:-} ;;
    *:--repo=*) repo=${word#*=} ;;
    workflow:-f | workflow:-F | workflow:--field | workflow:--raw-field) i=$((i + 1)) fields+=("${words[i]:-}") ;;
    workflow:--field=* | workflow:--raw-field=*) fields+=("${word#*=}") ;;
    workflow:-[fF]?*) fields+=("${word:2}") ;;
    *:-d | *:--draft | *:--draft=true) draft=true ;;
    *:--draft=*) draft=false ;;
    *:-n | *:--notes | *:-F | *:--notes-file | *:--notes-start-tag | *:--target | *:-t | *:--title | *:--tag | *:--discussion-category | *:-r | *:--ref | *'>') i=$((i + 1)) ;;
    *:-* | *'>'* | *:'<'* | *:) ;;
    :release | :workflow) what=$word ;;
    release:create | release:new | release:edit) [ "$what" = release ] && what=$word || name=${name:-$word} ;;
    workflow:run) [ -z "$name" ] && [ "${words[i - 1]}" = workflow ] || name=${name:-$word} ;;
    *) name=${name:-$word} ;;
    esac
  done
  repo=${repo%)}
  if [ "$what" = workflow ]; then
    gh_failed && return
    kind=$(workflow_kind "$name" ${fields[@]+"${fields[@]}"})
    [ -n "$kind" ] || return
    # A release in the same command says more than its deploy.
    [ "$REL_KIND" != release ] || return
    url=$(printf '%s\n' "$RESPONSE" | grep -oE 'https://[^[:space:]"]+/actions/runs/[0-9]+' | tail -n 1)
    url=${url%/actions/runs/*}
  else
    case $what:$draft in create:true | new:true | edit:true | edit:) return ;; esac
    kind=release
    name=$(plain_name "$name")
    url=$(printf '%s\n' "$RESPONSE" | grep -oE 'https://[^[:space:]"]+/releases/tag/[^[:space:]"]+' |
      { if [ -n "$name" ]; then grep -E -- "/tag/$(printf '%s' "$name" | sed 's/[.+]/\\&/g')\$"; else cat; fi; } | tail -n 1)
    [ -n "$url" ] || ! gh_failed || return
    [ -n "$name" ] || name=${url##*/releases/tag/}
    url=${url%/releases/tag/*}
  fi
  # The value of a variable is not known, but the output can have the repo.
  case $repo in TEXT | *'$'* | *'`'*) repo=${url:-unknown} ;; esac
  REL_KIND=$kind REL_NAME=$(plain_name "$name") REL_REPO=$repo
}

# Reads one "git push" that worked. Adds the names that can be a version tag.
tag_push_event() { # line
  local word i remote="" names="" all=""
  local -a words
  printf '%s\n' "$RESPONSE" | grep -qE '^(error:|fatal:|Everything up-to-date)|! \[' && return
  response_failed && return
  read -ra words <<<"${1#*push}"
  for ((i = 0; i < ${#words[@]}; i++)); do
    word=${words[i]%)}
    case $word in
    -d | --delete | -n | --dry-run | --help | -h) return ;;
    --tags | --follow-tags | --mirror) all=1 ;;
    -o | --push-option | --receive-pack | --exec | --repo | *'>') i=$((i + 1)) ;;
    -* | *'>'* | tag | :* | "") ;;
    *)
      case $word in TEXT | *'$'* | *'`'*) all=1 ;; esac
      if [ -z "$remote" ]; then remote=$word; else names="$names${word##*:}"$'\n'; fi
      ;;
    esac
  done
  [ -z "$all" ] || names="$names$(printf '%s\n' "$RESPONSE" | sed -nE 's/.*\[new tag\].* -> ([^[:space:]]+).*/\1/p')"
  names=$(printf '%s\n' "$names" | sed -E 's#^\+?(refs/tags/)?##' |
    grep -E '^([A-Za-z0-9._/@+-]*[-_@/])?v?[0-9]+\.[0-9]+(\.[0-9]+)*([-+.][0-9A-Za-z.+-]+)?$')
  [ -n "$names" ] && [ -z "$REL_KIND" ] || return
  REL_KIND=tag REL_TAGS=$names
}

# Sets REL_KIND for a command that shipped something: release, deploy, maybe (a
# workflow that can be a deploy) or tag (REL_TAGS has names that can be tags).
# Sets REL_NAME, and REL_REPO when the command names a repo.
release_event() {
  local line
  REL_KIND="" REL_NAME="" REL_REPO="" REL_TAGS=""
  while IFS= read -r line; do
    if printf '%s' "$line" | grep -qE '(^|[^A-Za-z0-9_-])gh[[:space:]]'; then
      gh_release_event "$line"
    elif [ -n "$line" ]; then
      tag_push_event "$line"
    fi
  done <<<"$(release_lines)"
}

# Finds the repo of the command, or for a release the repo that it names, from
# the folders of this session.
use_repo() {
  local folder
  if [ -n "$REL_REPO" ]; then
    use_command_repo && is_this_repo "$REL_REPO" && return
    while IFS= read -r folder; do
      { [ -n "$folder" ] && kil_repo "$folder" && is_this_repo "$REL_REPO" && kil_config; } || continue
      # The pull request of this command belongs to another repo.
      PR_LINE=""
      return
    done < <(
      kil_folders "$SESSION_ID"
      printf '%s\n' "$CWD"
    )
    REL_KIND=""
  fi
  use_command_repo
}

# Is this release news? Needs the session. A branch can have the name of a
# version, so a tag must exist. A workflow in the hour after a release is almost
# always the deploy of that release.
release_is_new() {
  local tag now
  now=$(date +%s)
  if [ "$REL_KIND" = tag ]; then
    while IFS= read -r tag; do
      git -C "$KIL_TOP" show-ref --verify --quiet "refs/tags/$tag" && REL_NAME=$(plain_name "$tag")
    done <<<"$(printf '%s\n' "$REL_TAGS" | sort -V)"
    [ -n "$REL_NAME" ] || return 1
    REL_KIND=release
  fi
  if [ "$REL_KIND" = release ] && [ -n "$REL_NAME" ]; then
    printf '%s' "$KIL_SESSION" | jq -e --arg n "$REL_NAME" '(.released // []) | index([$n])' >/dev/null && return 1
    kil_session_set '.released = ((.released // []) + [$n])[-50:]' --arg n "$REL_NAME"
  else
    printf '%s' "$KIL_SESSION" | jq -e --argjson now "$now" '(.releasedAt // 0) > $now - 3600' >/dev/null && return 1
  fi
  kil_session_set '.releasedAt = $now' --argjson now "$now"
}

release_text() {
  local what
  case $REL_KIND in
  release) what="you published ${REL_NAME:+the release }${REL_NAME:-a release}." ;;
  deploy) what="you started a production deploy${REL_NAME:+ ($REL_NAME)}." ;;
  *) what="you started ${REL_NAME:-a workflow}. If it ships to users, treat it as a release. If it does not, ignore this." ;;
  esac
  echo "keep-it-linear: $what It can hold the work of many branches and projects, not only this branch."
  case $(cd "$CWD" && pwd -P)/ in "$(cd "$KIL_TOP" && pwd -P)"/*) ;; *) echo "  repo     $(plain_name "${KIL_TOP##*/}")" ;; esac
  echo "Find its tickets: read the release notes and the commits since the release before it. Then correct each wrong status, and each doc that is now wrong."
  if kil_updated "$SESSION_ID"; then
    echo "A project update was just made. Post one only for a project in this release that has none."
  else
    echo "Post a project update for each project with notable work in this release."
  fi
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
  release_event
  mute_command
  use_repo || return
  load_all
  [ -z "$REL_KIND" ] || release_is_new || REL_KIND=""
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
  elif [ -z "$REL_KIND" ] && [ "$KIL_BRANCH" != "$KIL_DEFAULT" ] && ! kil_asked; then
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
  # A release is about more than this branch, so its text is the only one, also
  # for a branch that needs no ticket.
  if [ -n "$REL_KIND" ]; then
    text=$(release_text)
    help=""
    [ "$KIL_BRANCH" != "$KIL_DEFAULT" ] || kil_mark_reminded
  fi
  if [ -n "$text" ]; then
    [ -z "$help" ] || [ -n "$(kil_ticket)" ] || text="$text
$(kil_link_help)"
    text="$text
Use the keep-it-linear update skill for each change."
    if [ -n "$AGENT" ]; then
      # Only the main agent gets reminders. A pull request event and a release
      # have no other trace, so the end of the turn gives their text.
      [ -n "$PR_ACTION$REL_KIND" ] && kil_session_set '.pending = (if .pending then .pending + "\n\n" else "" end) + $t' --arg t "$text"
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
