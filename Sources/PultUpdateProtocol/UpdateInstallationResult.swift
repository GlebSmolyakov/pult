import Foundation

@MainActor public final class UpdateInstallationResult {
    public static let failureMessage = "Не удалось установить обновление. Пульт восстановлен; обновите его командой из README"
    private let launch: (Bool, @escaping (Bool) -> Void) -> Void
    private let exit: () -> Void
    public private(set) var finished = false
    public private(set) var launchPending = false
    public private(set) var failed = false

    public init(launch: @escaping (Bool, @escaping (Bool) -> Void) -> Void, exit: @escaping () -> Void) {
        self.launch = launch
        self.exit = exit
    }

    public static func canResolve(installedExpectedVersion: Bool, hostIsRunning: Bool, installationRequested: Bool, failed: Bool) -> Bool {
        installedExpectedVersion || (installationRequested && failed && !hostIsRunning)
    }

    public func complete(installedExpectedVersion: Bool, relaunch: Bool = true) {
        guard !finished, !launchPending else { return }
        failed = !installedExpectedVersion
        guard relaunch else { finished = true; exit(); return }
        launchPending = true
        launch(failed) { [weak self] running in
            guard let self else { return }
            self.launchPending = false
            guard running else { return }
            self.finished = true
            self.exit()
        }
    }
}
