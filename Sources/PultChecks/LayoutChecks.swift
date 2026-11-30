import AppKit
import Carbon.HIToolbox
import LayoutModule
import PultCore

func layoutChecks() throws {
    let table: LayoutTable
    do { table = try LayoutTable() }
    catch { check(false, "Нужны установленные RussianWin и ABC: \(error.localizedDescription)"); return }
    let russianWords: Set<String> = ["привет", "как", "будет", "люблю"]
    let englishWords: Set<String> = ["hello", "how", "are", "you"]
    func known(_ word: String, _ language: LayoutLanguage) -> Bool {
        (language == .russian ? russianWords : englishWords).contains(word.lowercased())
    }
    for (text, language, expected) in [
        ("ghbdtn", LayoutLanguage.english, "привет"), ("Ghbdtn", .english, "Привет"),
        ("руддщ", .russian, "hello"), ("рщц", .russian, "how"), ("фку", .russian, "are"), ("нщг", .russian, "you"),
        (",eltn", .english, "будет"), ("k.,k.", .english, "люблю")
    ] {
        let strokes = try require(table.strokes(for: text, in: language))
        expectEqual(table.string(strokes, in: language), text)
        expectEqual(table.string(strokes, in: language.other), expected)
        check(LayoutDecision.shouldConvert(strokes, current: language, table: table, known: known), text)
        expectEqual(table.convert(text, from: language), expected)
        expectEqual(table.convert(expected, from: language.other), text)
    }
    for (text, language) in [("привет", LayoutLanguage.russian), ("hello", .english), ("iPhone", .english), ("API", .english), ("user@mail.ru", .english), ("abc123", .english), ("https://", .english), ("camelCase", .english), ("snake_case", .english), ("a", .english)] {
        let strokes = try require(table.strokes(for: text, in: language))
        check(!LayoutDecision.shouldConvert(strokes, current: language, table: table, known: known), text)
    }
    let address = try require(table.strokes(for: "руддщюцщкдв", in: .russian))
    check(!LayoutDecision.shouldConvert(address, current: .russian, table: table, known: { _, language in language == .english }), "never convert to address-like candidate")
    let word = try require(table.strokes(for: "ghbdtn", in: .english))
    check(!LayoutDecision.shouldConvert(word, current: .english, table: table, known: { _, _ in true }), "both known")
    check(!LayoutDecision.shouldConvert(word, current: .english, table: table, known: { _, _ in false }), "neither known")
    check(table.isLetter(LayoutStroke(43)), "comma is Russian letter")
    check(table.isLetter(LayoutStroke(47)), "period is Russian letter")
    expectEqual(LayoutDecision.invertedCase("пРИВЕТ Hello 123!"), "Привет hELLO 123!")
    expectEqual(table.convert("Привет, мир!\n🙂", from: .russian), "Ghbdtn? vbh!\n🙂")
    var state = LayoutWordState()
    var gesture = OptionGesture()
    check(!gesture.flags(option: true, other: false))
    check(gesture.flags(option: false, other: false))
    check(!gesture.flags(option: true, other: false))
    gesture.cancel()
    check(!gesture.flags(option: false, other: false), "key/mouse cancels Option")
    check(!gesture.flags(option: true, other: true))
    check(!gesture.flags(option: false, other: false), "modifier combination is not Option tap")
    expectEqual(state.manualAction, .selection)
    for stroke in word { state.append(stroke, letter: table.isLetter(stroke)) }
    expectEqual(state.manualAction, .word)
    var sent: [LayoutStroke] = []
    var selected: LayoutLanguage?
    let replacement = try require(state.manualReplacement(current: .english))
    check(replacement.perform(select: { selected = $0; return true }, send: { sent.append($0); return true }))
    expectEqual(selected, .russian)
    expectEqual(sent, Array(repeating: LayoutStroke(51), count: 6) + word)
    state.corrected(word, from: .english, space: true)
    expectEqual(state.manualAction, .undo)
    sent.removeAll()
    let undo = try require(state.manualReplacement(current: .russian))
    check(undo.perform(select: { selected = $0; return true }, send: { sent.append($0); return true }))
    expectEqual(selected, .english)
    expectEqual(sent, Array(repeating: LayoutStroke(51), count: 7) + word + [LayoutStroke(49)])
    sent.removeAll()
    check(!undo.perform(select: { _ in false }, send: { sent.append($0); return true }))
    check(sent.isEmpty, "failed TIS selection never deletes text")
    var attempts = 0
    check(!undo.perform(select: { _ in true }, send: { _ in attempts += 1; return false }))
    expectEqual(attempts, 1)

    state.corrected(word, from: .english, space: false)
    expectEqual(state.manualAction, .selection)
    state.corrected(word, from: .english, space: true)
    state.append(word[0], letter: true)
    expectEqual(state.manualAction, .word)
    state.backspace()
    expectEqual(state.manualAction, .selection)
    for _ in 0..<65 { state.append(word[0], letter: true) }
    check(state.blocked && state.strokes.isEmpty, "word length bounded, never convert suffix")
    state.reset()
    state.append(LayoutStroke(18), letter: false)
    state.append(word[0], letter: true)
    check(state.blocked && state.strokes.isEmpty, "number/path/code contaminates entire token")
    state.reset()
    check(!state.blocked)
    check(LayoutDecision.allowed(auto: true, excluded: false, secure: false))
    check(!LayoutDecision.allowed(auto: false, excluded: false, secure: false))
    check(!LayoutDecision.allowed(auto: true, excluded: true, secure: false))
    check(!LayoutDecision.allowed(auto: true, excluded: false, secure: true))
    let suite = "PultChecks.layout.\(UUID().uuidString)"
    let defaults = try require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let settings = PultSettings(defaults: defaults)
    check(settings.layoutAutoSwitch)
    expectEqual(settings.layoutExcludedBundleIDs.count, 5)
    expectEqual(settings.layoutCaseHotkey, KeyCombo(keyCode: 6, carbonModifiers: UInt32(controlKey | optionKey)))
    settings.layoutAutoSwitch = false
    settings.layoutCaseHotkey = KeyCombo(keyCode: 7, carbonModifiers: UInt32(cmdKey | optionKey))
    expectEqual(PultSettings(defaults: defaults).layoutCaseHotkey, settings.layoutCaseHotkey)
    check(!PultSettings(defaults: defaults).layoutAutoSwitch)
}

private func layoutEqual<T: Equatable>(_ actual: T, _ expected: T, _ message: String = "", file: StaticString = #fileID, line: UInt = #line) {
    check(actual == expected, message, file: file, line: line)
}

private final class FakeLayoutPasteboard: LayoutPasteboard {
    var count = 1
    var items: [[String: Data]] = [["public.utf8-plain-text": Data("original".utf8), "public.rtf": Data([1, 2])]]
    var text: String? {
        return items.first?["public.utf8-plain-text"].flatMap { String(data: $0, encoding: .utf8) }
    }
    var hasOwnMarker: Bool { items.contains { $0[ownPasteboardType] != nil } }
    var onSnapshot: (() -> Void)?
    func snapshot(budget: LayoutReadBudget) -> [[String: Data]]? { onSnapshot?(); return budget.accepts(bytes: items.flatMap { $0.values }.reduce(0) { $0 + $1.count }) ? items : nil }
    @discardableResult func write(_ items: [[String: Data]]) -> Bool { self.items = items; count += 1; return true }
    func writeText(_ text: String) -> Bool {
        write([["public.utf8-plain-text": Data(text.utf8), "org.nspasteboard.TransientType": Data()]])
    }
}

private final class LayoutTestClock {
    var time = 0.0
    var jobs: [(Double, Int, () -> Void)] = []
    var sequence = 0
    func later(_ delay: Double, _ body: @escaping () -> Void) { sequence += 1; jobs.append((time + delay, sequence, body)) }
    func next() {
        jobs.sort { $0.0 == $1.0 ? $0.1 < $1.1 : $0.0 < $1.0 }
        guard !jobs.isEmpty else { return }
        let job = jobs.removeFirst(); time = job.0; job.2()
    }
    func drain() { for _ in 0..<100 { next() }; check(jobs.isEmpty) }
}

func layoutSelectionChecks() throws {
    let table = try LayoutTable()
    let secretMarkers = sensitivePasteboardTypes
    let scenarios = ["convert", "case", "no selection", "external", "invalid", "secure after copy", "secure", "no text", "snapshot invalid", "send failure", "paste failure", "transform invalid", "transform external", "line copy", "CRLF", "vscode empty", "vscode selection", "snapshot timeout", "snapshot oversize", "snapshot external", "copy timeout", "copy external", "late copy cancelled", "send failure after copy", "external before poll", "external before cancelled poll"] + secretMarkers
    for scenario in scenarios {
        let board = FakeLayoutPasteboard()
        if scenario == "snapshot oversize" { board.items = [["public.png": Data(count: 32 * 1024 * 1024 + 1)]] }
        let original = board.items
        let quiet = QuietPasteboard()
        let clock = LayoutTestClock()
        var readCount = 0
        var delayed: (() -> Void)?
        let transaction = LayoutSelection(board: board, quiet: quiet, later: clock.later, now: { clock.time }, read: { work, done in
            readCount += 1
            if scenario == "snapshot timeout" || (["copy timeout", "copy external"].contains(scenario) && readCount == 2) { delayed = { done(work()) }; return }
            done(work())
        })
        var sent: [UInt16] = []
        var completed = 0
        var valid = scenario != "secure"
        var pastedText: String?
        var markerSeen = false
        var previous = board.count
        if scenario == "snapshot invalid" { board.onSnapshot = { valid = false } }
        if scenario == "snapshot external" { board.onSnapshot = { board.write([["public.utf8-plain-text": Data("external".utf8)]]) } }
        transaction.run(valid: { valid }, send: { code in
            if scenario == "send failure" { return false }
            sent.append(code)
            if code == 8 {
                markerSeen = board.items == [["local.pult.own": Data()]]
                check(markerSeen, "clipboard cleared with own marker before copy: \(scenario)")
                if scenario != "no selection" {
                    var item = ["public.utf8-plain-text": Data("ghbdtn".utf8)]
                    if scenario == "no text" { item = ["public.png": Data([3])] }
                    if secretMarkers.contains(scenario) { item[scenario] = Data() }
                    if scenario == "line copy" { item["public.utf8-plain-text"] = Data("ghbdtn\n".utf8) }
                    if scenario == "CRLF" { item["public.utf8-plain-text"] = Data("ghbdtn\r\n".utf8) }
                    if scenario == "vscode empty" { item["vscode-editor-data"] = Data("{\"isFromEmptySelection\":true}".utf8) }
                    if scenario == "vscode selection" { item["vscode-editor-data"] = Data("{\"isFromEmptySelection\":false}".utf8) }
                    if scenario == "late copy cancelled" { clock.later(0.05) { board.write([item]) }; valid = false }
                    else { board.write([item]) }
                    check(!quiet.consumeChange(board.count, previous: &previous), "temporary copy never enters watcher")
                }
                if scenario == "invalid" || scenario == "secure after copy" { valid = false }
                if scenario == "send failure after copy" { return false }
            }
            if code == 9 {
                if scenario == "paste failure" { return false }
                pastedText = board.text
            }
            return true
        }, transform: {
            if scenario == "transform invalid" { valid = false }
            if scenario == "transform external" { board.write([["public.utf8-plain-text": Data("external".utf8)]]) }
            return scenario == "case" ? LayoutDecision.invertedCase($0) : table.convert($0, from: .english)
        }, pasted: {}, completion: { completed += 1 })
        if scenario == "external before poll" || scenario == "external before cancelled poll" {
            board.write([["public.utf8-plain-text": Data("external".utf8)]])
            if scenario == "external before cancelled poll" { valid = false }
            check(!quiet.consumeChange(board.count, previous: &previous))
        }
        clock.next()
        if scenario == "external" || scenario == "copy external" {
            board.write([["public.utf8-plain-text": Data("external".utf8)]])
            if scenario == "copy external" { check(!quiet.consumeChange(board.count, previous: &previous), "external copy deferred during snapshot") }
            else { check(!quiet.shouldSkip(board.count), "external copy after paste is immediately eligible") }
        }
        clock.drain()
        delayed?()
        clock.drain()
        layoutEqual(completed, 1, scenario)
        let external = ["external", "copy external", "transform external", "snapshot external", "external before poll", "external before cancelled poll", ownPasteboardType].contains(scenario)
        if external { layoutEqual(board.text, scenario == ownPasteboardType ? "ghbdtn" : "external", scenario); check(quiet.consumeChange(board.count, previous: &previous), "external copy recorded after quiet window") }
        else if ["convert", "case", "vscode selection"].contains(scenario) {
            layoutEqual(board.text, scenario == "case" ? "GHBDTN" : "привет", scenario)
            check(board.items.first?["org.nspasteboard.TransientType"] != nil)
            check(!quiet.consumeChange(board.count, previous: &previous), "transformed clipboard never enters history: \(scenario)")
        } else {
            layoutEqual(board.items, original, scenario)
            check(!quiet.consumeChange(board.count, previous: &previous), "restored clipboard never enters history: \(scenario)")
        }
        if ["convert", "case", "external", "vscode selection"].contains(scenario) {
            layoutEqual(sent, [8, 9], scenario)
            layoutEqual(pastedText, scenario == "case" ? "GHBDTN" : "привет", scenario)
        } else { check(pastedText == nil, "rejected copy never pasted: \(scenario)") }
        if ["snapshot timeout", "snapshot oversize", "snapshot external", "snapshot invalid", "secure"].contains(scenario) { check(sent.isEmpty, "failed snapshot never sends copy") }
        board.write([["public.utf8-plain-text": Data("next user copy".utf8)]])
        check(!quiet.shouldSkip(board.count), "next external copy is recorded")
    }
    let slowBoard = FakeLayoutPasteboard()
    let originalSlow = slowBoard.items
    let slowQuiet = QuietPasteboard()
    let entered = DispatchSemaphore(value: 0)
    let release = DispatchSemaphore(value: 0)
    let exited = DispatchSemaphore(value: 0)
    var readOffMain = false
    slowBoard.onSnapshot = {
        readOffMain = !Thread.isMainThread
        entered.signal()
        _ = release.wait(timeout: .now() + 2)
        exited.signal()
    }
    let slowSelection = LayoutSelection(board: slowBoard, quiet: slowQuiet)
    var slowCompleted = 0
    var slowSent: [UInt16] = []
    slowSelection.run(valid: { true }, send: { slowSent.append($0); return true }, transform: { $0 }, pasted: {}, completion: { slowCompleted += 1 })
    check(entered.wait(timeout: .now() + 1) == .success)
    check(readOffMain, "real snapshot scheduler reads off main thread")
    let deadline = Date().addingTimeInterval(1)
    while slowCompleted == 0 && Date() < deadline { _ = RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.01)) }
    layoutEqual(slowCompleted, 1, "main-thread watchdog finishes while snapshot reader is blocked")
    layoutEqual(slowBoard.items, originalSlow, "snapshot timeout never clears clipboard")
    check(!slowQuiet.shouldSkip(slowBoard.count), "snapshot timeout releases quiet window")
    let concurrentBoard = FakeLayoutPasteboard()
    var concurrentFinished = false
    LayoutSelection(board: concurrentBoard, quiet: slowQuiet).run(valid: { true }, send: { _ in check(false, "blocked reader must not queue another copy"); return true }, transform: { $0 }, pasted: {}, completion: { concurrentFinished = true })
    check(concurrentFinished, "timed-out reader cannot accumulate more snapshot jobs")
    release.signal()
    check(exited.wait(timeout: .now() + 1) == .success)
    _ = RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.03))
    layoutEqual(slowCompleted, 1, "late snapshot callback ignored")
    check(slowSent.isEmpty, "late snapshot never sends copy")
    var now = 0.0
    let budget = LayoutReadBudget(maxBytes: 8, seconds: 0.2, now: { now })
    check(budget.accepts(bytes: 8))
    check(!budget.accepts(bytes: 9), "snapshot size ceiling")
    now = 0.2
    check(!budget.accepts(bytes: 1), "snapshot time ceiling")
    let quiet = QuietPasteboard()
    var observed = 1
    check(quiet.begin())
    check(!quiet.begin(), "no overlapping transactions")
    quiet.record(2)
    check(!quiet.consumeChange(2, previous: &observed))
    layoutEqual(observed, 1, "watcher does not advance in quiet window")
    check(!quiet.consumeChange(3, previous: &observed))
    quiet.end()
    check(quiet.consumeChange(3, previous: &observed), "external change inside window is recorded afterwards")
    check(!quiet.consumeChange(3, previous: &observed), "record once")
    check(quiet.begin())
    quiet.record(4)
    check(!quiet.consumeChange(4, previous: &observed))
    quiet.end()
    check(!quiet.consumeChange(4, previous: &observed), "own restoration skipped afterwards")
}

func layoutQueueChecks() {
    let app = LayoutEventTarget(pid: 100, generation: 1)
    var active = app
    var queue = LayoutEventQueue<String>(limit: 3)
    let first = queue.begin(target: app, trigger: "space down")
    check(queue.append("space up"))
    check(queue.append("next down"))
    check(queue.append("next up"))
    check(!queue.append("overflow"))
    layoutEqual(queue.cancel(replay: true, current: active), ["space down", "space up", "next down", "next up"])
    check(queue.finish(operation: first, current: active) == nil, "late dictionary result cannot release cancelled trigger")
    for trigger in ["enter", "tab"] {
        for changed in [LayoutEventTarget(pid: 200, generation: 1), LayoutEventTarget(pid: 100, generation: 2)] {
            let op = queue.begin(target: app, trigger: trigger)
            check(queue.append("typed during wait"))
            active = changed
            check(queue.takeTrigger(operation: op, current: active) == nil, "held boundary discarded after target/generation change")
            check(queue.finish(operation: op, current: active) == nil)
            check(!queue.isPending)
            _ = queue.begin(target: app, trigger: trigger)
            check(queue.cancel(replay: true, current: active).isEmpty, "overflow/cancel cannot replay into different target")
        }
    }
    active = app
    let second = queue.begin(target: app, trigger: "tab down")
    check(queue.append("tab up"))
    check(queue.finish(operation: first, current: active) == nil)
    layoutEqual(queue.takeTrigger(operation: second, current: active), "tab down")
    layoutEqual(queue.finish(operation: second, current: active), ["tab up"])
    let secure = queue.begin(target: app, trigger: "held input")
    check(queue.cancel(replay: false, current: active).isEmpty)
    check(queue.finish(operation: secure, current: active) == nil)
    var sent: [String] = []
    var destinations: [Int32] = []
    check(!LayoutEventDelivery.deliver(["first", "enter", "tab"], target: app, current: { active }) { event, pid in
        sent.append(event); destinations.append(pid); active = LayoutEventTarget(pid: 200, generation: 1)
    })
    layoutEqual(sent, ["first"], "focus change during replay drops remaining events")
    layoutEqual(destinations, [100])
    for (down, drag, up) in [(CGEventType.leftMouseDown, CGEventType.leftMouseDragged, CGEventType.leftMouseUp), (.rightMouseDown, .rightMouseDragged, .rightMouseUp), (.otherMouseDown, .otherMouseDragged, .otherMouseUp)] {
        for start in [down, drag] {
            active = app
            let op = queue.begin(target: app, trigger: "space")
            check(queue.append("key up"))
            check(LayoutMouseGesture.types.contains(drag), "drag included in tap mask")
            check(LayoutMouseGesture.cancelsPending(start))
            let released = queue.cancel(replay: true, current: active) + ["gesture start", "drag", "up"]
            sent = []
            LayoutEventDelivery.deliver(released, target: app, current: { active }) { event, _ in sent.append(event) }
            layoutEqual(sent, ["space", "key up", "gesture start", "drag", "up"], "mouse gesture follows released queue")
            check(queue.finish(operation: op, current: active) == nil, "mouse cancels late replacement")
            check(LayoutMouseGesture.types.contains(up))
            for eventType in [down, drag, up] { layoutEqual(LayoutEventRoute.route(eventType, pid: 100), .session, "mouse uses normal hit testing, including click on another app") }
            layoutEqual(LayoutEventRoute.route(.keyDown, pid: 100), .application(100), "held keyboard remains addressed to original app")
        }
    }
    var permission = true
    var enabled = false
    var retired = false
    var port: Int? = 1
    check(!LayoutTapRecovery.recover(permitted: { permission }, enable: {}, enabled: { enabled }, retire: { retired = true; port = nil }))
    check(retired && port == nil, "failed re-enable retires tap for minute recreation")
    if port == nil { port = 2 }
    retired = false
    check(LayoutTapRecovery.recover(permitted: { permission }, enable: { enabled = true }, enabled: { enabled }, retire: { retired = true; port = nil }))
    layoutEqual(port, 2)
    check(!retired)
    check(!LayoutTapRecovery.recover(permitted: { permission }, enable: { permission = false }, enabled: { enabled }, retire: { retired = true; port = nil }))
    check(retired && port == nil, "permission rechecked after enabling")
    var enableCalled = false
    check(!LayoutTapRecovery.recover(permitted: { false }, enable: { enableCalled = true }, enabled: { true }, retire: {}))
    check(!enableCalled, "revoked permission never enables tap")
}
