import Foundation

public enum LayoutLetters {
    private struct Model {
        let indexes: [Unicode.Scalar: Int]
        let counts: [UInt32]
        let total: Double
        init(alphabet: String, counts: [UInt32]) {
            indexes = Dictionary(uniqueKeysWithValues: alphabet.unicodeScalars.enumerated().map { ($0.element, $0.offset) })
            self.counts = counts
            total = Double(counts.reduce(UInt64(0)) { $0 + UInt64($1) }) + 0.1 * Double(counts.count)
        }
        func score(_ text: String) -> (mean: Double, minimum: UInt32)? {
            let letters = Array(text.unicodeScalars)
            guard letters.count >= 4 else { return nil }
            var sum = 0.0
            var minimum = UInt32.max
            for (a, b) in zip(letters, letters.dropFirst()) {
                let count: UInt32
                if let first = indexes[a], let second = indexes[b] { count = counts[first * indexes.count + second] }
                else { count = 0 }
                sum += log((Double(count) + 0.1) / total)
                minimum = min(minimum, count)
            }
            return (sum / Double(letters.count - 1), minimum)
        }
    }
    private static let english = Model(alphabet: "abcdefghijklmnopqrstuvwxyz", counts: englishCounts)
    private static let russian = Model(alphabet: "абвгдеёжзийклмнопрстуфхцчшщъыьэюя", counts: russianCounts)
    public static func shouldSwitchEarly(original: String, alternate: String, language: LayoutLanguage, dictionaryAvailable: Bool) -> Bool {
        guard (4...64).contains(original.count), original.count == alternate.count,
              original == original.lowercased() || original == original.uppercased() || original.dropFirst() == original.dropFirst().lowercased() else { return false }
        let source = language == .english ? english : russian
        let target = language == .english ? russian : english
        let fromText = original.lowercased(), toText = alternate.lowercased()
        guard fromText.unicodeScalars.allSatisfy({ source.indexes[$0] != nil }),
              toText.unicodeScalars.allSatisfy({ target.indexes[$0] != nil }) else { return false }
        let sourceStarts = language == .english ? englishStarts : russianStarts
        let targetStarts = language == .english ? russianStarts : englishStarts
        guard sourceStarts[String(fromText.prefix(3)), default: 0] == 0,
              targetStarts[String(toText.prefix(3)), default: 0] >= (dictionaryAvailable ? 5 : 10),
              let from = source.score(fromText), let to = target.score(toText) else { return false }
        return to.minimum >= (dictionaryAvailable ? 2 : 5) && to.mean >= (dictionaryAvailable ? -7.0 : -6.5) && to.mean - from.mean >= (dictionaryAvailable ? 1.0 : 1.25)
    }
    public static func shouldConvert(original: String, alternate: String, language: LayoutLanguage) -> Bool {
        guard original.count >= 4, original.count <= 64, original.count == alternate.count,
              (original == original.lowercased() || original == original.uppercased() || original.dropFirst() == original.dropFirst().lowercased()),
              !original.unicodeScalars.contains(where: { CharacterSet.decimalDigits.contains($0) }) else { return false }
        let source = language == .english ? english : russian
        let target = language == .english ? russian : english
        let lowered = alternate.lowercased()
        guard lowered.unicodeScalars.allSatisfy({ target.indexes[$0] != nil }),
              let from = source.score(original.lowercased()), let to = target.score(lowered) else { return false }
        return from.minimum <= 1 && to.minimum >= 2 && to.mean >= -7.5 && to.mean - from.mean >= 1.0
    }
}
