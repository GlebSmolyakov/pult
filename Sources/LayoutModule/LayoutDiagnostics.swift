import Foundation
import os
import PultCore

public enum LayoutLogEvent: String, CaseIterable {
    case tapCreated = "tap created"
    case tapPermission = "tap failed: permissions"
    case tapCreation = "tap failed: creation"
    case tapEnable = "tap failed: enable"
    case tapSource = "tap failed: run loop source"
    case tapTimeout = "tap disabled: timeout"
    case tapUser = "tap disabled: user"
    case tapEnabled = "tap re-enabled"
    case recording = "module inactive: recording"
    case secure = "module inactive: secure input"
    case unknownLayout = "module inactive: unknown layout"
    case noTable = "module inactive: no table"
    case noDictionaries = "module inactive: no dictionaries"
    case click = "run reset: click"
    case arrow = "run reset: arrow"
    case enter = "run reset: return"
    case tab = "run reset: tab"
    case escape = "run reset: escape"
    case command = "run reset: command"
    case control = "run reset: control"
    case appSwitch = "run reset: app switch"
    case layoutSwitch = "run reset: layout switch"
    case secureReset = "run reset: secure"
    case limit = "run reset: limit"
    case appChanged = "cancelled: app changed"
    case substitution = "run reset: possible substitution"
    case correctionSubstitution = "correction: cancelled possible substitution"
    case unsupported = "run reset: unsupported input"
    case ineligible = "boundary: skip not eligible"
    case excluded = "boundary: skip excluded app"
    case autoOff = "boundary: skip auto off"
    case dictionaryNo = "boundary: skip dictionary no"
    case dictionaryOriginalWord = "boundary: skip typed text is a word"
    case dictionaryAlternateUnknown = "boundary: skip other layout not a word"
    case convert = "boundary: convert"
    case convertByLetters = "convert by letters"
    case released = "correction: released late"
    case applied = "correction: applied"
    case correctionApp = "correction: cancelled app changed"
    case correctionLayout = "correction: cancelled layout changed by user"
    case correctionSecure = "correction: cancelled secure input"
    case correctionStale = "correction: cancelled stale"
    case correctionInput = "correction: cancelled input changed"
    case correctionBoundary = "correction: cancelled boundary or limit"
    case correctionWatchdog = "correction: cancelled watchdog"
    case toggleFailedStale = "toggle: failed stale operation"
    case toggleFailedGeneration = "toggle: failed generation"
    case toggleFailedApp = "toggle: failed app changed"
    case toggleFailedLayout = "toggle: failed layout mismatch"
    case toggleFailedSelect = "toggle: failed select"
    case toggleFailedSend = "toggle: failed send"
    case toggleFailedSecure = "toggle: failed secure"
    case correctionFailedStale = "correction: failed stale operation"
    case correctionFailedGeneration = "correction: failed generation"
    case correctionFailedApp = "correction: failed app changed"
    case correctionFailedLayout = "correction: failed layout mismatch"
    case correctionFailedSelect = "correction: failed select"
    case correctionFailedSend = "correction: failed send"
    case correctionFailedSecure = "correction: failed secure"
    case toggleApplied = "toggle: applied"
    case optionTap = "option tap"
    case undo = "option: undo autocorrect"
    case toggle = "option: toggle word"
    case selection = "option: selection"
    case busy = "option: ignored busy"
    case empty = "option: ignored empty"
    case otherModifier = "option: ignored other modifier"
    case notSingle = "option: ignored not single"
    case noChange = "selection: no change"
    case converted = "selection: converted"
    case selectionContext = "selection: cancelled context changed"
    case selectionClipboard = "selection: cancelled clipboard changed"
    case selectionUnavailable = "selection: cancelled clipboard unavailable"
    case selectionText = "selection: cancelled protected or unsupported text"
    case selectionTimeout = "selection: cancelled timeout"
    case selectionSend = "selection: cancelled send failed"
    case selectionWrite = "selection: cancelled write failed"
    case selectionWatchdog = "selection: cancelled watchdog"
    case watchdog = "busy cleared by watchdog"
}

public struct LayoutDiagnostics {
    private static let logger = Logger(subsystem: "local.pult", category: "layout")
    private var inactive: LayoutLogEvent?
    public init() {}
    public static func emitLearning(_ event: LayoutLearningEvent) {
        logger.notice("\(event.rawValue, privacy: .public)")
    }
    public static func emit(_ event: LayoutLogEvent) {
        logger.notice("\(event.rawValue, privacy: .public)")
    }
    public static func emitOutcome(_ event: LayoutLogEvent, counts: LayoutReplayCounts, bundleID: String?) {
        logger.notice("\(event.rawValue, privacy: .public) deletions=\(counts.deletions, privacy: .public) characters=\(counts.characters, privacy: .public) bundle=\(bundleID ?? "unknown", privacy: .public)")
    }
    public mutating func updateInactive(_ reason: LayoutLogEvent?, report: (LayoutLogEvent) -> Void = Self.emit) {
        guard inactive != reason else { return }
        inactive = reason
        if let reason { report(reason) }
    }
}

public struct LayoutReplayCounts: Equatable {
    public private(set) var deletions = 0
    public private(set) var characters = 0
    public init() {}
    public mutating func posted(code: UInt16, text: String?) {
        if code == 51 { deletions += 1 }
        else { characters += text?.count ?? 1 }
    }
}

public struct LayoutBusyWatchdog {
    public private(set) var id = 0
    private var deadline: TimeInterval?
    public init() {}
    @discardableResult public mutating func begin(now: TimeInterval, continuing: Bool = false) -> Int {
        if continuing, deadline != nil { return id }
        id += 1
        deadline = now + 1
        return id
    }
    public mutating func expire(id: Int, now: TimeInterval) -> Bool {
        guard self.id == id, let deadline, now >= deadline else { return false }
        self.deadline = nil
        return true
    }
}

public enum LayoutReplayFailure: String, CaseIterable {
    case stale = "stale operation"
    case generation
    case app = "app changed"
    case layout = "layout mismatch"
    case select
    case send
    case secure
    public var toggleEvent: LayoutLogEvent {
        switch self {
        case .stale: return .toggleFailedStale
        case .generation: return .toggleFailedGeneration
        case .app: return .toggleFailedApp
        case .layout: return .toggleFailedLayout
        case .select: return .toggleFailedSelect
        case .send: return .toggleFailedSend
        case .secure: return .toggleFailedSecure
        }
    }
    public var correctionEvent: LayoutLogEvent {
        switch self {
        case .stale: return .correctionFailedStale
        case .generation: return .correctionFailedGeneration
        case .app: return .correctionFailedApp
        case .layout: return .correctionFailedLayout
        case .select: return .correctionFailedSelect
        case .send: return .correctionFailedSend
        case .secure: return .correctionFailedSecure
        }
    }
    public static func cancellation(_ reason: LayoutLogEvent) -> Self {
        switch reason {
        case .correctionApp: return .app
        case .correctionSecure: return .secure
        case .correctionLayout: return .layout
        default: return .stale
        }
    }
}
