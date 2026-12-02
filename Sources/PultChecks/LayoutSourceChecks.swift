import AppKit
import LayoutModule
import PultCore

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
    var diagnostics = LayoutDiagnostics()
    var messages: [String] = []
    var language: LayoutLanguage
    var resets = 0
    init(_ language: LayoutLanguage) {
        self.language = language
        _ = source.observe(language)
    }
    @discardableResult mutating func key(_ event: CGEvent, table: LayoutTable) -> [LayoutStroke]? {
        guard let current = source.observeTyping(event, table: table) else {
            state.reset()
            diagnostics.droppedUnknownLanguage(keyDown: event.type == .keyDown)
            return nil
        }
        if current != language { state.reset(); diagnostics.reset(.layoutSwitch); resets += 1; language = current }
        if event.type == .keyUp { return nil }
        if event.type == .flagsChanged {
            state.modifiersChanged(event.flags)
            if event.flags.contains(.maskSecondaryFn) { diagnostics.reset(.function) }
            return nil
        }
        guard event.type == .keyDown else { state.reset(); diagnostics.reset(.click); return nil }
        let code = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
        let stroke = LayoutStroke(code, flags: event.flags)
        if event.flags.intersection([.maskCommand, .maskControl, .maskAlternate, .maskSecondaryFn]).isEmpty, state.maySubstitute(stroke) {
            state.reset()
            diagnostics.reset(.substitution)
            return nil
        }
        let diagnostic = diagnostics.boundary(state.word)
        let previousCount = state.word.strokes.count
        let previouslyBlocked = state.word.blocked
        let overflowed = state.overflowed
        let word = state.keyDown(code, flags: event.flags, table: table, language: language)
        diagnostics.keyDown(code, flags: event.flags, boundary: table.isBoundary(stroke), previousCount: previousCount, previouslyBlocked: previouslyBlocked, word: state.word, overflowed: !overflowed && state.overflowed)
        if let word, LayoutDecision.candidate(word, current: language, table: table) == nil { messages.append(diagnostic.message) }
        return word
    }
}

func layoutSourceChecks(table: LayoutTable) throws {
    try layoutLeadingPunctuationChecks()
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
    try layoutAfterReturnChecks(table: table)
    try layoutBoundaryReasonChecks(table: table)
    try layoutEmptyWordContextChecks(table: table)
}

private func layoutBoundaryReasonChecks(table: LayoutTable) throws {
    for (text, expected) in [("", "boundary: skip empty word"), (String(repeating: "f", count: 65), "boundary: skip blocked word"), ("iPhone", "boundary: skip ineligible form")] {
        for boundary: UInt16 in [49, 36, 48] {
            var typed = SourceTyping(.english)
            for stroke in try require(table.strokes(for: text, in: .english)) {
                typed.key(try sourceEvent(stroke, text: ""), table: table)
            }
            let reason = LayoutDiagnostics.ineligible(typed.state.word)
            let word = try require(typed.key(try sourceEvent(LayoutStroke(boundary), text: ""), table: table))
            check(LayoutDecision.candidate(word, current: .english, table: table) == nil)
            expectEqual(reason.rawValue, expected)
            expectEqual(typed.messages.count, 1)
            expectEqual(typed.messages.last, text.isEmpty ? "boundary: skip empty word after initial state unknown language drops=none" : expected)
            check(!typed.state.word.blocked, "boundary resets the blocked flag after its reason was captured")
        }
    }
}

private func layoutEmptyWordContextChecks(table: LayoutTable) throws {
    func boundary(_ typed: inout SourceTyping, after reason: LayoutEmptyWordReason, drops: LayoutUnknownLanguageDrops = .none) throws {
        let count = typed.messages.count
        let word = try require(typed.key(try sourceEvent(LayoutStroke(49), text: ""), table: table))
        check(word.isEmpty, "empty word after \(reason.rawValue)")
        check(typed.messages.count == count + 1, "one boundary event after \(reason.rawValue)")
        check(typed.messages.last == "boundary: skip empty word after \(reason.rawValue) unknown language drops=\(drops.rawValue)", "boundary reason \(reason.rawValue): \(typed.messages.last ?? "missing")")
    }
    let letter = try require(table.strokes(for: "f", in: .english)?.first)
    for reason in LayoutEmptyWordReason.allCases {
        var typed = SourceTyping(.english)
        typed.diagnostics.reset(reason)
        try boundary(&typed, after: reason)
    }
    for (event, expected): (LayoutLogEvent?, LayoutEmptyWordReason) in [
        (.appSwitch, .appSwitch), (.layoutSwitch, .layoutSwitch), (.click, .click), (.secureReset, .secure),
        (.correctionApp, .appSwitch), (.correctionLayout, .layoutSwitch), (.correctionSecure, .secure), (nil, .invalidated)
    ] {
        var typed = SourceTyping(.english)
        typed.key(try sourceEvent(letter, text: ""), table: table)
        typed.state.reset()
        typed.diagnostics.reset(.reset(event))
        try boundary(&typed, after: expected)
    }
    for (code, flags, expected): (UInt16, CGEventFlags, LayoutEmptyWordReason) in [
        (36, [], .enter), (48, [], .tab), (53, [], .escape), (123, [], .arrow), (124, [], .arrow),
        (125, [], .arrow), (126, [], .arrow), (115, [], .arrow), (119, [], .arrow), (116, [], .arrow),
        (121, [], .arrow), (117, [], .arrow), (0, .maskCommand, .command), (0, .maskControl, .control),
        (0, .maskAlternate, .option), (0, .maskSecondaryFn, .function), (51, [], .backspace), (122, [], .unsupported)
    ] {
        var typed = SourceTyping(.english)
        typed.key(try sourceEvent(letter, text: ""), table: table)
        typed.key(try sourceEvent(LayoutStroke(code), text: "", modifiers: flags), table: table)
        try boundary(&typed, after: expected)
    }
    var clicked = SourceTyping(.english)
    clicked.key(try sourceEvent(letter, text: ""), table: table)
    let mouse = try require(CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown, mouseCursorPosition: .zero, mouseButton: .left))
    clicked.key(mouse, table: table)
    try boundary(&clicked, after: .click)
    var switched = SourceTyping(.english)
    switched.key(try sourceEvent(letter, text: ""), table: table)
    _ = switched.source.observe(.russian)
    try boundary(&switched, after: .layoutSwitch)
    var function = SourceTyping(.english)
    function.key(try sourceEvent(letter, text: ""), table: table)
    function.key(try sourceEvent(LayoutStroke(63), text: "", type: .flagsChanged, modifiers: .maskSecondaryFn), table: table)
    try boundary(&function, after: .function)
    var separated = SourceTyping(.english)
    separated.key(try sourceEvent(letter, text: ""), table: table)
    separated.key(try sourceEvent(LayoutStroke(44), text: ""), table: table)
    try boundary(&separated, after: .boundary)
    var substituted = SourceTyping(.english)
    for _ in 0..<2 { substituted.key(try sourceEvent(LayoutStroke(27), text: ""), table: table) }
    try boundary(&substituted, after: .substitution)
    var overflow = SourceTyping(.english)
    for _ in 0..<513 { overflow.key(try sourceEvent(LayoutStroke(44), text: ""), table: table) }
    check(overflow.state.overflowed)
    try boundary(&overflow, after: .overflow)
    for code: UInt16 in [36, 48] {
        var typed = SourceTyping(.english)
        typed.diagnostics.reset(.click)
        typed.key(try sourceEvent(LayoutStroke(code), text: ""), table: table)
        expectEqual(typed.messages, ["boundary: skip empty word after click unknown language drops=none"])
        try boundary(&typed, after: code == 36 ? .enter : .tab)
    }
    for count in [0, 1, 2, 4, 5, 6, 100] {
        var typed = SourceTyping(.english)
        _ = typed.source.observe(nil)
        for _ in 0..<count {
            typed.key(try sourceEvent(letter, text: ""), table: table)
            typed.key(try sourceEvent(letter, text: "", type: .keyUp), table: table)
        }
        typed.key(try sourceEvent(LayoutStroke(58), text: "", type: .flagsChanged), table: table)
        _ = typed.source.observe(.english)
        let category: LayoutUnknownLanguageDrops = count == 0 ? .none : count == 1 ? .one : count < 5 ? .few : .many
        try boundary(&typed, after: .unknownLanguage, drops: category)
        typed.key(try sourceEvent(letter, text: ""), table: table)
        expectEqual(typed.diagnostics.boundary(typed.state.word).unknownLanguageDrops, .none)
        typed.key(try sourceEvent(LayoutStroke(36), text: ""), table: table)
        try boundary(&typed, after: .enter)
    }
    var cumulative = SourceTyping(.english)
    for _ in 0..<2 { cumulative.diagnostics.droppedUnknownLanguage(keyDown: true) }
    cumulative.state.reset()
    cumulative.diagnostics.reset(.layoutSwitch)
    try boundary(&cumulative, after: .layoutSwitch, drops: .few)
    var admitted = SourceTyping(.english)
    admitted.key(try sourceEvent(letter, text: ""), table: table)
    var activation = LayoutActivationGate()
    let event = try sourceEvent(letter, text: "")
    event.setIntegerValueField(.eventTargetUnixProcessID, value: 101)
    check(!activation.permits(event, activation: LayoutActivation(pid: 100, epoch: 1), retained: false))
    admitted.state.reset()
    admitted.diagnostics.reset(.activationAdmission)
    check(!activation.permits(event, activation: LayoutActivation(pid: 100, epoch: 1), retained: false))
    activation.confirmed()
    try boundary(&admitted, after: .activationAdmission)
    var retained = SourceTyping(.english)
    retained.key(try sourceEvent(letter, text: ""), table: table)
    var held = LayoutRetainedQueue<CGEvent>()
    let recipient = LayoutActivation(pid: 100, epoch: 1)
    _ = try require(held.begin([event], recipient: recipient))
    retained.diagnostics.reset(.activationRetained)
    check(!held.append(event, recipient: LayoutActivation(pid: 101, epoch: 2), state: &retained.state))
    try boundary(&retained, after: .activationRetained)
    var replayed = SourceTyping(.english)
    let operation = try require(held.begin([event], recipient: recipient))
    replayed.diagnostics.reset(.activationRetained)
    check(held.append(event, recipient: recipient, state: &replayed.state))
    let batch = try require(held.finish(operation: operation, recipient: recipient))
    var delivered = 0
    check(LayoutEventDelivery.deliverRetained(batch.events, pid: recipient.pid, operation: operation,
        currentOperation: { held.operation }, isMainThread: { true }, secure: { false }, currentPID: { recipient.pid },
        activationEpoch: recipient.epoch, currentActivationEpoch: { recipient.epoch }) { _, _ in
            replayed.diagnostics.reset(.activationReplay)
            delivered += 1
        })
    expectEqual(delivered, 2)
    try boundary(&replayed, after: .activationReplay)
    for trigger in [false, true] {
        for append in [false, true] {
            var typed = SourceTyping(.english)
            var queue = LayoutEventQueue<CGEvent>()
            let target = LayoutEventTarget(pid: 100, generation: 1)
            queue.begin(target: target, trigger: trigger ? event : nil)
            if append { check(queue.append(event)) }
            expectEqual(queue.hasEvents, trigger || append)
            typed.diagnostics.cancelledQueue(hadEvents: queue.hasEvents, fallback: .appSwitch)
            expectEqual(queue.cancel(replay: true, current: LayoutEventTarget(pid: 101, generation: 2)).count, 0)
            typed.state.reset()
            try boundary(&typed, after: trigger || append ? .eventQueueCancelled : .appSwitch)
        }
    }
    for processed in [false, true] {
        var typed = SourceTyping(.english)
        var queue = LayoutEventQueue<CGEvent>()
        let target = LayoutEventTarget(pid: 100, generation: 1)
        let operation = queue.begin(target: target, trigger: event)
        check(queue.append(event))
        let hadEvents = queue.hasEvents
        let previousOperation = queue.operation
        let changed = LayoutEventTarget(pid: 101, generation: 2)
        if processed { check(queue.finishProcessed(operation: operation, current: changed) == nil) }
        else { check(queue.takeTrigger(operation: operation, current: changed) == nil) }
        if queue.operation != previousOperation, hadEvents { typed.diagnostics.reset(.eventQueueCancelled) }
        try boundary(&typed, after: .eventQueueCancelled)
    }
}

private func layoutAfterReturnChecks(table: LayoutTable) throws {
    let suite = "PultChecks.afterReturn.\(UUID().uuidString)"
    let defaults = try require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let vocabulary = LayoutVocabulary(defaults: defaults)
    vocabulary.add("xnj", action: .convert)
    vocabulary.add("что", action: .convert)
    for unicode in [true, false] {
        for transition in ["return", "tab", "source notification", "source event", "unsupported source"] {
            if transition == "source event" && !unicode { continue }
            var typed = SourceTyping(transition == "source event" ? .russian : .english)
            for stroke in try require(table.strokes(for: "old", in: .english)) {
                typed.key(try sourceEvent(stroke, text: unicode ? table.string([stroke], in: typed.language) : ""), table: table)
            }
            let resetCode: UInt16 = transition == "tab" ? 48 : 36
            _ = try require(typed.key(try sourceEvent(LayoutStroke(resetCode), text: ""), table: table))
            check(typed.state.strokes.isEmpty && !typed.state.word.blocked)
            if transition == "source notification" {
                _ = typed.source.observe(.russian)
                _ = typed.source.observe(.english)
            }
            if transition == "unsupported source" {
                _ = typed.source.observe(nil)
                typed.key(try sourceEvent(LayoutStroke(0), text: ""), table: table)
                check(typed.state.strokes.isEmpty)
                _ = typed.source.observe(.english)
            }
            var visible = ""
            var replacements = 0
            for text in ["f", "xnj"] {
                for stroke in try require(table.strokes(for: text, in: .english)) {
                    typed.key(try sourceEvent(stroke, text: unicode ? table.string([stroke], in: .english) : ""), table: table)
                    typed.key(try sourceEvent(stroke, text: "", type: .keyUp), table: table)
                    visible += table.string([stroke], in: .english)
                }
                check(!typed.state.word.blocked)
                let word = try require(typed.key(try sourceEvent(LayoutStroke(49), text: unicode ? " " : ""), table: table))
                expectEqual(table.string(word, in: .english), text)
                let rule = vocabulary.action(for: text)
                let candidate = try require(LayoutDecision.candidate(word, current: typed.language, table: table, rule: rule))
                check(candidate.shouldConvert(rule: rule, vocabulary: vocabulary, known: { word, language in
                    LayoutCandidate.singleLetterWords[language]?.contains(word) ?? false
                }))
                let correction = LayoutCorrection(word: word, boundary: LayoutReplayStroke(LayoutStroke(49), text: " "), now: 0)
                check(correction.perform(table: table, target: .russian, select: { true }, send: { item in
                    if item.stroke.code == 51 { visible.removeLast() }
                    else { visible += item.text ?? table.string([item.stroke], in: .russian) }
                    return true
                }))
                visible += " "
                replacements += 1
                typed.state.correctionCompleted(correction, from: .english, table: table)
            }
            expectEqual(visible, "а что ")
            expectEqual(replacements, 2)
        }
    }
}

private func layoutLeadingPunctuationChecks() throws {
    for sourceID in ["com.apple.keylayout.Russian", "com.apple.keylayout.RussianWin"] {
        let table = try LayoutTable(russianSourceID: sourceID)
        for (code, english, russian): (UInt16, String, String) in [
            (43, ",", "б"), (47, ".", "ю"), (41, ";", "ж"),
            (39, "'", "э"), (33, "[", "х"), (30, "]", "ъ")
        ] {
            let stroke = LayoutStroke(code)
            expectEqual(table.string([stroke], in: .english), english)
            expectEqual(table.string([stroke], in: .russian), russian)
            check(table.isLetter(stroke), sourceID)
            check(!table.isBoundary(stroke), sourceID)
            expectEqual(LayoutDecision.wordStrokes([stroke], table: table), [stroke])
        }
        expectEqual(table.string([LayoutStroke(50)], in: .russian), sourceID.hasSuffix("Win") ? "ё" : "]")
        for (original, expected) in [("ghbdtn,", "привет,"), ("ghbdtn.", "привет."), ("ghbdtn...", "привет..."), ("k.,k.", "люблю"), ("rke,", "клуб")] {
            let fixture = LayoutTokenFixture(table: table, language: .english)
            fixture.known = { text, language in language == .russian && ["привет", "люблю", "клуб"].contains(text) }
            try fixture.type(original + " ")
            expectEqual(fixture.text, expected + " ")
            try fixture.option()
            expectEqual(fixture.text, original + " ")
            try fixture.option()
            expectEqual(fixture.text, expected + " ")
        }
        for released in [false, true] {
            let keys = try require(table.strokes(for: "ghbdtn.", in: .english))
            let decision = LayoutDecision.conversion(keys, current: .english, table: table, known: { text, language in text == "привет" && language == .russian })
            check(decision.reason != nil)
            var plan = LayoutCorrection(word: keys, boundary: LayoutReplayStroke(LayoutStroke(49), text: " "), now: 0)
            plan.preserveWordSuffix(decision.suffix)
            var state = LayoutTypingState()
            for stroke in keys + [LayoutStroke(49)] { state.keyDown(stroke.code, flags: stroke.flags, table: table, language: .english) }
            var visible = "ghbdtn."
            if released {
                check(plan.release(now: 0.06))
                let next = try require(table.strokes(for: "x", in: .english)?.first)
                plan.append(LayoutReplayStroke(next))
                state.keyDown(next.code, flags: next.flags, table: table, language: .english)
                visible += " x"
            }
            check(plan.perform(table: table, target: .russian, select: { true }, send: { item in
                if item.stroke.code == 51 { visible.removeLast() }
                else { visible += item.text ?? table.string([item.stroke], in: .russian) }
                return true
            }))
            if !released { visible += " " }
            expectEqual(visible, released ? "привет. ч" : "привет. ")
            state.correctionCompleted(plan, from: .english, table: table)
            expectEqual(state.manualReplacement(current: .russian, table: table)?.target, .english)
        }
        for prefix: [LayoutStroke] in [[], [LayoutStroke(49)], [LayoutStroke(36)]] {
            let before = table.string(prefix, in: .english)
            for cached in LayoutLanguage.allCases {
                for (original, expected) in [(",tp", "без"), ("'nj", "это"), (";t", "же"), ("[jhjij", "хорошо")] {
                    let keys = try require(table.strokes(for: original, in: .english))
                    var typed = SourceTyping(cached)
                    for stroke in prefix + keys {
                        typed.key(try sourceEvent(stroke, text: table.string([stroke], in: .english)), table: table)
                    }
                    expectEqual(typed.language, .english)
                    check(typed.state.word.strokes == keys, "leading letter retained: \(sourceID) \(original)")
                    let replacement = try require(typed.state.manualReplacement(current: typed.language, table: table))
                    var visible = before + original
                    check(replacement.perform(table: table, select: { _ in true }, send: { stroke in
                        expectEqual(stroke.code, 51)
                        visible.removeLast()
                        return true
                    }, sendText: { _, text in visible += text; return true }))
                    check(visible == before + expected, "manual: \(sourceID) \(original)")
                    let word = try require(typed.key(try sourceEvent(LayoutStroke(49), text: " "), table: table))
                    let candidate = LayoutDecision.candidate(word, current: typed.language, table: table)
                    check(candidate?.shouldConvert { text, language in text == expected && language == .russian } == true, "automatic: \(sourceID) \(original)")
                    var plan = LayoutCorrection(word: word, boundary: LayoutReplayStroke(LayoutStroke(49), text: " "), now: 0)
                    check(plan.release(now: 0.04))
                    visible = before + original + " "
                    if candidate?.shouldConvert(known: { text, language in text == expected && language == .russian }) == true {
                        check(plan.perform(table: table, target: .russian, select: { true }, send: { item in
                            if item.stroke.code == 51 { visible.removeLast() }
                            else { visible += item.text ?? table.string([item.stroke], in: .russian) }
                            return true
                        }))
                    }
                    check(visible == before + expected + " ", "automatic stream: \(sourceID) \(original)")
                }
            }
        }
        for punctuation in [",", "."] {
            let end = try require(table.strokes(for: punctuation, in: .russian)?.first)
            check(table.isBoundary(end), "Russian punctuation stays a boundary")
            var state = LayoutTypingState()
            let keys = try require(table.strokes(for: "ghbdtn", in: .english))
            for stroke in keys { state.keyDown(stroke.code, flags: stroke.flags, table: table, language: .english) }
            let word = try require(state.keyDown(end.code, flags: end.flags, table: table, language: .english, literal: punctuation))
            expectEqual(word, keys)
            let plan = LayoutCorrection(word: word, boundary: LayoutReplayStroke(end, text: punctuation), now: 0)
            var visible = "ghbdtn"
            check(plan.perform(table: table, target: .russian, select: { true }, send: { item in
                if item.stroke.code == 51 { visible.removeLast() }
                else { visible += item.text ?? table.string([item.stroke], in: .russian) }
                return true
            }))
            visible += punctuation
            expectEqual(visible, "привет" + punctuation)
            state.correctionCompleted(plan, from: .english, table: table)
            expectEqual(state.manualReplacement(current: .russian, table: table)?.tail.last?.text, punctuation)
        }
    }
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
