import Foundation

public final class BrathEventSender {
    public static let shared = BrathEventSender()
    private let post: (Notification.Name) -> Void
    private let queue: DispatchQueue
    private let pendingSlots = DispatchSemaphore(value: 8)

    public init(post: @escaping (Notification.Name) -> Void = BrathEventSender.distributed, queue: DispatchQueue = .init(label: "Pult Brath events", qos: .utility)) {
        self.post = post
        self.queue = queue
    }

    public func send(_ event: BrathEvent) {
        guard pendingSlots.wait(timeout: .now()) == .success else { return }
        queue.async { [post, pendingSlots] in
            pendingSlots.signal()
            post(event.notificationName)
        }
    }

    public static func distributed(_ name: Notification.Name) {
        DistributedNotificationCenter.default().postNotificationName(name, object: nil, userInfo: nil, deliverImmediately: true)
    }
}
