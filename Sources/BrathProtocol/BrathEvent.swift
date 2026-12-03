import Foundation

public enum BrathEvent: String, CaseIterable {
    case copied, snapped, layoutFixed, quit
}

public extension BrathEvent {
    var notificationName: Notification.Name {
        Notification.Name("local.pult.brath.\(rawValue)")
    }
}
