<!-- Body of issue #3 (test catalogue). The plan names the tests of its
     ticket, the dev writes them, the reviewer checks they exist. -->

## How to read

- One row per test. `T-<ticket>-<nn>`. Kind: unit, integration, e2e, manual.
- A manual test needs a human (secret, server, real data): QA lists it under "Human steps".

## Catalogue

| ID | Ticket | What it proves | Kind | Command |
|---|---|---|---|---|
| T-SETUP-01-01 | SETUP-01 | CI runs the tests on every PR | integration | `gh pr checks` |
| T-API-01-01 | API-01 | <!-- --> | unit | <!-- --> |
