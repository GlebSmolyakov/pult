import AppKit
import PultSettingsUI
import PultCore
import BrathApp

@MainActor private final class BrathHelperSpy: BrathHelperLaunching {
    var didTerminate: (() -> Void)?
    var launches = 0
    var pending: ((Bool) -> Void)?
    func launch(completion: @escaping (Bool) -> Void) {
        launches += 1
        pending = completion
    }
    func complete(_ success: Bool) {
        let callback = pending
        pending = nil
        callback?(success)
    }
}

@MainActor func brathLauncherChecks() throws {
    var launches = 0
    var clock: TimeInterval = 0
    var quits = 0
    let launcher = BrathLauncher(enabled: true, now: { clock }, launch: { launches += 1 }, quit: { quits += 1 })
    launcher.start()
    launcher.start()
    expectEqual(launches, 1)
    for _ in 0..<5 { launcher.helperTerminated() }
    expectEqual(launches, 4)
    clock = 3599
    launcher.helperTerminated()
    expectEqual(launches, 4)
    clock = 3601
    launcher.helperTerminated()
    expectEqual(launches, 5)
    launcher.stop()
    expectEqual(quits, 1)
    launcher.helperTerminated()
    expectEqual(launches, 5)

    var windowLaunches = 0
    clock = 0
    let window = BrathLauncher(enabled: true, now: { clock }, launch: { windowLaunches += 1 }, quit: {})
    window.start()
    for time in [100.0, 1100, 2100, 3699] {
        clock = time
        window.helperTerminated()
    }
    expectEqual(windowLaunches, 4)
    clock = 3700
    window.helperTerminated()
    expectEqual(windowLaunches, 5)
    clock = 3701
    window.helperTerminated()
    expectEqual(windowLaunches, 5)

    let suite = "local.pult.checks.brath-launcher.\(UUID())"
    let defaults = try require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let preferences = BrathPreferences(defaults: defaults)
    check(!preferences.isEnabled, "Brath выключен по умолчанию")
    check(!preferences.showsSetting, "выключатель Brath скрыт, пока Brath не включали")
    preferences.isEnabled = true
    check(defaults.bool(forKey: "brathEnabled"))
    check(BrathPreferences(defaults: defaults).isEnabled, "включение сохранено")
    preferences.isEnabled = false
    check(!defaults.bool(forKey: "brathEnabled"))
    check(!BrathPreferences(defaults: defaults).isEnabled, "выбор сохранён")
    check(preferences.showsSetting, "выключатель остаётся у того, кто включал Brath")
    var disabledLaunches = 0
    var disabledQuits = 0
    let disabled = BrathLauncher(enabled: false, now: { clock }, launch: { disabledLaunches += 1 }, quit: { disabledQuits += 1 })
    disabled.start()
    disabled.helperTerminated()
    expectEqual(disabledLaunches, 0)
    disabled.setEnabled(true)
    expectEqual(disabledLaunches, 1)
    disabled.setEnabled(false)
    expectEqual(disabledQuits, 1)
    disabled.helperTerminated()
    expectEqual(disabledLaunches, 1)

    let helper = BrathHelperSpy()
    var pendingQuits = 0
    let pending = BrathLauncher(enabled: true, quit: { pendingQuits += 1 }, helper: helper)
    pending.start()
    pending.start()
    expectEqual(helper.launches, 1)
    pending.setEnabled(false)
    expectEqual(pendingQuits, 1)
    pending.setEnabled(true)
    helper.complete(true)
    expectEqual(pendingQuits, 2)
    expectEqual(helper.launches, 1)
    helper.didTerminate?()
    expectEqual(helper.launches, 2)
    helper.complete(true)
    pending.stop()
    helper.didTerminate?()
    expectEqual(helper.launches, 2)

    let brokenHelper = BrathHelperSpy()
    let broken = BrathLauncher(enabled: true, now: { clock }, quit: {}, helper: brokenHelper)
    broken.start()
    for _ in 0..<8 { brokenHelper.complete(false) }
    expectEqual(brokenHelper.launches, 4)

    _ = NSApplication.shared
    let view = SettingsView(settings: PultSettings(defaults: defaults), clipboard: nil,
                            permissionState: { SettingsPermissionState(screenCapture: false, inputMonitoring: false, accessibility: false) },
                            brathPreferences: preferences)
    func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
    let checkbox = try require(descendants(view).compactMap { $0 as? NSButton }.first { $0.identifier?.rawValue == "brathEnabled" })
    expectEqual(checkbox.title, "Brath")
    expectEqual(checkbox.state, .off)
    checkbox.state = .on
    NSApp.sendAction(try require(checkbox.action), to: checkbox.target, from: checkbox)
    check(preferences.isEnabled && defaults.bool(forKey: "brathEnabled"))
    preferences.isEnabled = false
    expectEqual(checkbox.state, .off)

    clock = 0
    var host = false
    var exits = 0
    let watch = HostWatch(now: { clock }, hostRunning: { host }, quit: { exits += 1 })
    watch.checkHost()
    clock = 9.9
    watch.checkHost()
    expectEqual(exits, 0)
    host = true
    watch.checkHost()
    clock = 50
    host = false
    watch.checkHost()
    clock = 59.9
    watch.checkHost()
    expectEqual(exits, 0)
    clock = 60
    watch.checkHost()
    watch.checkHost()
    expectEqual(exits, 1)

    clock = 0
    exits = 0
    let orphan = HostWatch(now: { clock }, hostRunning: { false }, quit: { exits += 1 })
    orphan.checkHost()
    clock = 10
    orphan.checkHost()
    expectEqual(exits, 1)
}
