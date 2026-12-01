import AppKit

public extension Notification.Name {
    static let pultOpenSettings = Notification.Name("local.pult.openSettings")
    static let pultScreenshotWillBegin = Notification.Name("local.pult.screenshotWillBegin")
    static let pultScreenshotDidEnd = Notification.Name("local.pult.screenshotDidEnd")
}

public extension PultAppearance {
    @MainActor func apply() {
        switch self {
        case .system: NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }
}
