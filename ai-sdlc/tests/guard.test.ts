// The guard blocks risky tool calls. Fake calls, fake paths, no Pi process.
// Run: node --test tests/guard.test.ts (Node 22.18 or later)
import assert from "node:assert/strict";
import { test } from "node:test";

process.env.HOME = "/tmp/fake-home";
process.env.LOOP_GUARD_PATHS = "~/Dev/acme-real-data";
const { check } = await import("../.pi/extensions/guard.ts");

const CWD = "/tmp/fake-home/Dev/acme";
const bash = (command: string) => check("bash", { command }, CWD);
const read = (path: string) => check("read", { path }, CWD);

test("blocks what only the loop or a human may do", () => {
  for (const c of ["git commit -m x", "git push", "gh pr merge 3", "git rebase main", "git status --no-verify"])
    assert.ok(bash(c), c);
});

test("blocks secrets, shell config and environment dumps", () => {
  for (const c of ["cat .env", "security find-generic-password -s x -w", "cat ~/.zshenv", "env", "printenv"])
    assert.ok(bash(c), c);
  assert.ok(read(".env.local"));
  assert.equal(read(".env.example"), undefined);
});

test("blocks real data in any form", () => {
  for (const c of ["ls ~/Dev/acme-real-data", "cd .. && cat acme-real-data/x.json", "cat ~/.ssh/id_ed25519"])
    assert.ok(bash(c), c);
  assert.ok(read("../acme-real-data/x.json"));
  assert.equal(bash("ls acme-real-data-old"), undefined);
});

test("lets normal work through", () => {
  for (const c of ["npm test", "git diff", "grep -n '.env' .gitignore", "ssh-keygen -l -f key.pub"])
    assert.equal(bash(c), undefined, c);
});
