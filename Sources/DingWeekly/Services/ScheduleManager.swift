import DingWeeklyCore
import Foundation
import AppKit
import ApplicationServices
import CoreGraphics
import UserNotifications

/// M4：定时巡检、防休眠、键鼠活跃顺延、锁屏解锁补采
@MainActor
final class ScheduleManager {
static let shared = ScheduleManager()

private var timer: Timer?
private var settingsProvider: (() -> AppSettings)?
private var onTrigger: (() -> Void)?
private var onScheduledRun: ((String) -> Void)?
private var pendingCatchUp = false
private var caffeinateProcess: Process?
private var lastMouseLocation: CGPoint?
private var lastActivityCheck = Date()
private var deferredUntil: Date?

private init() {
setupLockObservers()
}

func start(settingsProvider: @escaping () -> AppSettings, onTrigger: @escaping () -> Void, onScheduledRun: ((String) -> Void)? = nil) {
self.settingsProvider = settingsProvider
self.onTrigger = onTrigger
self.onScheduledRun = onScheduledRun
guard timer == nil else { return }
timer = Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { [weak self] _ in
Task { @MainActor in self?.tick() }
}
}

func stop() {
timer?.invalidate()
timer = nil
stopCaffeinate()
}

func tick() {
guard let provider = settingsProvider, let onTrigger else { return }
let settings = provider()
guard settings.enableSchedule else { return }
if let deferred = deferredUntil, Date() < deferred { return }
deferredUntil = nil

let now = Date()
let cal = Calendar.current
let weekday = cal.component(.weekday, from: now)
guard settings.scheduleWeekdays.contains(weekday) else { return }
let hour = cal.component(.hour, from: now)
let minute = cal.component(.minute, from: now)
guard hour == settings.scheduleHour, minute == settings.scheduleMinute else { return }

let todayKey = Self.dateKey(now)
guard settings.lastScheduledRunDate != todayKey else { return }

if isUserActive() {
deferredUntil = now.addingTimeInterval(120)
return
}
if isScreenLockedOrSleeping() {
pendingCatchUp = true
return
}
onScheduledRun?(todayKey)
startCaffeinate()
onTrigger()
}

private func isUserActive() -> Bool {
let now = Date()
let current = CGEvent(source: nil)?.location
defer {
lastMouseLocation = current
lastActivityCheck = now
}
guard let current, let prev = lastMouseLocation else { return false }
return now.timeIntervalSince(lastActivityCheck) < 20 && hypot(current.x - prev.x, current.y - prev.y) > 8
}

private func isScreenLockedOrSleeping() -> Bool {
let asleep = CGDisplayIsAsleep(CGMainDisplayID()) != 0
if asleep { return true }
if let session = CGSessionCopyCurrentDictionary() as? [String: Any],
let locked = session["CGSSessionScreenIsLocked"] as? Bool, locked {
return true
}
return false
}

func startCaffeinate() {
guard caffeinateProcess == nil else { return }
let proc = Process()
proc.executableURL = URL(fileURLWithPath: "/usr/bin/caffeinate")
proc.arguments = ["-d", "-u", "-t", "900"]
try? proc.run()
caffeinateProcess = proc
}

func stopCaffeinate() {
caffeinateProcess?.terminate()
caffeinateProcess = nil
}

func notifyCompletion(title: String, body: String) {
// 非 .app bundle（swift run）下 UNUserNotificationCenter 会崩溃
guard Bundle.main.bundleURL.pathExtension == "app" else { return }
let center = UNUserNotificationCenter.current()
center.getNotificationSettings { settings in
guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else { return }
let content = UNMutableNotificationContent()
content.title = title
content.body = body
content.sound = .default
let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
center.add(request, withCompletionHandler: nil)
}
}

func requestNotificationPermission() {
guard Bundle.main.bundleURL.pathExtension == "app" else { return }
UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
}

private func setupLockObservers() {
DistributedNotificationCenter.default().addObserver(
forName: NSNotification.Name("com.apple.screenIsLocked"), object: nil, queue: .main
) { [weak self] _ in
Task { @MainActor in self?.pendingCatchUp = true }
}
DistributedNotificationCenter.default().addObserver(
forName: NSNotification.Name("com.apple.screenIsUnlocked"), object: nil, queue: .main
) { [weak self] _ in
Task { @MainActor in
guard let self, let provider = self.settingsProvider, provider().catchUpOnUnlock,
self.pendingCatchUp else { return }
self.pendingCatchUp = false
self.startCaffeinate()
self.onTrigger?()
}
}
}

static func dateKey(_ date: Date) -> String {
let f = DateFormatter()
f.dateFormat = "yyyy-MM-dd"
return f.string(from: date)
}
}
