import AppKit
import MdPadCore

// 창 하나로 된 최소 앱. 미리보기, 탭, 사이드바는 아직 없다.
final class AppDelegate: NSObject, NSApplicationDelegate, NSTextViewDelegate, NSWindowDelegate {
    static let vimKey = "VimMode"

    let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 900, height: 640),
        styleMask: [.titled, .closable, .miniaturizable, .resizable],
        backing: .buffered,
        defer: false
    )
    let status = NSTextField(labelWithString: "")
    let layout = HidingLayoutManager()
    var view: EditorView!
    var editor: EditorBuffer!
    var path: URL?
    var pendingOpen: URL?

    func applicationDidFinishLaunching(_ notification: Notification) {
        buildWindow()
        buildMenu()
        if let pendingOpen { open(pendingOpen) } else { updateTitle() }

        if CommandLine.arguments.contains("--self-test") {
            DispatchQueue.main.async { exit(SelfTest(self).run() ? 0 : 1) }
            return
        }
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func buildWindow() {
        let storage = NSTextStorage()
        let container = NSTextContainer(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        storage.addLayoutManager(layout)
        layout.addTextContainer(container)

        view = EditorView(frame: NSRect(x: 0, y: 0, width: 900, height: 600), textContainer: container)
        view.delegate = self
        view.allowsUndo = true
        view.isRichText = false
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.isAutomaticSpellingCorrectionEnabled = false
        view.textContainerInset = NSSize(width: 12, height: 12)
        view.isVerticallyResizable = true
        view.autoresizingMask = .width
        view.font = AppDelegate.writingFont()
        view.typingAttributes = [
            .font: AppDelegate.writingFont(),
            .foregroundColor: NSColor.textColor,
            .paragraphStyle: { () -> NSParagraphStyle in
                let style = NSMutableParagraphStyle()
                style.lineHeightMultiple = 1.2
                return style
            }(),
        ]

        editor = EditorBuffer(store: TextViewStore(view))
        view.editor = editor
        layout.editor = editor
        editor.onVisibilityChanged = { [unowned self] in layout.refresh() }
        view.onVimChanged = { [unowned self] in updateStatus() }
        setVim(UserDefaults.standard.object(forKey: AppDelegate.vimKey) as? Bool ?? true)

        let scroll = NSScrollView()
        scroll.documentView = view
        scroll.hasVerticalScroller = true
        scroll.translatesAutoresizingMaskIntoConstraints = false
        status.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        status.textColor = .secondaryLabelColor
        status.translatesAutoresizingMaskIntoConstraints = false

        let content = NSView()
        content.addSubview(scroll)
        content.addSubview(status)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: content.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            status.topAnchor.constraint(equalTo: scroll.bottomAnchor, constant: 4),
            status.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 12),
            status.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -4),
        ])
        window.contentView = content
        window.delegate = self
        window.makeFirstResponder(view)
    }

    // 영문은 Maple Mono, 한글은 Paperlogy. 없으면 시스템 글꼴로 넘어간다.
    static func writingFont() -> NSFont {
        let size: CGFloat = 15
        let base = NSFont(name: "Maple Mono NF CN", size: size) ?? .monospacedSystemFont(ofSize: size, weight: .regular)
        let cascade = ["Paperlogy 4", "Paperlogy", "Apple SD Gothic Neo"].map { NSFontDescriptor(name: $0, size: size) }
        return NSFont(descriptor: base.fontDescriptor.addingAttributes([.cascadeList: cascade]), size: size) ?? base
    }

    func buildMenu() {
        let main = NSMenu()

        func add(_ title: String, _ items: [NSMenuItem]) {
            let holder = NSMenuItem()
            let menu = NSMenu(title: title)
            items.forEach(menu.addItem)
            holder.submenu = menu
            main.addItem(holder)
        }
        func item(_ title: String, _ action: Selector, _ key: String, _ flags: NSEvent.ModifierFlags = .command) -> NSMenuItem {
            let made = NSMenuItem(title: title, action: action, keyEquivalent: key)
            made.keyEquivalentModifierMask = flags
            return made
        }

        add("MdPad", [item("MdPad 종료", #selector(NSApplication.terminate(_:)), "q")])
        add("파일", [
            item("새로 만들기", #selector(newDocument), "n"),
            item("열기…", #selector(openDocument), "o"),
            item("저장", #selector(saveDocument), "s"),
            item("다른 이름으로 저장…", #selector(saveDocumentAs), "s", [.command, .shift]),
        ])
        add("편집", [
            item("실행 취소", Selector(("undo:")), "z"),
            item("다시 실행", Selector(("redo:")), "z", [.command, .shift]),
            .separator(),
            item("잘라내기", #selector(NSText.cut(_:)), "x"),
            item("복사", #selector(NSText.copy(_:)), "c"),
            item("붙여넣기", #selector(NSText.paste(_:)), "v"),
            item("전체 선택", #selector(NSText.selectAll(_:)), "a"),
        ])
        add("보기", [
            item("구역만 보기", #selector(toggleNarrow), "n", [.command, .shift]),
            item("Vim 모드", #selector(toggleVim), ""),
        ])
        NSApp.mainMenu = main
    }

    func setVim(_ on: Bool) {
        if on {
            let vim = VimMode(editor)
            vim.readClipboard = { NSPasteboard.general.string(forType: .string) }
            vim.writeClipboard = {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString($0, forType: .string)
            }
            view.vim = vim
            vim.enterNormal()
        } else {
            view.vim = nil
        }
        UserDefaults.standard.set(on, forKey: AppDelegate.vimKey)
        view.needsDisplay = true
        updateStatus()
    }

    @objc func toggleVim() {
        setVim(view.vim == nil)
    }

    @objc func toggleNarrow() {
        if editor.isNarrowed {
            editor.widen()
            return
        }
        let text = editor.text
        guard let section = Outline.sectionLines(text, Outline.locate(text, editor.selectionStart).line, includeTrailingBlanks: false) else { return }
        let spans = Outline.lineSpans(text)
        editor.narrow(spans[section.first].start, spans[section.last].end)
    }

    func updateStatus() {
        guard let vim = view.vim else {
            status.stringValue = ""
            return
        }
        let mode = vim.state == .insert ? "-- INSERT --" : "-- NORMAL --"
        status.stringValue = [mode, vim.pending.replacingOccurrences(of: " ", with: "Space "), vim.message]
            .filter { !$0.isEmpty }
            .joined(separator: "   ")
    }

    func updateTitle() {
        window.title = (path?.lastPathComponent ?? "제목 없음") + (editor.isNarrowed ? " [구역만 보기]" : "")
        window.representedURL = path
    }

    func textDidChange(_ notification: Notification) {
        window.isDocumentEdited = true
    }

    // MARK: 파일

    func application(_ sender: NSApplication, openFile filename: String) -> Bool {
        let url = URL(fileURLWithPath: filename)
        if view == nil { pendingOpen = url } else { open(url) }
        return true
    }

    func open(_ url: URL) {
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            show("파일을 열 수 없습니다. \(error.localizedDescription)")
            return
        }
        // UTF-8 텍스트가 아닌 파일은 저장할 때 원본이 망가지므로 열지 않는다.
        guard let text = String(data: data, encoding: .utf8) else {
            show("UTF-8 텍스트 파일이 아니라 열지 않았습니다.\n\(url.path)")
            return
        }
        load(text)
        path = url
        updateTitle()
    }

    func load(_ text: String) {
        editor.widen()
        editor.folds.openAll()
        view.textStorage?.setAttributedString(NSAttributedString(string: text, attributes: view.typingAttributes))
        view.undoManager?.removeAllActions()
        editor.select(0)
        view.vim?.enterNormal()
        window.isDocumentEdited = false
        layout.refresh()
    }

    func show(_ message: String) {
        let alert = NSAlert()
        alert.messageText = message
        alert.runModal()
    }

    @objc func newDocument() {
        guard confirmDiscard() else { return }
        load("")
        path = nil
        updateTitle()
    }

    @objc func openDocument() {
        guard confirmDiscard() else { return }
        let panel = NSOpenPanel()
        if panel.runModal() == .OK, let url = panel.url { open(url) }
    }

    @objc func saveDocument() {
        _ = save()
    }

    @objc func saveDocumentAs() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = path?.lastPathComponent ?? "제목 없음.md"
        if panel.runModal() == .OK, let url = panel.url {
            path = url
            _ = save()
            updateTitle()
        }
    }

    // 접기와 구역만 보기는 화면에서 숨길 뿐이라 항상 문서 전체를 저장한다. 줄바꿈 방식도 그대로다.
    func save() -> Bool {
        guard let path else {
            saveDocumentAs()
            return self.path != nil && !window.isDocumentEdited
        }
        do {
            try Data((editor.store.text as String).utf8).write(to: path, options: .atomic)
            window.isDocumentEdited = false
            return true
        } catch {
            show("저장하지 못했습니다.\n\(error.localizedDescription)")
            return false
        }
    }

    func confirmDiscard() -> Bool {
        guard window.isDocumentEdited else { return true }

        let alert = NSAlert()
        alert.messageText = "저장하지 않은 변경이 있습니다."
        alert.addButton(withTitle: "저장")
        alert.addButton(withTitle: "취소")
        alert.addButton(withTitle: "저장 안 함")
        switch alert.runModal() {
        case .alertFirstButtonReturn: return save()
        case .alertSecondButtonReturn: return false
        default: return true
        }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        confirmDiscard()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
if let file = CommandLine.arguments.dropFirst().first(where: { !$0.hasPrefix("-") }) {
    delegate.pendingOpen = URL(fileURLWithPath: file)
}
app.run()
