import Foundation
import PultCore
import Vision
import ImageIO

public func correctedLayout(_ text: String) -> String {
    let latin = Array("`qwertyuiop[]asdfghjkl;'zxcvbnm,./~QWERTYUIOP{}ASDFGHJKL:\"ZXCVBNM<>?!@#$%^&*()_+\\|")
    let russian = Array("ёйцукенгшщзхъфывапролджэячсмитьбю.ЁЙЦУКЕНГШЩЗХЪФЫВАПРОЛДЖЭЯЧСМИТЬБЮ,!\"№;%:?*()_+\\/")
    let ruLetters = text.filter { $0.unicodeScalars.allSatisfy { (0x410...0x44f).contains($0.value) || $0.value == 0x401 || $0.value == 0x451 } }.count
    let enLetters = text.filter { $0.isASCII && $0.isLetter }.count
    let mapping = Dictionary(uniqueKeysWithValues: zip(ruLetters > enLetters ? russian : latin, ruLetters > enLetters ? latin : russian))
    return String(text.map { mapping[$0] ?? $0 })
}

public func cleanedLinks(_ text: String) -> String {
    guard let pattern = try? NSRegularExpression(pattern: "https?://[^\\s<>\\\"]+", options: .caseInsensitive) else { return text }
    var result = text
    for match in pattern.matches(in: text, range: NSRange(text.startIndex..., in: text)).reversed() {
        guard let range = Range(match.range, in: result) else { continue }
        let original = String(result[range])
        var address = original
        var suffix = ""
        let standalone = text.trimmingCharacters(in: .whitespacesAndNewlines) == original
        if !standalone {
            while let last = address.last, ".,;!)]}".contains(last) { suffix.insert(address.removeLast(), at: suffix.startIndex) }
        }
        guard let question = address.firstIndex(of: "?"), question < (address.firstIndex(of: "#") ?? address.endIndex), URL(string: address)?.host != nil else { continue }
        let fragment = address[question...].firstIndex(of: "#") ?? address.endIndex
        let query = address[address.index(after: question)..<fragment]
        let removed: Set<String> = ["fbclid", "gclid", "yclid", "_openstat", "mc_cid", "mc_eid", "igshid", "si", "ysclid", "spm"]
        let kept = query.split(separator: "&", omittingEmptySubsequences: false).filter { part in
            let raw = String(part.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).first ?? "")
            let name = (raw.removingPercentEncoding ?? raw).lowercased()
            return !name.hasPrefix("utm_") && !removed.contains(name)
        }
        guard kept.count != query.split(separator: "&", omittingEmptySubsequences: false).count else { continue }
        let newQuery = kept.joined(separator: "&")
        result.replaceSubrange(range, with: String(address[..<question]) + (newQuery.isEmpty ? "" : "?" + newQuery) + address[fragment...] + suffix)
    }
    return result
}

public func joinedTexts(_ texts: [String]) -> String { texts.joined(separator: "\n") }

public func secretPreview(text: String, expires: Double, now: Double = Date().timeIntervalSince1970) -> String {
    "Ключ доступа скрыт — вставится целиком\nУдалится из истории через \(max(0, Int(ceil((expires - now) / 60)))) мин"
}

public struct Snippet: Identifiable, Equatable, Sendable {
    public let id: Int64
    public let title: String
    public let text: String
    public let hotkey: KeyCombo?
    public let created: Double
}

public struct SnippetDraft: Equatable, Sendable {
    public let title: String
    public let text: String

    public init?(record: ClipRecord) {
        guard record.kind == .text || record.kind == .url, record.expires == nil, secretKind(text: record.text) == nil else { return nil }
        title = String(record.text.prefix(40))
        text = record.text
    }
}

public func snippetHotkeyConflicts(_ combo: KeyCombo?, excluding id: Int64?, snippets: [Snippet], historyHotkey: KeyCombo?) -> Bool {
    guard let combo else { return false }
    return combo == historyHotkey || snippets.contains { $0.id != id && $0.hotkey == combo }
}

public enum ClipboardAction: Sendable { case layout, cleanLink, recognizeText }

func recognizedText(items: [[Representation]]) throws -> String {
    let reps = items.flatMap { $0 }
    guard let rep = reps.first(where: { $0.type == "public.png" || $0.type == "public.tiff" }), let source = CGImageSourceCreateWithData(rep.data as CFData, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return "" }
    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .accurate
    request.recognitionLanguages = ["ru-RU", "en-US"]
    request.usesLanguageCorrection = true
    try VNImageRequestHandler(cgImage: image).perform([request])
    return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
}
