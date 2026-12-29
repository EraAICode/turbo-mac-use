# turbo-mac-use — Turbo Edition macOS Computer Use

[![Indexed on TensorBlock MCP Index](https://mcp-index.tensorblock.co/v1/servers/github-eraaicode-turbo-mac-use-6f064c51/badge.svg)](https://www.tensorblock.co/mcp/servers/github-eraaicode-turbo-mac-use-6f064c51)

[English](README.md) | [简体中文](README.zh-CN.md)

**Turbo Edition native Apple Silicon Swift macOS Computer Use engine (`499 KB` binary, MCP + CLI) with hybrid Apple Vision OCR, bounded Accessibility Tree fusion, single-call batch execution, and an on-demand local MLX JEV decision model (`0 MB` idle RAM).**

> ⚡ **Why Turbo Edition?** `499 KB` zero-dependency Swift binary · **1 MCP call** for multi-step batches (**0** cloud round-trips between steps) · Apple Vision ANE OCR (`12/12` on pixel-only Canvas) · optional MLX JEV with **`0 MB`** idle RAM.

Zero external API keys required. Head-to-head benchmarked on the same Apple M5 Mac against official arm64 releases of **`vercel-labs/agent-desktop` v1.4.1** (`29.7k ⭐`), **`openclaw/Peekaboo` v4.11.1** (`5.7k ⭐`), and **`lymvista/DeskDive` v0.5.2** (`6.8k ⭐`).

---

## Head-to-Head Live Demo (Real 1× Speed)

### 1. 3-Way Open-Source Comparison: Chrome 2048 (20 Continuous Moves + Readback)

Exact same deterministic board, official arm64 release binaries, **zero API keys**, and each tool's **fastest documented CLI command**. All three genuinely reach **`MOVES 20/20`, `SCORE 136`**:

- **`turbo-mac-use` v1.0.0** (Swift, `0.49 MB` bin): **`1.58 s`** (`1` call)
- **`vercel-labs/agent-desktop` v1.4.1** (`29.7k ⭐`, Rust, `4.7 MB` bin): **`3.57 s`** (`21` calls — `2.3×` slower)
- **`openclaw/Peekaboo` v4.11.1** (`5.7k ⭐`, Swift, `38 MB` bin): **`4.82 s`** (`2` calls — `3.1×` slower)

<p align="center">
  <img src="assets/demo-2048-3way.gif" width="900" alt="Head-to-head 1x live benchmark comparing turbo-mac-use (1.58s, 1 call) vs openclaw/Peekaboo v4.11.1 (4.82s, 2 calls) vs vercel-labs/agent-desktop v1.4.1 (3.57s, 21 calls) on 2048" />
</p>

### 2. Finder — Batch Rename 5 Photos (Side-by-Side 1× Speed)

Both tools drive Finder's native **Rename** sheet (`IMG_4021..4025.png` → `trip-1..5.png`) and independently verify all 5 renamed files on disk:

- **`turbo-mac-use` v1.0.0** (Swift, 1 batch call): **`3.44 s`** (`1` MCP call)
- **`openclaw/Peekaboo` v4.11.1** (`5.7k ⭐`, Swift, `see → act → see` loop): **`6.07 s`** (`9` CLI calls — **`1.8×` slower**, **`9×` more calls** because snapshots invalidate after each mutation)

<p align="center">
  <img src="assets/demo-finder-compare.gif" width="900" alt="Head-to-head 1x live comparison: turbo-mac-use (3.44s, 1 call) vs openclaw/Peekaboo v4.11.1 (6.07s, 9 calls) batch renaming 5 photos in Finder" />
</p>

### 3. Custom-Drawn Video Editor (Jianying Pro / CapCut CN) — 1-Call Batch (1× Real Speed)

A real-world 28-step UI workflow inside a heavily custom-drawn desktop video editor (create draft → drag text clip to timeline → paste 250-char script → open TTS tab → search & select voice → start TTS → open export modal → enter filename → confirm export), executed via **`1` `run_steps` MCP call** with **`0` cloud screenshots** and **`0 MB` JEV RAM** (redacted 1× recording, **`v1.0.2`**):

- **Pure MCP UI Automation Time (start → final confirm click)**: **`8.80 s`** (`1` MCP call, `28` UI steps, **100% OCR/AX fast path**)
  - **Phase 1 (`21` steps)**: **`7.15 s`** (create draft + drag text + paste 250 chars + search/select voice + start TTS)
  - **Phase 2 (`7` steps)**: **`1.65 s`** (open export modal + enter filename + **direct tight-region OCR click on Export in `162 ms`**, down from `8,062 ms` in `v1.0.1` — **`49.8×` faster**!)
- **Excluded App Wait Time** *(not MCP execution)*: App cloud TTS synthesis (`2.24 s`) + MP3 export encoding (`1.14 s`).

Anonymized timing receipt: [bench/video_editor_batch_m5.json](bench/video_editor_batch_m5.json).

<p align="center">
  <img src="assets/demo-video-editor-batch.gif" width="900" alt="Redacted 1x real-speed demo: turbo-mac-use v1.0.2 driving a custom-drawn video editor in 1 MCP call (8.80s pure MCP UI time, 100% OCR/AX, 0 MB JEV)" />
</p>

---

## Benchmarks vs. Top GitHub macOS Computer Use Projects

Testbed: **Apple M5, 16 GB unified memory, macOS 27.3.1, 1470×956 @2x Retina**.  
Anonymized raw JSON: [bench/results_m5_16gb.json](bench/results_m5_16gb.json) · Methodology: [docs/benchmarks.md](docs/benchmarks.md).

<p align="center">
  <img src="assets/benchmark-speed.svg" width="880" alt="Head-to-head open-source macOS benchmark chart comparing turbo-mac-use, agent-desktop, Peekaboo, and DeskDive" />
</p>

### Summary Scorecard (Same Machine, Official arm64 Releases)

| Metric | **`turbo-mac-use` v1.0.0** | `vercel-labs/agent-desktop` v1.4.1 | `openclaw/Peekaboo` v4.11.1 | `lymvista/DeskDive` v0.5.2 |
| --- | :---: | :---: | :---: | :---: |
| **Language / GitHub Stars** | Swift | Rust (`29.7k ⭐`) | Swift (`5.7k ⭐`) | Rust (`6.8k ⭐`) |
| **Binary Size (arm64)** | **`0.49 MB`** | `4.7 MB` (incl. helper) | `38 MB` | `15.2 MB` |
| **2048 (20 moves + readback)** | **`1.58 s` (1 call)** | `3.57 s` (21 calls) | `4.82 s` (2 calls) | — *(daemon/MCP)* |
| **Finder Batch Rename (5 photos, disk verified)** | **`3.44 s` (1 call)** | — *(no right-click sheet)* | `6.07 s` (9 calls) | — |
| **Custom-Drawn Canvas (12 pixel buttons)** | **`12/12 ✓`** (`515 ms`) | `0/12` (`2,238 ms`) | `0/12` (`470 ms`, needs VQA) | — *(vision model)* |
| **Click pixel-only `"Export MP3"`** | **`EXPORTED ✓` (`1.04 s`)** | ❌ Not in AX tree | ❌ Needs VQA | — |
| **Native Finder Scan (N=5 median)** | `421.5 ms` (`10.5 KB`) | **`155.8 ms`** (`8.4 KB`) | `421.7 ms` (`40.3 KB`) | — |
| **Single-Call Batch Execution** | **`✅ run_steps` (17 ops)** | ❌ Single CLI commands | ⚠️ Key sequences only | — |
| **On-Demand Local MLX JEV (0 MB Idle)** | **`✅ Qwen2.5-1.5B-4bit`** | ❌ None | Optional Ollama VQA | Optional local model |
| **Platforms** | macOS (Apple Silicon) | macOS / Win / Linux | macOS 15+ | macOS / Win / Linux |

> **Honest takeaway**: `vercel-labs/agent-desktop` is faster on **pure-AX native macOS windows** (`156 ms` vs `422 ms`) and is cross-platform. `turbo-mac-use` wins on **single-call multi-step batching** (`2.3–3.1×` faster on 2048), **custom-drawn Canvas/Metal/Pro-App grounding** (`12/12` vs `0/12` with zero API key), **binary footprint** (`0.49 MB`, **9.6–78× smaller**), and **on-demand local MLX JEV** (`0 MB` idle RAM).

---

## Architecture

<p align="center">
  <img src="assets/architecture.svg" width="880" alt="turbo-mac-use architecture diagram" />
</p>

- **Single-Call Batch Runner (`run_steps`)**: Execute 5–35+ GUI actions locally in **one** MCP or CLI call with zero cloud round-trips between steps.
- **Foreground Main Display Capture (`ScreenCaptureKit`)**: Captures the real foreground display with in-memory `CGImage.cropping(to:)`, avoiding hidden-window deadlocks on custom-drawn video editors and Qt/Electron apps.
- **Apple Vision OCR + Bounded AX Fusion**: Runs multilingual OCR (`zh-Hans`, `en-US`, `zh-Hant`) on Apple Silicon Neural Engine alongside a bounded macOS Accessibility tree (~**21.1× smaller payload** than 1280px JPEG base64 screenshots).
- **Hybrid Fast-Path + On-Demand Local MLX JEV**:
  - Literal OCR/AX lookups run **first** (`0 MB` extra RAM, ~160–210 ms/step).
  - On miss only, wakes local **MLX JEV System One** (`Qwen2.5-1.5B-Instruct-4bit`, `37–40 ms` warm single-forward logit scoring, **`0.65` safe-refusal confidence threshold**).
  - **180-second idle auto-unload**: Exits cleanly when idle, dropping RAM back to **`0 MB`**.
- **Built-in MCP Server `instructions`**: Advertises batch-first `run_steps`, local OCR/AX + MLX JEV resolution before cloud screenshots, and clean-subagent delegation hints for long conversations directly in the MCP `initialize` handshake.

See [docs/architecture.md](docs/architecture.md) and [docs/benchmarks.md](docs/benchmarks.md) for full details.

---

## Quick Start

### Option A: Prebuilt `v1.0.2` Binary (Apple Silicon, fastest)

```bash
curl -fsSL https://github.com/EraAICode/turbo-mac-use/releases/download/v1.0.2/turbo-mac-use-v1.0.2-macos-arm64.tar.gz -o turbo-mac-use.tar.gz
tar -xzf turbo-mac-use.tar.gz
xattr -dr com.apple.quarantine turbo-mac-use-v1.0.2-macos-arm64
./turbo-mac-use-v1.0.2-macos-arm64/bin/turbo-mac-use doctor
```

### Option B: Build from Source

```bash
git clone https://github.com/EraAICode/turbo-mac-use.git
cd turbo-mac-use
./build.sh
./bin/turbo-mac-use doctor
```

Grant **Accessibility** and **Screen Recording** under *System Settings → Privacy & Security*.

Optional local MLX JEV fallback:

```bash
python3 -m venv jev/.venv
jev/.venv/bin/pip install --upgrade pip
jev/.venv/bin/pip install -r jev/requirements.txt
```

MCP configuration (`mcp_config.json` / Claude Desktop / Cursor):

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

### Supported `run_steps` Ops (17)

`activate`, `wait_text`, `wait_gone`, `click_text`, `hover_text`, `smart_click`, `check_noul`, `wait_noul`, `click`, `hover`, `drag`, `scroll`, `type`, `paste`, `key`, `sleep`, `scan`

## Safety Guidelines

Always ask for explicit user confirmation before executing irreversible actions (deleting files, sending messages/emails/comments, making payments, or changing system/security settings).

## License

[MIT](LICENSE) © 2026 EraAICode
