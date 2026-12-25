---
name: software-factory
description: Spin up a software factory to build a project or feature end to end. An architect grills the user until the spec is signed off; a manager splits it into tasks and dispatches parallel worker agents that commit in their own git worktrees and open GitHub pull requests; a reviewer agent and a tester agent check every PR before the manager merges it. Triggers on "software factory", "spin up a factory", "build this with a team of agents", "architect + manager + workers", "spec this out then build it", or /software-factory.
argument-hint: "[idea or path to a brief] [--resume] [--workers N] [--dry-run]"
---

# Software factory

Roles, run in order:

| Role | Who runs it | Job |
|---|---|---|
| **Architect** | this session | Grill the user until the spec has no open questions. Write `SPEC.md`. Get sign-off. |
| **Manager** | this session | Turn the spec into `TASKS.md`. Dispatch waves of workers. Route PRs to review and test. Merge, re-dispatch, report. |
| **Workers** | `Agent` subagents | Build one task each in their own worktree, commit, and open a pull request. |
| **Reviewer** | `Agent` subagent, per PR | Code-review the PR against the spec. Posts a review on the PR. |
| **Tester** | `Agent` subagent, per PR | Check out the PR, run the acceptance checks, attack the edge cases. Posts results on the PR. |

The architect and the manager are this session on purpose: only this session can talk to the
user (`AskUserQuestion`) and spawn agents. Every worker, reviewer and tester gets a fresh context
and never sees another agent's reasoning, only the code, the PR and the spec.

`$ARGUMENTS`

## Modes

Phase 0 picks one. The rest of this skill says where they differ.

| Mode | When | Workers | Review + test happen on |
|---|---|---|---|
| `github` | git repo, GitHub remote, `gh auth status` OK, user approved pushing | commit, push, `gh pr create` | the GitHub PR |
| `local` | git repo, no GitHub remote (or user declined pushing) | commit on their branch | the local branch diff |
| `no-git` | not a repo and the user declined `git init` | edit their owned files in place, no commits | the files themselves |

## Guardrails

- **Never push to, commit to, or merge into the default branch** (`main`/`master`). Never
  force-push. Task PRs target the integration branch `factory/<project-slug>` only.
- The only PR into the default branch is the hand-off PR in Phase 4, and the factory never merges
  it. The user does.
- Pushing and opening PRs publishes code. In `github` mode, get an explicit yes at sign-off before
  the first push, naming the remote and repo.
- No code is written before the spec is signed off. If the user tries to skip the grilling, ask
  the 3 questions most likely to change the design, then proceed with the rest marked as
  assumptions in `SPEC.md`.
- Workers own disjoint files. Two tasks that edit the same file are never in the same wave.
- A PR merges only when the reviewer **and** the tester pass it, and the repo's CI checks (if
  any) are green.
- Every worktree and branch the factory creates is named `factory-<slug>` / `factory/<slug>`;
  any tmux session is `claude-factory-<slug>`. All are listed in `.factory/STATUS.md` so they can
  be cleaned up.

## State on disk

Everything lives in `.factory/` at the repo root, so a run survives a context reset and
`--resume` picks up where it left off:

```
.factory/
  SPEC.md      # architect output, signed off by the user
  TASKS.md     # manager's task graph, with each task's branch and PR URL
  STATUS.md    # append-only log: mode, waves, dispatches, verdicts, merges, worktrees created
  reports/     # <task-id>.worker.md, .review.md, .test.md per round
```

Add `.factory/` to `.git/info/exclude` (not `.gitignore`) unless the user wants it committed.

---

## Phase 0: Set up

1. Find the target. Existing repo: use it. New project: ask for the directory, then `git init`
   there after the user confirms (declined → `no-git` mode).
2. Detect the mode: `git remote get-url origin` points at github.com and `gh auth status`
   succeeds → candidate `github`; otherwise `local`. Record the default branch
   (`gh repo view --json defaultBranchRef` or `git symbolic-ref refs/remotes/origin/HEAD`).
3. `--resume`: read `.factory/STATUS.md`, restate where the run stopped, and jump to that phase.
4. Read what exists: README, CLAUDE.md/AGENTS.md, build files, test layout, CI config. Grill
   questions must be grounded in this, not generic.

## Phase 1: Architect (grill the user)

Goal: a spec a worker could build from without asking a single question.

Rules (same spirit as the `grill-me` skill):

1. **One question per turn.** Use `AskUserQuestion` when the answer is a choice between 2–4
   concrete options (put your recommendation first, marked "(Recommended)"). Use plain text when
   the answer is open-ended.
2. **Hardest question first.** Start with whatever most changes the design: who the user is, what
   "done" looks like, the one hard constraint.
3. **No hand-waving survives.** "It should be fast" gets "what number, measured how?". "Handle
   errors" gets "which errors, and what does the user see?".
4. **Propose, then attack.** When the user doesn't know, propose a default and ask them to accept
   or reject it. Don't stall.
5. **Track coverage, not question count.** Keep going until every section below is either
   answered or explicitly marked out of scope. Usually 8–20 questions.

Coverage checklist (the spec is incomplete until each is settled):

- Problem and users: who, what pain, what does success look like
- Scope: the must-haves for v1, and an explicit **out of scope** list
- User-facing behaviour: main flows, inputs/outputs, error cases, edge cases
- Interfaces: CLI/API/UI shape, data formats, external services and their auth
- Data: entities, storage, migrations, retention
- Non-functional: performance numbers, security, platforms, accessibility
- Stack and constraints: language, framework, libraries allowed or banned, existing code to reuse
- Verification: how each requirement is proven (test command, manual check, demo)
- Risks: the 2–3 things most likely to go wrong, and the mitigation

Then write `.factory/SPEC.md`:

```markdown
# <Project> spec
Status: DRAFT | SIGNED OFF (<date>)

## Goal            (2–3 sentences)
## Users
## In scope        (numbered requirements R1, R2, … each one testable)
## Out of scope
## Behaviour       (flows, errors, edge cases, per requirement)
## Interfaces
## Data
## Non-functional
## Stack & constraints
## Verification    (per requirement: the command or check that proves it)
## Risks
## Assumptions     (anything decided by default, not by the user)
## Open questions  (must be empty to sign off)
```

**Sign-off:** show the user the requirement list and the assumptions, then ask in one
`AskUserQuestion` call:

- Sign off the spec? (Sign off / Change something)
- Publishing (only if the candidate mode is `github`): "Push branches to <owner/repo> and open
  PRs there?" (Yes, GitHub PRs / No, keep it local). No → `local` mode.
- Worker model (recommend `sonnet` for routine tasks; offer `opus`)
- Reviewer and tester model (recommend a different model from the workers: a second judgment is
  the point)

Max parallel workers defaults to 3; `--workers N` overrides. Log the mode in `STATUS.md`.

Set `Status: SIGNED OFF`. The spec is now frozen: later changes go through a
[change request](#change-requests).

## Phase 2: Manager (plan)

Break the spec into `.factory/TASKS.md`. Each task:

```markdown
### T03 — <short imperative title>
- Requirements: R2, R5
- Depends on: T01
- Owns files: src/api/users.ts, tests/api/users.test.ts   (create or edit; nobody else touches these)
- Reads: src/db/schema.ts
- Acceptance: <exact commands that must pass, and observable behaviour>
- Size: S (<30 min) | M (<2 h) — anything bigger gets split
- Branch / PR: factory/<task-slug> / <PR URL, once opened>
- State: todo | building | in-review | fixing | merged | blocked
```

Planning rules:

1. **T01 is the skeleton**: project layout, build, test runner, shared types/interfaces, CI
   command. It runs alone. Shared interfaces defined here are what lets later tasks run in
   parallel without colliding.
2. Every requirement R* maps to at least one task. Every task maps to at least one R*.
3. Group tasks into **waves**: a wave is a set of tasks whose dependencies are all merged and
   whose owned files are disjoint. Cap each wave at the worker limit.
4. The last task is always **integration**: end-to-end checks of every requirement's verification
   line from `SPEC.md`.

Show the user the wave plan as a short table (wave, task ids, titles). With `--dry-run`, stop here.

## Phase 3: Manager (dispatch loop)

Create the integration branch once, from the default branch tip (if the tree is dirty, ask the
user first): `git switch -c factory/<project-slug>`. In `github` mode, push it:
`git push -u origin factory/<project-slug>`. (`no-git` mode: skip branches and worktrees; workers
edit the project directory directly, which is safe because owned files are disjoint.)

For each wave:

1. **Make worktrees.** Per task, from the integration branch tip:
   `git worktree add .claude/worktrees/factory-<task-slug> -b factory/<task-slug> factory/<project-slug>`.
   Log it in `STATUS.md`.
2. **Dispatch all tasks in the wave in one message** (parallel `Agent` calls,
   `subagent_type: general-purpose`, the worker model) with the [worker brief](#worker-brief).
   Do not use `isolation: "worktree"`; the worktree above is the isolation, with a readable name.
3. **As each worker reports DONE, review and test its PR.** Spawn the reviewer and the tester
   together, in one message, each with a fresh context and the reviewer/tester model. Give them
   the task block, the spec excerpt, and the PR URL (`github`) or branch name (`local`), never
   the worker's reasoning. Briefs: [reviewer](#reviewer-brief), [tester](#tester-brief).
   The tester needs its own checkout: a branch can only be checked out in one worktree, so use
   `git worktree add --detach .claude/worktrees/factory-test-<task-slug> factory/<task-slug>`.
4. **Decide per PR** once both verdicts are in:
   - **Both PASS, CI green** (`gh pr checks <url> --watch` if the repo has CI) → merge:
     `github`: `gh pr merge <url> --merge --delete-branch`, then `git pull` on the integration
     branch. `local`: `git merge --no-ff factory/<task-slug>`. Rerun the acceptance commands on
     the integration branch; if they fail there, the PR broke something on merge: open a fix task.
     Mark `merged`.
   - **Either FAILS** → state `fixing`. Spawn a fresh worker on the **same worktree and branch**
     with the [fix brief](#fix-brief): it pushes new commits to the same PR. Then review and test
     again. Max 2 fix rounds, then mark `blocked` and tell the user, with the PR link.
   - **Merge conflict** (an earlier PR in the wave touched a shared import, lockfile, etc.) →
     spawn a fix worker to merge `factory/<project-slug>` into its branch, resolve, rerun the
     checks and push. Then review and test again.
   - **Worker says the spec is ambiguous** → that is a [change request](#change-requests), not a
     guess.
5. **Clean the wave:** `git worktree remove` each merged task's worktree and tester worktree;
   delete the local branch.
6. **Restate state** to the user in one line, with links:
   `Wave 2 of 4 done: T04 #12, T05 #13 merged; T06 #14 fixing (round 1: tester found 2 failures).`

Repeat until every task is `merged` or `blocked`.

### Worker brief

Each worker gets this, filled in. It knows nothing else.

```
You are a worker in a software factory. Build exactly one task. Do not touch anything outside it.

Working directory: <absolute worktree path> (cd there first; all edits and commits happen there)
Branch: factory/<task-slug>      Base: factory/<project-slug>      Mode: <github | local | no-git>

## Task <id>: <title>
<the full task block from TASKS.md>

## Spec excerpt
<only the SPEC.md sections for this task's requirements, plus Stack & constraints>

## Rules
- Edit only the files listed under "Owns files". If you must touch another file, stop and say so
  in your report instead.
- Write tests for the acceptance criteria. Run the acceptance commands. They must pass before
  you commit.
- Commit in small, clear commits on your branch (git repos only). Never switch branches, never
  rebase or force-push, never merge, never touch the default branch.
- github mode only, once the checks pass:
    git push -u origin factory/<task-slug>
    gh pr create --base factory/<project-slug> --head factory/<task-slug> \
      --title "[factory <id>] <title>" --body "<what it does, requirements covered, acceptance results>"
- If the spec is ambiguous, do not guess: stop and report the exact question.

## Report (your final message, this format)
STATUS: DONE | BLOCKED | NEEDS_SPEC_CHANGE
PR: <url, github mode only>
COMMITS: <short shas and subjects>
FILES: <files changed>
ACCEPTANCE: <each command and its result>
NOTES: <anything the manager must know, max 5 lines>
QUESTION: <only if blocked or spec change>
```

### Fix brief

The worker brief, plus:

```
This branch already has an open PR: <url>. Reviewer and tester findings to fix:
<numbered findings from both, verbatim>

Fix every finding, or reply under it on the PR (gh pr comment) explaining why it is wrong per the
spec. Commit, rerun the acceptance commands, push to the same branch. Do not open a new PR.
```

### Reviewer brief

```
You are the code reviewer for one pull request in a software factory. Find what is wrong. Do not
fix it and do not push.

PR: <url> (github) | Branch: factory/<task-slug> vs factory/<project-slug> (local)
Read the diff with: gh pr diff <url>   |   git diff factory/<project-slug>...factory/<task-slug>
Task: <task block>
Spec excerpt: <same as the worker got>

Check:
1. Does the code implement what the task and spec say, completely? Anything missing?
2. Correctness: logic errors, unhandled error paths and edge cases from the spec's Behaviour section.
3. Scope: does it touch files it does not own, or build anything out of scope?
4. Interfaces: does it break or silently change shared types/contracts from T01?
5. Security and data: injection, secrets in code, unsafe input handling.
6. Tests: do the tests actually prove the acceptance criteria, or would they pass on broken code?

Only report real defects and spec violations, each with file:line and why. Style preferences are
not findings.

github mode: post your verdict on the PR with
  gh pr review <url> --comment --body "<verdict + findings>"
(--approve and --request-changes fail on a PR opened by the same account, so use --comment and
put the verdict on the first line.)

Reply:
VERDICT: PASS | FAIL
FINDINGS: <numbered; empty if PASS>
```

### Tester brief

```
You are the tester for one pull request in a software factory. Prove whether it works. Do not fix
the code and do not push.

PR: <url> (github) | Branch: factory/<task-slug> (local)
Checkout (read and run only): <absolute tester worktree path>
Task: <task block>
Spec excerpt: <same as the worker got, plus the Verification section>

Do:
1. Build it, then run the full test suite, not just the new tests. Record each command and result.
2. Run every acceptance command from the task and every Verification line for its requirements.
3. Attack it: the edge cases and error cases from the spec's Behaviour section, bad inputs,
   empty and large inputs. Write throwaway tests or scripts in the checkout if useful; do not
   commit them.
4. Note any test that passes for the wrong reason (asserts nothing, mocks the thing under test).

github mode: post your results on the PR with gh pr comment <url> --body "<verdict + results>"

Reply:
VERDICT: PASS | FAIL
RESULTS: <each command: pass/fail>
FAILURES: <numbered, each with the command or input that reproduces it, expected vs actual>
```

## Change requests

When a worker or the user needs the spec to change:

1. Pause dispatching new tasks (in-flight workers keep going).
2. Ask the user the one question, with your recommended answer.
3. Update `SPEC.md` (add to a `## Changes` log with the date), then update affected tasks in
   `TASKS.md`. Re-plan waves if dependencies changed.
4. Resume.

## Phase 4: Hand-off

1. Run the integration task's checks on `factory/<project-slug>` one last time.
2. `github` mode: open the hand-off PR, `gh pr create --base <default-branch> --head
   factory/<project-slug>`, with a body listing each requirement, its status and its task PRs.
   Never merge it.
3. Remove any worktrees still listed in `STATUS.md`; kill any `claude-factory-*` tmux session the
   run created.
4. Report to the user, in this shape:

```
Built: <one line of what now works> — try: <command>
Hand-off PR: <url> (github) | Branch: factory/<project-slug>, N commits (local)
Requirements: R1 ✓ R2 ✓ R3 ✗ (blocked: <why>, PR #<n>)
Tasks: X merged, Y blocked
Next: <one action, e.g. "review the hand-off PR: <url>">
```

Never merge the hand-off PR into the default branch. That is the user's call.
