#!/usr/bin/env bash
# Unit tests of verdict() and plan_validated() in scripts/loop.sh, without
# network or GitHub: the two functions are extracted and evaluated, the body
# of loop.sh never runs.
# Run: bash tests/loop_test.sh
set -euo pipefail
unset LOOP_REEXEC LOOP_STARTED_AT MODEL_SYNTHESE FALLBACK_SYNTHESE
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
res=$(LOOP_LIMIT_MAX_WAIT=999999 LOOP_SLEEP="$tmp/fake-sleep" run_claude claude-once) || fail "run did not resume after the reset: $res"
printf '%s' "$res" | grep -q '^VERDICT: PASS' || fail "no PASS after waiting for the reset"
[ -s "$tmp/slept" ] || fail "the loop did not wait for the reset"

# --- run state: state.json written by the traps (no network) ---
sfuncs="$tmp/state-funcs.sh"
for f in write_state set_step exit_state synthesis_wanted synthesize finish on_signal install_traps verdict journal journal_file; do sed -n "/^$f()/,/^}/p" scripts/loop.sh; done > "$sfuncs"
grep -E '^(say|die|stop_if)\(\) \{.*\}$' scripts/loop.sh >> "$sfuncs"
jf() { python3 -I -c 'import json,sys; v=json.load(open(sys.argv[1]))[sys.argv[2]]; print("null" if v is None else str(v).lower() if isinstance(v,bool) else v)' "$1" "$2"; }
run_state() {  # run_state <body> [path-prefix]: runs <body> in a child that behaves like main(); sets $rc
  local d="$tmp/s"; rm -rf "$d"; mkdir -p "$d"
  cat > "$tmp/child.sh" <<CHILD
set -euo pipefail
. "$sfuncs"
N=7; LOOP="$d"; DRY=0; STEP=preflight; LOOP_PASS=; LOOP_PASS_MAX=; LOOP_PARAMS=; LOOP_MSG=; LOOP_SYNTH=; MODEL_SYNTHESE=; LOOP_STARTED_AT=2026-01-01T00:00:00Z
write_state running ""
install_traps
$1
CHILD
  rc=0; PATH="${2:+$2:}$PATH" bash "$tmp/child.sh" >/dev/null 2>&1 || rc=$?
}
chk() {  # chk <body> <exit> <state> [message]
  run_state "$1"
  [ "$rc" = "$2" ] || fail "'$1': exit $rc, expected $2"
  [ "$(jf "$tmp/s/state.json" state)" = "$3" ] || fail "'$1': state $(jf "$tmp/s/state.json" state), expected $3"
  [ "$(jf "$tmp/s/state.json" exit_code)" = "$2" ] || fail "'$1': exit_code wrong"
  [ -z "${4:-}" ] || [ "$(jf "$tmp/s/state.json" message)" = "$4" ] || fail "'$1': message wrong"
  [ "$(jf "$tmp/s/state.json" schema)" = 1 ] || fail "schema"
}
chk 'exit 0' 0 success
chk 'die 1 "x"' 1 not_started x
chk 'exit 64' 64 not_started
printf 'STOP: x\n' > "$tmp/stop.md"
chk "stop_if '$tmp/stop.md'" 2 stopped "STOP: x"
chk 'die 3 "gate"' 3 failed gate
chk 'die 4 "infra"' 4 failed infra
chk 'kill -HUP $$; sleep 1' 129 interrupted
chk 'kill -INT $$; sleep 1' 130 interrupted
chk 'kill -TERM $$; sleep 1' 143 interrupted
msg='he said "no" \ it'"'"'s'
chk "die 3 'he said \"no\" \\ it'\\''s'" 3 failed "$msg"
# Live step: pass_max and params default to null; set_step writes only on change.
chk 'exit 0' 0 success
[ "$(jf "$tmp/s/state.json" params)" = null ] && [ "$(jf "$tmp/s/state.json" pass_max)" = null ] || fail "params/pass_max not null by default"
chk 'set_step review 2 4; exit 0' 0 success
[ "$(jf "$tmp/s/state.json" step)" = review ] && [ "$(jf "$tmp/s/state.json" pass)" = 2 ] && [ "$(jf "$tmp/s/state.json" pass_max)" = 4 ] || fail "set_step review 2 4 wrong"
run_state 'set_step plan 1; cp "$LOOP/state.json" "$LOOP/a"; sleep 0.01; set_step plan 1; cp "$LOOP/state.json" "$LOOP/b"; sleep 0.01; set_step plan 2; cp "$LOOP/state.json" "$LOOP/c"; exit 0'
cmp -s "$tmp/s/a" "$tmp/s/b" || fail "same set_step rewrote the file"
[ "$(jf "$tmp/s/a" updated_at)" \< "$(jf "$tmp/s/c" updated_at)" ] || fail "updated_at did not change on a transition"
# A broken write leaves no partial file and keeps the exit code.
mkdir "$tmp/fakebin"
printf '#!/bin/sh\nprintf %%s '"'"'{"sch'"'"'\nexit 1\n' > "$tmp/fakebin/python3"; chmod +x "$tmp/fakebin/python3"
run_state 'cp "$LOOP/state.json" "$LOOP/old.json"; PATH="'"$tmp"'/fakebin:$PATH"; die 3 broken' ""
[ "$rc" = 3 ] || fail "broken write changed the exit code ($rc)"
cmp -s "$tmp/s/state.json" "$tmp/s/old.json" || fail "broken write changed state.json"
[ "$(jf "$tmp/s/state.json" state)" = running ] || fail "old state lost"
[ -z "$(ls -A "$tmp/s" | grep '^\.state\.json\.' || true)" ] || fail "temp file left behind"
# die in a background subshell writes nothing and keeps the main exit code.
run_state '( die 4 inner ) & wait $! || true; cp "$LOOP/state.json" "$LOOP/snap"; exit 0'
[ "$(jf "$tmp/s/snap" state)" = running ] || fail "background die wrote the state"
[ "$rc" = 0 ] && [ "$(jf "$tmp/s/state.json" state)" = success ] && [ -z "$(jf "$tmp/s/state.json" message)" ] || fail "background die changed the final state"

# --- synthesis: decision table, state field, failing synthesis keeps the exit code ---
eval "$(sed -n '/^synthesis_wanted()/,/^}/p' scripts/loop.sh)"
for c in 0 2 3; do synthesis_wanted "$c" m || fail "synthesis_wanted $c m: expected yes"; done
for c in 1 4 64 130 143; do ! synthesis_wanted "$c" m || fail "synthesis_wanted $c m: expected no"; done
for c in 0 2 3 1 4 64 130; do ! synthesis_wanted "$c" "" || fail "synthesis_wanted $c empty model: expected no"; done
sy() {  # sy <body> <exit> <state> <synthesis> [message]: body runs with MODEL_SYNTHESE=m and a fake run_agent
  run_state "MODEL_SYNTHESE=m; $1"
  [ "$rc" = "$2" ] || fail "synthesis '$1': exit $rc, expected $2"
  [ "$(jf "$tmp/s/state.json" state)" = "$3" ] || fail "synthesis '$1': state $(jf "$tmp/s/state.json" state)"
  [ "$(jf "$tmp/s/state.json" synthesis)" = "$4" ] || fail "synthesis '$1': synthesis $(jf "$tmp/s/state.json" synthesis), expected $4"
  [ -z "${5:-}" ] || [ "$(jf "$tmp/s/state.json" message)" = "$5" ] || fail "synthesis '$1': message wrong"
}
chk 'exit 0' 0 success
[ "$(jf "$tmp/s/state.json" synthesis)" = skipped ] || fail "no model: synthesis not skipped"
run_state 'set_step plan 1; cp "$LOOP/state.json" "$LOOP/live"; exit 0'
[ "$(jf "$tmp/s/live" synthesis)" = null ] || fail "synthesis not null while running"
GOOD='run_agent(){ echo "texte" > "$2"; touch "$LOOP/called"; }'
sy "$GOOD; exit 0" 0 success done
[ -s "$tmp/s/synthese.md" ] && [ -e "$tmp/s/called" ] || fail "synthesis: no synthese.md"
sy "$GOOD; die 3 gate" 3 failed done gate
sy "$GOOD; stop_if '$tmp/stop.md'" 2 stopped done "STOP: x"
skip_case() {  # skip_case <body> <exit> <state>
  rm -f "$tmp/s/called"
  sy "$GOOD; $1" "$2" "$3" skipped
  [ ! -e "$tmp/s/called" ] || fail "synthesis ran for '$1'"
}
skip_case 'die 4 infra' 4 failed
skip_case 'die 1 pre' 1 not_started
skip_case 'exit 64' 64 not_started
skip_case 'kill -TERM $$; sleep 1' 143 interrupted
# A failing synthesis (die 4 inside run_agent) keeps the exit code and the message.
sy 'run_agent(){ ( die 4 x ); }; die 3 gate' 3 failed failed gate
sy 'run_agent(){ ( die 4 x ); }; exit 0' 0 success failed
# While it runs, the final state is already visible.
sy 'run_agent(){ cp "$LOOP/state.json" "$LOOP/live"; echo t > "$2"; }; die 3 gate' 3 failed done
[ "$(jf "$tmp/s/live" state)" = failed ] && [ "$(jf "$tmp/s/live" exit_code)" = 3 ] && [ "$(jf "$tmp/s/live" synthesis)" = running ] || fail "final state not visible while synthesis runs"
# A stop signal during the synthesis keeps the exit code and leaves no `running`.
sy 'run_agent(){ sleep 0.3; kill -TERM $$; sleep 0.3; echo t > "$2"; }; die 3 gate' 3 failed failed gate
# A Claude subscription model now reaches run_agent.
sy 'MODEL_SYNTHESE=claude/haiku; run_agent(){ echo "$5" > "$LOOP/called"; echo t > "$2"; }; exit 0' 0 success done
grep -q '^claude/haiku$' "$tmp/s/called" || fail "claude/* model did not reach run_agent"
sy 'FALLBACK_SYNTHESE=claude/x; run_agent(){ echo called > "$LOOP/called"; echo t > "$2"; }; exit 0' 0 success done
[ -e "$tmp/s/called" ] || fail "run_agent not called with a claude/* fallback"
# An empty reply is a failure.
sy 'run_agent(){ : > "$2"; }; exit 0' 0 success failed

# --- full script, dry run, in a scratch repo with a fake pi ---
mkrepo() {
  local r="$tmp/r"; rm -rf "$r" "$tmp/origin.git" "$tmp/home"; mkdir -p "$tmp/home"
  git init -q --bare "$tmp/origin.git"; git clone -q "$tmp/origin.git" "$r" 2>/dev/null
  ( cd "$r"; git config user.email t@example.com; git config user.name t; git config commit.gpgsign false; git config core.hooksPath /dev/null
    git checkout -q -b main; mkdir scripts .loop; cp "$OLDPWD"/scripts/*.py "$OLDPWD/scripts/loop.sh" scripts/
    printf 'MODEL_PLAN=m\nMODEL_PLAN_REVIEW=m\nMODEL_DEV=m-dev\nMODEL_REVIEW=m-review\nMODEL_REVIEW_SECURITY=m-sec\nMODEL_QA=m\n' > scripts/loop-models.env
    printf '{"defaults":{"dev":"tableonly","review":"tableonly"},"models":[{"alias":"tableonly","provider":"P","name":"N","version":"1","pi":"t/table-only"}]}\n' > scripts/loop-models.json
    mkdir -p .pi/prompts; cp "$OLDPWD/.pi/prompts/synthese.md" .pi/prompts/
    printf '.loop/\n' > .gitignore; git add -A; git commit -q -m init; git push -q origin main 2>/dev/null; git fetch -q origin
    mkdir .loop/9999; printf 'Context\n' > .loop/9999/issue.md )
}
mkrepo
printf 'Context\n\n**Loop:** dev `default`, security review: no\n' > "$tmp/r/.loop/9999/issue.md"
mkdir "$tmp/snaps" "$tmp/marks"
cat > "$tmp/pi" <<'PI'
#!/bin/sh
in=$(cat)
last=$(eval "printf '%s' \"\${$#}\"")
if [ -n "${MODEL_LOG:-}" ]; then
  mdl=; prev=
  for a in "$@"; do [ "$prev" = --model ] && mdl=$a; prev=$a; done
  printf '%s %s\n' "$mdl" "$last" >> "$MODEL_LOG"
fi
n=$(ls "$SNAPS" | wc -l | tr -d ' ')
cp .loop/9999/state.json "$SNAPS/$(printf %03d "$n").json" 2>/dev/null || true
first() { [ -e "$MARKS/$1" ] && return 1; : > "$MARKS/$1"; return 0; }
if [ -n "${FLAGS_LOG:-}" ]; then printf '%s | %s\n' "$*" "$last" >> "$FLAGS_LOG"; fi
case "$in $last" in
  */synthese*) [ -n "${SYNTH_FAIL:-}" ] || echo "Résultat : réussi." ;;
  *"/plan "*) if [ -n "${PLAN_STOP:-}" ]; then echo "STOP: question"; else echo "VERDICT: PASS"; fi ;;
  */dev*) echo x >> dev-change.txt; echo "VERDICT: PASS" ;;
  */review*) if [ -n "${REVIEW_FAIL:-}" ] || first review; then echo "VERDICT: FAIL"; else echo "VERDICT: PASS"; fi ;;
  */qa*) if first qa; then echo "VERDICT: FAIL"; else echo "VERDICT: PASS"; fi ;;
  *) echo "VERDICT: PASS" ;;
esac
PI
chmod +x "$tmp/pi"
# --- Loop line parser: table-driven cases (tests/loop_line_cases.tsv) ---
eval "$(sed -n '/^parse_loop_line()/,/^}/p' scripts/loop.sh)"
cases=tests/loop_line_cases.tsv
ncases=$(($(wc -l < "$cases") - 1))
[ "$ncases" -ge 10 ] || fail "loop line table has fewer than 10 rows"
mkdir -p "$tmp/pl"; : > "$tmp/pl/said"
i=0
while [ "$i" -lt "$ncases" ]; do
  i=$((i + 1)); row=$(sed -n "$((i + 1))p" "$cases")
  c() { printf '%s' "$row" | cut -f"$1"; }
  line=$(c 1); edev=$(c 2); erev=$(c 3); erounds=$(c 4); esec=$(c 5)
  printf 'Context\n\n%s\n' "$line" > "$tmp/pl/issue.md"
  : > "$tmp/pl/said"; rm -f "$tmp/pl/x"
  say() { printf '%s\n' "$*" >> "$tmp/pl/said"; }
  die() { echo "DIE $1" >> "$tmp/pl/said"; exit "$1"; }
  rc=0
  out=$( set -e; cd "$tmp/pl"; prc=0; parse_loop_line "$tmp/pl/issue.md" || prc=$?; [ "$prc" = 0 ] || exit "$prc"; printf '%s|%s|%s|%s' "$LOOP_DEV" "$LOOP_REVIEW" "$LOOP_ROUNDS" "$LOOP_SECURITY" ) || rc=$?
  [ ! -e "$tmp/pl/x" ] || { rm -f "$tmp/pl/x"; fail "case $i: the line ran a command"; }
  if [ "$edev" = '!' ]; then
    [ "$rc" = 1 ] || fail "case $i: expected exit 1, got $rc"
    continue
  fi
  [ "$rc" = 0 ] || fail "case $i: parser exit $rc"
  [ "$edev" = default ] && edev=""
  [ -z "$erounds" ] && erounds=4
  [ "$esec" = no ] && esec=0 || esec=1
  [ "$out" = "$edev|$erev|$erounds|$esec" ] || fail "case $i ($line): got '$out'"
  if [ "$i" = 10 ]; then
    [ "$(wc -l < "$tmp/pl/said")" -eq 1 ] && grep -q 'unknown key ignored: colour' "$tmp/pl/said" || fail "case 10: unknown key not reported once"
  fi
done
# The dev alias reaches eval only after the character check.
grep -n -A4 '\[ -n "\$LOOP_DEV" \]' scripts/loop.sh | grep -q '\[!abcdefghijklmnopqrstuvwxyz\]\*|\*\[!abcdefghijklmnopqrstuvwxyz0123456789-\]\*' || fail "loop.sh: no alias check before the dev eval"
grep -n -A4 '\[ -n "\$LOOP_REVIEW" \]' scripts/loop.sh | grep -q '\[!abcdefghijklmnopqrstuvwxyz\]\*|\*\[!abcdefghijklmnopqrstuvwxyz0123456789-\]\*' || fail "loop.sh: no alias check before the review resolve"
# --- loop.log journal: format, die, terminal bytes, best effort ---
tsre='^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z '
run_state 'say "one"; say "two words"; exit 0'
[ "$(wc -l < "$tmp/s/loop.log")" -eq 2 ] || fail "loop.log: expected 2 lines"
[ "$(grep -cE "$tsre" "$tmp/s/loop.log")" -eq 2 ] || fail "loop.log: line format wrong"
sed -n 1p "$tmp/s/loop.log" | grep -q ' one$' && sed -n 2p "$tmp/s/loop.log" | grep -q ' two words$' || fail "loop.log: messages wrong"
chk 'die 3 "gate"' 3 failed gate
tail -n 1 "$tmp/s/loop.log" | grep -qE "${tsre}gate\$" || fail "die message not in loop.log"
mkdir -p "$tmp/j"
( LOOP="$tmp/j"; . "$sfuncs"; say "a b" 2>"$tmp/err" )
[ "$(cat "$tmp/err")" = "loop: a b" ] || fail "say terminal output changed"
rc=0; ( LOOP="$tmp/nope"; . "$sfuncs"; say x 2>"$tmp/err" ) || rc=$?
[ "$rc" = 0 ] && [ "$(cat "$tmp/err")" = "loop: x" ] && [ ! -e "$tmp/nope" ] || fail "say without .loop folder misbehaves"
mkdir -p "$tmp/j2/loop.log"
rc=0; ( set -e; LOOP="$tmp/j2"; . "$sfuncs"; say x 2>"$tmp/err" ) || rc=$?
[ "$rc" = 0 ] && [ "$(cat "$tmp/err")" = "loop: x" ] || fail "say with unwritable loop.log misbehaves"
dry() { ( cd "$tmp/r" && MODEL_LOG="${MODEL_LOG:-}" SNAPS="$tmp/snaps" MARKS="$tmp/marks" PI_BIN="$tmp/pi" HOME="$tmp/home" scripts/loop.sh 9999 --dry-run </dev/null >"$tmp/out" 2>"$tmp/err" ); }
rc=0; dry || rc=$?
sj="$tmp/r/.loop/9999/state.json"
[ -f "$sj" ] || fail "dry run wrote no state.json"
if [ "$rc" = 0 ]; then
  [ "$(jf "$sj" state)" = success ] && [ "$(jf "$sj" dry_run)" = true ] && [ "$(jf "$sj" exit_code)" = 0 ] || fail "dry run state wrong"
else
  fail "dry run exit $rc, state $(jf "$sj" state): $(jf "$sj" message)"
fi
lg="$tmp/r/.loop/9999/loop.log"
[ -f "$lg" ] || fail "dry run wrote no loop.log"
[ "$(grep -cvE "$tsre" "$lg")" -eq 0 ] || fail "loop.log: a line has no UTC time"
[ "$(grep -c -- '--- run started ---$' "$lg")" -eq 1 ] || fail "loop.log: expected 1 run marker"
{ grep '^loop: ' "$tmp/err" | sed 's/^loop: //'; cat "$tmp/out"; } > "$tmp/expect-log"
sed -E 's/^[0-9T:Z-]+ //' "$lg" | grep -v '^--- run started ---$' | diff - "$tmp/expect-log" >/dev/null || fail "loop.log differs from the terminal output"
[ "$(grep -c VERDICT "$lg" || true)" = 0 ] || fail "loop.log holds agent reply text"
steps="preflight plan code review tests pr ci done"
sig() { for f in "$tmp"/snaps/*.json; do printf '%s %s %s\n' "$(jf "$f" step)" "$(jf "$f" pass)" "$(jf "$f" pass_max)"; done; }
exp='plan 1 null
plan 1 null
code null null
review 1 4
review 1 4
review 2 4
tests 1 null
tests 1 null
tests 2 null'
[ "$(sig)" = "$exp" ] || fail "step snapshots differ: $(sig | tr '\n' ';')"
[ "$(jf "$sj" step)" = done ] && [ "$(jf "$sj" pass)" = null ] || fail "final step is not done"
for st in $(sig | cut -d' ' -f1) "$(jf "$sj" step)"; do case " $steps " in *" $st "*) ;; *) fail "unknown step $st" ;; esac; done
for st in $(grep -oE '(set_step|STEP=)[ ]?[a-z]+' scripts/loop.sh | sed -E 's/^(set_step|STEP=) ?//'); do case " $steps " in *" $st "*) ;; *) fail "unknown step name in loop.sh: $st" ;; esac; done
prev=
for f in "$tmp"/snaps/*.json; do
  cur="$(jf "$f" step) $(jf "$f" pass)"
  if [ -n "$prev" ] && [ "$cur" != "$prev" ]; then [ "$pu" \< "$(jf "$f" updated_at)" ] || fail "updated_at did not increase at $cur"; fi
  prev=$cur pu=$(jf "$f" updated_at)
done
pj='{"dev":"m-dev","review":"m-review","review_rounds":4,"security":false}'
pget() { python3 -I -c 'import json,sys; print(json.dumps(json.load(open(sys.argv[1]))["params"],sort_keys=True,separators=(",",":")))' "$1"; }
for f in "$tmp"/snaps/*.json "$sj"; do [ "$(pget "$f")" = "$pj" ] || fail "params wrong in $f: $(pget "$f")"; done
# Resume: dev is committed, plan is validated: straight to review, ends at done.
rm -f "$tmp"/snaps/* "$tmp"/marks/*
rc=0; dry || rc=$?
[ "$rc" = 0 ] || fail "resume dry run exit $rc"
first_sig=$(sig | sed -n 1p)
[ "$first_sig" = "review 1 4" ] || fail "resume did not start at review: $first_sig"
[ "$(jf "$sj" step)" = done ] || fail "resume final step not done"
[ "$(grep -c -- '--- run started ---$' "$lg")" -eq 2 ] || fail "resume: expected 2 run markers"
touch "$tmp/r/untracked"
rc=0; ( cd "$tmp/r" && PI_BIN="$tmp/pi" HOME="$tmp/home" scripts/loop.sh 9999 --dry-run </dev/null >/dev/null 2>&1 ) || rc=$?
[ "$rc" = 1 ] || fail "dirty tree exit $rc"
[ "$(grep -c -- '--- run started ---$' "$lg")" -eq 3 ] || fail "dirty tree: expected 3 run markers"
tail -n 1 "$lg" | grep -q ' the tree is not clean, stop$' || fail "dirty tree: last loop.log line is not the die message"
[ "$(jf "$sj" params)" = null ] || fail "dirty tree: params not null"
[ "$(jf "$sj" state)" = not_started ] && [ "$(jf "$sj" message)" = "the tree is not clean, stop" ] || fail "dirty tree state wrong"
# Bad and unknown dev aliases stop at preflight (the dirty file is removed first).
rm -f "$tmp/r/untracked"
printf 'Context\n\n**Loop:** dev `bad_alias!`\n' > "$tmp/r/.loop/9999/issue.md"
rc=0; dry || rc=$?
[ "$rc" = 1 ] && [ "$(jf "$sj" state)" = not_started ] || fail "bad alias: exit $rc, state $(jf "$sj" state)"
grep -q 'invalid dev alias' "$tmp/err" || fail "bad alias: message missing"
printf 'Context\n\n**Loop:** dev `nope`\n' > "$tmp/r/.loop/9999/issue.md"
rc=0; dry || rc=$?
[ "$rc" = 1 ] && grep -q 'unknown dev alias' "$tmp/err" || fail "unknown alias: exit $rc"
# Table-only alias: accepted, the say line and params.dev show its Pi id. Env-only alias still works; env beats the table.
# Each case starts from a fresh scratch repo: a committed dev would be resumed, not rerun.
alias_case() {  # alias_case <alias> <expected pi id> <message>: env of the caller applies to the dry run
  mkrepo; rm -f "$tmp"/snaps/* "$tmp"/marks/*
  printf 'Context\n\n**Loop:** dev `%s`, security review: no\n' "$1" > "$tmp/r/.loop/9999/issue.md"
  rc=0; dry || rc=$?
  [ "$rc" = 0 ] && grep -q "dev ($2) on" "$tmp/err" && [ "$(pget "$sj" | grep -c "\"dev\":\"$2\"")" = 1 ] || fail "$3: exit $rc"
}
alias_case tableonly t/table-only "table-only alias"
MODEL_DEV_ENVONLY=e/env-only alias_case envonly e/env-only "env-only alias"
MODEL_DEV_TABLEONLY=e/env-wins alias_case tableonly e/env-wins "env must beat the table"
mkrepo; rm -f "$tmp"/snaps/* "$tmp"/marks/*
printf 'Context\n\n**Loop:** dev `default`, security review: no\n' > "$tmp/r/.loop/9999/issue.md"
rc=0; dry || rc=$?
[ "$rc" = 0 ] && grep -q 'dev (m-dev) on' "$tmp/err" || fail "default dev: exit $rc"
# review <alias>: every standard review pass uses it, the security review keeps MODEL_REVIEW_SECURITY.
review_case() {  # review_case <loop line> : fresh repo, env of the caller applies
  mkrepo; rm -f "$tmp"/snaps/* "$tmp"/marks/*; : > "$tmp/models.log"
  printf 'Context\n\n%s\n' "$1" > "$tmp/r/.loop/9999/issue.md"
  rc=0; MODEL_LOG="$tmp/models.log" dry || rc=$?
}
review_case '**Loop:** review `tableonly`'
[ "$rc" = 0 ] || fail "review tableonly: exit $rc"
grep -q '/review 9999' "$tmp/models.log" && grep -q '/review-security 9999' "$tmp/models.log" || fail "review tableonly: no review lines in the model log"
[ "$(grep '/review 9999' "$tmp/models.log" | grep -vc '^t/table-only ')" = 0 ] || fail "review tableonly: a review pass used another model"
[ "$(grep '/review-security 9999' "$tmp/models.log" | grep -vc '^m-sec ')" = 0 ] || fail "review tableonly: security model changed"
[ "$(pget "$sj" | grep -c '"review":"t/table-only"')" = 1 ] || fail "review tableonly: params.review wrong"
grep -q 'review round 1 (review t/table-only, security m-sec)' "$tmp/err" || fail "review tableonly: say line wrong"
MODEL_REVIEW_FAST=e/review-fast review_case '**Loop:** review `fast`, security review: no'
[ "$rc" = 0 ] && [ "$(pget "$sj" | grep -c '"review":"e/review-fast"')" = 1 ] || fail "review fast: exit $rc"
MODEL_DEV_ONLYDEV=x review_case '**Loop:** review `onlydev`'
[ "$rc" = 1 ] || fail "review onlydev: exit $rc"
review_case '**Loop:** review `nope`'
[ "$rc" = 1 ] && [ "$(jf "$sj" state)" = not_started ] && grep -q 'unknown review alias' "$tmp/err" && grep -q 'MODEL_REVIEW_<ALIAS>' "$tmp/err" || fail "review nope: exit $rc"
review_case '**Loop:** review `bad_alias!`'
[ "$rc" = 1 ] && grep -q 'invalid review alias' "$tmp/err" || fail "review bad alias: exit $rc"
review_case '**Loop:** dev `default`'
[ "$rc" = 0 ] && grep -q '/review 9999' "$tmp/models.log" && [ "$(grep '/review 9999' "$tmp/models.log" | grep -vc '^m-review ')" = 0 ] || fail "no review key: model changed"
# review rounds alone sets no alias; the review model stays MODEL_REVIEW.
review_case '**Loop:** review rounds 2, security review: no'
[ "$(pget "$sj" | grep -c '"review":"m-review"')" = 1 ] || fail "review rounds alone: params.review wrong"
# review rounds n: n failing passes end with exit 3; n-1 fix rounds; bad values stop at preflight.
export REVIEW_FAIL=1
for n in 2 1; do
  printf 'Context\n\n**Loop:** dev `default`, review rounds %s, security review: no\n' "$n" > "$tmp/r/.loop/9999/issue.md"
  rm -f "$tmp"/snaps/* "$tmp"/marks/* "$tmp/r/.loop/9999/fix-r1.md"
  rc=0; dry || rc=$?
  [ "$rc" = 3 ] && [ "$(jf "$sj" state)" = failed ] || fail "rounds $n: exit $rc, state $(jf "$sj" state)"
  [ "$(jf "$sj" message)" = "still failing after $n review passes" ] || fail "rounds $n: message wrong"
  [ "$(pget "$sj" | grep -c "\"review_rounds\":$n")" = 1 ] || fail "rounds $n: params wrong"
  [ -z "$(sig | grep -E "^review ([$((n + 1))-9]) " || true)" ] || fail "rounds $n: pass beyond $n"
  [ "$(sig | grep -c "^review $n $n$")" -ge 1 ] || fail "rounds $n: no pass_max snapshot"
done
[ ! -e "$tmp/r/.loop/9999/fix-r1.md" ] || fail "rounds 1: a fix round ran"
printf 'Context\n\n**Loop:** review rounds 2, security review: no\n' > "$tmp/r/.loop/9999/issue.md"
rm -f "$tmp"/snaps/* "$tmp"/marks/*
rc=0; dry || rc=$?
[ "$rc" = 3 ] && [ -f "$tmp/r/.loop/9999/fix-r1.md" ] && [ "$(sig | grep -c '^review 2 2$')" -ge 1 ] || fail "rounds 2: fix round or pass 2 missing"
unset REVIEW_FAIL
for bad in 0 x; do
  printf 'Context\n\n**Loop:** review rounds %s\n' "$bad" > "$tmp/r/.loop/9999/issue.md"
  rc=0; dry || rc=$?
  [ "$rc" = 1 ] && [ "$(jf "$sj" state)" = not_started ] || fail "rounds $bad: exit $rc, state $(jf "$sj" state)"
  grep -q 'invalid review rounds' "$tmp/err" || fail "rounds $bad: message missing"
done
[ "$(grep -c 'for k in 1 2 3 4' scripts/loop.sh || true)" = 0 ] && [ "$(grep -c -e '-eq 4 \]' scripts/loop.sh || true)" = 0 ] || fail "loop.sh: review pass count still hard-coded"
# --- end-of-run synthesis, full script (dry run) with a fake pi ---
syn_case() {  # syn_case: fresh repo; env of the caller applies
  mkrepo; rm -f "$tmp"/snaps/* "$tmp"/marks/*; : > "$tmp/models.log"; : > "$tmp/flags.log"
  printf 'Context\n\n**Loop:** dev `default`, security review: no\n' > "$tmp/r/.loop/9999/issue.md"
  rc=0; MODEL_LOG="$tmp/models.log" FLAGS_LOG="$tmp/flags.log" dry || rc=$?
}
sd="$tmp/r/.loop/9999"
syn_case
[ "$rc" = 0 ] && [ "$(jf "$sj" synthesis)" = skipped ] && [ ! -e "$sd/synthese.md" ] && ! grep -q '/synthese' "$tmp/models.log" || fail "no model: a synthesis ran or the field is wrong"
MODEL_SYNTHESE=m-syn syn_case
[ "$rc" = 0 ] && [ "$(jf "$sj" synthesis)" = done ] && [ -s "$sd/synthese.md" ] || fail "synthesis with a model: exit $rc, synthesis $(jf "$sj" synthesis)"
grep -q '^m-syn /synthese 9999$' "$tmp/models.log" || fail "synthesis did not use MODEL_SYNTHESE"
grep -q '"role":"synthese","model":"m-syn"' "$sd/usage.jsonl" || fail "no synthese line in usage.jsonl"
! grep -q 'réussi' "$sd/pr-body.md" || fail "synthesis text in the PR body"
sline=$(grep '/synthese 9999$' "$tmp/flags.log")
case "$sline" in *--no-extensions*) ;; *) fail "synthesis agent: no --no-extensions"; esac
case "$sline" in *--no-mcp*"-e "*"/.pi/extensions/guard.ts"*|*"-e "*"/.pi/extensions/guard.ts"*--no-mcp*) ;; *) fail "synthesis agent runs without the guard flags: $sline" ;; esac
# Rerun with an empty model removes the old file.
rc=0; dry || rc=$?
[ "$rc" = 0 ] && [ ! -e "$sd/synthese.md" ] && [ "$(jf "$sj" synthesis)" = skipped ] || fail "rerun kept the old synthese.md"
# Exits 3 and 2 get a synthesis, exit 1 gets none.
REVIEW_FAIL=1 MODEL_SYNTHESE=m-syn syn_case
[ "$rc" = 3 ] && [ "$(jf "$sj" synthesis)" = done ] && [ -s "$sd/synthese.md" ] || fail "exit 3: rc $rc, synthesis $(jf "$sj" synthesis)"
PLAN_STOP=1 MODEL_SYNTHESE=m-syn syn_case
[ "$rc" = 2 ] && [ "$(jf "$sj" synthesis)" = done ] || fail "exit 2: rc $rc, synthesis $(jf "$sj" synthesis)"
MODEL_SYNTHESE=m-syn mkrepo; rm -f "$tmp"/snaps/* "$tmp"/marks/*
printf 'Context\n\n**Loop:** dev `bad_alias!`\n' > "$tmp/r/.loop/9999/issue.md"
rc=0; MODEL_SYNTHESE=m-syn dry || rc=$?
[ "$rc" = 1 ] && [ "$(jf "$sj" synthesis)" = skipped ] && [ ! -e "$sd/synthese.md" ] || fail "exit 1: a synthesis ran"
# Two failed attempts: the original exit code, failed, two traces.
SYNTH_FAIL=1 MODEL_SYNTHESE=m-syn syn_case
[ "$rc" = 0 ] && [ "$(jf "$sj" synthesis)" = failed ] && [ ! -s "$sd/synthese.md" ] || fail "failed synthesis: rc $rc, synthesis $(jf "$sj" synthesis)"
[ "$(ls "$sd"/.err-synthese-r0-a*.log | wc -l | tr -d ' ')" = 2 ] || fail "failed synthesis: expected two traces"
# A Claude subscription model runs through a fake claude, for exits 0, 3 and 2.
fake claude-syn '{"type":"result","subtype":"success","is_error":false,"result":"Résultat : réussi.","usage":{"input_tokens":1,"cache_read_input_tokens":0,"cache_creation_input_tokens":0,"output_tokens":2}}'
CLAUDE_BIN="$tmp/claude-syn" MODEL_SYNTHESE=claude/haiku syn_case
[ "$rc" = 0 ] && [ "$(jf "$sj" synthesis)" = done ] && [ -s "$sd/synthese.md" ] || fail "claude synthesis: rc $rc, synthesis $(jf "$sj" synthesis)"
grep -q '"role":"synthese","model":"claude/haiku"' "$sd/usage.jsonl" || fail "claude synthesis: no usage line"
grep -q -- '--model haiku' "$tmp/flags" || fail "claude synthesis: alias not passed"
! grep -q '/synthese' "$tmp/models.log" || fail "claude synthesis went through pi"
REVIEW_FAIL=1 CLAUDE_BIN="$tmp/claude-syn" MODEL_SYNTHESE=claude/haiku syn_case
[ "$rc" = 3 ] && [ "$(jf "$sj" synthesis)" = done ] && [ -s "$sd/synthese.md" ] || fail "claude synthesis exit 3: rc $rc"
PLAN_STOP=1 CLAUDE_BIN="$tmp/claude-syn" MODEL_SYNTHESE=claude/haiku syn_case
[ "$rc" = 2 ] && [ "$(jf "$sj" synthesis)" = done ] && [ -s "$sd/synthese.md" ] || fail "claude synthesis exit 2: rc $rc"
# A failing model with a Claude fallback: the fallback runs on the fake claude.
SYNTH_FAIL=1 FALLBACK_SYNTHESE=claude/haiku CLAUDE_BIN="$tmp/claude-syn" MODEL_SYNTHESE=m-syn syn_case
[ "$rc" = 0 ] && [ "$(jf "$sj" synthesis)" = done ] && [ -s "$sd/synthese.md" ] || fail "claude fallback: rc $rc, synthesis $(jf "$sj" synthesis)"
# A claude error: exit code unchanged, synthesis failed.
fake claude-err '{"type":"result","subtype":"success","is_error":true,"result":"boom"}'
CLAUDE_BIN="$tmp/claude-err" MODEL_SYNTHESE=claude/haiku syn_case
[ "$rc" = 0 ] && [ "$(jf "$sj" synthesis)" = failed ] && [ ! -s "$sd/synthese.md" ] || fail "claude error: rc $rc, synthesis $(jf "$sj" synthesis)"
# The real defaults file: empty when unset (the kit names no model), empty when set empty.
( unset MODEL_SYNTHESE; . scripts/loop-models.env; [ -z "$MODEL_SYNTHESE" ] ) || fail "default MODEL_SYNTHESE is not empty"
( MODEL_SYNTHESE=; . scripts/loop-models.env; [ -z "$MODEL_SYNTHESE" ] ) || fail "an empty MODEL_SYNTHESE was replaced by the default"
# issue_changed: a change to the first **Loop:** line alone is not a change.
eval "$(sed -n '/^issue_changed()/,/^}/p' scripts/loop.sh)"
mkdir -p "$tmp/ic"
ic() {  # ic <old-text> <new-text>: prints the status of issue_changed
  printf '%s' "$1" > "$tmp/ic/old"; printf '%s' "$2" > "$tmp/ic/new"
  local r=0; issue_changed "$tmp/ic/old" "$tmp/ic/new" || r=$?; echo "$r"
}
b1=$'Context\n\n- [ ] one\n\n**Loop:** dev `default`, security review: no\n'
b2=$'Context\n\n- [ ] one\n\n**Loop:** dev `fast`, security review: yes\n'
b3=$'Context\n\n- [ ] two\n\n**Loop:** dev `default`, security review: no\n'
b4=$'Context\n\n- [ ] two\n\n**Loop:** dev `fast`, security review: yes\n'
[ "$(ic "$b1" "$b2")" = 1 ] || fail "issue_changed: Loop line alone must not count"
[ "$(ic "$b1" "$b3")" = 0 ] || fail "issue_changed: a criterion change must count"
[ "$(ic "$b1" "$b4")" = 0 ] || fail "issue_changed: Loop line and criterion must count"
[ "$(ic "$b1" "$b1")" = 1 ] || fail "issue_changed: identical must not count"
[ "$(ic $'a\nb\n' $'a\nb\n')" = 1 ] || fail "issue_changed: no Loop line, identical"
[ "$(ic $'a\nb\n' $'a\nc\n')" = 0 ] || fail "issue_changed: no Loop line, different"
[ "$(ic "$b1" "$b1"$'**Loop:** x\n')" = 0 ] || fail "issue_changed: a second Loop line is content"
rc=0; issue_changed "$tmp/ic/old" "$tmp/ic/missing" || rc=$?
[ "$rc" = 0 ] || fail "issue_changed: unreadable file must fail closed"
# Call site wiring.
call=$(grep -n 'issue_changed "\$LOOP/issue.md" "\$LOOP/issue.new"' scripts/loop.sh | head -1 | cut -d: -f1)
[ -n "$call" ] || fail "call site: issue_changed not used on issue.md / issue.new"
rmn=$(grep -n 'rm -f "\$LOOP/plan.md"' scripts/loop.sh | head -1 | cut -d: -f1)
[ -n "$rmn" ] && [ "$rmn" -gt "$call" ] && [ $((rmn - call)) -le 2 ] || fail "call site: plan removal not guarded by issue_changed"
mvn=$(grep -n 'mv "\$LOOP/issue.new" "\$LOOP/issue.md"' scripts/loop.sh | head -1 | cut -d: -f1)
pln=$(grep -n 'parse_loop_line "\$LOOP/issue.md"' scripts/loop.sh | tail -1 | cut -d: -f1)
[ -n "$mvn" ] && [ -n "$pln" ] && [ "$mvn" -lt "$pln" ] || fail "call site: issue.md must be replaced before the Loop line is parsed"
echo "loop_test: 8 + 8 claude-runner + state, live-step, loop.log, synthesis (Claude model included) and issue_changed cases ok"
