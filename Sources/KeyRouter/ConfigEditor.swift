import AppKit

/// A small built-in editor for config.json, so editing doesn't depend on which app macOS picks for .json files.
///
/// Plain text in a monospace font, with smart quotes, dashes and other substitutions off (they would break
/// JSON). The text is checked as you type with the same decoder KeyRouter uses to load it, and Save
/// (⌘S) only writes a valid config, then reloads it.
final class ConfigEditor: NSObject, NSWindowDelegate, NSTextViewDelegate {
    static let shared = ConfigEditor()

    private var window: NSWindow?
    private var textView: NSTextView!
    private var statusLabel: NSTextField!
    private var saveButton: NSButton!
    private var savedText = ""
    private var validateWork: DispatchWorkItem?

    /// Opens the editor (or brings it to the front) with the current file contents.
    func show() {
        if window == nil { build() }
        if !isDirty { loadFromDisk() }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        window?.makeFirstResponder(textView)
    }

    private var isDirty: Bool { window != nil && textView.string != savedText }

    // MARK: Building the window

    /// A menu-bar-only app has no main menu, and without one the standard editing shortcuts
    /// (⌘C, ⌘V, ⌘Z, ⌘A, ⌘F) never reach the text view. This menu is never shown, it only routes them.
    private func installEditMenu() {
        guard NSApp.mainMenu?.item(withTitle: "Edit") == nil else { return }
        let main = NSApp.mainMenu ?? NSMenu()
        let edit = NSMenu(title: "Edit")
        func add(_ title: String, _ action: Selector, _ key: String, _ mods: NSEvent.ModifierFlags = .command, tag: Int = 0) {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.keyEquivalentModifierMask = mods
            item.tag = tag
            edit.addItem(item)
        }
        add("Undo", Selector(("undo:")), "z")
        add("Redo", Selector(("redo:")), "z", [.command, .shift])
        add("Cut", #selector(NSText.cut(_:)), "x")
        add("Copy", #selector(NSText.copy(_:)), "c")
        add("Paste", #selector(NSText.paste(_:)), "v")
        add("Select All", #selector(NSText.selectAll(_:)), "a")
        add("Find", #selector(NSTextView.performFindPanelAction(_:)), "f", tag: Int(NSFindPanelAction.showFindPanel.rawValue))
        add("Find Next", #selector(NSTextView.performFindPanelAction(_:)), "g", tag: Int(NSFindPanelAction.next.rawValue))
        add("Close", #selector(NSWindow.performClose(_:)), "w")
        let item = NSMenuItem(title: "Edit", action: nil, keyEquivalent: "")
        item.submenu = edit
        main.addItem(item)
        NSApp.mainMenu = main
    }

    private func build() {
        installEditMenu()
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 620),
                         styleMask: [.titled, .closable, .resizable, .miniaturizable],
                         backing: .buffered, defer: false)
        w.title = "KeyRouter Config"
        w.minSize = NSSize(width: 480, height: 320)
        w.isReleasedWhenClosed = false
        w.delegate = self
        w.setFrameAutosaveName("KeyRouterConfigEditor")
        if w.frame.origin == .zero { w.center() }

        let scroll = NSTextView.scrollableTextView()
        textView = (scroll.documentView as! NSTextView)
        textView.delegate = self
        textView.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.usesFindBar = true
        textView.isIncrementalSearchingEnabled = true
        // Substitutions that would turn valid JSON into invalid JSON.
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.isGrammarCheckingEnabled = false
        textView.isAutomaticLinkDetectionEnabled = false
        textView.smartInsertDeleteEnabled = false
        textView.textContainerInset = NSSize(width: 8, height: 10)

        statusLabel = NSTextField(labelWithString: "")
        statusLabel.lineBreakMode = .byTruncatingTail
        statusLabel.maximumNumberOfLines = 2
        statusLabel.cell?.wraps = true
        statusLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        statusLabel.font = .systemFont(ofSize: 12)

        let guide = NSButton(title: "Key Guide", target: self, action: #selector(openGuide))
        let textEdit = NSButton(title: "Open in TextEdit", target: self, action: #selector(openTextEdit))
        let finder = NSButton(title: "Show in Finder", target: self, action: #selector(showInFinder))
        let revert = NSButton(title: "Revert", target: self, action: #selector(revert))
        saveButton = NSButton(title: "Save & Reload", target: self, action: #selector(save))
        saveButton.keyEquivalent = "s"
        saveButton.keyEquivalentModifierMask = .command
        saveButton.bezelColor = .controlAccentColor
        for b in [guide, textEdit, finder, revert, saveButton!] { b.bezelStyle = .rounded; b.controlSize = .regular }

        let buttons = NSStackView(views: [guide, textEdit, finder, NSView(), revert, saveButton])
        buttons.orientation = .horizontal
        buttons.spacing = 8
        buttons.setHuggingPriority(.defaultLow, for: .horizontal)

        let bottom = NSStackView(views: [statusLabel, buttons])
        bottom.orientation = .vertical
        bottom.alignment = .leading
        bottom.spacing = 8
        bottom.edgeInsets = NSEdgeInsets(top: 10, left: 14, bottom: 12, right: 14)
        buttons.widthAnchor.constraint(equalTo: bottom.widthAnchor, constant: -28).isActive = true
        statusLabel.widthAnchor.constraint(equalTo: bottom.widthAnchor, constant: -28).isActive = true

        let root = NSStackView(views: [scroll, bottom])
        root.orientation = .vertical
        root.spacing = 0
        root.distribution = .fill
        scroll.setContentHuggingPriority(.defaultLow, for: .vertical)
        bottom.setContentHuggingPriority(.required, for: .vertical)
        w.contentView = root
        window = w
    }

    // MARK: File

    private func loadFromDisk() {
        try? ConfigStore.ensureExists()
        let text = (try? String(contentsOf: ConfigStore.fileURL, encoding: .utf8)) ?? ""
        textView.string = text
        savedText = text
        textView.undoManager?.removeAllActions()
        validateNow()
    }

    @objc private func save() {
        let text = textView.string
        do {
            try ConfigStore.save(text)
        } catch {
            NSSound.beep()
            showStatus("Not saved: \((error as? LocalizedError)?.errorDescription ?? "\(error)")", ok: false)
            return
        }
        savedText = text
        HIDKeyboardRouter.shared.reloadConfig()
        if let problem = HIDKeyboardRouter.shared.configError {
            showStatus(problem, ok: false)
        } else {
            showStatus("Saved and reloaded.", ok: true)
        }
        updateTitle()
    }

    @objc private func revert() {
        guard isDirty else { return }
        loadFromDisk()
        showStatus("Reverted to the saved file.", ok: true)
    }

    @objc private func openTextEdit() {
        guard confirmLeavingUnsaved() else { return }
        ConfigStore.openInTextEdit()
    }

    @objc private func showInFinder() { ConfigStore.revealInFinder() }

    @objc private func openGuide() {
        if let url = URL(string: "https://smugzombie.github.io/KeyRouter/guide.html") { NSWorkspace.shared.open(url) }
    }

    // MARK: Validation

    func textDidChange(_ notification: Notification) {
        updateTitle()
        validateWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.validateNow() }
        validateWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
    }

    private func validateNow() {
        if let problem = ConfigStore.validate(textView.string) {
            showStatus(problem, ok: false)
            saveButton.isEnabled = false
        } else {
            showStatus(isDirty ? "Valid. Press ⌘S to save and reload." : "Valid and saved.", ok: true)
            saveButton.isEnabled = true
        }
        updateTitle()
    }

    private func showStatus(_ text: String, ok: Bool) {
        statusLabel.stringValue = (ok ? "✓ " : "✗ ") + text
        statusLabel.textColor = ok ? .secondaryLabelColor : .systemRed
    }

    private func updateTitle() {
        window?.isDocumentEdited = isDirty
        window?.title = isDirty ? "KeyRouter Config — Edited" : "KeyRouter Config"
    }

    // MARK: Closing

    func windowShouldClose(_ sender: NSWindow) -> Bool { confirmLeavingUnsaved() }

    /// Asks what to do with unsaved changes. Returns false to stay in the editor.
    private func confirmLeavingUnsaved() -> Bool {
        guard isDirty else { return true }
        let alert = NSAlert()
        alert.messageText = "Save changes to the config?"
        alert.informativeText = ConfigStore.validate(textView.string) == nil
            ? "Your changes will be lost if you don't save them."
            : "The config has an error, so it can't be saved yet. Discard your changes?"
        let canSave = ConfigStore.validate(textView.string) == nil
        var choices: [String] = []
        if canSave { alert.addButton(withTitle: "Save & Reload"); choices.append("save") }
        alert.addButton(withTitle: "Discard Changes"); choices.append("discard")
        alert.addButton(withTitle: "Cancel"); choices.append("cancel")
        let index = alert.runModal().rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
        switch choices.indices.contains(index) ? choices[index] : "cancel" {
        case "save":
            save()
            return !isDirty
        case "discard":
            loadFromDisk()
            return true
        default:
            return false
        }
    }
}
