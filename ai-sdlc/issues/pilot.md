<!-- Body of issue #1 (pilot). Agents read it to find which tickets depend on
     the current one. Keep one checklist line per ticket, in this exact form. -->

## Goal

<!-- 3 lines: what ships, for whom, by when. -->

## Principles

- One ticket = one issue = one branch `<type>/<n>-<slug>` = one PR with `Closes #n`.
- Agents never merge, approve or close a PR, and never push to `main`. A human reviews the diff and merges.
- Decisions live in #2, the test catalogue in #3. A plan that contradicts #2 stops.

## Milestones

- **M1**: <!-- smallest thing that works end to end -->
- **M2**: 

## Tickets

<!-- Order = work order. `depends on` lists ticket IDs (the [ID] in the title). -->

- [ ] #4 [SETUP-01] Repo, CI, hooks and loop kit
- [ ] #5 [API-01] First endpoint (depends on SETUP-01)
