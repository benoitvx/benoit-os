#!/usr/bin/env bash
# Unit tests of verdict() and plan_validated() in scripts/loop.sh, without
# network or GitHub: the two functions are extracted and evaluated, the body
# of loop.sh never runs.
# Run: bash tests/loop_test.sh
set -euo pipefail
cd "$(dirname "$0")/.."
eval "$(sed -n '/^verdict()/,/^}/p' scripts/loop.sh)"
eval "$(sed -n '/^plan_validated()/,/^}/p' scripts/loop.sh)"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }

v() {  # v <expected> <file content>
  printf '%b' "$2" > "$tmp/v.md"
  [ "$(verdict "$tmp/v.md")" = "$1" ] || fail "verdict of '$2' is not '$1'"
}
v "VERDICT: PASS" 'A remark before the verdict.\n\n**VERDICT: PASS**\n'
v "VERDICT: FAIL" '`VERDICT: FAIL`\n'
v "STOP: a decision is missing." 'STOP: a decision is missing.\n'
v "" 'The reviewer quoted VERDICT: PASS mid-sentence.\n'
v "" 'Nothing to report.\n'

mkdir "$tmp/ok" "$tmp/redone" "$tmp/none"
printf 'plan\n' > "$tmp/ok/plan.md"; printf 'VERDICT: FAIL\n' > "$tmp/ok/plan-review-r1.md"; printf '**VERDICT: PASS**\n' > "$tmp/ok/plan-review-r2.md"
plan_validated "$tmp/ok" || fail "plan with a last review PASS is not validated"
[ "$PLAN_REVIEW_ROUND/$PLAN_REVIEW_V" = "2/VERDICT: PASS" ] || fail "round and verdict not set"
printf 'plan\n' > "$tmp/redone/plan.md"; printf 'VERDICT: PASS\n' > "$tmp/redone/plan-review-r1.md"; printf 'VERDICT: FAIL\n' > "$tmp/redone/plan-review-r2.md"
! plan_validated "$tmp/redone" || fail "last review FAIL after a PASS must not validate"
printf 'VERDICT: PASS\n' > "$tmp/none/plan-review-r1.md"
! plan_validated "$tmp/none" || fail "no plan.md must not validate"

# --- Claude runner: run_agent with a fake `claude` (no network, no real model) ---
eval "$(sed -n '/^call_claude()/,/^}/p' scripts/loop.sh)"
eval "$(sed -n '/^run_agent()/,/^}/p' scripts/loop.sh)"
say() { :; }
die() { echo "DIE $1: $2"; exit "$1"; }
fake() {  # fake <name> <json>: a claude that prints <json> and records its flags
  printf '#!/bin/sh\ncat > /dev/null\necho "$@" > "%s/flags"\nprintf %%s '"'"'%s'"'"'\n' "$tmp" "$2" > "$tmp/$1"
  chmod +x "$tmp/$1"
}
run_claude() {  # run_claude <fake> -> output of run_agent in a subshell
  ( ROOT=$PWD; N=1; LOOP="$tmp/loop"; CLAUDE="$tmp/$1"; PI=pi; PIFLAGS=(); mkdir -p "$LOOP"; : > "$LOOP/usage.jsonl"
    run_agent "/review 1 1" "$LOOP/out.md" review 1 claude/haiku 2>&1; cat "$LOOP/out.md" "$LOOP/usage.jsonl" 2>/dev/null )
}
fake claude-ok '{"type":"result","subtype":"success","is_error":false,"result":"VERDICT: PASS\nfine","usage":{"input_tokens":1,"cache_read_input_tokens":4,"cache_creation_input_tokens":0,"output_tokens":2}}'
res=$(run_claude claude-ok) || fail "claude role failed on a good reply"
printf '%s' "$res" | grep -q '^VERDICT: PASS' || fail "claude reply not written to the role file"
printf '%s' "$res" | grep -q '"model":"claude/haiku","round":1,"input":5,"output":2' || fail "claude usage line wrong"
grep -q -- '--model haiku' "$tmp/flags" || fail "alias not passed as --model"
grep -q -- '--setting-sources project' "$tmp/flags" || fail "user settings not excluded"
grep -q 'Bash(gh:\*)' "$tmp/flags" || fail "gh not denied"
fake claude-limit '{"type":"result","subtype":"success","is_error":true,"result":"5-hour limit reached, resets 9pm"}'
# A limit far from its reset (more than LOOP_LIMIT_MAX_WAIT) stops the run, no sleep.
res=$(LOOP_LIMIT_MAX_WAIT=0 LOOP_SLEEP=false run_claude claude-limit) && fail "far reset did not stop the run" || true
printf '%s' "$res" | grep -q 'DIE 4: .*usage limit: .*resets 9pm' || fail "usage limit message wrong: $res"
# Otherwise it waits (fake sleep) and retries: a fake that fails once, then succeeds.
printf '#!/bin/sh\ncat > /dev/null\nif [ -f "%s/seen" ]; then printf %%s '"'"'{"subtype":"success","is_error":false,"result":"VERDICT: PASS","usage":{}}'"'"'; else touch "%s/seen"; printf %%s '"'"'{"subtype":"success","is_error":true,"result":"limit reached, resets 9pm"}'"'"'; fi\n' "$tmp" "$tmp" > "$tmp/claude-once"; chmod +x "$tmp/claude-once"
printf '#!/bin/sh\necho "$1" > "%s/slept"\n' "$tmp" > "$tmp/fake-sleep"; chmod +x "$tmp/fake-sleep"
res=$(LOOP_SLEEP="$tmp/fake-sleep" run_claude claude-once) || fail "run did not resume after the reset: $res"
printf '%s' "$res" | grep -q '^VERDICT: PASS' || fail "no PASS after waiting for the reset"
[ -s "$tmp/slept" ] || fail "the loop did not wait for the reset"
echo "loop_test: 8 + 8 claude-runner cases ok"
