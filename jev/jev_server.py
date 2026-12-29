#!/usr/bin/env python3
"""Local Apple Silicon MLX JEV (System One single-forward-pass decision server).

Features:
- True single-forward-pass logit scoring (no autoregressive token generation).
- Endpoints: GET /health, POST /choice, POST /noul, POST /score, POST /unload.
- Idle auto-unload: exits cleanly after --idle-seconds without requests so RAM drops to 0 MB.
"""

import argparse
import json
import os
import resource
import subprocess
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from typing import Any, Dict, List, Optional, Tuple

import mlx.core as mx
import mlx_lm

DEFAULT_MODEL = os.environ.get("TURBO_JEV_MODEL", "mlx-community/Qwen2.5-1.5B-Instruct-4bit")
DEFAULT_PORT = int(os.environ.get("TURBO_JEV_PORT", "18799"))
DEFAULT_IDLE_SECONDS = int(os.environ.get("TURBO_JEV_IDLE_SECONDS", "180"))

LETTERS = [chr(ord("A") + i) for i in range(26)]
DIGITS = [str(i) for i in range(1, 10)]


def get_live_rss_mb() -> float:
    try:
        out = subprocess.check_output(["ps", "-o", "rss=", "-p", str(os.getpid())], text=True, timeout=1.0).strip()
        if out:
            return round(int(out) / 1024.0, 1)
    except Exception:
        pass
    # Fallback: macOS ru_maxrss is in bytes
    return round(resource.getrusage(resource.RUSAGE_SELF).ru_maxrss / (1024.0 * 1024.0), 1)


class JevEngine:
    def __init__(self, model_id: str, idle_seconds: int):
        self.model_id = model_id
        self.idle_seconds = idle_seconds
        self.started_at = time.monotonic()
        self.last_activity = time.monotonic()
        self.in_flight = 0
        self.lock = threading.Lock()
        self.state_lock = threading.Lock()
        self.loaded = False
        self.model = None
        self.tokenizer = None
        self.token_id_cache: Dict[str, int] = {}

    def load(self) -> None:
        t0 = time.monotonic()
        sys.stderr.write(f"[jev_server] Loading model {self.model_id}...\n")
        sys.stderr.flush()
        prev_offline = os.environ.get("HF_HUB_OFFLINE")
        try:
            os.environ["HF_HUB_OFFLINE"] = "1"
            model, tokenizer = mlx_lm.load(self.model_id)
        except Exception as e:
            sys.stderr.write(f"[jev_server] Local cache miss ({e.__class__.__name__}), retrying online...\n")
            sys.stderr.flush()
            if prev_offline is None:
                os.environ.pop("HF_HUB_OFFLINE", None)
            else:
                os.environ["HF_HUB_OFFLINE"] = prev_offline
            model, tokenizer = mlx_lm.load(self.model_id)
        else:
            if prev_offline is None:
                os.environ.pop("HF_HUB_OFFLINE", None)
            else:
                os.environ["HF_HUB_OFFLINE"] = prev_offline
        self.model = model
        self.tokenizer = tokenizer
        for tok in ["0", "Y", "N"] + LETTERS + DIGITS:
            ids = tokenizer.encode(tok, add_special_tokens=False)
            self.token_id_cache[tok] = ids[-1]
        # Tiny warmup pass so Metal kernels are compiled before the first real query
        dummy = mx.array([tokenizer.encode("A", add_special_tokens=False)])
        out = self.model(dummy)
        mx.eval(out)
        self.loaded = True
        self.last_activity = time.monotonic()
        elapsed = int((time.monotonic() - t0) * 1000)
        sys.stderr.write(f"[jev_server] Ready in {elapsed}ms, RSS={get_live_rss_mb()}MB\n")
        sys.stderr.flush()

    def touch_start(self) -> None:
        with self.state_lock:
            self.in_flight += 1
            self.last_activity = time.monotonic()

    def touch_end(self) -> None:
        with self.state_lock:
            self.in_flight = max(0, self.in_flight - 1)
            self.last_activity = time.monotonic()

    def idle_remaining_s(self) -> float:
        if self.idle_seconds <= 0:
            return -1.0
        with self.state_lock:
            rem = self.idle_seconds - (time.monotonic() - self.last_activity)
        return round(max(0.0, rem), 1)

    def _build_prompt(self, sys_prompt: str, user_prompt: str) -> str:
        messages = [
            {"role": "system", "content": sys_prompt},
            {"role": "user", "content": user_prompt},
        ]
        try:
            return self.tokenizer.apply_chat_template(
                messages,
                tokenize=False,
                add_generation_prompt=True,
            )
        except Exception:
            return f"{sys_prompt}\n\n{user_prompt}\nAnswer:"

    def score_labels(self, sys_prompt: str, user_prompt: str, labels: List[str]) -> Tuple[Dict[str, float], int]:
        t0 = time.monotonic()
        prompt = self._build_prompt(sys_prompt, user_prompt)
        input_ids = self.tokenizer.encode(prompt, add_special_tokens=False)
        cand_ids = [self.token_id_cache[lbl] for lbl in labels]

        with self.lock:
            x = mx.array([input_ids])
            logits = self.model(x)
            last = logits[0, -1, :]
            selected = last[mx.array(cand_ids)]
            probs = mx.softmax(selected.astype(mx.float32), axis=-1)
            mx.eval(probs)
            prob_list = probs.tolist()

        ms = int((time.monotonic() - t0) * 1000)
        return {lbl: float(p) for lbl, p in zip(labels, prob_list)}, ms

    def decide_choice(self, body: Dict[str, Any]) -> Dict[str, Any]:
        state = str(body.get("state", "")).strip()
        instruction = str(body.get("instruction", "")).strip()
        raw_options = body.get("options") or []
        allow_none = bool(body.get("allow_none", True))

        if not instruction:
            return {"ok": False, "error": "missing instruction"}
        if not isinstance(raw_options, list) or not raw_options:
            return {"ok": False, "error": "options must be a non-empty list"}

        options = raw_options[:26]
        labels: List[str] = []
        mapping: Dict[str, Tuple[str, str]] = {}
        lines: List[str] = []

        for idx, opt in enumerate(options):
            lbl = LETTERS[idx]
            labels.append(lbl)
            if isinstance(opt, dict):
                oid = str(opt.get("id", idx))
                otext = str(opt.get("label", opt.get("text", oid)))
            else:
                oid = str(idx)
                otext = str(opt)
            mapping[lbl] = (oid, otext)
            lines.append(f"{lbl}: {otext}")

        if allow_none:
            labels.append("0")
            mapping["0"] = ("NONE", "NONE")
            lines.append("0: None of the options match the instruction")

        sys_prompt = (
            "You are a fast GUI decision classifier (System One). "
            "Given a user instruction and candidate UI options, output ONLY the single character "
            "label of the best matching option (no explanation, no punctuation)."
        )
        parts = []
        if state:
            parts.append(f"Screen context:\n{state[:2000]}")
        parts.append(f"Instruction: {instruction}")
        parts.append("Options:\n" + "\n".join(lines))
        parts.append("Best option label:")
        user_prompt = "\n\n".join(parts)

        probs, ms = self.score_labels(sys_prompt, user_prompt, labels)
        ranked = sorted(probs.items(), key=lambda kv: kv[1], reverse=True)
        best_lbl, best_prob = ranked[0]
        choice_id, choice_label = mapping[best_lbl]
        top3 = [
            {
                "label": lbl,
                "id": mapping[lbl][0],
                "text": mapping[lbl][1],
                "prob": round(p, 4),
            }
            for lbl, p in ranked[:3]
        ]
        return {
            "ok": True,
            "choice_id": choice_id,
            "choice_label": choice_label,
            "option_letter": best_lbl,
            "confidence": round(best_prob, 4),
            "top3": top3,
            "ms": ms,
        }

    def decide_noul(self, body: Dict[str, Any]) -> Dict[str, Any]:
        state = str(body.get("state", "")).strip()
        question = str(body.get("question", "")).strip()
        if not question:
            return {"ok": False, "error": "missing question"}

        sys_prompt = (
            "You are a fast binary verifier (System One). "
            "Judge whether the statement/question is true given the state. "
            "Output ONLY a single character: Y for yes/true, N for no/false."
        )
        user_prompt = f"State:\n{state[:2500]}\n\nQuestion: {question}\nAnswer (Y or N):"
        probs, ms = self.score_labels(sys_prompt, user_prompt, ["Y", "N"])
        py = probs["Y"]
        pn = probs["N"]
        ans = py >= pn
        return {
            "ok": True,
            "answer": ans,
            "prob_yes": round(py, 4),
            "prob_no": round(pn, 4),
            "confidence": round(max(py, pn), 4),
            "ms": ms,
        }

    def decide_score(self, body: Dict[str, Any]) -> Dict[str, Any]:
        state = str(body.get("state", "")).strip()
        question = str(body.get("question", "")).strip()
        levels = body.get("levels") or []
        if not question or not isinstance(levels, list) or len(levels) < 2:
            return {"ok": False, "error": "question and at least 2 levels are required"}
        levels = [str(lv) for lv in levels[:9]]
        labels = DIGITS[: len(levels)]
        lines = [f"{lbl}: {lv}" for lbl, lv in zip(labels, levels)]

        sys_prompt = (
            "You are a fast scoring classifier (System One). "
            "Output ONLY the single digit (1-9) corresponding to the best level."
        )
        user_prompt = f"State:\n{state[:2500]}\n\nQuestion: {question}\nLevels:\n" + "\n".join(lines) + "\nBest digit:"
        probs, ms = self.score_labels(sys_prompt, user_prompt, labels)
        best_lbl, best_prob = max(probs.items(), key=lambda kv: kv[1])
        idx = int(best_lbl) - 1
        return {
            "ok": True,
            "level": levels[idx],
            "score_index": idx,
            "confidence": round(best_prob, 4),
            "probabilities": {levels[int(lbl) - 1]: round(p, 4) for lbl, p in probs.items()},
            "ms": ms,
        }


ENGINE: Optional[JevEngine] = None


class JevHandler(BaseHTTPRequestHandler):
    def log_message(self, format: str, *args: Any) -> None:
        return

    def _send_json(self, code: int, obj: Dict[str, Any]) -> None:
        data = json.dumps(obj, ensure_ascii=False).encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def _read_json(self) -> Dict[str, Any]:
        length = int(self.headers.get("Content-Length", "0") or "0")
        if length <= 0:
            return {}
        raw = self.rfile.read(length).decode("utf-8", errors="replace")
        return json.loads(raw) if raw.strip() else {}

    def do_GET(self) -> None:
        assert ENGINE is not None
        if self.path == "/health":
            self._send_json(200, {
                "ok": True,
                "model": ENGINE.model_id,
                "loaded": ENGINE.loaded,
                "idle_seconds": ENGINE.idle_seconds,
                "idle_remaining_s": ENGINE.idle_remaining_s(),
                "rss_mb": get_live_rss_mb(),
                "uptime_s": round(time.monotonic() - ENGINE.started_at, 1),
            })
            return
        self._send_json(404, {"ok": False, "error": "not_found"})

    def do_POST(self) -> None:
        assert ENGINE is not None
        if self.path == "/unload":
            self._send_json(200, {"ok": True, "unloading": True})
            def _bye() -> None:
                time.sleep(0.1)
                sys.stderr.write("[jev_server] Unloading via /unload.\n")
                sys.stderr.flush()
                os._exit(0)
            threading.Thread(target=_bye, daemon=True).start()
            return

        if not ENGINE.loaded:
            self._send_json(503, {"ok": False, "error": "model_not_loaded"})
            return

        ENGINE.touch_start()
        try:
            body = self._read_json()
            if self.path == "/choice":
                res = ENGINE.decide_choice(body)
            elif self.path == "/noul":
                res = ENGINE.decide_noul(body)
            elif self.path == "/score":
                res = ENGINE.decide_score(body)
            else:
                self._send_json(404, {"ok": False, "error": "not_found"})
                return
            self._send_json(200 if res.get("ok") else 400, res)
        except Exception as e:
            self._send_json(500, {"ok": False, "error": str(e)})
        finally:
            ENGINE.touch_end()


def watchdog(engine: JevEngine) -> None:
    if engine.idle_seconds <= 0:
        return
    while True:
        time.sleep(1.0)
        with engine.state_lock:
            idle_for = time.monotonic() - engine.last_activity
            busy = engine.in_flight > 0
        if engine.loaded and not busy and idle_for >= engine.idle_seconds:
            sys.stderr.write(f"[jev_server] Idle for {int(idle_for)}s >= {engine.idle_seconds}s, exiting to free RAM.\n")
            sys.stderr.flush()
            os._exit(0)


def main() -> int:
    global ENGINE
    parser = argparse.ArgumentParser(description="Local MLX JEV single-forward-pass decision server.")
    parser.add_argument("--port", type=int, default=DEFAULT_PORT)
    parser.add_argument("--model", default=DEFAULT_MODEL)
    parser.add_argument("--idle-seconds", type=int, default=DEFAULT_IDLE_SECONDS)
    args = parser.parse_args()

    ENGINE = JevEngine(model_id=args.model, idle_seconds=args.idle_seconds)
    server = ThreadingHTTPServer(("127.0.0.1", args.port), JevHandler)
    t = threading.Thread(target=watchdog, args=(ENGINE,), daemon=True)
    t.start()

    # Load model before announcing ready on /health
    ENGINE.load()
    sys.stderr.write(f"[jev_server] Listening on http://127.0.0.1:{args.port} (idle={args.idle_seconds}s)\n")
    sys.stderr.flush()
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()
    return 0


if __name__ == "__main__":
    sys.exit(main())
