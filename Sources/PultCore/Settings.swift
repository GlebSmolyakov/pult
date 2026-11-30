import Foundation
import Combine
import Carbon.HIToolbox

public extension Notification.Name {
    static let pultSettingsDidChange = Notification.Name("local.pult.settingsDidChange")
    static let pultHotkeyRecordingChanged = Notification.Name("local.pult.hotkeyRecordingChanged")
}

public final class PultSettings: ObservableObject {
    public static let shared = PultSettings()
    public let objectWillChange = ObservableObjectPublisher()
    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        defaults.register(defaults: [
            "retentionDays": 30,
            "maxItems": 2000,
            "maxClipMegabytes": 20,
            "maxHistoryMegabytes": 1024,
            "excludedBundleIDs": ["com.1password.1password", "com.agilebits.onepassword7", "com.bitwarden.desktop", "org.keepassxc.keepassxc", "com.apple.keychainaccess", "com.apple.Passwords"],
            "recordingPaused": false
        ])
    }

    private func set(_ value: Any, key: String) {
        objectWillChange.send()
        defaults.set(value, forKey: key)
        NotificationCenter.default.post(name: .pultSettingsDidChange, object: self, userInfo: ["key": key])
    }

    public var clipboardHotkey: KeyCombo {
        get {
            let standard = KeyCombo(keyCode: UInt32(kVK_ANSI_C), carbonModifiers: UInt32(shiftKey | cmdKey))
            let previousStandard = KeyCombo(keyCode: UInt32(kVK_ANSI_V), carbonModifiers: UInt32(controlKey | cmdKey))
            if let data = defaults.data(forKey: "clipboardHotkey"), let combo = try? JSONDecoder().decode(KeyCombo.self, from: data), combo != previousStandard { return combo }
            return standard
        }
        set {
            guard newValue != clipboardHotkey, let data = try? JSONEncoder().encode(newValue) else { return }
            set(data, key: "clipboardHotkey")
        }
    }

    public var retentionDays: Int {
        get { min(365, max(1, defaults.integer(forKey: "retentionDays"))) }
        set { set(min(365, max(1, newValue)), key: "retentionDays") }
    }

    public var maxItems: Int {
        get { min(10000, max(100, defaults.integer(forKey: "maxItems"))) }
        set { set(min(10000, max(100, newValue)), key: "maxItems") }
    }

    public var maxClipMegabytes: Int {
        get { min(1024, max(1, defaults.integer(forKey: "maxClipMegabytes"))) }
        set { set(min(1024, max(1, newValue)), key: "maxClipMegabytes") }
    }

    public var maxHistoryMegabytes: Int {
        get { min(102400, max(1, defaults.integer(forKey: "maxHistoryMegabytes"))) }
        set { set(min(102400, max(1, newValue)), key: "maxHistoryMegabytes") }
    }

    public var excludedBundleIDs: [String] {
        get { defaults.stringArray(forKey: "excludedBundleIDs") ?? [] }
        set { set(Array(Set(newValue)).sorted(), key: "excludedBundleIDs") }
    }

    public var recordingPaused: Bool {
        get { defaults.bool(forKey: "recordingPaused") }
        set { set(newValue, key: "recordingPaused") }
    }
}
