#!/usr/bin/env python3
"""Print the token usage of one Pi `--mode json` run: "INPUT OUTPUT".

Pi reports usage per turn, on each assistant `message_end` event; a role often
runs 5 to 10 turns. The run's usage is the SUM of those turns (keeping only
the last one under-counts by 4 to 5 times). Every input kind is billed:
INPUT = input + cacheRead + cacheWrite. Non-JSON input prints "0 0". Numbers
only, never a token of prompt or answer text.

Run: python3 -I scripts/extract_pi_usage.py < ndjson
Check: python3 -I scripts/extract_pi_usage.py --self-test
"""
import json
import sys


def usage(lines):
    inp = out = 0
    for line in lines:
        try:
            ev = json.loads(line)
        except ValueError:
            continue
        if not isinstance(ev, dict):
            continue
        m = ev.get("message")
        if ev.get("type") != "message_end" or not isinstance(m, dict) or m.get("role") != "assistant":
            continue
        u = m.get("usage") or {}
        inp += sum(u.get(k) or 0 for k in ("input", "cacheRead", "cacheWrite"))
        out += u.get("output") or 0
    return inp, out


if sys.argv[1:] == ["--self-test"]:
    end = lambda i, o, r, w: json.dumps({"type": "message_end", "message": {"role": "assistant",
        "usage": {"input": i, "output": o, "cacheRead": r, "cacheWrite": w}}})
    turn = json.dumps({"type": "turn_end", "message": {"role": "assistant", "usage": {"input": 99, "output": 99}}})
    assert usage([end(10, 1, 5, 2), turn, end(20, 3, 0, 0), "not json"]) == (37, 4)
    assert usage(["plain text", "[1, 2]", "3"]) == (0, 0)
    print("ok")
else:
    print(*usage(sys.stdin.read().splitlines()))
