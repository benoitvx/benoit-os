#!/usr/bin/env python3
"""List the issues that depend on a ticket, from the checklist of issue #1.

Reads the body of #1 on stdin. A checklist line looks like
`- [ ] #14 [API-03] Title (depends on API-02, CI-01)`. Prints the issue
number of every line whose "(depends on ...)" list names the given ticket ID
exactly (API-02 does not match API-02b), one per line, in checklist order.

Run: python3 -I scripts/dependents.py <ID> < body-of-#1
"""
import re
import sys

ticket = sys.argv[1] if len(sys.argv) > 1 else ""
for line in sys.stdin.read().splitlines():
    m = re.match(r"\s*- \[[ xX]\] #(\d+)\b.*?\bdepends on ([^)]*)\)", line)
    if not m:
        continue
    names = [n.strip() for n in m.group(2).split(",")]
    if ticket and ticket in names:
        print(m.group(1))
