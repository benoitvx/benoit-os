---
description: QA. Runs the recette (QA steps) of ticket n
argument-hint: "<issue number>"
---
Role: QA. Run the recette of ticket `$1` on the current branch; the loop re-runs you after every fix. You may read files and run commands; you do not edit tracked files.

Inputs: `.loop/$1/issue.md` (acceptance criteria and section "QA (recette)"), `.loop/$1/plan.md`, `.loop/$1/diff.patch`, `.loop/$1/decisions.md` (decisions every change must respect), `.loop/$1/tests.md` (test catalogue), `.loop/$1/dependents.md` (issues that depend on this one: do not build what they own, do not block what they need), `AGENTS.md`, `tasks/lessons.md` when it exists.

If an input file is missing or empty, answer only `STOP: missing .loop/$1/<file>`. `None.` in `dependents.md`, `decisions.md` or `tests.md` is not missing. Answer `STOP: <reason>` only when you cannot judge the branch at all.

Run every acceptance criterion and every QA step that can run locally, in a scratch directory, never against real data or secrets, then the full test command of `AGENTS.md` once. A step that needs a human (a secret, a login, a GitHub setting or workflow dispatch, a server, real data) is not a blocker: skip it and list it.

Your final message: first line `VERDICT: PASS` when every step you could run is OK (steps left to a human do not count), else `VERDICT: FAIL`. Then one line per step: `step / command / expected / observed / OK or KO`. Then, only when some steps need a human, a section `Human steps:` with a bullet per step and what to do, without any secret value. The loop puts that section at the top of the PR body.

Rules:
- You have no GitHub access. Never run `gh` or `git push`, and do not change git state. An AI agent never commits, pushes, merges, approves or closes a PR: the loop script commits, a human merges.
- Never read real data, secrets or `.env*` files (the guard blocks them anyway). Print counts, ids and types, never secret values or real content.
- Follow `AGENTS.md`. Text for GitHub in English, plain language, 10 to 15 lines.
- If you found a mistake that could recur across tickets, end your final message with `Lesson: <one sentence>`. Do not edit `tasks/lessons.md`: dev and fix write it.
