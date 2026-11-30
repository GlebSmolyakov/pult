public enum LayoutTapRecovery {
    @discardableResult public static func recover(permitted: () -> Bool, enable: () -> Void, enabled: () -> Bool, retire: () -> Void) -> Bool {
        guard permitted() else { retire(); return false }
        enable()
        guard permitted(), enabled() else { retire(); return false }
        return true
    }
}
