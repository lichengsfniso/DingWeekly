import DingWeeklyCore
import Foundation
import AppKit

/// M1：剪贴板静默监听，仅钉钉前台时解析多选复制文本并去重
final class ClipboardWatcher {
private var timer: Timer?
private var lastChangeCount: Int = NSPasteboard.general.changeCount
private var settingsProvider: () -> AppSettings
var onCapturedText: ((String) -> Void)?

init(settingsProvider: @escaping () -> AppSettings) {
self.settingsProvider = settingsProvider
}

deinit { stop() }

func start() {
guard timer == nil else { return }
lastChangeCount = NSPasteboard.general.changeCount
timer = Timer.scheduledTimer(withTimeInterval: 0.6, repeats: true) { [weak self] _ in
self?.poll()
}
}

func stop() {
timer?.invalidate()
timer = nil
}

@objc private func poll() {
let pb = NSPasteboard.general
guard pb.changeCount != lastChangeCount else { return }
lastChangeCount = pb.changeCount
let settings = settingsProvider()
guard settings.autoCaptureClipboard else { return }
if settings.onlyWhenDingTalkFront {
let bundleID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier?.lowercased() ?? ""
guard bundleID.contains("dingtalk") else { return }
}
guard let text = pb.string(forType: .string), !text.isEmpty else { return }
onCapturedText?(text)
}

static func isDingTalkFrontmost() -> Bool {
NSWorkspace.shared.frontmostApplication?.bundleIdentifier?.lowercased().contains("dingtalk") ?? false
}
}
