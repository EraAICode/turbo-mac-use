# turbo-mac-use

[English](README.md) | [简体中文](README.zh-CN.md)

**面向 Apple Silicon 的极速原生 Swift macOS Computer Use 引擎（MCP + CLI）：融合 Apple Vision OCR、受限 Accessibility 树、单次批量执行（`run_steps`）以及按需唤醒、闲置归零内存（`0 MB`）的本地 MLX JEV 决策模型。**

本地感知、定位与动作执行**无需任何外部 API Key**。专门解决传统 macOS Computer Use 方案的两大核心痛点：**云端逐步截图往返延迟**，以及**无辅助功能树自绘软件（如专业视频剪辑器）的隐藏窗口截图死锁**。

---

## 实操演示（1× 原速实测录屏）

### 1. Chrome 2048 连续 20 步实时操控（同屏 1× 原速对比）

同一套确定性开局棋盘，隔离的独立 Chrome 应用窗口。左侧 `turbo-mac-use` 单批执行 20 步方向键 + OCR 校验耗时 **`1.62 s`**（`~3.2 KB JSON`，`0 MB` 额外内存）；右侧传统 `screencapture` + JPEG Base64 + `PyAutoGUI` 逐帧循环仅本地就耗时 **`7.85 s`**（**慢 `4.9×`**，真实云端视觉代理还要叠加约 40–100 s 网络/推理延迟），并累计上传 **`1.46 MB`** 图片。

<p align="center">
  <img src="assets/demo-2048-compare.gif" width="840" alt="1x 原速实测对比：turbo-mac-use 1.62s 完成 Chrome 2048 连续 20 步操作，传统截图 PyAutoGUI 循环仅本地耗时 7.85s 并上传 1.46MB JPEG" />
</p>

### 2. Finder 原生面板批量重命名 5 张照片（1× 原速）

单次 MCP 调用（`11` 步）完成全选 → 右键打开 Finder 原生**重新命名**面板 → 将 `IMG_4021..4025.png` 批量替换为 `trip-1..5.png` → 等待刷新并独立校验磁盘文件，总耗时 **`3.44 s`**。

<p align="center">
  <img src="assets/demo-finder-rename.gif" width="840" alt="1x 原速实测：turbo-mac-use 在 Finder 中 3.44s 批量重命名 5 张照片为 trip-1.png 至 trip-5.png" />
</p>

---

## 核心架构

<p align="center">
  <img src="assets/architecture-zh.svg" width="880" alt="turbo-mac-use 核心架构图：系统 2 规划器单次调用原生 Swift 引擎，ScreenCaptureKit 抓取前台主屏，Apple Vision OCR + AX 融合，绿色快路径零额外内存，紫色按需 MLX JEV 兜底并在 180 秒闲置后自动归零内存" />
</p>

- **单次批量执行（`run_steps`）**：将 5–35+ 步连续 GUI 操作打包进**一次** MCP 或 CLI 调用，步骤之间零云端往返。
- **真实前台主屏捕获（`ScreenCaptureKit`）**：直接抓取前台主屏并在内存中 `CGImage.cropping(to:)` 裁剪，彻底规避单窗口捕获在自绘/Qt/Electron 软件上常见的 `macOS is not rendering it` 死锁。
- **Apple Vision OCR + 受限 AX 融合**：在 Apple Silicon 神经网络引擎上执行多语言 OCR（`zh-Hans` / `en-US` / `zh-Hant`）并融合受限无障碍树，输出精简编号 JSON 元素（体积比 1280px JPEG Base64 截图小约 **21.1×**）。
- **混合快慢双路径 + 按需 MLX JEV**：
  - 优先走本地字面 OCR 与 AX 快路径（**0 MB 额外内存**，约 160–210 ms/步）。
  - 仅在字面未命中时自动唤醒本地 **MLX JEV System One** 单前向传播决策服务（`Qwen2.5-1.5B-Instruct-4bit`，热态 **`37–40 ms`**）。
  - **闲置 180 秒自动退出**：无请求时进程自动销毁，内存立即归零（**`0 MB`**）。

工程细节见 [docs/architecture.md](docs/architecture.md)（子串坐标映射、托盘辅助进程过滤 `liveFrontmostApp()`、绕过系统代理的 Loopback `URLSession`、单前向 logit 评分公式）。

---

## 实测速度对比与基准测试

测试环境：**Apple M5、16 GB 统一内存、macOS 27.3.1、1470×956 @2x Retina**。  
脱敏原始数据：[bench/results_m5_16gb.json](bench/results_m5_16gb.json) · 详细方法论：[docs/benchmarks.md](docs/benchmarks.md)。

<p align="center">
  <img src="assets/benchmark-speed-zh.svg" width="880" alt="真实桌面任务速度与传输体积对比图" />
</p>

### Layer 1：真实桌面端到端工作流（挂钟耗时）

| 工作流 | 工具 / 模式 | 挂钟耗时 | 步数 / 调用 | 独立校验与说明 |
| --- | --- | ---: | --- | --- |
| **2048 Chrome**（连续 20 步实时操控） | **`turbo-mac-use` 批量** | **1.62 s** (`1,617 ms`) | 20 步 / **1 次调用** | ✅ `20/20`，`Score 136`，`~3.2 KB` JSON，`0 MB` 额外内存 |
| **2048 Chrome**（同棋盘，同机） | 传统截图 + PyAutoGUI（仅本地） | **7.85 s** (`7,850 ms`) | 20 次截图 + 按键 | ⚠️ **本地慢 `4.9×`**，累计上传 `1.46 MB` JPEG（云端另 +40–100 s） |
| **Finder 批量重命名**（5 张照片原生面板） | **`turbo-mac-use` 批量** | **3.44 s** (`3,436 ms`) | 11 步 / **1 次调用** | ✅ 磁盘校验通过：`trip-1.png` .. `trip-5.png` |
| **专业视频剪辑器**（35 步：冷启 → 建稿 → 粘贴 300 字 → 选音色 → 合成 52s 配音 → 导出 MP3） | **`turbo-mac-use` 纯 OCR/AX** | **19.39 s** | 35 步 / **2 次调用** | ✅ 全流程通过，`0 MB` 额外内存 |
| **专业视频剪辑器**（35 步，同流程） | **`turbo-mac-use` 混合 + 冷唤醒 `wait_noul`** | **22.18 s** | 35 步 / **2 次调用** | ✅ 全流程通过（`wait_noul` `p_yes=0.86`） |
| **专业视频剪辑器**（同机同软件） | 云端视觉桌面代理（窗口抓图） | **卡死 >240 s** | 31 步中止 | ❌ 隐藏窗口 `ScreenCaptureKit` 报错 |
| **专业视频剪辑器**（同机同软件） | 云端逐轮 MCP 循环 | **~660 s（约 11 min）** | 15+ 云端回合 | ⚠️ 耗时被 20–55 s/轮的云端往返主导 |

### Layer 2：隔离硬件与物理探针

#### 2A. 感知延迟与传输体积（N=5 热态中位数）

| 方案 | 抓屏 | OCR | AX | 总耗时 | 元素数 | 传输体积 | 约计 Token |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| **`turbo-mac-use` 全屏扫描** | 82 ms | 357 ms | 10 ms | **499 ms** | 71 | **6.85 KB** JSON | ~1,755 |
| **`turbo-mac-use` 前台窗口** | 100 ms | 132 ms | 39 ms | **336 ms** | 29 | **2.80 KB** JSON | ~718 |
| 传统 `screencapture` + JPEG Q80 (1280px) + Base64 | — | — | — | 121.5 ms（仅本地） | — | **144.8 KB** base64 | 图像 Token |

#### 2B. 本地 MLX JEV 决策探针（`Qwen2.5-1.5B-Instruct-4bit`）

| 指标 / 探针 | 实测结果 | 说明 |
| --- | --- | --- |
| 闲置内存（唤醒前 / 卸载后） | **`0 MB` / `0 MB`** | 闲置 180 秒自动退出，也可主动 `POST /unload` |
| 激活态内存（MLX 常驻） | `1,076.8 MB` | Apple Silicon 统一内存，4-bit 量化 |
| 冷唤醒 + 首次 `/choice` | `2,157.8 ms` | 命中正确（`true`） |
| 热态 `/choice`（3 组中英 GUI 语义） | **3/3 正确**，**`37–40 ms`** | 置信度 `0.9994–1.0000` |
| 安全拒答探针（目标不存在） | `choice_id="3"`，conf **`0.638`**（`38 ms`） | 如实记录：1.5B 未直接输出 `NONE`，但 **`0.638 < 0.65` 默认兜底阈值**，仍会安全拒点 |
| 热态 `/noul`（导出 45% 负样本） | ✅ `false`（`prob_yes=0.0018`，`33 ms`） | 准确拦截进行中状态 |
| 热态 `/noul`（极短完成文案正样本） | ⚠️ `false`（`prob_yes=0.4883`，`34 ms`） | 极短合成文案处于临界值；在完整弹窗上下文中更准（`p_yes=0.86`） |

---

## 功能与架构对比矩阵

| 特性 | **`turbo-mac-use`** | 云端视觉代理（窗口抓图） | Peekaboo | `mcp-server-macos-use` | `macos-ui-automation-mcp` | 传统 PyAutoGUI / 截图 MCP |
| --- | :---: | :---: | :---: | :---: | :---: | :---: |
| **原生 Swift / macOS 二进制** | ✅ | 应用+运行时 | ✅ | ✅ | Python / AX | Python |
| **感知与定位机制** | **Vision OCR + 受限 AX + 可选 JEV** | 窗口抓图 + VLM | AX + 标注截图 + VQA | AX 树 | AX 树 | 纯像素截图 |
| **无 AX 树自绘专业软件** | **✅ 前台主屏 OCR** | ⚠️ 易遇隐藏窗口报错 | ⚠️ 依赖 VQA | ❌ 受限 | ❌ 受限 | ⚠️ 云端慢视觉 |
| **单次批量执行** | **✅ `run_steps`（17 op）** | 部分任务委派 | 单步调用 | 单步调用 | 单步调用 | 单步调用 |
| **本地决策模型（闲置 0 MB）** | **✅ MLX JEV 自动卸载** | 云端/本地 VLM | 可选 Ollama VQA | 无 | 无 | 无 |
| **API Key 依赖** | **❌ 无需** | 可选 / 额度 | 可选（VQA） | 无 | 无 | 宿主视觉模型 |
| **单次扫描传输体积** | **~2.8–6.9 KB JSON** | 图像 | 标注图/JSON | AX JSON | AX JSON | **~145 KB base64 JPEG** |
| **MCP 支持** | **✅ stdio** | ✅ | ✅ | ✅ | ✅ | ✅ |

---

## 快速开始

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
