import AppKit
import PultCore

public struct LayoutReadBudget {
    public let maxBytes: Int
    private let deadline: TimeInterval
    private let now: () -> TimeInterval
    public init(maxBytes: Int = 32 * 1024 * 1024, seconds: TimeInterval = 0.2, now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.maxBytes = maxBytes; self.now = now; deadline = now() + seconds
    }
    public func accepts(bytes: Int) -> Bool { bytes <= maxBytes && now() < deadline }
}

public protocol LayoutPasteboard: AnyObject {
    var count: Int { get }
    func snapshot(budget: LayoutReadBudget) -> [[String: Data]]?
    var hasOwnMarker: Bool { get }
    func write(_ items: [[String: Data]]) -> Bool
    func writeText(_ text: String, consumed: @escaping () -> Void) -> Bool
}

private final class LayoutTextProvider: NSObject, NSPasteboardItemDataProvider {
    private let data: Data
    private let lock = NSLock()
    private var consumed: (() -> Void)?
    init(text: String, consumed: @escaping () -> Void) { data = Data(text.utf8); self.consumed = consumed }
    func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType) {
        guard item.setData(data, forType: type) else { return }
        lock.lock()
        let callback = consumed
        consumed = nil
        lock.unlock()
        if let callback { DispatchQueue.main.async(execute: callback) }
    }
}

public final class SystemLayoutPasteboard: LayoutPasteboard {
    private let board = NSPasteboard.general
    private var promisedItem: NSPasteboardItem?
    private var provider: LayoutTextProvider?
    public init() {}
    public var count: Int { board.changeCount }
    public var hasOwnMarker: Bool { board.types?.contains(NSPasteboard.PasteboardType(ownPasteboardType)) == true }
    public func snapshot(budget: LayoutReadBudget) -> [[String: Data]]? {
        guard budget.accepts(bytes: 0) else { return nil }
        var bytes = 0
        var result: [[String: Data]] = []
        for item in board.pasteboardItems ?? [] {
            var saved: [String: Data] = [:]
            for type in item.types {
                guard budget.accepts(bytes: bytes), let data = item.data(forType: type) else { return nil }
                bytes += data.count
                guard budget.accepts(bytes: bytes) else { return nil }
                saved[type.rawValue] = data
            }
            result.append(saved)
        }
        return budget.accepts(bytes: bytes) ? result : nil
    }
    public func write(_ items: [[String: Data]]) -> Bool {
        var objects: [NSPasteboardItem] = []
        for values in items {
            let item = NSPasteboardItem()
            for (type, data) in values {
                guard item.setData(data, forType: NSPasteboard.PasteboardType(type)) else { return false }
            }
            objects.append(item)
        }
        board.clearContents()
        promisedItem = nil; provider = nil
        return objects.isEmpty || board.writeObjects(objects)
    }
    public func writeText(_ text: String, consumed: @escaping () -> Void) -> Bool {
        let item = NSPasteboardItem()
        let provider = LayoutTextProvider(text: text, consumed: consumed)
        guard item.setData(Data(), forType: NSPasteboard.PasteboardType(ownPasteboardType)),
              item.setDataProvider(provider, forTypes: [.string]) else { return false }
        board.clearContents()
        self.provider = provider; promisedItem = item
        return board.writeObjects([item])
    }
}

public final class LayoutSelection {
    public typealias Snapshot = [[String: Data]]
    public typealias Reader = (@escaping () -> Snapshot?, @escaping (Snapshot?) -> Void) -> Void
    private static let readQueue = DispatchQueue(label: "Pult layout clipboard", qos: .userInitiated)
    private static let readLock = NSLock()
    private static var reading = false
    private let board: LayoutPasteboard
    private let quiet: QuietPasteboard
    private let later: (Double, @escaping () -> Void) -> Void
    private let read: Reader
    private var readID = 0
    private let now: () -> TimeInterval
    public private(set) var pendingRestoration: Snapshot?
    public var onRestorationChange: ((Snapshot?) -> Void)?
    public init(board: LayoutPasteboard, quiet: QuietPasteboard = .shared, later: @escaping (Double, @escaping () -> Void) -> Void = { delay, body in DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: body) }, now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }, read: Reader? = nil) {
        self.board = board; self.quiet = quiet; self.later = later; self.now = now
        self.read = read ?? { work, done in
            LayoutSelection.readLock.lock()
            guard !LayoutSelection.reading else { LayoutSelection.readLock.unlock(); done(nil); return }
            LayoutSelection.reading = true
            LayoutSelection.readLock.unlock()
            LayoutSelection.readQueue.async {
                let result = work()
                LayoutSelection.readLock.lock(); LayoutSelection.reading = false; LayoutSelection.readLock.unlock()
                DispatchQueue.main.async { done(result) }
            }
        }
    }
    private func snapshot(maxBytes: Int = 32 * 1024 * 1024, done: @escaping (Snapshot?) -> Void) {
        readID += 1
        let id = readID
        let budget = LayoutReadBudget(maxBytes: maxBytes, now: now)
        later(0.2) { [self] in
            guard readID == id else { return }
            readID += 1
            done(nil)
        }
        read({ [board] in board.snapshot(budget: budget) }) { [self] result in
            guard readID == id else { return }
            readID += 1
            guard let result, budget.accepts(bytes: result.reduce(0) { $0 + $1.values.reduce(0) { $0 + $1.count } }) else { done(nil); return }
            done(result)
        }
    }
    public static func selectedText(_ items: Snapshot) -> String? {
        guard items.count == 1, let item = items.first, Set(sensitivePasteboardTypes).isDisjoint(with: item.keys),
              let data = item[NSPasteboard.PasteboardType.string.rawValue], data.count <= 1024 * 1024,
              let text = String(data: data, encoding: .utf8), !text.isEmpty,
              text.last?.unicodeScalars.allSatisfy({ !CharacterSet.newlines.contains($0) }) == true else { return nil }
        if let metadata = item["vscode-editor-data"] {
            guard let object = try? JSONSerialization.jsonObject(with: metadata) as? [String: Any],
                  object["isFromEmptySelection"] as? Bool == false else { return nil }
        }
        return text
    }
    public func run(valid: @escaping () -> Bool, send: @escaping (UInt16) -> Bool, transform: @escaping (String) -> String, pasted: @escaping () -> Void, completion: @escaping () -> Void) {
        guard valid(), quiet.begin() else { completion(); return }
        let initialCount = board.count
        snapshot { [self] saved in
            guard let saved, board.count == initialCount, valid() else { quiet.end(); completion(); return }
            let marked = board.write([[ownPasteboardType: Data()]])
            let cleared = board.count
            quiet.record(cleared)
            guard marked, valid() else { finish(saved, expected: cleared, completion: completion); return }
            let sent = send(8)
            poll(initial: cleared, saved: saved, remaining: 10, valid: { sent && valid() }, send: send, transform: transform, pasted: pasted, completion: completion)
        }
    }
    private func poll(initial: Int, saved: Snapshot, remaining: Int, valid: @escaping () -> Bool, send: @escaping (UInt16) -> Bool, transform: @escaping (String) -> String, pasted: @escaping () -> Void, completion: @escaping () -> Void) {
        later(0.02) { [self] in
            let copied = board.count
            if copied == initial && remaining > 1 {
                poll(initial: initial, saved: saved, remaining: remaining - 1, valid: valid, send: send, transform: transform, pasted: pasted, completion: completion)
                return
            }
            if copied == initial { quarantine(initial: initial, saved: saved, remaining: 75, completion: completion); return }
            guard copied == initial + 1 else { finish(saved, expected: initial, completion: completion); return }
            quiet.record(copied)
            guard copied != initial, valid() else { finish(saved, expected: copied, completion: completion); return }
            snapshot(maxBytes: 1024 * 1024) { [self] items in
                guard valid(), board.count == copied, let items, let text = Self.selectedText(items) else { finish(saved, expected: copied, completion: completion); return }
                let converted = transform(text)
                guard valid(), board.count == copied else { finish(saved, expected: copied, completion: completion); return }
                paste(converted, saved: saved, valid: valid, send: send, pasted: pasted, completion: completion)
            }
        }
    }
    private func paste(_ text: String, saved: Snapshot, valid: () -> Bool, send: (UInt16) -> Bool, pasted: () -> Void, completion: @escaping () -> Void) {
        var consumed = false
        var sent = false
        var ended = false
        var written = board.count
        let restoreIfConsumed = { [self] in
            guard consumed, sent, !ended else { return }
            ended = true
            later(0.05) { [self] in finish(saved, expected: written, completion: completion) }
        }
        let success = board.writeText(text) {
            consumed = true
            restoreIfConsumed()
        }
        written = board.count
        quiet.record(written)
        guard success, valid(), board.count == written, send(9) else {
            ended = true
            finish(saved, expected: written, completion: completion)
            return
        }
        sent = true
        pasted()
        restoreIfConsumed()
        later(2) { [self] in
            guard !ended else { return }
            ended = true
            quiet.end()
            completion()
        }
    }
    private func quarantine(initial: Int, saved: Snapshot, remaining: Int, completion: @escaping () -> Void) {
        later(0.02) { [self] in
            let copied = board.count
            if copied != initial {
                if !board.hasOwnMarker { quiet.record(copied); finish(saved, expected: copied, completion: completion) }
                else { quiet.end(); completion() }
            } else if remaining > 1 {
                quarantine(initial: initial, saved: saved, remaining: remaining - 1, completion: completion)
            } else { finish(saved, expected: initial, completion: completion) }
        }
    }
    private func finish(_ saved: Snapshot, expected: Int, completion: @escaping () -> Void) {
        guard board.count == expected else { quiet.end(); completion(); return }
        let restored = board.write(saved)
        quiet.record(board.count)
        guard !restored else { quiet.end(); completion(); return }
        pendingRestoration = saved
        onRestorationChange?(saved)
        let retryCount = board.count
        later(0.05) { [self] in
            if board.count == retryCount {
                let restored = board.write(saved)
                quiet.record(board.count)
                if restored {
                    pendingRestoration = nil
                    onRestorationChange?(nil)
                }
            }
            quiet.end()
            completion()
        }
    }
}
