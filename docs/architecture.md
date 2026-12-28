# Architecture & Engineering Principles

`turbo-mac-use` is designed around a **Dual-System** architecture tailored for Apple Silicon macOS:

- **System 2 (Cloud or Local LLM Planner)**: Understands the user's goal, decomposes the workflow, and emits a compact JSON batch of steps (`run_steps`).
- **System 1 (Local Native Swift Engine + On-Demand MLX JEV)**: Executes perception, coordinate grounding, input injection, and short semantic decisions entirely on the Mac with zero cloud round-trips between steps.

---

## 1. Foreground Display Capture (Avoiding Hidden-Window Deadlocks)

Many custom-drawn macOS apps (video editors, Qt/Electron apps, game engines) expose helper or offscreen windows alongside the visible window. Per-window `ScreenCaptureKit` capture (`SCScreenshotManager` targeting a specific `SCWindow`) frequently fails with render errors such as `window could not be captured: macOS is not rendering it`.

`turbo-mac-use` solves this in `Sources/Capture.swift`:
1. Captures the **real foreground main display** (`CGMainDisplayID()`).
2. When `region` or `front_window: true` is requested, crops in memory via `CGImage.cropping(to:)` after scaling logical bounds by the backing Retina scale (`2.0`). This eliminates macOS `sourceRect` coordinate offset quirks observed on modern macOS releases.
3. Falls back cleanly to `/usr/bin/screencapture -x` if `ScreenCaptureKit` is unavailable.

---

## 2. Apple Vision OCR + Guarded Substring Boxes + Bounded AX Fusion

In `Sources/OCRAndAX.swift`:
- **Multilingual OCR**: Runs `VNRecognizeTextRequest` with `["zh-Hans", "en-US", "zh-Hant"]` directly on Apple Silicon Neural Engine.
- **Guarded Substring Coordinates**: When searching for a word inside a merged OCR line (e.g., clicking one menu label inside a horizontal toolbar line), `candidate.boundingBox(for: range)` computes the exact sub-box. Sanity checks guard against inverted or degenerate boxes so clicks never drift to `(0, 0)` or a background window.
- **Bounded Accessibility Tree**: Walks the focused application's `AXUIElement` tree with bounded depth/node count to capture interactive roles (`AXButton`, `AXMenuItem`, `AXTextField`, `AXTab`, etc.) without stalling on massive Electron DOMs.
- **Live Frontmost Disambiguation (`liveFrontmostApp()`)**: CLI/MCP processes without an active RunLoop can cache stale `NSWorkspace.shared.frontmostApplication` values, and apps with tray helpers can share the same bundle ID. `turbo-mac-use` queries `AXUIElementCreateSystemWide` + `kAXFocusedApplicationAttribute` and prioritizes `activationPolicy == .regular`.

---

## 3. Single-Call Batch Execution & Hybrid Routing

In `Sources/Runner.swift`, `runBatch` executes 17 step ops locally:

```text
activate, wait_text, wait_gone, click_text, hover_text, smart_click,
check_noul, wait_noul, click, hover, drag, scroll, type, paste, key, sleep, scan
```

For `click_text` (when `exact != true`) and `smart_click`, the engine uses **hybrid routing**:
1. **Fast Path (0 MB JEV overhead)**: Checks literal Apple Vision OCR + AX elements first (scoped to `front_window` when set). Hits typically complete in **160–210 ms**.
2. **Automatic JEV Fallback (on miss only)**: Pre-filters up to 25 ranked UI candidates (`selectCandidatesForJev`) and wakes the local MLX JEV server to pick the closest semantic match.
3. **Confidence Gate**: `click_text` fallback enforces `min_conf = 0.65` (`smart_click` uses `0.55`). If the model outputs `NONE` or falls below the threshold, execution aborts safely with an optional annotated JPEG screenshot (`failure_scan`) returned to the planner.

---

## 4. On-Demand Local MLX JEV (`jev/jev_server.py`)

Unlike autoregressive LLM calls that decode tokens sequentially, `jev_server.py` performs a **single forward pass** on `mlx-community/Qwen2.5-1.5B-Instruct-4bit`:

1. Formats the context, instruction, and labeled options (`A`, `B`, ..., `0: NONE`) or binary question (`Y` / `N`).
2. Reads the logits at the final prompt position: `logits[0, -1, candidate_token_ids]`.
3. Computes normalized probabilities with `mx.softmax(..., axis=-1)` directly on Apple Silicon GPU/unified memory.
4. Returns structured JSON (`choice_id`, `confidence`, `top3`, or `answer`, `prob_yes`, `prob_no`) in **~33–40 ms** warm.

### Zero-Footprint Idle Memory & Proxy Bypass
- **Idle Watchdog**: A background daemon thread monitors `last_activity`. Once idle for `--idle-seconds` (default `180`), the server calls `os._exit(0)`, releasing 100% of unified memory back to macOS (**`0 MB` RSS**).
- **Proxy-Bypass Loopback**: Both `Sources/JevClient.swift` (`URLSessionConfiguration.ephemeral` with `connectionProxyDictionary = [:]`) and `bench/benchmark.py` (`urllib.request.ProxyHandler({})`) explicitly bypass macOS system HTTP/SOCKS proxies when communicating with `127.0.0.1`.
