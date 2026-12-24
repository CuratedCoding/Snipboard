#!/usr/bin/env python3
"""A pretend AI server for SnipBoard's tests: answers like Ollama (--engine ollama) or vLLM (--engine vllm).

The model name picks the behaviour:
  tool-user    uses the writing tools when it's given them: Georgia for everything, bold for "world"
  no-tools     refuses requests with tools
  draws        asks for a drawing, and answers with one (SVG) when it has no tools
  fake-model   streams thinking unless thinking is switched off, then "RESULT(<instruction>): <text>"
  slow-first   waits 6 s before anything        goes-quiet  sends a few words, then nothing for 10 s
  think-tags   puts its thinking in <think>…</think> inside the answer
  needs-key    wants "Authorization: Bearer secret-key"
  strict       refuses requests that carry chat_template_kwargs (vLLM) with a 400
  no-sampling  refuses requests that carry a temperature with a 400 (like some online reasoning models)
  never-thinks never thinks, whatever is asked
Every chat request's body is written to --log, so tests can check what was sent.
Usage: fake-ai.py PORT --engine ollama|vllm [--log FILE]
"""
import base64
import struct
import zlib
import json
import re
import sys
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

PORT = int(sys.argv[1])
ENGINE = sys.argv[sys.argv.index("--engine") + 1] if "--engine" in sys.argv else "ollama"
LOG = sys.argv[sys.argv.index("--log") + 1] if "--log" in sys.argv else None
MODELS = ["fake-model", "slow-first", "goes-quiet", "think-tags", "needs-key", "strict", "qwen3:8b", "no-sampling", "never-thinks", "tool-user", "no-tools", "draws"]


def png(w, h):
    """A plain blue picture."""
    def part(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
    return (b"\x89PNG\r\n\x1a\n" + part(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0))
            + part(b"IDAT", zlib.compress((b"\0" + b"\x20\x60\xd0" * w) * h)) + part(b"IEND", b""))


PICTURE = png(64, 48)


def answer_for(body):
    user = next((m["content"] for m in body.get("messages", []) if m.get("role") == "user"), "")
    m = re.search(r"INSTRUCTION: (.*?)\n\nTEXT:\n<<<\n(.*)\n>>>", user, re.S)
    if not m:
        return "OK"
    return "RESULT(%s): %s" % (m.group(1).strip(), m.group(2).strip())


def thinking_wanted(body):
    if ENGINE == "ollama":
        return body.get("think") is not False
    kw = body.get("chat_template_kwargs") or {}
    return kw.get("enable_thinking") is not False and body.get("reasoning_effort") != "none"


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.0"

    def log_message(self, *a):
        pass

    def send_json(self, code, obj):
        data = json.dumps(obj).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        if self.path == "/picture.png":
            self.send_response(200)
            self.send_header("Content-Type", "image/png")
            self.send_header("Content-Length", str(len(PICTURE)))
            self.end_headers()
            return self.wfile.write(PICTURE)
        if self.path == "/api/version" and ENGINE == "ollama":
            return self.send_json(200, {"version": "0.12.0-fake"})
        if self.path == "/api/tags" and ENGINE == "ollama":
            return self.send_json(200, {"models": [{"name": m} for m in MODELS]})
        if self.path == "/version" and ENGINE == "vllm":
            return self.send_json(200, {"version": "0.11.0-fake"})
        if self.path == "/v1/models":
            owner = "library" if ENGINE == "ollama" else "vllm"
            return self.send_json(200, {"object": "list", "data": [{"id": m, "owned_by": owner} for m in MODELS]})
        self.send_json(404, {"error": "404 page not found"})

    def chunk(self, piece):
        self.wfile.write(piece.encode())
        self.wfile.flush()

    def do_POST(self):
        n = int(self.headers.get("Content-Length") or 0)
        body = json.loads(self.rfile.read(n) or b"{}")
        if LOG:
            with open(LOG, "w") as f:
                json.dump({"path": self.path, "body": body, "auth": self.headers.get("Authorization", "")}, f)
        model = body.get("model", "")
        if self.path.endswith("/images/generations"):
            if model == "fussy" and "response_format" in body:
                return self.send_json(400, {"error": {"message": "Unknown parameter: 'response_format'."}})
            if model == "by-address":
                return self.send_json(200, {"data": [{"url": "http://127.0.0.1:%d/picture.png" % PORT}]})
            return self.send_json(200, {"data": [{"b64_json": base64.b64encode(PICTURE).decode()}]})
        if model not in MODELS:
            return self.send_json(404, {"error": "model \"%s\" not found, try pulling it first" % model})
        if model == "needs-key" and self.headers.get("Authorization") != "Bearer secret-key":
            return self.send_json(401, {"error": {"message": "Invalid API key"}})
        if model == "strict" and "chat_template_kwargs" in body:
            return self.send_json(400, {"error": {"message": "Unrecognized request argument supplied: chat_template_kwargs"}})
        if model == "no-sampling" and ("temperature" in body or "temperature" in (body.get("options") or {})):
            return self.send_json(400, {"error": {"message": "Unsupported parameter: 'temperature' is not supported with this model."}})
        if model == "no-tools" and "tools" in body:
            return self.send_json(400, {"error": {"message": "%s does not support tools" % model}})
        ollama = self.path == "/api/chat"
        self.send_response(200)
        self.send_header("Content-Type", "application/x-ndjson" if ollama else "text/event-stream")
        self.end_headers()

        def emit(content="", thinking=""):
            if ollama:
                msg = {"role": "assistant", "content": content}
                if thinking:
                    msg["thinking"] = thinking
                self.chunk(json.dumps({"model": model, "message": msg, "done": False}) + "\n")
            else:
                delta = {}
                if content:
                    delta["content"] = content
                if thinking:
                    delta["reasoning_content"] = thinking
                self.chunk("data: " + json.dumps({"choices": [{"index": 0, "delta": delta}]}) + "\n\n")

        try:
            if model == "slow-first":
                time.sleep(6)
            if not ollama:
                self.chunk("data: " + json.dumps({"choices": [{"index": 0, "delta": {"role": "assistant"}}]}) + "\n\n")
            if thinking_wanted(body) and model not in ("think-tags", "never-thinks"):
                for w in ["Let ", "me ", "think ", "about ", "this."]:
                    emit(thinking=w)
                    time.sleep(0.05)
            if model in ("tool-user", "draws") and "tools" in body:
                calls = [("draw_picture", {"subject": "a lighthouse"})] if "lighthouse" in json.dumps(body["messages"]) else [("set_font", {"font": "Georgia", "phrase": "ALL"}), ("set_style", {"style": "bold", "phrase": "world"})]
                if ollama:
                    self.chunk(json.dumps({"model": model, "message": {"role": "assistant", "content": "", "tool_calls": [
                        {"function": {"name": n, "arguments": a}} for n, a in calls]}, "done": True}) + "\n")
                else:   # in pieces, as OpenAI-style servers send them
                    for i, (n, a) in enumerate(calls):
                        j = json.dumps(a)
                        for d in [{"index": i, "id": "c%d" % i, "type": "function", "function": {"name": n, "arguments": ""}}] + [
                                  {"index": i, "function": {"arguments": j[k:k + 7]}} for k in range(0, len(j), 7)]:
                            self.chunk("data: " + json.dumps({"choices": [{"index": 0, "delta": {"tool_calls": [d]}}]}) + "\n\n")
                    self.chunk("data: [DONE]\n\n")
                return
            text = answer_for(body)
            if model == "draws":
                text = 'Here it is: <svg viewBox="0 0 200 200"><circle cx="100" cy="100" r="60" fill="none" stroke="black" stroke-width="6"/></svg>'
            if model == "think-tags":
                text = "<think>Planning the rewrite.</think>\n\n" + text
            words = re.findall(r"\S+\s*", text)
            for i, w in enumerate(words):
                emit(content=w)
                time.sleep(0.03)
                if model == "goes-quiet" and i == 1:
                    time.sleep(10)
            if ollama:
                self.chunk(json.dumps({"model": model, "message": {"role": "assistant", "content": ""}, "done": True}) + "\n")
            else:
                self.chunk("data: [DONE]\n\n")
        except (BrokenPipeError, ConnectionResetError):
            pass


ThreadingHTTPServer.daemon_threads = True
ThreadingHTTPServer(("127.0.0.1", PORT), Handler).serve_forever()
