#!/usr/bin/env bash
# AI SDLC loop: runs one GitHub issue through specialised Pi agents.
# From benoit-os ai-sdlc/: record the copied commit in your repo (VENDORED.md
# or the PR that adds this file). Lines marked ADAPT are yours.
#
#   plan <-> plan-review (3 rounds) -> dev -> review [+ security] <-> fix
#   (4 passes) -> QA <-> fix (3 rounds) -> push, PR -> CI <-> fix (3 rounds)
#
# Only this script talks to GitHub and commits. Agents run without GitHub
# credentials, MCP servers or personal skills, behind .pi/extensions/guard.ts.
# A human merges; no agent approves, merges or closes a PR.
#
# Usage: scripts/loop.sh <n> [--dry-run]
#   --dry-run  local rehearsal: no GitHub call, no push, no PR. Needs
#              .loop/<n>/issue.md (decisions.md and tests.md optional).
#
# Resume: rerun the same command. A validated plan (plan.md + last
# plan-review PASS) is kept, a ticket branch that already holds commits skips
# dev, an open PR is reused and its body refreshed. Review, QA and CI start
# again from round 1. An issue body changed since the last run redoes the
# plan. To start over: delete .loop/<n>/ and the local branch.
#
# Exit codes:
#   0  PR green (or dry run finished)
#   1  preflight: dirty tree, missing tool or setting, unreadable issue, push refused
#   2  a role answered STOP: only its first line is printed
#   3  a gate ran out of rounds; the branch stays local (or the PR stays red)
#   4  infrastructure error after run_agent's attempts; trace in .loop/<n>/
#   64 usage
set -euo pipefail

# The whole body lives in main(), called on the last line: bash reads the full
# file before running, so a `git switch` that rewrites this file mid-run is safe.
main() {
# ---------- ADAPT: project settings ----------
ISSUE_PILOT=1       # checklist with "(depends on ID, ...)": dependents.md. Empty: skip.
ISSUE_DECISIONS=2   # decisions every plan must respect: decisions.md. Empty: skip.
ISSUE_TESTS=3       # test catalogue: tests.md. Empty: skip.
BASE=origin/main
CHECKS_ARGS=(--watch)   # add --required when branch protection lists required checks
setup_toolchain() { :; }   # e.g. use the CI toolchain: export GOTOOLCHAIN=...
# ----------------------------------------------

usage() { echo "usage: scripts/loop.sh <n> [--dry-run]" >&2; exit 64; }
N="${1:-}"
[ -n "$N" ] || usage
case "$N" in *[!0-9]*) usage ;; esac
DRY=0
case "${2:-}" in "") ;; --dry-run) DRY=1 ;; *) usage ;; esac
[ -z "${3:-}" ] || usage

ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT"
LOOP="$ROOT/.loop/$N"
mkdir -p "$LOOP"
PI=${PI_BIN:-pi}
say() { printf 'loop: %s\n' "$*" >&2; }
die() { echo "loop: $2" >&2; exit "$1"; }
# gh without GH_TOKEN: an env token may belong to another account and would
# mask the keyring credentials of `gh auth login`.
gh() { command env -u GH_TOKEN gh "$@"; }
body() { python3 -I -c 'import json,sys; sys.stdout.write(json.load(sys.stdin)["body"])'; }

# ---------- preflight ----------
[ "$DRY" -eq 1 ] || command -v gh >/dev/null || die 1 "gh is required"
# commit_work runs `git add -A`: the loop's own files must never be committed.
git check-ignore -q .loop || die 1 ".loop/ must be listed in .gitignore"
git status --porcelain | grep -q . && die 1 "the tree is not clean, stop"
git fetch origin >/dev/null || die 1 "git fetch origin failed"
# Never switch to main: each track runs in its own worktree
# (git worktree add ../<repo>-<track> --detach origin/main), so several loops
# can run in parallel.
loop_old_head=$(git rev-parse HEAD)
git switch -q --detach "$BASE"
# Rerun: main() read the whole script at launch, so if the base changed
# scripts/loop.sh this run would go on with the old copy. Rerun on the file
# on disk; LOOP_REEXEC stops a rerun loop.
if [ -z "${LOOP_REEXEC:-}" ] &&
   [ "$(git rev-parse "$loop_old_head:scripts/loop.sh" 2>/dev/null)" != "$(git rev-parse "HEAD:scripts/loop.sh")" ]; then
  say "loop.sh updated, rerunning on the new version"
  LOOP_REEXEC=1 exec "$ROOT/scripts/loop.sh" "$@"
fi
setup_toolchain

# ---------- issue, decisions, tests, dependents ----------
fetch_issue() {  # fetch_issue <number|empty> <file>
  if [ -z "$1" ]; then printf 'None.\n' > "$2"; else gh issue view "$1" --json body | body > "$2"; fi
}
if [ "$DRY" -eq 0 ]; then
  json=$(gh issue view "$N" --json title,body) || die 1 "cannot read issue #$N"
  TITLE=$(printf '%s' "$json" | python3 -I -c 'import json,sys; print(json.load(sys.stdin)["title"])')
  printf '%s' "$json" | body > "$LOOP/issue.new"
  # Issue body changed since the last run: a validated plan no longer holds.
  if [ -f "$LOOP/issue.md" ] && ! cmp -s "$LOOP/issue.md" "$LOOP/issue.new"; then
    rm -f "$LOOP/plan.md" "$LOOP"/plan-review-r*.md
    say "issue changed since the last run, the plan is redone"
  fi
  mv "$LOOP/issue.new" "$LOOP/issue.md"
  fetch_issue "$ISSUE_DECISIONS" "$LOOP/decisions.md"
  fetch_issue "$ISSUE_TESTS" "$LOOP/tests.md"
else
  [ -s "$LOOP/issue.md" ] || die 1 "--dry-run needs .loop/$N/issue.md"
  TITLE="feat: dry run"
  for f in decisions.md tests.md; do [ -f "$LOOP/$f" ] || printf 'None.\n' > "$LOOP/$f"; done
fi

# dependents.md: the issues whose "(depends on ...)" list in the pilot
# checklist names this ticket's ID (the "[ID]" that starts its title).
# "None." tells the plan and the reviews that it was looked up.
if [ "$DRY" -eq 0 ]; then
  : > "$LOOP/dependents.md"
  ID=$(printf '%s' "$TITLE" | sed -n 's/^\[\([A-Za-z0-9-]*\)\].*/\1/p')
  if [ -n "$ISSUE_PILOT" ] && [ -n "$ID" ]; then
    for k in $(gh issue view "$ISSUE_PILOT" --json body | body | python3 -I "$ROOT/scripts/dependents.py" "$ID"); do
      [ "$k" = "$N" ] && continue
      gh issue view "$k" --json title,body | python3 -I -c 'import json,sys; d=json.load(sys.stdin); sys.stdout.write("## #" + sys.argv[1] + " " + d["title"] + "\n\n" + d["body"] + "\n\n")' "$k" >> "$LOOP/dependents.md"
    done
  fi
fi
[ -s "$LOOP/dependents.md" ] || printf 'None.\n' > "$LOOP/dependents.md"

# ---------- models ----------
. "$ROOT/scripts/loop-models.env"
for v in MODEL_PLAN MODEL_PLAN_REVIEW MODEL_DEV MODEL_REVIEW MODEL_REVIEW_SECURITY MODEL_QA; do
  eval "[ -n \"\${$v:-}\" ]" || die 1 "set $v in scripts/loop-models.env"
done
# `**Loop:**` line of the issue: `dev <alias>` and `security review: yes|no`
# (default yes: skipping the security review is an explicit choice).
loop_line=$(sed -n -E 's/^.*\*\*Loop:\*\*[[:space:]]*//p' "$LOOP/issue.md" | head -1)
dev_alias=$(printf '%s' "$loop_line" | sed -n -E 's/(^|[^[:alnum:]_])dev[[:space:]]+`?([a-z][a-z0-9-]*)`?.*/\2/p')
sec_choice=$(printf '%s' "$loop_line" | sed -n -E 's/.*[Ss]ecurity[[:space:]]+review[[:space:]]*:?[[:space:]]*`?([a-zA-Z]+)`?.*/\1/p')
SECURITY=1
case "$sec_choice" in no|No|NO) SECURITY=0 ;; esac
MODEL_DEV_USE=$MODEL_DEV
if [ -n "$dev_alias" ] && [ "$dev_alias" != default ]; then
  var="MODEL_DEV_$(printf '%s' "$dev_alias" | tr '[:lower:]-' '[:upper:]_')"
  eval "MODEL_DEV_USE=\${$var:-}"  # alias is [a-z0-9-] only (sed above)
  [ -n "$MODEL_DEV_USE" ] || die 1 "unknown dev alias in the issue: $dev_alias (define $var in loop-models.env)"
fi
MODEL_FIX_USE="${MODEL_FIX:-$MODEL_DEV_USE}"

# Branch <type>/<n>-<slug> from a Conventional Commits title; `feat` otherwise.
slug() { printf '%s' "$1" | tr '[:upper:]' '[:lower:]' | sed 's/[^a-z0-9]\{1,\}/-/g; s/^-//; s/-$//'; }
TYPE=$(printf '%s' "$TITLE" | sed -n -E 's/^([a-z][a-z-]*)(\([^)]*\))?:.*/\1/p')
if [ -n "$TYPE" ]; then
  SLUG=$(printf '%s' "$TITLE" | sed -E 's/^[a-z][a-z-]*(\([^)]*\))?:[[:space:]]*//')
else
  TYPE=feat; SLUG=$TITLE
fi
[ "$DRY" -eq 1 ] && SLUG=dry-run
BRANCH="$TYPE/$N-$(slug "$SLUG")"

# ---------- one agent call: Pi, or the Claude Code CLI for `claude/<alias>` models ----------
CLAUDE=${CLAUDE_BIN:-claude}
# call_claude <invocation> <json-out> <err-out> <alias>: the role prompt is
# rendered from .pi/prompts and sent on stdin. Same sanitised environment as
# Pi. Settings come from the project only (no user hooks, MCP servers or
# skills). Deny rules mirror guard.ts: a safety net, not a boundary.
# LOOP_GUARD_PATHS (real data) is denied for every file tool.
call_claude() {
  local invocation=$1 json=$2 err=$3 alias=$4 deny p
  deny=("Bash(git commit:*)" "Bash(git push:*)" "Bash(git merge:*)" "Bash(git rebase:*)"
    "Bash(git switch:*)" "Bash(git checkout:*)" "Bash(git branch:*)" "Bash(gh:*)"
    "Bash(ssh:*)" "Bash(scp:*)" "Bash(rsync:*)" "Bash(security:*)"
    "Read(./.env*)" "Read(~/.ssh/**)" "Read(~/.pi/**)" "Read(~/.claude/**)" "Read(~/.zshenv)" "Read(~/.zshrc)")
  local IFS=:
  for p in ${LOOP_GUARD_PATHS:-}; do
    [ -n "$p" ] && deny+=("Read($p/**)" "Edit($p/**)" "Write($p/**)")
  done
  IFS=$' \t\n'
  python3 -I "$ROOT/scripts/render_prompt.py" "$invocation" | (
    unset GH_TOKEN GITHUB_TOKEN SSH_AUTH_SOCK
    export GH_CONFIG_DIR= GIT_SSH_COMMAND=false
    exec "$CLAUDE" -p --model "$alias" --output-format json --no-session-persistence \
      --setting-sources project --strict-mcp-config --disable-slash-commands \
      --permission-mode dontAsk --tools "Read,Write,Edit,Grep,Glob,Bash" \
      --allowedTools Read Write Edit Grep Glob Bash --disallowedTools "${deny[@]}"
  ) > "$json" 2> "$err"
}

# ---------- one pi call ----------
PIFLAGS=(-p --no-session --no-mcp --no-skills --no-extensions -e "$ROOT/.pi/extensions/guard.ts" --approve)
[ -f "$HOME/.pi/agent/extensions/rtk.ts" ] && PIFLAGS+=(-e "$HOME/.pi/agent/extensions/rtk.ts")

# run_agent <invocation> <outfile> <role> <round> <model>
# Sanitised environment for pi only: no GitHub token, no SSH agent, git over
# ssh disabled, empty gh config dir. LOOP_GUARD_PATHS (colon-separated real
# data paths) is passed through to the guard. Failure is read from the reply,
# never from the exit code: `pi -p --mode json` exits 0 even when its last
# message is an HTTP 504. A role with a fallback (FALLBACK_<ROLE>) gets ONE
# attempt, then one on the fallback; without one, 2 attempts. A 429 or quota
# error is retried with backoff, 3 tries, before it counts. Still failing:
# exit 4; each failed attempt keeps its raw JSON and a `cause:` line in
# .loop/<n>/ (gitignored).
run_agent() {
  local invocation=$1 out=$2 role=$3 round=$4 model=$5
  local attempt tries=2 fb="" used from pi_rc=1 usage="" json err cause="" n429=0 nlimit=0 secs
  local fb_var="FALLBACK_$(printf '%s' "$role" | tr '[:lower:]-' '[:upper:]_')"
  # Only valid variable names reach eval (role names are fixed by this script).
  printf '%s' "$fb_var" | grep -Eq '^[A-Z_][A-Z0-9_]*$' && eval "fb=\${$fb_var:-}"
  [ "$fb" = "$model" ] && fb=""  # never fall back onto the same model
  for attempt in $(seq "$tries"); do
    used=$model; from=""
    if [ "$attempt" -eq 2 ] && [ -n "$fb" ]; then
      used=$fb; from=$model
      say "fallback: $role round $round $model -> $fb"
    fi
    json="$LOOP/.raw-$role-r$round-a$attempt.json"
    err="$LOOP/.err-$role-r$round-a$attempt.log"
    while :; do
      set +e
      case "$used" in
        claude/*)
          command -v "$CLAUDE" >/dev/null || die 1 "claude is required for $used"
          call_claude "$invocation" "$json" "$err" "${used#claude/}"
          pi_rc=$?
          set -e
          python3 -I "$ROOT/scripts/extract_claude.py" text < "$json" > "$out" || : > "$out"
          ;;
        *)
          command -v "$PI" >/dev/null || die 1 "pi is required for $used"
          (
            unset GH_TOKEN GITHUB_TOKEN SSH_AUTH_SOCK
            export GH_CONFIG_DIR= GIT_SSH_COMMAND=false
            exec "$PI" "${PIFLAGS[@]}" --mode json --model "$used" "$invocation"
          ) > "$json" 2> "$err"
          pi_rc=$?
          set -e
          python3 -I "$ROOT/scripts/extract_pi_text.py" < "$json" > "$out" || : > "$out"
          ;;
      esac
      if [ "$pi_rc" -eq 0 ] && [ -s "$out" ]; then
        case "$used" in
          claude/*) usage=$(python3 -I "$ROOT/scripts/extract_claude.py" usage < "$json" || echo "0 0") ;;
          *) usage=$(python3 -I "$ROOT/scripts/extract_pi_usage.py" < "$json" || echo "0 0") ;;
        esac
        rm -f "$json"
        break 2
      fi
      case "$used" in
        claude/*)
          cause=$(python3 -I "$ROOT/scripts/extract_claude.py" error < "$json" || echo "unreadable error")
          [ -n "$cause" ] || cause="empty reply"
          [ "$pi_rc" -ne 0 ] && cause="$cause (claude exit $pi_rc)"
          # A subscription limit: wait for the reset, then retry the same call
          # (it does not count as an attempt). A reset further away than
          # LOOP_LIMIT_MAX_WAIT (default 6 h, e.g. a weekly limit) or a 4th
          # limit in one call stops the run with exit 4 and the cause.
          case "$cause" in "rate limit:"*)
            nlimit=$((nlimit + 1))
            secs=$(python3 -I "$ROOT/scripts/extract_claude.py" wait < "$json" || echo -1)
            [ "$secs" -ge 0 ] 2>/dev/null || secs=${LOOP_LIMIT_DEFAULT_WAIT:-1800}  # reset time unknown
            if [ "$nlimit" -le 3 ] && [ "$secs" -le "${LOOP_LIMIT_MAX_WAIT:-21600}" ]; then
              say "usage limit: $role round $round ($used), waiting $((secs + 60)) s for the reset"
              ${LOOP_SLEEP:-sleep} $((secs + 60))
              continue
            fi
            printf 'cause: %s\n' "$cause" >> "$err"
            die 4 "infra error: $role round $round hit the Claude usage limit: ${cause#rate limit: } (trace in .loop/$N/)" ;;
          esac
          ;;
        *)
          cause=$(python3 -I "$ROOT/scripts/extract_pi_error.py" < "$json" || echo "unreadable error")
          [ "$pi_rc" -ne 0 ] && cause="$cause (pi exit $pi_rc)"
          ;;
      esac
      if printf '%s' "$cause" | grep -qiE '429|quota'; then
        n429=$((n429 + 1))
        if [ "$n429" -lt 3 ]; then
          say "429: $role round $round ($used), retry $n429"
          sleep $((n429 * 5))
          continue
        fi
      fi
      break
    done
    printf 'cause: %s\n' "$cause" >> "$err"
    say "infra failure: $role round $round ($used): $cause"
  done
  [ "$pi_rc" -eq 0 ] && [ -s "$out" ] || die 4 "infra error: $role round $round gave no usable reply: $cause (trace in .loop/$N/)"
  local u_in u_out
  read -r u_in u_out <<< "$usage"
  printf '{"role":"%s","model":"%s","round":%s,"input":%s,"output":%s%s}\n' \
    "$role" "$used" "$round" "$u_in" "$u_out" "${from:+,\"fallback_from\":\"$from\"}" >> "$LOOP/usage.jsonl"
  say "done $role round $round ($used)"
}

# verdict <file>: the first line that, once stripped of surrounding
# backticks, asterisks, underscores and spaces, starts with `VERDICT: PASS`,
# `VERDICT: FAIL` or `STOP:`. These words elsewhere in a line do not count;
# no such line gives an empty output (fails closed).
verdict() {
  sed -E 's/^[[:space:]`*_]+//; s/[[:space:]`*_]+$//' "$1" |
    awk '/^(VERDICT: PASS|VERDICT: FAIL|STOP:)/ { print; exit }'
}
stop_if() { local v; v=$(verdict "$1"); case "$v" in STOP:*) printf '%s\n' "$v"; exit 2 ;; esac; }

# plan_validated <dir>: 0 when plan.md is not empty and the highest-round
# plan-review says `VERDICT: PASS`, else 1. Sets PLAN_REVIEW_V and
# PLAN_REVIEW_ROUND from that file for the PR body.
plan_validated() {
  local dir=$1 f r round=0 latest= v
  [ -s "$dir/plan.md" ] || return 1
  for f in "$dir"/plan-review-r*.md; do
    [ -f "$f" ] || continue
    r=${f##*plan-review-r}
    r=${r%.md}
    case $r in *[!0-9]*) continue ;; esac
    if [ "$r" -gt "$round" ]; then round=$r; latest=$f; fi
  done
  [ -n "$latest" ] || return 1
  v=$(verdict "$latest")
  if [ "$v" = "VERDICT: PASS" ]; then
    PLAN_REVIEW_ROUND=$round
    PLAN_REVIEW_V=$v
    return 0
  fi
  return 1
}

# Reviewers and QA read .loop/<n>/diff.patch: rebuilt before every round so a
# fix is never reviewed against the diff from before it.
refresh_diff() { git diff "$BASE"...HEAD > "$LOOP/diff.patch"; }

# The role must stay on the ticket branch (agent contract): leaving it fails
# closed. A role that changed nothing is an error only while the branch holds
# no commit yet. The script commits; set commit.gpgsign in the repo to sign.
commit_work() {
  if [ "$(git branch --show-current)" != "$BRANCH" ]; then
    git switch -q "$BRANCH" 2>/dev/null || true
    die 4 "the role left $BRANCH"
  fi
  if git status --porcelain | grep -q .; then
    git add -A
    git commit -q -m "$1" || die 4 "commit failed (hook or signature)"
    say "commit: $1"
  elif [ "$(git rev-list --count "$BASE"..HEAD 2>/dev/null || echo 0)" -gt 0 ]; then
    say "nothing to commit, going on"
  else
    die 4 "the role changed nothing on $BRANCH"
  fi
}

# ---------- plan <-> plan-review: 3 rounds ----------
PLAN_REVIEW_ROUND=0 PLAN_REVIEW_V=
if plan_validated "$LOOP"; then
  say "resume: plan already validated (round $PLAN_REVIEW_ROUND)"
  touch "$LOOP/usage.jsonl"
else
  rm -f "$LOOP/usage.jsonl" "$LOOP"/plan-review-r*.md
  say "plan ($MODEL_PLAN)"
  run_agent "/plan $N" "$LOOP/plan.md" plan 0 "$MODEL_PLAN"
  stop_if "$LOOP/plan.md"
  [ "$(verdict "$LOOP/plan.md")" = "VERDICT: PASS" ] || die 3 "the plan gave neither VERDICT nor STOP"
  for p in 1 2 3; do
    say "plan-review round $p ($MODEL_PLAN_REVIEW)"
    run_agent "/plan-review $N $p" "$LOOP/plan-review-r$p.md" plan-review "$p" "$MODEL_PLAN_REVIEW"
    stop_if "$LOOP/plan-review-r$p.md"
    PLAN_REVIEW_ROUND=$p PLAN_REVIEW_V=$(verdict "$LOOP/plan-review-r$p.md")
    [ "$PLAN_REVIEW_V" = "VERDICT: PASS" ] && break
    [ "$p" -eq 3 ] && die 3 "plan still refused after 3 rounds"
    say "plan-review round $p: FAIL, revising the plan"
    run_agent "/plan $N $LOOP/plan-review-r$p.md" "$LOOP/plan.md" plan "$p" "$MODEL_PLAN"
    stop_if "$LOOP/plan.md"
    [ "$(verdict "$LOOP/plan.md")" = "VERDICT: PASS" ] || die 3 "the plan gave neither VERDICT nor STOP"
  done
fi

# ---------- branch, dev, commit ----------
# Resume: a local ticket branch with commits beyond the base already holds
# the dev; go straight to review.
if [ "$(git rev-list --count "$BASE..$BRANCH" 2>/dev/null || echo 0)" -gt 0 ]; then
  git switch -q "$BRANCH"
  say "resume: dev already committed, going to review"
else
  git switch -q -c "$BRANCH" "$BASE" 2>/dev/null || git switch -q "$BRANCH"
  say "dev ($MODEL_DEV_USE) on $BRANCH"
  run_agent "/dev $N" "$LOOP/dev.md" dev 0 "$MODEL_DEV_USE"
  stop_if "$LOOP/dev.md"
  commit_work "$TITLE"
fi

# ---------- review [+ review-security] <-> fix: 4 passes, 3 fix rounds ----------
roles="review"; [ "$SECURITY" -eq 1 ] && roles="review review-security"
# Verdicts of an earlier run must not leak into this one.
rm -f "$LOOP"/review*-r*.md "$LOOP"/fix-r*.md "$LOOP"/fix-input-r*.md
rounds=0
for k in 1 2 3 4; do
  rounds=$k
  refresh_diff
  say "review round $k"
  pids=()
  for r in $roles; do
    m=$MODEL_REVIEW; [ "$r" = review-security ] && m=$MODEL_REVIEW_SECURITY
    # Claude roles share one subscription window: run them one after the other.
    case "$m" in
      claude/*) run_agent "/$r $N $k" "$LOOP/$r-r$k.md" "$r" "$k" "$m" ;;
      *) run_agent "/$r $N $k" "$LOOP/$r-r$k.md" "$r" "$k" "$m" & pids+=($!) ;;
    esac
  done
  for p in ${pids[@]+"${pids[@]}"}; do wait "$p" || exit 4; done
  passed=1
  for r in $roles; do
    stop_if "$LOOP/$r-r$k.md"
    [ "$(verdict "$LOOP/$r-r$k.md")" = "VERDICT: PASS" ] || passed=0
  done
  if [ "$passed" -eq 1 ]; then say "review round $k: PASS"; break; fi
  [ "$k" -eq 4 ] && die 3 "still failing after 4 review passes"
  say "review round $k: at least one FAIL"
  cat $(for r in $roles; do printf '%s ' "$LOOP/$r-r$k.md"; done) > "$LOOP/fix-input-r$k.md"
  say "fix round $k ($MODEL_FIX_USE)"
  run_agent "/dev $N $LOOP/fix-input-r$k.md" "$LOOP/fix-r$k.md" fix "$k" "$MODEL_FIX_USE"
  stop_if "$LOOP/fix-r$k.md"
  commit_work "fix: review round $k"
done

# ---------- QA <-> fix: 3 rounds ----------
for q in 0 1 2 3; do
  refresh_diff
  say "QA round $q ($MODEL_QA)"
  run_agent "/qa $N" "$LOOP/qa.md" qa "$q" "$MODEL_QA"
  stop_if "$LOOP/qa.md"
  qa_v=$(verdict "$LOOP/qa.md")
  [ "$qa_v" = "VERDICT: PASS" ] && break
  [ "$q" -eq 3 ] && die 3 "QA still failing after 3 rounds"
  say "QA round $q: FAIL, fixing with qa.md"
  cp "$LOOP/qa.md" "$LOOP/qa-fail-r$((q + 1)).md"
  run_agent "/dev $N $LOOP/qa-fail-r$((q + 1)).md" "$LOOP/fix-qa-r$((q + 1)).md" fix "$((q + 1))" "$MODEL_FIX_USE"
  stop_if "$LOOP/fix-qa-r$((q + 1)).md"
  commit_work "fix: QA round $((q + 1))"
done

# ---------- PR body ----------
usage_summary() {
  python3 -I - "$LOOP/usage.jsonl" <<'PY'
import json, os, sys
rows = [json.loads(l) for l in open(sys.argv[1]) if l.strip()] if os.path.exists(sys.argv[1]) else []
agg = {}
for r in rows:
    a = agg.setdefault(r["role"], [0, 0])
    a[0] += r.get("input") or 0
    a[1] += r.get("output") or 0
for role, (i, o) in agg.items():
    print(f"- {role}: {i} input, {o} output tokens")
PY
}
# `Lesson:` lines of plan, reviews and QA, stripped like verdict() and
# deduplicated: only dev and fix write tasks/lessons.md, so a lesson from a
# run without a fix round would otherwise be lost.
proposed_lessons() {
  local f
  for f in "$LOOP"/plan.md "$LOOP"/plan-review-r*.md "$LOOP"/review*-r*.md "$LOOP"/qa.md; do
    [ -f "$f" ] || continue
    sed -E 's/^[[:space:]`*_]+//; s/[[:space:]`*_]+$//' "$f" \
      | sed -n -E 's/^Lesson:[[:space:]`*_]*(.+)$/\1/p' \
      | awk -v f="$(basename "$f")" '{ print f "\t" $0 }'
  done | awk -F'\t' '!seen[$2]++ { print "- " $1 ": " $2 }'
}
usage_summary > "$LOOP/usage-summary.txt"
{
  # 2 to 5 sentences of the issue body, then Closes, then the evidence.
  python3 -I - "$LOOP/issue.md" "$TITLE" <<'PY'
import re, sys
picked = sys.argv[2]
for p in re.split(r"\n\s*\n+", open(sys.argv[1]).read()):
    s = re.sub(r"^#+\s*", "", " ".join(p.split())).strip()
    if len(s) >= 30:
        picked = " ".join(re.split(r"(?<=[.!?])\s+", s)[:5])
        break
print(picked)
PY
  printf '\nCloses #%s\n' "$N"
  steps=$(awk 'f { print } tolower($0) ~ /^[#* ]*human steps/ { f = 1 }' "$LOOP/qa.md")
  if [ -n "$(printf '%s' "$steps" | tr -d '[:space:]')" ]; then
    printf '\n## Human steps before merge\n%s\n' "$steps"
  fi
  lessons=$(proposed_lessons)
  [ -z "$lessons" ] || printf '\n## Proposed lessons\n\n%s\n' "$lessons"
  printf '\n<details>\n<summary>Agent loop evidence</summary>\n\n## Plan\n\n'
  tail -n +2 "$LOOP/plan.md"
  printf '\n## Verdicts\n\n'
  [ "$PLAN_REVIEW_ROUND" -gt 0 ] && printf -- '- plan-review: %s (round %s)\n' "$PLAN_REVIEW_V" "$PLAN_REVIEW_ROUND"
  for r in $roles; do printf -- '- %s: %s (round %s)\n' "$r" "$(verdict "$LOOP/$r-r$rounds.md")" "$rounds"; done
  printf -- '- QA: %s\n\n## QA\n\n' "$qa_v"
  cat "$LOOP/qa.md"
  printf '\n## Token usage\n\n'
  cat "$LOOP/usage-summary.txt"
  printf '\n</details>\n\nNo agent approval counts: a human reviews the diff and merges.\n'
} > "$LOOP/pr-body.md"

if [ "$DRY" -eq 1 ]; then
  say "dry run: no push, no PR; body in .loop/$N/pr-body.md"
  cat "$LOOP/usage-summary.txt"
  return 0
fi

# ---------- push, PR ----------
say "push $BRANCH"
git push -q -u origin "$BRANCH" || die 1 "push refused by origin"
# Resume: an open PR for the branch is reused and its body refreshed (a
# failed refresh is logged, not fatal).
PR_URL=
if [ "$(gh pr view "$BRANCH" --json state -q .state 2>/dev/null || true)" = OPEN ]; then
  PR_URL=$(gh pr view "$BRANCH" --json url -q .url)
  say "resume: PR already open: $PR_URL"
  gh pr edit "$PR_URL" --body-file "$LOOP/pr-body.md" >/dev/null || say "PR body not refreshed"
else
  PR_URL=$(gh pr create --title "$TITLE" --body-file "$LOOP/pr-body.md") || die 1 "PR creation failed"
  say "PR created: $PR_URL"
fi
PR_NUMBER=$(basename "$PR_URL")

# ---------- CI <-> fix: 3 rounds ----------
# Red: first `gh run rerun --failed` once on every failed run of the head
# commit (most CI failures are flakes), then a fix round with the tail of the
# failed job logs. PR behind the base: `gh pr update-branch`, never a local
# rebase.
failed_runs() {
  gh run list --branch "$BRANCH" --commit "$(git rev-parse HEAD)" --json databaseId,conclusion \
    -q '.[]|select(.conclusion=="failure").databaseId'
}
ci_round=0 reran=0 nok=0
while :; do
  if [ "$(gh pr view "$PR_NUMBER" --json mergeStateStatus -q .mergeStateStatus 2>/dev/null)" = BEHIND ]; then
    say "PR behind the base, updating the branch"
    gh pr update-branch "$PR_NUMBER" >/dev/null || true
    git fetch origin >/dev/null || true
    git reset -q --hard "origin/$BRANCH" || die 1 "cannot align on origin/$BRANCH"
  fi
  if gh pr checks "$PR_NUMBER" "${CHECKS_ARGS[@]}" > "$LOOP/checks.log" 2>&1; then
    say "PR green"
    break
  fi
  # Right after a push GitHub may not have registered the checks yet: retry
  # every 20 s, 10 times. Still none: the repo has no CI for this PR.
  if grep -qi 'no checks reported' "$LOOP/checks.log"; then
    nok=$((nok + 1))
    if [ "$nok" -le 10 ]; then
      say "checks not registered yet ($nok/10), retrying in 20 s"
      sleep 20
      continue
    fi
    say "no CI check reported for this PR"
    break
  fi
  if [ "$reran" -eq 0 ]; then
    reran=1
    for id in $(failed_runs 2>/dev/null || true); do gh run rerun --failed "$id" >/dev/null || true; done
    say "checks red, rerunning the failed jobs once"
    continue
  fi
  reran=0
  ci_round=$((ci_round + 1))
  [ "$ci_round" -gt 3 ] && die 3 "CI still red after 3 fix rounds"
  runs=$(failed_runs 2>/dev/null || true)
  [ -n "$runs" ] || die 1 "checks red but no failed run on the head commit"
  : > "$LOOP/ci-fail-r$ci_round.log"
  for id in $runs; do gh run view "$id" --log-failed 2>/dev/null | tail -n 60 >> "$LOOP/ci-fail-r$ci_round.log" || true; done
  say "CI fix round $ci_round ($MODEL_FIX_USE)"
  run_agent "/dev $N $LOOP/ci-fail-r$ci_round.log" "$LOOP/fix-ci-r$ci_round.md" fix "$ci_round" "$MODEL_FIX_USE"
  stop_if "$LOOP/fix-ci-r$ci_round.md"
  commit_work "fix: CI round $ci_round"
  git push -q || die 1 "push refused by origin"
done

# The tree stays on the ticket branch: the worktree belongs to this track.
say "finished"
cat "$LOOP/usage-summary.txt"
return 0
}
main "$@"; exit $?
