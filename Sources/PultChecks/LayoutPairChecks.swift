import AppKit
import LayoutModule
import PultCore

func layoutPairChecks(table: LayoutTable) throws {
    func known(_ text: String, _ language: LayoutLanguage) -> Bool {
        (language == .english ? ["vs", "python", "here", "hello"] : ["мы", "а", "руку", "привет"]).contains(text.lowercased())
    }
    for (input, output) in [("vs", "мы"), ("Vs", "Мы"), ("VS", "МЫ")] {
        let empty = LayoutTokenFixture(table: table, language: .english)
        empty.known = known
        try empty.type(input + " ")
        expectEqual(empty.text, output + " ")
        check(empty.reason == .pairList)
    }
    let russian = LayoutTokenFixture(table: table, language: .russian)
    russian.known = known
    try russian.type("а ")
    russian.language = .english
    try russian.type("vs ")
    expectEqual(russian.text, "а мы ")
    let english = LayoutTokenFixture(table: table, language: .english)
    english.known = known
    try english.type("Python vs ")
    expectEqual(english.text, "Python vs ")
    check(english.reason == nil)
    let paragraph = LayoutTokenFixture(table: table, language: .english)
    paragraph.known = { _, _ in true }
    let introduction = String(repeating: "the english paragraph continues ", count: 20)
    try paragraph.type(introduction + "Python vs ")
    check(paragraph.state.overflowed)
    expectEqual(paragraph.text, introduction + "Python vs ")
    check(paragraph.reason == nil)
    let longRussian = LayoutTokenFixture(table: table, language: .russian)
    longRussian.known = { _, _ in true }
    let russianIntroduction = String(repeating: "русский абзац продолжается ", count: 50)
    try longRussian.type(russianIntroduction)
    check(longRussian.state.overflowed)
    longRussian.language = .english
    try longRussian.type("vs ")
    expectEqual(longRussian.text, russianIntroduction + "мы ")
    check(longRussian.reason == .pairList)
    for undo in [false, true] {
        let corrected = LayoutTokenFixture(table: table, language: .english)
        corrected.known = known
        try corrected.type(introduction + "ghbdtn ")
        expectEqual(corrected.text, introduction + "привет ")
        if undo { try corrected.option() }
        corrected.language = .english
        try corrected.type("vs ")
        expectEqual(corrected.text, introduction + (undo ? "ghbdtn vs " : "привет мы "))
    }
    let protectedWords: [(LayoutLanguage, [String])] = [
        (.english, ["ru", "cv", "df", "r,", "v,", "vv", "re,", "e[f", "[ti", "here", "cbc", "dfu", "jdf", "nd", "ve"]),
        (.russian, ["шт", "ин", "руку", "ща", "ку", "пи", "ль", "иге", "туче", "лун"])
    ]
    for (language, words) in protectedWords {
        for word in words {
            for context in [false, true] {
                let protected = LayoutTokenFixture(table: table, language: context ? .russian : language)
                protected.known = { _, _ in true }
                if context { try protected.type("а "); protected.language = language }
                try protected.type(word + " ")
                expectEqual(protected.text, (context ? "а " : "") + word + " ")
                check(protected.reason == nil)
            }
        }
    }
    let pairs = [("vs", "мы"), (",s", "бы"), ("pf", "за"), ("bp", "из"), ("b[", "их"), (";t", "же"), ("tot", "еще"), ("j,", "об"), ("dc.", "всю"), (",fu", "баг"), ("ye", "ну"), ("ofc", "щас")]
    expectEqual(LayoutTerms.englishToRussianPairs, Dictionary(uniqueKeysWithValues: pairs))
    for (original, alternate) in pairs {
        let pair = LayoutTokenFixture(table: table, language: .english)
        pair.known = { _, _ in true }
        try pair.type(original + " ")
        expectEqual(pair.text, alternate + " ")
        check(pair.reason == .pairList)
        let reverse = LayoutTokenFixture(table: table, language: .russian)
        reverse.known = { _, _ in true }
        try reverse.type(alternate + " ")
        expectEqual(reverse.text, alternate + " ")
        check(reverse.reason == nil)
        let candidate = try require(LayoutDecision.candidate(try require(table.strokes(for: original, in: .english)), current: .english, table: table))
        check(candidate.conversionReason(previousContext: .language(.english), known: { _, _ in true }) == nil)
        check(candidate.conversionReason(previousContext: .language(.russian), known: { _, _ in true }) == .pairList)
        check(candidate.conversionReason(previousContext: .unknown, known: { _, _ in true }) == nil)
        check(candidate.conversionReason(rule: .convert, previousContext: .unknown, known: { _, _ in false }) == .knownWord)
        check(candidate.conversionReason(known: { _, language in language == .english }) == nil)
        check(candidate.conversionReason(known: { _, language in language == .russian }) == .knownWord)
    }
    let vocabulary = LayoutVocabulary(defaults: LayoutTokenDefaults())
    vocabulary.add("vs", action: .keep)
    let kept = LayoutTokenFixture(table: table, language: .english)
    kept.vocabulary = vocabulary
    kept.known = { _, _ in check(false, "keep bypasses pair list and dictionaries"); return true }
    try kept.type("vs ")
    expectEqual(kept.text, "vs ")
    vocabulary.remove("vs")
    vocabulary.add("vs", action: .convert)
    let forced = LayoutTokenFixture(table: table, language: .english)
    forced.vocabulary = vocabulary
    forced.known = known
    try forced.type("Python vs ")
    expectEqual(forced.text, "Python мы ")
    for (input, expected) in [("руддщ ", "hello vs "), ("ghbdtn ", "привет мы ")] {
        let corrected = LayoutTokenFixture(table: table, language: input == "руддщ " ? .russian : .english)
        corrected.known = known
        try corrected.type(input)
        corrected.language = .english
        try corrected.type("vs ")
        expectEqual(corrected.text, expected)
    }
    for separator in [" ", ", "] {
        let context = LayoutTokenFixture(table: table, language: .english)
        context.known = known
        try context.type("Python" + separator)
        context.state.reset()
        try context.type("vs ")
        expectEqual(context.text, "Python" + separator + "мы ")
    }
    for boundary: UInt16 in [49, 36, 48] {
        var state = LayoutTypingState()
        for stroke in try require(table.strokes(for: "Python vs", in: .english)) {
            state.keyDown(stroke.code, flags: stroke.flags, table: table, language: .english)
        }
        let word = try require(state.keyDown(boundary, flags: [], table: table, language: .english))
        var plan = LayoutCorrection(word: word, boundary: LayoutReplayStroke(LayoutStroke(boundary)), now: 0)
        expectEqual(state.previousWordContext(before: plan), .language(.english))
        if boundary == 49 {
            check(plan.release(now: 0.04))
            for stroke in try require(table.strokes(for: "а ", in: .russian)) {
                state.keyDown(stroke.code, flags: stroke.flags, table: table, language: .russian)
                plan.append(LayoutReplayStroke(stroke))
            }
            expectEqual(state.previousWordContext(before: plan), .language(.english))
        }
        state.reset()
        expectEqual(state.previousWordContext(before: plan), .unknown)
    }
    let vs = try require(table.strokes(for: "vs", in: .english))
    let space = LayoutStroke(49)
    let emptyPlan = LayoutCorrection(word: vs, boundary: LayoutReplayStroke(space), now: 0)
    var missing = LayoutTypingState()
    for stroke in try require(table.strokes(for: "Python ", in: .english)) {
        missing.keyDown(stroke, letter: table.isLetter(stroke))
    }
    for stroke in vs + [space] { missing.keyDown(stroke.code, flags: stroke.flags, table: table, language: .english) }
    expectEqual(missing.previousWordContext(before: emptyPlan), .unknown)
    let candidate = try require(LayoutDecision.candidate(vs, current: .english, table: table))
    check(!candidate.shouldConvert(previousContext: missing.previousWordContext(before: emptyPlan), known: { _, _ in true }))
    missing.reset()
    for stroke in vs + [space] { missing.keyDown(stroke.code, flags: stroke.flags, table: table, language: .english) }
    expectEqual(missing.previousWordContext(before: emptyPlan), .empty)
    check(candidate.shouldConvert(previousContext: missing.previousWordContext(before: emptyPlan), known: { _, _ in true }))
    for language: LayoutLanguage in [.english, .russian] {
        var state = LayoutTypingState()
        let word = language == .english ? "Python" : "Питон"
        for stroke in try require(table.strokes(for: word + String(repeating: "?", count: 1500), in: language)) {
            state.keyDown(stroke.code, flags: stroke.flags, table: table, language: language)
        }
        for stroke in vs + [space] { state.keyDown(stroke.code, flags: stroke.flags, table: table, language: .english) }
        expectEqual(state.previousWordContext(before: emptyPlan), .language(language))
    }
    var edited = LayoutTypingState()
    for stroke in try require(table.strokes(for: introduction + introduction, in: .english)) {
        edited.keyDown(stroke.code, flags: stroke.flags, table: table, language: .english)
    }
    let tail = try require(table.strokes(for: "русский ", in: .russian))
    for stroke in tail { edited.keyDown(stroke.code, flags: stroke.flags, table: table, language: .russian) }
    for _ in tail { edited.keyDown(51, flags: [], table: table, language: .russian) }
    for stroke in vs + [space] { edited.keyDown(stroke.code, flags: stroke.flags, table: table, language: .english) }
    expectEqual(edited.previousWordContext(before: emptyPlan), .language(.english))
    for _ in 0..<3000 { edited.keyDown(51, flags: [], table: table, language: .english) }
    for stroke in vs + [space] { edited.keyDown(stroke.code, flags: stroke.flags, table: table, language: .english) }
    expectEqual(edited.previousWordContext(before: emptyPlan), .unknown)
    check(!candidate.shouldConvert(previousContext: edited.previousWordContext(before: emptyPlan), known: { _, _ in true }))
    for _ in 0..<3000 { edited.keyDown(51, flags: [], table: table, language: .english) }
    for stroke in try require(table.strokes(for: "а ", in: .russian)) {
        edited.keyDown(stroke.code, flags: stroke.flags, table: table, language: .russian)
    }
    for stroke in vs + [space] { edited.keyDown(stroke.code, flags: stroke.flags, table: table, language: .english) }
    expectEqual(edited.previousWordContext(before: emptyPlan), .unknown)
    check(!candidate.shouldConvert(previousContext: edited.previousWordContext(before: emptyPlan), known: { _, _ in true }))
    for stroke in try require(table.strokes(for: "а ", in: .russian)) {
        edited.keyDown(stroke.code, flags: stroke.flags, table: table, language: .russian)
    }
    for stroke in vs + [space] { edited.keyDown(stroke.code, flags: stroke.flags, table: table, language: .english) }
    expectEqual(edited.previousWordContext(before: emptyPlan), .language(.russian))
    check(candidate.shouldConvert(previousContext: edited.previousWordContext(before: emptyPlan), known: { _, _ in true }))
    for language: LayoutLanguage in [.english, .russian] {
        for boundary: UInt16 in [49, 36, 48] {
            var state = LayoutTypingState()
            let prefix = String(repeating: language == .english ? "long english text " : "длинный русский текст ", count: 100)
            for stroke in try require(table.strokes(for: prefix, in: language)) {
                state.keyDown(stroke.code, flags: stroke.flags, table: table, language: language)
            }
            check(state.overflowed)
            for stroke in vs { state.keyDown(stroke.code, flags: stroke.flags, table: table, language: .english) }
            let completed = try require(state.keyDown(boundary, flags: [], table: table, language: .english))
            var plan = LayoutCorrection(word: completed, boundary: LayoutReplayStroke(LayoutStroke(boundary)), now: 0)
            expectEqual(state.previousWordContext(before: plan), .language(language))
            if boundary == 49 {
                check(plan.release(now: 0.04))
                for stroke in try require(table.strokes(for: "а ", in: .russian)) {
                    state.keyDown(stroke.code, flags: stroke.flags, table: table, language: .russian)
                    plan.append(LayoutReplayStroke(stroke))
                }
                expectEqual(state.previousWordContext(before: plan), .language(language))
            }
        }
    }
    var now = Date(timeIntervalSince1970: 1_000_000)
    let learnedBook = LayoutVocabulary(defaults: LayoutTokenDefaults(), now: { now })
    let learning = LayoutLearning(vocabulary: learnedBook, report: { _ in })
    for confirmation in 1...2 {
        let undo = LayoutTokenFixture(table: table, language: .english)
        undo.vocabulary = learnedBook
        undo.learning = learning
        undo.known = known
        try undo.type("vs ")
        expectEqual(undo.text, "мы ")
        try undo.option()
        expectEqual(undo.text, "vs ")
        try undo.type("x")
        if confirmation == 1 { now.addTimeInterval(601) }
    }
    expectEqual(learnedBook.action(for: "vs"), .keep)
    let learnedKeep = LayoutTokenFixture(table: table, language: .english)
    learnedKeep.vocabulary = learnedBook
    learnedKeep.known = known
    try learnedKeep.type("vs ")
    expectEqual(learnedKeep.text, "vs ")
    expectEqual(LayoutLogEvent.convertByPairList.rawValue, "convert by pair list")
}
