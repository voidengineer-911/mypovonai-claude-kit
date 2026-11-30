#!/usr/bin/env python3
"""comply.py - reads a skill-comply rules file. Values go through argv and stdout only, never into code.

  comply.py ids <rules.json>                 one rule id per line
  comply.py get <rules.json> <id> <field>    one field of one rule (empty when missing)
"""
import json
import sys

try:
    with open(sys.argv[2], encoding="utf-8") as fh:
        rules = json.load(fh)["rules"]
    assert isinstance(rules, list)
except Exception as e:
    sys.stderr.write("comply: cannot read rules file (%s)\n" % e)
    sys.exit(2)
if sys.argv[1] == "ids":
    for r in rules:
        if isinstance(r, dict) and isinstance(r.get("id"), str):
            print(r["id"])
elif sys.argv[1] == "get":
    for r in rules:
        if isinstance(r, dict) and r.get("id") == sys.argv[3]:
            v = r.get(sys.argv[4], "")
            print(v if isinstance(v, str) else "")
            break
else:
    sys.exit(2)
