import Foundation
import AppKit
import ApplicationServices
import CoreGraphics

func makeDoctorResult() -> DoctorResult {
    let axTrusted = AXIsProcessTrusted()
    let screenOK = CGPreflightScreenCaptureAccess()
    let metrics = displayMetrics()
    let front = NSWorkspace.shared.frontmostApplication

    let capStart = nowMs()
    do {
        let (img, logicalRect, method) = try captureForegroundDisplay(region: nil)
        let capMs = elapsedMs(since: capStart)
        let ocrStart = nowMs()
        let lines = runVisionOCR(image: img, logicalRect: logicalRect, fast: false)
        let ocrMs = elapsedMs(since: ocrStart)
        return DoctorResult(
            ok: axTrusted && screenOK,
            version: "1.0.0",
            ax_trusted: axTrusted,
            screen_recording: screenOK,
            display_width: Int(round(metrics.width)),
            display_height: Int(round(metrics.height)),
            scale: metrics.scale,
            front_app: front?.localizedName,
            front_bundle_id: front?.bundleIdentifier,
            capture_method: method,
            capture_ms: capMs,
            ocr_ms: ocrMs,
            element_count: lines.count,
            error: nil
        )
    } catch {
        return DoctorResult(
            ok: false,
            version: "1.0.0",
            ax_trusted: axTrusted,
            screen_recording: screenOK,
            display_width: Int(round(metrics.width)),
            display_height: Int(round(metrics.height)),
            scale: metrics.scale,
            front_app: front?.localizedName,
            front_bundle_id: front?.bundleIdentifier,
            capture_method: "none",
            capture_ms: elapsedMs(since: capStart),
            ocr_ms: 0,
            element_count: 0,
            error: error.localizedDescription
        )
    }
}

func printUsage() {
    let usage = """
    turbo-mac-use — Native Apple Silicon macOS Computer Use engine (Vision OCR + AX + CGEvent batch runner)

    Usage:
      turbo-mac-use --mcp
      turbo-mac-use doctor
      turbo-mac-use windows
      turbo-mac-use scan [--front-window] [--region x,y,w,h] [--no-ax] [--fast] [--screenshot [path]] [--annotate] [--max-width 1280]
      turbo-mac-use run (--json '<steps_json>' | --file <steps.json>) [--final-scan] [--screenshot-on-error]
      turbo-mac-use jev (health | unload | choice --intent <text> --options <a,b,c> [--state <text>] | noul --question <text> [--state <text>])
      turbo-mac-use --help

    Batch step ops:
      activate, wait_text, wait_gone, click_text, hover_text, smart_click, check_noul, wait_noul, click, hover, drag, scroll, type, paste, key, sleep, scan
    """
    print(usage)
}

signal(SIGINT) { _ in gCancelled = 1 }
signal(SIGTERM) { _ in gCancelled = 1 }

let args = Array(CommandLine.arguments.dropFirst())
guard let cmd = args.first else {
    printUsage()
    exit(0)
}

switch cmd {
case "--help", "-h", "help":
    printUsage()
    exit(0)

case "--mcp":
    runMCPServer()
    exit(0)

case "doctor":
    let doc = makeDoctorResult()
    print(toJSONString(doc, pretty: true))
    exit(doc.ok ? 0 : 1)

case "windows":
    let wins = listVisibleWindows()
    print(toJSONString(wins, pretty: true))
    exit(0)

case "scan":
    var frontWindow = false
    var region: CGRect? = nil
    var includeAX = true
    var fast = false
    var screenshot = false
    var screenshotPath: String? = nil
    var annotate = false
    var maxWidth = 1280

    var i = 1
    while i < args.count {
        switch args[i] {
        case "--front-window":
            frontWindow = true
        case "--no-ax":
            includeAX = false
        case "--fast":
            fast = true
        case "--annotate":
            annotate = true
            screenshot = true
        case "--region":
            if i + 1 < args.count {
                region = parseRegionString(args[i + 1])
                i += 1
            }
        case "--max-width":
            if i + 1 < args.count, let v = Int(args[i + 1]) {
                maxWidth = v
                i += 1
            }
        case "--screenshot":
            screenshot = true
            if i + 1 < args.count && !args[i + 1].hasPrefix("--") {
                screenshotPath = args[i + 1]
                i += 1
            }
        default:
            break
        }
        i += 1
    }

    let res = scanScreen(
        region: region,
        frontWindow: frontWindow,
        includeAX: includeAX,
        screenshot: screenshot,
        annotate: annotate,
        maxWidth: maxWidth,
        screenshotPath: screenshotPath,
        fast: fast
    )
    // In CLI mode, omit huge base64 when saving to a file path unless requested without path
    if screenshotPath != nil {
        let stripped = ScanResult(
            ok: res.ok, display_width: res.display_width, display_height: res.display_height,
            scale: res.scale, front_app: res.front_app, front_bundle_id: res.front_bundle_id,
            capture_ms: res.capture_ms, ocr_ms: res.ocr_ms, ax_ms: res.ax_ms, total_ms: res.total_ms,
            element_count: res.element_count, elements: res.elements,
            screenshot_path: res.screenshot_path, screenshot_base64: nil, error: res.error
        )
        print(toJSONString(stripped, pretty: true))
    } else {
        print(toJSONString(res, pretty: true))
    }
    exit(res.ok ? 0 : 1)

case "run":
    var jsonData: Data? = nil
    var finalScan = false
    var screenshotOnError = false

    var i = 1
    while i < args.count {
        switch args[i] {
        case "--json":
            if i + 1 < args.count {
                jsonData = args[i + 1].data(using: .utf8)
                i += 1
            }
        case "--file":
            if i + 1 < args.count {
                let p = (args[i + 1] as NSString).expandingTildeInPath
                jsonData = try? Data(contentsOf: URL(fileURLWithPath: p))
                i += 1
            }
        case "--final-scan":
            finalScan = true
        case "--screenshot-on-error":
            screenshotOnError = true
        default:
            break
        }
        i += 1
    }

    guard let data = jsonData, let steps = try? JSONDecoder().decode([StepSpec].self, from: data) else {
        fputs("{\"ok\":false,\"error\":\"missing or invalid --json / --file steps array\"}\n", stderr)
        exit(2)
    }

    let res = runBatch(steps: steps, screenshotOnError: screenshotOnError, wantFinalScan: finalScan)
    print(toJSONString(res, pretty: true))
    exit(res.ok ? 0 : 1)

case "jev":
    let sub = args.count >= 2 ? args[1].lowercased() : "health"
    switch sub {
    case "health":
        let h = jevHealth()
        print(toJSONString(h, pretty: true))
        exit(0)
    case "unload":
        let u = jevUnload()
        print("{\"ok\":\(u.ok),\"detail\":\"\(u.detail)\"}")
        exit(0)
    case "choice":
        var intent = ""
        var state = ""
        var options: [JevOption] = []
        var i = 2
        while i < args.count {
            switch args[i] {
            case "--intent":
                if i + 1 < args.count { intent = args[i + 1]; i += 1 }
            case "--state":
                if i + 1 < args.count { state = args[i + 1]; i += 1 }
            case "--options":
                if i + 1 < args.count {
                    let parts = args[i + 1].split(separator: ",").map { String($0).trimmingCharacters(in: .whitespaces) }
                    options = parts.enumerated().map { JevOption(id: "\($0.offset)", label: $0.element) }
                    i += 1
                }
            default: break
            }
            i += 1
        }
        let res = jevChoose(state: state, instruction: intent, options: options, allowNone: true)
        print(toJSONString(res, pretty: true))
        exit(res.ok ? 0 : 1)
    case "noul":
        var question = ""
        var state = ""
        var i = 2
        while i < args.count {
            switch args[i] {
            case "--question":
                if i + 1 < args.count { question = args[i + 1]; i += 1 }
            case "--state":
                if i + 1 < args.count { state = args[i + 1]; i += 1 }
            default: break
            }
            i += 1
        }
        let res = jevNoul(state: state, question: question)
        print(toJSONString(res, pretty: true))
        exit(res.ok ? 0 : 1)
    default:
        fputs("Usage: turbo-mac-use jev (health | unload | choice --intent ... --options ... | noul --question ...)\n", stderr)
        exit(2)
    }

default:
    fputs("Unknown command: \(cmd)\n", stderr)
    printUsage()
    exit(2)
}
