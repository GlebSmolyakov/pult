import AppKit

public struct LayoutTypingState {
    public private(set) var word = LayoutWordState()
    public private(set) var strokes: [LayoutStroke] = []
    public private(set) var overflowed = false
    private var literals: [String?] = []
    public init() {}
    public mutating func modifiersChanged(_ flags: CGEventFlags) {
        if !flags.intersection([.maskCommand, .maskControl, .maskSecondaryFn]).isEmpty { reset() }
    }
    @discardableResult public mutating func keyDown(_ code: UInt16, flags: CGEventFlags, table: LayoutTable, language: LayoutLanguage, literal: String? = nil) -> [LayoutStroke]? {
        guard flags.intersection([.maskCommand, .maskControl, .maskAlternate, .maskSecondaryFn]).isEmpty else { reset(); return nil }
        let stroke = LayoutStroke(code, flags: flags)
        let letter = table.isLetter(stroke)
        return keyDown(stroke, letter: letter, text: table.isText(stroke), boundary: table.isBoundary(stroke), literal: letter ? nil : (literal ?? table.string([stroke], in: language)))
    }
    public static func maySubstitute(_ previous: LayoutStroke?, _ next: LayoutStroke) -> Bool {
        guard let previous else { return false }
        return previous.code == 49 && next.code == 49 || previous.code == 27 && next.code == 27 && !previous.shift && !next.shift
    }
    public func maySubstitute(_ next: LayoutStroke) -> Bool { Self.maySubstitute(strokes.last, next) }
    @discardableResult public mutating func keyDown(_ stroke: LayoutStroke, letter: Bool, text: Bool = true, boundary: Bool = false, literal: String? = nil) -> [LayoutStroke]? {
        if maySubstitute(stroke) { reset(); return nil }
        if stroke.code == 51 {
            word.backspace()
            if !strokes.isEmpty { strokes.removeLast(); literals.removeLast() }
            return nil
        }
        if [49, 36, 48].contains(stroke.code) || boundary {
            let candidate = word.blocked ? [] : word.strokes
            if ![36, 48].contains(stroke.code) {
                append(stroke, literal: literal)
                word.reset()
            } else { reset() }
            return candidate
        }
        if [53, 123, 124, 125, 126, 115, 119, 116, 121, 117].contains(stroke.code) || !text {
            reset()
            return nil
        }
        append(stroke, literal: literal)
        word.append(stroke, letter: letter)
        return nil
    }
    private mutating func append(_ stroke: LayoutStroke, literal: String?) {
        guard !overflowed else { return }
        guard strokes.count < 512 else {
            strokes.removeAll()
            literals.removeAll()
            overflowed = true
            return
        }
        strokes.append(stroke)
        literals.append(literal)
    }
    public mutating func reset() {
        word.reset()
        strokes.removeAll()
        literals.removeAll()
        overflowed = false
    }
    public mutating func corrected(_ strokes: [LayoutStroke], from language: LayoutLanguage, space: Bool) {
        word.corrected(strokes, from: language, space: space)
    }
    public func manualReplacement(current: LayoutLanguage, table: LayoutTable) -> LayoutReplacement? {
        if let undo = word.undo {
            return LayoutReplacement(word: undo.strokes, target: undo.language, trailingSpace: true)
        }
        guard let last = strokes.lastIndex(where: { table.isLetter($0) }) else { return nil }
        var first = last
        while first > 0 && table.isLetter(strokes[first - 1]) { first -= 1 }
        let tail = ((last + 1)..<strokes.count).map { LayoutReplayStroke(strokes[$0], text: literals[$0] ?? table.string([strokes[$0]], in: current)) }
        return LayoutReplacement(word: Array(strokes[first...last]), target: current.other, trailingSpace: false, tail: tail)
    }
    public mutating func manualCompleted() {
        word.reset()
    }
}
