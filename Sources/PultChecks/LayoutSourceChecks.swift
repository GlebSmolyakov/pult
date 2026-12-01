import AppKit
import LayoutModule

private func sourceEvent(_ stroke: LayoutStroke, text: String, type: CGEventType = .keyDown, modifiers: CGEventFlags = [], own: Bool = false, sourceState: CGEventSourceStateID? = .hidSystemState, sourcePID: Int64? = 0) throws -> CGEvent {
    let event = try require(CGEvent(keyboardEventSource: nil, virtualKey: stroke.code, keyDown: type != .keyUp))
    if type == .flagsChanged { event.type = type }
    event.flags = stroke.flags.union(modifiers)
    let units = Array(text.utf16)
    event.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
    if let sourceState { event.setIntegerValueField(.eventSourceStateID, value: Int64(sourceState.rawValue)) }
    if let sourcePID { event.setIntegerValueField(.eventSourceUnixProcessID, value: sourcePID) }
    if own { LayoutModule.markOwnEvent(event) }
    return event
}

private struct SourceTyping {
    var source = LayoutSourceState()
    var state = LayoutTypingState()
    var language: LayoutLanguage
    var resets = 0
    init(_ language: LayoutLanguage) {
        self.language = language
        _ = source.observe(language)
    }
    @discardableResult mutating func key(_ event: CGEvent, table: LayoutTable) -> [LayoutStroke]? {
        let current = source.observeTyping(event, table: table) ?? language
        if current != language { state.reset(); resets += 1; language = current }
        return state.keyDown(UInt16(event.getIntegerValueField(.keyboardEventKeycode)), flags: event.flags, table: table, language: language)
    }
}

func layoutSourceChecks(table: LayoutTable) throws {
    let word = try require(table.strokes(for: "ВЩТУ", in: .russian))
    for cached: LayoutLanguage in [.english, .russian] {
        var typed = SourceTyping(cached)
        for stroke in word { typed.key(try sourceEvent(stroke, text: table.string([stroke], in: .russian)), table: table) }
        expectEqual(typed.language, .russian)
        expectEqual(typed.source.value, .russian)
        expectEqual(typed.resets, cached == .english ? 1 : 0)
        expectEqual(table.string(typed.state.word.strokes, in: typed.language), "ВЩТУ")
        expectEqual(typed.state.learningInput(current: typed.language, table: table)?.word, "ВЩТУ")
        _ = typed.source.observe(.russian)
        expectEqual(typed.source.observeTyping(try sourceEvent(LayoutStroke(58), text: "", type: .flagsChanged, modifiers: .maskAlternate), table: table), .russian)
        var option = OptionGesture()
        check(!option.flags(.maskAlternate, keyCode: 58))
        check(option.flags([], keyCode: 58))
        let replacement = try require(typed.state.manualReplacement(current: typed.language, table: table))
        var visible = "ВЩТУ"
        var target: LayoutLanguage?
        check(replacement.perform(table: table, select: { target = $0; return true }, send: { stroke in
            expectEqual(stroke.code, 51)
            visible.removeLast()
            return true
        }, sendText: { _, text in visible += text; return true }))
        expectEqual(target, .english)
        expectEqual(visible, "DONE")
        let boundary = try require(typed.key(try sourceEvent(LayoutStroke(49), text: " "), table: table))
        let candidate = try require(LayoutDecision.candidate(boundary, current: typed.language, table: table))
        expectEqual(candidate.original, "вщту")
        expectEqual(candidate.alternate, "done")
        check(candidate.shouldConvert { text, language in text == "done" && language == .english })
        let correction = LayoutCorrection(word: boundary, boundary: LayoutReplayStroke(LayoutStroke(49), text: " "), now: 0)
        visible = "ВЩТУ"
        check(correction.perform(table: table, target: typed.language.other, select: { true }, send: { item in
            if item.stroke.code == 51 { visible.removeLast() }
            else { visible += item.text ?? table.string([item.stroke], in: .english) }
            return true
        }))
        visible += " "
        expectEqual(visible, "DONE ")
    }
    var mixed = SourceTyping(.english)
    for stroke in try require(table.strokes(for: "old", in: .english)) {
        mixed.key(try sourceEvent(stroke, text: table.string([stroke], in: .english)), table: table)
    }
    for stroke in word { mixed.key(try sourceEvent(stroke, text: table.string([stroke], in: .russian)), table: table) }
    expectEqual(mixed.resets, 1)
    expectEqual(mixed.state.strokes, word)
    expectEqual(table.string(mixed.state.manualReplacement(current: mixed.language, table: table)!.word, in: .english), "DONE")
    let next = try require(table.strokes(for: "a", in: .english)?.first)
    mixed.key(try sourceEvent(next, text: "a"), table: table)
    expectEqual(mixed.resets, 2)
    expectEqual(mixed.state.strokes, [next])
    expectEqual(mixed.language, .english)

    for language in LayoutLanguage.allCases {
        for shift in [false, true] {
            for capsLock in [false, true] {
                for code: UInt16 in [0, 2, 14, 31, 45, 39, 43] {
                    let stroke = LayoutStroke(code, shift: shift, capsLock: capsLock)
                    let text = table.string([stroke], in: language)
                    guard text.unicodeScalars.allSatisfy({ CharacterSet.letters.contains($0) }) else { continue }
                    var source = LayoutSourceState()
                    _ = source.observe(language.other)
                    expectEqual(source.observeTyping(try sourceEvent(stroke, text: text), table: table), language)
                }
            }
        }
    }
    let russian = try sourceEvent(word[0], text: "В")
    expectEqual(russian.getIntegerValueField(.eventSourceStateID), Int64(CGEventSourceStateID.hidSystemState.rawValue))
    expectEqual(russian.getIntegerValueField(.eventSourceUnixProcessID), 0)
    var source = LayoutSourceState()
    check(source.observeTyping(russian, table: table) == nil, "unsupported source stays inactive")
    _ = source.observe(.english)
    source.selected(.russian)
    expectEqual(source.observeTyping(russian, table: table), .russian)
    expectEqual(source.expected, .russian)
    expectEqual(source.observeTyping(try sourceEvent(word[0], text: "D"), table: table), .english)
    check(source.expected == nil, "event evidence cancels an unconfirmed own selection")
    for event in [
        try sourceEvent(word[0], text: "В", type: .keyUp),
        try sourceEvent(word[0], text: "В", type: .flagsChanged),
        try sourceEvent(word[0], text: "В", own: true),
        try sourceEvent(word[0], text: "В", modifiers: .maskAlternate),
        try sourceEvent(word[0], text: "В", modifiers: .maskCommand),
        try sourceEvent(word[0], text: "В", modifiers: .maskControl),
        try sourceEvent(word[0], text: "В", modifiers: .maskSecondaryFn),
        try sourceEvent(word[0], text: ""),
        try sourceEvent(word[0], text: "🙂"),
        try sourceEvent(word[0], text: "Ф"),
        try sourceEvent(word[0], text: "в"),
        try sourceEvent(word[0], text: "ВВ"),
        try sourceEvent(word[0], text: String(repeating: "В", count: 16)),
        try sourceEvent(LayoutStroke(49), text: " "),
        try sourceEvent(LayoutStroke(44), text: "."),
        try sourceEvent(LayoutStroke(39, shift: true), text: "\"")
    ] {
        _ = source.observe(.english)
        expectEqual(source.observeTyping(event, table: table), .english)
    }
    var replay = SourceTyping(.russian)
    for stroke in word {
        let event = try sourceEvent(stroke, text: table.string([stroke], in: .english), own: true)
        check(LayoutModule.isOwnEvent(event))
        replay.key(event, table: table)
    }
    expectEqual(replay.source.value, .russian)
    expectEqual(replay.resets, 0)
    try layoutSyntheticSourceChecks(table: table)
}

private func layoutSyntheticSourceChecks(table: LayoutTable) throws {
    let prefix = try require(table.strokes(for: "done", in: .english))
    let next = LayoutStroke(0)
    for sourceState: CGEventSourceStateID? in [nil, .combinedSessionState, .privateState, .hidSystemState] {
        let event = try sourceEvent(LayoutStroke(39), text: "э", sourceState: sourceState, sourcePID: nil)
        check(!LayoutModule.isOwnEvent(event))
        expectEqual(event.getIntegerValueField(.eventSourceUnixProcessID), Int64(ProcessInfo.processInfo.processIdentifier))
        if sourceState == .hidSystemState {
            expectEqual(event.getIntegerValueField(.eventSourceStateID), Int64(CGEventSourceStateID.hidSystemState.rawValue))
        }
        var typed = SourceTyping(.english)
        for stroke in prefix { typed.key(try sourceEvent(stroke, text: table.string([stroke], in: .english)), table: table) }
        var expected = typed.state
        expected.keyDown(39, flags: [], table: table, language: .english)
        typed.key(event, table: table)
        expectEqual(typed.source.value, .english)
        expectEqual(typed.language, .english)
        expectEqual(typed.resets, 0)
        expectEqual(typed.state.strokes, expected.strokes)
        expectEqual(typed.state.learningInput(current: .english, table: table)?.word, expected.learningInput(current: .english, table: table)?.word)
        var option = OptionGesture()
        check(!option.flags(.maskAlternate, keyCode: 58))
        check(option.flags([], keyCode: 58))
        let replacement = try require(typed.state.manualReplacement(current: typed.language, table: table))
        expectEqual(replacement.word, expected.manualReplacement(current: .english, table: table)?.word)
        expectEqual(replacement.target, .russian)
        typed.key(try sourceEvent(next, text: "a"), table: table)
        expectEqual(typed.resets, 0)
        expectEqual(typed.state.strokes, prefix + [LayoutStroke(39), next])
    }
    for sourceState: CGEventSourceStateID in [.combinedSessionState, .privateState] {
        let event = try sourceEvent(LayoutStroke(39), text: "э", sourceState: sourceState)
        expectEqual(event.getIntegerValueField(.eventSourceUnixProcessID), 0)
        check(event.getIntegerValueField(.eventSourceStateID) != Int64(CGEventSourceStateID.hidSystemState.rawValue))
        var source = LayoutSourceState()
        _ = source.observe(.english)
        expectEqual(source.observeTyping(event, table: table), .english)
    }
}
