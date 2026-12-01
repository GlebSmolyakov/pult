import AppKit
import LayoutModule

private final class LayoutRunFixture {
    let table: LayoutTable
    var state = LayoutTypingState()
    var language = LayoutLanguage.english
    var text = "existing: "
    var sent: [LayoutStroke] = []
    var jobs: [() -> Void] = []
    var generation = 0
    var selections = 0
    var onSend: (() -> Void)?
    init(table: LayoutTable) { self.table = table }
    func send(_ stroke: LayoutStroke) -> Bool {
        sent.append(stroke)
        if stroke.code == 51 { if !text.isEmpty { text.removeLast() } }
        else { text += table.string([stroke], in: language) }
        onSend?()
        return true
    }
    @discardableResult func type(_ text: String, flags: CGEventFlags? = nil) throws -> [LayoutStroke]? {
        var candidate: [LayoutStroke]?
        for key in try require(table.strokes(for: text, in: language)) {
            let stroke = LayoutStroke(key.code, flags: flags ?? key.flags)
            candidate = state.keyDown(stroke.code, flags: stroke.flags, table: table)
            _ = send(stroke)
        }
        return candidate
    }
    func option() {
        guard let replacement = state.manualReplacement(current: language) else { selections += 1; return }
        let token = generation
        jobs.append { [self] in
            guard token == generation else { return }
            let replaced = replacement.perform(select: { self.language = $0; return true }, send: {
                guard token == self.generation else { return false }
                return self.send($0)
            })
            guard token == generation else { return }
            if replaced {
                state.manualCompleted()
            } else { state.reset() }
        }
    }
    func advance() {
        let pending = jobs
        jobs.removeAll()
        for job in pending { job() }
    }
    func reset() { generation += 1; state.reset() }
}

func layoutRunChecks(table: LayoutTable) throws {
    for (typed, visible, expected): (String, String, String) in [
        ("a--", "a—", "a—"), ("a-- ", "a— ", "a— "),
        ("a--b", "a—b", "a—и"), ("--", "—", "—"),
        ("a  ", "a. ", "a. "), ("a  b", "a. b", "a. и")
    ] {
        let fixture = LayoutRunFixture(table: table)
        try fixture.type(typed)
        fixture.text = "existing: " + visible
        fixture.sent.removeAll()
        fixture.option()
        fixture.advance()
        expectEqual(fixture.text, "existing: " + expected)
        check(fixture.sent.filter { $0.code == 51 }.count <= 1)
    }
    for release in [true, false] {
        let fixture = LayoutRunFixture(table: table)
        try fixture.type("ghbdtn")
        fixture.option()
        let action = LayoutInputAdmission.action(type: .flagsChanged, code: 58, flags: release ? [] : .maskAlternate, busy: true, selection: false)
        if action == .cancelOperation { fixture.reset() }
        fixture.advance()
        expectEqual(fixture.text, release ? "existing: привет" : "existing: ghbdtn")
    }
    for trailingSpace in [false, true] {
        let fixture = LayoutRunFixture(table: table)
        fixture.language = .russian
        try fixture.type("ся. ")
        fixture.reset()
        fixture.language = .english
        let keys: [UInt16] = [35, 3, 43, 40, 47, 4, 17, 16, 38]
        for code in keys {
            fixture.state.keyDown(code, flags: [], table: table)
            _ = fixture.send(LayoutStroke(code))
        }
        expectEqual(fixture.text, "existing: ся. pf,k.htyj")
        expectEqual(fixture.state.word.strokes.map(\.code), keys)
        if trailingSpace {
            let word = try require(fixture.type(" "))
            check(!LayoutDecision.shouldConvert(word, current: .english, table: table) { _, _ in false })
        }
        var gesture = OptionGesture()
        check(!gesture.flags(.maskAlternate, keyCode: 58))
        check(gesture.flags([], keyCode: 58))
        fixture.sent.removeAll()
        fixture.option()
        fixture.advance()
        expectEqual(fixture.text, "existing: ся. заблюрено" + (trailingSpace ? " " : ""))
        expectEqual(fixture.language, .russian)
        expectEqual(fixture.sent.filter { $0.code == 51 }.count, keys.count + (trailingSpace ? 1 : 0))
        expectEqual(fixture.selections, 0)
        fixture.option()
        fixture.advance()
        expectEqual(fixture.text, "existing: ся. pf,k.htyj" + (trailingSpace ? " " : ""))
    }
    for flags: CGEventFlags in [.maskAlphaShift, .maskShift] {
        let caps = LayoutRunFixture(table: table)
        try caps.type("ghbdtn vbh", flags: flags)
        let strokes = caps.state.strokes
        expectEqual(caps.text, "existing: GHBDTN VBH")
        for expected in ["ПРИВЕТ МИР", "GHBDTN VBH", "ПРИВЕТ МИР"] {
            caps.sent.removeAll()
            caps.option()
            caps.advance()
            expectEqual(caps.text, "existing: " + expected)
            expectEqual(caps.sent, Array(repeating: LayoutStroke(51), count: strokes.count) + strokes)
            expectEqual(caps.state.strokes, strokes)
        }
    }
    let toggledCaps = LayoutRunFixture(table: table)
    try toggledCaps.type("ghbdtn", flags: .maskAlphaShift)
    toggledCaps.state.modifiersChanged([])
    try toggledCaps.type(" vbh")
    toggledCaps.option()
    toggledCaps.advance()
    expectEqual(toggledCaps.text, "existing: ПРИВЕТ мир")

    let capsUndo = LayoutRunFixture(table: table)
    let capsWord = try require(capsUndo.type("ghbdtn ", flags: .maskAlphaShift))
    check(LayoutReplacement(word: capsWord, target: .russian, trailingSpace: true).perform(select: { capsUndo.language = $0; return true }, send: capsUndo.send))
    capsUndo.state.corrected(capsWord, from: .english, space: true)
    expectEqual(capsUndo.text, "existing: ПРИВЕТ ")
    capsUndo.option()
    capsUndo.advance()
    expectEqual(capsUndo.text, "existing: GHBDTN ")
    expectEqual(capsUndo.state.strokes.count, 7)

    let fixture = LayoutRunFixture(table: table)
    try fixture.type("ghbdtn vbh")
    let strokes = fixture.state.strokes
    for expected in ["привет мир", "ghbdtn vbh", "привет мир"] {
        fixture.sent.removeAll()
        fixture.option()
        check(fixture.sent.isEmpty, "replacement waits for injected clock")
        fixture.advance()
        expectEqual(fixture.text, "existing: " + expected)
        expectEqual(fixture.sent, Array(repeating: LayoutStroke(51), count: strokes.count) + strokes)
        expectEqual(fixture.state.strokes, strokes)
    }
    expectEqual(fixture.language, .russian)
    expectEqual(fixture.selections, 0)

    let manualChoice = LayoutRunFixture(table: table)
    try manualChoice.type("hello")
    manualChoice.option()
    manualChoice.advance()
    let manualBoundary = try require(manualChoice.type(" "))
    check(manualBoundary.isEmpty, "space must not autocorrect an explicit manual choice back")
    expectEqual(manualChoice.state.strokes.count, 6)
    expectEqual(manualChoice.text, "existing: руддщ ")

    let corrected = LayoutRunFixture(table: table)
    try corrected.type("hello ")
    let word = try require(corrected.type("ghbdtn "))
    check(LayoutReplacement(word: word, target: .russian, trailingSpace: true).perform(select: { corrected.language = $0; return true }, send: corrected.send))
    corrected.state.corrected(word, from: .english, space: true)
    let entire = corrected.state.strokes
    expectEqual(corrected.text, "existing: hello привет ")
    corrected.sent.removeAll()
    corrected.option()
    corrected.advance()
    expectEqual(corrected.text, "existing: hello ghbdtn ")
    expectEqual(corrected.language, .english)
    expectEqual(corrected.sent.filter { $0.code == 51 }.count, 7)
    expectEqual(corrected.state.strokes, entire)
    corrected.option()
    corrected.advance()
    expectEqual(corrected.text, "existing: " + table.string(entire, in: .russian))
    expectEqual(corrected.language, .russian)

    for next in [" ", "мир"] {
        let mixed = LayoutRunFixture(table: table)
        try mixed.type("hello ")
        let candidate = try require(mixed.type("ghbdtn "))
        check(LayoutReplacement(word: candidate, target: .russian, trailingSpace: true).perform(select: { mixed.language = $0; return true }, send: mixed.send))
        mixed.state.corrected(candidate, from: .english, space: true)
        try mixed.type(next)
        let all = mixed.state.strokes
        mixed.sent.removeAll()
        mixed.option()
        mixed.advance()
        if next == " " {
            expectEqual(mixed.text, "existing: hello привет  ")
            expectEqual(mixed.selections, 1)
            check(all.isEmpty)
        } else {
            expectEqual(mixed.text, "existing: " + table.string(all, in: .english))
        }
        expectEqual(mixed.sent.filter { $0.code == 51 }.count, all.count)
    }

    let edited = LayoutRunFixture(table: table)
    try edited.type("Ghbdtn, vbhs")
    edited.state.keyDown(LayoutStroke(51), letter: false)
    _ = edited.send(LayoutStroke(51))
    let editedStrokes = edited.state.strokes
    edited.sent.removeAll()
    edited.option()
    edited.advance()
    expectEqual(edited.text, "existing: " + table.string(editedStrokes, in: .russian))
    expectEqual(edited.sent.filter { $0.code == 51 }.count, editedStrokes.count)
    check(editedStrokes.contains { $0.shift }, "Shift retained in run")
    check(editedStrokes.contains { $0.code == 49 }, "space retained in run")
    check(editedStrokes.contains { $0.code == 43 }, "punctuation retained in run")

    for code: UInt16 in [36, 48, 53, 123, 124, 125, 126, 115, 119, 116, 121, 117] {
        let boundary = LayoutRunFixture(table: table)
        try boundary.type("abc def")
        boundary.state.keyDown(LayoutStroke(code), letter: false)
        boundary.option()
        expectEqual(boundary.selections, 1)
        check(boundary.jobs.isEmpty, "boundary never replaces preceding run")
    }
    let cancelled = LayoutRunFixture(table: table)
    try cancelled.type("ghbdtn vbh")
    cancelled.sent.removeAll()
    cancelled.option()
    cancelled.reset()
    cancelled.advance()
    check(cancelled.sent.isEmpty, "invalidated target never receives delayed replacement")
    cancelled.option()
    expectEqual(cancelled.selections, 1)

    let interrupted = LayoutRunFixture(table: table)
    try interrupted.type("ghbdtn vbh")
    interrupted.sent.removeAll()
    interrupted.onSend = {
        interrupted.onSend = nil
        interrupted.reset()
        interrupted.state.keyDown(LayoutStroke(0), letter: true)
    }
    interrupted.option()
    interrupted.advance()
    expectEqual(interrupted.sent, [LayoutStroke(51)])
    expectEqual(interrupted.state.strokes, [LayoutStroke(0)])
    check(interrupted.state.manualReplacement(current: interrupted.language) != nil, "cancelled completion preserves newly started run")

    let capped = LayoutRunFixture(table: table)
    try capped.type(String(repeating: "a", count: 512))
    expectEqual(capped.state.strokes.count, 512)
    capped.sent.removeAll()
    capped.option()
    capped.advance()
    expectEqual(capped.sent.filter { $0.code == 51 }.count, 512)
    expectEqual(capped.text, "existing: " + String(repeating: "ф", count: 512))
    try capped.type("ф")
    check(capped.state.overflowed && capped.state.strokes.isEmpty, "overflow cannot convert a partial run")
    capped.state.keyDown(LayoutStroke(51), letter: false)
    try capped.type("ф")
    check(capped.state.strokes.isEmpty, "overflow stays blocked until run ends")
    capped.reset()
    try capped.type("ф")
    expectEqual(capped.state.strokes.count, 1)
    capped.state.keyDown(LayoutStroke(51), letter: false)
    capped.option()
    expectEqual(capped.selections, 1)
    check(!LayoutReplacement(word: Array(repeating: LayoutStroke(0), count: 513), target: .english, trailingSpace: false).perform(select: { _ in check(false); return true }, send: { _ in check(false); return true }))
    check(!table.isText(LayoutStroke(122)), "function key cannot inflate deletion count")
}
