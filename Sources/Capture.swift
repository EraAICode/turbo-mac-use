import Foundation
import AppKit
import CoreGraphics
import ImageIO
import ScreenCaptureKit
import UniformTypeIdentifiers

enum CaptureError: Error, LocalizedError {
    case failed(String)
    var errorDescription: String? {
        switch self {
        case .failed(let msg): return msg
        }
    }
}

func displayMetrics() -> (width: Double, height: Double, scale: Double) {
    let mainID = CGMainDisplayID()
    let bounds = CGDisplayBounds(mainID)
    let scale: Double
    if let sc = NSScreen.main {
        scale = Double(sc.backingScaleFactor)
    } else if let mode = CGDisplayCopyDisplayMode(mainID), bounds.width > 0 {
        scale = Double(mode.pixelWidth) / Double(bounds.width)
    } else {
        scale = 2.0
    }
    return (Double(bounds.width), Double(bounds.height), scale)
}

func captureWithScreenCaptureKit(region: CGRect?) throws -> (CGImage, CGRect) {
    let metrics = displayMetrics()
    let fullRect = CGRect(x: 0, y: 0, width: metrics.width, height: metrics.height)
    let sema = DispatchSemaphore(value: 0)
    var capturedImage: CGImage?
    var capturedError: Error?

    Task.detached(priority: .userInitiated) {
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            let mainID = CGMainDisplayID()
            guard let display = content.displays.first(where: { $0.displayID == mainID }) ?? content.displays.first else {
                throw CaptureError.failed("no_display_found")
            }
            let filter = SCContentFilter(display: display, excludingWindows: [])
            let cfg = SCStreamConfiguration()
            cfg.scalesToFit = false
            cfg.showsCursor = false
            cfg.width = max(1, Int(round(Double(display.width) * metrics.scale)))
            cfg.height = max(1, Int(round(Double(display.height) * metrics.scale)))
            let img = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: cfg)
            capturedImage = img
        } catch {
            capturedError = error
        }
        sema.signal()
    }

    let waitResult = sema.wait(timeout: .now() + 3.0)
    if waitResult == .timedOut {
        throw CaptureError.failed("screencapturekit_timeout")
    }
    if let err = capturedError {
        throw err
    }
    guard let img = capturedImage else {
        throw CaptureError.failed("screencapturekit_empty_image")
    }
    if let r = region {
        let clipped = r.intersection(fullRect)
        if !clipped.isNull && clipped.width > 1 && clipped.height > 1 {
            let pxX = Double(img.width) / metrics.width
            let pxY = Double(img.height) / metrics.height
            let cropRect = CGRect(
                x: clipped.minX * pxX,
                y: clipped.minY * pxY,
                width: clipped.width * pxX,
                height: clipped.height * pxY
            ).integral
            if let cropped = img.cropping(to: cropRect) {
                return (cropped, clipped)
            }
        }
    }
    return (img, fullRect)
}

func captureWithScreencaptureCLI(region: CGRect?) throws -> (CGImage, CGRect) {
    let metrics = displayMetrics()
    let logicalRect = region ?? CGRect(x: 0, y: 0, width: metrics.width, height: metrics.height)
    let tmpURL = FileManager.default.temporaryDirectory
        .appendingPathComponent("turbo_mac_use_\(UUID().uuidString).png")
    defer { try? FileManager.default.removeItem(at: tmpURL) }

    let proc = Process()
    proc.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
    var args = ["-x", "-t", "png"]
    if let r = region {
        args.append("-R")
        args.append("\(Int(round(r.minX))),\(Int(round(r.minY))),\(Int(round(r.width))),\(Int(round(r.height)))")
    }
    args.append(tmpURL.path)
    proc.arguments = args

    let errPipe = Pipe()
    proc.standardError = errPipe
    try proc.run()
    proc.waitUntilExit()

    guard proc.terminationStatus == 0 else {
        let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
        let msg = String(data: errData, encoding: .utf8) ?? "screencapture_failed"
        throw CaptureError.failed(msg.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    guard let src = CGImageSourceCreateWithURL(tmpURL as CFURL, nil),
          let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
        throw CaptureError.failed("failed_to_decode_screenshot")
    }
    return (img, logicalRect)
}

func captureForegroundDisplay(region: CGRect? = nil) throws -> (image: CGImage, logicalRect: CGRect, method: String) {
    do {
        let (img, rect) = try captureWithScreenCaptureKit(region: region)
        return (img, rect, "screencapturekit")
    } catch {
        let (img, rect) = try captureWithScreencaptureCLI(region: region)
        return (img, rect, "screencapture_cli")
    }
}

func saveAnnotatedJPEG(
    image: CGImage,
    logicalRect: CGRect,
    elements: [UIElement],
    maxWidth: Int = 1280,
    annotate: Bool = false,
    outPath: String? = nil
) -> (path: String?, base64: String?) {
    let srcW = image.width
    let srcH = image.height
    guard srcW > 0, srcH > 0 else { return (nil, nil) }

    let targetW = maxWidth > 0 ? min(srcW, maxWidth) : srcW
    let ratio = Double(targetW) / Double(srcW)
    let targetH = max(1, Int(round(Double(srcH) * ratio)))

    guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
          let ctx = CGContext(
              data: nil,
              width: targetW,
              height: targetH,
              bitsPerComponent: 8,
              bytesPerRow: 0,
              space: colorSpace,
              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
          ) else {
        return (nil, nil)
    }

    ctx.interpolationQuality = .high
    ctx.draw(image, in: CGRect(x: 0, y: 0, width: targetW, height: targetH))

    if annotate {
        let graphicsCtx = NSGraphicsContext(cgContext: ctx, flipped: false)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = graphicsCtx

        let xScale = Double(targetW) / max(1.0, Double(logicalRect.width))
        let yScale = Double(targetH) / max(1.0, Double(logicalRect.height))

        // Subtle logical-coordinate grid ticks every 200pt
        let tickAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 10, weight: .bold),
            .foregroundColor: NSColor.white,
            .backgroundColor: NSColor.black.withAlphaComponent(0.55)
        ]
        ctx.setStrokeColor(NSColor.cyan.withAlphaComponent(0.28).cgColor)
        ctx.setLineWidth(1.0)
        var gx = ceil(Double(logicalRect.minX) / 200.0) * 200.0
        while gx < Double(logicalRect.maxX) {
            let px = (gx - Double(logicalRect.minX)) * xScale
            ctx.move(to: CGPoint(x: px, y: 0))
            ctx.addLine(to: CGPoint(x: px, y: Double(targetH)))
            ctx.strokePath()
            NSString(string: "\(Int(gx))").draw(at: NSPoint(x: px + 2, y: Double(targetH) - 14), withAttributes: tickAttrs)
            gx += 200.0
        }
        var gy = ceil(Double(logicalRect.minY) / 200.0) * 200.0
        while gy < Double(logicalRect.maxY) {
            let pyTop = (gy - Double(logicalRect.minY)) * yScale
            let py = Double(targetH) - pyTop
            ctx.move(to: CGPoint(x: 0, y: py))
            ctx.addLine(to: CGPoint(x: Double(targetW), y: py))
            ctx.strokePath()
            NSString(string: "\(Int(gy))").draw(at: NSPoint(x: 2, y: max(2, py - 12)), withAttributes: tickAttrs)
            gy += 200.0
        }

        // Element bounding boxes + ID badges (cap at 150 so dense UIs stay readable)
        let badgeAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 9, weight: .bold),
            .foregroundColor: NSColor.black,
            .backgroundColor: NSColor.yellow.withAlphaComponent(0.88)
        ]
        for el in elements.prefix(150) {
            let lx = Double(el.x) - Double(el.w) / 2.0 - Double(logicalRect.minX)
            let lyTop = Double(el.y) - Double(el.h) / 2.0 - Double(logicalRect.minY)
            let bw = Double(el.w) * xScale
            let bh = Double(el.h) * yScale
            let bx = lx * xScale
            let by = Double(targetH) - (lyTop * yScale) - bh

            let strokeColor = (el.source == "ax")
                ? NSColor.systemGreen.withAlphaComponent(0.75).cgColor
                : NSColor.systemRed.withAlphaComponent(0.80).cgColor
            ctx.setStrokeColor(strokeColor)
            ctx.setLineWidth(1.2)
            ctx.stroke(CGRect(x: bx, y: by, width: bw, height: bh))

            let label = NSString(string: "\(el.id)")
            label.draw(at: NSPoint(x: max(1, bx), y: min(Double(targetH) - 12, max(1, by + bh - 10))), withAttributes: badgeAttrs)
        }

        NSGraphicsContext.restoreGraphicsState()
    }

    guard let outImage = ctx.makeImage() else { return (nil, nil) }
    let data = NSMutableData()
    guard let dest = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else {
        return (nil, nil)
    }
    let opts: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: 0.72]
    CGImageDestinationAddImage(dest, outImage, opts as CFDictionary)
    guard CGImageDestinationFinalize(dest) else { return (nil, nil) }

    let jpegData = data as Data
    var savedPath: String? = nil
    if let p = outPath, !p.isEmpty {
        let url = URL(fileURLWithPath: (p as NSString).expandingTildeInPath)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if (try? jpegData.write(to: url)) != nil {
            savedPath = url.path
        }
    }
    return (savedPath, jpegData.base64EncodedString())
}
