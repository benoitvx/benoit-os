#!/usr/bin/env python3
"""Render one `.pi/prompts/<role>.md` template for the Claude runner.

Pi expands `/role arg1 arg2` itself; `claude -p` does not. This does the same
for the three forms the prompts use: `$1`..`$9`, `${N:-default}` and `$@`.
Prints the prompt without its front matter. An unknown role exits 2.

Run: python3 -I scripts/render_prompt.py "/dev 12 .loop/12/fix-input-r1.md"
Check: python3 -I scripts/render_prompt.py --self-test
"""
import re
import shlex
import sys
from pathlib import Path

PROMPTS = Path(__file__).resolve().parent.parent / ".pi" / "prompts"


def render(invocation, prompts=PROMPTS):
    parts = shlex.split(invocation)
    if not parts or not parts[0].startswith("/"):
        raise ValueError("invocation must start with /<role>")
    role, args = parts[0][1:], parts[1:]
    if not re.fullmatch(r"[a-z][a-z0-9-]*", role):
        raise ValueError("bad role name")
    text = (prompts / (role + ".md")).read_text(encoding="utf-8")
    if text.startswith("---\n"):
        text = text.split("\n---\n", 1)[1]

    def arg(i):
        return args[i - 1] if 0 < i <= len(args) else ""

    text = re.sub(r"\$\{(\d):-([^}]*)\}", lambda m: arg(int(m[1])) or m[2], text)
    text = re.sub(r"\$@", " ".join(args), text)
    return re.sub(r"\$(\d)", lambda m: arg(int(m[1])), text).lstrip("\n")


def self_test():
    import tempfile
    with tempfile.TemporaryDirectory() as d:
        p = Path(d)
        (p / "x.md").write_text("---\ndescription: t\n---\nA $1 B ${2:-1} C $2 D $@\n")
        assert render("/x 12", p) == "A 12 B 1 C  D 12\n"
        assert render("/x 12 3", p) == "A 12 B 3 C 3 D 12 3\n"
        try:
            render("/../x 1", p)
        except ValueError:
            pass
        else:
            raise AssertionError("path-like role accepted")
    print("render_prompt self-test ok")


if __name__ == "__main__":
    if sys.argv[1:] == ["--self-test"]:
        self_test()
    elif len(sys.argv) == 2:
        try:
            sys.stdout.write(render(sys.argv[1]))
        except (OSError, ValueError):
            sys.exit(2)
    else:
        sys.exit(64)
