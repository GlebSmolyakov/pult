import Carbon.HIToolbox
import Foundation

public struct LayoutSourceCandidate: Equatable {
    public let id: String
    public let language: LayoutLanguage?
    public let enabled: Bool
    public init(id: String, language: LayoutLanguage?, enabled: Bool) {
        self.id = id
        self.language = language
        self.enabled = enabled
    }
}

public struct LayoutSourcePreference {
    private var lastUsed: [LayoutLanguage: String] = [:]
    public init() {}
    public mutating func observe(_ id: String, among sources: [LayoutSourceCandidate]) {
        guard let source = sources.first(where: { $0.id == id && $0.enabled }), let language = source.language else { return }
        lastUsed[language] = id
    }
    public func target(_ language: LayoutLanguage, among sources: [LayoutSourceCandidate]) -> String? {
        let matching = sources.filter { $0.enabled && $0.language == language }
        for id in [lastUsed[language], "com.apple.keylayout.ABC", "com.apple.keylayout.US"].compactMap({ $0 }) {
            if matching.contains(where: { $0.id == id }) { return id }
        }
        return matching.first?.id
    }
}

struct LayoutKeyboardData {
    let data: CFData
    init?(_ source: TISInputSource) {
        guard let pointer = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        data = Unmanaged<CFData>.fromOpaque(pointer).takeUnretainedValue()
    }
    func string(code: UInt16, shift: Bool = false, capsLock: Bool = false) -> String? {
        guard let bytes = CFDataGetBytePtr(data) else { return nil }
        let layout = UnsafeRawPointer(bytes).assumingMemoryBound(to: UCKeyboardLayout.self)
        var dead: UInt32 = 0
        var length = 0
        var chars = [UniChar](repeating: 0, count: 8)
        let modifiers = (shift ? UInt32(shiftKey) : 0) | (capsLock ? UInt32(alphaLock) : 0)
        let status = UCKeyTranslate(layout, code, UInt16(kUCKeyActionDown), modifiers >> 8, UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysMask), &dead, chars.count, &length, &chars)
        guard status == noErr, length > 0 else { return nil }
        return String(utf16CodeUnits: chars, count: length)
    }
}

public final class LayoutKeyboardSources {
    static let shared = LayoutKeyboardSources()
    private enum Classification { case known(LayoutLanguage), unknown }
    private var classifications: [String: Classification] = [:]
    private var references: [LayoutLanguage: [UInt16: String]] = [:]
    private var enabled: [LayoutSourceCandidate]?
    private var preference = LayoutSourcePreference()
    public init() {}
    static func property(_ source: TISInputSource, _ key: CFString) -> String? {
        guard let pointer = TISGetInputSourceProperty(source, key) else { return nil }
        return Unmanaged<CFString>.fromOpaque(pointer).takeUnretainedValue() as String
    }
    static func source(_ id: String) -> TISInputSource? {
        let filter = [kTISPropertyInputSourceID as String: id] as CFDictionary
        return (TISCreateInputSourceList(filter, true).takeRetainedValue() as! [TISInputSource]).first
    }
    public func language(forSourceID id: String) -> LayoutLanguage? {
        guard Thread.isMainThread, let source = Self.source(id) else { return nil }
        return language(source)
    }
    private func reference(_ language: LayoutLanguage) -> [UInt16: String]? {
        if let result = references[language] { return result }
        guard let source = Self.source(language.rawValue), let data = LayoutKeyboardData(source) else { return nil }
        let alphabet = Set((language == .english ? "abcdefghijklmnopqrstuvwxyz" : "абвгдежзийклмнопрстуфхцчшщъыьэюя").map(String.init))
        let englishCodes: [UInt16] = [0, 11, 8, 2, 14, 3, 5, 4, 34, 38, 40, 37, 46, 45, 31, 35, 12, 15, 1, 17, 32, 9, 13, 7, 16, 6]
        let codes = language == .english ? englishCodes : englishCodes + [33, 30, 41, 39, 43, 47]
        var result: [UInt16: String] = [:]
        for code in codes {
            if let text = data.string(code: code), alphabet.contains(text) { result[code] = text }
        }
        guard result.count == alphabet.count, Set(result.values) == alphabet else { return nil }
        references[language] = result
        return result
    }
    func language(_ source: TISInputSource) -> LayoutLanguage? {
        guard let id = Self.property(source, kTISPropertyInputSourceID),
              Self.property(source, kTISPropertyInputSourceType) == kTISTypeKeyboardLayout as String else { return nil }
        if let cached = classifications[id] {
            if case let .known(language) = cached { return language }
            return nil
        }
        guard let data = LayoutKeyboardData(source) else { classifications[id] = .unknown; return nil }
        for language in LayoutLanguage.allCases {
            guard let reference = reference(language) else { continue }
            guard reference.allSatisfy({ data.string(code: $0.key) == $0.value }) else { continue }
            if language == .russian {
                guard (UInt16(0)..<128).contains(where: { code in
                    data.string(code: code) == "ё" || data.string(code: code, shift: true) == "ё"
                }) else { continue }
            }
            classifications[id] = .known(language)
            return language
        }
        classifications[id] = .unknown
        return nil
    }
    func candidates(refresh: Bool = false) -> [LayoutSourceCandidate] {
        if !refresh, let enabled { return enabled }
        let filter = [kTISPropertyInputSourceType as String: kTISTypeKeyboardLayout as String,
                      kTISPropertyInputSourceIsEnabled as String: true] as CFDictionary
        let list = TISCreateInputSourceList(filter, false).takeRetainedValue() as! [TISInputSource]
        let result = list.compactMap { source -> LayoutSourceCandidate? in
            guard let id = Self.property(source, kTISPropertyInputSourceID) else { return nil }
            return LayoutSourceCandidate(id: id, language: language(source), enabled: true)
        }
        enabled = result
        return result
    }
    func target(_ language: LayoutLanguage) -> String? {
        preference.target(language, among: candidates())
    }
    func observe(_ id: String) {
        preference.observe(id, among: candidates())
    }
    func current(refresh: Bool = false) -> LayoutLanguage? {
        let sources = candidates(refresh: refresh)
        guard let current = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
              let id = Self.property(current, kTISPropertyInputSourceID) else { return nil }
        observe(id)
        guard LayoutLanguage.allCases.allSatisfy({ preference.target($0, among: sources) != nil }) else { return nil }
        return sources.first(where: { $0.id == id })?.language
    }
}
