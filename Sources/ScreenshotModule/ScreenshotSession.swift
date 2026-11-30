import Foundation

public struct ShotExportAttempt {
    public let data: Data?
    public let copied: Bool
    public static let copyError = "Не удалось скопировать в буфер"
    public func message(file: Result<URL, Error>? = nil) -> String? {
        guard let file else { return copied ? nil : Self.copyError }
        switch file {
        case .success(let url):
            return copied ? "Сохранено: \(url.lastPathComponent)\nСкопировано в буфер" : "Файл записан: \(url.lastPathComponent)\n\(Self.copyError)"
        case .failure(let error):
            return "Не удалось сохранить: \(error.localizedDescription)\n" + (copied ? "Скопировано в буфер" : Self.copyError)
        }
    }
}

@MainActor public final class ShotSession {
    public private(set) var isOpen = false
    public private(set) var isSuspended = false
    private var hasSelection = false
    private let prepare: () throws -> Data
    private let copy: (Data) -> Bool
    public var onHide: (() -> Void)?
    public var onClose: ((Bool) -> Void)?
    public var onFailure: ((String) -> Void)?
    public init(prepare: @escaping () throws -> Data, copy: @escaping (Data) -> Bool) {
        self.prepare = prepare; self.copy = copy
    }
    public func begin() { isOpen = true; isSuspended = false; hasSelection = false }
    public func selected() { hasSelection = true }
    public func resume() -> Bool {
        guard isOpen, isSuspended else { return false }
        isSuspended = false; return true
    }
    public func discard() { isOpen = false; isSuspended = false; hasSelection = false }
    public func deactivate() {
        guard isOpen, !isSuspended else { return }
        isSuspended = true; onHide?()
        _ = finish(restoreApplication: false)
    }
    public func finish(restoreApplication: Bool = true) -> ShotExportAttempt? {
        guard isOpen else { return nil }
        guard hasSelection else { close(restoreApplication); return nil }
        let attempt: ShotExportAttempt
        do {
            let data = try prepare()
            attempt = ShotExportAttempt(data: data, copied: copy(data))
        } catch { attempt = ShotExportAttempt(data: nil, copied: false) }
        if attempt.copied { close(restoreApplication) }
        else { onFailure?(ShotExportAttempt.copyError) }
        return attempt
    }
    private func close(_ restoreApplication: Bool) {
        discard(); onClose?(restoreApplication)
    }
}
