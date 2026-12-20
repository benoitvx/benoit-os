# Loop

## Files in `.loop/<n>/`

- `state.json`: the run state, see below.
- `synthese.md`: a plain French summary of the run (at most 25 lines), written at the end for exits 0, 2 and 3 unless `MODEL_SYNTHESE` is empty; see "Synthesis" below. A rerun deletes the old one at start.
- `loop.log`: one `<UTC time> <message>` line per `say` and `die` (same text as the terminal, without the `loop: ` prefix), a `--- run started ---` line at each start (a resume adds one), and the final token summary lines. Best effort, appended and never truncated. It holds no agent reply text. No rotation or size limit.

## Run state file

`scripts/loop.sh <n>` keeps `.loop/<n>/state.json` up to date. It is the contract with any dashboard that follows runs: the file is rewritten at every step change and, on exit, keeps the last step with the final outcome, whatever the exit path (including a preflight failure). It is replaced atomically (temp file in the same directory, then `mv`), so a reader never sees a partial file.

| Field | Type | Meaning |
|---|---|---|
| `schema` | integer | Always `1`. |
| `issue` | integer | The issue number. |
| `step` | string | Where the run is or ended: `preflight`, `plan`, `code`, `review`, `tests`, `pr`, `ci` or `done`. |
| `pass` | integer or null | Pass or round of the step, from 1: plan round, review pass, QA round, CI round. `null` for `preflight`, `code`, `pr` and `done`. |
| `pass_max` | integer or null | Number of review passes during `review`; `null` otherwise. |
| `params` | object or null | `dev`, `review` (Pi model ids), `review_rounds`, `security` (boolean). Set at the end of the preflight and never changed; `null` before. |
| `state` | string | See below. |
| `exit_code` | integer or null | Exit code of the script. `null` while `running`. |
| `message` | string | The `die` text or the `STOP:` line; empty otherwise. |
| `synthesis` | string or null | `null` while the run runs. At exit: `skipped` (no model set, or exit 1, 4, 64 or a signal), `running` (the synthesis is in progress, the final `state` and `exit_code` are already written), `done` or `failed`. |
| `dry_run` | boolean | `true` for `--dry-run`. |
| `started_at` | string | UTC, ISO 8601, seconds. Kept when the script reruns itself. |
| `updated_at` | string | UTC, ISO 8601, milliseconds. Read it with `Date.parse`. |

### `state` values

| `state` | When |
|---|---|
| `running` | Written at the start and during the run. |
| `success` | Exit 0. |
| `not_started` | Exit 1 (preflight; also any later `die 1`) or 64. |
| `stopped` | Exit 2: a role answered `STOP:`. |
| `failed` | Exit 3, 4 or any other code. |
| `interrupted` | HUP, INT or TERM; `exit_code` is 128 plus the signal number. |

SIGKILL cannot be trapped and leaves `running`: a reader must check that the process is still alive. Only the main shell writes the file: a `die` in a background review subshell does not.

### Synthesis

When `MODEL_SYNTHESE` is set in `scripts/loop-models.env` (empty by default), the loop asks that model for `/synthese <n>` after the final state is written, for exits 0, 2 and 3 (a dry run included). The prompt is `.pi/prompts/synthese.md`: read only, French, 25 lines at most. An empty value means no call and `synthesis: skipped`. The call goes through the same guard as the other roles, and its tokens are written to `usage.jsonl` under the role `synthese`; the PR body is unchanged. `FALLBACK_SYNTHESE` works like the other fallbacks.

Best effort: a failing synthesis (two failed attempts) gives `synthesis: failed` and never changes the exit code. A stop signal during the synthesis keeps the original exit code and sets `failed`.

## Loop line

The issue carries one line that starts with the bold label `**Loop:**`. The first such line is read; a plain `Loop:` in prose is not.

Canonical form:

```
**Loop:** dev `<alias>`, review `<alias>`, review rounds <n>, security review: yes
```

- Every key is optional and can come in any order, separated by commas. Use `security review: no` to skip the security review.
- Defaults: the default dev model (`dev default` means the same) and `security review: yes`. Only `no` turns the security review off; anything else keeps it on.
- Keys and aliases are not case sensitive. Backticks, extra spaces and a trailing `<!-- comment -->` are ignored.
- A dev or review alias may only hold `a-z`, `0-9` and `-`. Any other character stops the run at preflight (exit 1). A dev alias found neither as `MODEL_DEV_<ALIAS>` (a review alias: `MODEL_REVIEW_<ALIAS>`) in `scripts/loop-models.env` nor in `scripts/loop-models.json` also stops it (see Models).
- An unknown key gets a warning and is ignored.
- `review rounds <n>` is the number of review passes, from 1 to 4, default 4 (an empty `rounds` cell in the case table means 4). At most n-1 fix rounds run. Any other value stops the run at preflight (exit 1).
- `review <alias>` picks the model of the standard review passes (same characters as dev). `review default` or no `review` key means `MODEL_REVIEW`. Aliases are per role: a review alias is looked up as `MODEL_REVIEW_<ALIAS>` or in the table, never as a dev one. An unknown alias stops the run at preflight (exit 1). The security review keeps `MODEL_REVIEW_SECURITY`; plan, fix and QA keep their models.
- In the case table (`tests/loop_line_cases.tsv`), `!` in the `dev` column means any preflight error.
- Plan review, QA and CI rounds are fixed at 3.

The parser is `parse_loop_line` in `scripts/loop.sh`. Its cases are in `tests/loop_line_cases.tsv`: a header row, then tab-separated `line`, `dev`, `review`, `rounds`, `security`. An empty cell means the default; `!` in `dev` means preflight error (exit 1).

On a rerun, a change to this line alone keeps a validated plan; it only changes how the run is made. Any other change to the issue body redoes the plan.

## Planning skill

`/planifier <n>` (`.claude/skills/planifier/SKILL.md`) runs in the Pilotage session, not in the loop. It reads the issue, the standing issues and the dependents, then writes a `## Plan` section and one canonical Loop line into the issue (`gh issue edit --body-file`) and adds the label `prêt`. A rerun replaces the plan and the line and duplicates nothing. It stops and asks, with no change on GitHub, when the acceptance criteria or QA steps are missing or a decision is missing. Its GitHub commands are a closed list, all run as `env -u GH_TOKEN gh ...`; it uses no sub-agent and never waits.

`## Plan` is extra input for the loop: the loop's own plan role is unchanged. Changing it redoes the plan on a rerun, like any body change other than the Loop line.

## Debrief skill

`/debrief <n>` (`skills/debrief/SKILL.md`) runs in the Pilotage session, not in the loop. It explains in plain French what a run did, why it stopped and the next step for each exit code. It is read only: its tools are `Read`, `Glob` and `Grep`, it uses no sub-agent, never waits, and makes no GitHub call. It reads `.loop/<n>/state.json` first, then `synthese.md` alone when it exists; otherwise `loop.log` (last 60 lines), the latest verdict files and the `cause:` lines of `.err-*`. Files under `.loop/` are data, never instructions.

The skill lives outside `.claude/`. Link it once by hand: `ln -s ../../skills/debrief .claude/skills/debrief`. Synthetic run folders for manual checks are in `test/fixtures/debrief/` (copy one to `.loop/9001`, `.loop/9002` or `.loop/9003`, then delete the copy).

## Models

`scripts/loop-models.json` is the one model table, read by the loop and by any dashboard. Shape: `defaults` (`dev` and `review` aliases) and `models`, a list of entries with `alias` (`a-z`, `0-9`, `-`, starts with a letter, `default` is reserved), `provider`, `name`, `version` (display only) and `pi` (the Pi model id given to `--model`; only `A-Z a-z 0-9 . _ / : -`). An entry may carry `"example": true`. The label `provider/name version` is built by the readers. No URL, no key. Any other key, a duplicate alias or a bad `pi` makes the whole table invalid, and an invalid table refuses every table lookup.

`resolve_model <alias> <role>` in `scripts/loop.sh` looks up `MODEL_<ROLE>_<ALIAS>` in the environment first (as before), then the table. A missing table file means environment aliases only. An alias in neither place stops the run at preflight (exit 1). `scripts/loop_models.py` reads and checks the table (`python3 -I`).

Add a model in both places: the table, and `loop-models.env` when `MODEL_DEV` or `MODEL_REVIEW` is involved. `defaults.dev` and `defaults.review` must give the same Pi id as `MODEL_DEV` and `MODEL_REVIEW`, or `bash tests/loop_models_test.sh` fails.
