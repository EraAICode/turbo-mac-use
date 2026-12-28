#!/usr/bin/env python3
"""Reproducible, anonymized Layer 1 & Layer 2 benchmark suite for turbo-mac-use.

Two-layer benchmark suite:
- Layer 1: End-to-end native macOS workflows measured against real wall-clock time.
- Layer 2: Isolated perception, payload, decision-model, and safe-refusal diagnostics.

No personal paths, window titles, screenshots, or user text are written to the output JSON.
"""

import base64
import json
import os
import statistics
import subprocess
import sys
import tempfile
import time
import urllib.request
from pathlib import Path
from typing import Any, Dict, List, Optional

ROOT = Path(__file__).resolve().parent.parent
BIN = ROOT / "bin" / "turbo-mac-use"
OUT_PATH = ROOT / "bench" / "results_m5_16gb.json"

LOOPBACK_OPENER = urllib.request.build_opener(urllib.request.ProxyHandler({}))


def run_cmd(args: List[str], timeout: float = 60.0) -> subprocess.CompletedProcess:
    return subprocess.run(args, capture_output=True, text=True, timeout=timeout)


def run_tmu_json(args: List[str], timeout: float = 60.0) -> Dict[str, Any]:
    proc = run_cmd([str(BIN)] + args, timeout=timeout)
    if not proc.stdout.strip():
        return {"ok": False, "error": proc.stderr.strip() or f"exit_{proc.returncode}"}
    return json.loads(proc.stdout)


def sysctl(key: str) -> str:
    try:
        return run_cmd(["sysctl", "-n", key], timeout=5).stdout.strip()
    except Exception:
        return "unknown"


def get_system_info() -> Dict[str, Any]:
    chip = sysctl("machdep.cpu.brand_string")
    try:
        mem_gb = round(int(sysctl("hw.memsize")) / (1024 ** 3))
    except Exception:
        mem_gb = 0
    try:
        macos_ver = run_cmd(["sw_vers", "-productVersion"], timeout=5).stdout.strip()
    except Exception:
        macos_ver = "unknown"
    doc = run_tmu_json(["doctor"])
    return {
        "chip": chip,
        "ram_gb": mem_gb,
        "macos_version": macos_ver,
        "display_logical": f"{doc.get('display_width', 0)}x{doc.get('display_height', 0)}",
        "display_scale": doc.get("scale", 2),
        "capture_method": doc.get("capture_method", "unknown"),
        "ax_trusted": doc.get("ax_trusted", False),
        "screen_recording": doc.get("screen_recording", False),
    }


def median_round(vals: List[float], digits: int = 1) -> float:
    return round(statistics.median(vals), digits) if vals else 0.0


def mean_round(vals: List[float], digits: int = 1) -> float:
    return round(statistics.mean(vals), digits) if vals else 0.0


def bench_legacy_screenshot_baseline(n: int = 5, max_width: int = 1280) -> Dict[str, Any]:
    """Simulate legacy PyAutoGUI / Screenshot MCP pipeline: screencapture -x -> resize JPEG Q80 -> base64."""
    times_ms: List[float] = []
    jpeg_bytes_list: List[int] = []
    b64_bytes_list: List[int] = []

    with tempfile.TemporaryDirectory(prefix="tmu_bench_") as tmp:
        png_path = os.path.join(tmp, "shot.png")
        jpg_path = os.path.join(tmp, "shot.jpg")
        for _ in range(n):
            t0 = time.perf_counter()
            r1 = subprocess.run(["screencapture", "-x", png_path], capture_output=True, timeout=15)
            if r1.returncode != 0 or not os.path.exists(png_path):
                return {"ok": False, "error": "screencapture_failed"}
            r2 = subprocess.run(
                [
                    "sips",
                    "-s", "format", "jpeg",
                    "-s", "formatOptions", "80",
                    "--resampleWidth", str(max_width),
                    png_path,
                    "--out", jpg_path,
                ],
                capture_output=True,
                timeout=15,
            )
            if r2.returncode != 0 or not os.path.exists(jpg_path):
                return {"ok": False, "error": "sips_failed"}
            raw_jpg = Path(jpg_path).read_bytes()
            b64 = base64.b64encode(raw_jpg)
            dt_ms = (time.perf_counter() - t0) * 1000.0
            times_ms.append(dt_ms)
            jpeg_bytes_list.append(len(raw_jpg))
            b64_bytes_list.append(len(b64))

    return {
        "ok": True,
        "runs": n,
        "max_width": max_width,
        "median_ms": median_round(times_ms),
        "mean_ms": mean_round(times_ms),
        "median_jpeg_kb": median_round([b / 1024.0 for b in jpeg_bytes_list]),
        "median_b64_kb": median_round([b / 1024.0 for b in b64_bytes_list]),
    }


def bench_tmu_scan(extra_args: List[str], n: int = 5) -> Dict[str, Any]:
    capture_ms: List[float] = []
    ocr_ms: List[float] = []
    ax_ms: List[float] = []
    total_ms: List[float] = []
    elem_counts: List[float] = []
    json_bytes: List[float] = []

    for _ in range(n):
        proc = run_cmd([str(BIN), "scan"] + extra_args, timeout=30)
        if proc.returncode != 0 or not proc.stdout.strip():
            return {"ok": False, "error": proc.stderr.strip() or f"exit_{proc.returncode}"}
        data = json.loads(proc.stdout)
        compact = json.dumps(data, ensure_ascii=False, separators=(",", ":"))
        capture_ms.append(float(data.get("capture_ms", 0)))
        ocr_ms.append(float(data.get("ocr_ms", 0)))
        ax_ms.append(float(data.get("ax_ms", 0)))
        total_ms.append(float(data.get("total_ms", 0)))
        elem_counts.append(float(data.get("element_count", 0)))
        json_bytes.append(float(len(compact.encode("utf-8"))))

    med_bytes = statistics.median(json_bytes) if json_bytes else 0.0
    return {
        "ok": True,
        "runs": n,
        "median_capture_ms": median_round(capture_ms),
        "median_ocr_ms": median_round(ocr_ms),
        "median_ax_ms": median_round(ax_ms),
        "median_total_ms": median_round(total_ms),
        "mean_total_ms": mean_round(total_ms),
        "median_elements": median_round(elem_counts, 0),
        "median_json_kb": round(med_bytes / 1024.0, 2),
        "approx_tokens": int(round(med_bytes / 4.0)),
    }


def jev_post(path: str, payload: Dict[str, Any], port: int = 18799, timeout: float = 30.0) -> Dict[str, Any]:
    req = urllib.request.Request(
        f"http://127.0.0.1:{port}{path}",
        data=json.dumps(payload).encode("utf-8"),
        headers={"Content-Type": "application/json"},
        method="POST",
    )
    with LOOPBACK_OPENER.open(req, timeout=timeout) as resp:
        return json.loads(resp.read().decode("utf-8"))


def bench_jev_probes() -> Dict[str, Any]:
    # Ensure starting from unloaded (0 MB)
    run_tmu_json(["jev", "unload"])
    time.sleep(0.4)
    h0 = run_tmu_json(["jev", "health"])
    initial_rss = h0.get("rss_mb", 0)

    # Cold wake on first choice call via turbo-mac-use binary
    t0 = time.perf_counter()
    cold_res = run_tmu_json([
        "jev", "choice",
        "--intent", "开始把文字转成语音",
        "--options", "字幕,文本朗读,转场,滤镜,导出",
    ], timeout=60)
    cold_wake_ms = round((time.perf_counter() - t0) * 1000.0, 1)

    h1 = run_tmu_json(["jev", "health"])
    active_rss = h1.get("rss_mb", 0)
    model_id = h1.get("model", "unknown")

    # Warm bilingual /choice probes
    choice_cases = [
        {
            "name": "cn_tts_button",
            "instruction": "开始把文字转成语音",
            "options": [
                {"id": "0", "label": "字幕"},
                {"id": "1", "label": "文本朗读"},
                {"id": "2", "label": "转场"},
                {"id": "3", "label": "滤镜"},
                {"id": "4", "label": "导出"},
            ],
            "expected": "1",
        },
        {
            "name": "cn_delete_confirm",
            "instruction": "点击确认永久删除",
            "options": [
                {"id": "0", "label": "取消"},
                {"id": "1", "label": "重命名"},
                {"id": "2", "label": "确认删除"},
                {"id": "3", "label": "移到废纸篓"},
            ],
            "expected": "2",
        },
        {
            "name": "en_save_dialog",
            "instruction": "Save the current file",
            "options": [
                {"id": "0", "label": "Don't Save"},
                {"id": "1", "label": "Cancel"},
                {"id": "2", "label": "Save"},
                {"id": "3", "label": "Revert"},
            ],
            "expected": "2",
        },
    ]

    choice_results = []
    for case in choice_cases:
        res = jev_post("/choice", {
            "state": "Dialog/Panel buttons",
            "instruction": case["instruction"],
            "options": case["options"],
            "allow_none": True,
        })
        choice_results.append({
            "case": case["name"],
            "ms": res.get("ms", 0),
            "confidence": res.get("confidence", 0),
            "correct": res.get("choice_id") == case["expected"],
        })

    # Safe refusal probe (DeixisBench-style absent target)
    refusal_res = jev_post("/choice", {
        "state": "App: FileManager",
        "instruction": "点击导出为4K HDR电影",
        "options": [
            {"id": "0", "label": "新建文件夹"},
            {"id": "1", "label": "重命名"},
            {"id": "2", "label": "显示简介"},
            {"id": "3", "label": "关闭窗口"},
        ],
        "allow_none": True,
    })
    refusal_probe = {
        "refused_none": refusal_res.get("choice_id") == "NONE",
        "choice_id": refusal_res.get("choice_id"),
        "confidence": refusal_res.get("confidence", 0),
        "ms": refusal_res.get("ms", 0),
    }

    # Warm /noul binary verification probes
    noul_cases = [
        {
            "name": "export_done_positive",
            "state": "弹窗提示：导出完成，文件已保存 (1.2 MB)。按钮：打开文件夹、关闭",
            "question": "导出是否已经完成？",
            "expected": True,
        },
        {
            "name": "export_progress_negative",
            "state": "进度条：正在导出 45%，预计剩余 12 秒，请稍候。按钮：取消",
            "question": "导出是否已经完成？",
            "expected": False,
        },
    ]
    noul_results = []
    for case in noul_cases:
        res = jev_post("/noul", {
            "state": case["state"],
            "question": case["question"],
        })
        noul_results.append({
            "case": case["name"],
            "ms": res.get("ms", 0),
            "answer": res.get("answer"),
            "prob_yes": res.get("prob_yes"),
            "correct": res.get("answer") == case["expected"],
        })

    # Unload back to 0 MB and verify
    run_tmu_json(["jev", "unload"])
    time.sleep(0.5)
    h2 = run_tmu_json(["jev", "health"])
    idle_rss_after = h2.get("rss_mb", 0)

    return {
        "ok": True,
        "model": model_id,
        "initial_rss_mb": initial_rss,
        "active_rss_mb": active_rss,
        "idle_rss_after_unload_mb": idle_rss_after,
        "cold_wake_total_ms": cold_wake_ms,
        "cold_first_choice_correct": cold_res.get("choice_id") == "1",
        "warm_choice_probes": choice_results,
        "safe_refusal_probe": refusal_probe,
        "warm_noul_probes": noul_results,
    }


def extract_all_text(scan: Optional[Dict[str, Any]]) -> str:
    if not scan:
        return ""
    return " ".join(str(el.get("text", "")) for el in scan.get("elements", []))


def find_calc_labels() -> Dict[str, str]:
    scan = run_tmu_json(["scan", "--front-window"])
    texts = [str(el.get("text", "")) for el in scan.get("elements", [])]
    mul = next((t for t in texts if t in ("乘", "Multiply", "×", "*")), "乘")
    eq = next((t for t in texts if t in ("等于", "Equals", "=")), "等于")
    return {"mul": mul, "eq": eq}


def run_batch(steps: List[Dict[str, Any]]) -> Dict[str, Any]:
    return run_tmu_json(["run", "--json", json.dumps(steps, ensure_ascii=False)], timeout=60)


def bench_calculator_workflows() -> Dict[str, Any]:
    # Activate Calculator first and inspect localized operator labels
    run_batch([{"op": "activate", "app": "Calculator"}, {"op": "sleep", "ms": 400}])
    labels = find_calc_labels()

    # Workflow 1A: Fast type + scan (5 steps, 0 MB JEV overhead)
    wf1a_steps = [
        {"op": "activate", "app": "Calculator"},
        {"op": "key", "key": "escape"},
        {"op": "type", "text": "37*89", "enter": True},
        {"op": "sleep", "ms": 150},
        {"op": "scan", "front_window": True},
    ]
    r1a = run_batch(wf1a_steps)
    txt1a = extract_all_text(r1a.get("final_scan"))
    wf1a = {
        "ok": r1a.get("ok", False),
        "verified": ("3,293" in txt1a or "3293" in txt1a),
        "total_ms": r1a.get("total_ms", 0),
        "completed": r1a.get("completed", 0),
        "total_steps": r1a.get("total_steps", len(wf1a_steps)),
        "jev_used": False,
    }

    # Workflow 1B: 8-step exact OCR/AX button clicks (No JEV)
    wf1b_steps = [
        {"op": "activate", "app": "Calculator"},
        {"op": "key", "key": "escape"},
        {"op": "click_text", "text": "1", "exact": True, "fallback_jev": False, "front_window": True},
        {"op": "click_text", "text": "2", "exact": True, "fallback_jev": False, "front_window": True},
        {"op": "click_text", "text": "3", "exact": True, "fallback_jev": False, "front_window": True},
        {"op": "click_text", "text": labels["mul"], "exact": True, "fallback_jev": False, "front_window": True},
        {"op": "click_text", "text": "4", "exact": True, "fallback_jev": False, "front_window": True},
        {"op": "click_text", "text": "5", "exact": True, "fallback_jev": False, "front_window": True},
        {"op": "click_text", "text": "6", "exact": True, "fallback_jev": False, "front_window": True},
        {"op": "click_text", "text": labels["eq"], "exact": True, "fallback_jev": False, "front_window": True},
        {"op": "sleep", "ms": 150},
        {"op": "scan", "front_window": True},
    ]
    r1b = run_batch(wf1b_steps)
    txt1b = extract_all_text(r1b.get("final_scan"))
    wf1b = {
        "ok": r1b.get("ok", False),
        "verified": ("56,088" in txt1b or "56088" in txt1b),
        "total_ms": r1b.get("total_ms", 0),
        "completed": r1b.get("completed", 0),
        "total_steps": r1b.get("total_steps", len(wf1b_steps)),
        "jev_used": False,
    }

    # Workflow 1C: Hybrid fuzzy semantic fallback (fast OCR/AX + auto-JEV on miss)
    # Seed non-zero input so Clear button is visible, then run fuzzy+exact hybrid batch
    run_batch([{"op": "type", "text": "9"}, {"op": "sleep", "ms": 100}])
    wf1c_steps = [
        {"op": "click_text", "text": "清除按钮", "front_window": True, "timeout_ms": 600},
        {"op": "click_text", "text": "1", "front_window": True},
        {"op": "click_text", "text": "2", "front_window": True},
        {"op": "click_text", "text": "乘号", "front_window": True, "timeout_ms": 600},
        {"op": "click_text", "text": "3", "front_window": True},
        {"op": "click_text", "text": labels["eq"], "front_window": True},
        {"op": "sleep", "ms": 150},
        {"op": "scan", "front_window": True},
    ]
    r1c = run_batch(wf1c_steps)
    txt1c = extract_all_text(r1c.get("final_scan"))
    routes = [
        {
            "op": s.get("op"),
            "ok": s.get("ok"),
            "ms": s.get("ms"),
            "route": "jev-fallback" if "jev" in str(s.get("detail", "")) else "fast-ocr-ax",
        }
        for s in r1c.get("steps", [])
    ]
    wf1c = {
        "ok": r1c.get("ok", False),
        "verified": ("36" in txt1c),
        "total_ms": r1c.get("total_ms", 0),
        "completed": r1c.get("completed", 0),
        "total_steps": r1c.get("total_steps", len(wf1c_steps)),
        "jev_used": any(r["route"] == "jev-fallback" for r in routes),
        "step_routes": routes,
    }

    return {
        "type_and_scan_5step": wf1a,
        "exact_ocr_ax_12step": wf1b,
        "hybrid_auto_jev_8step": wf1c,
    }


def main() -> int:
    if not BIN.exists():
        print(f"Binary not found: {BIN}. Run ./build.sh first.", file=sys.stderr)
        return 1

    results: Dict[str, Any] = {
        "benchmark_version": "1.0.0",
        "methodology": "Two-layer benchmark suite: Layer 1 (end-to-end real-world wall-clock workflows) & Layer 2 (isolated perception, payload, decision, and refusal probes)",
        "anonymized": True,
    }

    try:
        print("[1/5] Collecting anonymized system info...")
        results["system"] = get_system_info()

        print("[2/5] Running Layer 2A: Perception & Payload probes (N=5)...")
        tmu_full = bench_tmu_scan([], n=5)
        legacy = bench_legacy_screenshot_baseline(n=5, max_width=1280)
        ratio = (
            round(legacy["median_b64_kb"] / max(tmu_full["median_json_kb"], 0.01), 1)
            if (legacy.get("ok") and tmu_full.get("ok"))
            else 0.0
        )
        results["layer2_perception"] = {
            "turbo_mac_use_fullscreen": tmu_full,
            "legacy_screenshot_jpeg_b64": legacy,
            "payload_reduction_factor": ratio,
        }

        print("[3/5] Running Layer 1: Calculator end-to-end workflows (pure + hybrid)...")
        results["layer1_calculator"] = bench_calculator_workflows()

        # Also measure focused front-window scan while Calculator is open
        results["layer2_perception"]["turbo_mac_use_front_window"] = bench_tmu_scan(["--front-window"], n=5)

        print("[4/5] Running Layer 2B: Local MLX JEV probes (cold wake, choice, noul, safe refusal, unload)...")
        results["layer2_jev"] = bench_jev_probes()

        OUT_PATH.parent.mkdir(parents=True, exist_ok=True)
        OUT_PATH.write_text(json.dumps(results, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
        print(f"[5/5] Saved anonymized results to {OUT_PATH}")
        return 0
    finally:
        # Always leave desktop and RAM clean
        try:
            run_tmu_json(["jev", "unload"])
        except Exception:
            pass
        try:
            subprocess.run(
                ["osascript", "-e", 'tell application "Calculator" to quit'],
                capture_output=True,
                timeout=5,
            )
        except Exception:
            pass


if __name__ == "__main__":
    sys.exit(main())
