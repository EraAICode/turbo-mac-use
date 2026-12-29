# turbo-mac-use — macOS Computer Use 极速版

[![Indexed on TensorBlock MCP Index](https://mcp-index.tensorblock.co/v1/servers/github-eraaicode-turbo-mac-use-6f064c51/badge.svg)](https://www.tensorblock.co/mcp/servers/github-eraaicode-turbo-mac-use-6f064c51)

[English](README.md) | [简体中文](README.zh-CN.md)

**专为速度而生的 Apple Silicon 原生 Swift macOS Computer Use 极速版（`499 KB` 二进制，MCP + CLI）：融合 Apple Vision OCR、受限 Accessibility 树、单次批量执行（`run_steps`）以及按需唤醒、闲置归零内存（`0 MB`）的本地 MLX JEV 决策模型。**

> ⚡ **为什么叫极速版？** `499 KB` 零依赖原生 Swift · **1 次 MCP 调用**跑完多步流程（步骤间 **0 次**云端往返）· Apple Vision ANE 本地 OCR（自绘界面 `12/12` 命中）· 可选 MLX JEV 闲置 **`0 MB`** 内存。

零外部 API Key。在同一台 Apple M5 Mac 上直接与 GitHub 头部开源项目官方 arm64 发行版实测对标：**`vercel-labs/agent-desktop` v1.4.1（`29.7k ⭐`）**、**`openclaw/Peekaboo` v4.11.1（`5.7k ⭐`）** 与 **`lymvista/DeskDive` v0.5.2（`6.8k ⭐`）**。

---

## 真实开源项目同屏 1× 实测对比

### 1. 三路对决：Chrome 2048 连续 20 步操控 + 状态回读

同一套确定性开局棋盘、全部使用官方 arm64 发行二进制、**零 API Key**、调用各自文档中**最快的原生 CLI 命令**，三者均真实达成 **`MOVES 20/20`、`SCORE 136`**：

- **`turbo-mac-use` v1.0.0**（Swift，`0.49 MB`）：**`1.58 s`**（`1` 次调用）
- **`vercel-labs/agent-desktop` v1.4.1**（`29.7k ⭐`，Rust，`4.7 MB`）：**`3.57 s`**（`21` 次调用，**慢 `2.3×`**）
- **`openclaw/Peekaboo` v4.11.1**（`5.7k ⭐`，Swift，`38 MB`）：**`4.82 s`**（`2` 次调用，**慢 `3.1×`**）

<p align="center">
  <img src="assets/demo-2048-3way.gif" width="900" alt="三路开源项目 1x 原速实测对比：turbo-mac-use 1.58s vs openclaw/Peekaboo 4.82s vs vercel-labs/agent-desktop 3.57s" />
</p>

### 2. Finder 批量重命名 5 张照片（同屏 1× 原速对比）

双方均操作 Finder 原生**重新命名**面板（`IMG_4021..4025.png` → `trip-1..5.png`），并独立校验磁盘 5 个文件全部重命名成功：

- **`turbo-mac-use` v1.0.0**（Swift，单次批量）：**`3.44 s`**（`1` 次 MCP 调用）
- **`openclaw/Peekaboo` v4.11.1**（`5.7k ⭐`，Swift，`see → act → see` 多轮循环）：**`6.07 s`**（`9` 次 CLI 调用，**慢 `1.8×`**，调用次数多 **`9×`**，因每次修改后 snapshot 都会失效需重新扫描）

<p align="center">
  <img src="assets/demo-finder-compare.gif" width="900" alt="Finder 批量重命名 1x 原速实测对比：turbo-mac-use 3.44s (1次调用) vs openclaw/Peekaboo v4.11.1 6.07s (9次调用)" />
</p>

### 3. 复杂自绘软件实战：剪映专业版单次批处理全流程（1× 原速，1 次调用）

在重度自绘界面的视频剪辑软件（剪映专业版）里一口气完成 28 步 UI 操作（建草稿 → 拖默认文本进时间线 → 贴 250 字文案 → 切「朗读」→ 搜选音色 → 点开始 → 打开导出框 → 改文件名 → 点确认导出），全程仅 **`1` 次 `run_steps` MCP 调用**、**`0` 次云端截图往返**、**`0 MB` JEV 内存**（以下为 **`v1.0.2`** 脱敏 1× 原速实录）：

- **纯 MCP 操作耗时（从开始操作到最后点击确认，不含剪映云端朗读与导出编码等待）**：**`8.80 s`**（`1` 次调用、`28` 步 UI 动作、**100% OCR/AX 快路径**）
  - **前半段（`21` 步）**：**`7.15 s`**（建草稿 + 拖文本 + 贴 250 字 + 搜选音色 + 点开始朗读）
  - **后半段（`7` 步）**：**`1.65 s`**（开导出框 + 改文件名 + **扩框 OCR 直击「导出」`162 ms`**，对比 `v1.0.1` 的 `8,062 ms` **单项提速 `49.8×`**）
- **已剔除的剪映自身等待时间**（不计入 MCP 耗时）：剪映云端朗读合成 `2.24 s`、音频导出编码 `1.14 s`。

脱敏耗时明细：[bench/video_editor_batch_m5.json](bench/video_editor_batch_m5.json)。

<p align="center">
  <img src="assets/demo-video-editor-batch.gif" width="900" alt="脱敏 1x 原速实录：turbo-mac-use v1.0.2 单次 MCP 调用操控剪映专业版（纯 MCP 操作耗时 8.80s，100% OCR/AX 快路径，0 MB JEV）" />
</p>

---

## 与 GitHub 头部开源方案硬核对比

测试环境：**Apple M5、16 GB 统一内存、macOS 27.3.1、1470×956 @2x Retina**。  
脱敏原始数据：[bench/results_m5_16gb.json](bench/results_m5_16gb.json) · 详细方法论：[docs/benchmarks.md](docs/benchmarks.md)。

<p align="center">
  <img src="assets/benchmark-speed-zh.svg" width="880" alt="GitHub 开源 macOS Computer Use 同机实测对比图" />
</p>

| 指标 | **`turbo-mac-use` v1.0.0** | `vercel-labs/agent-desktop` v1.4.1 | `openclaw/Peekaboo` v4.11.1 | `lymvista/DeskDive` v0.5.2 |
| --- | :---: | :---: | :---: | :---: |
| **语言 / GitHub Stars** | Swift | Rust (`29.7k ⭐`) | Swift (`5.7k ⭐`) | Rust (`6.8k ⭐`) |
| **arm64 二进制体积** | **`0.49 MB`** | `4.7 MB`（含 helper） | `38 MB` | `15.2 MB` |
| **2048（20 步 + 回读）** | **`1.58 s`（1 次调用）** | `3.57 s`（21 次调用） | `4.82 s`（2 次调用） | — *(daemon/MCP)* |
| **Finder 批量重命名（5 张照片，磁盘校验）** | **`3.44 s`（1 次调用）** | — *(右键菜单未弹出)* | `6.07 s`（9 次调用） | — |
| **自绘 Canvas 12 按钮定位** | **`12/12 ✓`**（`515 ms`） | `0/12`（`2,238 ms`） | `0/12`（`470 ms`，需 VQA） | — *(视觉模型)* |
| **点击纯像素 `Export MP3`** | **`EXPORTED ✓`（`1.04 s`）** | ❌ AX 树不可见 | ❌ 需外接 VQA | — |
| **Finder 原生扫描（N=5）** | `421.5 ms`（`10.5 KB`） | **`155.8 ms`**（`8.4 KB`） | `421.7 ms`（`40.3 KB`） | — |
| **单次批量执行** | **`✅ run_steps`（17 op）** | ❌ 单步 CLI | ⚠️ 仅快捷键序列 | — |
| **本地 MLX JEV（闲置 0 MB）** | **`✅ Qwen2.5-1.5B-4bit`** | ❌ 无 | 可选 Ollama VQA | 可选本地模型 |
| **支持平台** | macOS（Apple Silicon） | macOS / Win / Linux | macOS 15+ | macOS / Win / Linux |

> **客观结论**：在**纯原生 AX 窗口**上，`vercel-labs/agent-desktop`（Rust）扫描最快（`156 ms` vs `422 ms`）且支持跨平台；而在**多步批量操控**（2048 快 `2.3–3.1×`）、**无 AX 树自绘/Canvas/剪辑软件定位**（`12/12` vs `0/12`，零 API Key）、**二进制体积**（`0.49 MB`，小 **9.6–78×**）及 **按需本地 MLX JEV**（闲置归零内存）上，`turbo-mac-use` 具备显著优势。

---

## 核心架构

<p align="center">
  <img src="assets/architecture-zh.svg" width="880" alt="turbo-mac-use 核心架构图" />
</p>

工程细节见 [docs/architecture.md](docs/architecture.md) 与 [docs/benchmarks.md](docs/benchmarks.md)。

- **内置 MCP `instructions`**：在 MCP `initialize` 握手时直接向所有客户端下发「单次批处理 `run_steps` 优先 + 本地 OCR/AX 与 MLX JEV 闭环优先于云端截图 + 长对话建议委派干净子代理」规则，开箱即用无需额外配置。

---

## 快速开始

### 方式一：直接下载预编译 `v1.0.2`（Apple Silicon，推荐）

```bash
curl -fsSL https://github.com/EraAICode/turbo-mac-use/releases/download/v1.0.2/turbo-mac-use-v1.0.2-macos-arm64.tar.gz -o turbo-mac-use.tar.gz
tar -xzf turbo-mac-use.tar.gz
xattr -dr com.apple.quarantine turbo-mac-use-v1.0.2-macos-arm64
./turbo-mac-use-v1.0.2-macos-arm64/bin/turbo-mac-use doctor
```

### 方式二：源码编译

```bash
git clone https://github.com/EraAICode/turbo-mac-use.git
cd turbo-mac-use
./build.sh
./bin/turbo-mac-use doctor
```

可选安装本地 MLX JEV 兜底环境：

```bash
python3 -m venv jev/.venv
jev/.venv/bin/pip install --upgrade pip
jev/.venv/bin/pip install -r jev/requirements.txt
```

MCP 配置（Antigravity / Claude Desktop / Cursor）：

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

## 安全说明

涉及删除文件、向他人发送消息/邮件/评论、付款下单或修改系统安全配置等不可逆操作前，必须先获得用户明确确认。

## 许可证

[MIT](LICENSE) © 2026 EraAICode
