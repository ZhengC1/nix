#!/usr/bin/env bash
# PR watcher for the /software-factory skill.
#
# Polls GitHub for changes to the factory's open pull requests, so the manager
# wakes reviewers and testers only when something actually changed: no model
# tokens are spent on a poll that finds nothing. One GraphQL call per poll.
#
# Usage:
#   factory-pr-watch.sh --base <branch> [--repo owner/name] [--state <file>]
#                       [--interval <sec>] [--timeout <sec>] [--once] [--init]
#
#   --base      only PRs targeting this branch (the factory integration branch)
#   --repo      default: the repo of the current directory (gh repo view)
#   --state     where seen state is kept; default .factory/pr-watch.json
#   --interval  seconds between polls in watch mode; default 60
#   --timeout   give up after this many seconds with no change; default 3600
#   --once      poll once, print events (if any), exit
#   --init      record the current state as seen, print nothing, exit
#
# Watch mode (the default) stays silent while nothing changes and exits as soon
# as a poll finds events, printing one line per event. Run it in the background;
# its exit is the wake-up. Restart it after handling the events.
#
# Event lines (tab-separated, first field is the kind):
#   new      <pr> <head-branch> <sha> <title>          a factory PR was opened
#   pushed   <pr> <head-branch> <old-sha> <new-sha>   new commits on the PR
#   comment  <pr> <author> <url> <first 200 chars>   a human comment or review
#   checks   <pr> <sha> <SUCCESS|FAILURE|ERROR>      CI finished on the head
#   closed   <pr>                                    merged or closed outside the factory
#
# Comments whose body contains "<!-- factory:" were posted by factory agents and
# are never reported. Every factory agent must put that marker in what it posts.
#
# Exit codes: 0 events printed (or --init/--once done), 3 timeout with no events,
#             2 usage, auth or API error.

set -euo pipefail

die() { echo "factory-pr-watch.sh: $*" >&2; exit 2; }
usage() { sed -n '2,/^$/p' "$0" | sed -e 's/^# \{0,1\}//'; }

BASE="" REPO="" STATE=".factory/pr-watch.json" INTERVAL=60 TIMEOUT=3600 MODE=watch
while [ $# -gt 0 ]; do
  case "$1" in
    --base) BASE="${2:?}"; shift 2 ;;
    --repo) REPO="${2:?}"; shift 2 ;;
    --state) STATE="${2:?}"; shift 2 ;;
    --interval) INTERVAL="${2:?}"; shift 2 ;;
    --timeout) TIMEOUT="${2:?}"; shift 2 ;;
    --once) MODE=once; shift ;;
    --init) MODE=init; shift ;;
    -h|--help|help) usage; exit 0 ;;
    *) die "unknown argument: $1 (try --help)" ;;
  esac
done
[ -n "$BASE" ] || die "--base is required"
command -v gh >/dev/null || die "gh not on PATH"
command -v jq >/dev/null || die "jq not on PATH"
if [ -z "$REPO" ]; then
  REPO=$(gh repo view --json nameWithOwner -q .nameWithOwner 2>/dev/null) \
    || die "not in a GitHub repo; pass --repo owner/name"
fi
OWNER=${REPO%%/*} NAME=${REPO#*/}
mkdir -p "$(dirname "$STATE")"
[ -f "$STATE" ] || echo '{"prs":{}}' > "$STATE"

# One lock per state file, so two watchers never race on it.
LOCK="$STATE.lock"
if ! mkdir "$LOCK" 2>/dev/null; then
  pid=$(cat "$LOCK/pid" 2>/dev/null || true)
  if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then
    die "another watcher (pid $pid) is already using $STATE"
  fi
  rm -rf "$LOCK"; mkdir "$LOCK"
fi
echo $$ > "$LOCK/pid"
trap 'rm -rf "$LOCK"' EXIT

QUERY='
query($owner:String!, $name:String!, $base:String!) {
  repository(owner:$owner, name:$name) {
    pullRequests(baseRefName:$base, states:OPEN, first:50) {
      nodes {
        number title headRefName headRefOid
        commits(last:1) { nodes { commit { statusCheckRollup { state } } } }
        comments(last:30) { nodes { id author { login } url body } }
        reviews(last:30) {
          nodes { id author { login } url body
                  comments(last:30) { nodes { id author { login } url body } } }
        }
      }
    }
  }
}'

poll() {
  gh api graphql -f query="$QUERY" -F owner="$OWNER" -F name="$NAME" -F base="$BASE" \
    --jq '.data.repository.pullRequests.nodes' 2>/dev/null \
    || { echo "factory-pr-watch.sh: GitHub API call failed" >&2; return 1; }
}

# Prints event lines and writes the new state to $STATE.new.
# Reads: $1 = current PR list (JSON), $STATE = previous state.
diff_state() {
  jq -r --argjson now "$1" --arg statefile "$STATE.new" '
    def snippet: gsub("[\r\n\t]+"; " ") | .[0:200];
    def human(c): (c.body // "") | contains("<!-- factory:") | not;
    .prs as $old
    | ($now | map({key: (.number|tostring), value: .}) | from_entries) as $cur
    | [
        ( $cur | to_entries[] | .value as $p | ($old[.key]) as $o
          | ($p.commits.nodes[0].commit.statusCheckRollup.state // "NONE") as $ck
          | ( [$p.comments.nodes[]] + [$p.reviews.nodes[] | ., .comments.nodes[]]
              | map(select(.body != null and .body != "")) ) as $all
          | if $o == null then
              ["new", $p.number, $p.headRefName, $p.headRefOid, $p.title]
            else
              ( if $o.head != $p.headRefOid
                then ["pushed", $p.number, $p.headRefName, $o.head, $p.headRefOid] else empty end ),
              ( $all[] | select(.id as $i | ($o.seen | index($i)) | not)
                | select(human(.))
                | ["comment", $p.number, (.author.login // "ghost"), (.url // ""), (.body | snippet)] ),
              ( if ($ck == "SUCCESS" or $ck == "FAILURE" or $ck == "ERROR")
                   and ($o.checks != $ck or $o.head != $p.headRefOid)
                then ["checks", $p.number, $p.headRefOid, $ck] else empty end )
            end
        ),
        ( $old | keys[] | select($cur[.] == null) | ["closed", (tonumber? // .)] )
      ]
    | .[] | map(tostring) | join("\t")
  ' "$STATE" || return 1
  jq --argjson now "$1" '
    {prs: ($now | map({key: (.number|tostring), value: {
        head: .headRefOid,
        checks: (.commits.nodes[0].commit.statusCheckRollup.state // "NONE"),
        seen: ([.comments.nodes[].id] + [.reviews.nodes[] | .id, .comments.nodes[].id])
      }}) | from_entries)}
  ' <<<'null' > "$STATE.new" || return 1
}

start=$(date +%s)
while :; do
  if now=$(poll); then
    # Command substitution drops set -e, so check the status explicitly: a
    # failed diff must never advance the saved state, or events are lost.
    events=$(diff_state "$now") || die "could not diff PR state; $STATE left unchanged"
    mv "$STATE.new" "$STATE"
    [ "$MODE" = init ] && exit 0
    if [ -n "$events" ]; then printf '%s\n' "$events"; exit 0; fi
  elif [ "$MODE" != watch ]; then
    exit 2
  fi
  [ "$MODE" = once ] && exit 0
  if [ $(( $(date +%s) - start )) -ge "$TIMEOUT" ]; then
    echo "timeout: no PR changes in ${TIMEOUT}s" >&2; exit 3
  fi
  sleep "$INTERVAL"
done
