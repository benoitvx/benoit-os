"""Reader and checker of scripts/loop-models.json (stdlib only, run with python3 -I).

  loop_models.py check <file>
  loop_models.py pi <file> <alias>
  loop_models.py default-pi <file> <dev|review>

Errors name the reason, the entry index and the alias, never a file fragment
or a JSON error text. Exit 1 on any problem (fail closed).
"""
import json
import re
import sys

ALIAS = re.compile(r"[a-z][a-z0-9-]*\Z", re.ASCII)
PI = re.compile(r"[A-Za-z0-9._/:-]+\Z", re.ASCII)
FIELDS = ("alias", "provider", "name", "version", "pi")
KEYS = set(FIELDS) | {"example"}
ROLES = ("dev", "review")


class Bad(Exception):
    pass


def load(path):
    try:
        with open(path, encoding="utf-8") as f:
            data = json.load(f)
    except (OSError, ValueError):
        raise Bad("the table cannot be read or is not valid JSON")
    if not isinstance(data, dict):
        raise Bad("the table must be a JSON object")
    models = data.get("models")
    if not isinstance(models, list) or not models:
        raise Bad("models must be a non-empty list")
    seen = {}
    for i, e in enumerate(models):
        if not isinstance(e, dict):
            raise Bad("entry %d is not an object" % i)
        for k in e:
            if k not in KEYS:
                raise Bad("entry %d has an unknown key" % i)
        for k in FIELDS:
            v = e.get(k)
            if not isinstance(v, str) or not v.strip():
                raise Bad("entry %d: field %s is missing or empty" % (i, k))
        if "example" in e and not isinstance(e["example"], bool):
            raise Bad("entry %d: example must be true or false" % i)
        a = e["alias"]
        if not ALIAS.match(a):
            raise Bad("entry %d: alias has forbidden characters" % i)
        if a == "default":
            raise Bad("entry %d: the alias default is reserved" % i)
        if a in seen:
            raise Bad("entry %d: alias %s is a duplicate" % (i, a))
        if not PI.match(e["pi"]):
            raise Bad("entry %d (%s): pi has forbidden characters" % (i, a))
        seen[a] = e["pi"]
    d = data.get("defaults")
    if not isinstance(d, dict):
        raise Bad("defaults must be an object")
    for r in ROLES:
        v = d.get(r)
        if not isinstance(v, str) or v not in seen:
            raise Bad("defaults.%s is missing or not an alias of the table" % r)
    return d, seen


def main(argv):
    try:
        if len(argv) == 2 and argv[0] == "check":
            load(argv[1])
        elif len(argv) == 3 and argv[0] == "pi":
            _, seen = load(argv[1])
            if argv[2] not in seen:
                raise Bad("unknown alias")
            print(seen[argv[2]])
        elif len(argv) == 3 and argv[0] == "default-pi":
            d, seen = load(argv[1])
            if argv[2] not in ROLES:
                raise Bad("unknown role")
            print(seen[d[argv[2]]])
        else:
            raise Bad("usage: check <file> | pi <file> <alias> | default-pi <file> <role>")
    except Bad as e:
        print("loop-models: %s" % e, file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
