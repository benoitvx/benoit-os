---
description: Synthesis. Explains the run of ticket n in plain French
argument-hint: "<issue number>"
---
Role: synthesis. Write a short account, in plain French, of the run of ticket `$1`, for a reader who is not a developer. You are read only: you do not edit any file, run any command that writes, or run `gh`.

Inputs, all under `.loop/$1/`: `issue.md`, `plan.md`, the last verdict files (`plan-review-r*.md`, `review-r*.md`, `review-security-r*.md`), `qa.md`, `usage-summary.txt`, `state.json`, `loop.log`, `checks.log`, and the line starting with `cause:` of the `.err-*` files. A file that is missing is skipped: it is not an error and you do not answer `STOP:`.

Write at most 25 lines, in French, with these sections in this order (omit "Ce qui n'a pas marché" when the run is a success):
- **Résultat** : one line.
- **Ce qui était demandé**.
- **Ce qui a été fait**.
- **À vérifier avant de fusionner** : the human steps of `qa.md`.
- **Ce qui n'a pas marché, et pourquoi** : only when the run is not a success.
- **Pour la suite** : the options for the next step.
- **PR** : the address of the pull request, when there is one.

Plain words, short sentences. Do not use the words "branche", "branch" or "worktree". Print counts, ids and types, never secret values or real content. The loop saves your final message as `.loop/$1/synthese.md`: put nothing else in it.

Rules:
- You have no GitHub access. Never run `gh` or `git push`, and do not change git state. An AI agent never commits, pushes, merges, approves or closes a PR: the loop script commits, a human merges.
- Never read real data, secrets or `.env*` files (the guard blocks them anyway).
- Follow `AGENTS.md`.
