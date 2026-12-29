import Foundation

private let mcpServerInstructions = """
turbo-mac-use is an Apple Silicon native macOS Computer Use engine (Vision OCR + bounded AX + CGEvent + optional on-demand local MLX JEV).

Operating rules for maximum speed and reliability:
1. Batch-first: Pack multi-step GUI workflows (activate, click_text/smart_click, paste, key, wait_text/wait_gone, scroll) into ONE run_steps call. Never split consecutive UI actions into click -> scan/screenshot -> click cloud round-trips.
2. Local OCR/AX + MLX JEV before screenshots: Prefer click_text (default JEV fallback on literal miss), smart_click, check_noul, and wait_noul so ambiguous labels and state transitions resolve locally (~37-40 ms) instead of returning screenshots to a cloud LLM. Reserve scan_screen(screenshot: true) for unlabeled icons or error recovery.
3. Long conversations: When running inside a long conversation and the host supports subagents, delegate multi-step GUI automation to a fresh, clean-context fast subagent calling turbo-mac-use to avoid large-context latency between batches.
4. App activation & safety: Prefer bundle IDs or exact app names from list_windows when localized app names differ. Always confirm with the user before irreversible actions (deleting files, sending messages/emails/posts, payments/orders, changing system/security settings).
"""

private func writeJSONLine(_ obj: [String: Any]) {
    guard let data = try? JSONSerialization.data(withJSONObject: obj, options: [.withoutEscapingSlashes]) else { return }
    FileHandle.standardOutput.write(data)
    FileHandle.standardOutput.write(Data([0x0A]))
}

private func mcpToolDefinitions() -> [[String: Any]] {
    return [
        [
            "name": "doctor",
            "description": "Check macOS Accessibility & Screen Recording permissions, main display logical size/scale, frontmost app, and benchmark 1 live ScreenCaptureKit + Apple Vision OCR cycle.",
            "inputSchema": [
                "type": "object",
                "properties": [String: Any]()
            ]
        ],
        [
            "name": "list_windows",
            "description": "List all visible on-screen macOS windows with app name, bundle ID, title, logical bounds (x, y, w, h), and frontmost status.",
            "inputSchema": [
                "type": "object",
                "properties": [String: Any]()
            ]
        ],
        [
            "name": "scan_screen",
            "description": "Fast local foreground screen scan using Apple Vision OCR (zh-Hans/en-US/zh-Hant) + bounded macOS AX Tree. Returns compact numbered UI elements with exact logical center coordinates (x, y). Use only for initial inspection or debugging; do NOT call between steps that can be batched in run_steps, and keep screenshot=false unless inspecting unlabeled icons or layout.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "region": ["type": "array", "items": ["type": "number"], "description": "Optional [x, y, w, h] logical region"],
                    "front_window": ["type": "boolean", "description": "Scan only the frontmost app window"],
                    "include_ax": ["type": "boolean", "description": "Include bounded Accessibility tree elements (default true)"],
                    "screenshot": ["type": "boolean", "description": "Return JPEG screenshot (default false)"],
                    "annotate": ["type": "boolean", "description": "Draw numbered boxes & logical coordinate grid on screenshot (default false)"],
                    "max_width": ["type": "integer", "description": "Max screenshot width in pixels (default 1280)"]
                ]
            ]
        ],
        [
            "name": "run_steps",
            "description": "Execute an entire multi-step GUI workflow locally in ONE call with zero cloud round-trip between steps. Always pack as many consecutive ops as possible here instead of alternating click/scan/screenshot calls. Supported ops: activate, wait_text, wait_gone, click_text, hover_text, smart_click, check_noul, wait_noul, click, hover, drag, scroll, type, paste, key, sleep, scan. Hybrid routing: click_text (when exact != true) and smart_click try fast local Apple Vision OCR/AX FIRST (0 MB JEV overhead), and automatically fall back to on-demand local MLX JEV (~37-40 ms) only when literal text misses (set exact: true or fallback_jev: false to disable). In long conversations, delegate GUI batches to a fresh clean-context fast subagent when supported by your host.",
            "inputSchema": [
                "type": "object",
                "required": ["steps"],
                "properties": [
                    "steps": [
                        "type": "array",
                        "items": ["type": "object"],
                        "description": "Ordered list of step objects, e.g. [{\"op\":\"activate\",\"app\":\"Calculator\"},{\"op\":\"type\",\"text\":\"37*89\",\"enter\":true},{\"op\":\"scan\"}]"
                    ],
                    "screenshot_on_error": ["type": "boolean", "description": "Attach annotated JPEG screenshot if any step fails (default true)"],
                    "final_scan": ["type": "boolean", "description": "Run a final OCR+AX scan after all steps succeed (default false)"]
                ]
            ]
        ],
        [
            "name": "jev_decide",
            "description": "Run the local Apple Silicon MLX JEV System One single-forward-pass decision model directly (auto-starts on demand, auto-unloads after 180s idle to 0 MB RAM). Modes: health, unload, choice, noul.",
            "inputSchema": [
                "type": "object",
                "required": ["mode"],
                "properties": [
                    "mode": ["type": "string", "enum": ["health", "unload", "choice", "noul"]],
                    "state": ["type": "string", "description": "Context / screen state text"],
                    "instruction": ["type": "string", "description": "Selection instruction (for choice mode)"],
                    "options": ["type": "array", "items": ["type": "object"], "description": "Candidate options [{\"id\":\"...\",\"label\":\"...\"}] (for choice mode)"],
                    "question": ["type": "string", "description": "Yes/No question (for noul mode)"],
                    "allow_none": ["type": "boolean", "description": "Allow NONE choice when nothing matches (default true)"]
                ]
            ]
        ]
    ]
}

private func jsonObjToDict(_ jsonStr: String) -> Any {
    guard let data = jsonStr.data(using: .utf8),
          let obj = try? JSONSerialization.jsonObject(with: data) else {
        return ["raw": jsonStr]
    }
    return obj
}

func runMCPServer() {
    while let line = readLine(strippingNewline: true) {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let data = trimmed.data(using: .utf8),
              let req = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let method = req["method"] as? String else {
            continue
        }
        let reqId = req["id"]
        let params = req["params"] as? [String: Any] ?? [:]

        switch method {
        case "initialize":
            let clientVersion = (params["protocolVersion"] as? String) ?? "2025-03-26"
            if let id = reqId {
                writeJSONLine([
                    "jsonrpc": "2.0",
                    "id": id,
                    "result": [
                        "protocolVersion": clientVersion,
                        "capabilities": ["tools": [String: Any]()],
                        "serverInfo": ["name": "turbo-mac-use", "version": "1.0.2"],
                        "instructions": mcpServerInstructions
                    ]
                ])
            }

        case "notifications/initialized":
            continue

        case "ping":
            if let id = reqId {
                writeJSONLine(["jsonrpc": "2.0", "id": id, "result": [String: Any]()])
            }

        case "tools/list":
            if let id = reqId {
                writeJSONLine([
                    "jsonrpc": "2.0",
                    "id": id,
                    "result": ["tools": mcpToolDefinitions()]
                ])
            }

        case "tools/call":
            guard let id = reqId else { continue }
            let toolName = (params["name"] as? String) ?? ""
            let args = params["arguments"] as? [String: Any] ?? [:]
            var content: [[String: Any]] = []
            var isError = false

            switch toolName {
            case "doctor":
                let doc = makeDoctorResult()
                content.append(["type": "text", "text": toJSONString(doc, pretty: false)])
                isError = !doc.ok

            case "list_windows":
                let wins = listVisibleWindows()
                content.append(["type": "text", "text": toJSONString(wins, pretty: false)])

            case "scan_screen":
                let regionArr = args["region"] as? [Double]
                let frontWindow = (args["front_window"] as? Bool) ?? false
                let includeAX = (args["include_ax"] as? Bool) ?? true
                let screenshot = (args["screenshot"] as? Bool) ?? false
                let annotate = (args["annotate"] as? Bool) ?? false
                let maxWidth = (args["max_width"] as? Int) ?? 1280
                let res = scanScreen(
                    region: parseRegion(regionArr),
                    frontWindow: frontWindow,
                    includeAX: includeAX,
                    screenshot: screenshot,
                    annotate: annotate,
                    maxWidth: maxWidth
                )
                isError = !res.ok
                var dict = (jsonObjToDict(toJSONString(res)) as? [String: Any]) ?? [:]
                let b64 = dict.removeValue(forKey: "screenshot_base64") as? String
                if let textData = try? JSONSerialization.data(withJSONObject: dict, options: [.withoutEscapingSlashes]),
                   let textStr = String(data: textData, encoding: .utf8) {
                    content.append(["type": "text", "text": textStr])
                }
                if let b64 = b64, !b64.isEmpty {
                    content.append(["type": "image", "data": b64, "mimeType": "image/jpeg"])
                }

            case "run_steps":
                guard let stepsObj = args["steps"],
                      let stepsData = try? JSONSerialization.data(withJSONObject: stepsObj),
                      let steps = try? JSONDecoder().decode([StepSpec].self, from: stepsData) else {
                    content.append(["type": "text", "text": "{\"ok\":false,\"error\":\"invalid_steps_array\"}"])
                    isError = true
                    break
                }
                let screenshotOnError = (args["screenshot_on_error"] as? Bool) ?? true
                let finalScan = (args["final_scan"] as? Bool) ?? false
                let res = runBatch(steps: steps, screenshotOnError: screenshotOnError, wantFinalScan: finalScan)
                isError = !res.ok

                var dict = (jsonObjToDict(toJSONString(res)) as? [String: Any]) ?? [:]
                var b64: String? = nil
                if var fscan = dict["failure_scan"] as? [String: Any] {
                    b64 = fscan.removeValue(forKey: "screenshot_base64") as? String
                    dict["failure_scan"] = fscan
                }
                if var endScan = dict["final_scan"] as? [String: Any] {
                    let endB64 = endScan.removeValue(forKey: "screenshot_base64") as? String
                    if b64 == nil { b64 = endB64 }
                    dict["final_scan"] = endScan
                }
                if let textData = try? JSONSerialization.data(withJSONObject: dict, options: [.withoutEscapingSlashes]),
                   let textStr = String(data: textData, encoding: .utf8) {
                    content.append(["type": "text", "text": textStr])
                }
                if let b64 = b64, !b64.isEmpty {
                    content.append(["type": "image", "data": b64, "mimeType": "image/jpeg"])
                }

            case "jev_decide":
                let mode = (args["mode"] as? String ?? "health").lowercased()
                switch mode {
                case "health":
                    let h = jevHealth()
                    content.append(["type": "text", "text": toJSONString(h, pretty: false)])
                case "unload":
                    let u = jevUnload()
                    content.append(["type": "text", "text": "{\"ok\":\(u.ok),\"detail\":\"\(u.detail)\"}"])
                case "choice":
                    let state = (args["state"] as? String) ?? ""
                    let instruction = (args["instruction"] as? String) ?? ""
                    let allowNone = (args["allow_none"] as? Bool) ?? true
                    let rawOpts = args["options"] as? [[String: Any]] ?? []
                    let opts = rawOpts.enumerated().map { idx, d in
                        let oid = (d["id"] as? String) ?? "\(idx)"
                        let label = (d["label"] as? String) ?? (d["text"] as? String) ?? oid
                        return JevOption(id: oid, label: label)
                    }
                    let res = jevChoose(state: state, instruction: instruction, options: opts, allowNone: allowNone)
                    isError = !res.ok
                    content.append(["type": "text", "text": toJSONString(res, pretty: false)])
                case "noul":
                    let state = (args["state"] as? String) ?? ""
                    let question = (args["question"] as? String) ?? ""
                    let res = jevNoul(state: state, question: question)
                    isError = !res.ok
                    content.append(["type": "text", "text": toJSONString(res, pretty: false)])
                default:
                    content.append(["type": "text", "text": "{\"ok\":false,\"error\":\"unknown_jev_mode\"}"])
                    isError = true
                }

            default:
                content.append(["type": "text", "text": "Unknown tool: \(toolName)"])
                isError = true
            }

            writeJSONLine([
                "jsonrpc": "2.0",
                "id": id,
                "result": [
                    "content": content,
                    "isError": isError
                ]
            ])

        default:
            if let id = reqId {
                writeJSONLine([
                    "jsonrpc": "2.0",
                    "id": id,
                    "error": ["code": -32601, "message": "Method not found: \(method)"]
                ])
            }
        }
    }
}
