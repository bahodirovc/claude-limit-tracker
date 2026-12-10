#!/usr/bin/env python3
"""
ClaudeBridge — Standalone Cross-Platform Desktop App (Windows .exe & macOS .app)

Features:
- Single binary: runs BOTH the GUI Bridge Server AND the Claude Code hook (`--hook`).
- Auto-installs PermissionRequest hook into `~/.claude/settings.json` (Windows & macOS).
- Zero Python required on target machines once compiled with PyInstaller.
- Instant HTTPS tunnel via `localhost.run` (built-in SSH) or permanent `ngrok` static domain.
- Built-in QR code (encodes `{"url": "...", "token": "..."}`) + 1-click Copy buttons.
"""

import json
import os
import queue
import re
import secrets
import shutil
import socket
import subprocess
import sys
import threading
import time
import urllib.error
import urllib.request
import uuid
import webbrowser
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

PORT = int(os.environ.get("CLAUDE_BRIDGE_PORT", "8765"))
CONFIG_DIR = os.path.join(os.path.expanduser("~"), ".claude_bridge")
TOKEN_FILE = os.path.join(CONFIG_DIR, "token")
NGROK_CFG_FILE = os.path.join(CONFIG_DIR, "ngrok.json")


# =============================================================================
# 1. HOOK MODE (`ClaudeBridge.exe --hook`)
# =============================================================================
def run_hook_mode() -> None:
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
        f"http://127.0.0.1:{PORT}/api/request",
        data=req_body,
        headers={"Content-Type": "application/json"},
        method="POST",
    )

    try:
        with urllib.request.urlopen(req, timeout=310) as resp:
            result = json.loads(resp.read().decode("utf-8"))
    except (urllib.error.URLError, TimeoutError, OSError):
        # Bridge not running -> fall back to normal Claude Code terminal prompt
        return

    decision = result.get("decision")
    if decision == "allow":
        print(
            json.dumps(
                {
                    "hookSpecificOutput": {
                        "hookEventName": "PermissionRequest",
                        "decision": {"behavior": "allow"},
                    }
                }
            )
        )
    elif decision == "deny":
        print(
            json.dumps(
                {
                    "hookSpecificOutput": {
                        "hookEventName": "PermissionRequest",
                        "decision": {
                            "behavior": "deny",
                            "message": "Denied remotely from phone.",
                        },
                    }
                }
            )
        )


# =============================================================================
# 2. CONFIG & CLAUDE CODE HOOK INSTALLER (Windows + macOS)
# =============================================================================
def ensure_config_dir() -> None:
    os.makedirs(CONFIG_DIR, exist_ok=True)


def load_or_create_token() -> str:
    ensure_config_dir()
    if os.path.exists(TOKEN_FILE):
        with open(TOKEN_FILE, "r", encoding="utf-8") as f:
            val = f.read().strip()
            if val:
                return val
    # Also check legacy pc_bridge/.bridge_token if running from repo
    legacy = os.path.join(os.path.dirname(os.path.abspath(__file__)), ".bridge_token")
    if os.path.exists(legacy):
        with open(legacy, "r", encoding="utf-8") as f:
            val = f.read().strip()
            if val:
                with open(TOKEN_FILE, "w", encoding="utf-8") as out:
                    out.write(val)
                return val
    token = secrets.token_hex(6)
    with open(TOKEN_FILE, "w", encoding="utf-8") as f:
        f.write(token)
    return token


def load_ngrok_domain() -> str:
    if os.path.exists(NGROK_CFG_FILE):
        try:
            with open(NGROK_CFG_FILE, "r", encoding="utf-8") as f:
                return str(json.load(f).get("domain", "")).strip()
        except Exception:
            pass
    return ""


def save_ngrok_domain(domain: str) -> None:
    ensure_config_dir()
    clean = re.sub(r"^https?://", "", domain.strip()).rstrip("/")
    with open(NGROK_CFG_FILE, "w", encoding="utf-8") as f:
        json.dump({"domain": clean}, f)


def get_hook_command() -> str:
    if getattr(sys, "frozen", False):
        # Running as compiled ClaudeBridge.exe or macOS binary
        return f'"{sys.executable}" --hook'
    return f'"{sys.executable}" "{os.path.abspath(__file__)}" --hook'


def install_claude_hook() -> str:
    claude_dir = os.path.join(os.path.expanduser("~"), ".claude")
    os.makedirs(claude_dir, exist_ok=True)
    settings_path = os.path.join(claude_dir, "settings.json")

    settings: dict = {}
    if os.path.exists(settings_path):
        try:
            with open(settings_path, "r", encoding="utf-8") as f:
                loaded = json.load(f)
                if isinstance(loaded, dict):
                    settings = loaded
        except Exception:
            settings = {}

    hooks = settings.setdefault("hooks", {})
    hooks["PermissionRequest"] = [
        {
            "matcher": "*",
            "hooks": [
                {
                    "type": "command",
                    "command": get_hook_command(),
                }
            ],
        }
    ]

    with open(settings_path, "w", encoding="utf-8") as f:
        json.dump(settings, f, indent=2)
    return settings_path


def find_ngrok_binary() -> str | None:
    if getattr(sys, "frozen", False):
        base = os.path.dirname(sys.executable)
    else:
        base = os.path.dirname(os.path.abspath(__file__))
    exe_name = "ngrok.exe" if sys.platform == "win32" else "ngrok"
    local_bin = os.path.join(base, exe_name)
    if os.path.exists(local_bin):
        return local_bin
    return shutil.which("ngrok")


# =============================================================================
# 3. APPROVAL HTTP SERVER
# =============================================================================
class BridgeState:
    def __init__(self, token: str, log_queue: queue.Queue):
        self.token = token
        self.log_queue = log_queue
        self.lock = threading.Lock()
        self.pending: dict[str, dict] = {}
        self.history: list[dict] = []

    def log(self, msg: str) -> None:
        ts = time.strftime("%H:%M:%S")
        self.log_queue.put(f"[{ts}] {msg}")


def summarize_request(tool_name: str, tool_input: dict) -> str:
    if not isinstance(tool_input, dict):
        return str(tool_input)
    for k in ("command", "file_path", "path"):
        if k in tool_input:
            return str(tool_input[k])
    return json.dumps(tool_input, ensure_ascii=False)[:300]


def make_handler(state: BridgeState):
    class Handler(BaseHTTPRequestHandler):
        def log_message(self, format: str, *args) -> None:
            pass

        def _send_json(self, code: int, payload: dict) -> None:
            body = json.dumps(payload, ensure_ascii=False).encode("utf-8")
            self.send_response(code)
            self.send_header("Content-Type", "application/json; charset=utf-8")
            self.send_header("Content-Length", str(len(body)))
            self.send_header("Access-Control-Allow-Origin", "*")
            self.send_header(
                "Access-Control-Allow-Headers",
                "Content-Type, X-Auth-Token, ngrok-skip-browser-warning",
            )
            self.end_headers()
            self.wfile.write(body)

        def _read_json(self) -> dict:
            length = int(self.headers.get("Content-Length", "0"))
            if length <= 0:
                return {}
            return json.loads(self.rfile.read(length).decode("utf-8", errors="replace"))

        def _check_auth(self) -> bool:
            tok = (self.headers.get("X-Auth-Token") or "").strip()
            if tok != state.token:
                self._send_json(401, {"error": "Invalid X-Auth-Token"})
                return False
            return True

        def do_OPTIONS(self) -> None:
            self.send_response(204)
            self.send_header("Access-Control-Allow-Origin", "*")
            self.send_header("Access-Control-Allow-Methods", "GET, POST, OPTIONS")
            self.send_header(
                "Access-Control-Allow-Headers",
                "Content-Type, X-Auth-Token, ngrok-skip-browser-warning",
            )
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
                with state.lock:
                    pending_list = [
                        {
                            "id": i["id"],
                            "tool_name": i["tool_name"],
                            "summary": i["summary"],
                            "cwd": i["cwd"],
                            "created_at": i["created_at"],
                        }
                        for i in state.pending.values()
                    ]
                    recent = list(state.history[-15:])
                recent.reverse()
                self._send_json(200, {"pending": pending_list, "history": recent})
                return

            self._send_json(404, {"error": "Not found"})

        def do_POST(self) -> None:
            if self.path == "/api/request":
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
                summary = summarize_request(tool_name, data.get("tool_input") or {})
                cwd = str(data.get("cwd") or "")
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
                with state.lock:
                    state.pending[req_id] = entry

                state.log(f"PENDING ({tool_name}): {summary[:80]}")
                decided = event.wait(timeout=300)

                with state.lock:
                    item = state.pending.pop(req_id, entry)
                    decision = item.get("decision")

                if not decided or decision is None:
                    state.log(f"TIMEOUT ({req_id}) -> terminal")
                    self._send_json(200, {"decision": "timeout"})
                    return

                state.log(f"DECIDED ({tool_name}) -> {decision.upper()}")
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
                    self._send_json(400, {"error": "Invalid decision"})
                    return

                with state.lock:
                    item = state.pending.get(req_id)
                    if item is None:
                        self._send_json(404, {"error": "Request expired"})
                        return
                    item["decision"] = decision
                    state.history.append(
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

    return Handler


# =============================================================================
# 4. DESKTOP GUI (tkinter — dark midnight navy + coral theme)
# =============================================================================
def run_gui() -> None:
    import tkinter as tk
    from tkinter import messagebox

    try:
        import qrcode
    except ImportError:
        qrcode = None

    token = load_or_create_token()
    log_q: queue.Queue = queue.Queue()
    state = BridgeState(token, log_q)

    hook_path = install_claude_hook()
    state.log(f"Claude hook ulandi: {hook_path}")

    # Start HTTP server thread
    http_server = ThreadingHTTPServer(("0.0.0.0", PORT), make_handler(state))
    threading.Thread(target=http_server.serve_forever, daemon=True).start()
    state.log(f"Local bridge ishga tushdi (port {PORT})")

    # Colors matching mobile app
    BG = "#0D1426"
    CARD = "#17223B"
    BORDER = "#243356"
    CORAL = "#F07B59"
    CREAM = "#F5E6D3"
    TEXT = "#F3EFEA"
    MUTED = "#8E9BB5"
    GREEN = "#30A46C"

    root = tk.Tk()
    root.title("Claude Bridge")
    root.geometry("500x730")
    root.configure(bg=BG)
    root.resizable(False, False)

    tunnel_proc_holder: list[subprocess.Popen | None] = [None]
    current_url = tk.StringVar(value="Tunnel ochilmoqda...")
    status_text = tk.StringVar(value="Connecting...")

    def draw_qr(canvas: tk.Canvas, data_str: str) -> None:
        canvas.delete("all")
        if qrcode is None:
            canvas.create_text(
                80, 80, text="QR unavailable", fill=MUTED, font=("Segoe UI", 9)
            )
            return
        qr = qrcode.QRCode(border=1, box_size=1)
        qr.add_data(data_str)
        qr.make(fit=True)
        matrix = qr.get_matrix()
        n = len(matrix)
        size = 152
        cell = size / n
        canvas.create_rectangle(0, 0, size + 8, size + 8, fill="#FFFFFF", outline="")
        for r, row in enumerate(matrix):
            for c, val in enumerate(row):
                if val:
                    x1 = 4 + c * cell
                    y1 = 4 + r * cell
                    canvas.create_rectangle(
                        x1, y1, x1 + cell + 0.5, y1 + cell + 0.5,
                        fill="#0D1426", outline=""
                    )

    def copy_text(val: str, label: str) -> None:
        root.clipboard_clear()
        root.clipboard_append(val)
        state.log(f"Nusxalandi: {label}")

    def stop_tunnel() -> None:
        p = tunnel_proc_holder[0]
        if p and p.poll() is None:
            try:
                p.terminate()
            except Exception:
                pass
        tunnel_proc_holder[0] = None

    def start_tunnel() -> None:
        stop_tunnel()
        domain = load_ngrok_domain()
        ngrok_bin = find_ngrok_binary()

        creation_flags = subprocess.CREATE_NO_WINDOW if sys.platform == "win32" else 0

        if domain and ngrok_bin:
            url = f"https://{domain}"
            current_url.set(url)
            status_text.set("Online (ngrok Permanent)")
            state.log(f"ngrok doimiy tunnel: {url}")
            draw_qr(qr_canvas, json.dumps({"url": url, "token": token}))
            try:
                p = subprocess.Popen(
                    [ngrok_bin, "http", f"--domain={domain}", str(PORT)],
                    stdout=subprocess.DEVNULL,
                    stderr=subprocess.DEVNULL,
                    creationflags=creation_flags,
                )
                tunnel_proc_holder[0] = p
            except Exception as e:
                state.log(f"ngrok xatosi: {e}")
            return

        # Fallback: instant zero-account SSH tunnel (localhost.run)
        current_url.set("Tunnel ochilmoqda...")
        status_text.set("Opening HTTPS tunnel...")

        def run_ssh():
            try:
                p = subprocess.Popen(
                    [
                        "ssh",
                        "-o", "StrictHostKeyChecking=no",
                        "-o", "ServerAliveInterval=30",
                        "-R", f"80:127.0.0.1:{PORT}",
                        "nokey@localhost.run",
                    ],
                    stdout=subprocess.PIPE,
                    stderr=subprocess.STDOUT,
                    text=True,
                    creationflags=creation_flags,
                )
                tunnel_proc_holder[0] = p
                assert p.stdout is not None
                for line in p.stdout:
                    m = re.search(r"(https://[a-zA-Z0-9.-]+\.lhr\.life)", line)
                    if m:
                        found_url = m.group(1)
                        root.after(0, lambda u=found_url: on_tunnel_ready(u))
            except Exception as e:
                state.log(f"SSH tunnel xatosi: {e}")

        threading.Thread(target=run_ssh, daemon=True).start()

    def on_tunnel_ready(url: str) -> None:
        current_url.set(url)
        status_text.set("Online (HTTPS Tunnel)")
        state.log(f"Tunnel tayyor: {url}")
        draw_qr(qr_canvas, json.dumps({"url": url, "token": token}))

    # --- Header ---
    header = tk.Frame(root, bg=BG)
    header.pack(fill="x", padx=20, pady=(18, 10))

    tk.Label(
        header, text="✳ Claude Bridge", fg=CORAL, bg=BG,
        font=("Segoe UI", 18, "bold")
    ).pack(side="left")

    tk.Label(
        header, textvariable=status_text, fg=GREEN, bg=BG,
        font=("Segoe UI", 10, "bold")
    ).pack(side="right", pady=6)

    # --- Connection Card (URL + Token + QR) ---
    card = tk.Frame(root, bg=CARD, highlightbackground=BORDER, highlightthickness=1)
    card.pack(fill="x", padx=20, pady=6)

    top_row = tk.Frame(card, bg=CARD)
    top_row.pack(fill="x", padx=14, pady=14)

    info_col = tk.Frame(top_row, bg=CARD)
    info_col.pack(side="left", fill="both", expand=True, padx=(0, 12))

    tk.Label(info_col, text="Bridge URL", fg=MUTED, bg=CARD, font=("Segoe UI", 9)).pack(anchor="w")
    url_entry = tk.Entry(
        info_col, textvariable=current_url, fg=CREAM, bg=BG,
        relief="flat", font=("Consolas", 9), readonlybackground=BG, state="readonly"
    )
    url_entry.pack(fill="x", pady=(2, 6), ipady=5)

    tk.Button(
        info_col, text="Copy URL", bg=CORAL, fg=BG, relief="flat",
        font=("Segoe UI", 9, "bold"), cursor="hand2",
        command=lambda: copy_text(current_url.get(), "URL")
    ).pack(anchor="w", pady=(0, 10), ipadx=10, ipady=2)

    tk.Label(info_col, text="Auth Token", fg=MUTED, bg=CARD, font=("Segoe UI", 9)).pack(anchor="w")
    tok_row = tk.Frame(info_col, bg=CARD)
    tok_row.pack(fill="x", pady=(2, 0))
    tk.Label(
        tok_row, text=token, fg=TEXT, bg=BG, font=("Consolas", 11, "bold"),
        padx=8, pady=4
    ).pack(side="left")
    tk.Button(
        tok_row, text="Copy", bg=BORDER, fg=TEXT, relief="flat",
        font=("Segoe UI", 9), cursor="hand2",
        command=lambda: copy_text(token, "Token")
    ).pack(side="left", padx=6, ipadx=8, ipady=2)

    qr_canvas = tk.Canvas(top_row, width=160, height=160, bg=CARD, highlightthickness=0)
    qr_canvas.pack(side="right")

    # --- Optional Permanent ngrok Domain Card ---
    ngrok_card = tk.Frame(root, bg=CARD, highlightbackground=BORDER, highlightthickness=1)
    ngrok_card.pack(fill="x", padx=20, pady=6)

    ngrok_hdr = tk.Frame(ngrok_card, bg=CARD)
    ngrok_hdr.pack(fill="x", padx=14, pady=(10, 4))

    tk.Label(
        ngrok_hdr, text="Permanent ngrok Domain (optional)",
        fg=TEXT, bg=CARD, font=("Segoe UI", 10, "bold")
    ).pack(side="left")

    link_btn = tk.Label(
        ngrok_hdr, text="Get free domain ↗", fg=CORAL, bg=CARD,
        font=("Segoe UI", 9, "underline"), cursor="hand2"
    )
    link_btn.pack(side="right")
    link_btn.bind(
        "<Button-1>",
        lambda _e: webbrowser.open("https://dashboard.ngrok.com/domains"),
    )

    tk.Label(
        ngrok_card,
        text="Optional: paste your free ngrok Authtoken & static domain so URL never changes.",
        fg=MUTED, bg=CARD, font=("Segoe UI", 8.5), wraplength=430, justify="left"
    ).pack(anchor="w", padx=14, pady=(0, 8))

    tok_in_row = tk.Frame(ngrok_card, bg=CARD)
    tok_in_row.pack(fill="x", padx=14, pady=(0, 6))
    tk.Label(
        tok_in_row, text="Authtoken:", fg=MUTED, bg=CARD,
        font=("Segoe UI", 8.5), width=9, anchor="w"
    ).pack(side="left")
    ngrok_token_var = tk.StringVar(value="")
    tk.Entry(
        tok_in_row, textvariable=ngrok_token_var, fg=TEXT, bg=BG,
        insertbackground=TEXT, relief="flat", font=("Consolas", 9), show="*"
    ).pack(side="left", fill="x", expand=True, ipady=4)

    ngrok_row = tk.Frame(ngrok_card, bg=CARD)
    ngrok_row.pack(fill="x", padx=14, pady=(0, 12))
    tk.Label(
        ngrok_row, text="Domain:", fg=MUTED, bg=CARD,
        font=("Segoe UI", 8.5), width=9, anchor="w"
    ).pack(side="left")

    domain_var = tk.StringVar(value=load_ngrok_domain())
    domain_entry = tk.Entry(
        ngrok_row, textvariable=domain_var, fg=TEXT, bg=BG,
        insertbackground=TEXT, relief="flat", font=("Consolas", 9.5)
    )
    domain_entry.pack(side="left", fill="x", expand=True, ipady=4, padx=(0, 8))

    def on_save_domain():
        d = domain_var.get().strip()
        ntok = ngrok_token_var.get().strip()
        ngrok_bin = find_ngrok_binary()
        if ntok and ngrok_bin:
            try:
                cf = subprocess.CREATE_NO_WINDOW if sys.platform == "win32" else 0
                subprocess.run(
                    [ngrok_bin, "config", "add-authtoken", ntok],
                    check=True,
                    stdout=subprocess.DEVNULL,
                    stderr=subprocess.DEVNULL,
                    creationflags=cf,
                )
                state.log("ngrok Authtoken saqlandi.")
            except Exception as e:
                state.log(f"ngrok token xatosi: {e}")
        save_ngrok_domain(d)
        state.log(f"Domain saqlandi: {d or '(default localhost.run)'}")
        start_tunnel()

    tk.Button(
        ngrok_row, text="Save & Restart", bg=CORAL, fg=BG, relief="flat",
        font=("Segoe UI", 9, "bold"), cursor="hand2", command=on_save_domain
    ).pack(side="right", ipadx=8, ipady=3)

    # --- Live Activity Log ---
    tk.Label(
        root, text="Activity Log", fg=MUTED, bg=BG, font=("Segoe UI", 9, "bold")
    ).pack(anchor="w", padx=22, pady=(8, 4))

    log_box = tk.Text(
        root, height=11, bg="#090F1E", fg=CREAM, relief="flat",
        font=("Consolas", 9), state="disabled", wrap="word"
    )
    log_box.pack(fill="both", expand=True, padx=20, pady=(0, 16))

    def pump_logs():
        while not log_q.empty():
            line = log_q.get_nowait()
            log_box.configure(state="normal")
            log_box.insert("end", line + "\n")
            log_box.see("end")
            log_box.configure(state="disabled")
        root.after(250, pump_logs)

    def on_close():
        stop_tunnel()
        http_server.shutdown()
        root.destroy()

    root.protocol("WM_DELETE_WINDOW", on_close)
    pump_logs()
    start_tunnel()
    root.mainloop()


if __name__ == "__main__":
    if "--hook" in sys.argv:
        run_hook_mode()
    else:
        run_gui()
