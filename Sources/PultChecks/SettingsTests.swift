import Foundation
import Carbon.HIToolbox
import PultCore

func settingsDefaultsAndNotification() throws {
    let suite = "local.pult.tests.\(UUID().uuidString)"
    let defaults = try require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let settings = PultSettings(defaults: defaults)
    let standard = KeyCombo(keyCode: UInt32(kVK_ANSI_C), carbonModifiers: UInt32(shiftKey | cmdKey))
    check(settings.clipboardHotkey == standard)
    defaults.set(try JSONEncoder().encode(KeyCombo(keyCode: UInt32(kVK_ANSI_V), carbonModifiers: UInt32(controlKey | cmdKey))), forKey: "clipboardHotkey")
    check(PultSettings(defaults: defaults).clipboardHotkey == standard)
    defaults.removeObject(forKey: "clipboardHotkey")
    check(settings.retentionDays == 30)
    check(settings.maxItems == 2000)
    check(settings.maxClipMegabytes == 20)
    check(settings.maxHistoryMegabytes == 1024)
    check(settings.recordingPaused == false)
    check(settings.excludedBundleIDs.count == 6)
    let notifications = NotificationCount()
    let observer = NotificationCenter.default.addObserver(forName: .pultSettingsDidChange, object: settings, queue: nil) { _ in notifications.increment() }
    defer { NotificationCenter.default.removeObserver(observer) }
    let combo = KeyCombo(keyCode: UInt32(kVK_ANSI_C), carbonModifiers: UInt32(optionKey | cmdKey))
    settings.clipboardHotkey = combo
    check(settings.clipboardHotkey == combo)
    check(PultSettings(defaults: defaults).clipboardHotkey == combo)
    check(notifications.value == 1)
    settings.recordingPaused = true
    check(settings.recordingPaused)
    check(notifications.value == 2)
}

private final class NotificationCount: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var value: Int { lock.lock(); defer { lock.unlock() }; return count }
    func increment() { lock.lock(); defer { lock.unlock() }; count += 1 }
}
