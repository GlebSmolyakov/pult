import AppKit
import Darwin

public struct ShotCaptureScope {
    private let overlayWindowIDs: Set<UInt32>
    public init(overlayWindowIDs: Set<UInt32> = []) { self.overlayWindowIDs = overlayWindowIDs }
    public func excludes(windowID: UInt32) -> Bool { overlayWindowIDs.contains(windowID) }
}

public enum ShotTool: Int, CaseIterable {
    case crop, rectangle, arrow, text, blur, pencil, marker, number
    public var title: String { ["Правка области", "Рамка", "Стрелка", "Текст", "Размытие", "Карандаш", "Маркер", "Номер"][rawValue] }
    public var symbol: String { ["crop", "rectangle", "arrow.up.right", "textformat", "textformat", "pencil", "highlighter", "1.circle"][rawValue] }
    public var usesColor: Bool { self != .crop && self != .blur }
    public var usesWidth: Bool { self != .crop && self != .blur }
}

public enum ShotHandle: Int, CaseIterable {
    case bottomLeft, bottom, bottomRight, right, topRight, top, topLeft, left
    public func point(in r: CGRect) -> CGPoint {
        [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.midX, y: r.minY), CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.maxX, y: r.midY), CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.midX, y: r.maxY), CGPoint(x: r.minX, y: r.maxY), CGPoint(x: r.minX, y: r.midY)][rawValue]
    }
}

public enum ShotSelectionZone: Equatable {
    case outside, inside, handle(ShotHandle)
}

public enum ShotGeometry {
    public static func selectionZone(at point: CGPoint, in selection: CGRect) -> ShotSelectionZone {
        guard !selection.isEmpty else { return .outside }
        if let handle = ShotHandle.allCases.first(where: {
            let center = $0.point(in: selection)
            return abs(center.x - point.x) <= 7 && abs(center.y - point.y) <= 7
        }) { return .handle(handle) }
        return selection.contains(point) ? .inside : .outside
    }
    public static func selection(from a: CGPoint, to b: CGPoint, bounds: CGRect, scale: CGFloat) -> CGRect {
        let r = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y)).intersection(bounds)
        guard !r.isNull, r.width > 0, r.height > 0 else { return .zero }
        let x = floor(r.minX * scale) / scale, y = floor(r.minY * scale) / scale
        return CGRect(x: x, y: y, width: ceil(r.maxX * scale) / scale - x, height: ceil(r.maxY * scale) / scale - y).intersection(bounds)
    }
    public static func pixels(_ r: CGRect, bounds: CGRect, scale: CGFloat) -> CGRect {
        let r = selection(from: r.origin, to: CGPoint(x: r.maxX, y: r.maxY), bounds: bounds, scale: scale)
        return CGRect(x: (r.minX * scale).rounded(), y: ((bounds.height - r.maxY) * scale).rounded(), width: (r.width * scale).rounded(), height: (r.height * scale).rounded())
    }
    public static func resize(_ r: CGRect, handle: ShotHandle, to p: CGPoint, bounds: CGRect, scale: CGFloat) -> CGRect {
        let minimum = 1 / scale
        let p = CGPoint(x: min(bounds.maxX, max(bounds.minX, p.x)), y: min(bounds.maxY, max(bounds.minY, p.y)))
        var x0 = r.minX, x1 = r.maxX, y0 = r.minY, y1 = r.maxY
        if [.bottomLeft, .topLeft, .left].contains(handle) { x0 = min(p.x, x1 - minimum) }
        if [.bottomRight, .topRight, .right].contains(handle) { x1 = max(p.x, x0 + minimum) }
        if [.bottomLeft, .bottomRight, .bottom].contains(handle) { y0 = min(p.y, y1 - minimum) }
        if [.topLeft, .topRight, .top].contains(handle) { y1 = max(p.y, y0 + minimum) }
        return selection(from: CGPoint(x: x0, y: y0), to: CGPoint(x: x1, y: y1), bounds: bounds, scale: scale)
    }
    public static func move(_ r: CGRect, delta: CGPoint, bounds: CGRect, scale: CGFloat) -> CGRect {
        let x = min(bounds.maxX - r.width, max(bounds.minX, r.minX + delta.x))
        let y = min(bounds.maxY - r.height, max(bounds.minY, r.minY + delta.y))
        return CGRect(x: (x * scale).rounded() / scale, y: (y * scale).rounded() / scale, width: r.width, height: r.height)
    }
    public static func arrowHead(from a: CGPoint, to b: CGPoint, width: CGFloat) -> [CGPoint] {
        let angle = atan2(b.y - a.y, b.x - a.x), length = max(12, width * 4)
        return [CGPoint(x: b.x - length * cos(angle - .pi / 6), y: b.y - length * sin(angle - .pi / 6)), b, CGPoint(x: b.x - length * cos(angle + .pi / 6), y: b.y - length * sin(angle + .pi / 6))]
    }
}

public struct ShotAnnotation {
    public var tool: ShotTool
    public var points: [CGPoint]
    public var color: NSColor
    public var width: CGFloat
    public var text: String
    public var number: Int
    public init(tool: ShotTool, points: [CGPoint], color: NSColor = .systemRed, width: CGFloat = 3, text: String = "", number: Int = 0) {
        self.tool = tool; self.points = points; self.color = color; self.width = width; self.text = text; self.number = number
    }
    public var rect: CGRect {
        guard let a = points.first, let b = points.last else { return .zero }
        return CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
    }
}

public struct ShotState {
    public var selection: CGRect
    public var annotations: [ShotAnnotation]
    public init(selection: CGRect = .zero, annotations: [ShotAnnotation] = []) { self.selection = selection; self.annotations = annotations }
}

public final class ShotHistory {
    public private(set) var state: ShotState
    private var past: [ShotState] = []
    private var future: [ShotState] = []
    public var canUndo: Bool { !past.isEmpty }
    public var canRedo: Bool { !future.isEmpty }
    public var nextNumber: Int { (state.annotations.filter { $0.tool == .number }.map(\.number).max() ?? 0) + 1 }
    public init(_ state: ShotState = ShotState()) { self.state = state }
    public func commit(_ next: ShotState) { past.append(state); state = next; future.removeAll() }
    public func undo() { guard let value = past.popLast() else { return }; future.append(state); state = value }
    public func redo() { guard let value = future.popLast() else { return }; past.append(state); state = value }
}

public enum ShotFiles {
    public static func filename(date: Date, timeZone: TimeZone = .current) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        f.timeZone = timeZone
        f.dateFormat = "yyyy-MM-dd-HH-mm-ss"
        return "Screenshot-" + f.string(from: date) + ".png"
    }
    public static func destination(directory: URL, date: Date, timeZone: TimeZone = .current, exists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) -> URL {
        let name = filename(date: date, timeZone: timeZone)
        let stem = String(name.dropLast(4))
        var candidate = directory.appendingPathComponent(name), suffix = 2
        while exists(candidate.path) { candidate = directory.appendingPathComponent("\(stem)-\(suffix).png"); suffix += 1 }
        return candidate
    }
    public static func directory() throws -> URL {
        guard let home = getpwuid(getuid())?.pointee.pw_dir else { throw ShotError.home }
        return URL(fileURLWithPath: String(cString: home), isDirectory: true).appendingPathComponent("Screenshots", isDirectory: true)
    }
    public static func save(_ data: Data, directory: URL? = nil, date: Date = Date()) throws -> URL {
        let folder = try directory ?? self.directory()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var url = destination(directory: folder, date: date)
        while true {
            do { try data.write(to: url, options: .withoutOverwriting); return url }
            catch CocoaError.fileWriteFileExists { url = destination(directory: folder, date: date) }
        }
    }
}

public enum ShotError: Error { case home, image, arguments, display }

public final class ShotPermission {
    private var requested = false
    public init() {}
    public func check(preflight: () -> Bool, request: () -> Void) -> Bool {
        if preflight() { return true }
        if !requested { requested = true; request() }
        return false
    }
}
