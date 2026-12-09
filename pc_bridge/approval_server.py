#!/usr/bin/env python3
"""
Claude Limit Tracker - PC Approval Bridge Server
Listens for Claude Code PermissionRequest hooks and lets your phone app
approve (Allow) or reject (Deny) them remotely over Wi-Fi or Tailscale.

Zero external dependencies (Python 3 standard library only).
"""

import json
import os
import secrets
import socket
import threading
import time
import uuid
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

HOST = "0.0.0.0"
PORT = int(os.environ.get("CLAUDE_BRIDGE_PORT", "8765"))
TOKEN_FILE = os.path.join(os.path.dirname(os.path.abspath(__file__)), ".bridge_token")


def load_or_create_token() -> str:
    env_token = os.environ.get("CLAUDE_BRIDGE_TOKEN", "").strip()
    if env_token:
        return env_token
    if os.path.exists(TOKEN_FILE):
        with open(TOKEN_FILE, "r", encoding="utf-8") as f:
            existing = f.read().strip()
            if existing:
                return existing
    token = secrets.token_hex(6)  # 12-char easy-to-type hex token
    with open(TOKEN_FILE, "w", encoding="utf-8") as f:
        f.write(token)
    return token


AUTH_TOKEN = load_or_create_token()

lock = threading.Lock()
pending_requests: dict[str, dict] = {}
history: list[dict] = []


def summarize_request(tool_name: str, tool_input: dict) -> str:
    if not isinstance(tool_input, dict):
        return str(tool_input)
    if "command" in tool_input:
        return str(tool_input["command"])
    if "file_path" in tool_input:
        return str(tool_input["file_path"])
    if "path" in tool_input:
        return str(tool_input["path"])
    return json.dumps(tool_input, ensure_ascii=False)[:300]


class ApprovalHandler(BaseHTTPRequestHandler):
    def log_message(self, format: str, *args) -> None:
        # Keep console clean; print important events manually.
        pass

    def _send_json(self, code: int, payload: dict) -> None:
        body = json.dumps(payload, ensure_ascii=False).encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Access-Control-Allow-Origin", "*")
        self.send_header("Access-Control-Allow-Headers", "Content-Type, X-Auth-Token")
        self.end_headers()
        self.wfile.write(body)

    def _read_json(self) -> dict:
        length = int(self.headers.get("Content-Length", "0"))
        if length <= 0:
            return {}
        raw = self.rfile.read(length).decode("utf-8", errors="replace")
        return json.loads(raw)

    def _check_auth(self) -> bool:
        token = (self.headers.get("X-Auth-Token") or "").strip()
        if token != AUTH_TOKEN:
            self._send_json(401, {"error": "Invalid X-Auth-Token"})
            return False
        return True

    def do_OPTIONS(self) -> None:
        self.send_response(204)
        self.send_header("Access-Control-Allow-Origin", "*")
        self.send_header("Access-Control-Allow-Methods", "GET, POST, OPTIONS")
        self.send_header("Access-Control-Allow-Headers", "Content-Type, X-Auth-Token")
        self.end_headers()

    def do_GET(self) -> None:
        if self.path == "/api/health":
            if not self._check_auth():
                return
            self._send_json(200, {"ok": True, "host": socket.gethostname()})
            return

        if self.path == "/api/pending":
            if not self._check_auth():
                return
            with lock:
                pending_list = [
                    {
                        "id": item["id"],
                        "tool_name": item["tool_name"],
                        "summary": item["summary"],
                        "cwd": item["cwd"],
                        "created_at": item["created_at"],
                    }
                    for item in pending_requests.values()
                ]
                recent = list(history[-15:])
            recent.reverse()
            self._send_json(200, {"pending": pending_list, "history": recent})
            return

        self._send_json(404, {"error": "Not found"})

    def do_POST(self) -> None:
        if self.path == "/api/request":
            # Only localhost hook script calls /api/request
            if self.client_address[0] not in ("127.0.0.1", "::1"):
                self._send_json(403, {"error": "Local hook only"})
                return
            try:
                data = self._read_json()
            except Exception as e:
                self._send_json(400, {"error": str(e)})
                return

            req_id = uuid.uuid4().hex[:10]
            tool_name = str(data.get("tool_name") or "Tool")
            tool_input = data.get("tool_input") or {}
            cwd = str(data.get("cwd") or "")
            summary = summarize_request(tool_name, tool_input)
            event = threading.Event()

            entry = {
                "id": req_id,
                "tool_name": tool_name,
                "summary": summary,
                "cwd": cwd,
                "created_at": int(time.time() * 1000),
                "event": event,
                "decision": None,
            }

            with lock:
                pending_requests[req_id] = entry

            print(f"[PENDING] ({req_id}) {tool_name}: {summary}", flush=True)

            # Wait up to 5 minutes for phone decision
            decided = event.wait(timeout=300)

            with lock:
                item = pending_requests.pop(req_id, entry)
                decision = item.get("decision")

            if not decided or decision is None:
                print(f"[TIMEOUT] ({req_id}) falling back to terminal prompt", flush=True)
                self._send_json(200, {"decision": "timeout"})
                return

            print(f"[DECIDED] ({req_id}) -> {decision}", flush=True)
            self._send_json(200, {"decision": decision})
            return

        if self.path == "/api/decide":
            if not self._check_auth():
                return
            try:
                data = self._read_json()
            except Exception as e:
                self._send_json(400, {"error": str(e)})
                return

            req_id = str(data.get("id") or "")
            decision = str(data.get("decision") or "").lower()
            if decision not in ("allow", "deny"):
                self._send_json(400, {"error": "decision must be 'allow' or 'deny'"})
                return

            with lock:
                item = pending_requests.get(req_id)
                if item is None:
                    self._send_json(404, {"error": "Request expired or already handled"})
                    return
                item["decision"] = decision
                history.append(
                    {
                        "id": item["id"],
                        "tool_name": item["tool_name"],
                        "summary": item["summary"],
                        "decision": decision,
                        "decided_at": int(time.time() * 1000),
                    }
                )
                item["event"].set()

            self._send_json(200, {"ok": True, "id": req_id, "decision": decision})
            return

        self._send_json(404, {"error": "Not found"})


def get_local_ips() -> list[str]:
    ips = []
    try:
        hostname = socket.gethostname()
        for info in socket.getaddrinfo(hostname, None, socket.AF_INET):
            ip = info[4][0]
            if not ip.startswith("127.") and ip not in ips:
                ips.append(ip)
    except Exception:
        pass
    return ips


if __name__ == "__main__":
    server = ThreadingHTTPServer((HOST, PORT), ApprovalHandler)
    print("=" * 56)
    print("  Claude Approval Bridge ishga tushdi!")
    print(f"  Port       : {PORT}")
    print(f"  Auth Token : {AUTH_TOKEN}")
    for ip in get_local_ips():
        print(f"  URL        : http://{ip}:{PORT}")
    print("  (Ko'chadan ulanish uchun Tailscale IP manzilingizni kiriting)")
    print("=" * 56, flush=True)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        print("\nBridge to'xtatildi.")
