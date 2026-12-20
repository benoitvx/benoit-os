---
name: Ticket
about: One unit of work for the AI SDLC loop (scripts/loop.sh <n>)
title: "feat: "
---

<!-- Title: Conventional Commits (`feat: ...`, `fix(scope): ...`) or `[ID] ...`
     when the pilot issue tracks dependencies by ID. The loop derives the
     branch from it. -->

## Context

<!-- 2 to 5 sentences: why, for whom. The loop puts them at the top of the PR. -->

## Scope

- 

## Out of scope

- 

## Acceptance criteria

- [ ] <!-- observable, testable: one line each -->

## QA (recette)

<!-- Numbered steps QA runs locally. Mark the ones that need a human
     (secret, login, server, real data): QA lists them, they are done before merge. -->

1. 

## Dependencies

<!-- Issues that must be merged first, and decisions of the decisions issue this relies on. -->

**Loop:** dev `default`, security review: yes
<!-- Canonical form (after the bold label): dev `<alias>`, review `<alias>`, review rounds <n>, security review: yes
     Every key is optional. security review: no only for changes with no security surface
     (docs, copy). Details: docs/loop.md. -->
