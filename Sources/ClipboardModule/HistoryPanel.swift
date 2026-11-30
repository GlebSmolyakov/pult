import AppKit
import Carbon.HIToolbox
import ImageIO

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
    private var missing = Set<String>()
    func application(_ bundle: String?) -> Application? {
        guard let bundle, !missing.contains(bundle) else { return nil }
        if let cached = cache[bundle] { return cached }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) else { missing.insert(bundle); return nil }
        let app = Application(name: FileManager.default.displayName(atPath: url.path), icon: NSWorkspace.shared.icon(forFile: url.path))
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
    private var rows: [Row] = []
    private var monitor: Any?
    private let previewRequests = PreviewRequests()
    private let previewQueue = DispatchQueue(label: "local.pult.clipboard.preview", qos: .userInitiated)
    private var navigationIndex = 0
    private var selectionAnchor = 0
    private var refreshing = false
    private var secretTimer: Timer?
    override var canBecomeKey: Bool { true }

    init(model: HistoryModel, paste: @escaping ([HistorySelection], Bool) -> Void, snippet: @escaping (Snippet) -> Void, action: @escaping (ClipboardAction, ClipRecord) -> Void) {
        self.model = model
        self.paste = paste
        pasteSnippet = snippet
        self.action = action
        super.init(contentRect: NSRect(x: 0, y: 0, width: 880, height: 520), styleMask: [.nonactivatingPanel, .fullSizeContentView, .borderless], backing: .buffered, defer: false)
        level = .floating
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        delegate = self
        let content = NSView()
        contentView = content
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
        for view in [search, scroll, empty, divider, preview, footer, sourceIcon] { view.translatesAutoresizingMaskIntoConstraints = false; content.addSubview(view) }
        empty.textColor = .secondaryLabelColor
        NSLayoutConstraint.activate([
            search.topAnchor.constraint(equalTo: content.topAnchor, constant: 14), search.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 14), search.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -14),
            scroll.topAnchor.constraint(equalTo: search.bottomAnchor, constant: 10), scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 8), scroll.widthAnchor.constraint(equalToConstant: 440), scroll.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -8),
            empty.centerXAnchor.constraint(equalTo: scroll.centerXAnchor), empty.centerYAnchor.constraint(equalTo: scroll.centerYAnchor),
            divider.leadingAnchor.constraint(equalTo: scroll.trailingAnchor, constant: 6), divider.topAnchor.constraint(equalTo: scroll.topAnchor), divider.bottomAnchor.constraint(equalTo: scroll.bottomAnchor), divider.widthAnchor.constraint(equalToConstant: 1),
            preview.leadingAnchor.constraint(equalTo: divider.trailingAnchor, constant: 12), preview.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -14), preview.topAnchor.constraint(equalTo: scroll.topAnchor), preview.bottomAnchor.constraint(equalTo: footer.topAnchor, constant: -12),
            sourceIcon.leadingAnchor.constraint(equalTo: preview.leadingAnchor), sourceIcon.centerYAnchor.constraint(equalTo: footer.centerYAnchor), sourceIcon.widthAnchor.constraint(equalToConstant: 24), sourceIcon.heightAnchor.constraint(equalToConstant: 24),
            footer.leadingAnchor.constraint(equalTo: sourceIcon.trailingAnchor, constant: 8), footer.trailingAnchor.constraint(equalTo: preview.trailingAnchor), footer.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -14), footer.heightAnchor.constraint(greaterThanOrEqualToConstant: 32)
        ])
        model.onChange = { [weak self] in self?.refresh() }
        refresh()
    }

    func show() {
        model.query = ""
        search.stringValue = ""
        let screen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main
        if let frame = screen?.visibleFrame { setFrameOrigin(NSPoint(x: frame.midX - self.frame.width / 2, y: frame.midY - self.frame.height / 2)) }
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

    private var selectedRecord: ClipRecord? {
        guard rows.indices.contains(table.selectedRow), case .clip(let record) = rows[table.selectedRow] else { return nil }
        return record
    }

    private func handle(_ event: NSEvent) -> Bool {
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
        rows = snippets.isEmpty ? [] : [.heading("Сниппеты")] + snippets.map { .snippet($0) } + [.heading("История")]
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
    private func insert(index: Int? = nil, textOnly: Bool = false) {
        if let index { table.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false) }
        guard rows.indices.contains(table.selectedRow) else { return }
        let selection = table.selectedRowIndexes.compactMap { index -> HistorySelection? in
            switch rows[index] {
            case .clip(let record): return .clip(record)
            case .snippet(let snippet): return .snippet(snippet)
            case .heading: return nil
            }
        }
        if selection.count == 1, case .snippet(let snippet) = selection[0] { pasteSnippet(snippet) }
        else { paste(selection, textOnly) }
    }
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
            cell.label.stringValue = snippet.title
            cell.detail.stringValue = snippet.hotkey?.displayString ?? ""
            let ordinal = rows[...row].filter { $0.selectable }.count
            cell.number.stringValue = ordinal <= 9 ? String(ordinal) : ""
            return cell
        case .clip(let record):
            let cell = HistoryCell()
            let symbols: [ClipKind: String] = [.text: "doc.plaintext", .url: "link", .files: "doc.on.doc", .image: "photo"]
            cell.icon.image = model.thumbnail(for: record) ?? NSImage(systemSymbolName: symbols[record.kind] ?? "doc", accessibilityDescription: nil)
            cell.source.image = applications.application(record.source)?.icon
            cell.label.stringValue = String(record.displayText.prefix(4000))
            let formatter = RelativeDateTimeFormatter()
            formatter.locale = Locale(identifier: "ru_RU")
            formatter.unitsStyle = .abbreviated
            cell.detail.stringValue = formatter.localizedString(for: Date(timeIntervalSince1970: record.used), relativeTo: Date())
            let ordinal = rows[...row].filter { $0.selectable }.count
            cell.number.stringValue = ordinal <= 9 ? String(ordinal) : ""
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
            if tag == 3 { item.isEnabled = table.selectedRowIndexes.count > 1 }
            else if let record = selectedRecord { item.isEnabled = table.selectedRowIndexes.count == 1 && actionAllowed([.layout, .cleanLink, .recognizeText][tag], record: record) }
            else { item.isEnabled = false }
            menu.addItem(item)
        }
        return menu
    }
    @objc private func contextAction(_ sender: NSMenuItem) {
        if sender.tag == 3 { insert(); return }
        if let record = selectedRecord { action([.layout, .cleanLink, .recognizeText][sender.tag], record) }
    }

    private func fillPreview(_ view: NSView) {
        preview.subviews.forEach { $0.removeFromSuperview() }
        view.translatesAutoresizingMaskIntoConstraints = false
        preview.addSubview(view)
        NSLayoutConstraint.activate([view.leadingAnchor.constraint(equalTo: preview.leadingAnchor), view.trailingAnchor.constraint(equalTo: preview.trailingAnchor), view.topAnchor.constraint(equalTo: preview.topAnchor), view.bottomAnchor.constraint(equalTo: preview.bottomAnchor)])
    }
    private func textPreview(_ text: String) {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        let view = NSTextView(frame: NSRect(x: 0, y: 0, width: max(100, preview.bounds.width), height: max(100, preview.bounds.height)))
        view.isEditable = false
        view.isSelectable = true
        view.drawsBackground = false
        view.font = .systemFont(ofSize: 13)
        view.textContainerInset = NSSize(width: 4, height: 6)
        view.isVerticallyResizable = true
        view.isHorizontallyResizable = false
        view.autoresizingMask = [.width]
        view.textContainer?.widthTracksTextView = true
        view.string = text
        scroll.documentView = view
        fillPreview(scroll)
    }
    private func updatePreview() {
        let generation = previewRequests.next()
        guard isVisible else { return }
        guard rows.indices.contains(table.selectedRow) else { preview.subviews.forEach { $0.removeFromSuperview() }; footer.stringValue = ""; sourceIcon.image = nil; return }
        switch rows[table.selectedRow] {
        case .heading: return
        case .snippet(let snippet):
            textPreview(snippetDisplayText(snippet.text))
            sourceIcon.image = NSImage(systemSymbolName: "text.badge.plus", accessibilityDescription: nil)
            footer.stringValue = "Сниппет · " + ByteCountFormatter.string(fromByteCount: Int64(snippet.text.utf8.count), countStyle: .file)
        case .clip(let record):
            let app = applications.application(record.source)
            sourceIcon.image = app?.icon
            let date = DateFormatter.localizedString(from: Date(timeIntervalSince1970: record.created), dateStyle: .short, timeStyle: .short)
            footer.stringValue = [app?.name ?? record.source, date, ByteCountFormatter.string(fromByteCount: Int64(record.bytes), countStyle: .file)].compactMap { $0 }.joined(separator: " · ")
            if let expires = record.expires { textPreview(secretPreview(text: record.text, expires: expires)); return }
            textPreview(record.text)
            guard record.kind == .image || record.kind == .files else { return }
            let store = model.store
            let requests = previewRequests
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
                    guard let self, requests.isCurrent(generation), self.isVisible else { return }
                    if let result {
                        let view = NSImageView()
                        view.imageScaling = .scaleProportionallyUpOrDown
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
        label.maximumNumberOfLines = 2
        label.lineBreakMode = .byTruncatingTail
        detail.font = .systemFont(ofSize: 10)
        detail.textColor = .secondaryLabelColor
        number.textColor = .secondaryLabelColor
        icon.imageScaling = .scaleProportionallyUpOrDown
        source.imageScaling = .scaleProportionallyUpOrDown
        for view in [icon, source, label, detail, number, pin] { view.translatesAutoresizingMaskIntoConstraints = false; addSubview(view) }
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6), icon.centerYAnchor.constraint(equalTo: centerYAnchor), icon.widthAnchor.constraint(equalToConstant: 36), icon.heightAnchor.constraint(equalToConstant: 36),
            source.trailingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 3), source.bottomAnchor.constraint(equalTo: icon.bottomAnchor, constant: 3), source.widthAnchor.constraint(equalToConstant: 16), source.heightAnchor.constraint(equalToConstant: 16),
            label.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 10), label.centerYAnchor.constraint(equalTo: centerYAnchor), label.trailingAnchor.constraint(equalTo: detail.leadingAnchor, constant: -8),
            number.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6), number.centerYAnchor.constraint(equalTo: centerYAnchor), number.widthAnchor.constraint(equalToConstant: 12),
            detail.trailingAnchor.constraint(equalTo: number.leadingAnchor, constant: -6), detail.centerYAnchor.constraint(equalTo: centerYAnchor), detail.widthAnchor.constraint(equalToConstant: 64),
            pin.trailingAnchor.constraint(equalTo: detail.leadingAnchor, constant: -4), pin.topAnchor.constraint(equalTo: topAnchor, constant: 4), pin.widthAnchor.constraint(equalToConstant: 12), pin.heightAnchor.constraint(equalToConstant: 12)
        ])
    }
    required init?(coder: NSCoder) { fatalError() }
}
