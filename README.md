# turbo-mac-use

[English](README.md) | [简体中文](README.zh-CN.md)

**Ultra-fast native Apple Silicon Swift macOS Computer Use engine (MCP + CLI) with hybrid Apple Vision OCR, bounded Accessibility Tree fusion, single-call batch execution, and an on-demand local MLX JEV decision model (`0 MB` idle RAM).**

Zero external API keys required for local perception, grounding, and action execution. Built to eliminate the two biggest bottlenecks of traditional Computer Use agents on macOS: **cloud turn-by-turn screenshot loops** and **per-window capture deadlocks on custom-drawn pro apps**.

---

## Live Demos (Real 1× Speed)

### 1. Chrome 2048 — 20 Continuous Moves (Side-by-Side 1× Speed)

Same deterministic board in an isolated Chrome app window. Left: `turbo-mac-use` executes all 20 moves + OCR verification in **1 single batch (`1.62 s`, `~3.2 KB JSON`, `0 MB` extra RAM)**. Right: Legacy `screencapture` + JPEG Base64 + `PyAutoGUI` loop takes **`7.85 s` local only** (**`4.9×` slower** even before adding ~40–100 s of cloud VLM turn latency) and uploads **`1.46 MB`** of base64 images.

<p align="center">
  <img src="assets/demo-2048-compare.gif" width="840" alt="Real 1x speed comparison: turbo-mac-use completes 20 moves in 2048 in 1.62s vs legacy screenshot PyAutoGUI loop 7.85s local and 1.46MB JPEG uploaded" />
</p>

### 2. Finder — Batch Rename 5 Photos via Native Rename Sheet (1× Speed)

Opens Finder's native **Rename** sheet in **1 single MCP call** (`11` steps), replaces `IMG_402` → `trip-` across `IMG_4021..4025.png`, and independently verifies all 5 renamed files on disk (`trip-1.png` .. `trip-5.png`) in **`3.44 s`**.

<p align="center">
  <img src="assets/demo-finder-rename.gif" width="840" alt="Real 1x speed demo: turbo-mac-use batch renames 5 photos in Finder from IMG_4021..4025.png to trip-1..5.png in 3.44s" />
</p>

---

## Architecture

<p align="center">
  <img src="assets/architecture.svg" width="880" alt="turbo-mac-use architecture diagram: System 2 planner sends 1x MCP batch to native Swift engine with ScreenCaptureKit, Apple Vision OCR + AX, green fast path, purple on-demand MLX JEV fallback with 180s auto-unload to 0 MB RAM" />
</p>

- **Single-Call Batch Runner (`run_steps`)**: Execute 5–35+ GUI actions locally in **one** MCP or CLI call with zero cloud round-trips between steps.
- **Foreground Main Display Capture (`ScreenCaptureKit`)**: Captures the real foreground display with in-memory `CGImage.cropping(to:)`, avoiding hidden-window render deadlocks (`macOS is not rendering it`) common in custom-drawn video editors and Qt/Electron apps.
- **Apple Vision OCR + Bounded AX Fusion**: Runs multilingual OCR (`zh-Hans`, `en-US`, `zh-Hant`) on Apple Silicon Neural Engine alongside a bounded macOS Accessibility tree (~**21.1× smaller payload** than 1280px JPEG base64 screenshots).
- **Hybrid Fast-Path + On-Demand Local MLX JEV**:
  - Exact/literal OCR & AX lookups run **first** (`0 MB` extra RAM, ~160–210 ms/step).
  - Only when literal matching misses does `turbo-mac-use` wake a local **MLX JEV System One** single-forward-pass decision server (`Qwen2.5-1.5B-Instruct-4bit`, `37–40 ms` warm).
  - **180-second idle auto-unload**: Exits cleanly when idle, dropping RAM back to **`0 MB`**.

See [docs/architecture.md](docs/architecture.md) for deep dives into coordinate mapping, tray-helper disambiguation (`liveFrontmostApp()`), proxy-bypass loopback `URLSession`, and single-forward-pass logit scoring.

---

## Benchmarks & Speed Comparison

Testbed: **Apple M5, 16 GB unified memory, macOS 27.3.1, 1470×956 @2x Retina**.  
Anonymized raw JSON: [bench/results_m5_16gb.json](bench/results_m5_16gb.json) · Full methodology: [docs/benchmarks.md](docs/benchmarks.md).

<p align="center">
  <img src="assets/benchmark-speed.svg" width="880" alt="Real-world macOS speed and payload benchmark chart comparing turbo-mac-use against cloud VLM agents and legacy screenshot MCP" />
</p>

### Layer 1: End-to-End Real-World Workflows (Wall-Clock Time)

| Workflow | Tool / Mode | Wall-Clock Time | Steps / Calls | Verification & Notes |
| --- | --- | ---: | --- | --- |
| **2048 in Chrome** (20 continuous moves, live board) | **`turbo-mac-use` Batch** | **1.62 s** (`1,617 ms`) | 20 moves / **1 call** | ✅ `20/20`, `Score 136`, `~3.2 KB` JSON, `0 MB` extra RAM |
| **2048 in Chrome** (same board, same Mac) | Legacy Shot + PyAutoGUI (local only) | **7.85 s** (`7,850 ms`) | 20 shots + 20 keys | ⚠️ **`4.9×` slower local**, `1.46 MB` JPEG uploaded (+40–100 s cloud VLM) |
| **Finder Batch Rename** (5 photos via native Rename sheet) | **`turbo-mac-use` Batch** | **3.44 s** (`3,436 ms`) | 11 steps / **1 call** | ✅ Disk verified: `trip-1.png` .. `trip-5.png` |
| **Pro Video Editor** (35 steps: cold launch → draft → 300-char script → voice → 52s TTS → export MP3) | **`turbo-mac-use` Pure OCR/AX** | **19.39 s** | 35 steps / **2 calls** | ✅ Completed end-to-end, `0 MB` extra RAM |
| **Pro Video Editor** (35 steps, same workflow) | **`turbo-mac-use` Hybrid + cold `wait_noul`** | **22.18 s** | 35 steps / **2 calls** | ✅ Completed end-to-end (`wait_noul` `p_yes=0.86`, cold wake) |
| **Pro Video Editor** (same Mac, same app) | Cloud VLM Agent (Window-Capture) | **Stalled >240 s** | 31 steps (aborted) | ❌ Hidden-window `ScreenCaptureKit` error |
| **Pro Video Editor** (same Mac, same app) | Cloud Turn-by-Turn MCP Loop | **~660 s (~11 min)** | 15+ LLM turns | ⚠️ Dominated by 20–55 s cloud turn latency |

### Layer 2: Isolated Physical & Hardware Diagnostics

#### 2A. Perception & Payload Efficiency (N=5 warm runs)

| Method | Capture | OCR | AX | Total (median) | Elements | Payload (median) | Approx. Tokens |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| **`turbo-mac-use` Full Screen** | 82 ms | 357 ms | 10 ms | **499 ms** | 71 | **6.85 KB** JSON | ~1,755 |
| **`turbo-mac-use` Front Window** | 100 ms | 132 ms | 39 ms | **336 ms** | 29 | **2.80 KB** JSON | ~718 |
| Legacy `screencapture` + JPEG Q80 (1280px) + Base64 | — | — | — | 121.5 ms (local only) | — | **144.8 KB** base64 | Vision-encoded |

#### 2B. Local MLX JEV System One Probes (`Qwen2.5-1.5B-Instruct-4bit`)

| Metric / Probe | Result | Notes |
| --- | --- | --- |
| Idle RAM (before / after unload) | **`0 MB` / `0 MB`** | Auto-exits after 180 s idle or `POST /unload` |
| Active RAM (loaded in MLX) | `1,076.8 MB` | Unified memory, quantized 4-bit |
| Cold wake + first `/choice` | `2,157.8 ms` | Correct prediction (`true`) |
| Warm `/choice` (3 bilingual GUI cases) | **3/3 correct**, **`37–40 ms`** | Confidence `0.9994–1.0000` |
| Safe Refusal Probe (absent 4K HDR target) | `choice_id="3"`, conf **`0.638`** (`38 ms`) | Honest finding: 1.5B model did not emit `NONE` directly, **but `0.638 < 0.65` default `click_text` threshold**, so `Runner.swift` safely refuses to click |
| Warm `/noul` (progress 45% negative) | ✅ `false` (`prob_yes=0.0018`, `33 ms`) | Strong rejection of in-progress state |
| Warm `/noul` (short done text positive) | ⚠️ `false` (`prob_yes=0.4883`, `34 ms`) | Borderline on terse synthetic text; works best with full dialog context (`p_yes=0.86` in pro editor) |

---

## Feature & Architecture Comparison Matrix

| Feature | **`turbo-mac-use`** | Cloud VLM Agents (Window-Capture) | Peekaboo | `mcp-server-macos-use` | `macos-ui-automation-mcp` | Legacy PyAutoGUI / Screenshot MCP |
| --- | :---: | :---: | :---: | :---: | :---: | :---: |
| **Native Swift / macOS Binary** | ✅ Yes | App + runtime | ✅ Yes | ✅ Yes | Python / AX | Python |
| **Perception / Grounding** | **Vision OCR + Bounded AX + Optional JEV** | Window capture + VLM | AX + Annotated Shot + VQA | AX Tree | AX Tree | Screenshot pixels only |
| **Custom-Drawn Pro Apps (no AX tree)** | **✅ Foreground Display OCR** | ⚠️ Hidden-window errors | ⚠️ Relies on VQA/image | ❌ Limited | ❌ Limited | ⚠️ Slow cloud vision |
| **Single-Call Batch Execution** | **✅ `run_steps` (17 ops)** | Partial delegation | Single tool calls | Single tool calls | Single tool calls | Single tool calls |
| **Local Decision Model (0 MB Idle)** | **✅ MLX JEV (auto-unload)** | Cloud / local VLM | Optional Ollama VQA | No | No | No |
| **API Key Required** | **❌ None** | Optional / credits | Optional (VQA) | No | No | Host LLM vision |
| **Payload Size per Scan** | **~2.8–6.9 KB JSON** | Image-based | Annotated PNG/JSON | AX JSON | AX JSON | **~145 KB base64 JPEG** |
| **MCP Support** | **✅ stdio** | ✅ | ✅ | ✅ | ✅ | ✅ |

---

## Quick Start

### 1. Build Native Binary

```bash
git clone https://github.com/EraAICode/turbo-mac-use.git
cd turbo-mac-use
./build.sh
./bin/turbo-mac-use doctor
```

Grant **Accessibility** and **Screen Recording** under *System Settings → Privacy & Security*.

### 2. Optional: Local MLX JEV Fallback

```bash
python3 -m venv jev/.venv
jev/.venv/bin/pip install --upgrade pip
jev/.venv/bin/pip install -r jev/requirements.txt
```

On first fallback call, `jev_server.py` automatically downloads `mlx-community/Qwen2.5-1.5B-Instruct-4bit` (~880 MB) and serves `127.0.0.1:18799` (bypassing system proxies). After 180 s idle it exits cleanly (`0 MB` RAM).

### 3. MCP Configuration

Add to Antigravity (`~/.gemini/config/mcp_config.json`), Claude Desktop, or Cursor:

```json
{
  "mcpServers": {
    "turbo-mac-use": {
      "command": "/path/to/turbo-mac-use/bin/turbo-mac-use",
      "args": ["--mcp"]
    }
  }
}
```

### 4. MCP Tools

| Tool | Purpose |
| --- | --- |
| `doctor` | Verify Accessibility & Screen Recording permissions and benchmark 1 live capture + OCR pass |
| `list_windows` | List visible on-screen windows with logical bounds and frontmost state |
| `scan_screen` | Return compact OCR + bounded AX elements (optional annotated JPEG screenshot) |
| `run_steps` | Execute an ordered batch of GUI steps locally in **one** call |
| `jev_decide` | Direct access to local MLX JEV (`health`, `unload`, `choice`, `noul`) |

### 5. Supported `run_steps` Ops (17)

`activate`, `wait_text`, `wait_gone`, `click_text`, `hover_text`, `smart_click`, `check_noul`, `wait_noul`, `click`, `hover`, `drag`, `scroll`, `type`, `paste`, `key`, `sleep`, `scan`

### 6. Environment Variables

| Variable | Default | Description |
| --- | --- | --- |
| `TURBO_JEV_MODEL` | `mlx-community/Qwen2.5-1.5B-Instruct-4bit` | Hugging Face / MLX model ID for local JEV |
| `TURBO_JEV_PORT` | `18799` | Loopback port for `jev_server.py` |
| `TURBO_JEV_IDLE_SECONDS` | `180` | Idle timeout before auto-exit (`0` disables auto-exit) |

## Reproducing Diagnostics

```bash
python3 bench/benchmark.py
```

## Safety Guidelines

Always ask for explicit user confirmation before executing irreversible actions (deleting files, sending messages/emails/comments, making payments, or changing system/security settings).

## License

[MIT](LICENSE) © 2026 EraAICode
