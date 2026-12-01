#!/usr/bin/env python3
"""Minimal defaults mock for testing bootstrap without writing real preferences."""
import json
import os
from pathlib import Path
import plistlib
import sys

store = Path(os.environ["MOCK_DEFAULTS_DIR"])
action, domain, *args = sys.argv[1:]
path = Path(domain + ".plist") if domain.startswith("/") else store / (domain + ".plist")
data = plistlib.loads(path.read_bytes()) if path.exists() else {}

if action == "read":
    if not args or args[0] not in data:
        sys.exit(1)
    value = data[args[0]]
    print(int(value) if isinstance(value, bool) else json.dumps(value, sort_keys=True)
          if isinstance(value, (list, dict)) else value)
elif action == "write":
    key, *value = args
    if len(value) == 1:
        parsed = plistlib.loads(value[0].encode())
    else:
        kind, raw = value
        parsed = {"-bool": lambda: raw == "true", "-int": lambda: int(raw),
                  "-float": lambda: float(raw), "-string": lambda: raw}[kind]()
    data[key] = parsed
    path.write_bytes(plistlib.dumps(data))
    with (store / "writes.log").open("a") as log:
        log.write(f"{domain} {key}\n")
elif action == "export":
    if not path.exists():
        sys.exit(1)
    Path(args[0]).write_bytes(plistlib.dumps(data))
else:
    sys.exit(2)
