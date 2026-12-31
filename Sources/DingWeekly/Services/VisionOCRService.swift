import DingWeeklyCore
import Foundation
import AppKit
import ApplicationServices
import CoreGraphics
import ScreenCaptureKit
import Vision

/// 单帧诊断快照，供「OCR 实机校准」界面展示
struct OCRDiagnosticSnapshot: Sendable {
let lines: [CGRect]
let blocks: [OCRBlock]
let dividers: [String]
let detectedGroupTitle: String?
let messageCount: Int
let capturedAt: Date = Date()
}

/// M2：ScreenCaptureKit 纯内存截屏 + Apple Vision 离线中文 OCR
/// 线程约定：去重窗口 recentHashes / lastDiagnostic 为可变共享状态，统一收口到主 actor
@MainActor
final class VisionOCRService {
static let shared = VisionOCRService()

private var recentHashes: [String] = []
private(set) var lastDiagnostic: OCRDiagnosticSnapshot?

/// 辅助功能权限状态（自动巡检需要）
var accessibilityTrusted: Bool {
AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: false] as CFDictionary)
}

func requestAccessibilityPermission() {
_ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
}

/// 截取指定窗口内容，纯内存 CGImage，不落盘
func captureWindow(_ window: SCWindow) async throws -> CGImage {
let filter = SCContentFilter(desktopIndependentWindow: window)
let config = SCStreamConfiguration()
config.width = max(1, Int(window.frame.width))
config.height = max(1, Int(window.frame.height))
config.showsCursor = false
return try await SCScreenshotManager.captureImage(
contentFilter: filter, configuration: config
)
}

/// 截取当前主显示器指定区域（用于手动框选区域）
func captureDisplay(_ displayID: UInt32, rect: CGRect?) async throws -> CGImage {
let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
guard let display = content.displays.first(where: { $0.displayID == displayID }) ?? content.displays.first else {
throw NSError(domain: "DingWeekly", code: 1, userInfo: [NSLocalizedDescriptionKey: "未找到可用显示器"])
}
let filter = SCContentFilter(display: display, including: [], exceptingWindows: [])
let config = SCStreamConfiguration()
config.width = display.width
config.height = display.height
config.showsCursor = false
let full = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
guard let rect else { return full }
let scale = CGFloat(display.width) / CGFloat(max(1, display.frame.width))
let crop = CGRect(
x: rect.minX * scale,
y: rect.minY * scale,
width: rect.width * scale,
height: rect.height * scale
)
return full.cropping(to: crop) ?? full
}

/// 对 CGImage 运行 Apple Vision 中文 OCR，返回屏幕坐标系（左上原点）的文字块
func recognize(image: CGImage) async throws -> [OCRBlock] {
try await withCheckedThrowingContinuation { continuation in
let request = VNRecognizeTextRequest { request, error in
if let error {
continuation.resume(throwing: error)
return
}
guard let observations = request.results as? [VNRecognizedTextObservation] else {
continuation.resume(returning: [])
return
}
let w = image.width
let h = image.height
let blocks: [OCRBlock] = observations.compactMap { obs in
guard let candidate = obs.topCandidates(1).first else { return nil }
let bb = obs.boundingBox
let rect = CGRect(
x: bb.minX * CGFloat(w),
y: (1 - bb.maxY) * CGFloat(h),
width: bb.width * CGFloat(w),
height: bb.height * CGFloat(h)
)
return OCRBlock(text: candidate.string, rect: rect, confidence: candidate.confidence)
}
continuation.resume(returning: blocks)
}
request.recognitionLevel = .accurate
request.recognitionLanguages = ["zh-Hans", "en-US"]
request.usesLanguageCorrection = true
request.minimumTextHeight = 0.008
let handler = VNImageRequestHandler(cgImage: image, options: [:])
do {
try handler.perform([request])
} catch {
continuation.resume(throwing: error)
}
}
}

/// 解析单帧：OCR / AX 文本块 → 版面还原 → 上界过滤 / 下界截停 / 2-gram 模糊去重
/// - Parameters:
///   - cropInWindow: 相对窗口左上角的逻辑点裁切区（仅用于 OCR 像素坐标，过滤左侧会话栏/顶部栏）
///   - imageScale: 截图像素宽度 / 窗口逻辑宽度
func parseFrame(
_ blocks: [OCRBlock],
window: DateBoundary,
settings: AppSettings,
groupHint: String? = nil,
cropInWindow: CGRect? = nil,
imageScale: CGFloat = 1
) -> OCRFrameResult {
var input = blocks
if let cropInWindow {
let pixelCrop = CGRect(
x: cropInWindow.minX * imageScale,
y: cropInWindow.minY * imageScale,
width: cropInWindow.width * imageScale,
height: cropInWindow.height * imageScale
)
input = blocks.filter { pixelCrop.contains(CGPoint(x: $0.rect.midX, y: $0.rect.midY)) }
}
var result = DingTalkTextParser.parseFrame(input, window: window, settings: settings)
if let groupHint, !groupHint.isEmpty {
result.items = result.items.map { item in
var copy = item
if copy.sender.isEmpty { copy.sender = "群成员" }
return copy
}
}
let before = result.items.count
result.items = deduplicate(result.items)
result.skippedUpperBoundary += before - result.items.count
lastDiagnostic = OCRDiagnosticSnapshot(
lines: result.lineRects,
blocks: input,
dividers: result.dividerLines,
detectedGroupTitle: result.detectedGroupTitle,
messageCount: result.items.count
)
return result
}

/// 2-gram Dice 系数模糊去重（应对跨帧重叠与滚动偏移）
func deduplicate(_ items: [ParsedChatItem]) -> [ParsedChatItem] {
var output: [ParsedChatItem] = []
for item in items {
let key = String(item.content.prefix(120))
let bag = bigrams(key)
let duplicate = recentHashes.contains { existing in
dice(bag, bigrams(existing)) > 0.85
}
if !duplicate {
output.append(item)
recentHashes.append(key)
if recentHashes.count > 200 { recentHashes.removeFirst(recentHashes.count - 200) }
}
}
return output
}

func resetDeduplication() { recentHashes.removeAll() }

private func bigrams(_ text: String) -> Set<String> {
let chars = Array(text.components(separatedBy: .whitespacesAndNewlines).joined())
guard chars.count >= 2 else { return Set(chars.map(String.init)) }
var set = Set<String>()
for i in 0..<(chars.count - 1) { set.insert(String([chars[i], chars[i + 1]])) }
return set
}

private func dice(_ a: Set<String>, _ b: Set<String>) -> Double {
guard !a.isEmpty, !b.isEmpty else { return 0 }
let intersection = a.intersection(b).count
return Double(intersection * 2) / Double(a.count + b.count)
}
}
