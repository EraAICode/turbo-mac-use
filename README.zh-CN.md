# turbo-mac-use

[English](README.md) | [简体中文](README.zh-CN.md)

**面向 Apple Silicon 的极速原生 Swift macOS Computer Use 引擎（MCP + CLI）：融合 Apple Vision OCR、受限 Accessibility 树、单次批量执行（`run_steps`）以及按需唤醒、闲置归零内存（`0 MB`）的本地 MLX JEV 决策模型。**

本地感知、定位与动作执行**无需任何外部 API Key**。专门解决传统 macOS Computer Use 方案的两大核心痛点：**云端逐步截图往返延迟**，以及**无辅助功能树自绘软件（如视频剪辑器）的隐藏窗口截图死锁**。

---

## 核心特性

- **单次批量执行（`run_steps`）**：将 5–35+ 步连续 GUI 操作打包进**一次** MCP 或 CLI 调用，步骤之间零云端往返。
- **真实前台主屏捕获（`ScreenCaptureKit`）**：直接抓取前台主屏并在内存中 `CGImage.cropping(to:)` 裁剪，彻底规避单窗口捕获在自绘/Qt/Electron 软件上常见的 `macOS is not rendering it` 死锁。
- **Apple Vision OCR + 受限 AX 融合**：在 Apple Silicon 神经网络引擎上执行多语言 OCR（`zh-Hans` / `en-US` / `zh-Hant`）并融合受限无障碍树，输出精简编号 JSON 元素（体积比 1280px JPEG Base64 截图小约 **21.1×**）。
- **子串级精确点击**：通过 `VNRecognizedText.boundingBox(for:)` 配合边界合法性校验，直接命中整行文字中的具体词坐标。
- **混合快慢双路径 + 按需 MLX JEV**：
  - 优先走本地精确/字面 OCR 与 AX 快路径（**0 MB 额外内存**，约 160–210 ms/步）。
  - 仅在字面未命中时自动唤醒本地 **MLX JEV System One** 单前向传播决策服务（`Qwen2.5-1.5B-Instruct-4bit`，直接读取 logit softmax 概率，无需自回归生成）。
  - **闲置 180 秒自动退出**：无请求时进程自动销毁，内存立即归零（**0 MB**）。
- **零 API Key、零云端上传**：截图、OCR、硬件输入（`CGEvent`）与 JEV 推理 100% 在本地完成。

---

## 架构原理

```mermaid
flowchart LR
    A["云端 / 本地 Agent（System 2 规划）"] -->|"1 次 MCP 调用: run_steps([...])"| B["turbo-mac-use（原生 Swift）"]
    subgraph Local["100% 本地 Apple Silicon 运行"]
        B --> C["ScreenCaptureKit + 内存裁剪"]
        C --> D["Apple Vision OCR（中英）+ 受限 AX"]
        D -->|"字面命中（快路径，0 MB 额外内存）"| E["CGEvent 硬件输入 / 剪贴板粘贴"]
        D -->|"字面未命中（可选兜底）"| F["本地 Loopback MLX JEV（1.5B 4-bit）"]
        F -->|"单前向 /choice 或 /noul"| E
        F -.->|"闲置 180s 看门狗"| G["自动退出 -> 0 MB 内存"]
    end
    E --> H["精简 JSON 回执（失败可选附带标注图）"]
    H --> A
```

更多工程细节见 [docs/architecture.md](docs/architecture.md)（坐标映射、托盘辅助进程过滤 `liveFrontmostApp()`、绕过系统代理的 Loopback `URLSession`、单前向 logit 评分公式）。

---

## 基准对比（参考 OpenSkydive 双层评测框架）

测试环境：**Apple M5、16 GB 统一内存、macOS 27.3.1、1470×956 @2x Retina**。  
脱敏原始数据：[bench/results_m5_16gb.json](bench/results_m5_16gb.json) · 详细方法论：[docs/benchmarks.md](docs/benchmarks.md)。

### Layer 1：端到端真实工作流（真实挂钟耗时）

| 工作流 | 工具 / 模式 | 挂钟耗时 | 步数 / 轮次 | 结果与说明 |
| --- | --- | ---: | --- | --- |
| **计算器**（精确按钮点击，12 步） | **`turbo-mac-use` 纯 OCR/AX** | **2.12 s** (`2,121 ms`) | 12 步 / **1 次调用** | ✅ 校验 `56,088`，`0 MB` 额外内存 |
| **计算器**（模糊+精确混合，8 步） | **`turbo-mac-use` 混合自动 JEV** | **5.61 s** (`5,611 ms`) | 8 步 / **1 次调用** | ✅ 校验 `36`（含首步冷唤醒 JEV `3.23 s`） |
| **计算器**（`25×4`） | OpenSkydive 内置 Agent (`Mars-2.0 Flare`) | **12.64 s**（含启动 ~16 s） | 云端逐步循环 | ✅ 同机实测基线 |
| **专业视频剪辑器**（35 步：冷启动 → 新建草稿 → 粘贴 300 字口播 → 选音色 → 合成 52s 语音 → 导出 MP3） | **`turbo-mac-use` 纯 OCR/AX** | **19.39 s** | 35 步 / **2 次调用** | ✅ 全流程通过，`0 MB` 额外内存 |
| **专业视频剪辑器**（35 步，同流程） | **`turbo-mac-use` 混合 + 冷唤醒 `wait_noul`** | **22.18 s** | 35 步 / **2 次调用** | ✅ 全流程通过（`wait_noul` `p_yes=0.86`） |
| **专业视频剪辑器**（同机同软件） | OpenSkydive 内置 Agent | **卡死 >4 min** | 31 步中止 | ❌ 隐藏窗口 `ScreenCaptureKit` 报错；消耗 49/200 免费额度 |
| **专业视频剪辑器**（同机同软件） | OpenSkydive MCP 逐步调用 | **~11 min** | 15+ 云端回合 | ⚠️ 耗时被 20–55 s/轮的云端往返主导 |

### Layer 2：隔离硬件与物理探针

#### 2A. 感知延迟与传输体积（N=5 热态中位数）

| 方案 | 抓屏 | OCR | AX | 总耗时 | 元素数 | 传输体积 | 约计 Token |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| **`turbo-mac-use` 全屏扫描** | 82 ms | 357 ms | 10 ms | **499 ms** | 71 | **6.85 KB** JSON | ~1,755 |
| **`turbo-mac-use` 前台窗口** | 100 ms | 132 ms | 39 ms | **336 ms** | 29 | **2.80 KB** JSON | ~718 |
| 传统 `screencapture` + JPEG Q80 (1280px) + Base64 | — | — | — | 121.5 ms（仅本地） | — | **144.8 KB** base64 | 图像 Token |

> 相比传统截图 Base64 方案，全屏结构化 JSON 体积缩小 **21.1×**，同时避免高昂的视觉 Token 开销与云端 VLM 延迟。

#### 2B. 本地 MLX JEV 决策探针（`Qwen2.5-1.5B-Instruct-4bit`）

| 指标 / 探针 | 实测结果 | 说明 |
| --- | --- | --- |
| 闲置内存（唤醒前 / 卸载后） | **`0 MB` / `0 MB`** | 闲置 180 秒自动退出，也可主动 `POST /unload` |
| 激活态内存（MLX 常驻） | `1,076.8 MB` | Apple Silicon 统一内存，4-bit 量化 |
| 冷唤醒 + 首次 `/choice` | `2,157.8 ms` | 命中正确（`true`） |
| 热态 `/choice`（3 组中英 GUI 语义） | **3/3 正确**，**`37–40 ms`** | 置信度 `0.9994–1.0000` |
| 安全拒答探针（目标不存在） | `choice_id="3"`，conf **`0.638`**（`38 ms`） | 如实记录：1.5B 模型未直接输出 `NONE`，但 **`0.638 < 0.65` 默认兜底阈值**，`Runner.swift` 仍会安全拒点 |
| 热态 `/noul`（导出 45% 负样本） | ✅ `false`（`prob_yes=0.0018`，`33 ms`） | 准确拦截进行中状态 |
| 热态 `/noul`（极短完成文案正样本） | ⚠️ `false`（`prob_yes=0.4883`，`34 ms`） | 极短合成文案处于临界值；在真实弹窗完整上下文中更准（`p_yes=0.86`） |

---

## 功能与架构对比矩阵

| 特性 | **`turbo-mac-use`** | OpenSkydive | Peekaboo | `mcp-server-macos-use` | `macos-ui-automation-mcp` | 传统 PyAutoGUI / 截图 MCP |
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

复现基准测试（仅输出脱敏聚合指标，结束自动卸载 JEV 归零内存并关闭计算器）：

```bash
python3 bench/benchmark.py
```

## 安全说明

涉及删除文件、向他人发送消息/邮件/评论、付款下单或修改系统安全配置等不可逆操作前，必须先获得用户明确确认。

## 许可证

[MIT](LICENSE) © 2026 EraAICode
