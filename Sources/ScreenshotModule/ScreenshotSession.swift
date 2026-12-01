import Foundation
import CryptoKit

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

public enum ShotFinishReason: String, Sendable {
    case escape, done, returnKey = "return", outside, save
    case activationFailed = "activation failed"
    case regularApplication = "regular application"
    case displayDisconnected = "display disconnected"
    case displaySleep = "display sleep"
    case sessionInactive = "session inactive"
}

public enum ShotActivationKind: String, Sendable {
    case regular, background
}

@MainActor public final class ShotSession {
    public private(set) var isOpen = false
    public private(set) var isSuspended = false
    public private(set) var captureID: UUID?
    public private(set) var activationAttemptID: UUID?
    public private(set) var stabilityID: UUID?
    private var activationAttempts = 0
    private var stableSince: TimeInterval?
    private var hasSelection = false
    private var copiedDigest: SHA256.Digest?
    private var copiedChangeCount: Int?
    private var historyDigest: SHA256.Digest?
    private let prepare: () throws -> Data
    private let copy: (Data) -> Bool
    private let changeCount: () -> Int
    private let contains: (Data) -> Bool
    private let captureHistory: (Data, Int) -> Bool
    public var onReactivate: ((UUID) -> Void)?
    public var onReactivated: (() -> Void)?
    public var onCheckStability: ((UUID, TimeInterval) -> Void)?
    public var onCaptureCancelled: ((ShotFinishReason) -> Void)?
    public var onFinish: ((ShotFinishReason) -> Void)?
    public var onHide: (() -> Void)?
    public var onClose: ((Bool) -> Void)?
    public var onFailure: ((String) -> Void)?
    public init(prepare: @escaping () throws -> Data, copy: @escaping (Data) -> Bool, changeCount: @escaping () -> Int, contains: @escaping (Data) -> Bool, captureHistory: @escaping (Data, Int) -> Bool = { _, _ in true }) {
        self.prepare = prepare; self.copy = copy
        self.changeCount = changeCount; self.contains = contains; self.captureHistory = captureHistory
    }
    public func startCapture() -> UUID {
        let id = UUID(); captureID = id; return id
    }
    public func cancelCapture(reason: ShotFinishReason = .escape) {
        guard captureID != nil else { return }
        captureID = nil; onCaptureCancelled?(reason)
    }
    public func completeCapture(_ id: UUID) -> Bool {
        guard captureID == id else { return false }
        captureID = nil; return true
    }
    public func begin() {
        isOpen = true; isSuspended = false; hasSelection = false
        copiedDigest = nil; copiedChangeCount = nil; historyDigest = nil
        resetActivation()
    }
    public func selected() { hasSelection = true }
    @discardableResult public func copySelection() -> ShotExportAttempt? {
        guard isOpen, hasSelection else { return nil }
        let attempt: ShotExportAttempt
        do {
            let data = try prepare()
            let digest = SHA256.hash(data: data)
            let ownsClipboard = copiedDigest == digest && copiedChangeCount == changeCount()
            let written = ownsClipboard || copy(data)
            let count = changeCount()
            let copied = written && contains(data) && changeCount() == count
            if copied {
                copiedDigest = digest
                copiedChangeCount = count
                if !ownsClipboard || historyDigest != digest {
                    if captureHistory(data, count) { historyDigest = digest }
                }
            }
            attempt = ShotExportAttempt(data: data, copied: copied)
        } catch { attempt = ShotExportAttempt(data: nil, copied: false) }
        if !attempt.copied { onFailure?(ShotExportAttempt.copyError) }
        return attempt
    }
    public func resume() -> Bool {
        guard isOpen, isSuspended else { return false }
        isSuspended = false; resetActivation(); return true
    }
    public func discard() {
        isOpen = false; isSuspended = false; hasSelection = false
        captureID = nil; resetActivation()
    }
    public func activate() {
        guard isOpen, !isSuspended else { return }
        stabilityID = nil; stableSince = nil
        let id = UUID(); activationAttemptID = id
        onReactivate?(id)
    }
    public func deactivate(for application: ShotActivationKind = .background) {
        guard isOpen, !isSuspended else { return }
        if application == .regular { suspend(reason: .regularApplication); return }
        guard activationAttempts < 3 else { suspend(reason: .activationFailed); return }
        activationAttempts += 1
        activate()
    }
    public func checkActivation(_ id: UUID, isActive: Bool, at time: TimeInterval, application: ShotActivationKind = .background) {
        guard isOpen, !isSuspended, activationAttemptID == id else { return }
        activationAttemptID = nil
        if isActive {
            let stability = UUID(); stabilityID = stability; stableSince = time
            onReactivated?(); onCheckStability?(stability, 2)
        } else {
            deactivate(for: application)
        }
    }
    public func checkStableActivation(_ id: UUID, isActive: Bool, at time: TimeInterval, application: ShotActivationKind = .background) {
        guard isOpen, !isSuspended, stabilityID == id, let stableSince else { return }
        guard isActive else { deactivate(for: application); return }
        let remaining = 2 - (time - stableSince)
        if remaining > 0 { onCheckStability?(id, remaining); return }
        activationAttempts = 0; stabilityID = nil; self.stableSince = nil
    }
    public func suspend(reason: ShotFinishReason) {
        cancelCapture(reason: reason)
        guard isOpen, !isSuspended else { return }
        resetActivation()
        isSuspended = true; onHide?()
        _ = finish(reason: reason, restoreApplication: false)
    }
    public func finish(reason: ShotFinishReason = .done, restoreApplication: Bool = true) -> ShotExportAttempt? {
        guard isOpen else { return nil }
        onFinish?(reason)
        guard hasSelection else { close(restoreApplication); return nil }
        guard let attempt = copySelection() else { return nil }
        if attempt.copied { close(restoreApplication) }
        return attempt
    }
    private func close(_ restoreApplication: Bool) {
        discard(); onClose?(restoreApplication)
    }
    private func resetActivation() {
        activationAttemptID = nil; stabilityID = nil; stableSince = nil; activationAttempts = 0
    }
}
