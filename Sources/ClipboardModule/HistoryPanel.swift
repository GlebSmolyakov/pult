import AppKit
import Carbon.HIToolbox
import ImageIO
import UniformTypeIdentifiers

private final class PreviewRequests: @unchecked Sendable {
    private let lock = NSLock()
    private var generation = 0
    func next() -> Int {
        lock.lock()
        defer { lock.unlock() }
        generation += 1
        return generation
    }
    func isCurrent(_ value: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return value == generation
    }
}

@MainActor private final class SourceApplications {
    struct Application { let name: String; let icon: NSImage }
    private var cache: [String: Application] = [:]
    private let genericIcon = NSImage(contentsOfFile: "/System/Library/CoreServices/CoreTypes.bundle/Contents/Resources/GenericApplicationIcon.icns") ?? NSWorkspace.shared.icon(for: .applicationBundle)
    func application(_ bundle: String?) -> Application? {
        guard let bundle = bundle?.trimmingCharacters(in: .whitespacesAndNewlines), !bundle.isEmpty else { return nil }
        if let cached = cache[bundle] { return cached }
        guard let url = historyApplicationURL(bundleID: bundle) else {
            let app = Application(name: historyApplicationName(bundleID: bundle), icon: genericIcon)
            if cache.count >= 128 { cache.removeAll() }
            cache[bundle] = app
            return app
        }
        let appBundle = Bundle(url: url)
        let iconName = appBundle?.object(forInfoDictionaryKey: "CFBundleIconFile") as? String
        let iconURL = iconName.flatMap { appBundle?.url(forResource: ($0 as NSString).deletingPathExtension, withExtension: ($0 as NSString).pathExtension.isEmpty ? "icns" : ($0 as NSString).pathExtension) }
        let icon = iconURL.flatMap { NSImage(contentsOf: $0) } ?? NSWorkspace.shared.icon(forFile: url.path)
        let app = Application(name: historyApplicationName(at: url), icon: icon)
        if cache.count >= 128 { cache.removeAll() }
        cache[bundle] = app
        return app
    }
}

@MainActor private final class HistoryTable: NSTableView {
    var contextMenu: ((Int) -> NSMenu?)?
    override func menu(for event: NSEvent) -> NSMenu? {
        let row = row(at: convert(event.locationInWindow, from: nil))
        guard row >= 0 else { return nil }
        if !selectedRowIndexes.contains(row) { selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false) }
        return contextMenu?(row)
    }
}

@MainActor private final class HistoryRow: NSTableRowView {
    override var isSelected: Bool { didSet { needsDisplay = true } }
    override var interiorBackgroundStyle: NSView.BackgroundStyle { .normal }
    override func draw(_ dirtyRect: NSRect) {
        drawBackground(in: dirtyRect)
        if isSelected && selectionHighlightStyle != .none {
            NSColor.unemphasizedSelectedContentBackgroundColor.setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 10, dy: 0), xRadius: 5, yRadius: 5).fill()
        }
        if isTargetForDropOperation { drawDraggingDestinationFeedback(in: dirtyRect) }
    }
}

@MainActor private final class InsertButtonCell: NSButtonCell {
    override func drawBezel(withFrame frame: NSRect, in controlView: NSView) {
        let color = (controlView as? NSButton)?.bezelColor ?? .controlAccentColor
        color.withAlphaComponent(isEnabled ? (isHighlighted ? 0.8 : 1) : 0.35).setFill()
        NSBezierPath(roundedRect: controlView.alignmentRect(forFrame: frame), xRadius: 5, yRadius: 5).fill()
    }

    override func drawTitle(_ title: NSAttributedString, withFrame frame: NSRect, in controlView: NSView) -> NSRect {
        let whiteTitle = NSMutableAttributedString(attributedString: title)
        whiteTitle.addAttribute(.foregroundColor, value: NSColor.white, range: NSRange(location: 0, length: whiteTitle.length))
        return super.drawTitle(whiteTitle, withFrame: frame, in: controlView)
    }
}

@MainActor private final class InsertButton: NSButton {
    override func draw(_ dirtyRect: NSRect) {
        cell?.draw(withFrame: bounds, in: self)
    }
}

@MainActor final class HistoryPanel: NSPanel, NSWindowDelegate, NSSearchFieldDelegate, NSTableViewDataSource, NSTableViewDelegate {
    private enum Row {
        case heading(String), clip(ClipRecord), snippet(Snippet)
        var key: String {
            switch self {
            case .heading(let title): return "h:\(title)"
            case .clip(let record): return "c:\(record.id)"
            case .snippet(let snippet): return "s:\(snippet.id)"
            }
        }
        var selectable: Bool { if case .heading = self { return false }; return true }
    }
    private let model: HistoryModel
    private let paste: ([HistorySelection], Bool) -> Void
    private let pasteSnippet: (Snippet) -> Void
    private let action: (ClipboardAction, ClipRecord) -> Void
    private let applications = SourceApplications()
    private let search = NSSearchField()
    private let table = HistoryTable()
    private let empty = NSTextField(labelWithString: "История пуста")
    private let preview = NSView()
    private let footer = NSTextField(wrappingLabelWithString: "")
    private let sourceIcon = NSImageView()
    private let destinationName = NSTextField(labelWithString: "Приложение неизвестно")
    private let destinationIcon = NSImageView()
    private let insertButton = InsertButton(title: "Вставить ↩", target: nil, action: nil)
    private let textOnlyButton = NSButton(title: "Только текст ⇧↩", target: nil, action: nil)
    private var rows: [Row] = []
    private var monitor: Any?
    private let previewRequests = PreviewRequests()
    private let previewQueue = DispatchQueue(label: "local.pult.clipboard.preview", qos: .userInitiated)
    private var navigationIndex = 0
    private var selectionAnchor = 0
    private var refreshing = false
    private var secretTimer: Timer?
    private var contentWidth: NSLayoutConstraint!
    private var contentHeight: NSLayoutConstraint!
    private var fitting = false
    var visibleFrameForRendering: CGRect?
    var rendersOffscreen = false
    private(set) var previewPending = false
    override var canBecomeKey: Bool { true }

    private let createSnippet: (SnippetDraft) -> Void

    init(model: HistoryModel, paste: @escaping ([HistorySelection], Bool) -> Void, snippet: @escaping (Snippet) -> Void, action: @escaping (ClipboardAction, ClipRecord) -> Void, createSnippet: @escaping (SnippetDraft) -> Void = { _ in }) {
        self.model = model
        self.createSnippet = createSnippet
        self.paste = paste
        pasteSnippet = snippet
        self.action = action
        super.init(contentRect: NSRect(x: 0, y: 0, width: 880, height: 520), styleMask: [.nonactivatingPanel, .fullSizeContentView, .borderless], backing: .buffered, defer: false)
        level = .floating
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        delegate = self
        let content = HistoryContent()
        contentView = content
        contentWidth = content.widthAnchor.constraint(equalToConstant: 880)
        contentHeight = content.heightAnchor.constraint(equalToConstant: 520)
        NSLayoutConstraint.activate([contentWidth, contentHeight])
        search.delegate = self
        search.sendsSearchStringImmediately = true
        search.placeholderString = "Поиск"
        table.addTableColumn(NSTableColumn(identifier: NSUserInterfaceItemIdentifier("clip")))
        table.headerView = nil
        table.rowHeight = 62
        table.intercellSpacing = NSSize(width: 0, height: 2)
        table.allowsMultipleSelection = true
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.doubleAction = #selector(clicked)
        table.contextMenu = { [weak self] row in self?.menu(row: row) }
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        let divider = NSBox()
        divider.boxType = .separator
        footer.font = .systemFont(ofSize: 11)
        footer.textColor = .secondaryLabelColor
        sourceIcon.imageScaling = .scaleProportionallyUpOrDown
        insertButton.cell = InsertButtonCell(textCell: insertButton.title)
        insertButton.setButtonType(.momentaryPushIn)
        insertButton.controlSize = .regular
        insertButton.target = self
        insertButton.action = #selector(insertSelected)
        insertButton.bezelStyle = .rounded
        insertButton.isBordered = true
        insertButton.keyEquivalent = "\r"
        insertButton.keyEquivalentModifierMask = []
        insertButton.bezelColor = .controlAccentColor
        defaultButtonCell = insertButton.cell as? NSButtonCell
        textOnlyButton.target = self
        textOnlyButton.action = #selector(insertTextOnly)
        textOnlyButton.bezelStyle = .rounded
        textOnlyButton.keyEquivalent = "\r"
        textOnlyButton.keyEquivalentModifierMask = [.shift]
        let buttons = NSStackView(views: [insertButton, textOnlyButton])
        buttons.spacing = 8
        buttons.distribution = .fillEqually
        textOnlyButton.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let destinationPrefix = NSTextField(labelWithString: "Вставится в:")
        let destination = NSStackView(views: [destinationPrefix, destinationIcon, destinationName])
        destination.spacing = 5
        for label in [destinationPrefix, destinationName] { label.font = .systemFont(ofSize: 11) }
        destinationPrefix.textColor = .secondaryLabelColor
        destinationName.lineBreakMode = .byTruncatingTail
        compressible(destinationName)
        destinationIcon.imageScaling = .scaleProportionallyDown
        for view in [search, scroll, empty, divider, preview, footer, sourceIcon] { view.translatesAutoresizingMaskIntoConstraints = false; content.addSubview(view) }
        buttons.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(buttons)
        destination.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(destination)
        empty.textColor = .secondaryLabelColor
        footer.maximumNumberOfLines = 2
        footer.lineBreakMode = .byTruncatingTail
        for view in [search, scroll, empty, preview, footer, sourceIcon] { compressible(view) }
        NSLayoutConstraint.activate([
            search.topAnchor.constraint(equalTo: content.topAnchor, constant: 14), search.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 14), search.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -14),
            scroll.topAnchor.constraint(equalTo: search.bottomAnchor, constant: 10), scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 8), scroll.widthAnchor.constraint(equalTo: content.widthAnchor, multiplier: 0.5), scroll.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -8),
            empty.centerXAnchor.constraint(equalTo: scroll.centerXAnchor), empty.centerYAnchor.constraint(equalTo: scroll.centerYAnchor),
            divider.leadingAnchor.constraint(equalTo: scroll.trailingAnchor, constant: 6), divider.topAnchor.constraint(equalTo: scroll.topAnchor), divider.bottomAnchor.constraint(equalTo: scroll.bottomAnchor), divider.widthAnchor.constraint(equalToConstant: 1),
            preview.leadingAnchor.constraint(equalTo: divider.trailingAnchor, constant: 12), preview.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -14), preview.topAnchor.constraint(equalTo: scroll.topAnchor), preview.bottomAnchor.constraint(equalTo: footer.topAnchor, constant: -12),
            sourceIcon.leadingAnchor.constraint(equalTo: preview.leadingAnchor), sourceIcon.centerYAnchor.constraint(equalTo: footer.centerYAnchor), sourceIcon.widthAnchor.constraint(equalToConstant: 24), sourceIcon.heightAnchor.constraint(equalToConstant: 24),
            footer.leadingAnchor.constraint(equalTo: sourceIcon.trailingAnchor, constant: 8), footer.trailingAnchor.constraint(equalTo: preview.trailingAnchor), footer.bottomAnchor.constraint(equalTo: destination.topAnchor, constant: -6), footer.heightAnchor.constraint(greaterThanOrEqualToConstant: 32),
            destination.leadingAnchor.constraint(equalTo: preview.leadingAnchor), destination.trailingAnchor.constraint(lessThanOrEqualTo: preview.trailingAnchor), destination.bottomAnchor.constraint(equalTo: buttons.topAnchor, constant: -8), destination.heightAnchor.constraint(equalToConstant: 20),
            destinationIcon.widthAnchor.constraint(equalToConstant: 16), destinationIcon.heightAnchor.constraint(equalToConstant: 16),
            insertButton.heightAnchor.constraint(equalTo: textOnlyButton.heightAnchor),
            buttons.leadingAnchor.constraint(equalTo: preview.leadingAnchor), buttons.trailingAnchor.constraint(lessThanOrEqualTo: preview.trailingAnchor), buttons.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -14)
        ])
        model.onChange = { [weak self] in self?.refresh() }
        NotificationCenter.default.addObserver(self, selector: #selector(screenGeometryChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(screenGeometryChanged), name: NSWindow.didChangeScreenNotification, object: self)
        refresh()
    }

    deinit { NotificationCenter.default.removeObserver(self) }

    @objc private func screenGeometryChanged(_ notification: Notification) {
        guard isVisible || rendersOffscreen, !fitting else { return }
        if let frame = (rendersOffscreen ? visibleFrameForRendering : screen?.visibleFrame) ?? NSScreen.main?.visibleFrame {
            fit(visibleFrame: frame)
        }
    }

    func show() {
        model.query = ""
        search.stringValue = ""
        let screen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main
        if let frame = screen?.visibleFrame { fit(visibleFrame: frame) }
        makeKeyAndOrderFront(nil)
        updatePreview()
        makeFirstResponder(search)
        secretTimer?.invalidate()
        secretTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let record = self.selectedRecord, record.expires != nil else { return }
                self.updatePreview()
            }
        }
        if monitor == nil {
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, self.isKeyWindow else { return event }
                return self.handle(event) ? nil : event
            }
        }
    }

    func setPasteDestination(name: String?, bundleID: String?, icon: NSImage? = nil) {
        let app = applications.application(bundleID)
        destinationName.stringValue = name ?? app?.name ?? "Приложение неизвестно"
        destinationIcon.image = icon ?? app?.icon
    }

    func fit(visibleFrame: CGRect) {
        guard !fitting else { return }
        fitting = true
        defer { fitting = false }
        let ideal = historyPanelSize(visibleFrame: visibleFrame)
        let size = CGSize(width: floor(ideal.width), height: floor(ideal.height))
        contentWidth.constant = size.width
        contentHeight.constant = size.height
        setContentSize(size)
        setFrameOrigin(NSPoint(x: floor(visibleFrame.midX - frame.width / 2), y: floor(visibleFrame.midY - frame.height / 2)))
        contentView?.layoutSubtreeIfNeeded()
    }

    func setSearchQuery(_ query: String) {
        search.stringValue = query
        model.query = query
    }

    func selectRecords(ids: [Int64]) {
        let indexes = rows.indices.filter { index in
            if case .clip(let record) = rows[index] { return ids.contains(record.id) }
            return false
        }
        table.selectRowIndexes(IndexSet(indexes), byExtendingSelection: false)
        if let first = indexes.first { table.scrollRowToVisible(first) }
        updatePreview()
    }

    func rowMenu() -> NSMenu? { menu(row: table.selectedRow) }

    private var selectedRecord: ClipRecord? {
        guard rows.indices.contains(table.selectedRow), case .clip(let record) = rows[table.selectedRow] else { return nil }
        return record
    }

    func handle(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let code = Int(event.keyCode)
        if code == kVK_Escape { orderOut(nil); return true }
        if flags.contains(.command) {
            let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
            if let number = Int(key), (1...9).contains(number) {
                let selectable = rows.indices.filter { rows[$0].selectable }
                if selectable.indices.contains(number - 1) { insert(index: selectable[number - 1]) }
                return true
            }
            if isPinShortcut(keyCode: event.keyCode, charactersIgnoringModifiers: event.charactersIgnoringModifiers, command: true) {
                if let record = selectedRecord { model.mutate { try $0.setPinned(id: record.id, !record.pinned) } }; return true
            }
            if code == kVK_Delete {
                let selected = selectedRecords
                model.mutate { store in for record in selected { try store.delete(id: record.id) } }; return true
            }
            for (physical, character, action) in [(kVK_ANSI_L, "l", ClipboardAction.layout), (kVK_ANSI_U, "u", .cleanLink), (kVK_ANSI_T, "t", .recognizeText)] {
                if code == physical || key == character {
                    if table.selectedRowIndexes.count == 1, let record = selectedRecord, actionAllowed(action, record: record) { self.action(action, record) }; return true
                }
            }
        }
        if code == kVK_Return { insert(textOnly: flags.contains(.shift)); return true }
        if firstResponder === table { return false }
        if code == kVK_UpArrow || code == kVK_DownArrow { navigate(code == kVK_UpArrow ? -1 : 1, extending: flags.contains(.shift)); return true }
        return false
    }

    override func orderOut(_ sender: Any?) {
        if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
        secretTimer?.invalidate()
        secretTimer = nil
        _ = previewRequests.next()
        super.orderOut(sender)
    }
    func windowDidResignKey(_ notification: Notification) { orderOut(nil) }
    func controlTextDidChange(_ notification: Notification) { model.query = search.stringValue }
    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.moveUp(_:)): navigate(-1); return true
        case #selector(NSResponder.moveDown(_:)): navigate(1); return true
        case #selector(NSResponder.moveUpAndModifySelection(_:)): navigate(-1, extending: true); return true
        case #selector(NSResponder.moveDownAndModifySelection(_:)): navigate(1, extending: true); return true
        case #selector(NSResponder.insertNewline(_:)): insert(); return true
        case #selector(NSResponder.cancelOperation(_:)): orderOut(nil); return true
        default: return false
        }
    }

    private func navigate(_ delta: Int, extending: Bool = false) {
        var index = navigationIndex + delta
        while rows.indices.contains(index), !rows[index].selectable { index += delta }
        guard rows.indices.contains(index) else { return }
        if !extending { selectionAnchor = index }
        navigationIndex = index
        let indexes = extending ? IndexSet(integersIn: min(selectionAnchor, index)...max(selectionAnchor, index)).filter { rows[$0].selectable } : [index]
        refreshing = true
        table.selectRowIndexes(IndexSet(indexes), byExtendingSelection: false)
        refreshing = false
        updatePreview()
        table.scrollRowToVisible(index)
    }

    private func refresh() {
        let previous = Set(table.selectedRowIndexes.compactMap { rows.indices.contains($0) ? rows[$0].key : nil })
        let snippets = model.filteredSnippets
        rows = snippets.isEmpty ? [] : [.heading("Шаблоны")] + snippets.map { .snippet($0) } + [.heading("История")]
        rows += model.filtered.map { .clip($0) }
        refreshing = true
        table.reloadData()
        let restored = IndexSet(rows.indices.filter { rows[$0].selectable && previous.contains(rows[$0].key) })
        if !restored.isEmpty { table.selectRowIndexes(restored, byExtendingSelection: false) }
        else if let first = rows.indices.first(where: { rows[$0].selectable }) { table.selectRowIndexes(IndexSet(integer: first), byExtendingSelection: false) }
        refreshing = false
        empty.stringValue = model.records.isEmpty && model.query.isEmpty ? "История пуста" : "Ничего не найдено"
        empty.isHidden = rows.contains { $0.selectable }
        navigationIndex = max(0, table.selectedRow)
        selectionAnchor = navigationIndex
        updatePreview()
    }

    private var selectedRecords: [ClipRecord] {
        table.selectedRowIndexes.compactMap { index in if case .clip(let record) = rows[index] { return record }; return nil }
    }
    private var selectedValues: [HistorySelection] {
        table.selectedRowIndexes.compactMap { index in
            switch rows[index] {
            case .clip(let record): return .clip(record)
            case .snippet(let snippet): return .snippet(snippet)
            case .heading: return nil
            }
        }
    }
    private var canJoinSelection: Bool {
        selectedValues.allSatisfy {
            if case .clip(let record) = $0 { return record.kind == .text || record.kind == .url }
            return true
        }
    }
    private func insert(index: Int? = nil, textOnly: Bool = false) {
        if let index { table.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false) }
        guard rows.indices.contains(table.selectedRow) else { return }
        let selection = selectedValues
        guard selection.count <= 1 || canJoinSelection else { return }
        guard !textOnly || !selection.contains(where: { if case .clip(let record) = $0 { return record.kind == .image }; return false }) else { return }
        if selection.count == 1, case .snippet(let snippet) = selection[0] { pasteSnippet(snippet) }
        else { paste(selection, textOnly) }
    }
    @objc private func insertSelected() { insert() }
    @objc private func insertTextOnly() { insert(textOnly: true) }
    @objc private func clicked() {
        guard table.clickedRow >= 0 else { return }
        let flags = NSApp.currentEvent?.modifierFlags ?? []
        guard !flags.contains(.command), !flags.contains(.shift), table.selectedRowIndexes.count <= 1 else { return }
        insert(index: table.clickedRow)
    }
    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }
    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { rows[row].selectable }
    func tableView(_ tableView: NSTableView, isGroupRow row: Int) -> Bool { !rows[row].selectable }
    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat { rows[row].selectable ? 62 : 24 }
    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { HistoryRow() }
    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !refreshing else { return }
        navigationIndex = max(0, table.selectedRow)
        selectionAnchor = navigationIndex
        updatePreview()
    }
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        switch rows[row] {
        case .heading(let title): return NSTextField(labelWithString: title)
        case .snippet(let snippet):
            let cell = HistoryCell()
            cell.icon.image = NSImage(systemSymbolName: "text.badge.plus", accessibilityDescription: nil)
            cell.label.stringValue = snippet.title.components(separatedBy: .newlines).joined(separator: " ")
            cell.detail.stringValue = snippet.hotkey?.displayString ?? ""
            let ordinal = rows[...row].filter { $0.selectable }.count
            cell.number.stringValue = ordinal <= 9 ? "⌘\(ordinal)" : ""
            return cell
        case .clip(let record):
            let cell = HistoryCell()
            let symbols: [ClipKind: String] = [.text: "doc.plaintext", .url: "link", .files: "doc.on.doc", .image: "photo"]
            cell.icon.image = model.thumbnail(for: record) ?? NSImage(systemSymbolName: symbols[record.kind] ?? "doc", accessibilityDescription: nil)
            cell.source.image = applications.application(record.source)?.icon
            cell.label.stringValue = String(record.displayText.prefix(4000)).components(separatedBy: .newlines).joined(separator: " ")
            cell.label.lineBreakMode = record.kind == .url ? .byTruncatingMiddle : .byTruncatingTail
            cell.detail.stringValue = historyTimeText(Date(timeIntervalSince1970: record.used))
            cell.source.isHidden = cell.source.image == nil
            let ordinal = rows[...row].filter { $0.selectable }.count
            cell.number.stringValue = ordinal <= 9 ? "⌘\(ordinal)" : ""
            cell.pin.image = record.pinned ? NSImage(systemSymbolName: "pin.fill", accessibilityDescription: nil) : nil
            return cell
        }
    }

    private func actionAllowed(_ action: ClipboardAction, record: ClipRecord) -> Bool {
        switch action {
        case .recognizeText: return record.kind == .image
        case .layout, .cleanLink: return record.kind == .text || record.kind == .url
        }
    }
    private func menu(row: Int) -> NSMenu? {
        guard rows.indices.contains(row), rows[row].selectable else { return nil }
        let menu = NSMenu()
        menu.autoenablesItems = false
        for (title, key, tag) in [("Исправить раскладку", "l", 0), ("Почистить ссылку", "u", 1), ("Текст с картинки", "t", 2), ("Склеить", "\r", 3)] {
            let item = NSMenuItem(title: title, action: #selector(contextAction(_:)), keyEquivalent: key)
            item.keyEquivalentModifierMask = tag == 3 ? [] : [.command]
            item.tag = tag
            item.target = self
            if tag == 3 { item.isEnabled = table.selectedRowIndexes.count > 1 && canJoinSelection }
            else if let record = selectedRecord { item.isEnabled = table.selectedRowIndexes.count == 1 && actionAllowed([.layout, .cleanLink, .recognizeText][tag], record: record) }
            else { item.isEnabled = false }
            menu.addItem(item)
        }
        if table.selectedRowIndexes.count == 1, let record = selectedRecord, SnippetDraft(record: record) != nil {
            let item = NSMenuItem(title: "Сохранить как шаблон…", action: #selector(contextAction(_:)), keyEquivalent: "")
            item.tag = 4
            item.target = self
            menu.addItem(item)
        }
        return menu
    }
    @objc private func contextAction(_ sender: NSMenuItem) {
        if sender.tag == 3 { insert(); return }
        if sender.tag == 4 {
            guard table.selectedRowIndexes.count == 1, let record = selectedRecord, let draft = SnippetDraft(record: record) else { return }
            orderOut(nil)
            createSnippet(draft)
            return
        }
        let actions: [ClipboardAction] = [.layout, .cleanLink, .recognizeText]
        if actions.indices.contains(sender.tag), table.selectedRowIndexes.count == 1, let record = selectedRecord, actionAllowed(actions[sender.tag], record: record) { action(actions[sender.tag], record) }
    }

    private func fillPreview(_ view: NSView) {
        preview.subviews.forEach { $0.removeFromSuperview() }
        view.translatesAutoresizingMaskIntoConstraints = false
        compressible(view)
        preview.addSubview(view)
        NSLayoutConstraint.activate([view.leadingAnchor.constraint(equalTo: preview.leadingAnchor), view.trailingAnchor.constraint(equalTo: preview.trailingAnchor), view.topAnchor.constraint(equalTo: preview.topAnchor), view.bottomAnchor.constraint(equalTo: preview.bottomAnchor)])
    }
    private func textPreview(_ text: String, title: String? = nil) {
        let scroll = PreviewTextScroll()
        scroll.hasVerticalScroller = true
        let view = NSTextView(frame: NSRect(x: 0, y: 0, width: max(100, preview.bounds.width), height: max(100, preview.bounds.height)))
        view.isEditable = false
        view.isSelectable = true
        view.drawsBackground = false
        view.font = .systemFont(ofSize: 13)
        view.textContainerInset = NSSize(width: 4, height: 6)
        view.minSize = .zero
        view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        view.isVerticallyResizable = true
        view.isHorizontallyResizable = false
        view.autoresizingMask = [.width]
        view.textContainer?.containerSize = NSSize(width: max(1, preview.bounds.width - 8), height: CGFloat.greatestFiniteMagnitude)
        view.textContainer?.widthTracksTextView = true
        view.string = text
        scroll.documentView = view
        if let title {
            let heading = NSTextField(wrappingLabelWithString: title)
            heading.font = .systemFont(ofSize: 13, weight: .semibold)
            compressible(heading)
            let stack = NSStackView(views: [heading, scroll])
            stack.orientation = .vertical
            stack.alignment = .leading
            stack.spacing = 10
            scroll.setContentHuggingPriority(.defaultLow, for: .vertical)
            fillPreview(stack)
            NSLayoutConstraint.activate([heading.widthAnchor.constraint(equalTo: stack.widthAnchor), scroll.widthAnchor.constraint(equalTo: stack.widthAnchor)])
        } else { fillPreview(scroll) }
    }
    private func updatePreview() {
        let generation = previewRequests.next()
        previewPending = false
        guard isVisible || rendersOffscreen else { return }
        let selection = selectedValues
        let canInsert = !selection.isEmpty && (selection.count == 1 || canJoinSelection)
        insertButton.isEnabled = canInsert
        textOnlyButton.isEnabled = canInsert && !selection.contains(where: { if case .clip(let record) = $0 { return record.kind == .image }; return false })
        insertButton.title = selection.count > 1 ? "Вставить \(selection.count) ↩" : "Вставить ↩"
        guard rows.indices.contains(table.selectedRow) else { preview.subviews.forEach { $0.removeFromSuperview() }; footer.stringValue = ""; sourceIcon.image = nil; return }
        if selection.count > 1 {
            let texts = selection.map { value -> String in
                switch value {
                case .clip(let record): return record.expires == nil ? record.text : secretPreview(text: record.text, expires: record.expires!)
                case .snippet(let snippet): return snippetDisplayText(snippet.text)
                }
            }
            textPreview(canJoinSelection ? joinedTexts(texts) : "Выберите только тексты, ссылки или шаблоны.", title: historyJoinTitle(count: selection.count, canJoin: canJoinSelection))
            sourceIcon.image = nil
            footer.stringValue = ""
            return
        }
        switch rows[table.selectedRow] {
        case .heading: return
        case .snippet(let snippet):
            textPreview(snippetDisplayText(snippet.text))
            sourceIcon.image = NSImage(systemSymbolName: "text.badge.plus", accessibilityDescription: nil)
            footer.stringValue = "Шаблон · " + historySizeText(snippet.text.utf8.count)
        case .clip(let record):
            let app = applications.application(record.source)
            sourceIcon.image = app?.icon
            let date = historyTimeText(Date(timeIntervalSince1970: record.created))
            footer.stringValue = [app?.name ?? "Источник неизвестен", date, historySizeText(record.bytes)].joined(separator: " · ")
            if let expires = record.expires { textPreview(secretPreview(text: record.text, expires: expires)); return }
            textPreview(record.text)
            guard record.kind == .image || record.kind == .files else { return }
            let store = model.store
            let requests = previewRequests
            previewPending = true
            previewQueue.async { [weak self] in
                guard requests.isCurrent(generation) else { return }
                let items = (try? store.representations(id: record.id)) ?? []
                guard requests.isCurrent(generation) else { return }
                var image: CGImage?
                if record.kind == .image, let rep = items.flatMap({ $0 }).first(where: { $0.type == "public.png" || $0.type == "public.tiff" }), let source = CGImageSourceCreateWithData(rep.data as CFData, nil) {
                    image = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 1600, kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary)
                }
                let result = image
                DispatchQueue.main.async {
                    guard let self, requests.isCurrent(generation), self.isVisible || self.rendersOffscreen else { return }
                    self.previewPending = false
                    if let result {
                        let view = NSImageView()
                        view.imageScaling = .scaleProportionallyDown
                        view.image = NSImage(cgImage: result, size: NSSize(width: result.width, height: result.height))
                        self.fillPreview(view)
                    } else if record.kind == .files { self.filesPreview(items) }
                }
            }
        }
    }
    private func filesPreview(_ items: [[Representation]]) {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        for rep in items.flatMap({ $0 }) where rep.type == "public.file-url" {
            guard let value = String(data: rep.data, encoding: .utf8), let url = URL(string: value), url.isFileURL else { continue }
            let icon = NSImageView(image: NSWorkspace.shared.icon(forFile: url.path))
            icon.widthAnchor.constraint(equalToConstant: 24).isActive = true
            icon.heightAnchor.constraint(equalToConstant: 24).isActive = true
            let label = NSTextField(wrappingLabelWithString: url.path)
            compressible(icon)
            compressible(label)
            let row = NSStackView(views: [icon, label])
            stack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.documentView = stack
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor, constant: -12).isActive = true
        fillPreview(scroll)
    }
}

@MainActor private final class HistoryCell: NSTableCellView {
    let icon = NSImageView()
    let source = NSImageView()
    let label = NSTextField(wrappingLabelWithString: "")
    let detail = NSTextField(labelWithString: "")
    let number = NSTextField(labelWithString: "")
    let pin = NSImageView()
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        for view in [icon, source, label, detail, number, pin] { compressible(view) }
        label.maximumNumberOfLines = 2
        label.lineBreakMode = .byTruncatingTail
        detail.font = .systemFont(ofSize: 10)
        detail.textColor = .secondaryLabelColor
        number.font = .monospacedSystemFont(ofSize: 10, weight: .regular)
        number.textColor = .secondaryLabelColor
        number.alignment = .right
        icon.imageScaling = .scaleProportionallyUpOrDown
        source.imageScaling = .scaleProportionallyUpOrDown
        source.isHidden = true
        source.wantsLayer = true
        source.layer?.backgroundColor = NSColor.white.cgColor
        source.layer?.cornerRadius = 4
        pin.contentTintColor = .secondaryLabelColor
        for view in [icon, source, label, detail, number, pin] { view.translatesAutoresizingMaskIntoConstraints = false; addSubview(view) }
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6), icon.centerYAnchor.constraint(equalTo: centerYAnchor), icon.widthAnchor.constraint(equalToConstant: 36), icon.heightAnchor.constraint(equalToConstant: 36),
            source.trailingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 3), source.bottomAnchor.constraint(equalTo: icon.bottomAnchor, constant: 3), source.widthAnchor.constraint(equalToConstant: 20), source.heightAnchor.constraint(equalToConstant: 20),
            label.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 10), label.centerYAnchor.constraint(equalTo: centerYAnchor, constant: -7), label.heightAnchor.constraint(lessThanOrEqualToConstant: 34), label.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: 4), label.trailingAnchor.constraint(equalTo: pin.leadingAnchor, constant: -6),
            number.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6), number.centerYAnchor.constraint(equalTo: label.centerYAnchor), number.widthAnchor.constraint(equalToConstant: 26),
            detail.leadingAnchor.constraint(equalTo: label.leadingAnchor), detail.trailingAnchor.constraint(lessThanOrEqualTo: number.leadingAnchor, constant: -6), detail.topAnchor.constraint(equalTo: label.bottomAnchor, constant: 2), detail.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -4),
            pin.trailingAnchor.constraint(equalTo: number.leadingAnchor, constant: -8), pin.centerYAnchor.constraint(equalTo: label.centerYAnchor), pin.widthAnchor.constraint(equalToConstant: 12), pin.heightAnchor.constraint(equalToConstant: 12)
        ])
    }
    required init?(coder: NSCoder) { fatalError() }
}

@MainActor private func compressible(_ view: NSView) {
    view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    view.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
}

@MainActor private final class HistoryContent: NSView {
    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        dirtyRect.fill()
    }
}

@MainActor private final class PreviewTextScroll: NSScrollView {
    override func tile() {
        super.tile()
        guard let text = documentView as? NSTextView else { return }
        let width = max(1, contentSize.width)
        if text.frame.width != width {
            text.setFrameSize(NSSize(width: width, height: max(contentSize.height, text.frame.height)))
        }
        text.textContainer?.containerSize = NSSize(width: max(1, width - text.textContainerInset.width * 2), height: CGFloat.greatestFiniteMagnitude)
    }
}
