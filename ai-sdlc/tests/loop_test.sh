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
echo "loop_test: 8 cases ok"
