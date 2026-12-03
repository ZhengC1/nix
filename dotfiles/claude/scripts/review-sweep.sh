#!/usr/bin/env bash
# Planner for the scheduled review-open-prs-sweep routine.
#
# Everything the sweep decides before a review starts is bookkeeping: a lock, a
# seen-state file, the queue, and per PR a skip / full / incremental call plus
# the Copilot gate. None of it needs judgment, and doing it by hand cost the
# routine three-plus tool calls per queued PR on every two-hourly run, most of
# which end with "nothing new". So it lives here, and the routine reads one plan.
#
#   review-sweep.sh plan                       take the lock, classify the queue,
#                                              print the plan, write plan.json
#   review-sweep.sh record <pr> [head iter]    mark a PR reviewed; head/iteration
#                                              default to what `plan` saw
#   review-sweep.sh unlock                     release the lock
#   review-sweep.sh help                       this header
#
# `plan` exit codes:
#   0  there is work: the lock is HELD, the caller must `unlock` on every exit path
#   3  nothing to do (lock busy, queue empty, or everything skipped/held);
#      the lock is already released and stdout is the whole report
#   2  failure (az auth, ADO unreachable); the lock is already released
#
# `plan` writes to ADO only through reading, and never records a PR: only
# `record`, run after a review this routine finished, writes reviewed.json. So a
# PR is skipped only when this routine reviewed it at the current tip -- a vote or
# thread of mine left by hand does not count.
#
# The Copilot gate holds a PR until Copilot's pass is current, except where that
# pass can never come: more than 100 changed files (Copilot will not run), or
# Copilot not on the reviewer list at all (`none` with requestedAsReviewer false).
# Nobody is at the keyboard to request-copilot, so holding those would hold them
# forever; they are reviewed instead, with a note the report must carry.
#
# REVIEW_SWEEP_STATE overrides the state dir; ADO_REVIEW overrides the helper.

set -euo pipefail

STATE="${REVIEW_SWEEP_STATE:-$HOME/.claude/scheduled-tasks/review-open-prs-sweep/state}"
ADO_REVIEW="${ADO_REVIEW:-$HOME/.claude/scripts/ado-review.sh}"
LOCK="$STATE/run.lock"
LOCK_TTL_SECONDS=$((3 * 3600))

usage() { sed -n '2,/^$/p' "$0" | sed -e 's/^# \{0,1\}//'; }
die() { echo "review-sweep.sh: $*" >&2; exit 2; }

cmd_unlock() { rm -f "$LOCK"; }

take_lock() {
    mkdir -p "$STATE"
    if [[ -f $LOCK ]]; then
        local age=$(( $(date +%s) - $(stat -f %m "$LOCK" 2>/dev/null || stat -c %Y "$LOCK") ))
        if (( age < LOCK_TTL_SECONDS )); then
            echo "Previous sweep still running (lock taken $(cat "$LOCK")); nothing done."
            exit 3
        fi
    fi
    date -u +%Y-%m-%dT%H:%M:%SZ > "$LOCK"
}

cmd_plan() {
    take_lock
    local rc=0
    python3 - "$STATE" "$ADO_REVIEW" <<'PY' || rc=$?
import json, os, subprocess, sys, datetime

state_dir, ado = sys.argv[1], sys.argv[2]
seen_path = os.path.join(state_dir, "reviewed.json")
now = datetime.datetime.now(datetime.timezone.utc)
stamp = now.strftime("%Y-%m-%dT%H:%M:%SZ")

def ado_json(*args, ok=(0,)):
    p = subprocess.run([ado, *args], capture_output=True, text=True)
    if p.returncode not in ok:
        raise RuntimeError(f"ado-review.sh {' '.join(args)}: {p.stderr.strip() or 'exit %d' % p.returncode}")
    return p.returncode, json.loads(p.stdout) if p.stdout.strip() else None

def parse(ts):
    try:
        return datetime.datetime.fromisoformat(ts.replace("Z", "+00:00"))
    except (AttributeError, ValueError):
        return None

try:
    with open(seen_path) as f:
        seen = json.load(f)
except FileNotFoundError:
    seen = {}
seen = {k: v for k, v in seen.items()
        if (parse(v.get("at")) or now) > now - datetime.timedelta(days=60)}

def save():
    with open(seen_path, "w") as f:
        json.dump(seen, f, indent=2)

try:
    _, queue = ado_json("review-prs")
except Exception as e:
    save()
    print(f"FAILED: could not list the review queue -- az likely needs re-authenticating.\n{e}")
    sys.exit(2)

if not queue:
    save()
    print("Review queue empty.")
    sys.exit(3)

rows, plan = [], []
for q in queue:
    pr = str(q["id"])
    label = f'{pr} {q["project"]}/{q["repo"]} "{q["title"]}" ({q["author"]})'
    try:
        _, about = ado_json("about", pr)
        head, it = about["lastMergeSourceCommit"], about["iterations"]
        prev = seen.get(pr)
        if prev is None:
            mode, since = "full", None
        elif prev.get("head") == head:
            rows.append(("skip", label, "already reviewed by this routine at this tip"))
            continue
        else:
            mode, since = "incremental", prev.get("iteration")

        rc, cop = ado_json("copilot-status", pr, ok=(0, 1, 2))
        note = ""
        if rc == 2 or cop is None:
            rows.append(("held", label, "Copilot state unreadable"))
            continue
        if rc == 1:
            _, files = ado_json("files", pr)
            if len(files or []) > 100:
                note = f"too large for Copilot ({len(files)} files) -- reviewed without its pass"
            elif cop["verdict"] == "none" and not cop.get("requestedAsReviewer"):
                note = "Copilot not a reviewer on this PR -- reviewed without its pass"
            else:
                rows.append(("held", label, f'Copilot {cop["verdict"]}'))
                continue
        plan.append({"pr": int(pr), "mode": mode, "sinceIteration": since,
                     "head": head, "iteration": it, "note": note})
        what = "full review" if mode == "full" else f"incremental from iteration {since}"
        rows.append(("review", label, what + (f"; {note}" if note else "")))
    except Exception as e:
        rows.append(("failed", label, str(e).splitlines()[0][:200]))

save()
with open(os.path.join(state_dir, "plan.json"), "w") as f:
    json.dump({"at": stamp, "prs": plan}, f, indent=2)

for kind, label, why in rows:
    print(f"{kind:<7} {label} -- {why}")

if not plan:
    sys.exit(3)

full = [str(p["pr"]) for p in plan if p["mode"] == "full"]
print()
if full:
    print("run: /review-open-prs " + " ".join(full))
for p in plan:
    if p["mode"] == "incremental":
        print(f'run: /review-open-prs {p["pr"]} --since-iteration {p["sinceIteration"]}')
PY
    case $rc in
        0) ;;
        *) cmd_unlock; exit "$rc" ;;
    esac
}

cmd_record() {
    local pr=${1:?pr id required} head=${2:-} iter=${3:-}
    python3 - "$STATE" "$pr" "$head" "$iter" <<'PY'
import json, os, sys, datetime
state_dir, pr, head, it = sys.argv[1:5]
with open(os.path.join(state_dir, "plan.json")) as f:
    planned = next((p for p in json.load(f)["prs"] if str(p["pr"]) == pr), None)
if not head:
    if planned is None:
        sys.exit(f"review-sweep.sh: PR {pr} is not in plan.json; pass <head> <iteration>")
    head, it = planned["head"], planned["iteration"]
path = os.path.join(state_dir, "reviewed.json")
try:
    with open(path) as f:
        seen = json.load(f)
except FileNotFoundError:
    seen = {}
seen[pr] = {"head": head, "iteration": int(it),
            "at": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")}
with open(path, "w") as f:
    json.dump(seen, f, indent=2)
print(f"recorded {pr} at {head[:10]} iteration {it}")
PY
}

case ${1:-help} in
    plan)   shift; cmd_plan "$@" ;;
    record) shift; cmd_record "$@" ;;
    unlock) shift; cmd_unlock ;;
    help|-h|--help) usage ;;
    *) die "unknown subcommand '$1' (try: help)" ;;
esac
