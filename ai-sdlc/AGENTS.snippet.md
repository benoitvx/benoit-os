<!-- Paste into the project's AGENTS.md (or CLAUDE.md), then fill the ADAPT lines.
     Rules live here once; docs and prompts point to this file. -->

## How work is done (AI SDLC)

- One ticket = one GitHub issue = one branch `<type>/<n>-<slug>` = one PR with `Closes #n`.
- Pilot: issue #1 (order and dependencies). Decisions: issue #2. Test catalogue: issue #3.
- Roles: tech lead (plan), plan reviewer, developer, reviewer, security reviewer, QA. Each gate has a bounded number of rounds; past it, the loop stops and reports.
- Run a ticket: `scripts/loop.sh <n>` from a clean worktree (see the kit README). Each role also runs alone in Pi: `/plan <n>`, `/review <n> <round>`, `/qa <n>`.
- Tests: ADAPT `<the one command that runs every test>`.

## Stop and ask a human

Answer `STOP: <reason>` (agents) or ask (humans) before:

- a decision that is missing from #2, or a plan that contradicts it;
- anything that needs a secret, a login, real data or a GitHub setting;
- a new dependency;
- a change to `.github/`, `.pi/`, `.githooks/` or `scripts/` that the ticket does not ask for.

## Never

- For agents: commit, push, merge, approve, close or request merge of a PR; run `gh`. Only `scripts/loop.sh` commits; only the script and the planning skill `/planifier` talk to GitHub; agents never do; only a human merges, after reading the diff.
- For everyone: push to `main`, `--force`, `--no-verify`, rewrite history, use `pull_request_target`.
- Read or print secrets (`.env*`, keychain, Pi auth files, shell config). Put a proxy URL or a key in code, docs, issues or logs.
- Read real data or point a test at it. ADAPT: where the synthetic fixtures live, and where real data stays (outside the repo, in `LOOP_GUARD_PATHS`).

## Code rules that agents tend to break

- A test fake of an external dependency is typed against the real one (or checked against its source at the pinned version).
- Fake secrets in tests look fake (`fake-token-for-tests`), never random-looking.
- Logs and test output show counts, ids and types, never content or secret values.
- A safety check that cannot run fails closed: it blocks, it never skips silently.
- Lessons that apply across tickets go to `tasks/lessons.md`, inside the PR.
