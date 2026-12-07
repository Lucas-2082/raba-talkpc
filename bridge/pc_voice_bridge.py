#!/usr/bin/env python3
"""RABA TalkPC bridge — lets the phone app hand work to an AI agent running on this PC.

Two ways to run it (Python 3.9+, standard library only):

1) Claude Code mode  (default; Claude Code starts this file as an MCP "channel" server)
   The phone's request is pushed into your running Claude Code session as a channel
   message. Claude does the work and answers with the `reply` tool; the answer goes
   back to the phone and Gemini speaks it.
   -> see README: .mcp.json + `claude --dangerously-load-development-channels server:pc_voice`

2) Command mode  (any CLI agent, e.g. Gemini CLI or `claude -p`)
       python pc_voice_bridge.py --mode command --cmd "gemini -y -p"
   Each request is run as:  <cmd> "<request text>"  and its output is sent back.

HTTP endpoints (for the phone app):
   GET  /context   short text about "what is going on" (from --context-file), optional
   POST /ask       {"text": "..."} -> {"text": "<answer>"}
Every request needs the header  Authorization: Bearer <token>.
Only loopback, private LAN and Tailscale (100.64.0.0/10) addresses are accepted.
"""
import argparse
import ipaddress
import json
import os
import shlex
import shutil
import subprocess
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlparse

HERE = os.path.dirname(os.path.abspath(__file__))
LOG = os.path.join(HERE, "pc_voice_bridge.log")

ap = argparse.ArgumentParser(description="RABA TalkPC bridge")
ap.add_argument("--mode", choices=["claude", "command"], default=os.environ.get("PCVOICE_MODE", "claude"))
ap.add_argument("--cmd", default=os.environ.get("PCVOICE_CMD", ""), help='command mode: e.g. "gemini -y -p"')
ap.add_argument("--port", type=int, default=int(os.environ.get("PCVOICE_PORT", "8790")))
ap.add_argument("--token", default=os.environ.get("PCVOICE_TOKEN", ""), help="shared secret (or env PCVOICE_TOKEN)")
ap.add_argument("--context-file", default=os.environ.get("PCVOICE_CONTEXT_FILE", ""),
                help="text/markdown file whose beginning is given to Gemini as background (to-do list etc.)")
ap.add_argument("--timeout", type=int, default=int(os.environ.get("PCVOICE_TIMEOUT", "170")),
                help="seconds to wait for an answer")
ap.add_argument("--workdir", default=os.environ.get("PCVOICE_WORKDIR", ""), help="command mode: working folder")
ARGS = ap.parse_args()

_out_lock = threading.Lock()
_cv = threading.Condition()
_replies = []  # [(id, text)]
_next_id = 1


def log(*a):
    try:
        with open(LOG, "a", encoding="utf-8") as f:
            f.write(time.strftime("%m-%d %H:%M:%S ") + " ".join(str(x) for x in a) + "\n")
    except Exception:
        pass
    if ARGS.mode == "command":
        print(*a, flush=True)


# ---------------- answering ----------------

def ask_claude(text: str) -> str:
    """Push the request into Claude Code and wait for its `reply`."""
    with _cv:
        last = _next_id - 1
    mcp_send({"jsonrpc": "2.0", "method": "notifications/claude/channel",
              "params": {"content": text, "meta": {"kind": "voice_ask"}}})
    end = time.time() + ARGS.timeout
    with _cv:
        while time.time() < end:
            new = [t for i, t in _replies if i > last]
            if new:
                return " ".join(new)
            _cv.wait(timeout=end - time.time())
    return "PC가 아직 답하지 못했습니다. 조금 뒤에 다시 물어봐 주세요."


def ask_command(text: str) -> str:
    """Run the CLI agent once with the request as its last argument."""
    parts = shlex.split(ARGS.cmd, posix=(os.name != "nt"))
    exe = shutil.which(parts[0]) or parts[0]
    flags = 0x08000000 if os.name == "nt" else 0  # CREATE_NO_WINDOW
    try:
        r = subprocess.run([exe, *parts[1:], text], capture_output=True, text=True, encoding="utf-8",
                           errors="replace", timeout=ARGS.timeout, stdin=subprocess.DEVNULL,
                           cwd=ARGS.workdir or None, creationflags=flags)
    except subprocess.TimeoutExpired:
        return "PC 작업이 오래 걸려서 아직 끝나지 않았습니다."
    except OSError as e:
        log("command failed", repr(e))
        return "PC에서 에이전트 프로그램을 실행하지 못했습니다."
    out = (r.stdout or "").strip() or (r.stderr or "").strip()
    if len(out) > 1200:  # Gemini only needs the gist to speak
        out = out[-1200:]
    return out or "PC가 빈 답을 돌려주었습니다."


def context_text() -> str:
    head = time.strftime("지금 %Y-%m-%d %H:%M")
    if not ARGS.context_file:
        return head
    try:
        with open(ARGS.context_file, encoding="utf-8") as f:
            return head + "\n" + f.read(3000)
    except Exception as e:
        log("context file error", repr(e))
        return head


# ---------------- HTTP (phone) ----------------

TAILSCALE = ipaddress.ip_network("100.64.0.0/10")


def allowed_ip(ip: str) -> bool:
    try:
        a = ipaddress.ip_address(ip)
    except ValueError:
        return False
    return a.is_loopback or a.is_private or a in TAILSCALE


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass

    def _json(self, code, obj):
        b = json.dumps(obj, ensure_ascii=False).encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(b)))
        self.end_headers()
        self.wfile.write(b)

    def _gate(self) -> bool:
        if not allowed_ip(self.client_address[0]) or self.headers.get("Origin"):
            self._json(403, {"error": "forbidden"})
            return False
        if self.headers.get("Authorization", "") != "Bearer " + ARGS.token:
            self._json(401, {"error": "bad token"})
            return False
        return True

    def do_GET(self):
        if not self._gate():
            return
        path = urlparse(self.path).path
        if path == "/context":
            self._json(200, {"text": context_text()})
        elif path == "/ping":
            self._json(200, {"ok": True, "mode": ARGS.mode})
        else:
            self._json(404, {"error": "not found"})

    def do_POST(self):
        if not self._gate():
            return
        if urlparse(self.path).path != "/ask":
            self._json(404, {"error": "not found"})
            return
        n = int(self.headers.get("Content-Length", "0") or 0)
        try:
            q = json.loads(self.rfile.read(n).decode("utf-8")).get("text", "").strip()
        except Exception:
            q = ""
        if not q:
            self._json(400, {"error": "empty"})
            return
        log("ask", repr(q[:120]))
        t = time.time()
        ans = ask_claude(q) if ARGS.mode == "claude" else ask_command(q)
        log("answer", round(time.time() - t, 1), "s", repr(ans[:120]))
        self._json(200, {"text": ans})


def http_main():
    try:
        srv = ThreadingHTTPServer(("0.0.0.0", ARGS.port), Handler)
    except OSError as e:
        log("port busy", ARGS.port, repr(e))
        return
    log("listening on port", ARGS.port, "mode", ARGS.mode)
    srv.serve_forever()


# ---------------- MCP (Claude Code) ----------------

INSTRUCTIONS = (
    "The user is talking to a voice assistant (Gemini Live) on their phone. When they need something done on this PC, "
    "the request arrives here as <channel source=\"pc_voice\" kind=\"voice_ask\">. "
    "Do the work as you normally would, then send ONE short spoken-style answer (1-2 sentences, in the user's language, "
    "no tables, lists, file paths or symbols) with the pc_voice `reply` tool — the phone's voice assistant reads it aloud. "
    "Put details such as file paths in this chat instead, and say so briefly in the reply. "
    "Do not send a separate 'OK' reply first: send only the final answer."
)

TOOLS = [{
    "name": "reply",
    "description": "Send the answer back to the user's phone; the voice assistant speaks it. Keep it short and conversational.",
    "inputSchema": {"type": "object", "properties": {"text": {"type": "string", "description": "what to say"}},
                    "required": ["text"]},
}]


def mcp_send(obj):
    data = json.dumps(obj, ensure_ascii=False)
    with _out_lock:
        sys.stdout.write(data + "\n")
        sys.stdout.flush()


def mcp_handle(msg):
    global _next_id
    method = msg.get("method", "")
    if method == "initialize":
        pv = (msg.get("params") or {}).get("protocolVersion", "2025-06-18")
        return {"protocolVersion": pv,
                "capabilities": {"experimental": {"claude/channel": {}}, "tools": {}},
                "serverInfo": {"name": "pc_voice", "version": "1.0"},
                "instructions": INSTRUCTIONS}
    if method == "tools/list":
        return {"tools": TOOLS}
    if method == "tools/call":
        p = msg.get("params") or {}
        if p.get("name") != "reply":
            raise ValueError("unknown tool")
        text = str((p.get("arguments") or {}).get("text", "")).strip()
        with _cv:
            _replies.append((_next_id, text))
            _next_id += 1
            del _replies[:-50]
            _cv.notify_all()
        return {"content": [{"type": "text", "text": "sent"}]}
    if method == "ping":
        return {}
    if msg.get("id") is None:
        return None  # notifications get no answer
    raise LookupError(method)


def mcp_main():
    sys.stdin.reconfigure(encoding="utf-8")
    sys.stdout.reconfigure(encoding="utf-8")
    for line in sys.stdin:
        line = line.strip()
        if not line:
            continue
        try:
            msg = json.loads(line)
        except Exception:
            continue
        mid = msg.get("id")
        try:
            res = mcp_handle(msg)
            if mid is not None and res is not None:
                mcp_send({"jsonrpc": "2.0", "id": mid, "result": res})
        except LookupError as e:
            if mid is not None:
                mcp_send({"jsonrpc": "2.0", "id": mid, "error": {"code": -32601, "message": f"method not found: {e}"}})
        except Exception as e:
            log("error", repr(e))
            if mid is not None:
                mcp_send({"jsonrpc": "2.0", "id": mid, "error": {"code": -32603, "message": str(e)}})
    log("stdin closed, exit")


def main():
    if len(ARGS.token) < 12:
        msg = "PCVOICE_TOKEN (or --token) must be set to a secret of at least 12 characters."
        log(msg)
        print(msg, file=sys.stderr)
        sys.exit(2)
    if ARGS.mode == "command":
        if not ARGS.cmd:
            print('command mode needs --cmd, e.g. --cmd "gemini -y -p"', file=sys.stderr)
            sys.exit(2)
        http_main()
        return
    threading.Thread(target=http_main, daemon=True).start()
    mcp_main()


if __name__ == "__main__":
    main()
