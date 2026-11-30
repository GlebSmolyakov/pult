import AppKit
import PultCore
import ClipboardModule
import Carbon.HIToolbox

@MainActor private final class GeneralSettingsView: NSView, NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate {
    private let settings: PultSettings
    private let table = NSTableView()
    private var fields: [Int: NSTextField] = [:]
    private var steppers: [Int: NSStepper] = [:]

    init(settings: PultSettings) {
        self.settings = settings
        super.init(frame: NSRect(x: 0, y: 0, width: 560, height: 460))
        let recorder = RecorderButton()
        recorder.settings = settings
        recorder.title = settings.clipboardHotkey.displayString
        recorder.bezelStyle = .rounded
        recorder.target = recorder
        recorder.action = #selector(RecorderButton.beginRecording)
        let grid = NSGridView(views: [
            [NSTextField(labelWithString: "Хоткей истории"), recorder],
            [NSTextField(labelWithString: "Хранить, дней"), numberControl(tag: 0, value: settings.retentionDays, min: 1, max: 365, increment: 1)],
            [NSTextField(labelWithString: "Не больше записей"), numberControl(tag: 1, value: settings.maxItems, min: 100, max: 10000, increment: 100)],
            [NSTextField(labelWithString: "Не больше, МБ"), numberControl(tag: 2, value: settings.maxHistoryMegabytes, min: 1, max: 102400, increment: 1)]
        ])
        grid.rowSpacing = 12
        grid.columnSpacing = 18
        grid.column(at: 0).xPlacement = .trailing
        table.addTableColumn(NSTableColumn(identifier: NSUserInterfaceItemIdentifier("bundle")))
        table.headerView = nil
        table.dataSource = self
        table.delegate = self
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        scroll.heightAnchor.constraint(equalToConstant: 170).isActive = true
        let plus = NSButton(title: "+", target: self, action: #selector(addApplication))
        let minus = NSButton(title: "−", target: self, action: #selector(removeApplication))
        let buttons = NSStackView(views: [plus, minus])
        let stack = NSStackView(views: [grid, NSTextField(labelWithString: "Исключённые приложения"), scroll, buttons])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 14
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 22), stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -22), stack.topAnchor.constraint(equalTo: topAnchor, constant: 22),
            scroll.widthAnchor.constraint(equalTo: stack.widthAnchor)
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    private func numberControl(tag: Int, value: Int, min: Double, max: Double, increment: Double) -> NSView {
        let field = NSTextField(string: String(value))
        field.tag = tag
        field.delegate = self
        let formatter = NumberFormatter()
        formatter.allowsFloats = false
        formatter.minimum = NSNumber(value: min)
        formatter.maximum = NSNumber(value: max)
        field.formatter = formatter
        field.widthAnchor.constraint(equalToConstant: 100).isActive = true
        let stepper = NSStepper()
        stepper.tag = tag
        stepper.minValue = min
        stepper.maxValue = max
        stepper.increment = increment
        stepper.integerValue = value
        stepper.target = self
        stepper.action = #selector(numberChanged(_:))
        fields[tag] = field
        steppers[tag] = stepper
        return NSStackView(views: [field, stepper])
    }

    @objc private func numberChanged(_ sender: NSStepper) { apply(tag: sender.tag, value: sender.integerValue) }
    func controlTextDidChange(_ notification: Notification) {
        guard let field = notification.object as? NSTextField, let value = Int(field.stringValue) else { return }
        apply(tag: field.tag, value: value)
    }
    private func apply(tag: Int, value: Int) {
        guard let stepper = steppers[tag], Double(value) >= stepper.minValue, Double(value) <= stepper.maxValue else { return }
        switch tag {
        case 0: settings.retentionDays = value
        case 1: settings.maxItems = value
        default: settings.maxHistoryMegabytes = value
        }
        fields[tag]?.integerValue = value
        stepper.integerValue = value
    }

    @objc private func addApplication(_ sender: NSButton) {
        let menu = NSMenu()
        for bundle in Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier)).sorted() {
            let item = NSMenuItem(title: bundle, action: #selector(selectApplication(_:)), keyEquivalent: "")
            item.target = self
            item.isEnabled = !settings.excludedBundleIDs.contains(bundle)
            menu.addItem(item)
        }
        menu.autoenablesItems = false
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.maxY), in: sender)
    }
    @objc private func selectApplication(_ sender: NSMenuItem) {
        if !settings.excludedBundleIDs.contains(sender.title) { settings.excludedBundleIDs.append(sender.title) }
        table.reloadData()
    }
    @objc private func removeApplication() {
        guard settings.excludedBundleIDs.indices.contains(table.selectedRow) else { return }
        settings.excludedBundleIDs.remove(at: table.selectedRow)
        table.reloadData()
    }
    func numberOfRows(in tableView: NSTableView) -> Int { settings.excludedBundleIDs.count }
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        NSTextField(labelWithString: settings.excludedBundleIDs[row])
    }
}

@MainActor private final class RecorderButton: NSButton {
    var settings: PultSettings?
    var combo: KeyCombo? { didSet { if !recording { title = combo?.displayString ?? "Назначить…" } } }
    var onRecorded: ((KeyCombo) -> Void)?
    private(set) var recording = false
    private var resignObserver: NSObjectProtocol?
    override var acceptsFirstResponder: Bool { true }

    @objc func beginRecording() {
        guard !recording else { return }
        recording = true
        NotificationCenter.default.post(name: .pultHotkeyRecordingChanged, object: nil, userInfo: ["recording": true])
        title = "Нажмите сочетание…"
        window?.makeFirstResponder(self)
        resignObserver = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.finish() }
        }
    }

    override func keyDown(with event: NSEvent) {
        guard recording else { super.keyDown(with: event); return }
        if Int(event.keyCode) == kVK_Escape { finish(); return }
        let modifiers = event.modifierFlags.intersection([.command, .control, .option])
        guard !modifiers.isEmpty else { return }
        let value = KeyCombo(event: event)
        combo = value
        settings?.clipboardHotkey = value
        finish()
        onRecorded?(value)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard recording, window?.firstResponder === self else { return super.performKeyEquivalent(with: event) }
        keyDown(with: event)
        return true
    }

    override func resignFirstResponder() -> Bool { finish(); return super.resignFirstResponder() }

    private func finish() {
        guard recording else { return }
        recording = false
        if let resignObserver { NotificationCenter.default.removeObserver(resignObserver) }
        resignObserver = nil
        NotificationCenter.default.post(name: .pultHotkeyRecordingChanged, object: nil, userInfo: ["recording": false])
        title = settings?.clipboardHotkey.displayString ?? combo?.displayString ?? "Назначить…"
    }
}

@MainActor final class SettingsView: NSView {
    let tabs = NSTabView()
    private let snippetSettings: SnippetSettingsView

    init(settings: PultSettings, clipboard: ClipboardModule?) {
        snippetSettings = SnippetSettingsView(clipboard: clipboard)
        super.init(frame: NSRect(x: 0, y: 0, width: 640, height: 620))
        let general = NSTabViewItem(identifier: "general")
        general.label = "Общие"
        general.view = GeneralSettingsView(settings: settings)
        let snippets = NSTabViewItem(identifier: "snippets")
        snippets.label = "Шаблоны"
        snippets.view = snippetSettings
        tabs.addTabViewItem(general)
        tabs.addTabViewItem(snippets)
        let screenshots = NSTabViewItem(identifier: "screenshots")
        screenshots.label = "Снимки"
        screenshots.view = ScreenshotSettingsView(settings: settings)
        tabs.addTabViewItem(screenshots)
        let layout = NSTabViewItem(identifier: "layout")
        layout.label = "Раскладка"
        layout.view = LayoutSettingsView(settings: settings)
        tabs.addTabViewItem(layout)
        tabs.translatesAutoresizingMaskIntoConstraints = false
        addSubview(tabs)
        NSLayoutConstraint.activate([tabs.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12), tabs.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12), tabs.topAnchor.constraint(equalTo: topAnchor, constant: 12), tabs.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -12)])
    }
    func createSnippet(_ draft: SnippetDraft) {
        tabs.selectTabViewItem(withIdentifier: "snippets")
        snippetSettings.createSnippet(draft)
    }
    required init?(coder: NSCoder) { fatalError() }
}

@MainActor private final class SnippetSettingsView: NSView, NSTableViewDataSource, NSTableViewDelegate {
    private let clipboard: ClipboardModule?
    private let table = NSTableView()
    private let titleField = NSTextField(string: "")
    private let textView = NSTextView()
    private let recorder = RecorderButton()
    private let errorLabel = NSTextField(wrappingLabelWithString: "")
    private let saveButton = NSButton(title: "Сохранить", target: nil, action: nil)
    private var rows: [Snippet] = []
    private var reloading = false
    private var editingID: Int64?
    private var hiddenText: String?
    private let revealButton = NSButton(title: "Показать", target: nil, action: nil)
    private var observer: NSObjectProtocol?

    init(clipboard: ClipboardModule?) {
        self.clipboard = clipboard
        super.init(frame: .zero)
        table.addTableColumn(NSTableColumn(identifier: NSUserInterfaceItemIdentifier("snippet")))
        table.headerView = nil
        table.rowHeight = 28
        table.dataSource = self
        table.delegate = self
        let list = NSScrollView()
        list.hasVerticalScroller = true
        list.borderType = .bezelBorder
        list.documentView = table
        list.heightAnchor.constraint(equalToConstant: 130).isActive = true
        let add = NSButton(title: "+", target: self, action: #selector(newSnippet))
        let remove = NSButton(title: "−", target: self, action: #selector(deleteSnippet))
        let buttons = NSStackView(views: [add, remove])
        titleField.placeholderString = "Название"
        let textScroll = NSScrollView()
        textScroll.documentView = textView
        textScroll.hasVerticalScroller = true
        textScroll.borderType = .bezelBorder
        textScroll.heightAnchor.constraint(equalToConstant: 120).isActive = true
        textView.isRichText = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.font = .systemFont(ofSize: 13)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.textContainerInset = NSSize(width: 6, height: 6)
        recorder.combo = nil
        recorder.bezelStyle = .rounded
        recorder.target = recorder
        recorder.action = #selector(RecorderButton.beginRecording)
        recorder.onRecorded = { [weak self] _ in self?.errorLabel.stringValue = "" }
        let clear = NSButton(title: "Снять сочетание", target: self, action: #selector(clearHotkey))
        let hotkeys = NSStackView(views: [NSTextField(labelWithString: "Сочетание"), recorder, clear])
        saveButton.target = self
        saveButton.action = #selector(saveSnippet)
        errorLabel.textColor = .systemRed
        errorLabel.font = .systemFont(ofSize: 11)
        revealButton.target = self
        revealButton.action = #selector(revealText)
        revealButton.isHidden = true
        let stack = NSStackView(views: [list, buttons, titleField, textScroll, revealButton, hotkeys, saveButton, errorLabel])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12), stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12), stack.topAnchor.constraint(equalTo: topAnchor, constant: 12),
            list.widthAnchor.constraint(equalTo: stack.widthAnchor), titleField.widthAnchor.constraint(equalTo: stack.widthAnchor), textScroll.widthAnchor.constraint(equalTo: stack.widthAnchor), errorLabel.widthAnchor.constraint(equalTo: stack.widthAnchor)
        ])
        if let clipboard {
            observer = NotificationCenter.default.addObserver(forName: .pultSnippetsDidChange, object: clipboard, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.reload() } }
            clipboard.model.reloadSnippets()
        }
        reload()
        saveButton.isEnabled = clipboard != nil
        add.isEnabled = clipboard != nil
        remove.isEnabled = clipboard != nil
        recorder.isEnabled = clipboard != nil
        if clipboard == nil { errorLabel.stringValue = "Шаблоны недоступны: история не открыта." }
    }
    required init?(coder: NSCoder) { fatalError() }
    deinit { if let observer { NotificationCenter.default.removeObserver(observer) } }

    private func reload() {
        reloading = true
        defer { reloading = false }
        rows = clipboard?.model.snippets ?? []
        table.reloadData()
        if let id = editingID, let index = rows.firstIndex(where: { $0.id == id }) {
            table.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
            errorLabel.stringValue = clipboard?.snippetHotkeyErrors[id] ?? ""
        }
    }
    @objc private func newSnippet() {
        guard saveButton.isEnabled else { return }
        table.deselectAll(nil)
        editingID = nil
        titleField.stringValue = ""
        setEditorText("")
        recorder.combo = nil
        errorLabel.stringValue = ""
        window?.makeFirstResponder(titleField)
    }
    func createSnippet(_ draft: SnippetDraft) {
        guard saveButton.isEnabled else { return }
        newSnippet()
        titleField.stringValue = draft.title
        setEditorText(draft.text)
    }
    private func setEditorText(_ text: String) {
        hiddenText = secretKind(text: text) == nil ? nil : text
        textView.string = snippetDisplayText(text)
        textView.isEditable = hiddenText == nil
        revealButton.isHidden = hiddenText == nil
    }
    @objc private func revealText() {
        guard saveButton.isEnabled, let text = hiddenText else { return }
        textView.string = snippetDisplayText(text, revealed: true)
        hiddenText = nil
        textView.isEditable = true
        revealButton.isHidden = true
    }
    @objc private func clearHotkey() { recorder.combo = nil; errorLabel.stringValue = "" }
    @objc private func deleteSnippet() {
        guard saveButton.isEnabled else { return }
        guard let id = editingID else { return }
        clipboard?.deleteSnippet(id: id)
        newSnippet()
    }
    @objc private func saveSnippet() {
        guard let clipboard else { return }
        let title = titleField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { errorLabel.stringValue = "Укажите название сниппета."; return }
        saveButton.isEnabled = false
        titleField.isEnabled = false
        textView.isEditable = false
        recorder.isEnabled = false
        let previousIDs = Set(rows.map(\.id))
        clipboard.saveSnippet(id: editingID, title: title, text: hiddenText ?? textView.string, hotkey: recorder.combo) { [weak self] error in
            guard let self else { return }
            self.saveButton.isEnabled = true
            self.titleField.isEnabled = true
            self.textView.isEditable = self.hiddenText == nil
            self.recorder.isEnabled = true
            self.errorLabel.stringValue = error ?? ""
            if error == nil {
                if self.editingID == nil { self.editingID = clipboard.model.snippets.first(where: { !previousIDs.contains($0.id) })?.id }
                self.reload()
            }
        }
    }
    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let snippet = rows[row]
        let label = NSTextField(labelWithString: snippet.title + (snippet.hotkey.map { "    " + $0.displayString } ?? ""))
        if clipboard?.snippetHotkeyErrors[snippet.id] != nil { label.textColor = .systemRed }
        return label
    }
    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !reloading, saveButton.isEnabled, rows.indices.contains(table.selectedRow) else { return }
        let snippet = rows[table.selectedRow]
        editingID = snippet.id
        titleField.stringValue = snippet.title
        setEditorText(snippet.text)
        recorder.combo = snippet.hotkey
        errorLabel.stringValue = clipboard?.snippetHotkeyErrors[snippet.id] ?? ""
    }
}

@MainActor private final class ScreenshotSettingsView: NSView {
    init(settings: PultSettings) {
        super.init(frame: NSRect(x: 0, y: 0, width: 560, height: 460))
        let recorder = RecorderButton()
        recorder.combo = settings.screenshotHotkey
        recorder.onRecorded = { [weak recorder] combo in settings.screenshotHotkey = combo; if settings.screenshotHotkey != combo { NSSound.beep() }; recorder?.combo = settings.screenshotHotkey }
        recorder.bezelStyle = .rounded
        recorder.target = recorder
        recorder.action = #selector(RecorderButton.beginRecording)
        let grid = NSGridView(views: [[NSTextField(labelWithString: "Снимок области"), recorder]])
        grid.frame = NSRect(x: 22, y: 380, width: 490, height: 40)
        addSubview(grid)
        let help = NSTextField(wrappingLabelWithString: "Выделите область и добавьте пометки. Готово, Esc, ↩ или щелчок вне области копируют PNG. ⌃S сохраняет в ~/Screenshots и копирует. Требуется разрешение «Запись экрана». При установке выключите системное ⇧⌘6.")
        help.frame = NSRect(x: 22, y: 260, width: 510, height: 100)
        addSubview(help)
    }
    required init?(coder: NSCoder) { fatalError() }
}

@MainActor private final class LayoutSettingsView: NSView, NSTableViewDataSource, NSTableViewDelegate {
    private let settings: PultSettings
    private let table = NSTableView()
    private let automatic = NSButton(checkboxWithTitle: "Автопереключение раскладки", target: nil, action: nil)
    private var observer: NSObjectProtocol?
    init(settings: PultSettings) {
        self.settings = settings
        super.init(frame: .zero)
        automatic.state = settings.layoutAutoSwitch ? .on : .off
        automatic.target = self
        automatic.action = #selector(toggleAuto)
        let recorder = RecorderButton()
        recorder.combo = settings.layoutCaseHotkey
        recorder.bezelStyle = .rounded
        recorder.target = recorder
        recorder.action = #selector(RecorderButton.beginRecording)
        recorder.onRecorded = { [weak recorder] combo in settings.layoutCaseHotkey = combo; if settings.layoutCaseHotkey != combo { NSSound.beep() }; recorder?.combo = settings.layoutCaseHotkey }
        let shortcuts = NSGridView(views: [
            [NSTextField(labelWithString: "Отмена / конвертация слова или выделения"), NSTextField(labelWithString: "⌥")],
            [NSTextField(labelWithString: "Сменить регистр выделенного"), recorder]
        ])
        table.addTableColumn(NSTableColumn(identifier: NSUserInterfaceItemIdentifier("layout.bundle")))
        table.headerView = nil
        table.delegate = self
        table.dataSource = self
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        scroll.heightAnchor.constraint(equalToConstant: 180).isActive = true
        let buttons = NSStackView(views: [NSButton(title: "+", target: self, action: #selector(addApp(_:))), NSButton(title: "−", target: self, action: #selector(removeApp))])
        let stack = NSStackView(views: [automatic, shortcuts, NSTextField(labelWithString: "Без автоматики (ручные сочетания работают)"), scroll, buttons])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 16
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 20), stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -20), stack.topAnchor.constraint(equalTo: topAnchor, constant: 20), scroll.widthAnchor.constraint(equalTo: stack.widthAnchor)])
        observer = NotificationCenter.default.addObserver(forName: .pultSettingsDidChange, object: settings, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { guard let self else { return }; self.automatic.state = self.settings.layoutAutoSwitch ? .on : .off; self.table.reloadData() }
        }
    }
    required init?(coder: NSCoder) { fatalError() }
    deinit { if let observer { NotificationCenter.default.removeObserver(observer) } }
    @objc private func toggleAuto() { settings.layoutAutoSwitch = automatic.state == .on }
    @objc private func addApp(_ sender: NSButton) {
        let menu = NSMenu()
        menu.autoenablesItems = false
        for bundle in Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier)).sorted() {
            let item = NSMenuItem(title: bundle, action: #selector(selectApp(_:)), keyEquivalent: "")
            item.target = self
            item.isEnabled = !settings.layoutExcludedBundleIDs.contains(bundle)
            menu.addItem(item)
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.maxY), in: sender)
    }
    @objc private func selectApp(_ sender: NSMenuItem) { settings.layoutExcludedBundleIDs.append(sender.title) }
    @objc private func removeApp() {
        guard settings.layoutExcludedBundleIDs.indices.contains(table.selectedRow) else { return }
        settings.layoutExcludedBundleIDs.remove(at: table.selectedRow)
    }
    func numberOfRows(in tableView: NSTableView) -> Int { settings.layoutExcludedBundleIDs.count }
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? { NSTextField(labelWithString: settings.layoutExcludedBundleIDs[row]) }
}
