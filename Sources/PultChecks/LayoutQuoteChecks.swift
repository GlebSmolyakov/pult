import AppKit
import LayoutModule
import PultCore

func layoutQuoteChecks(table: LayoutTable) throws {
    func typed(_ text: String, language: LayoutLanguage, keepQuotes: Bool = true) throws -> LayoutTypingState {
        var state = LayoutTypingState()
        for stroke in try require(table.strokes(for: text, in: language)) {
            state.keyDown(stroke.code, flags: stroke.flags, table: table, language: language, keepQuotes: keepQuotes)
        }
        return state
    }
    for (original, converted, source): (String, String, LayoutLanguage) in [
        ("\"вуьщ", "\"demo", .russian), ("вуьщ\"", "demo\"", .russian),
        ("\"ltvj", "\"демо", .english), ("ltvj\"", "демо\"", .english),
        ("ву\"ьщ", "de\"mo", .russian), ("lt\"vj", "де\"мо", .english),
        ("\"вуьщ\" ", "\"demo\" ", .russian), ("@demo", "\"вуьщ", .english),
        (".вуьщ", "/demo", .russian), ("\"вуьщ! ", "\"demo! ", .russian),
        ("\"вуьщ!\"", "\"demo!\"", .russian), ("\"вуьщ!\" ", "\"demo!\" ", .russian),
        ("\"ltvj!\"", "\"демо!\"", .english), ("\"ltvj!\" ", "\"демо!\" ", .english),
        ("вуьщ \"", "demo \"", .russian), ("ltvj \"", "демо \"", .english),
        ("\"\"вуьщ\"\"", "\"\"demo\"\"", .russian), ("\"\"ltvj\"\"", "\"\"демо\"\"", .english),
        ("\".фкс", "\"/arc", .russian), ("\".вуьщ", "\"/demo", .russian),
        ("\"/arc", "\".фкс", .english), ("раньше \".фкс", "раньше \"/arc", .russian)
    ] {
        var state = try typed(original, language: source)
        var language = source
        var visible = original
        for expected in [converted, original, converted, original] {
            let replacement = try require(state.manualReplacement(current: language, table: table))
            check(replacement.perform(table: table, select: { language = $0; return true }, send: { stroke in
                if stroke.code == 51 { visible.removeLast() }
                else { visible += table.string([stroke], in: language) }
                return true
            }, sendText: { _, text in visible += text; return true }))
            state.manualCompleted(replacement, table: table)
            expectEqual(visible, expected)
        }
    }
    for (original, word, tail, source): (String, String, String, LayoutLanguage) in [
        ("\"вуьщ!\"", "\"вуьщ", "!\"", .russian), ("\"вуьщ!\" ", "\"вуьщ", "!\" ", .russian),
        ("\"ltvj!\"", "\"ltvj", "!\"", .english), ("\"ltvj!\" ", "\"ltvj", "!\" ", .english)
    ] {
        let state = try typed(original, language: source)
        let replacement = try require(state.manualReplacement(current: source, table: table))
        expectEqual(table.string(replacement.word, in: source), word)
        expectEqual(replacement.tail.map { $0.text ?? table.string([$0.stroke], in: source) }.joined(), tail)
        let input = state.learningInput(current: source, table: table)
        expectEqual(input?.word, source == .russian ? "вуьщ" : "ltvj")
        expectEqual(input?.tokenLength, original.trimmingCharacters(in: .whitespaces).count)
        expectEqual(input?.closed, true)
    }
    expectEqual(table.convert("\"вуьщ\"", from: .russian), "\"demo\"")
    expectEqual(table.convert("\"ltvj\"", from: .english), "\"демо\"")
    expectEqual(table.convert("@demo", from: .english), "\"вуьщ")
    expectEqual(table.convert("\"вуьщ", from: .russian, keepQuotes: false), "@demo")
    expectEqual(table.convert("\"ltvj", from: .english, keepQuotes: false), "Эдемо")
    let legacy = try typed("\"вуьщ", language: .russian, keepQuotes: false)
    let legacyReplacement = try require(legacy.manualReplacement(current: .russian, table: table))
    var legacyOutput = ""
    check(legacyReplacement.perform(table: table, select: { _ in true }, send: { _ in true }, sendText: { _, text in legacyOutput += text; return true }))
    expectEqual(legacyOutput, "@demo")
    for original in ["вуьщ", "\"вуьщ", "вуьщ\"", "\"вуьщ\"", "ву\"ьщ"] {
        for late in [false, true] {
            var state = try typed(original, language: .russian)
            let input = state.learningInput(current: .russian, table: table)
            expectEqual(input?.word, "вуьщ")
            let word = try require(state.keyDown(49, flags: [], table: table, language: .russian))
            let candidate = try require(LayoutDecision.candidate(word, current: .russian, table: table))
            expectEqual(candidate.original, "вуьщ")
            expectEqual(candidate.alternate, "demo")
            check(candidate.shouldConvert { text, language in text == "demo" && language == .english })
            check(!candidate.shouldConvert(rule: .keep) { _, _ in true })
            check(candidate.shouldConvert(rule: .convert) { _, _ in false })
            var plan = LayoutCorrection(word: word, boundary: LayoutReplayStroke(LayoutStroke(49), text: " "), now: 0)
            var visible = original
            if late { check(plan.release(now: 0.05)); visible += " " }
            check(plan.perform(table: table, target: .english, select: { true }, send: { item in
                if item.stroke.code == 51 { visible.removeLast() }
                else { visible += item.text ?? table.string([item.stroke], in: .english) }
                return true
            }))
            if !late { visible += " " }
            let expected = original.replacingOccurrences(of: "в", with: "d").replacingOccurrences(of: "у", with: "e").replacingOccurrences(of: "ь", with: "m").replacingOccurrences(of: "щ", with: "o")
            expectEqual(visible, expected + " ")
            state.correctionCompleted(plan, from: .russian, table: table)
            let undo = try require(state.manualReplacement(current: .english, table: table))
            check(undo.perform(table: table, select: { _ in true }, send: { stroke in
                if stroke.code == 51 { visible.removeLast() }
                else { visible += table.string([stroke], in: .russian) }
                return true
            }, sendText: { _, text in visible += text; return true }))
            expectEqual(visible, original + " ")
        }
    }
    let suite = "local.pult.quote-checks.\(UUID().uuidString)"
    let defaults = try require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let vocabulary = LayoutVocabulary(defaults: defaults)
    for (initial, suffix, expected, source): (String, String, String, LayoutLanguage) in [
        ("ву", "\"mo", "вуьщ", .russian), ("lt", "\"мо", "ltvj", .english)
    ] {
        for leadingQuotes in [0, 25, 26] {
            var state = try typed(String(repeating: "\"", count: leadingQuotes) + initial, language: source)
            let input = try require(state.learningInput(current: source, table: table))
            let replacement = try require(state.manualReplacement(current: source, table: table))
            let learning = LayoutLearning(vocabulary: vocabulary, report: { _ in })
            learning.manual(word: input.word, source: source, target: source.other, tokenLength: input.tokenLength, known: { _ in false })
            state.manualCompleted(replacement, table: table)
            for key in try require(table.strokes(for: suffix + " \"", in: source.other)) {
                let stroke = key.preservingQuote(table: table, language: source.other, enabled: true)
                learning.continued(by: stroke, table: table)
            }
            learning.continued(by: LayoutStroke(0), table: table)
            expectEqual(vocabulary.candidate(for: expected, action: .convert) != nil, leadingQuotes <= 25)
            check(vocabulary.candidate(for: initial, action: .convert) == nil)
            vocabulary.remove(expected)
        }
    }
    for original in ["вуьщ", "\"вуьщ", "вуьщ\"", "ву\"ьщ"] {
        var state = try typed(original, language: .russian)
        let input = try require(state.learningInput(current: .russian, table: table))
        let strokes = try require(state.keyDown(49, flags: [], table: table, language: .russian))
        let lookup = table.string(LayoutDecision.wordStrokes(strokes, table: table), in: .russian)
        for action in LayoutRuleAction.allCases {
            vocabulary.add("вуьщ", action: action)
            let rule = LayoutDecision.rule(for: lookup, command: false, vocabulary: vocabulary)
            expectEqual(rule, action)
            let candidate = try require(LayoutDecision.candidate(strokes, current: .russian, table: table, rule: rule))
            expectEqual(candidate.shouldConvert(rule: rule) { _, _ in false }, action == .convert)
        }
        vocabulary.remove("вуьщ")
        let learning = LayoutLearning(vocabulary: vocabulary, report: { _ in })
        learning.manual(word: input.word, source: .russian, target: .english, tokenLength: input.tokenLength, separated: true, known: { _ in false })
        learning.continued(by: LayoutStroke(0), table: table)
        check(vocabulary.candidate(for: "вуьщ", action: .convert) != nil)
        vocabulary.remove("вуьщ")
        learning.automatic(word: input.word, language: .russian, tokenLength: input.tokenLength)
        learning.manual(word: "demo", source: .english, target: .russian, known: { _ in true })
        learning.continued(by: LayoutStroke(0), table: table)
        check(vocabulary.candidate(for: "вуьщ", action: .keep) != nil)
        vocabulary.remove("вуьщ")
    }
    for (original, converted, source): (String, String, LayoutLanguage) in [
        (".фкс", "/arc", .russian), ("\".фкс", "\"/arc", .russian),
        (".\"фкс", "/\"arc", .russian), ("\".\"фкс", "\"/\"arc", .russian),
        ("\"/arc", "\".фкс", .english)
    ] {
        for late in [false, true] {
            var state = try typed(original, language: source)
            let expectedWord = source == .russian ? "фкс" : "arc"
            expectEqual(state.learningInput(current: source, table: table)?.word, expectedWord)
            let strokes = try require(state.keyDown(49, flags: [], table: table, language: source))
            let word = table.string(LayoutDecision.wordStrokes(strokes, table: table), in: source)
            expectEqual(word, expectedWord)
            vocabulary.add(expectedWord, action: .keep)
            expectEqual(LayoutDecision.rule(for: word, command: false, vocabulary: vocabulary), .keep)
            vocabulary.remove(expectedWord)
            guard let candidate = LayoutDecision.candidate(strokes, current: source, table: table) else { check(false); continue }
            let alternate = source == .russian ? "arc" : "фкс"
            check(candidate.shouldConvert { text, language in text == alternate && language == source.other })
            var plan = LayoutCorrection(word: strokes, boundary: LayoutReplayStroke(LayoutStroke(49), text: " "), now: 0)
            var visible = original
            if late { check(plan.release(now: 0.05)); visible += " " }
            check(plan.perform(table: table, target: source.other, select: { true }, send: { item in
                if item.stroke.code == 51 { visible.removeLast() }
                else { visible += item.text ?? table.string([item.stroke], in: source.other) }
                return true
            }))
            if !late { visible += " " }
            expectEqual(visible, converted + " ")
        }
    }
    for original in ["\".", "\".\"", ".\""] {
        var state = try typed(original, language: .russian)
        var language = LayoutLanguage.russian
        var visible = original
        for expected in [original.replacingOccurrences(of: ".", with: "/"), original] {
            guard let replacement = state.manualReplacement(current: language, table: table) else { check(false); break }
            check(replacement.perform(table: table, select: { language = $0; return true }, send: { stroke in
                if stroke.code == 51 { visible.removeLast() }
                else { visible += table.string([stroke], in: language) }
                return true
            }, sendText: { _, text in visible += text; return true }))
            state.manualCompleted(replacement, table: table)
            expectEqual(visible, expected)
        }
    }
}
