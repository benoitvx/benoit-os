#!/usr/bin/env python3
"""Read the JSON result of one `claude -p --output-format json` run.

  text   the final message (what the role answered)
  error  one line naming why the run failed ("" when it did not)
  usage  "INPUT OUTPUT" tokens (cache reads and writes count as input)

Numbers and error causes only: never a token of prompt text. Unreadable input
gives no text, the cause "unreadable output" and usage "0 0" (fails closed).

Run: python3 -I scripts/extract_claude.py text|error|usage < result.json
Check: python3 -I scripts/extract_claude.py --self-test
"""
import json
import re
import sys

LIMIT = re.compile(r"limit|resets|quota|usage cap", re.I)


def load(raw):
    try:
        d = json.loads(raw)
    except ValueError:
        return None
    if isinstance(d, list):  # stream-json or array form: the result is the last item
        d = d[-1] if d else None
    return d if isinstance(d, dict) else None


def text(d):
    return d.get("result", "") if d and not d.get("is_error") and isinstance(d.get("result"), str) else ""


def error(d):
    if d is None:
        return "unreadable output"
    if d.get("is_error") or d.get("subtype") not in (None, "success"):
        msg = str(d.get("result") or d.get("subtype") or "error").splitlines()[0][:200]
        return ("rate limit: " if LIMIT.search(msg) else "") + msg
    return ""


def usage(d):
    u = (d or {}).get("usage") or {}
    inp = sum(u.get(k) or 0 for k in ("input_tokens", "cache_read_input_tokens", "cache_creation_input_tokens"))
    return f"{inp} {u.get('output_tokens') or 0}"


def self_test():
    ok = load('{"type":"result","subtype":"success","is_error":false,"result":"VERDICT: PASS\\nx","usage":{"input_tokens":2,"cache_read_input_tokens":10,"cache_creation_input_tokens":3,"output_tokens":5}}')
    assert text(ok) == "VERDICT: PASS\nx" and error(ok) == "" and usage(ok) == "15 5"
    lim = load('{"type":"result","subtype":"success","is_error":true,"result":"5-hour limit reached, resets 9pm"}')
    assert text(lim) == "" and error(lim).startswith("rate limit: ")
    assert error(load("not json")) == "unreadable output" and usage(None) == "0 0"
    print("extract_claude self-test ok")


if __name__ == "__main__":
    if sys.argv[1:] == ["--self-test"]:
        self_test()
    elif len(sys.argv) == 2 and sys.argv[1] in ("text", "error", "usage"):
        d = load(sys.stdin.read())
        sys.stdout.write({"text": text, "error": error, "usage": usage}[sys.argv[1]](d))
    else:
        sys.exit(64)
