import Foundation
import AppKit
import CoreGraphics
import Carbon.HIToolbox

func modifierFlags(_ modifiers: [String]?) -> CGEventFlags {
    var flags: CGEventFlags = []
    for raw in modifiers ?? [] {
        switch raw.lowercased() {
        case "cmd", "command", "meta", "super": flags.insert(.maskCommand)
        case "shift": flags.insert(.maskShift)
        case "alt", "opt", "option": flags.insert(.maskAlternate)
        case "ctrl", "control": flags.insert(.maskControl)
        default: break
        }
    }
    return flags
}

private func findRunningApp(_ query: String) -> NSRunningApplication? {
    let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
    let ql = q.lowercased()
    // Prefer regular GUI apps over background/tray helpers sharing the same bundle ID
    let all = NSWorkspace.shared.runningApplications
    let apps = all.filter { $0.activationPolicy == .regular } + all.filter { $0.activationPolicy != .regular }

    // 1. Exact bundle ID
    if let a = apps.first(where: { ($0.bundleIdentifier ?? "").lowercased() == ql }) { return a }
    // 2. Exact localized name
    if let a = apps.first(where: { ($0.localizedName ?? "").lowercased() == ql }) { return a }
    // 3. Exact bundle filename without .app
    if let a = apps.first(where: {
        let last = $0.bundleURL?.deletingPathExtension().lastPathComponent.lowercased() ?? ""
        return last == ql
    }) { return a }
    // 4. Substring match on localized name / bundle ID / filename
    return apps.first(where: {
        let name = ($0.localizedName ?? "").lowercased()
        let bid = ($0.bundleIdentifier ?? "").lowercased()
        let file = $0.bundleURL?.deletingPathExtension().lastPathComponent.lowercased() ?? ""
        return name.contains(ql) || bid.contains(ql) || file.contains(ql)
    })
}

private func findAppBundleURL(_ query: String) -> URL? {
    let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
    if q.hasSuffix(".app"), FileManager.default.fileExists(atPath: q) {
        return URL(fileURLWithPath: q)
    }
    if let byBid = NSWorkspace.shared.urlForApplication(withBundleIdentifier: q) {
        return byBid
    }
    let ql = q.lowercased()
    let dirs = [
        "/Applications",
        "/System/Applications",
        "/System/Applications/Utilities",
        (NSHomeDirectory() as NSString).appendingPathComponent("Applications")
    ]
    var candidates: [URL] = []
    for dir in dirs {
        let url = URL(fileURLWithPath: dir)
        guard let items = try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil) else { continue }
        for item in items where item.pathExtension.lowercased() == "app" {
            let base = item.deletingPathExtension().lastPathComponent.lowercased()
            if base == ql { return item }
            let bundle = Bundle(url: item)
            let display = ((bundle?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
                ?? (bundle?.object(forInfoDictionaryKey: "CFBundleName") as? String) ?? "").lowercased()
            let bid = (bundle?.bundleIdentifier ?? "").lowercased()
            if display == ql || bid == ql { return item }
            if base.contains(ql) || display.contains(ql) || bid.contains(ql) {
                candidates.append(item)
            }
        }
    }
    return candidates.first
}

func activateApp(nameOrBundleId: String, waitMs: Int = 3000) -> (ok: Bool, detail: String) {
    let start = nowMs()
    var targetApp = findRunningApp(nameOrBundleId)

    if targetApp == nil {
        guard let appURL = findAppBundleURL(nameOrBundleId) else {
            return (false, "app_not_found: \(nameOrBundleId)")
        }
        let cfg = NSWorkspace.OpenConfiguration()
        cfg.activates = true
        cfg.hidesOthers = false
        let sema = DispatchSemaphore(value: 0)
        var launched: NSRunningApplication?
        var launchErr: Error?
        NSWorkspace.shared.openApplication(at: appURL, configuration: cfg) { app, err in
            launched = app
            launchErr = err
            sema.signal()
        }
        _ = sema.wait(timeout: .now() + 8.0)
        if let err = launchErr {
            return (false, "launch_failed: \(err.localizedDescription)")
        }
        targetApp = launched ?? findRunningApp(nameOrBundleId)
    }

    guard let app = targetApp else {
        return (false, "app_failed_to_start: \(nameOrBundleId)")
    }

    if let url = app.bundleURL {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        proc.arguments = ["-a", url.path]
        try? proc.run()
        proc.waitUntilExit()
    } else if let bid = app.bundleIdentifier, !bid.isEmpty {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        proc.arguments = ["-b", bid]
        try? proc.run()
        proc.waitUntilExit()
    }
    app.unhide()
    app.activate(options: [.activateAllWindows])

    let targetBid = (app.bundleIdentifier ?? "").lowercased()
    while elapsedMs(since: start) < waitMs {
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
        if let front = liveFrontmostApp() {
            let frontBid = (front.bundleIdentifier ?? "").lowercased()
            if front.processIdentifier == app.processIdentifier || (front.activationPolicy == .regular && !targetBid.isEmpty && frontBid == targetBid) {
                return (true, "activated \(app.localizedName ?? nameOrBundleId) (\(app.bundleIdentifier ?? ""))")
            }
        }
        usleep(30_000)
        app.activate(options: [.activateAllWindows])
    }
    let current = liveFrontmostApp()?.localizedName ?? "unknown"
    return (false, "activate_timeout: target=\(app.localizedName ?? nameOrBundleId), front=\(current)")
}

func moveMouse(x: Double, y: Double) {
    let pt = CGPoint(x: x, y: y)
    let source = CGEventSource(stateID: .hidSystemState)
    let ev = CGEvent(mouseEventSource: source, mouseType: .mouseMoved, mouseCursorPosition: pt, mouseButton: .left)
    ev?.post(tap: .cghidEventTap)
}

func clickPoint(x: Double, y: Double, double: Bool = false, right: Bool = false, modifiers: [String]? = nil) {
    let pt = CGPoint(x: x, y: y)
    let flags = modifierFlags(modifiers)
    let source = CGEventSource(stateID: .hidSystemState)
    let downType: CGEventType = right ? .rightMouseDown : .leftMouseDown
    let upType: CGEventType = right ? .rightMouseUp : .leftMouseUp
    let btn: CGMouseButton = right ? .right : .left

    moveMouse(x: x, y: y)
    usleep(25_000)

    let clicks = double ? 2 : 1
    for i in 1...clicks {
        if let down = CGEvent(mouseEventSource: source, mouseType: downType, mouseCursorPosition: pt, mouseButton: btn) {
            down.flags = flags
            down.setIntegerValueField(.mouseEventClickState, value: Int64(i))
            down.post(tap: .cghidEventTap)
        }
        usleep(20_000)
        if let up = CGEvent(mouseEventSource: source, mouseType: upType, mouseCursorPosition: pt, mouseButton: btn) {
            up.flags = flags
            up.setIntegerValueField(.mouseEventClickState, value: Int64(i))
            up.post(tap: .cghidEventTap)
        }
        if i < clicks {
            usleep(40_000)
        }
    }
}

func dragPoints(from: CGPoint, to: CGPoint, durationMs: Int = 250, modifiers: [String]? = nil) {
    let flags = modifierFlags(modifiers)
    let source = CGEventSource(stateID: .hidSystemState)
    let steps = 16
    let stepDelay = useconds_t(max(4_000, (durationMs * 1000) / steps))

    moveMouse(x: Double(from.x), y: Double(from.y))
    usleep(25_000)
    if let down = CGEvent(mouseEventSource: source, mouseType: .leftMouseDown, mouseCursorPosition: from, mouseButton: .left) {
        down.flags = flags
        down.post(tap: .cghidEventTap)
    }
    usleep(20_000)

    for i in 1...steps {
        let t = CGFloat(i) / CGFloat(steps)
        let cur = CGPoint(x: from.x + (to.x - from.x) * t, y: from.y + (to.y - from.y) * t)
        if let drag = CGEvent(mouseEventSource: source, mouseType: .leftMouseDragged, mouseCursorPosition: cur, mouseButton: .left) {
            drag.flags = flags
            drag.post(tap: .cghidEventTap)
        }
        usleep(stepDelay)
    }
    if let up = CGEvent(mouseEventSource: source, mouseType: .leftMouseUp, mouseCursorPosition: to, mouseButton: .left) {
        up.flags = flags
        up.post(tap: .cghidEventTap)
    }
}

func scrollAt(x: Double?, y: Double?, dx: Int32, dy: Int32) {
    if let mx = x, let my = y {
        moveMouse(x: mx, y: my)
        usleep(20_000)
    }
    let source = CGEventSource(stateID: .hidSystemState)
    if let ev = CGEvent(scrollWheelEvent2Source: source, units: .pixel, wheelCount: 2, wheel1: dy, wheel2: dx, wheel3: 0) {
        ev.post(tap: .cghidEventTap)
    }
}

private let keyCodeMap: [String: CGKeyCode] = [
    "a": CGKeyCode(kVK_ANSI_A), "b": CGKeyCode(kVK_ANSI_B), "c": CGKeyCode(kVK_ANSI_C),
    "d": CGKeyCode(kVK_ANSI_D), "e": CGKeyCode(kVK_ANSI_E), "f": CGKeyCode(kVK_ANSI_F),
    "g": CGKeyCode(kVK_ANSI_G), "h": CGKeyCode(kVK_ANSI_H), "i": CGKeyCode(kVK_ANSI_I),
    "j": CGKeyCode(kVK_ANSI_J), "k": CGKeyCode(kVK_ANSI_K), "l": CGKeyCode(kVK_ANSI_L),
    "m": CGKeyCode(kVK_ANSI_M), "n": CGKeyCode(kVK_ANSI_N), "o": CGKeyCode(kVK_ANSI_O),
    "p": CGKeyCode(kVK_ANSI_P), "q": CGKeyCode(kVK_ANSI_Q), "r": CGKeyCode(kVK_ANSI_R),
    "s": CGKeyCode(kVK_ANSI_S), "t": CGKeyCode(kVK_ANSI_T), "u": CGKeyCode(kVK_ANSI_U),
    "v": CGKeyCode(kVK_ANSI_V), "w": CGKeyCode(kVK_ANSI_W), "x": CGKeyCode(kVK_ANSI_X),
    "y": CGKeyCode(kVK_ANSI_Y), "z": CGKeyCode(kVK_ANSI_Z),
    "0": CGKeyCode(kVK_ANSI_0), "1": CGKeyCode(kVK_ANSI_1), "2": CGKeyCode(kVK_ANSI_2),
    "3": CGKeyCode(kVK_ANSI_3), "4": CGKeyCode(kVK_ANSI_4), "5": CGKeyCode(kVK_ANSI_5),
    "6": CGKeyCode(kVK_ANSI_6), "7": CGKeyCode(kVK_ANSI_7), "8": CGKeyCode(kVK_ANSI_8),
    "9": CGKeyCode(kVK_ANSI_9),
    "return": CGKeyCode(kVK_Return), "enter": CGKeyCode(kVK_Return),
    "escape": CGKeyCode(kVK_Escape), "esc": CGKeyCode(kVK_Escape),
    "tab": CGKeyCode(kVK_Tab), "space": CGKeyCode(kVK_Space),
    "delete": CGKeyCode(kVK_Delete), "backspace": CGKeyCode(kVK_Delete),
    "forwarddelete": CGKeyCode(kVK_ForwardDelete),
    "left": CGKeyCode(kVK_LeftArrow), "right": CGKeyCode(kVK_RightArrow),
    "up": CGKeyCode(kVK_UpArrow), "down": CGKeyCode(kVK_DownArrow),
    "home": CGKeyCode(kVK_Home), "end": CGKeyCode(kVK_End),
    "pageup": CGKeyCode(kVK_PageUp), "pagedown": CGKeyCode(kVK_PageDown),
    "f1": CGKeyCode(kVK_F1), "f2": CGKeyCode(kVK_F2), "f3": CGKeyCode(kVK_F3),
    "f4": CGKeyCode(kVK_F4), "f5": CGKeyCode(kVK_F5), "f6": CGKeyCode(kVK_F6),
    "f7": CGKeyCode(kVK_F7), "f8": CGKeyCode(kVK_F8), "f9": CGKeyCode(kVK_F9),
    "f10": CGKeyCode(kVK_F10), "f11": CGKeyCode(kVK_F11), "f12": CGKeyCode(kVK_F12),
    "-": CGKeyCode(kVK_ANSI_Minus), "=": CGKeyCode(kVK_ANSI_Equal),
    "[": CGKeyCode(kVK_ANSI_LeftBracket), "]": CGKeyCode(kVK_ANSI_RightBracket),
    "\\": CGKeyCode(kVK_ANSI_Backslash), ";": CGKeyCode(kVK_ANSI_Semicolon),
    "'": CGKeyCode(kVK_ANSI_Quote), ",": CGKeyCode(kVK_ANSI_Comma),
    ".": CGKeyCode(kVK_ANSI_Period), "/": CGKeyCode(kVK_ANSI_Slash),
    "`": CGKeyCode(kVK_ANSI_Grave)
]

func pressKey(key: String, modifiers: [String]? = nil, repeatCount: Int = 1) -> (ok: Bool, detail: String) {
    let k = key.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    guard let code = keyCodeMap[k] else {
        return (false, "unknown_key: \(key)")
    }
    let flags = modifierFlags(modifiers)
    let source = CGEventSource(stateID: .hidSystemState)
    let times = max(1, repeatCount)
    for _ in 0..<times {
        if let down = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: true) {
            down.flags = flags
            down.post(tap: .cghidEventTap)
        }
        usleep(12_000)
        if let up = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: false) {
            up.flags = flags
            up.post(tap: .cghidEventTap)
        }
        if times > 1 {
            usleep(20_000)
        }
    }
    return (true, "pressed \(key) x\(times)")
}

func pasteText(text: String, clearFirst: Bool = false, enter: Bool = false, restoreClipboard: Bool = true) {
    let pb = NSPasteboard.general
    let previous = restoreClipboard ? pb.string(forType: .string) : nil

    if clearFirst {
        _ = pressKey(key: "a", modifiers: ["cmd"])
        usleep(40_000)
        _ = pressKey(key: "backspace")
        usleep(40_000)
    }

    pb.clearContents()
    pb.setString(text, forType: .string)
    usleep(30_000)
    _ = pressKey(key: "v", modifiers: ["cmd"])
    usleep(160_000)

    if enter {
        _ = pressKey(key: "return")
        usleep(40_000)
    }

    if restoreClipboard, let prev = previous {
        pb.clearContents()
        pb.setString(prev, forType: .string)
    }
}

func typeText(text: String, enter: Bool = false) {
    let isShortSingleLineASCII = text.count <= 30 && !text.contains("\n") && !text.contains("\r") && text.allSatisfy { $0.isASCII }
    if !isShortSingleLineASCII {
        pasteText(text: text, clearFirst: false, enter: enter, restoreClipboard: true)
        return
    }
    let source = CGEventSource(stateID: .hidSystemState)
    let utf16 = Array(text.utf16)
    var idx = 0
    while idx < utf16.count {
        let end = min(idx + 12, utf16.count)
        let chunk = Array(utf16[idx..<end])
        if let down = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: true) {
            down.keyboardSetUnicodeString(stringLength: chunk.count, unicodeString: chunk)
            down.post(tap: .cghidEventTap)
        }
        if let up = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: false) {
            up.keyboardSetUnicodeString(stringLength: chunk.count, unicodeString: chunk)
            up.post(tap: .cghidEventTap)
        }
        usleep(12_000)
        idx = end
    }
    if enter {
        usleep(30_000)
        _ = pressKey(key: "return")
    }
}
