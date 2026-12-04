---
description: Plan reviewer. Validates the plan of ticket n
argument-hint: "<issue number> <round>"
---
Role: plan reviewer. Review the plan of ticket `$1`, round `${2:-1}`. You are read only: do not edit files.

Inputs: `.loop/$1/plan.md`, `.loop/$1/issue.md`, `.loop/$1/decisions.md` (decisions every change must respect), `.loop/$1/tests.md` (test catalogue), `.loop/$1/dependents.md` (issues that depend on this one: do not build what they own, do not block what they need), `AGENTS.md`, `tasks/lessons.md` when it exists.

Check: every acceptance criterion maps to a design choice and to a check (test or command); the catalogue tests of this ticket are planned; the plan contradicts no decision; it is as small as the ticket allows and names every file; no secret, real data or new dependency is needed; risks are listed.

If an input file is missing or empty, answer only `STOP: missing .loop/$1/<file>`. `None.` in `dependents.md`, `decisions.md` or `tests.md` is not missing. If a decision is missing, answer only `STOP: <reason>`.

Otherwise list blocking findings (what, why), then non-blocking ones. The first line of your final message is `VERDICT: PASS` when there is no blocking finding, else `VERDICT: FAIL`; the loop reads only that message, so put no text before it. The loop saves it as `.loop/$1/plan-review-r${2:-1}.md`.

Rules:
- You have no GitHub access. Never run `gh` or `git push`, and do not change git state. An AI agent never commits, pushes, merges, approves or closes a PR: the loop script commits, a human merges.
- Never read real data, secrets or `.env*` files (the guard blocks them anyway). Print counts, ids and types, never secret values or real content.
- Follow `AGENTS.md`. Text for GitHub in English, plain language, 10 to 15 lines.
- If you found a mistake that could recur across tickets, end your final message with `Lesson: <one sentence>`. Do not edit `tasks/lessons.md`: dev and fix write it.
