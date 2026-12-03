import Foundation
import Carbon.HIToolbox
import PultCore

@MainActor func videoSettingsChecks() throws {
    let suite = "local.pult.video-settings.\(UUID().uuidString)"
    let defaults = try require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let s = PultSettings(defaults: defaults)
    let cmdShift7 = KeyCombo(keyCode: UInt32(kVK_ANSI_7), carbonModifiers: UInt32(shiftKey | cmdKey))
    expectEqual(s.videoHotkey, cmdShift7)
    s.videoHotkey = s.screenshotHotkey
    expectEqual(s.videoHotkey, cmdShift7)
    expectEqual(s.hotkeyOwner(of: cmdShift7, excluding: "screenshotHotkey"), "Запись видео")
    let before = s.screenshotHotkey
    s.screenshotHotkey = cmdShift7
    expectEqual(s.screenshotHotkey, before)
    for occupied in [s.clipboardHotkey, s.layoutCaseHotkey] {
        s.videoHotkey = occupied
        expectEqual(s.videoHotkey, cmdShift7)
    }
    let clipboardBefore = s.clipboardHotkey
    let layoutBefore = s.layoutCaseHotkey
    s.clipboardHotkey = cmdShift7
    s.layoutCaseHotkey = cmdShift7
    expectEqual(s.clipboardHotkey, clipboardBefore)
    expectEqual(s.layoutCaseHotkey, layoutBefore)
    s.videoHotkey = cmdShift7
    check(defaults.data(forKey: "videoHotkey") == nil)
    let free = KeyCombo(keyCode: UInt32(kVK_ANSI_8), carbonModifiers: UInt32(shiftKey | cmdKey))
    s.videoHotkey = free
    expectEqual(s.videoHotkey, free)
    expectEqual(PultSettings(defaults: defaults).videoHotkey, free)
    expectEqual(s.hotkeyOwner(of: free, excluding: "videoHotkey"), nil)
    expectEqual(s.hotkeyOwner(of: cmdShift7, excluding: "screenshotHotkey"), nil)
    s.screenshotHotkey = cmdShift7
    expectEqual(s.screenshotHotkey, cmdShift7)
}
