import Foundation
import CoreGraphics

struct UIElement: Codable {
    let id: Int
    let source: String // "ocr" | "ax"
    let text: String
    let role: String?
    let x: Int // logical center X
    let y: Int // logical center Y
    let w: Int // logical width
    let h: Int // logical height
    let conf: Double?
}

struct ScanResult: Codable {
    let ok: Bool
    let display_width: Int
    let display_height: Int
    let scale: Double
    let front_app: String?
    let front_bundle_id: String?
    let capture_ms: Int
    let ocr_ms: Int
    let ax_ms: Int
    let total_ms: Int
    let element_count: Int
    let elements: [UIElement]
    let screenshot_path: String?
    let screenshot_base64: String?
    let error: String?
}

struct WindowInfo: Codable {
    let app: String
    let bundle_id: String
    let pid: Int32
    let title: String
    let x: Int
    let y: Int
    let w: Int
    let h: Int
    let frontmost: Bool
}

struct DoctorResult: Codable {
    let ok: Bool
    let version: String
    let ax_trusted: Bool
    let screen_recording: Bool
    let display_width: Int
    let display_height: Int
    let scale: Double
    let front_app: String?
    let front_bundle_id: String?
    let capture_method: String
    let capture_ms: Int
    let ocr_ms: Int
    let element_count: Int
    let error: String?
}

struct StepSpec: Codable {
    let op: String
    let app: String?
    let text: String?
    let exact: Bool?
    let occurrence: Int?
    let offset: [Int]?
    let region: [Double]?
    let timeout_ms: Int?
    let poll_ms: Int?
    let double: Bool?
    let right: Bool?
    let modifiers: [String]?
    let x: Double?
    let y: Double?
    let from: [Double]?
    let to: [Double]?
    let duration_ms: Int?
    let dx: Int32?
    let dy: Int32?
    let key: String?
    let repeat_count: Int?
    let enter: Bool?
    let clear: Bool?
    let restore_clipboard: Bool?
    let ms: Int?
    let front_window: Bool?
    let include_ax: Bool?
    let screenshot: Bool?
    let annotate: Bool?
    let max_width: Int?
    let fast: Bool?
    // JEV System One decision fields
    let intent: String?
    let question: String?
    let expect: Bool?
    let min_conf: Double?
    let fallback_jev: Bool?
}

struct StepReport: Codable {
    let index: Int
    let op: String
    let ok: Bool
    let ms: Int
    let detail: String
}

struct BatchResult: Codable {
    let ok: Bool
    let total_ms: Int
    let completed: Int
    let total_steps: Int
    let steps: [StepReport]
    let final_scan: ScanResult?
    let failure_scan: ScanResult?
}

func nowMs() -> Int64 {
    return Int64(Date().timeIntervalSince1970 * 1000.0)
}

func elapsedMs(since start: Int64) -> Int {
    return max(0, Int(nowMs() - start))
}

func toJSONString<T: Encodable>(_ value: T, pretty: Bool = false) -> String {
    let encoder = JSONEncoder()
    encoder.outputFormatting = pretty ? [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes] : [.withoutEscapingSlashes]
    if let data = try? encoder.encode(value), let s = String(data: data, encoding: .utf8) {
        return s
    }
    return "{\"ok\":false,\"error\":\"json_encode_failed\"}"
}

func parseRegion(_ arr: [Double]?) -> CGRect? {
    guard let a = arr, a.count == 4, a[2] > 0, a[3] > 0 else { return nil }
    return CGRect(x: a[0], y: a[1], width: a[2], height: a[3])
}

func parseRegionString(_ s: String) -> CGRect? {
    let parts = s.split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
    guard parts.count == 4, parts[2] > 0, parts[3] > 0 else { return nil }
    return CGRect(x: parts[0], y: parts[1], width: parts[2], height: parts[3])
}
