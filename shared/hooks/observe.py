#!/usr/bin/env python3
"""Privacy-preserving, fail-open lifecycle counters. No prompts, args, results or IDs retained."""
import fcntl
import json
import os
from pathlib import Path
import sys
import subprocess
import tempfile
import time

PROVIDERS = {"claude", "codex", "gemini", "opencode", "copilot"}
EVENTS = {"session_start", "session_end", "turn_start", "turn_end", "tool_before", "tool_after", "tool_error", "child_start", "child_end", "interrupt"}
def record(provider, event):
    if provider not in PROVIDERS or event not in EVENTS:
        return
    root = Path.home() / ".local/state/workbench"
    root.mkdir(parents=True, exist_ok=True, mode=0o700)
    fd = os.open(root / "execution.lock", os.O_CREAT | os.O_RDWR, 0o600)
    with os.fdopen(fd, "w") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        path = root / "execution.json"
        try:
            state = json.loads(path.read_text()) if path.stat().st_size < 65536 else {}
        except (OSError, ValueError):
            state = {}
        if not isinstance(state, dict) or state.get("schema") != 1:
            state = {"schema": 1, "providers": {}}
        rows = state.setdefault("providers", {})
        if not isinstance(rows, dict):
            rows = state["providers"] = {}
        row = rows.setdefault(provider, {"counts": {}})
        counts = row["counts"]
        counts[event] = min(int(counts.get(event, 0)) + 1, 2**31-1)
        row["at"] = int(time.time()*1000)
        row["last"] = event
        with tempfile.NamedTemporaryFile(mode="w", dir=root, delete=False) as out:
            json.dump(state, out, separators=(",", ":"))
            tmp=out.name
        os.replace(tmp,path)

if __name__ == "__main__":
    # Do not persist input, identifiers or prompts. On a supported session-start
    # event use only cwd for the existing read-only project detector.
    output = {}
    try:
        if len(sys.argv) == 3:
            provider,event = sys.argv[1:]
            record(provider,event)
            if event == "session_start" and provider in ("codex","gemini") and not sys.stdin.isatty():
                payload = json.loads(sys.stdin.buffer.read(65536) or b"{}")
                cwd = payload.get("cwd")
                if isinstance(cwd,str) and Path(cwd).is_absolute() and Path(cwd).is_dir():
                    detector = Path(__file__).resolve().parents[1]/"scripts/detect-project.sh"
                    result = subprocess.run(["bash",str(detector),cwd],capture_output=True,text=True,timeout=2)
                    if result.returncode == 0 and result.stdout.strip():
                        output = {"hookSpecificOutput":{"hookEventName":"SessionStart","additionalContext":result.stdout[:8000]}}
    except (OSError, ValueError, TypeError, KeyError, AttributeError, subprocess.TimeoutExpired):
        pass
    print(json.dumps(output))
