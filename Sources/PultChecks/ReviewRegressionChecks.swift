import Foundation
import ClipboardModule
import LayoutModule
import ScreenshotModule
import PultCore

private final class ReviewClock {
    var time = 0.0
    private var sequence = 0
    private var jobs: [(Double, Int, () -> Void)] = []
    func later(_ delay: Double, _ body: @escaping () -> Void) {
        sequence += 1
        jobs.append((time + delay, sequence, body))
    }
    func advance(to end: Double) {
        for _ in 0..<1000 {
            jobs.sort { $0.0 == $1.0 ? $0.1 < $1.1 : $0.0 < $1.0 }
            guard let job = jobs.first, job.0 <= end else { time = end; return }
            jobs.removeFirst(); time = job.0; job.2()
        }
        check(false, "fake clock did not settle")
    }
}

private final class ReviewPasteboard: LayoutPasteboard, ClipboardWatchPasteboard {
    var count = 1
    var items: LayoutSelection.Snapshot = [["public.utf8-plain-text": Data("saved secret".utf8), "org.nspasteboard.ConcealedType": Data(), "public.rtf": Data([1, 2, 3])]]
    var failedWrites = Set<Int>()
    var writes = 0
    var reads = 0
    var onRead: (() -> Void)?
    private var provider: (() -> Void)?
    var hasOwnMarker: Bool { items.contains { $0[ownPasteboardType] != nil } }
    var text: String? { items.first?["public.utf8-plain-text"].flatMap { String(data: $0, encoding: .utf8) } }
    func requestText() -> String? {
        let callback = provider; provider = nil
        let result = text
        callback?()
        return result
    }
    func copy(_ text: String, marker: String? = nil) {
        var item = ["public.utf8-plain-text": Data(text.utf8)]
        if let marker { item[marker] = Data() }
        provider = nil; items = [item]; count += 1
    }
    func snapshot(budget: LayoutReadBudget) -> LayoutSelection.Snapshot? {
        budget.accepts(bytes: items.flatMap { $0.values }.reduce(0) { $0 + $1.count }) ? items : nil
    }
    func write(_ items: LayoutSelection.Snapshot) -> Bool {
        writes += 1; count += 1; provider = nil
        let success = !failedWrites.contains(writes)
        self.items = success ? items : []
        return success
    }
    func writeText(_ text: String, consumed: @escaping () -> Void) -> Bool {
        let success = write([["public.utf8-plain-text": Data(text.utf8), ownPasteboardType: Data()]])
        if success { provider = consumed }
        return success
    }
    func candidate() -> ClipboardReadCandidate {
        let captured = items
        return ClipboardReadCandidate(types: captured.map { Array($0.keys) }, boardTypes: Set(captured.flatMap { $0.keys })) { [self] index, type in
            reads += 1; onRead?()
            return captured[index][type]
        }
    }
}

func reviewSelectionRegressions() {
    for delay in [0.0, 0.6, 1.99, 2.1] {
        let board = ReviewPasteboard()
        let saved = board.items
        let clock = ReviewClock()
        let quiet = QuietPasteboard()
        let transaction = LayoutSelection(board: board, quiet: quiet, later: clock.later, now: { clock.time }, read: { work, done in done(work()) })
        var completed = 0
        var received: String?
        transaction.run(valid: { true }, send: { code in
            if code == 8 { board.copy("selected") }
            if code == 9 { clock.later(delay) { received = board.requestText() } }
            return true
        }, transform: { $0.uppercased() }, pasted: {}, completion: { completed += 1 })
        clock.advance(to: 0.35)
        if delay > 0.35 { check(board.text == "SELECTED", "old secret cannot replace unread selection") }
        clock.advance(to: 2.5)
        check(received == "SELECTED", "recipient always reads converted selection")
        check(completed == 1, "receipt and timeout complete once")
        if delay < 2 { check(board.items == saved, "all old representations restored after receipt") }
        else { check(board.text == "SELECTED", "unconfirmed/late receipt never restores old secret") }
        check(quiet.shouldSkip(board.count), "temporary text/restoration excluded from history")
        board.copy("external")
        check(!quiet.shouldSkip(board.count), "next user copy remains eligible")
    }
    do {
        let board = ReviewPasteboard()
        let clock = ReviewClock()
        let quiet = QuietPasteboard()
        var completed = 0
        LayoutSelection(board: board, quiet: quiet, later: clock.later, now: { clock.time }, read: { work, done in done(work()) }).run(valid: { true }, send: { code in
            if code == 8 { board.copy("selected") }
            return true
        }, transform: { $0.uppercased() }, pasted: {}, completion: { completed += 1 })
        clock.advance(to: 3)
        check(completed == 1 && board.text == "SELECTED", "client that never requests provider keeps transformed clipboard")
        check(quiet.shouldSkip(board.count), "unread transformed clipboard never enters history")
        check(board.requestText() == "SELECTED")
        clock.advance(to: 4)
        check(board.text == "SELECTED", "provider called after deadline cannot restore secret")
    }
    for failed in [Set([1]), Set([2]), Set([3]), Set([3, 4])] {
        let board = ReviewPasteboard()
        let saved = board.items
        board.failedWrites = failed
        let clock = ReviewClock()
        let quiet = QuietPasteboard()
        let transaction = LayoutSelection(board: board, quiet: quiet, later: clock.later, now: { clock.time }, read: { work, done in done(work()) })
        var sent: [UInt16] = []
        var completed = 0
        var retained: LayoutSelection.Snapshot?
        transaction.onRestorationChange = { retained = $0 }
        transaction.run(valid: { true }, send: { code in
            sent.append(code)
            if code == 8 { board.copy("selected") }
            if code == 9 { check(board.requestText() == "SELECTED") }
            return true
        }, transform: { $0.uppercased() }, pasted: {}, completion: { completed += 1 })
        clock.advance(to: 3)
        check(completed == 1)
        if failed.contains(1) { check(sent.isEmpty, "failed marker never sends copy") }
        if failed.contains(2) { check(sent == [8], "failed converted write never sends paste") }
        if failed.count == 2 {
            check(board.writes == 4, "restoration retried exactly once")
            check(transaction.pendingRestoration == saved && retained == saved, "failed restoration retains every saved representation for menu status")
        } else {
            check(board.items == saved, "failed write recovers original clipboard")
            check(transaction.pendingRestoration == nil && retained == nil)
        }
        check(quiet.shouldSkip(board.count))
    }
    for cancelled in [false, true] {
        for delay in [0.25, 0.7, 1.65] {
            let board = ReviewPasteboard()
            let saved = board.items
            let clock = ReviewClock()
            let quiet = QuietPasteboard()
            var valid = true
            var sent: [UInt16] = []
            var completed = 0
            let transaction = LayoutSelection(board: board, quiet: quiet, later: clock.later, now: { clock.time }, read: { work, done in done(work()) })
            transaction.run(valid: { valid }, send: { code in
                sent.append(code)
                if code == 8 {
                    clock.later(delay) { board.copy("late private selection") }
                    if cancelled { valid = false }
                }
                return true
            }, transform: { $0.uppercased() }, pasted: {}, completion: { completed += 1 })
            clock.advance(to: 0.22)
            check(quiet.shouldSkip(board.count) && completed == 0, "copy timeout keeps quarantine even after cancellation")
            clock.advance(to: delay + 0.01)
            check(quiet.shouldSkip(board.count), "late private copy excluded throughout quarantine")
            clock.advance(to: 2)
            check(board.items == saved && completed == 1, "late copy restores old clipboard without paste")
            check(sent == [8])
            check(quiet.shouldSkip(board.count))
        }
    }
    for marker in sensitivePasteboardTypes {
        let board = ReviewPasteboard()
        let saved = board.items
        let clock = ReviewClock()
        var sent: [UInt16] = []
        LayoutSelection(board: board, quiet: QuietPasteboard(), later: clock.later, now: { clock.time }, read: { work, done in done(work()) }).run(valid: { true }, send: { code in
            sent.append(code); if code == 8 { board.copy("private", marker: marker) }; return true
        }, transform: { _ in check(false, "protected selection must not be transformed"); return "" }, pasted: {}, completion: {})
        clock.advance(to: 3)
        check(sent == [8] && board.items == saved, "every history protection marker also blocks layout paste")
    }
    for externalAt in [0.03, 0.08] {
        let board = ReviewPasteboard()
        let clock = ReviewClock()
        let quiet = QuietPasteboard()
        board.failedWrites = [3]
        let transaction = LayoutSelection(board: board, quiet: quiet, later: clock.later, now: { clock.time }, read: { work, done in done(work()) })
        transaction.run(valid: { true }, send: { code in
            if code == 8 { board.copy("selected") }
            if code == 9 { _ = board.requestText() }
            return true
        }, transform: { $0.uppercased() }, pasted: {}, completion: {})
        clock.later(externalAt) { board.copy("external") }
        clock.advance(to: 3)
        check(board.text == "external", "external clipboard preserved before restore or retry")
        check(!quiet.shouldSkip(board.count), "external copy is not marked as layout output")
    }
}

@MainActor func reviewWatcherRegressions() throws {
    let suite = "PultChecks.watcher.\(UUID().uuidString)"
    let defaults = try require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let settings = PultSettings(defaults: defaults)
    for phase in ["poll", "queued", "reading"] {
        let board = ReviewPasteboard()
        let quiet = QuietPasteboard()
        let clock = ReviewClock()
        let store = try makeStore()
        let model = HistoryModel(store: store)
        var jobs: [() -> Void] = []
        let watcher = ClipboardWatcher(settings: settings, model: model, board: board, quiet: quiet, now: { clock.time }, source: { "test.app" }, enqueue: { jobs.append($0) }, deliver: { $0() })
        board.copy("user copy \(phase)")
        if phase == "poll" { check(quiet.begin()) }
        if phase == "reading" { board.onRead = { board.onRead = nil; check(quiet.begin()) } }
        watcher.poll()
        if phase == "queued" { check(quiet.begin()) }
        while !jobs.isEmpty { jobs.removeFirst()() }
        check(try store.list().isEmpty, "quiet window defers user copy during \(phase)")
        quiet.end()
        watcher.poll()
        while !jobs.isEmpty { jobs.removeFirst()() }
        check(try store.list().map(\.text) == ["user copy \(phase)"], "same changeCount is retried after quiet during \(phase)")
        let reads = board.reads
        watcher.poll()
        check(jobs.isEmpty && board.reads == reads, "processed count is not reread")
        check(quiet.begin())
        board.copy("temporary")
        quiet.record(board.count)
        quiet.end()
        clock.advance(to: 2)
        watcher.poll()
        while !jobs.isEmpty { jobs.removeFirst()() }
        check(try store.list().count == 1, "layout output never enters history")
    }
}

@MainActor func reviewHotkeyRegressions() throws {
    var registrations = 0
    var removals = 0
    let center = HotkeyCenter(register: { _ in registrations += 1; return true }, unregister: { _ in removals += 1 })
    let combo = KeyCombo(keyCode: 6, carbonModifiers: 256)
    check(center.register(id: "first", combo: combo, handler: {}))
    check(!center.register(id: "second", combo: combo, handler: {}), "first owner wins even if OS accepts duplicate registrations")
    check(registrations == 1)
    check(center.register(id: "first", combo: combo, handler: {}), "same owner can refresh registration")
    check(registrations == 2 && removals == 1)
    center.unregister(id: "first")
    check(center.register(id: "second", combo: combo, handler: {}))
    for key in ["screenshotHotkey", "layoutCaseHotkey"] {
        let suite = "PultChecks.hotkeys.\(UUID().uuidString)"
        let defaults = try require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = PultSettings(defaults: defaults)
        let hotkeys = HotkeyCenter(register: { _ in true }, unregister: { _ in })
        let store = try makeStore()
        let moduleCombo = key == "screenshotHotkey" ? settings.screenshotHotkey : settings.layoutCaseHotkey
        let id = try store.saveSnippet(id: nil, title: "Existing", text: "text", hotkey: moduleCombo)
        let clock = ReviewClock()
        let clipboard = ClipboardModule(settings: settings, store: store, observesPasteboard: false, hotkeys: hotkeys, deferHotkeys: { clock.later(0, $0) })
        let shots = ScreenshotModule(settings: settings, hotkeys: hotkeys)
        let layout = LayoutModule(settings: settings, hotkeys: hotkeys)
        clipboard.onSnippetHotkeysChange = { shots.retryHotkey(); layout.retryHotkey() }
        check(hotkeys.register(id: "clipboard.history", combo: settings.clipboardHotkey, handler: {}))
        clipboard.model.snippets = try store.snippets()
        check(clipboard.snippetHotkeyErrors.isEmpty, "existing snippet registers before new modules")
        check(!hotkeys.register(id: "probe", combo: moduleCombo, handler: {}), "existing snippet keeps module combination")
        if key == "screenshotHotkey" { check(shots.status?.contains("занят") == true) }
        else { check(layout.status?.contains("занято") == true) }
        clipboard.model.snippets = []
        check(!hotkeys.register(id: "probe", combo: moduleCombo, handler: {}), "previously blocked module retries when snippet releases combination")
        clipboard.model.snippets = try store.snippets()
        check(clipboard.snippetHotkeyErrors[id] != nil, "newer snippet loses to an already registered module")
        clipboard.start()
        let free = KeyCombo(keyCode: 29, carbonModifiers: 512)
        if key == "screenshotHotkey" {
            settings.screenshotHotkey = free
            shots.refreshHotkey()
        } else {
            settings.layoutCaseHotkey = free
            layout.refreshHotkey()
        }
        clock.advance(to: 0)
        check(clipboard.snippetHotkeyErrors[id] == nil, "module setting change re-registers earlier losing snippet")
        check(!hotkeys.register(id: "new module probe", combo: free, handler: {}), "module claims its new combination")
        check(!hotkeys.register(id: "probe", combo: moduleCombo, handler: {}), "freed module combination now belongs to snippet")
        let other = KeyCombo(keyCode: 28, carbonModifiers: 512)
        _ = try store.saveSnippet(id: id, title: "Moved", text: "text", hotkey: other)
        clipboard.model.snippets = try store.snippets()
        check(hotkeys.register(id: "probe", combo: moduleCombo, handler: {}), "changing snippet combination releases old ownership")
    }
}
