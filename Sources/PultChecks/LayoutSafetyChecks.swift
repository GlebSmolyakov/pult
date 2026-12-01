import AppKit
import IOKit.hidsystem
import LayoutModule

func layoutSafetyChecks(table: LayoutTable) throws {
    let modifiers: [(UInt16, CGEventFlags)] = [(54, .maskCommand), (55, .maskCommand), (56, .maskShift), (60, .maskShift), (58, .maskAlternate), (61, .maskAlternate), (59, .maskControl), (62, .maskControl), (63, .maskSecondaryFn)]
    for selection in [false, true] {
        for (code, mask) in modifiers {
            let remaining = CGEventFlags([.maskCommand, .maskControl, .maskShift, .maskAlternate, .maskSecondaryFn]).subtracting(mask)
            expectEqual(LayoutInputAdmission.action(type: .flagsChanged, code: code, flags: remaining, busy: true, selection: selection), .passRelease)
            expectEqual(LayoutInputAdmission.action(type: .flagsChanged, code: code, flags: mask, busy: true, selection: selection), .cancelOperation)
        }
        for flags: CGEventFlags in [[], .maskAlphaShift] {
            expectEqual(LayoutInputAdmission.action(type: .flagsChanged, code: 57, flags: flags, busy: true, selection: selection), .cancelOperation)
        }
        expectEqual(LayoutInputAdmission.action(type: .keyUp, code: 6, busy: true, selection: selection), .passRelease)
        expectEqual(LayoutInputAdmission.action(type: .keyDown, code: 6, busy: true, selection: selection), selection ? .cancelSelection : .cancelOperation)
    }
    expectEqual(LayoutInputAdmission.action(type: .keyDown, code: 6, busy: true, selection: false, correction: true), .normal)
    let pairs: [(UInt16, UInt16, CGEventFlags, UInt64, UInt64)] = [
        (55, 54, .maskCommand, UInt64(NX_DEVICELCMDKEYMASK), UInt64(NX_DEVICERCMDKEYMASK)),
        (56, 60, .maskShift, UInt64(NX_DEVICELSHIFTKEYMASK), UInt64(NX_DEVICERSHIFTKEYMASK)),
        (58, 61, .maskAlternate, UInt64(NX_DEVICELALTKEYMASK), UInt64(NX_DEVICERALTKEYMASK)),
        (59, 62, .maskControl, UInt64(NX_DEVICELCTLKEYMASK), UInt64(NX_DEVICERCTLKEYMASK))
    ]
    for (left, right, mask, leftBit, rightBit) in pairs {
        for selection in [false, true] {
            for (code, own, other) in [(left, leftBit, rightBit), (right, rightBit, leftBit)] {
                expectEqual(LayoutInputAdmission.action(type: .flagsChanged, code: code, flags: CGEventFlags(rawValue: mask.rawValue | other), busy: true, selection: selection), .passRelease)
                for bits in [own, own | other] {
                    expectEqual(LayoutInputAdmission.action(type: .flagsChanged, code: code, flags: CGEventFlags(rawValue: mask.rawValue | bits), busy: true, selection: selection), .cancelOperation)
                }
            }
        }
    }
    let word = try require(table.strokes(for: "ghbdtn", in: .english))
    for code: UInt16 in [27, 49] {
        var plan = LayoutCorrection(word: word, boundary: LayoutReplayStroke(LayoutStroke(code)), now: 0)
        check(plan.release(now: 0.04))
        plan.append(LayoutReplayStroke(LayoutStroke(code)))
        check(plan.cancelled)
        var sends = 0
        check(!plan.perform(table: table, target: .russian, select: { true }, send: { _ in sends += 1; return true }))
        expectEqual(sends, 0)
    }
    var inside = LayoutCorrection(word: word, boundary: LayoutReplayStroke(LayoutStroke(49)), now: 0)
    check(inside.release(now: 0.04))
    for key in try require(table.strokes(for: "a--b", in: .english)) { inside.append(LayoutReplayStroke(key)) }
    check(inside.cancelled)
    var state = LayoutTypingState()
    for key in word { state.keyDown(key.code, flags: key.flags, table: table, language: .english) }
    state.keyDown(49, flags: [], table: table, language: .english)
    state.corrected(word, from: .english, space: true)
    state.keyDown(49, flags: [], table: table, language: .english)
    check(state.manualReplacement(current: .russian, table: table) == nil)
    check(!LayoutTypingState.maySubstitute(LayoutStroke(27, shift: true), LayoutStroke(27)))
    check(!LayoutTypingState.maySubstitute(LayoutStroke(27), LayoutStroke(27, shift: true)))
    var logged: [LayoutLogEvent] = []
    var actual: Int32? = 200
    let allowed = { LayoutFrontmost.authorize(100, actual: { actual }, report: { logged.append($0) }) }
    let replacement = LayoutReplacement(word: word, target: .russian, trailingSpace: false)
    var sends = 0
    check(!replacement.perform(table: table, select: { _ in allowed() }, send: { _ in sends += 1; return true }))
    var late = LayoutCorrection(word: word, boundary: LayoutReplayStroke(LayoutStroke(49)), now: 0)
    check(late.release(now: 0.04))
    check(!late.perform(table: table, target: .russian, select: allowed, send: { _ in sends += 1; return true }))
    expectEqual(sends, 0)
    expectEqual(logged, [.appChanged, .appChanged])
    actual = 100
    check(allowed())
    check(replacement.perform(table: table, select: { _ in allowed() }, send: { _ in guard allowed() else { return false }; sends += 1; return true }, sendText: { _, _ in guard allowed() else { return false }; sends += 1; return true }))
    expectEqual(sends, word.count * 2)
    for lateCorrection in [false, true] {
        actual = 100
        sends = 0
        logged.removeAll()
        check(allowed())
        let select = { () -> Bool in
            guard allowed() else { return false }
            actual = 200
            return true
        }
        let send = { () -> Bool in
            guard allowed() else { return false }
            sends += 1
            return true
        }
        if lateCorrection {
            check(!late.perform(table: table, target: .russian, select: select, send: { _ in send() }))
        } else {
            check(!replacement.perform(table: table, select: { _ in select() }, send: { _ in send() }))
        }
        expectEqual(sends, 0)
        expectEqual(logged, [.appChanged])
    }
    actual = nil
    check(!allowed())
    let finished = DispatchSemaphore(value: 0)
    var backgroundAllowed = true
    var queriedWorkspace = false
    DispatchQueue.global().async {
        backgroundAllowed = LayoutFrontmost.authorize(100, actual: { queriedWorkspace = true; return 100 }, report: { _ in })
        finished.signal()
    }
    check(finished.wait(timeout: .now() + 1) == .success)
    check(!backgroundAllowed && !queriedWorkspace)
}
