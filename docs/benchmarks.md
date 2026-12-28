# Head-to-Head Benchmarks & Methodology

All benchmarks were executed live on the **same Apple M5 Mac (16 GB unified memory, macOS 27.3.1, 1470×956 @2x Retina)** using official arm64 release binaries, with zero external API keys and zero personal data in any capture.

<p align="center">
  <img src="../assets/benchmark-speed.svg" width="840" alt="Head-to-head open-source macOS computer-use benchmark chart" />
</p>

Source artifact: [bench/results_m5_16gb.json](../bench/results_m5_16gb.json)

---

## Peer Binaries Tested

| Project | Version | Stars | Language | Binary Size |
| --- | --- | ---: | --- | ---: |
| [`turbo-mac-use`](../) | `v1.0.0` | — | Swift | **`0.49 MB`** (`499.1 KB`) |
| `vercel-labs/agent-desktop` | `v1.4.1` | `29.7k` | Rust | `4.7 MB` (`4,836.1 KB` incl. helper) |
| `lymvista/DeskDive` | `v0.5.2` | `6.8k` | Rust | `15.2 MB` (`15,155.6 KB`) |
| `openclaw/Peekaboo` | `v4.11.1` | `5.7k` | Swift | `38.1 MB` (`38,965.9 KB`) |

---

## Suite A: Native Finder Window Scan (N=5 Warm Median)

- **`vercel-labs/agent-desktop v1.4.1`** (`snapshot --app Finder -i`): **`155.8 ms`**, `52` elements, `8.36 KB` JSON *(fastest on pure-AX native apps)*
- **`turbo-mac-use v1.0.0`** (`scan --front-window`): **`421.5 ms`**, `58` elements, `10.49 KB` JSON *(includes full bilingual Apple Vision OCR)*
- **`openclaw/Peekaboo v4.11.1`** (`see --app Finder --json`): **`421.7 ms`**, `90` elements, `40.25 KB` JSON

---

## Suite B: Custom-Drawn HTML5 Canvas Grounding (12 Pixel-Only Buttons)

Zero DOM buttons, zero ARIA labels (mimics Metal/Qt/Canvas pro editors):
`New Project`, `Import Media`, `Text to Speech`, `Voice Style`, `Export MP3`, `Play`, `Split`, `Delete`, `Undo`, `Redo`, `Zoom In`, `Zoom Out`.

- **`turbo-mac-use v1.0.0`**: **`12/12` grounded** (`514.8 ms`, `4.98 KB` JSON) — real click on `"Export MP3"` verified **`EXPORTED ✓`** (`1,035.6 ms`).
- **`openclaw/Peekaboo v4.11.1`**: **`0/12` content buttons grounded** (`470.2 ms`, `17` chrome elements, `12.61 KB` JSON — requires external VQA model for pixel-only UI).
- **`vercel-labs/agent-desktop v1.4.1`**: **`0/12` content buttons grounded** (`2,238.1 ms`, `4` chrome elements, `1.46 KB` JSON — pure AX cannot see canvas pixels).

---

## Suite C: Real-Time 2048 (20 Continuous Moves + Readback)

Same deterministic starting board in an isolated Chrome app window (`440×560`). All three tools reached **`MOVES 20/20`, `SCORE 136`**:

- **`turbo-mac-use v1.0.0`**: `1,575 ms` (`1` call: `run --json` with 20 arrow steps + `scan --front-window`).
- **`vercel-labs/agent-desktop v1.4.1`**: `3,573 ms` (`21` calls: 20× `press <key> --headed` + `snapshot -i`) — `2.3×` slower.
- **`openclaw/Peekaboo v4.11.1`**: `4,815 ms` (`2` calls: `press <20 keys> --pid <pid> --foreground` + `see --pid <pid> --json`) — `3.1×` slower.

---

## Suite D: Finder Batch Rename (5 Photos, Disk Verified)

Both tools drive Finder's native Rename sheet (`IMG_4021..4025.png` → `trip-1..5.png`) and pass independent disk verification:

- **`turbo-mac-use v1.0.0`**: **`3,444 ms` (`3.44 s`)**, **`1` call** (`run --json`, 11 steps).
- **`openclaw/Peekaboo v4.11.1`**: **`6,067 ms` (`6.07 s`)**, **`9` calls** (`press cmd+a`, `menu click`, `see`, `set-value`, `see`, `set-value`, `see`, `click`, `see`) — **`1.8×` slower** and **`9×` more calls** because Peekaboo invalidates its snapshot after each mutation.

---

## Layer 2: Payload & Local MLX JEV Diagnostics

- **Full-screen structured JSON vs JPEG Base64**: `6.85 KB` JSON (`499 ms` median) vs `144.8 KB` JPEG Q80 Base64 (**`21.1×` smaller**).
- **Local MLX JEV (`Qwen2.5-1.5B-Instruct-4bit`)**: `0 MB` idle before/after unload → `1,076.8 MB` active RSS → `0 MB` after 180 s idle auto-exit; warm `/choice` **`37–40 ms`** (`3/3`); absent-target safe refusal probe scored `0.638` (`< 0.65` default threshold, safely blocked).
