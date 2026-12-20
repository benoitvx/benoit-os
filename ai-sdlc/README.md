# AI SDLC

A method and a kit to take one GitHub issue to a reviewed, tested PR with specialised agents in [Pi](https://pi.dev). Agents write the code; a human settles the decisions, reads the diff and merges.

```
issue #n ──> scripts/loop.sh n
   plan ⇄ plan-review (3 rounds)
   dev ──> commit (by the script)
   review [+ security review] ⇄ fix (4 passes)
   QA ⇄ fix (3 rounds)
   push, PR "Closes #n" ──> CI ⇄ fix (3 rounds)
   └─> a human reads the diff and merges
```

## Rules

- **One ticket = one issue = one branch `<type>/<n>-<slug>` = one PR** with `Closes #n`.
- **Three standing issues:** #1 pilot (order and dependencies), #2 decisions, #3 test catalogue. Every role reads them. A plan that contradicts #2 stops.
- **Roles, not one agent:** tech lead, plan reviewer, developer, reviewer, security reviewer, QA. Reviewers are independent and look for what is wrong. Every gate has a bounded number of rounds; past it, the run stops and reports.
- **Agents stop instead of guessing:** a missing decision, a secret, real data, a GitHub setting or a new dependency means `STOP: <reason>`, and a human answers.
- **Only the script talks to GitHub and commits.** Agents run without GitHub credentials, MCP servers or personal skills, behind a tool guard.
- **Only a human merges,** after reading the real diff. No agent approves, merges or closes a PR. A green summary is not a proof.
- **Real data never reaches a model that is not cleared for it.** Agents work on synthetic fixtures; real data stays outside the repo and outside the agent's machine when possible.
- **Test fakes are typed against the real dependency.** A fake that accepts what the real one refuses makes every test lie.
- **Fake secrets look fake.** Random-looking values in tests trip every scanner.
- **A safety check that cannot run blocks.** It never skips silently.
- **Security reviews attack.** For a filter, sanitiser or auth change, run crafted inputs; for deploy changes, ask what runs after the next restart.
- **A reviewer keeps its finish line.** From round 2, it reads its previous round and does not block on what it accepted or asked for.
- **Lessons that apply across tickets go to `tasks/lessons.md`,** inside the PR.

## Two ways to run it

- **Inside one Claude Code session:** paste [`AGENTS.snippet.md`](AGENTS.snippet.md) into `CLAUDE.md` and let the session dispatch the roles as subagents. No script. Fits small repos.
- **With the loop script** (the kit below): each role is a separate `pi -p` call with its own prompt and model. Fits repos with several contributors, a model per role, or real data next to the code.

## The kit

| Path | Role |
|---|---|
| `scripts/loop.sh` | The loop. Only it talks to GitHub and commits. `ADAPT` block at the top. |
| `scripts/loop-models.env` | Model per role, optional fallback per role. To fill. |
| `scripts/loop-models.json`, `scripts/loop_models.py` | Model table (aliases with provider, name, version, Pi id) and its checker. Example entries: to replace. |
| `scripts/extract_pi_{text,error,usage}.py` | Read Pi's JSON stream: final message, failure cause, tokens summed over every turn. |
| `scripts/render_prompt.py`, `scripts/extract_claude.py` | Claude runner: expand a `.pi/prompts/<role>.md` template (`$1`, `${2:-1}`), and read the JSON result of `claude -p` (final message, failure cause, tokens). |
| `scripts/dependents.py` | Tickets that depend on the current one, from the pilot checklist. |
| `docs/loop.md` | Contracts of a run: `.loop/<n>/state.json`, `loop.log`, `synthese.md`, the `**Loop:**` line, the model table. |
| `skills/planifier`, `skills/debrief` | Claude Code skills for the session that pilots the loop: `/planifier <n>` writes the plan and the Loop line into the issue and adds the label `prêt`; `/debrief <n>` reads a finished run (read only). Link them into `.claude/skills/`. |
| `.pi/prompts/*.md` | One prompt per role: plan, plan-review, dev (also fixes), review, review-security, QA, and the end-of-run synthesis. |
| `.pi/extensions/guard.ts` | Refuses risky tool calls inside Pi. A safety net, not a boundary. |
| `.pi/settings.json` | Retries at agent level only. |
| `.githooks/pre-push` | No push to `main`, no workflow change by accident, gitleaks fail-closed. |
| `tests/guard.test.ts`, `tests/loop_test.sh`, `tests/loop_models_test.sh` | `node --test tests/guard.test.ts`, `bash tests/loop_test.sh` (verdict, resume, state, journal, synthesis, Loop line cases in `tests/loop_line_cases.tsv`), `bash tests/loop_models_test.sh` (model table). |
| `.github/ISSUE_TEMPLATE/ticket.md` | Ticket shape the loop expects: criteria, QA steps, `**Loop:**` line. |
| `issues/{pilot,decisions,tests}.md` | Bodies of issues #1, #2 and #3. |
| `AGENTS.snippet.md` | Rules to paste into the project's `AGENTS.md`. |

### Run roles on a Claude subscription

A role runs on the Claude Code CLI (`claude -p`) when its model is written `claude/<alias>`, for example `MODEL_PLAN=claude/opus`, `MODEL_DEV=claude/sonnet`, `MODEL_QA=claude/haiku` (an alias or a full model name `claude --model` accepts). Any other value stays on Pi. Both can be mixed in one run.

- Needs `claude` on `PATH`, signed in with the subscription (`claude` once, then accept the workspace trust prompt). Pi is only needed if some role still uses it.
- Isolation, like the Pi guard: project settings only (no user hooks, MCP servers or skills), no GitHub token, `git commit/push/merge/rebase/switch/checkout/branch`, `gh`, `ssh`, `scp`, `rsync` and secret files denied, `LOOP_GUARD_PATHS` denied for file tools. A safety net, not a boundary.
- The subscription limits are shared with interactive use. Roles on `claude/` models never run in parallel. On a usage limit the loop waits for the reset time given in the message (plus a minute) and retries the same call; it says so in its output. A reset further than `LOOP_LIMIT_MAX_WAIT` seconds away (default 21600, 6 h; a weekly limit, say), a 4th limit in one call, or a message without a reset time waited `LOOP_LIMIT_DEFAULT_WAIT` seconds (default 1800) first. Past those, the run ends with exit 4 and the reset time in the cause line: rerun the same command after the reset.
- Keep Opus for the roles where a mistake is expensive (plan, security review) and use Sonnet or Haiku elsewhere, to spare the 5 hour window.

### Adopt it

1. Copy at the repo root: `cp -R ai-sdlc/{scripts,.pi,.githooks,.github,tests} <repo>/`.
2. Add `.loop/` to `.gitignore` (the loop refuses to run otherwise). Paste `AGENTS.snippet.md` into `AGENTS.md` and fill its `ADAPT` lines.
3. Create issues #1 to #3 from `issues/`, then one issue per ticket from the template.
4. Fill `scripts/loop-models.env`, the `ADAPT` block of `scripts/loop.sh`, and the real-data paths of `guard.ts` (or pass them in `LOOP_GUARD_PATHS`).
5. Once per clone: `git config core.hooksPath .githooks`, install `gitleaks`, run `pi` once and accept the project trust (without it Pi ignores `.pi/`). Keep provider keys in the OS keychain, never in the repo.
6. Record the benoit-os commit you copied (in `VENDORED.md` or in the PR that adds the kit).

### Run a ticket

```bash
git worktree add ../<repo>-track1 --detach origin/main   # once per parallel track
cd ../<repo>-track1
scripts/loop.sh 12                 # full run
scripts/loop.sh 12 --dry-run       # local rehearsal, needs .loop/12/issue.md
```

To resume after a stop or a hand fix (committed on the ticket branch), rerun the same command: a validated plan is kept, a branch with commits skips dev, an open PR is reused and its body refreshed; review, QA and CI start again from round 1. An issue changed since the last run redoes the plan. When the base brings a newer `scripts/loop.sh`, the run restarts on it. To start over, delete `.loop/<n>/` and the local branch.

Exit codes: `0` PR green, `1` preflight, `2` an agent answered `STOP:`, `3` a gate ran out of rounds (read `.loop/<n>/`), `4` infrastructure error (trace in `.loop/<n>/.err-*`), `64` usage.

Each role also runs alone in Pi, same rules: `pi --no-mcp --no-skills --no-extensions -e .pi/extensions/guard.ts`, then `/plan 12`, `/review 12 2`, `/qa 12`.

### Keep projects in sync

This folder is upstream. A fix found in a project comes back here first, then goes to the other projects by copy. Only `ADAPT` lines differ.

### Known limits

- The guard filters tool calls; a disguised command can get past it.
- On GitHub Free private repos, "only a human merges" is a convention: there is no branch protection.
- Fixes made after QA or CI are not reviewed again: the review verdicts in the PR describe the code before them.
- Token counts are not money: your provider's bill is the reference.
