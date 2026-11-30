import AppKit
import Carbon.HIToolbox

public enum LayoutLanguage: String, CaseIterable {
    case russian = "com.apple.keylayout.RussianWin"
    case english = "com.apple.keylayout.ABC"
    public var other: Self { self == .russian ? .english : .russian }
    public var dictionary: String { self == .russian ? "ru" : "en" }
}

public struct LayoutStroke: Equatable {
    public let code: UInt16
    public let shift: Bool
    public init(_ code: UInt16, shift: Bool = false) { self.code = code; self.shift = shift }
}

public final class LayoutTable {
    private var sources: [LayoutLanguage: TISInputSource] = [:]
    private var reverse: [LayoutLanguage: [String: LayoutStroke]] = [:]
    private var characters: [LayoutLanguage: [LayoutStrokeKey: String]] = [:]
    private struct LayoutStrokeKey: Hashable { let code: UInt16; let shift: Bool }
    public init() throws {
        for language in LayoutLanguage.allCases {
            let filter = [kTISPropertyInputSourceID as String: language.rawValue] as CFDictionary
            let list = TISCreateInputSourceList(filter, true).takeRetainedValue() as! [TISInputSource]
            guard let source = list.first, let pointer = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else {
                throw NSError(domain: "LayoutModule", code: 1, userInfo: [NSLocalizedDescriptionKey: "Нет раскладки \(language.rawValue)"])
            }
            sources[language] = source
            let data = Unmanaged<CFData>.fromOpaque(pointer).takeUnretainedValue()
            let layout = UnsafeRawPointer(CFDataGetBytePtr(data)).assumingMemoryBound(to: UCKeyboardLayout.self)
            for code in UInt16(0)..<128 {
                for shift in [false, true] {
                    var dead: UInt32 = 0
                    var length = 0
                    var chars = [UniChar](repeating: 0, count: 8)
                    let status = UCKeyTranslate(layout, code, UInt16(kUCKeyActionDown), shift ? UInt32(shiftKey >> 8) : 0, UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysMask), &dead, chars.count, &length, &chars)
                    if status == noErr, length > 0 { characters[language, default: [:]][LayoutStrokeKey(code: code, shift: shift)] = String(utf16CodeUnits: chars, count: length) }
                }
            }
            for code in UInt16(0)..<128 {
                for shift in [false, true] {
                    let key = LayoutStrokeKey(code: code, shift: shift)
                    if let text = characters[language]?[key], reverse[language]?[text] == nil {
                        reverse[language, default: [:]][text] = LayoutStroke(code, shift: shift)
                    }
                }
            }
        }
    }
    public func string(_ strokes: [LayoutStroke], in language: LayoutLanguage) -> String {
        strokes.map { characters[language]?[LayoutStrokeKey(code: $0.code, shift: $0.shift)] ?? "" }.joined()
    }
    public func isLetter(_ stroke: LayoutStroke) -> Bool {
        LayoutLanguage.allCases.contains { language in
            let text = string([stroke], in: language)
            return !text.isEmpty && text.unicodeScalars.allSatisfy { CharacterSet.letters.contains($0) }
        }
    }
    public func strokes(for text: String, in language: LayoutLanguage) -> [LayoutStroke]? {
        var result: [LayoutStroke] = []
        for character in text {
            guard let stroke = reverse[language]?[String(character)] else { return nil }
            result.append(stroke)
        }
        return result
    }
    public func convert(_ text: String, from language: LayoutLanguage) -> String {
        text.map { character in
            guard let strokes = strokes(for: String(character), in: language) else { return String(character) }
            let converted = string(strokes, in: language.other)
            return converted.isEmpty ? String(character) : converted
        }.joined()
    }
    public static func current() -> LayoutLanguage? {
        guard Thread.isMainThread else { return LayoutCurrentSource.shared.value }
        let value = systemCurrent()
        LayoutCurrentSource.shared.value = value
        return value
    }
    private static func systemCurrent() -> LayoutLanguage? {
        guard let source = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(), let pointer = TISGetInputSourceProperty(source, kTISPropertyInputSourceID) else { return nil }
        return LayoutLanguage(rawValue: Unmanaged<CFString>.fromOpaque(pointer).takeUnretainedValue() as String)
    }
    @discardableResult public func select(_ language: LayoutLanguage) -> Bool {
        guard let source = sources[language] else { return false }
        return TISSelectInputSource(source) == noErr
    }
}

public final class LayoutCurrentSource: @unchecked Sendable {
    public static let shared = LayoutCurrentSource()
    private let lock = NSLock()
    private var stored: LayoutLanguage?
    public var value: LayoutLanguage? {
        get { lock.lock(); defer { lock.unlock() }; return stored }
        set { lock.lock(); stored = newValue; lock.unlock() }
    }
}

public enum LayoutDecision {
    public static func allowed(auto: Bool, excluded: Bool, secure: Bool) -> Bool { auto && !excluded && !secure }
    public static func shouldConvert(_ strokes: [LayoutStroke], current: LayoutLanguage, table: LayoutTable, known: (String, LayoutLanguage) -> Bool) -> Bool {
        let original = table.string(strokes, in: current)
        let alternate = table.string(strokes, in: current.other)
        guard strokes.count >= 2, strokes.count <= 64, eligible(original), eligible(alternate), alternate.unicodeScalars.allSatisfy({ CharacterSet.letters.contains($0) }) else { return false }
        return !known(original, current) && known(alternate, current.other)
    }
    private static func eligible(_ word: String) -> Bool {
        guard word.count >= 2 else { return false }
        let letters = word.unicodeScalars.filter { CharacterSet.letters.contains($0) }
        guard !letters.isEmpty, word.unicodeScalars.allSatisfy({ CharacterSet.letters.contains($0) || ",.;'[]`".unicodeScalars.contains($0) }) else { return false }
        let chars = Array(word)
        if chars.count > 1 && chars.dropFirst().contains(where: { $0.isUppercase }) { return false }
        return true
    }
    public static func invertedCase(_ text: String) -> String {
        text.map { $0.isUppercase ? String($0).lowercased() : String($0).uppercased() }.joined()
    }
}

public struct LayoutWordState {
    public private(set) var strokes: [LayoutStroke] = []
    public private(set) var blocked = false
    public private(set) var undo: (strokes: [LayoutStroke], language: LayoutLanguage)?
    public init() {}
    public mutating func append(_ stroke: LayoutStroke, letter: Bool) {
        undo = nil
        guard !blocked else { return }
        guard letter, strokes.count < 64 else { strokes.removeAll(); blocked = true; return }
        strokes.append(stroke)
    }
    public mutating func backspace() { undo = nil; if !strokes.isEmpty { strokes.removeLast() } }
    public mutating func reset() { strokes.removeAll(); blocked = false; undo = nil }
    public mutating func corrected(_ word: [LayoutStroke], from language: LayoutLanguage, space: Bool) {
        reset()
        if space { undo = (word, language) }
    }
    public enum ManualAction: Equatable { case undo, word, selection }
    public var manualAction: ManualAction { undo != nil ? .undo : (!strokes.isEmpty ? .word : .selection) }
}

public struct OptionGesture {
    private var down = false
    private var clean = false
    public init() {}
    public mutating func cancel() { clean = false }
    public mutating func reset() { down = false; clean = false }
    public mutating func flags(option: Bool, other: Bool) -> Bool {
        if option && !down { clean = !other }
        if other { clean = false }
        let fire = down && !option && clean && !other
        down = option
        if !option { clean = false }
        return fire
    }
}

public struct LayoutReplacement {
    public let word: [LayoutStroke]
    public let target: LayoutLanguage
    public let trailingSpace: Bool
    public init(word: [LayoutStroke], target: LayoutLanguage, trailingSpace: Bool) {
        self.word = word; self.target = target; self.trailingSpace = trailingSpace
    }
    @discardableResult public func perform(select: (LayoutLanguage) -> Bool, send: (LayoutStroke) -> Bool) -> Bool {
        guard !word.isEmpty, word.count <= 64, select(target) else { return false }
        for _ in 0..<(word.count + (trailingSpace ? 1 : 0)) { if !send(LayoutStroke(51)) { return false } }
        for stroke in word { if !send(stroke) { return false } }
        if trailingSpace && !send(LayoutStroke(49)) { return false }
        return true
    }
}

public extension LayoutWordState {
    func manualReplacement(current: LayoutLanguage) -> LayoutReplacement? {
        if let undo { return LayoutReplacement(word: undo.strokes, target: undo.language, trailingSpace: true) }
        if !strokes.isEmpty { return LayoutReplacement(word: strokes, target: current.other, trailingSpace: false) }
        return nil
    }
}
