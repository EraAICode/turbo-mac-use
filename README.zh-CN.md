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

---

## 快速开始

### 方式一：直接下载预编译 `v1.0.0`（Apple Silicon，推荐）

```bash
curl -fsSL https://github.com/EraAICode/turbo-mac-use/releases/download/v1.0.0/turbo-mac-use-v1.0.0-macos-arm64.tar.gz -o turbo-mac-use.tar.gz
tar -xzf turbo-mac-use.tar.gz
xattr -dr com.apple.quarantine turbo-mac-use-v1.0.0-macos-arm64
./turbo-mac-use-v1.0.0-macos-arm64/bin/turbo-mac-use doctor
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
