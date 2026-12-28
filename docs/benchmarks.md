# Benchmarks & Methodology

`turbo-mac-use` uses a **two-layer benchmark suite** to separate real-world end-to-end wall-clock speed (**Layer 1**) from isolated perception, payload, decision, and safe-refusal diagnostics (**Layer 2**).

All published data in this repository is strictly anonymized (no personal paths, usernames, account names, window titles, or personal screenshots).

<p align="center">
  <img src="../assets/benchmark-speed.svg" width="840" alt="Real-world macOS speed and payload benchmark chart" />
</p>

---

## Testbed

| Property | Value |
| --- | --- |
| Chip | Apple M5 |
| Memory | 16 GB Unified Memory |
| OS | macOS 27.3.1 |
| Display | 1470×956 logical @2x Retina |
| Capture Backend | `ScreenCaptureKit` |
| Local JEV Model | `mlx-community/Qwen2.5-1.5B-Instruct-4bit` |

Source artifact: [bench/results_m5_16gb.json](../bench/results_m5_16gb.json)

---

## Layer 1: End-to-End Real-World Workflows

| Workflow | Mode | Wall-Clock Time | Calls / Steps | Status |
| --- | --- | ---: | --- | --- |
| **2048 in Chrome** (20 continuous moves, isolated window) | `turbo-mac-use` Batch | **1,617 ms (1.62 s)** | 1 call / 20 moves | ✅ Verified (`20/20`, `Score 136`) |
| **2048 in Chrome** (same deterministic board) | Legacy Shot + PyAutoGUI (local only) | **7,850 ms (7.85 s)** | 20 shots + 20 keys | ⚠️ **`4.9×` slower local**, `1.46 MB` JPEG uploaded |
| **Finder Batch Rename** (5 PNGs via native Rename sheet) | `turbo-mac-use` Batch | **3,436 ms (3.44 s)** | 1 call / 11 steps | ✅ Disk verified (`trip-1..5.png`) |
| **Pro Video Editor** (35 steps: cold launch → draft → 300-char paste → voice → 52s TTS → export MP3) | `turbo-mac-use` Pure OCR/AX | **19.39 s** | 2 calls / 35 steps | ✅ Completed (`0 MB` extra RAM) |
| **Pro Video Editor** (35 steps, same workflow) | `turbo-mac-use` Hybrid + cold `wait_noul` | **22.18 s** | 2 calls / 35 steps | ✅ Completed (`p_yes=0.86`) |
| **Pro Video Editor** (same Mac) | Cloud VLM Agent (Window-Capture) | **Stalled >240 s** | 31 steps (aborted) | ❌ Hidden-window `ScreenCaptureKit` error |
| **Pro Video Editor** (same Mac) | Cloud Turn-by-Turn MCP Loop | **~660 s (~11 min)** | 15+ turns | ⚠️ Cloud round-trip bottleneck |

---

## Layer 2: Physical & Hardware Diagnostics

### 2A. Perception & Payload (N=5 warm median)

- **`turbo-mac-use` Full Screen**: `capture=82 ms`, `ocr=357 ms`, `ax=10 ms`, `total=499 ms`, `71` elements, **`6.85 KB` JSON** (~1,755 tokens).
- **`turbo-mac-use` Front Window**: `capture=100 ms`, `ocr=132 ms`, `ax=39 ms`, `total=336 ms`, `29` elements, **`2.80 KB` JSON** (~718 tokens).
- **Legacy `screencapture` + JPEG Q80 (1280px) + Base64**: `121.5 ms` local encode only, **`144.8 KB` base64** (**21.1× larger** than full-screen JSON).

### 2B. Local MLX JEV System One (`Qwen2.5-1.5B-Instruct-4bit`)

- **Memory**: `0 MB` idle before launch → `1,076.8 MB` active RSS → **`0 MB`** verified after `/unload` (or 180 s idle auto-exit).
- **Cold wake + first `/choice`**: `2,157.8 ms` (correct).
- **Warm `/choice` bilingual probes**: `3/3` correct in **`37–40 ms`** (`conf 0.9994–1.0000`).
- **Safe Refusal Probe (absent target)**: Model selected unrelated option `3` with `conf 0.638` (`38 ms`). Because `click_text` fallback enforces `min_conf >= 0.65`, `Runner.swift` still safely refuses to click.
- **Warm `/noul` binary verification**: `export_progress_negative` (`45%`) rejected strongly (`prob_yes=0.0018`, `33 ms`); terse `export_done_positive` was borderline (`prob_yes=0.4883`, `34 ms`), whereas full dialog context in Layer 1 scored `p_yes=0.86`.

---

## Reproducing

```bash
./build.sh
python3 bench/benchmark.py
```
