#!/usr/bin/env bash
# Tests of scripts/loop-models.json, scripts/loop_models.py and resolve_model()
# in scripts/loop.sh. No network. Run: bash tests/loop_models_test.sh
set -euo pipefail
unset LOOP_REEXEC LOOP_STARTED_AT
cd "$(dirname "$0")/.."
ROOT=$PWD
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }
PY="python3 -I scripts/loop_models.py"
eval "$(sed -n '/^resolve_model()/,/^}/p' scripts/loop.sh)"

# --- the real table ---
$PY check scripts/loop-models.json || fail "the real table is invalid"
n=$(python3 -I -c 'import json,sys; print(len(json.load(open(sys.argv[1]))["models"]))' scripts/loop-models.json)
[ "$n" -ge 3 ] || fail "real table: expected entries"

# --- synthetic tables ---
good='{"defaults":{"dev":"a","review":"a"},"models":[{"alias":"a","provider":"P","name":"N","version":"1","pi":"p/a"}]}'
mk() { printf '%s' "$2" > "$tmp/$1.json"; }
bad() {  # bad <label> <json>: check must fail, and give no file fragment
  mk "$1" "$2"
  if out=$($PY check "$tmp/$1.json" 2>&1); then fail "check accepted: $1"; fi
  case "$out" in *SECRETFRAGMENT*) fail "error message quotes the file: $1" ;; esac
}
mk good "$good"; $PY check "$tmp/good.json" || fail "good table refused"
mod() { python3 -I -c 'import json,sys; d=json.loads(sys.argv[1]); exec(sys.argv[2]); print(json.dumps(d))' "$good" "$1"; }
bad invalid-json '{"models": SECRETFRAGMENT'
bad no-models "$(mod 'd["models"]=[]')"
bad missing-name "$(mod 'del d["models"][0]["name"]')"
bad empty-version "$(mod 'd["models"][0]["version"]=""')"
bad non-string "$(mod 'd["models"][0]["provider"]=3')"
bad unknown-key "$(mod 'd["models"][0]["url"]="SECRETFRAGMENT"')"
bad dup-alias "$(mod 'd["models"].append(dict(d["models"][0]))')"
bad upper-alias "$(mod 'd["models"][0]["alias"]="Bad_1"; d["defaults"]={"dev":"Bad_1","review":"Bad_1"}')"
bad accent-alias "$(mod 'd["models"][0]["alias"]="é"; d["defaults"]={"dev":"é","review":"é"}')"
bad default-alias "$(mod 'd["models"][0]["alias"]="default"; d["defaults"]={"dev":"default","review":"default"}')"
bad no-defaults "$(mod 'del d["defaults"]')"
bad defaults-unknown "$(mod 'd["defaults"]["review"]="zzz"')"
bad defaults-missing "$(mod 'del d["defaults"]["dev"]')"
for p in 'a;b' 'a b' 'a"b' 'a
b' 'é' ''; do
  mk pi "$(python3 -I -c 'import json,sys; d=json.loads(sys.argv[1]); d["models"][0]["pi"]=sys.argv[2]; print(json.dumps(d))' "$good" "$p")"
  ! $PY check "$tmp/pi.json" 2>/dev/null || fail "bad pi accepted: $(printf '%s' "$p" | od -c | head -1)"
  ! ( ROOT=$tmp; mkdir -p "$tmp/scripts"; cp scripts/loop_models.py "$tmp/scripts/"; cp "$tmp/pi.json" "$tmp/scripts/loop-models.json"; resolve_model a dev >/dev/null 2>&1 ) || fail "resolve_model accepted a bad pi"
done
[ "$($PY pi "$tmp/good.json" a)" = p/a ] || fail "pi lookup wrong"
! $PY pi "$tmp/good.json" nope 2>/dev/null || fail "unknown alias accepted by pi"
[ "$($PY default-pi "$tmp/good.json" dev)" = p/a ] || fail "default-pi wrong"

# --- resolve_model ---
rm -rf "$tmp/scripts"; mkdir -p "$tmp/scripts"; cp scripts/loop_models.py "$tmp/scripts/"
cat > "$tmp/scripts/loop-models.json" <<'JSON'
{"defaults":{"dev":"tableonly","review":"tableonly"},"models":[
 {"alias":"tableonly","provider":"P","name":"N","version":"1","pi":"t/table-only"},
 {"alias":"both-one","provider":"P","name":"N","version":"1","pi":"t/from-table"}]}
JSON
ROOT=$tmp
r() { ( resolve_model "$@" 2>/dev/null ); }
[ "$(r tableonly dev)" = t/table-only ] || fail "table-only alias not resolved"
[ "$(r tableonly review)" = t/table-only ] || fail "table-only alias not resolved for review"
[ "$(MODEL_DEV_ENVONLY=e/env-only r envonly dev)" = e/env-only ] || fail "env-only alias not resolved"
[ "$(MODEL_DEV_BOTH_ONE=e/from-env r both-one dev)" = e/from-env ] || fail "env must beat the table"
[ "$(r both-one dev)" = t/from-table ] || fail "table value not used"
! r nope dev || fail "unknown alias accepted"
! r default dev || fail "default must not resolve"
! r "" dev || fail "empty alias accepted"
! r 'Bad' dev || fail "upper-case alias accepted"
! r 'é' dev || fail "non-ASCII alias accepted"
! r 'a;b' dev || fail "bad characters accepted"
! r tableonly other || fail "unknown role accepted"
rc=0; ( resolve_model nope dev >/dev/null 2>&1 ) || rc=$?; [ "$rc" = 1 ] || fail "unknown alias: exit $rc"
# Invalid table: table lookups fail closed, environment aliases still work.
printf '{"models": [' > "$tmp/scripts/loop-models.json"
! r tableonly dev || fail "invalid table accepted"
[ "$(MODEL_DEV_ENVONLY=e/env-only r envonly dev)" = e/env-only ] || fail "env alias must not need the table"
# No table file: environment aliases only.
rm "$tmp/scripts/loop-models.json"
! r tableonly dev || fail "missing table: alias accepted"
[ "$(MODEL_DEV_ENVONLY=e/env-only r envonly dev)" = e/env-only ] || fail "missing table: env alias refused"
ROOT=$PWD

# --- table defaults and loop-models.env must agree ---
compare_defaults() {  # compare_defaults <table> <env file>: 0 when defaults.dev/review match MODEL_DEV/MODEL_REVIEW
  ( . "$2"
    [ "$($PY default-pi "$1" dev)" = "$MODEL_DEV" ] || exit 1
    [ "$($PY default-pi "$1" review)" = "$MODEL_REVIEW" ] || exit 1 )
}
# The kit ships MODEL_DEV and MODEL_REVIEW empty (to fill): compare only once they are filled.
if ( unset MODEL_DEV MODEL_REVIEW; . scripts/loop-models.env; [ -n "$MODEL_DEV$MODEL_REVIEW" ] ); then
  ( unset MODEL_DEV MODEL_REVIEW; compare_defaults scripts/loop-models.json scripts/loop-models.env ) || fail "defaults of the table differ from loop-models.env"
  # When MODEL_DEV or MODEL_REVIEW are set in the environment, they must equal the defaults too.
  compare_defaults scripts/loop-models.json scripts/loop-models.env || fail "defaults of the table differ from MODEL_DEV or MODEL_REVIEW"
else
  echo "loop_models_test: MODEL_DEV and MODEL_REVIEW empty, defaults comparison skipped (fill scripts/loop-models.env)"
fi
printf 'MODEL_DEV=other/model\nMODEL_REVIEW=example/balanced\n' > "$tmp/mismatch.env"
! compare_defaults scripts/loop-models.json "$tmp/mismatch.env" || fail "a mismatching MODEL_DEV was not caught"
printf 'MODEL_DEV=example/balanced\nMODEL_REVIEW=other/model\n' > "$tmp/mismatch.env"
! compare_defaults scripts/loop-models.json "$tmp/mismatch.env" || fail "a mismatching MODEL_REVIEW was not caught"
echo "loop_models_test: table, checker, resolve_model and defaults cases ok"
