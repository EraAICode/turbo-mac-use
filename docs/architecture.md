# Architecture & Engineering Principles

<p align="center">
  <img src="../assets/architecture.svg" width="840" alt="turbo-mac-use architecture diagram" />
</p>

`turbo-mac-use` is designed around a **Dual-System** architecture tailored for Apple Silicon macOS:

- **System 2 (Cloud or Local LLM Planner)**: Understands the user's goal, decomposes the workflow, and emits a compact JSON batch of steps (`run_steps`).
- **System 1 (Local Native Swift Engine + On-Demand MLX JEV)**: Executes perception, coordinate grounding, input injection, and short semantic decisions entirely on the Mac with zero cloud round-trips between steps.

---

## 1. Foreground Display Capture (Avoiding Hidden-Window Deadlocks)

Many custom-drawn macOS apps (video editors, Qt/Electron apps, game engines) expose helper or offscreen windows alongside the visible window. Per-window `ScreenCaptureKit` capture targeting a specific `SCWindow` frequently fails with render errors such as `window could not be captured: macOS is not rendering it`.

`turbo-mac-use` solves this in `Sources/Capture.swift`:
1. Captures the **real foreground main display** (`CGMainDisplayID()`).
2. When `region` or `front_window: true` is requested, crops in memory via `CGImage.cropping(to:)` after scaling logical bounds by the backing Retina scale (`2.0`).
3. Falls back cleanly to `/usr/bin/screencapture -x` if `ScreenCaptureKit` is unavailable.

---

## 2. Apple Vision OCR + Guarded Substring Boxes + Bounded AX Fusion

In `Sources/OCRAndAX.swift`:
- **Multilingual OCR**: Runs `VNRecognizeTextRequest` with `["zh-Hans", "en-US", "zh-Hant"]` directly on Apple Silicon Neural Engine.
- **Guarded Substring Coordinates**: Uses `candidate.boundingBox(for: range)` with sanity checks so clicking a word inside a merged OCR line hits the exact word coordinate rather than drifting.
- **Bounded Accessibility Tree**: Walks the focused application's `AXUIElement` tree with bounded depth/node count to capture interactive roles without stalling on massive Electron DOMs.
- **Live Frontmost Disambiguation (`liveFrontmostApp()`)**: Queries `AXUIElementCreateSystemWide` + `kAXFocusedApplicationAttribute` and prioritizes `activationPolicy == .regular` to avoid stale cached frontmost state and tray-helper bundle ID collisions.

---

## 3. Single-Call Batch Execution & Hybrid Routing

In `Sources/Runner.swift`, `runBatch` executes 17 step ops locally (`activate`, `wait_text`, `wait_gone`, `click_text`, `hover_text`, `smart_click`, `check_noul`, `wait_noul`, `click`, `hover`, `drag`, `scroll`, `type`, `paste`, `key`, `sleep`, `scan`).

For `click_text` (when `exact != true`) and `smart_click`:
1. **Fast Path (0 MB JEV overhead)**: Checks literal Apple Vision OCR + AX elements first (scoped to `front_window` when set).
2. **Automatic JEV Fallback (on miss only)**: Pre-filters up to 25 ranked UI candidates (`selectCandidatesForJev`) and wakes the local MLX JEV server.
3. **Confidence Gate**: `click_text` fallback enforces `min_conf = 0.65` (`smart_click` uses `0.55`). Below threshold or `NONE`, execution aborts safely with an optional annotated JPEG screenshot (`failure_scan`).

---

## 4. On-Demand Local MLX JEV (`jev/jev_server.py`)

`jev_server.py` performs a **single forward pass** on `mlx-community/Qwen2.5-1.5B-Instruct-4bit`, reading the final position logits for candidate labels (`A..Z`, `0: NONE`, or `Y`/`N`) and applying `mx.softmax` in unified memory (**~33–40 ms** warm). A background watchdog calls `os._exit(0)` after `--idle-seconds` (default `180`), returning RAM to **`0 MB`**. Both Swift (`URLSessionConfiguration.ephemeral` with `connectionProxyDictionary = [:]`) and Python (`ProxyHandler({})`) explicitly bypass macOS system proxies for loopback traffic.
