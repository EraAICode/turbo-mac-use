import Foundation
import CoreGraphics

var gCancelled: sig_atomic_t = 0

private func elementsFingerprint(_ elements: [UIElement]) -> String {
    return elements
        .map { "\($0.source)|\($0.text)|\($0.x / 12)|\($0.y / 12)" }
        .sorted()
        .joined(separator: ";")
}

private func runJevClickFallback(
    intent: String,
    step: StepSpec,
    effectiveRegion: CGRect?,
    defaultMinConf: Double,
    tag: String,
    preScanned: (frontApp: String?, elements: [UIElement])? = nil
) -> (ok: Bool, detail: String) {
    let minConf = step.min_conf ?? defaultMinConf
    let frontApp: String?
    let elements: [UIElement]
    if let pre = preScanned, !pre.elements.isEmpty {
        frontApp = pre.frontApp
        elements = pre.elements
    } else {
        let scan = scanScreen(
            region: effectiveRegion,
            frontWindow: false,
            includeAX: step.include_ax ?? true,
            screenshot: false,
            annotate: false,
            fast: step.fast ?? false
        )
        guard scan.ok else {
            return (false, "scan_failed: \(scan.error ?? "unknown")")
        }
        frontApp = scan.front_app
        elements = scan.elements
    }
    let candidates = selectCandidatesForJev(elements: elements, intent: intent, limit: 25)
    guard !candidates.isEmpty else {
        return (false, "no_ui_candidates")
    }
    let opts = candidates.map { el in
        let label = el.role.map { "\(el.text) [\($0)]" } ?? el.text
        return JevOption(id: "\(el.id)", label: label)
    }
    let state = "App: \(frontApp ?? "unknown")\n" + compactElementsState(candidates, limit: 25)
    let res = jevChoose(state: state, instruction: intent, options: opts, allowNone: true)
    guard res.ok, let cid = res.choice_id else {
        return (false, "jev_error: \(res.error ?? "unknown")")
    }
    let conf = res.confidence ?? 0.0
    if cid == "NONE" || conf < minConf {
        let topStr = (res.top3 ?? []).map { "\($0.text)(\(String(format: "%.2f", $0.prob)))" }.joined(separator: ", ")
        return (false, "jev_low_conf: choice=\(cid) conf=\(String(format: "%.2f", conf))<\(String(format: "%.2f", minConf)) top=[\(topStr)] (\(res.ms ?? 0)ms)")
    }
    guard let targetEl = candidates.first(where: { "\($0.id)" == cid }) else {
        return (false, "jev_invalid_id: \(cid)")
    }
    let ox = (step.offset?.count == 2) ? step.offset![0] : 0
    let oy = (step.offset?.count == 2) ? step.offset![1] : 0
    let tx = Double(targetEl.x + ox)
    let ty = Double(targetEl.y + oy)
    clickPoint(x: tx, y: ty, double: step.double ?? false, right: step.right ?? false, modifiers: step.modifiers)
    return (true, "\(tag) '\(targetEl.text)' at (\(Int(tx)),\(Int(ty))) conf=\(String(format: "%.2f", conf)) jev=\(res.ms ?? 0)ms")
}

func runBatch(
    steps: [StepSpec],
    screenshotOnError: Bool = true,
    wantFinalScan: Bool = false
) -> BatchResult {
    let batchStart = nowMs()
    var reports: [StepReport] = []
    var lastScan: ScanResult? = nil

    for (idx, step) in steps.enumerated() {
        if gCancelled != 0 {
            reports.append(StepReport(index: idx, op: step.op, ok: false, ms: 0, detail: "cancelled"))
            return BatchResult(
                ok: false,
                total_ms: elapsedMs(since: batchStart),
                completed: reports.filter { $0.ok }.count,
                total_steps: steps.count,
                steps: reports,
                final_scan: nil,
                failure_scan: nil
            )
        }

        let sStart = nowMs()
        let op = step.op.lowercased()
        let region = parseRegion(step.region)
        let effectiveRegion = region ?? ((step.front_window ?? false) ? frontmostWindowBounds() : nil)
        var ok = true
        var detail = ""

        switch op {
        case "activate":
            guard let target = step.app, !target.isEmpty else {
                ok = false; detail = "missing app"
                break
            }
            let r = activateApp(nameOrBundleId: target, waitMs: step.timeout_ms ?? 3000)
            ok = r.ok; detail = r.detail

        case "wait_text":
            guard let query = step.text, !query.isEmpty else {
                ok = false; detail = "missing text"
                break
            }
            let timeout = step.timeout_ms ?? 5000
            let poll = max(100, step.poll_ms ?? 250)
            var found: TextMatch? = nil
            while elapsedMs(since: sStart) < timeout && gCancelled == 0 {
                if let m = findTextMatch(
                    query: query,
                    exact: step.exact ?? false,
                    occurrence: step.occurrence ?? 0,
                    region: effectiveRegion,
                    includeAX: step.include_ax ?? true,
                    fast: step.fast ?? false
                ) {
                    found = m
                    break
                }
                usleep(useconds_t(poll * 1000))
            }
            if let m = found {
                ok = true; detail = "found '\(m.text)' (\(m.source)) at (\(m.x),\(m.y))"
            } else if step.question != nil || step.fallback_jev == true {
                let scan = scanScreen(
                    region: effectiveRegion,
                    frontWindow: false,
                    includeAX: step.include_ax ?? true,
                    screenshot: false,
                    annotate: false,
                    fast: step.fast ?? false
                )
                if scan.ok {
                    let q = step.question ?? "屏幕上是否已经显示或完成了「\(query)」？"
                    let state = "App: \(scan.front_app ?? "unknown")\n" + compactElementsState(scan.elements, limit: 80)
                    let res = jevNoul(state: state, question: q)
                    let conf = res.confidence ?? 0.0
                    let minConf = step.min_conf ?? 0.65
                    if res.ok && res.answer == true && conf >= minConf {
                        ok = true
                        detail = "found (jev-fallback) p_yes=\(String(format: "%.2f", res.prob_yes ?? 0.0)) conf=\(String(format: "%.2f", conf)) jev=\(res.ms ?? 0)ms"
                    } else {
                        ok = false
                        detail = "wait_text timeout: '\(query)' (jev answer=\(res.answer.map { String($0) } ?? "nil") conf=\(String(format: "%.2f", conf)))"
                    }
                } else {
                    ok = false; detail = "wait_text timeout: '\(query)'"
                }
            } else {
                ok = false; detail = "wait_text timeout: '\(query)'"
            }

        case "wait_gone":
            guard let query = step.text, !query.isEmpty else {
                ok = false; detail = "missing text"
                break
            }
            let timeout = step.timeout_ms ?? 5000
            let poll = max(100, step.poll_ms ?? 250)
            var gone = false
            while elapsedMs(since: sStart) < timeout && gCancelled == 0 {
                if findTextMatch(
                    query: query,
                    exact: step.exact ?? false,
                    occurrence: 0,
                    region: effectiveRegion,
                    includeAX: step.include_ax ?? true,
                    fast: step.fast ?? false
                ) == nil {
                    gone = true
                    break
                }
                usleep(useconds_t(poll * 1000))
            }
            if gone {
                ok = true; detail = "gone: '\(query)'"
            } else {
                ok = false; detail = "wait_gone timeout: '\(query)'"
            }

        case "click_text", "hover_text":
            guard let query = step.text, !query.isEmpty else {
                ok = false; detail = "missing text"
                break
            }
            let timeout = step.timeout_ms ?? 3000
            let poll = max(100, step.poll_ms ?? 250)
            let allowJev = (op == "click_text") && (step.fallback_jev ?? !(step.exact ?? false))
            var found: TextMatch? = nil
            var lastFP = ""
            var stablePolls = 0
            var lastJevTriedFP: String? = nil
            var lastJevFailure: String? = nil
            var latestScan: (frontApp: String?, elements: [UIElement])? = nil
            var earlyJevDone = false

            while elapsedMs(since: sStart) < timeout && gCancelled == 0 {
                let probe = findTextMatchWithElements(
                    query: query,
                    exact: step.exact ?? false,
                    occurrence: step.occurrence ?? 0,
                    region: effectiveRegion,
                    includeAX: step.include_ax ?? true,
                    fast: step.fast ?? false
                )
                if let m = probe.match {
                    found = m
                    break
                }
                if allowJev {
                    latestScan = (probe.frontApp, probe.elements)
                    if !probe.elements.isEmpty {
                        let fp = elementsFingerprint(probe.elements)
                        if fp == lastFP {
                            stablePolls += 1
                        } else {
                            lastFP = fp
                            stablePolls = 1
                        }
                        if stablePolls >= 2 && fp != lastJevTriedFP {
                            lastJevTriedFP = fp
                            let fb = runJevClickFallback(
                                intent: query,
                                step: step,
                                effectiveRegion: effectiveRegion,
                                defaultMinConf: 0.65,
                                tag: "clicked (jev-fallback)",
                                preScanned: latestScan
                            )
                            if fb.ok {
                                ok = true; detail = fb.detail; earlyJevDone = true
                                break
                            }
                            lastJevFailure = fb.detail
                        }
                    } else {
                        lastFP = ""
                        stablePolls = 0
                    }
                }
                let remaining = timeout - elapsedMs(since: sStart)
                if remaining <= 0 { break }
                usleep(useconds_t(min(poll, remaining) * 1000))
            }
            if earlyJevDone {
                // Already handled by early JEV fallback
            } else if let m = found {
                let ox = (step.offset?.count == 2) ? step.offset![0] : 0
                let oy = (step.offset?.count == 2) ? step.offset![1] : 0
                let tx = Double(m.x + ox)
                let ty = Double(m.y + oy)
                if op == "hover_text" {
                    moveMouse(x: tx, y: ty)
                    detail = "hovered '\(m.text)' (\(m.source)) at (\(Int(tx)),\(Int(ty)))"
                } else {
                    clickPoint(x: tx, y: ty, double: step.double ?? false, right: step.right ?? false, modifiers: step.modifiers)
                    detail = "clicked '\(m.text)' (\(m.source)) at (\(Int(tx)),\(Int(ty)))"
                }
                ok = true
            } else if allowJev {
                if let ls = latestScan, !ls.elements.isEmpty,
                   elementsFingerprint(ls.elements) == lastJevTriedFP,
                   let fail = lastJevFailure {
                    ok = false; detail = fail
                } else {
                    let fb = runJevClickFallback(
                        intent: query,
                        step: step,
                        effectiveRegion: effectiveRegion,
                        defaultMinConf: 0.65,
                        tag: "clicked (jev-fallback)",
                        preScanned: latestScan
                    )
                    ok = fb.ok; detail = fb.detail
                }
            } else {
                ok = false; detail = "text_not_found: '\(query)'"
            }

        case "click":
            guard let x = step.x, let y = step.y else {
                ok = false; detail = "missing x/y"
                break
            }
            clickPoint(x: x, y: y, double: step.double ?? false, right: step.right ?? false, modifiers: step.modifiers)
            ok = true; detail = "clicked (\(Int(round(x))),\(Int(round(y))))"

        case "hover":
            guard let x = step.x, let y = step.y else {
                ok = false; detail = "missing x/y"
                break
            }
            moveMouse(x: x, y: y)
            ok = true; detail = "hovered (\(Int(round(x))),\(Int(round(y))))"

        case "drag":
            guard let f = step.from, f.count == 2, let t = step.to, t.count == 2 else {
                ok = false; detail = "missing from/to [x,y]"
                break
            }
            dragPoints(
                from: CGPoint(x: f[0], y: f[1]),
                to: CGPoint(x: t[0], y: t[1]),
                durationMs: step.duration_ms ?? 250,
                modifiers: step.modifiers
            )
            ok = true; detail = "dragged (\(Int(f[0])),\(Int(f[1]))) -> (\(Int(t[0])),\(Int(t[1])))"

        case "scroll":
            scrollAt(x: step.x, y: step.y, dx: step.dx ?? 0, dy: step.dy ?? 0)
            ok = true; detail = "scrolled dx=\(step.dx ?? 0) dy=\(step.dy ?? 0)"

        case "type":
            guard let text = step.text else {
                ok = false; detail = "missing text"
                break
            }
            typeText(text: text, enter: step.enter ?? false)
            ok = true; detail = "typed \(text.count) chars"

        case "paste":
            guard let text = step.text else {
                ok = false; detail = "missing text"
                break
            }
            pasteText(
                text: text,
                clearFirst: step.clear ?? false,
                enter: step.enter ?? false,
                restoreClipboard: step.restore_clipboard ?? true
            )
            ok = true; detail = "pasted \(text.count) chars"

        case "key":
            guard let k = step.key, !k.isEmpty else {
                ok = false; detail = "missing key"
                break
            }
            let r = pressKey(key: k, modifiers: step.modifiers, repeatCount: step.repeat_count ?? 1)
            ok = r.ok; detail = r.detail

        case "sleep":
            let ms = max(0, step.ms ?? 200)
            var left = ms
            while left > 0 && gCancelled == 0 {
                let chunk = min(50, left)
                usleep(useconds_t(chunk * 1000))
                left -= chunk
            }
            ok = true; detail = "slept \(ms) ms"

        case "scan":
            let scan = scanScreen(
                region: region,
                frontWindow: step.front_window ?? false,
                includeAX: step.include_ax ?? true,
                screenshot: step.screenshot ?? false,
                annotate: step.annotate ?? false,
                maxWidth: step.max_width ?? 1280,
                fast: step.fast ?? false
            )
            lastScan = scan
            ok = scan.ok
            detail = scan.ok ? "scanned \(scan.element_count) elements (cap=\(scan.capture_ms)ms ocr=\(scan.ocr_ms)ms)" : (scan.error ?? "scan_failed")

        case "smart_click":
            guard let intent = step.intent ?? step.text, !intent.isEmpty else {
                ok = false; detail = "missing intent"
                break
            }
            // Hybrid fast path: check exact OCR/AX match first (0 MB JEV overhead)
            if let m = findTextMatch(
                query: intent,
                exact: true,
                occurrence: step.occurrence ?? 0,
                region: effectiveRegion,
                includeAX: step.include_ax ?? true,
                fast: step.fast ?? false
            ) {
                let ox = (step.offset?.count == 2) ? step.offset![0] : 0
                let oy = (step.offset?.count == 2) ? step.offset![1] : 0
                let tx = Double(m.x + ox)
                let ty = Double(m.y + oy)
                clickPoint(x: tx, y: ty, double: step.double ?? false, right: step.right ?? false, modifiers: step.modifiers)
                ok = true
                detail = "smart_clicked (fast-\(m.source)) '\(m.text)' at (\(Int(tx)),\(Int(ty)))"
                break
            }
            let fb = runJevClickFallback(
                intent: intent,
                step: step,
                effectiveRegion: effectiveRegion,
                defaultMinConf: 0.55,
                tag: "smart_clicked (jev)"
            )
            ok = fb.ok; detail = fb.detail

        case "check_noul":
            guard let question = step.question ?? step.text, !question.isEmpty else {
                ok = false; detail = "missing question"
                break
            }
            let minConf = step.min_conf ?? 0.55
            let scan = scanScreen(
                region: region,
                frontWindow: step.front_window ?? false,
                includeAX: step.include_ax ?? true,
                screenshot: false,
                annotate: false,
                fast: step.fast ?? false
            )
            guard scan.ok else {
                ok = false; detail = "scan_failed: \(scan.error ?? "unknown")"
                break
            }
            let state = "App: \(scan.front_app ?? "unknown")\n" + compactElementsState(scan.elements, limit: 80)
            let res = jevNoul(state: state, question: question)
            guard res.ok, let ans = res.answer else {
                ok = false; detail = "jev_error: \(res.error ?? "unknown")"
                break
            }
            let conf = res.confidence ?? 0.0
            let py = res.prob_yes ?? 0.0
            if let exp = step.expect {
                ok = (ans == exp && conf >= minConf)
                detail = "noul answer=\(ans) expect=\(exp) p_yes=\(String(format: "%.2f", py)) conf=\(String(format: "%.2f", conf)) jev=\(res.ms ?? 0)ms"
            } else {
                ok = true
                detail = "noul answer=\(ans) p_yes=\(String(format: "%.2f", py)) conf=\(String(format: "%.2f", conf)) jev=\(res.ms ?? 0)ms"
            }

        case "wait_noul":
            guard let question = step.question ?? step.text, !question.isEmpty else {
                ok = false; detail = "missing question"
                break
            }
            let expected = step.expect ?? true
            let minConf = step.min_conf ?? 0.60
            let timeout = step.timeout_ms ?? 15000
            let poll = max(300, step.poll_ms ?? 800)
            var matched = false
            var lastDetail = "wait_noul timeout"
            while elapsedMs(since: sStart) < timeout && gCancelled == 0 {
                let scan = scanScreen(
                    region: region,
                    frontWindow: step.front_window ?? false,
                    includeAX: step.include_ax ?? true,
                    screenshot: false,
                    annotate: false,
                    fast: step.fast ?? false
                )
                if scan.ok {
                    let state = "App: \(scan.front_app ?? "unknown")\n" + compactElementsState(scan.elements, limit: 80)
                    let res = jevNoul(state: state, question: question)
                    if res.ok, let ans = res.answer {
                        let conf = res.confidence ?? 0.0
                        let py = res.prob_yes ?? 0.0
                        lastDetail = "wait_noul last answer=\(ans) p_yes=\(String(format: "%.2f", py)) conf=\(String(format: "%.2f", conf))"
                        if ans == expected && conf >= minConf {
                            matched = true
                            lastDetail = "wait_noul matched answer=\(ans) p_yes=\(String(format: "%.2f", py)) conf=\(String(format: "%.2f", conf)) jev=\(res.ms ?? 0)ms"
                            break
                        }
                    } else {
                        lastDetail = "jev_error: \(res.error ?? "unknown")"
                        break
                    }
                }
                usleep(useconds_t(poll * 1000))
            }
            ok = matched
            detail = lastDetail

        default:
            ok = false; detail = "unknown_op: \(step.op)"
        }

        let report = StepReport(index: idx, op: step.op, ok: ok, ms: elapsedMs(since: sStart), detail: detail)
        reports.append(report)

        if !ok {
            let failScan = scanScreen(
                region: nil,
                frontWindow: false,
                includeAX: true,
                screenshot: screenshotOnError,
                annotate: screenshotOnError,
                maxWidth: 1280
            )
            return BatchResult(
                ok: false,
                total_ms: elapsedMs(since: batchStart),
                completed: reports.filter { $0.ok }.count,
                total_steps: steps.count,
                steps: reports,
                final_scan: nil,
                failure_scan: failScan
            )
        }
    }

    let finalScan = wantFinalScan
        ? (lastScan ?? scanScreen(region: nil, frontWindow: false, includeAX: true, screenshot: false, annotate: false))
        : lastScan

    return BatchResult(
        ok: true,
        total_ms: elapsedMs(since: batchStart),
        completed: reports.count,
        total_steps: steps.count,
        steps: reports,
        final_scan: finalScan,
        failure_scan: nil
    )
}
