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

# The input of the hook, then the answer of the tool as a JSON string. An answer
# has private text and can be long, so it is never an argument of a command:
# each user of the computer can read those.
input_and_response() {
  printf '%s\n' "$INPUT"
  printf '%s' "$RESPONSE" | jq -Rs .
}

# The project of a project update: a name of the config, another text from the
# write, or nothing when the write has only an ID that nobody can read.
update_project() {
  input_and_response | jq -rs --argjson c "$KIL_CONFIG" "$KIL_JQ_NAME"'
    .[1] as $response | .[0] |
    def texts: strings, (objects | .name, .id | strings);
    # The part of a project link that names the project: "billing-1a2b3c4d5e6f".
    def slug: split("/project/") | last | split("/")[0];
    ([.tool_input | .project, .projectName, .projectId, .project_id | texts | select(. != "") | name]
      + [$response | fromjson? | .. | objects | .project? | texts | name]) as $given
    | [$given[] | ascii_downcase] as $low
    | [$c.projects[] | select(.name | ascii_downcase | IN($low[])) | .name][0]
      // [$c.projects[] | select(.url != "") | (.url | ascii_downcase | slug) as $s
          | select(any($low[]; slug as $g | $g == $s or (($g | test("^[0-9a-f]{8,}$")) and ($s | endswith("-" + $g))))) | .name][0]
      // [$given[] | select(test("^[0-9a-fA-F]{8}-[0-9a-fA-F-]{27}$") | not)][0] // ""'
}

# Writes down the project of each ticket that Linear shows, so that a later
# reminder knows if a project update was for the project of the ticket.
learn_projects() {
  local file lines
  [ -n "$(kil_folders "$SESSION_ID")" ] || return
  lines=$(printf '%s' "$RESPONSE" | jq -rRs "$KIL_JQ_NAME"'
    fromjson? | .. | objects
    | ([.identifier, .id | strings | select(test("^[A-Za-z][A-Za-z0-9]*-[0-9]+$"))][0] // empty) as $ticket
    | (.project | strings, (objects | .name | strings)) as $p
    | select($p != "" and ($p | test("^[0-9a-fA-F]{8}-[0-9a-fA-F-]{27}$") | not))
    | "\($ticket | ascii_upcase)\t\($p | name)"' | head -n 100)
  [ -n "$lines" ] || return
  file=$(kil_projects_file "$SESSION_ID")
  { cat "$file"; printf '%s\n' "$lines"; } | tail -n 300 | kil_write "$file"
}

# Keeps a text of a subagent for the end of the turn. A Linear write for the
# branch does not delete it, as it is not about the work of the branch.
keep_text() { # kind, text
  kil_session_set '.kept = ((.kept // []) + [{kind: $k, text: $t}])' --arg k "$1" --arg t "$2"
}

# Gives a text about a Linear write. A subagent does not get it, so the end of
# the turn gives it. Needs the session, and saves it.
linear_text() {
  local text="$1
Use the keep-it-linear update skill for each change."
  [ -z "$AGENT" ] || keep_text blocked "$text"
  kil_save_session
  [ -n "$AGENT" ] || kil_muted "$SESSION_ID" || kil_emit_context PostToolUse "$text
$(kil_footer "$SESSION_ID")"
}

# Sets BLOCKED to a text when this write gave a ticket a "blocked" status. Once
# for each ticket, until the ticket gets another status.
blocked_ticket() { # ticket or ""
  local status key project
  BLOCKED=""
  # With only the ID of a status, the answer of Linear can have its name.
  status=$(input_and_response | jq -rs '
    .[1] as $response | .[0] |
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
  # A new ticket has no ID here.
  if [ -n "$key" ]; then
    printf '%s' "$KIL_SESSION" | jq -e --arg k "$key" '(.blocked // []) | index([$k])' >/dev/null && return
    kil_session_set '.blocked = ((.blocked // []) + [$k])[-50:]' --arg k "$key"
  fi
  if [ -n "$1" ] && [ "$1" = "$(kil_ticket)" ]; then
    project=$(branch_project)
  else
    project=$(kil_ticket_project "$SESSION_ID" "$1")
  fi
  kil_updated "$SESSION_ID" "$project" && return
  BLOCKED="keep-it-linear: ${1:-a ticket} is blocked. If this holds up its project, post a project update: what blocks, and what is needed."
}

# The project of the branch: from the link, else from the ticket when Linear
# showed it in this session, else the default.
branch_project() {
  local project
  project=$(kil_get "$KIL_RECORD" .project)
  [ -n "$project" ] || project=$(kil_ticket_project "$SESSION_ID" "$(kil_ticket)")
  printf '%s' "${project:-$(kil_get "$KIL_CONFIG" .default.project)}"
}

is_other_work() {
  local branch
  # An update of another project, for example after a release.
  if [ -n "$project" ]; then
    branch=$(branch_project)
    [ -n "$branch$(kil_ticket)" ] &&
      [ "$(printf '%s' "$project" | tr '[:upper:]' '[:lower:]')" != "$(printf '%s' "$branch" | tr '[:upper:]' '[:lower:]')" ] && return 0
  fi
  # An update whose project is only an ID: just after a release, it is probably
  # for the release.
  case $action in *projectupdate | *statusupdate)
    [ -z "$project" ] && [ -n "$(kil_ticket)" ] &&
      printf '%s' "$KIL_SESSION" | jq -e '(.releasedAt | numbers) > now - 3600' >/dev/null && return 0
    ;;
  esac
  [ -n "$(kil_ticket)" ] || return 1
  [ -n "$ticket" ] && [ "$ticket" != "$(kil_ticket)" ] && return 0
  case $action in
  createissue) return 0 ;;
  saveissue) [ -z "$id" ] && return 0 ;;
  esac
  return 1
}

linear_write() {
  local action id="" ticket project="" BLOCKED=""
  action=$(printf '%s' "${TOOL##*__}" | tr '[:upper:]' '[:lower:]' | tr -d '_-')
  action=${action#linear}
  RESPONSE=$(response_text)
  learn_projects
  printf '%s' "$action" |
    grep -qE '^(save|create|add|update|edit|post|bulkupdate)(issue|document|comment|project|projectupdate|statusupdate|milestone|projectmilestone)$' || return
  response_failed && return
  printf '%s\n' "$RESPONSE" | head -n 1 | grep -qiE '^(MCP )?error' && return

  id=$(kil_get "$INPUT" '.tool_input | (.id // .issueId // .issue // .issueIdentifier) | strings')
  ticket=""
  [[ "$id" =~ ^[A-Za-z][A-Za-z0-9]*-[0-9]+$ ]] && ticket=$(printf '%s' "$id" | tr '[:lower:]' '[:upper:]')
  use_ticket_repo "$ticket" || return
  case $action in
  *projectupdate | *statusupdate)
    if [ "$(kil_get "$INPUT" '.tool_input.type | strings')" != initiative ]; then
      project=$(update_project)
      kil_add_update "$SESSION_ID" "$project"
      kil_session_set '.kept = [.kept[]? | select(.kind != "blocked")]'
    fi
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

# Removes what is before the command: a separator, a word of the shell, and each
# variable, as its value can be a token.
command_only() {
  sed -E 's/^[;&|([:space:]]*(([A-Za-z_][A-Za-z0-9_]*=[^[:space:]]*|then|do|else|if|!|time)[[:space:]]+)*//'
}

# Prints the last "gh pr" command that changes a pull request.
pull_request_line() {
  plain_command |
    grep -oE '(^|[;&|(])[[:space:]]*([A-Za-z_]+=[^[:space:]]* )*gh[[:space:]]+((-R|--repo)[[:space:]]+[^[:space:]]+[[:space:]]+)?pr[[:space:]]+(create|ready|merge|close|reopen)([^;&|]*)' |
    tail -n 1 | command_only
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
    grep -oE '(^|[;&|(])[[:space:]]*(([A-Za-z_][A-Za-z0-9_]*=[^[:space:]]*|then|do|else|if|!|time)[[:space:]]+)*(gh[[:space:]]+((-R|--repo)[[:space:]=]+[^[:space:]]+[[:space:]]+)?(release[[:space:]]+(create|new|edit)|workflow[[:space:]]+run)|git([[:space:]]+-[cC][[:space:]]+[^[:space:]]+)*[[:space:]]+push)([[:space:]][^;&|]*)?' |
    command_only
}

# A name that is safe in the text of a reminder, or nothing for a variable.
plain_name() {
  case $1 in TEXT | *'$'* | *'`'*) return ;; esac
  printf '%s' "$1" | tr -cd 'A-Za-z0-9._/@+ -' | cut -c1-80
}

gh_failed() {
  response_failed || printf '%s\n' "$RESPONSE" |
    grep -qiE '^(X |GraphQL:|HTTP [45]|failed |could not |error|fatal:|release not found|a release with the same tag|unknown (flag|command|shorthand)|To get started with GitHub CLI)'
}

# Where does a "gh workflow run" deploy? Prints deploy, maybe or nothing. An
# input for the environment says the most, then a "production" in another input,
# then the name of the workflow.
workflow_kind() { # workflow name, then its inputs as key=value
  local name input key value env="" other="" words
  local prod='^prod(uction)?([-_.].*)?$'
  local test='^(dev|develop|development|local|test|testing|staging|stage|preview|qa|uat|sandbox|demo|pre-?prod(uction)?|non-?prod(uction)?)([-_.0-9].*)?$'
  name=$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]')
  shift
  for input in "$@"; do
    input=$(printf '%s' "$input" | tr '[:upper:]' '[:lower:]')
    key=${input%%=*} value=${input#*=}
    case $key=$value in dry_run=true | dry-run=true | dryrun=true) return ;; esac
    case $key in
    env | environment | target_env | target_environment | target-environment | deploy_env)
      if [[ "$value" =~ $prod ]]; then env=prod; elif [[ "$value" =~ $test ]]; then env=${env:-test}; else env=${env:-unclear}; fi
      ;;
    target | stage)
      if [[ "$value" =~ $prod ]]; then other=prod; elif [[ "$value" =~ $test ]]; then other=${other:-test}; fi
      ;;
    *) [[ ! "$value" =~ $prod ]] || other=prod ;;
    esac
  done
  words=" $(printf '%s' "$name" | tr -cs '[:lower:]' ' ') "
  case $env:$other in
  prod:* | unclear:prod | :prod) echo deploy && return ;;
  test:* | *:test) return ;;
  esac
  case $words in
  *" pre prod"* | *" preprod"* | *" non prod"* | *" nonprod"* | *" qa "* | *" uat "* | *" sandbox "* | *" demo "*) ;;
  *" dev "* | *" development "* | *" staging "* | *" preview "* | *" stage "* | *" test "* | *" testing "* | *" draft "* | *" drafter "*) ;;
  *" prod "* | *" production "*) if [ -n "$env" ]; then echo maybe; else echo deploy; fi ;;
  *" release "* | *" deploy "* | *" publish "*) echo maybe ;;
  esac
}

# Reads one "gh release" or "gh workflow run" command that worked.
gh_release_event() { # line
  local word i what="" name="" draft="" repo="" url="" kind=""
  local -a words fields=()
  read -ra words <<<"${1#gh}"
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
    # A name with a space is in quotes, so only the full command has it.
    [ "$name" != TEXT ] || name=$(printf '%s\n' "$COMMAND" |
      grep -oE "workflow[[:space:]]+run[[:space:]]+(\"[^\"]+\"|'[^']+')" | tail -n 1 | sed -E "s/^[^\"']*.//; s/.\$//")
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
      sed 's/%2[Ff]/\//g; s/%2[Bb]/+/g; s/%40/@/g' |
      { if [ -n "$name" ]; then grep -E -- "/tag/$(printf '%s' "$name" | sed 's/[.+]/\\&/g')\$"; else cat; fi; } | tail -n 1)
    [ -n "$url" ] || ! gh_failed || return
    [ -n "$name" ] || name=${url##*/releases/tag/}
    url=${url%/releases/tag/*}
  fi
  # The value of a variable is not known, but the output can have the repo.
  case $repo in TEXT | *'$'* | *'`'*) repo=${url:-unknown} ;; esac
  REL_KIND=$kind REL_NAME=$(plain_name "$name") REL_REPO=$repo
}

# Prints the new tags in the output of a push. A fetch shows its new tags in the
# same form, but under "From" and not under "To".
pushed_tags() {
  printf '%s\n' "$RESPONSE" | awk '
    /^From / { fetch = 1 }
    /^To / { fetch = 0 }
    !fetch && /\[new tag\].* -> / { sub(/.*\[new tag\].* -> /, ""); print $1 }'
}

# Reads one "git push". Adds the names that can be a version tag. A new tag in
# the output is a proof, also when another push of the command failed.
tag_push_event() { # line
  local word i remote="" names="" all="" new
  local -a words
  read -ra words <<<"$(printf '%s' "$1" | sed -E 's/^git([[:space:]]+-[cC][[:space:]]+[^[:space:]]+)*[[:space:]]+push//')"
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
  new=$(pushed_tags)
  names=$(printf '%s\n' "$names" | sed -E 's#^\+?(refs/tags/)?##' | grep .)
  if [ -n "$all" ]; then
    names="$names"$'\n'"$new"
  elif [ -n "$new" ] && printf '%s\n' "$new" | grep -qxF -- "$names"; then
    names=$(printf '%s\n' "$new" | grep -xF -- "$names")
  elif response_failed || printf '%s\n' "$RESPONSE" | grep -qE '^(error:|fatal:|Everything up-to-date)|! \['; then
    return
  fi
  names=$(printf '%s\n' "$names" |
    grep -E '^([A-Za-z0-9._/@+-]*[-_@/])?v?[0-9]+\.[0-9]+(\.[0-9]+)*([-+.][0-9A-Za-z.+-]+)?$')
  [ -n "$names" ] || return
  REL_TAGS="$REL_TAGS$names"$'\n'
  REL_KIND=${REL_KIND:-tag}
}

# Sets REL_KIND for a command that shipped something: release, deploy, maybe (a
# workflow that can be a deploy) or tag. REL_TAGS has names that can be tags.
# Sets REL_NAME, and REL_REPO when the command names a repo.
release_event() {
  local line
  REL_KIND="" REL_NAME="" REL_REPO="" REL_TAGS=""
  while IFS= read -r line; do
    case $line in
    gh[[:space:]]*) gh_release_event "$line" ;;
    git[[:space:]]*) tag_push_event "$line" ;;
    esac
  done <<<"$(release_lines)"
}

# Finds the repo of the command, or for a release the repo that it names, from
# the folders of this session.
use_repo() {
  local folder pr_repo
  if [ -n "$REL_REPO" ]; then
    use_command_repo && is_this_repo "$REL_REPO" && return
    while IFS= read -r folder; do
      { [ -n "$folder" ] && kil_repo "$folder" && is_this_repo "$REL_REPO" && kil_config; } || continue
      # Else the pull request of this command belongs to another repo.
      pr_repo=$(printf '%s' "$PR_LINE" | sed -nE 's/.*[[:space:]](-R|--repo)[[:space:]=]+([^[:space:]]+).*/\2/p')
      { [ -n "$pr_repo" ] && is_this_repo "$pr_repo"; } || PR_LINE=""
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
# always the deploy of that release. After a workflow that is perhaps no release,
# only another such workflow is silent.
release_is_new() {
  local tag now field=releasedAt
  now=$(date +%s)
  if [ -n "$REL_TAGS" ] && [ "$REL_KIND" != release ]; then
    while IFS= read -r tag; do
      git -C "$KIL_TOP" show-ref --verify --quiet "refs/tags/$tag" || continue
      REL_KIND=release REL_NAME=$(plain_name "$tag")
    done <<<"$(printf '%s\n' "$REL_TAGS" | sort -V)"
  fi
  case $REL_KIND in
  tag) return 1 ;;
  release)
    if [ -n "$REL_NAME" ]; then
      printf '%s' "$KIL_SESSION" | jq -e --arg n "$REL_NAME" '(.released // []) | index([$n])' >/dev/null && return 1
      kil_session_set '.released = ((.released // []) + [$n])[-50:]' --arg n "$REL_NAME"
    fi
    ;;
  *)
    printf '%s' "$KIL_SESSION" | jq -e --argjson now "$now" --arg kind "$REL_KIND" \
      '[.releasedAt, (if $kind == "maybe" then .maybeAt else null end) | numbers] | any(. > $now - 3600)' >/dev/null && return 1
    [ "$REL_KIND" = deploy ] || field=maybeAt
    ;;
  esac
  kil_session_set '.[$f] = $now' --arg f "$field" --argjson now "$now"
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
  local text="" help="" before_sha branch shipped=""
  COMMAND=$(kil_get "$INPUT" '.tool_input.command | if type == "array" then join(" ") else . end')
  RESPONSE=$(response_text)
  PR_LINE=$(pull_request_line)
  release_event
  mute_command
  use_repo || return
  load_all
  [ -z "$REL_KIND" ] || release_is_new || REL_KIND=""
  case $REL_KIND in release | deploy) shipped=1 ;; esac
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
  elif [ -n "$shipped" ]; then
    # The release has the work of main. The work of another branch is perhaps
    # not in it, so the end of the turn asks for that.
    [ "$KIL_BRANCH" != "$KIL_DEFAULT" ] || kil_mark_reminded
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
  # A release is about more than this branch, so it also gives its text for a
  # branch that needs no ticket. After a merge it is the only text. Each other
  # text stays, as the release does not say it.
  if [ -n "$REL_KIND" ]; then
    if [ -n "$shipped" ] && [ "$PR_ACTION" = merge ]; then text=""; fi
    [ -n "$text" ] || help=""
    text="$text${text:+
}$(release_text)"
  fi
  if [ -n "$text" ]; then
    [ -z "$help" ] || [ -n "$(kil_ticket)" ] || text="$text
$(kil_link_help)"
    text="$text
Use the keep-it-linear update skill for each change."
    if [ -n "$AGENT" ]; then
      # Only the main agent gets reminders. A pull request event and a release
      # have no other trace, so the end of the turn gives their text.
      if [ -n "$REL_KIND" ]; then
        keep_text release "$text"
      elif [ -n "$PR_ACTION" ]; then
        kil_session_set '.pending = (if .pending then .pending + "\n\n" else "" end) + $t' --arg t "$text"
      fi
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
