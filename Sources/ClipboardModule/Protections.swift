import Foundation
import Carbon.HIToolbox

public func shouldPaste(expectedChangeCount: Int, actualChangeCount: Int, expectedPID: Int32?, actualPID: Int32?, expires: Double? = nil, now: Double = Date().timeIntervalSince1970) -> Bool {
    guard let expectedPID, expectedPID > 0 else { return false }
    return expectedChangeCount == actualChangeCount && expectedPID == actualPID && (expires == nil || expires! > now)
}

private let secretPatterns: [(String, NSRegularExpression)] = {
    let patterns = [
        ("private-key", #"-----BEGIN (?:[A-Z0-9]+ )*PRIVATE KEY-----"#),
        ("aws", #"\bAKIA[0-9A-Z]{16}\b"#),
        ("github", #"\b(?:ghp_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,})\b"#),
        ("gitlab", #"\bglpat-[A-Za-z0-9_-]{16,}"#),
        ("slack", #"\bxox[abprs]-[A-Za-z0-9-]{10,}"#),
        ("anthropic", #"\bsk-ant-[A-Za-z0-9_-]{16,}"#),
        ("openai", #"\bsk-[A-Za-z0-9_-]{20,}"#),
        ("google", #"\bAIza[0-9A-Za-z_-]{35}(?![0-9A-Za-z_-])"#),
        ("jwt", #"\beyJ[A-Za-z0-9_-]+\.eyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+"#),
        ("bitrix24-webhook", #"(?i)https://[^\s/?#]+/rest/[0-9]+/[A-Za-z0-9_-]+/"#),
        ("bearer", #"(?i)\bBearer\s+[A-Za-z0-9._~+/=-]{20,}"#),
        ("url-secret", #"(?i)https?://[^\s]*[?&](?:token|access_token|secret|password|apikey|api_key)=[^\s&#]+"#)
    ]
    return patterns.compactMap { name, pattern in (try? NSRegularExpression(pattern: pattern)).map { (name, $0) } }
}()

public func secretKind(text: String) -> String? {
    let range = NSRange(text.startIndex..<text.endIndex, in: text)
    return secretPatterns.first { $0.1.firstMatch(in: text, range: range) != nil }?.0
}

public func containsSecret(_ clip: Classified) -> Bool {
    clip.items.contains { item in
        item.reps.contains { rep in
            guard rep.type == "public.utf8-plain-text" || rep.type == "public.url",
                  let text = String(data: rep.data, encoding: .utf8) else { return false }
            return secretKind(text: text) != nil
        }
    }
}

public func isPinShortcut(keyCode: UInt16, charactersIgnoringModifiers: String?, command: Bool) -> Bool {
    command && (keyCode == UInt16(kVK_ANSI_P) || charactersIgnoringModifiers?.lowercased() == "p")
}

public func earliestExpiry(_ values: [Double?]) -> Double? { values.compactMap { $0 }.min() }

public func copySourceSkipReason(current: String?, previous: String?, switchedAt: Double?, now: Double, excluded: Set<String>) -> SkipReason? {
    if let current, excluded.contains(current) { return .excludedSource }
    if let previous, let switchedAt, now - switchedAt < 1.5, excluded.contains(previous) { return .excludedSource }
    return nil
}

public func snippetDisplayText(_ text: String, revealed: Bool = false) -> String {
    revealed || secretKind(text: text) == nil ? text : String(text.prefix(4)) + "•••"
}
