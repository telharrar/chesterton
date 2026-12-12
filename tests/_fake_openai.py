#!/usr/bin/env python3
"""A scripted OpenAI-compatible /chat/completions server, for reg bench's api harness.

    python3 _fake_openai.py SCRIPT.json PORTFILE REQUESTLOG

SCRIPT is a list of steps. The reply to a request is step N, where N is the
number of assistant messages already in it -- so every conversation, and so
every cell of a sweep, replays the script from the start. A step is

    {"content": "...", "tool_calls": [{"name": "Bash", "arguments": {...}}, ...]}
    {"fail": [429, 500]}   -- these statuses first, in order, then the step after it
    {"always_tools": true} -- this step's tool calls on every request from here on

Every request is appended to REQUESTLOG as one JSON line:
{"authorization": <header>, "body": <request body>}. The port is written to
PORTFILE once the server listens.

A request with `"stream": true` gets the same reply as server-sent events: one
chunk carrying the whole message as a delta, one with its finish_reason, then
`[DONE]`. pi's openai-completions client only streams (tests/test_reg_pi.sh).
"""
import json
import sys
from http.server import BaseHTTPRequestHandler, HTTPServer

script_path, port_file, log_path = sys.argv[1:4]
with open(script_path, encoding="utf-8") as fh:
    SCRIPT = json.load(fh)
FAILED: dict = {}


def step_for(n: int) -> dict:
    """Step n, skipping `fail` entries (they gate the step after them)."""
    steps = [s for s in SCRIPT if "fail" not in s]
    for s in steps[:n + 1]:
        if s.get("always_tools"):
            return s
    return steps[min(n, len(steps) - 1)]


class H(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        with open(log_path, "a", encoding="utf-8") as fh:
            fh.write(json.dumps({"authorization": self.headers.get("Authorization"),
                                 "path": self.path, "body": body}) + "\n")
        n = sum(1 for m in body["messages"] if m.get("role") == "assistant")
        # The `fail` entry before step n's position in the script, if any.
        real = [i for i, s in enumerate(SCRIPT) if "fail" not in s]
        pos = real[min(n, len(real) - 1)]
        gate = SCRIPT[pos - 1] if pos > 0 and "fail" in SCRIPT[pos - 1] else None
        if gate:
            done = FAILED.get(pos, 0)
            if done < len(gate["fail"]):
                FAILED[pos] = done + 1
                self.send_response(gate["fail"][done])
                self.end_headers()
                self.wfile.write(b'{"error": "scripted"}')
                return
        step = step_for(n)
        msg = {"role": "assistant", "content": step.get("content")}
        calls = step.get("tool_calls") or []
        if calls:
            msg["tool_calls"] = [{"id": f"call_{n}_{i}", "type": "function",
                                  "function": {"name": c["name"],
                                               "arguments": json.dumps(c["arguments"])}}
                                 for i, c in enumerate(calls)]
        if body.get("stream"):
            self.stream(msg)
            return
        out = json.dumps({"choices": [{"index": 0, "message": msg}]}).encode()
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(out)))
        self.end_headers()
        self.wfile.write(out)


    def stream(self, msg: dict) -> None:
        delta = {"role": "assistant", "content": msg.get("content")}
        if msg.get("tool_calls"):
            delta["tool_calls"] = [dict(c, index=i) for i, c in enumerate(msg["tool_calls"])]
        done = "tool_calls" if msg.get("tool_calls") else "stop"
        chunks = [{"choices": [{"index": 0, "delta": delta, "finish_reason": None}]},
                  {"choices": [{"index": 0, "delta": {}, "finish_reason": done}]}]
        out = "".join(f"data: {json.dumps(c)}\n\n" for c in chunks) + "data: [DONE]\n\n"
        data = out.encode()
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)


srv = HTTPServer(("127.0.0.1", 0), H)
with open(port_file, "w", encoding="utf-8") as fh:
    fh.write(str(srv.server_address[1]))
srv.serve_forever()
