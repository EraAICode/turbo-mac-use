# Benchmarks & Methodology

`turbo-mac-use` adopts an **OpenSkydive-style two-layer benchmark scorecard** to separate end-to-end human-perceived wall-clock speed (**Layer 1**) from isolated perception, payload, and decision diagnostics (**Layer 2**).

All published data in this repository is strictly anonymized (no personal paths, usernames, account names, window titles, or screenshots).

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

| Workflow | Mode | Wall-Clock Time | Calls / Turns | Status |
| --- | --- | ---: | --- | --- |
| Calculator (12-step exact button clicks: `123×456=56,088`) | `turbo-mac-use` Pure OCR/AX | **2,121 ms (2.12 s)** | 1 call | ✅ Verified |
| Calculator (8-step mixed fuzzy + exact: `清除按钮`, `1`, `2`, `乘号`, `3`, `等于`) | `turbo-mac-use` Hybrid Auto-JEV | **5,611 ms (5.61 s)** | 1 call | ✅ Verified (`36`, includes cold JEV wake `3,230 ms`) |
| Calculator (`25×4`) | OpenSkydive Built-in Agent (`Mars-2.0 Flare`) | **12,636 ms (12.64 s)** (~16 s wall) | Cloud agent | ✅ Completed |
| Pro Video Editor (35 steps: cold launch → draft → 300-char paste → voice → TTS → MP3 export) | `turbo-mac-use` Pure OCR/AX | **19.39 s** | 2 calls | ✅ Completed (`0 MB` extra RAM) |
| Pro Video Editor (35 steps, same workflow) | `turbo-mac-use` Hybrid + cold `wait_noul` | **22.18 s** | 2 calls | ✅ Completed (`p_yes=0.86`) |
| Pro Video Editor (same Mac) | OpenSkydive Built-in Agent | **Stalled >4 min** | 31 steps | ❌ Hidden-window `ScreenCaptureKit` error |
| Pro Video Editor (same Mac) | OpenSkydive MCP step-by-step via cloud agent | **~11 min** | 15+ turns | ⚠️ Cloud round-trip bottleneck |

### Breakdown of Hybrid Auto-JEV 8-Step Calculator Run

| Step | Op | Route | Latency |
| --- | --- | --- | ---: |
| 0 | `click_text "清除按钮"` | `jev-fallback` (cold wake) | 3,230 ms |
| 1 | `click_text "1"` | `fast-ocr-ax` | 207 ms |
| 2 | `click_text "2"` | `fast-ocr-ax` | 167 ms |
| 3 | `click_text "乘号"` | `jev-fallback` (warm) | 1,309 ms |
| 4 | `click_text "3"` | `fast-ocr-ax` | 182 ms |
| 5 | `click_text "等于"` | `fast-ocr-ax` | 193 ms |
| 6 | `sleep 150` | local | 163 ms |
| 7 | `scan --front-window` | local | 160 ms |

---

## Layer 2: Physical & Hardware Diagnostics

### 2A. Perception & Payload (N=5 warm median)

- **`turbo-mac-use` Full Screen**: `capture=82 ms`, `ocr=357 ms`, `ax=10 ms`, `total=499 ms`, `71` elements, **`6.85 KB` JSON** (~1,755 tokens).
- **`turbo-mac-use` Front Window**: `capture=100 ms`, `ocr=132 ms`, `ax=39 ms`, `total=336 ms`, `29` elements, **`2.80 KB` JSON** (~718 tokens).
- **Legacy `screencapture` + JPEG Q80 (1280px) + Base64**: `121.5 ms` local encode only, **`144.8 KB` base64** (**21.1× larger** than full-screen JSON).

### 2B. Local MLX JEV System One (`Qwen2.5-1.5B-Instruct-4bit`)

- **Memory**: `0 MB` idle before launch → `1,076.8 MB` active RSS → **`0 MB`** verified after `/unload` (or 180 s idle auto-exit).
- **Cold wake + first `/choice`**: `2,157.8 ms` (correct).
- **Warm `/choice` bilingual probes**:
  - `cn_tts_button` (`开始把文字转成语音` → `文本朗读`): `40 ms`, conf `1.0000` ✅
  - `cn_delete_confirm` (`点击确认永久删除` → `确认删除`): `40 ms`, conf `0.9994` ✅
  - `en_save_dialog` (`Save the current file` → `Save`): `37 ms`, conf `1.0000` ✅
- **Safe Refusal Probe (DeixisBench-style absent target)**:
  - Model selected unrelated option `3` with conf `0.638` (`38 ms`). Because `click_text` fallback requires `min_conf >= 0.65`, `Runner.swift` still safely refuses to execute the click.
- **Warm `/noul` binary verification**:
  - `export_progress_negative` (`正在导出 45%`): `33 ms`, `answer=false`, `prob_yes=0.0018` ✅
  - `export_done_positive` (short synthetic string `导出完成，文件已保存`): `34 ms`, `answer=false`, `prob_yes=0.4883` ⚠️ (note: in full pro-app dialog context during Layer 1, `wait_noul` scored `p_yes=0.86`).

---

## Reproducing

```bash
./build.sh
python3 bench/benchmark.py
```

The benchmark script verifies live permissions, runs Layer 1 and Layer 2 probes, writes anonymized results to `bench/results_m5_16gb.json`, unloads JEV back to `0 MB`, and quits Calculator automatically.
