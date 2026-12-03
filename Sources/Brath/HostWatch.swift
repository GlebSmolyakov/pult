import AppKit

@MainActor public final class HostWatch {
    public static let shared = HostWatch()
    private let now: () -> TimeInterval
    private let hostRunning: () -> Bool
    private let quit: () -> Void
    private var missingSince: TimeInterval?
    private var timer: Timer?
    private var finished = false

    public init(now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
                hostRunning: @escaping () -> Bool = { NSRunningApplication.runningApplications(withBundleIdentifier: "local.pult").contains { !$0.isTerminated } },
                quit: (() -> Void)? = nil) {
        self.now = now
        self.hostRunning = hostRunning
        self.quit = quit ?? { NSApplication.shared.terminate(nil) }
    }

    public func start() {
        guard timer == nil, !finished else { return }
        checkHost()
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkHost() }
        }
        timer.tolerance = 0.2
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    public func checkHost() {
        guard !finished else { return }
        if hostRunning() { missingSince = nil; return }
        let time = now()
        guard let missingSince else { self.missingSince = time; return }
        guard time - missingSince >= 10 else { return }
        finished = true
        timer?.invalidate()
        timer = nil
        quit()
    }

    deinit { timer?.invalidate() }
}
