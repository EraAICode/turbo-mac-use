import Foundation

struct JevOption: Codable {
    let id: String
    let label: String
}

struct JevTopCandidate: Codable {
    let label: String?
    let id: String
    let text: String
    let prob: Double
}

struct JevChoiceResult: Codable {
    let ok: Bool
    let choice_id: String?
    let choice_label: String?
    let option_letter: String?
    let confidence: Double?
    let top3: [JevTopCandidate]?
    let ms: Int?
    let error: String?
}

struct JevNoulResult: Codable {
    let ok: Bool
    let answer: Bool?
    let prob_yes: Double?
    let prob_no: Double?
    let confidence: Double?
    let ms: Int?
    let error: String?
}

struct JevHealthResult: Codable {
    let ok: Bool
    let model: String?
    let loaded: Bool?
    let idle_seconds: Int?
    let idle_remaining_s: Double?
    let rss_mb: Double?
    let uptime_s: Double?
    let error: String?
}

private func jevPort() -> Int {
    if let s = ProcessInfo.processInfo.environment["TURBO_JEV_PORT"], let v = Int(s), v > 0 {
        return v
    }
    return 18799
}

private func jevIdleSeconds() -> Int {
    if let s = ProcessInfo.processInfo.environment["TURBO_JEV_IDLE_SECONDS"], let v = Int(s), v >= 0 {
        return v
    }
    return 180
}

private func jevBaseURL() -> String {
    return "http://127.0.0.1:\(jevPort())"
}

private func jevDirectoryURL() -> URL {
    let binURL = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
    return binURL.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("jev")
}

private func makeLoopbackSession(timeoutSec: TimeInterval) -> URLSession {
    let cfg = URLSessionConfiguration.ephemeral
    // Force direct loopback so any macOS system HTTP/SOCKS proxy never intercepts 127.0.0.1
    cfg.connectionProxyDictionary = [:]
    cfg.timeoutIntervalForRequest = timeoutSec
    cfg.timeoutIntervalForResource = timeoutSec
    return URLSession(configuration: cfg)
}

private func jevHTTP(method: String, path: String, body: Data? = nil, timeoutSec: TimeInterval = 15.0) -> (status: Int, data: Data?, error: String?) {
    guard let url = URL(string: "\(jevBaseURL())\(path)") else {
        return (0, nil, "invalid_jev_url")
    }
    var req = URLRequest(url: url)
    req.httpMethod = method
    if let body = body {
        req.httpBody = body
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
    }

    let sema = DispatchSemaphore(value: 0)
    var status = 0
    var outData: Data?
    var errMsg: String?

    let session = makeLoopbackSession(timeoutSec: timeoutSec)
    let task = session.dataTask(with: req) { data, resp, err in
        if let http = resp as? HTTPURLResponse {
            status = http.statusCode
        }
        outData = data
        errMsg = err?.localizedDescription
        sema.signal()
    }
    task.resume()
    _ = sema.wait(timeout: .now() + timeoutSec + 1.0)
    session.invalidateAndCancel()
    return (status, outData, errMsg)
}

func jevHealth(timeoutSec: TimeInterval = 1.5) -> JevHealthResult {
    let (status, data, err) = jevHTTP(method: "GET", path: "/health", body: nil, timeoutSec: timeoutSec)
    if status == 200, let data = data, let parsed = try? JSONDecoder().decode(JevHealthResult.self, from: data) {
        return parsed
    }
    return JevHealthResult(
        ok: false,
        model: nil,
        loaded: false,
        idle_seconds: jevIdleSeconds(),
        idle_remaining_s: nil,
        rss_mb: 0,
        uptime_s: nil,
        error: err ?? "jev_not_running"
    )
}

func jevUnload() -> (ok: Bool, detail: String) {
    let (status, _, _) = jevHTTP(method: "POST", path: "/unload", body: Data("{}".utf8), timeoutSec: 2.0)
    if status == 200 {
        usleep(250_000)
        return (true, "jev unloaded (RAM freed to 0 MB)")
    }
    return (true, "jev was not running (0 MB RAM)")
}

private func shellQuote(_ s: String) -> String {
    return "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
}

func ensureJevRunning(timeoutSec: TimeInterval = 45.0) -> (ok: Bool, wakeMs: Int, detail: String) {
    let t0 = nowMs()
    let h = jevHealth(timeoutSec: 1.0)
    if h.ok && (h.loaded == true) {
        return (true, 0, "jev already warm")
    }

    let jevDir = jevDirectoryURL()
    let venvPython = jevDir.appendingPathComponent(".venv/bin/python").path
    let serverScript = jevDir.appendingPathComponent("jev_server.py").path
    guard FileManager.default.fileExists(atPath: venvPython),
          FileManager.default.fileExists(atPath: serverScript) else {
        return (false, elapsedMs(since: t0), "jev_missing: \(serverScript)")
    }

    let port = jevPort()
    let idle = jevIdleSeconds()
    var envPrefix = "NO_PROXY=127.0.0.1,localhost "
    if let model = ProcessInfo.processInfo.environment["TURBO_JEV_MODEL"], !model.isEmpty {
        envPrefix += "TURBO_JEV_MODEL=\(shellQuote(model)) "
    }
    let cmd = "\(envPrefix)nohup \(shellQuote(venvPython)) \(shellQuote(serverScript)) --port \(port) --idle-seconds \(idle) >/tmp/turbo_jev.log 2>&1 </dev/null &"
    let proc = Process()
    proc.executableURL = URL(fileURLWithPath: "/bin/sh")
    proc.arguments = ["-c", cmd]
    do {
        try proc.run()
        proc.waitUntilExit()
    } catch {
        return (false, elapsedMs(since: t0), "jev_spawn_failed: \(error.localizedDescription)")
    }

    let deadline = Date().addingTimeInterval(timeoutSec)
    while Date() < deadline && gCancelled == 0 {
        usleep(100_000)
        let cur = jevHealth(timeoutSec: 1.0)
        if cur.ok && (cur.loaded == true) {
            return (true, elapsedMs(since: t0), "jev woke in \(elapsedMs(since: t0))ms (rss=\(cur.rss_mb ?? 0)MB)")
        }
    }
    return (false, elapsedMs(since: t0), "jev_startup_timeout (see /tmp/turbo_jev.log)")
}

func jevChoose(state: String, instruction: String, options: [JevOption], allowNone: Bool = true) -> JevChoiceResult {
    let ensured = ensureJevRunning()
    guard ensured.ok else {
        return JevChoiceResult(ok: false, choice_id: nil, choice_label: nil, option_letter: nil, confidence: nil, top3: nil, ms: ensured.wakeMs, error: ensured.detail)
    }

    let payload: [String: Any] = [
        "state": state,
        "instruction": instruction,
        "options": options.map { ["id": $0.id, "label": $0.label] },
        "allow_none": allowNone
    ]
    guard let body = try? JSONSerialization.data(withJSONObject: payload) else {
        return JevChoiceResult(ok: false, choice_id: nil, choice_label: nil, option_letter: nil, confidence: nil, top3: nil, ms: nil, error: "encode_failed")
    }
    let (status, data, err) = jevHTTP(method: "POST", path: "/choice", body: body, timeoutSec: 20.0)
    if let data = data, let parsed = try? JSONDecoder().decode(JevChoiceResult.self, from: data) {
        return parsed
    }
    return JevChoiceResult(ok: false, choice_id: nil, choice_label: nil, option_letter: nil, confidence: nil, top3: nil, ms: nil, error: err ?? "http_\(status)")
}

func jevNoul(state: String, question: String) -> JevNoulResult {
    let ensured = ensureJevRunning()
    guard ensured.ok else {
        return JevNoulResult(ok: false, answer: nil, prob_yes: nil, prob_no: nil, confidence: nil, ms: ensured.wakeMs, error: ensured.detail)
    }

    let payload: [String: Any] = [
        "state": state,
        "question": question
    ]
    guard let body = try? JSONSerialization.data(withJSONObject: payload) else {
        return JevNoulResult(ok: false, answer: nil, prob_yes: nil, prob_no: nil, confidence: nil, ms: nil, error: "encode_failed")
    }
    let (status, data, err) = jevHTTP(method: "POST", path: "/noul", body: body, timeoutSec: 20.0)
    if let data = data, let parsed = try? JSONDecoder().decode(JevNoulResult.self, from: data) {
        return parsed
    }
    return JevNoulResult(ok: false, answer: nil, prob_yes: nil, prob_no: nil, confidence: nil, ms: nil, error: err ?? "http_\(status)")
}

func compactElementsState(_ elements: [UIElement], limit: Int = 80) -> String {
    return elements.prefix(limit).map { el in
        let role = el.role.map { "[\($0)]" } ?? ""
        return "\(el.id). \(el.text)\(role) @(\(el.x),\(el.y))"
    }.joined(separator: "\n")
}

func selectCandidatesForJev(elements: [UIElement], intent: String, limit: Int = 25) -> [UIElement] {
    let q = intent.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    let qChars = Set(q.filter { !$0.isWhitespace })
    let interactiveRoles: Set<String> = [
        "AXButton", "AXMenuItem", "AXMenuButton", "AXTab", "AXTextField",
        "AXTextArea", "AXSearchField", "AXCheckBox", "AXRadioButton", "AXPopUpButton", "AXLink"
    ]

    var deduped: [UIElement] = []
    for el in elements {
        let t = el.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty || t.count > 80 { continue }
        let isDup = deduped.contains { existing in
            existing.text == t && hypot(Double(existing.x - el.x), Double(existing.y - el.y)) < 16.0
        }
        if !isDup { deduped.append(el) }
    }

    let scored: [(score: Int, el: UIElement)] = deduped.map { el in
        let tl = el.text.lowercased()
        var s = 0
        if !q.isEmpty && tl == q { s += 100 }
        else if !q.isEmpty && (tl.contains(q) || q.contains(tl)) { s += 50 }
        if !qChars.isEmpty {
            let overlap = Set(tl).intersection(qChars).count
            s += overlap * 6
        }
        if let r = el.role, interactiveRoles.contains(r) { s += 15 }
        if el.source == "ocr" { s += 3 }
        if el.text.count <= 16 { s += 2 }
        return (s, el)
    }

    return scored
        .sorted { a, b in
            if a.score != b.score { return a.score > b.score }
            return a.el.id < b.el.id
        }
        .prefix(limit)
        .map { $0.el }
}
