import Foundation
import AppKit
import ApplicationServices
import CoreGraphics
import Vision

struct OCRLine {
    let text: String
    let candidate: VNRecognizedText
    let box: CGRect // logical screen rect (top-left origin)
    let conf: Double
}

func visionBoxToLogical(_ box: CGRect, logicalRect: CGRect) -> CGRect {
    let lx = logicalRect.minX + box.origin.x * logicalRect.width
    let ly = logicalRect.minY + (1.0 - (box.origin.y + box.height)) * logicalRect.height
    let lw = box.width * logicalRect.width
    let lh = box.height * logicalRect.height
    return CGRect(x: lx, y: ly, width: lw, height: lh)
}

func runVisionOCR(image: CGImage, logicalRect: CGRect, fast: Bool = false) -> [OCRLine] {
    var lines: [OCRLine] = []
    let request = VNRecognizeTextRequest { req, _ in
        guard let obs = req.results as? [VNRecognizedTextObservation] else { return }
        for ob in obs {
            guard let top = ob.topCandidates(1).first else { continue }
            let trimmed = top.string.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let rect = visionBoxToLogical(ob.boundingBox, logicalRect: logicalRect)
            lines.append(OCRLine(text: trimmed, candidate: top, box: rect, conf: Double(top.confidence)))
        }
    }
    request.recognitionLevel = fast ? .fast : .accurate
    request.recognitionLanguages = ["zh-Hans", "en-US", "zh-Hant"]
    request.usesLanguageCorrection = true

    let handler = VNImageRequestHandler(cgImage: image, options: [:])
    try? handler.perform([request])

    lines.sort { a, b in
        let ay = Int(round(a.box.midY / 12.0))
        let by = Int(round(b.box.midY / 12.0))
        if ay != by { return ay < by }
        return a.box.minX < b.box.minX
    }
    return lines
}

private func axCopyAttribute(_ el: AXUIElement, _ attr: String) -> CFTypeRef? {
    var val: CFTypeRef?
    let err = AXUIElementCopyAttributeValue(el, attr as CFString, &val)
    return err == .success ? val : nil
}

private func axStringAttr(_ el: AXUIElement, _ attr: String) -> String? {
    guard let val = axCopyAttribute(el, attr) else { return nil }
    if let s = val as? String {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }
    return nil
}

private func axFrame(_ el: AXUIElement) -> CGRect? {
    guard let posVal = axCopyAttribute(el, kAXPositionAttribute),
          let sizeVal = axCopyAttribute(el, kAXSizeAttribute) else {
        return nil
    }
    var pt = CGPoint.zero
    var sz = CGSize.zero
    guard CFGetTypeID(posVal) == AXValueGetTypeID(),
          CFGetTypeID(sizeVal) == AXValueGetTypeID(),
          AXValueGetValue(posVal as! AXValue, .cgPoint, &pt),
          AXValueGetValue(sizeVal as! AXValue, .cgSize, &sz) else {
        return nil
    }
    guard sz.width > 1, sz.height > 1 else { return nil }
    return CGRect(origin: pt, size: sz)
}

func liveFrontmostApp() -> NSRunningApplication? {
    let sysWide = AXUIElementCreateSystemWide()
    var focusedVal: CFTypeRef?
    if AXUIElementCopyAttributeValue(sysWide, kAXFocusedApplicationAttribute as CFString, &focusedVal) == .success,
       let val = focusedVal,
       CFGetTypeID(val) == AXUIElementGetTypeID() {
        var pid: pid_t = 0
        if AXUIElementGetPid(val as! AXUIElement, &pid) == .success, pid > 0,
           let app = NSRunningApplication(processIdentifier: pid) {
            return app
        }
    }
    if let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] {
        for item in list {
            let layer = (item[kCGWindowLayer as String] as? Int) ?? 0
            if layer != 0 { continue }
            guard let boundsDict = item[kCGWindowBounds as String] as? [String: Any],
                  let bw = (boundsDict["Width"] as? NSNumber)?.doubleValue,
                  let bh = (boundsDict["Height"] as? NSNumber)?.doubleValue,
                  bw >= 40, bh >= 40,
                  let pidNum = item[kCGWindowOwnerPID as String] as? NSNumber else { continue }
            if let app = NSRunningApplication(processIdentifier: pidNum.int32Value) {
                return app
            }
        }
    }
    return NSWorkspace.shared.frontmostApplication
}

func readFrontmostAX(maxElements: Int = 200, timeBudgetMs: Int = 150) -> [UIElement] {
    guard AXIsProcessTrusted(),
          let front = liveFrontmostApp() else {
        return []
    }
    let start = nowMs()
    let metrics = displayMetrics()
    let displayRect = CGRect(x: 0, y: 0, width: metrics.width, height: metrics.height)
    let appEl = AXUIElementCreateApplication(front.processIdentifier)

    var queue: [AXUIElement] = []
    if let focusedWin = axCopyAttribute(appEl, kAXFocusedWindowAttribute) {
        queue.append(focusedWin as! AXUIElement)
    }
    if let wins = axCopyAttribute(appEl, kAXWindowsAttribute) as? [AXUIElement] {
        for w in wins {
            if queue.count < 4 { queue.append(w) }
        }
    }
    if queue.isEmpty {
        queue.append(appEl)
    }

    let interactiveRoles: Set<String> = [
        "AXButton", "AXTextField", "AXTextArea", "AXSearchField", "AXCheckBox",
        "AXRadioButton", "AXPopUpButton", "AXComboBox", "AXMenuItem", "AXMenuButton",
        "AXTab", "AXLink", "AXSlider", "AXIncrementor", "AXStaticText", "AXRow", "AXCell"
    ]

    var results: [UIElement] = []
    var head = 0
    var nextId = 1

    while head < queue.count && results.count < maxElements {
        if elapsedMs(since: start) >= timeBudgetMs { break }
        let el = queue[head]
        head += 1

        let role = axStringAttr(el, kAXRoleAttribute)
        let title = axStringAttr(el, kAXTitleAttribute)
        let desc = axStringAttr(el, kAXDescriptionAttribute)
        let help = axStringAttr(el, kAXHelpAttribute)
        var label = title ?? desc ?? help
        if label == nil, let roleStr = role,
           ["AXStaticText", "AXTextField", "AXTextArea", "AXSearchField"].contains(roleStr),
           let valStr = axStringAttr(el, kAXValueAttribute),
           valStr.count <= 120 {
            label = valStr
        }

        if let text = label, let frame = axFrame(el) {
            let clipped = frame.intersection(displayRect)
            if !clipped.isNull && clipped.width > 2 && clipped.height > 2 {
                if role == nil || interactiveRoles.contains(role!) || title != nil || desc != nil {
                    results.append(UIElement(
                        id: nextId,
                        source: "ax",
                        text: text.count > 120 ? String(text.prefix(120)) : text,
                        role: role,
                        x: Int(round(clipped.midX)),
                        y: Int(round(clipped.midY)),
                        w: Int(round(clipped.width)),
                        h: Int(round(clipped.height)),
                        conf: 1.0
                    ))
                    nextId += 1
                }
            }
        }

        if queue.count < maxElements * 8,
           let children = axCopyAttribute(el, kAXChildrenAttribute) as? [AXUIElement] {
            for child in children {
                queue.append(child)
                if queue.count >= maxElements * 8 { break }
            }
        }
    }

    return results
}

func listVisibleWindows() -> [WindowInfo] {
    let frontPid = liveFrontmostApp()?.processIdentifier
    guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
        return []
    }
    var out: [WindowInfo] = []
    for item in list {
        let layer = (item[kCGWindowLayer as String] as? Int) ?? 0
        guard layer == 0 else { continue }
        guard let pidNum = item[kCGWindowOwnerPID as String] as? NSNumber else { continue }
        let pid = pidNum.int32Value
        guard let boundsDict = item[kCGWindowBounds as String] as? [String: Any],
              let bx = (boundsDict["X"] as? NSNumber)?.doubleValue,
              let by = (boundsDict["Y"] as? NSNumber)?.doubleValue,
              let bw = (boundsDict["Width"] as? NSNumber)?.doubleValue,
              let bh = (boundsDict["Height"] as? NSNumber)?.doubleValue,
              bw >= 40, bh >= 40 else { continue }
        let ownerName = (item[kCGWindowOwnerName as String] as? String) ?? ""
        let title = (item[kCGWindowName as String] as? String) ?? ""
        let bundleId = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier ?? ""
        out.append(WindowInfo(
            app: ownerName,
            bundle_id: bundleId,
            pid: pid,
            title: title,
            x: Int(round(bx)),
            y: Int(round(by)),
            w: Int(round(bw)),
            h: Int(round(bh)),
            frontmost: (pid == frontPid)
        ))
    }
    return out
}

func frontmostWindowBounds() -> CGRect? {
    let metrics = displayMetrics()
    let displayRect = CGRect(x: 0, y: 0, width: metrics.width, height: metrics.height)
    let wins = listVisibleWindows().filter { $0.frontmost }
    guard let best = wins.max(by: { ($0.w * $0.h) < ($1.w * $1.h) }) else { return nil }
    let r = CGRect(x: best.x, y: best.y, width: best.w, height: best.h).intersection(displayRect)
    return (!r.isNull && r.width > 40 && r.height > 40) ? r : nil
}

private func normalizeText(_ s: String) -> String {
    return s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
}

func mergeElements(ocrLines: [OCRLine], axElements: [UIElement]) -> [UIElement] {
    var merged: [UIElement] = []
    var nextId = 1

    for line in ocrLines {
        merged.append(UIElement(
            id: nextId,
            source: "ocr",
            text: line.text,
            role: nil,
            x: Int(round(line.box.midX)),
            y: Int(round(line.box.midY)),
            w: Int(round(line.box.width)),
            h: Int(round(line.box.height)),
            conf: Double(String(format: "%.2f", line.conf))
        ))
        nextId += 1
    }

    for ax in axElements {
        let axNorm = normalizeText(ax.text)
        let isDup = merged.contains { existing in
            let dist = hypot(Double(existing.x - ax.x), Double(existing.y - ax.y))
            return dist <= 18.0 && normalizeText(existing.text) == axNorm
        }
        if !isDup {
            merged.append(UIElement(
                id: nextId,
                source: "ax",
                text: ax.text,
                role: ax.role,
                x: ax.x,
                y: ax.y,
                w: ax.w,
                h: ax.h,
                conf: ax.conf
            ))
            nextId += 1
        }
    }
    return merged
}

struct TextMatch {
    let source: String
    let text: String
    let x: Int
    let y: Int
    let w: Int
    let h: Int
}

private func expandedContextRegion(for region: CGRect?) -> CGRect? {
    guard let r = region else { return nil }
    guard r.width < 320 || r.height < 180 else { return r }
    let metrics = displayMetrics()
    let displayRect = CGRect(x: 0, y: 0, width: metrics.width, height: metrics.height)
    let expanded = r.insetBy(dx: -100, dy: -60).intersection(displayRect)
    return (!expanded.isNull && expanded.width > 1 && expanded.height > 1) ? expanded : r
}

func findTextMatchWithElements(
    query: String,
    exact: Bool = false,
    occurrence: Int = 0,
    region: CGRect? = nil,
    includeAX: Bool = true,
    fast: Bool = false
) -> (match: TextMatch?, frontApp: String?, elements: [UIElement]) {
    let qNorm = normalizeText(query)
    guard !qNorm.isEmpty else { return (nil, nil, []) }

    let frontApp = liveFrontmostApp()?.localizedName
    let ocrRegion = expandedContextRegion(for: region)
    var filteredLines: [OCRLine] = []

    if let (img, logicalRect, _) = try? captureForegroundDisplay(region: ocrRegion) {
        let lines = runVisionOCR(image: img, logicalRect: logicalRect, fast: fast)
        filteredLines = (region == nil) ? lines : lines.filter { line in
            region!.contains(CGPoint(x: line.box.midX, y: line.box.midY))
        }
        var exactMatches: [TextMatch] = []
        var subMatches: [TextMatch] = []

        for line in filteredLines {
            let lineNorm = normalizeText(line.text)
            if lineNorm == qNorm {
                exactMatches.append(TextMatch(
                    source: "ocr",
                    text: line.text,
                    x: Int(round(line.box.midX)),
                    y: Int(round(line.box.midY)),
                    w: Int(round(line.box.width)),
                    h: Int(round(line.box.height))
                ))
            } else if !exact, let range = line.candidate.string.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) {
                let targetRect: CGRect
                if let subObs = try? line.candidate.boundingBox(for: range) {
                    let subRect = visionBoxToLogical(subObs.boundingBox, logicalRect: logicalRect)
                    if subRect.width >= 4 && subRect.height >= 4 && line.box.insetBy(dx: -24, dy: -24).intersects(subRect) {
                        targetRect = subRect
                    } else {
                        targetRect = line.box
                    }
                } else {
                    targetRect = line.box
                }
                subMatches.append(TextMatch(
                    source: "ocr",
                    text: String(line.candidate.string[range]),
                    x: Int(round(targetRect.midX)),
                    y: Int(round(targetRect.midY)),
                    w: Int(round(targetRect.width)),
                    h: Int(round(targetRect.height))
                ))
            }
        }

        let candidates = !exactMatches.isEmpty ? exactMatches : subMatches
        if !candidates.isEmpty {
            let picked = (occurrence < 0) ? candidates.last : (occurrence < candidates.count ? candidates[occurrence] : candidates.last)
            return (picked, frontApp, [])
        }
    }

    var filteredAX: [UIElement] = []
    if includeAX {
        let ax = readFrontmostAX(maxElements: 240, timeBudgetMs: 180)
        filteredAX = (region == nil) ? ax : ax.filter { region!.contains(CGPoint(x: $0.x, y: $0.y)) }
        var exactMatches: [TextMatch] = []
        var subMatches: [TextMatch] = []
        for el in filteredAX {
            let n = normalizeText(el.text)
            if n == qNorm {
                exactMatches.append(TextMatch(source: "ax", text: el.text, x: el.x, y: el.y, w: el.w, h: el.h))
            } else if !exact && n.contains(qNorm) {
                subMatches.append(TextMatch(source: "ax", text: el.text, x: el.x, y: el.y, w: el.w, h: el.h))
            }
        }
        let candidates = !exactMatches.isEmpty ? exactMatches : subMatches
        if !candidates.isEmpty {
            let picked = (occurrence < 0) ? candidates.last : (occurrence < candidates.count ? candidates[occurrence] : candidates.last)
            return (picked, frontApp, [])
        }
    }

    let merged = mergeElements(ocrLines: filteredLines, axElements: filteredAX)
    return (nil, frontApp, merged)
}

func findTextMatch(
    query: String,
    exact: Bool = false,
    occurrence: Int = 0,
    region: CGRect? = nil,
    includeAX: Bool = true,
    fast: Bool = false
) -> TextMatch? {
    return findTextMatchWithElements(
        query: query,
        exact: exact,
        occurrence: occurrence,
        region: region,
        includeAX: includeAX,
        fast: fast
    ).match
}

func scanScreen(
    region: CGRect? = nil,
    frontWindow: Bool = false,
    includeAX: Bool = true,
    screenshot: Bool = false,
    annotate: Bool = false,
    maxWidth: Int = 1280,
    screenshotPath: String? = nil,
    fast: Bool = false
) -> ScanResult {
    let t0 = nowMs()
    let metrics = displayMetrics()
    let front = liveFrontmostApp()
    let effectiveRegion = region ?? (frontWindow ? frontmostWindowBounds() : nil)

    let capStart = nowMs()
    guard let (img, logicalRect, _) = try? captureForegroundDisplay(region: effectiveRegion) else {
        return ScanResult(
            ok: false,
            display_width: Int(round(metrics.width)),
            display_height: Int(round(metrics.height)),
            scale: metrics.scale,
            front_app: front?.localizedName,
            front_bundle_id: front?.bundleIdentifier,
            capture_ms: elapsedMs(since: capStart),
            ocr_ms: 0,
            ax_ms: 0,
            total_ms: elapsedMs(since: t0),
            element_count: 0,
            elements: [],
            screenshot_path: nil,
            screenshot_base64: nil,
            error: "capture_failed"
        )
    }
    let capMs = elapsedMs(since: capStart)

    let ocrStart = nowMs()
    let ocrLines = runVisionOCR(image: img, logicalRect: logicalRect, fast: fast)
    let ocrMs = elapsedMs(since: ocrStart)

    var axMs = 0
    var axEls: [UIElement] = []
    if includeAX {
        let axStart = nowMs()
        axEls = readFrontmostAX(maxElements: 200, timeBudgetMs: 150)
        if let r = effectiveRegion {
            axEls = axEls.filter { r.contains(CGPoint(x: $0.x, y: $0.y)) }
        }
        axMs = elapsedMs(since: axStart)
    }

    let merged = mergeElements(ocrLines: ocrLines, axElements: axEls)
    var shotPath: String? = nil
    var shotB64: String? = nil
    if screenshot || annotate || screenshotPath != nil {
        let (p, b) = saveAnnotatedJPEG(
            image: img,
            logicalRect: logicalRect,
            elements: merged,
            maxWidth: maxWidth,
            annotate: annotate,
            outPath: screenshotPath
        )
        shotPath = p
        shotB64 = b
    }

    return ScanResult(
        ok: true,
        display_width: Int(round(metrics.width)),
        display_height: Int(round(metrics.height)),
        scale: metrics.scale,
        front_app: front?.localizedName,
        front_bundle_id: front?.bundleIdentifier,
        capture_ms: capMs,
        ocr_ms: ocrMs,
        ax_ms: axMs,
        total_ms: elapsedMs(since: t0),
        element_count: merged.count,
        elements: merged,
        screenshot_path: shotPath,
        screenshot_base64: shotB64,
        error: nil
    )
}
