#!/usr/bin/env python3
"""
Claude Code PermissionRequest hook script.
Reads hook JSON from stdin, forwards to local approval_server.py,
and returns allow/deny decision to Claude Code.

If approval_server.py is not running, exits silently (code 0) so
Claude Code shows its normal terminal prompt on your PC.
"""

import json
import os
import sys
import urllib.error
import urllib.request

PORT = int(os.environ.get("CLAUDE_BRIDGE_PORT", "8765"))
BRIDGE_URL = f"http://127.0.0.1:{PORT}/api/request"


def main() -> None:
    try:
        raw = sys.stdin.read()
        if not raw.strip():
            return
        payload = json.loads(raw)
    except Exception:
        return

    req_body = json.dumps(
        {
            "tool_name": payload.get("tool_name", "Tool"),
            "tool_input": payload.get("tool_input", {}),
            "cwd": payload.get("cwd", ""),
        }
    ).encode("utf-8")

    req = urllib.request.Request(
        BRIDGE_URL,
        data=req_body,
        headers={"Content-Type": "application/json"},
        method="POST",
    )

    try:
        with urllib.request.urlopen(req, timeout=310) as resp:
            result = json.loads(resp.read().decode("utf-8"))
    except (urllib.error.URLError, TimeoutError, OSError):
        # Bridge is not running; let Claude Code prompt normally in terminal.
        return

    decision = result.get("decision")
    if decision == "allow":
        output = {
            "hookSpecificOutput": {
                "hookEventName": "PermissionRequest",
                "decision": {"behavior": "allow"},
            }
        }
        print(json.dumps(output))
    elif decision == "deny":
        output = {
            "hookSpecificOutput": {
                "hookEventName": "PermissionRequest",
                "decision": {
                    "behavior": "deny",
                    "message": "Telefondan rad etildi (Denied from phone).",
                },
            }
        }
        print(json.dumps(output))


if __name__ == "__main__":
    main()
