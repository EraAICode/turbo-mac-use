# turbo-mac-use

[English](README.md) | [简体中文](README.zh-CN.md)

**Ultra-fast native Apple Silicon Swift macOS Computer Use engine (MCP + CLI) with hybrid Apple Vision OCR, bounded Accessibility Tree fusion, single-call batch execution, and an on-demand local MLX JEV decision model (`0 MB` idle RAM).**

Zero external API keys required for local perception, grounding, and action execution. Built to eliminate the two biggest bottlenecks of traditional Computer Use agents on macOS: **cloud turn-by-turn screenshot loops** and **per-window capture deadlocks on custom-drawn pro apps**.

---

## Highlights

- **Single-Call Batch Runner (`run_steps`)**: Execute 5–35+ GUI actions locally in **one** MCP or CLI call with zero cloud round-trips between steps.
- **Foreground Main Display Capture (`ScreenCaptureKit`)**: Captures the real foreground display with in-memory `CGImage.cropping(to:)`, avoiding hidden-window render deadlocks (`macOS is not rendering it`) common in custom-drawn video editors and Qt/Electron apps.
- **Apple Vision OCR + Bounded AX Fusion**: Runs multilingual OCR (`zh-Hans`, `en-US`, `zh-Hant`) on Apple Silicon Neural Engine alongside a bounded macOS Accessibility tree, returning compact numbered JSON elements with exact logical coordinates (~**21.1× smaller payload** than 1280px JPEG base64 screenshots).
- **Guarded Substring Bounding Boxes**: Uses `VNRecognizedText.boundingBox(for:)` with sanity checks so clicking a single word inside a merged OCR line hits the exact word coordinate rather than the line center.
- **Hybrid Fast-Path + On-Demand Local MLX JEV**:
  - Exact/literal OCR & AX lookups run **first** (`0 MB` extra RAM, ~160–210 ms/step).
  - Only when literal matching misses does `turbo-mac-use` automatically wake a local **MLX JEV System One** single-forward-pass decision server (`Qwen2.5-1.5B-Instruct-4bit`, logit softmax scoring with no autoregressive token decoding).
  - **180-second idle auto-unload**: The Python MLX server exits cleanly when idle, dropping RAM back to **0 MB**.
- **Zero API Keys & Zero Cloud Uploads**: All capture, OCR, input injection (`CGEvent`), and JEV inference run 100% locally on your Mac.

---

## Architecture

```mermaid
flowchart LR
    A["Cloud / Local Agent (System 2 Planner)"] -->|"1x MCP call: run_steps([...])"| B["turbo-mac-use (Native Swift Binary)"]
    subgraph Local["100% Local on Apple Silicon"]
        B --> C["ScreenCaptureKit + CGImage Crop"]
        C --> D["Apple Vision OCR (zh-Hans/en-US/zh-Hant) + Bounded AX"]
        D -->|"Literal hit (fast path, 0 MB extra RAM)"| E["CGEvent Input / Clipboard Paste"]
        D -->|"Literal miss (optional fallback)"| F["Loopback MLX JEV (Qwen2.5-1.5B-4bit)"]
        F -->|"Single-forward-pass /choice or /noul"| E
        F -.->|"180s idle watchdog"| G["Exit -> 0 MB RAM"]
    end
    E --> H["Compact JSON Result (optional JPEG on error)"]
    H --> A
```

See [docs/architecture.md](docs/architecture.md) for deep dives into coordinate mapping, tray-helper disambiguation (`liveFrontmostApp()`), proxy-bypass loopback `URLSession`, and single-forward-pass logit scoring.

---

## Benchmarks (OpenSkydive-Style Two-Layer Scorecard)

Testbed: **Apple M5, 16 GB unified memory, macOS 27.3.1, 1470×956 @2x Retina**.  
Raw anonymized JSON: [bench/results_m5_16gb.json](bench/results_m5_16gb.json) · Full methodology: [docs/benchmarks.md](docs/benchmarks.md).

### Layer 1: End-to-End Real-World Workflows (Wall-Clock Time)

| Workflow | Tool / Mode | Wall-Clock Time | Steps / Turns | Outcome & Notes |
| --- | --- | ---: | --- | --- |
| **Calculator** (button clicks, 12 steps) | **`turbo-mac-use` Pure OCR/AX** | **2.12 s** (`2,121 ms`) | 12 steps / **1 call** | ✅ Verified `56,088`, `0 MB` extra RAM |
| **Calculator** (fuzzy + exact hybrid, 8 steps) | **`turbo-mac-use` Hybrid Auto-JEV** | **5.61 s** (`5,611 ms`) | 8 steps / **1 call** | ✅ Verified `36` (includes cold JEV wake `3.23 s` on step 0) |
| **Calculator** (`25×4`) | OpenSkydive Built-in Agent (`Mars-2.0 Flare`) | **12.64 s** (~16 s w/ launch) | Cloud agent loop | ✅ Same-machine baseline |
| **Pro Video Editor** (35 steps: cold launch → new draft → paste 300-char script → select voice → TTS 52s audio → export MP3) | **`turbo-mac-use` Pure OCR/AX** | **19.39 s** | 35 steps / **2 calls** | ✅ Completed end-to-end, `0 MB` extra RAM |
| **Pro Video Editor** (35 steps, same workflow) | **`turbo-mac-use` Hybrid + cold `wait_noul`** | **22.18 s** | 35 steps / **2 calls** | ✅ Completed end-to-end (`wait_noul` `p_yes=0.86`, cold wake) |
| **Pro Video Editor** (same Mac, same app) | OpenSkydive Built-in Agent | **Stalled >4 min** | 31 steps (aborted) | ❌ Hidden-window `ScreenCaptureKit` error; burned 49/200 credits |
| **Pro Video Editor** (same Mac, same app) | OpenSkydive MCP step-by-step via cloud agent | **~11 min** | 15+ LLM turns | ⚠️ Dominated by 20–55 s cloud turn latency |

### Layer 2: Isolated Physical & Hardware Diagnostics

#### 2A. Perception & Payload Efficiency (N=5 warm runs)

| Method | Capture | OCR | AX | Total (median) | Elements | Payload (median) | Approx. Tokens |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| **`turbo-mac-use` Full Screen** | 82 ms | 357 ms | 10 ms | **499 ms** | 71 | **6.85 KB** JSON | ~1,755 |
| **`turbo-mac-use` Front Window** | 100 ms | 132 ms | 39 ms | **336 ms** | 29 | **2.80 KB** JSON | ~718 |
| Legacy `screencapture` + JPEG Q80 (1280px) + Base64 | — | — | — | 121.5 ms (local only) | — | **144.8 KB** base64 | Vision-encoded |

> **21.1× smaller payload** for full-screen structured UI state vs JPEG base64 (before even counting image-token billing and cloud VLM latency).

#### 2B. Local MLX JEV System One Probes (`Qwen2.5-1.5B-Instruct-4bit`)

| Metric / Probe | Result | Notes |
| --- | --- | --- |
| Idle RAM (before / after unload) | **`0 MB` / `0 MB`** | Auto-exits after 180 s idle or `POST /unload` |
| Active RAM (loaded in MLX) | `1,076.8 MB` | Unified memory, quantized 4-bit |
| Cold wake + first `/choice` | `2,157.8 ms` | Correct prediction (`true`) |
| Warm `/choice` (3 bilingual GUI cases) | **3/3 correct**, **`37–40 ms`** | Confidence `0.9994–1.0000` |
| Safe Refusal Probe (absent 4K HDR target) | `choice_id="3"`, conf **`0.638`** (`38 ms`) | Honest finding: 1.5B model did not emit `NONE` directly, **but `0.638 < 0.65` default `click_text` threshold**, so `Runner.swift` still safely refuses to click |
| Warm `/noul` (progress 45% negative) | ✅ `false` (`prob_yes=0.0018`, `33 ms`) | Strong rejection of in-progress state |
| Warm `/noul` (short done text positive) | ⚠️ `false` (`prob_yes=0.4883`, `34 ms`) | Borderline on terse synthetic text; works best on richer screen context (e.g. `p_yes=0.86` in full pro-app dialog) |

---

## Feature & Architecture Comparison Matrix

| Feature | **`turbo-mac-use`** | OpenSkydive | Peekaboo | `mcp-server-macos-use` | `macos-ui-automation-mcp` | Legacy PyAutoGUI / Screenshot MCP |
| --- | :---: | :---: | :---: | :---: | :---: | :---: |
| **License** | MIT | Open-source app/CLI | MIT | Open-source | Open-source | Varies |
| **Native Swift / macOS Binary** | ✅ Yes | App + runtime | ✅ Yes | ✅ Yes | Python / AX | Python |
| **Perception / Grounding** | **Vision OCR + Bounded AX + Optional JEV** | Window capture + VLM | AX + Annotated Shot + VQA | AX Tree | AX Tree | Screenshot pixels only |
| **Custom-Drawn Pro Apps (no AX tree)** | **✅ Foreground Display OCR** | ⚠️ Can stall on hidden windows | ⚠️ Relies on VQA/image | ❌ Limited | ❌ Limited | ⚠️ Slow cloud vision |
| **Single-Call Batch Execution** | **✅ `run_steps` (17 ops)** | Partial task delegation | Single tool calls | Single tool calls | Single tool calls | Single tool calls |
| **Local Decision Model (0 MB Idle)** | **✅ MLX JEV (auto-unload)** | Cloud/local VLM | Optional Ollama VQA | No | No | No |
| **API Key Required** | **❌ None** | Optional / credits | Optional (VQA) | No | No | Host LLM vision |
| **Payload Size per Scan** | **~2.8–6.9 KB JSON** | Image-based | Annotated PNG/JSON | AX JSON | AX JSON | **~145 KB base64 JPEG** |
| **MCP Support** | **✅ stdio** | ✅ | ✅ | ✅ | ✅ | ✅ |

---

## Quick Start

### 1. Prerequisites & Permissions

- Apple Silicon Mac (M1–M5) running macOS 13+ (tested on macOS 27.3.1)
- Swift toolchain (`xcode-select --install`)
- Python 3.10+ (optional, only if you want local MLX JEV fallback)
- Grant **macOS System Settings → Privacy & Security**:
  - **Accessibility** (for AX tree inspection and `CGEvent` input)
  - **Screen Recording** (for `ScreenCaptureKit` and Apple Vision OCR)

### 2. Build Native Binary

```bash
git clone https://github.com/EraAICode/turbo-mac-use.git
cd turbo-mac-use
./build.sh
./bin/turbo-mac-use doctor
```

### 3. Optional: Install Local MLX JEV Fallback

```bash
python3 -m venv jev/.venv
jev/.venv/bin/pip install --upgrade pip
jev/.venv/bin/pip install -r jev/requirements.txt
```

On first fallback call, `jev_server.py` automatically downloads `mlx-community/Qwen2.5-1.5B-Instruct-4bit` (~880 MB) to your Hugging Face cache and starts on `127.0.0.1:18799` (bypassing system proxies). After 180 s idle it exits cleanly (`0 MB` RAM).

### 4. Configure as an MCP Server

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

### 5. MCP Tools

| Tool | Purpose |
| --- | --- |
| `doctor` | Verify Accessibility & Screen Recording permissions and benchmark 1 live capture + OCR pass |
| `list_windows` | List visible on-screen windows with logical bounds and frontmost state |
| `scan_screen` | Return compact OCR + bounded AX elements (optional annotated JPEG screenshot) |
| `run_steps` | Execute an ordered batch of GUI steps locally in **one** call |
| `jev_decide` | Direct access to local MLX JEV (`health`, `unload`, `choice`, `noul`) |

### 6. CLI Examples

```bash
# Check permissions & speed
./bin/turbo-mac-use doctor

# Fast front-window OCR + AX scan
./bin/turbo-mac-use scan --front-window

# Execute a multi-step batch in one call
./bin/turbo-mac-use run --json '[
  {"op":"activate","app":"Calculator"},
  {"op":"key","key":"escape"},
  {"op":"click_text","text":"1","front_window":true},
  {"op":"click_text","text":"2","front_window":true},
  {"op":"scan","front_window":true}
]'

# Manage local JEV lifecycle
./bin/turbo-mac-use jev health
./bin/turbo-mac-use jev unload
```

### 7. Supported `run_steps` Ops (17)

`activate`, `wait_text`, `wait_gone`, `click_text`, `hover_text`, `smart_click`, `check_noul`, `wait_noul`, `click`, `hover`, `drag`, `scroll`, `type`, `paste`, `key`, `sleep`, `scan`

### 8. Environment Variables

| Variable | Default | Description |
| --- | --- | --- |
| `TURBO_JEV_MODEL` | `mlx-community/Qwen2.5-1.5B-Instruct-4bit` | Hugging Face / MLX model ID for local JEV |
| `TURBO_JEV_PORT` | `18799` | Loopback port for `jev_server.py` |
| `TURBO_JEV_IDLE_SECONDS` | `180` | Idle timeout before auto-exit (`0` disables auto-exit) |

---

## Reproducing Benchmarks

```bash
python3 bench/benchmark.py
```

Outputs anonymized aggregate metrics only to `bench/results_m5_16gb.json` and automatically unloads JEV (`0 MB`) and quits Calculator afterward.

## Safety Guidelines

Always ask for explicit user confirmation before executing irreversible actions (deleting files, sending messages/emails/comments, making payments, or changing system/security settings).

## License

[MIT](LICENSE) © 2026 EraAICode
