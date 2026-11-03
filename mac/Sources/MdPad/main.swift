import AppKit
import MdPadCore

// 왼쪽에 쓰면 오른쪽 미리보기에 바로 반영되는 창 하나. 탭, 사이드바는 아직 없다.
final class AppDelegate: NSObject, NSApplicationDelegate, NSTextViewDelegate, NSWindowDelegate {
    static let vimKey = "VimMode"
    static let fontSizeKey = "FontSize"
    static let defaultFontSize = 15
    static let fontSizes = 8...48

    // 미리보기의 줄은 편집기보다 높으므로, 커서가 편집기 맨 아래에 있어도 그 줄이 화면 밖으로 밀리지 않게 이 높이까지만 맞춘다.
    static let maxFollowHeight = 0.85

    let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 900, height: 640),
        styleMask: [.titled, .closable, .miniaturizable, .resizable],
        backing: .buffered,
        defer: false
    )
    let status = NSTextField(labelWithString: "")
    // Vim의 : / ? 명령 줄. 상태 표시줄 자리에 열린다.
    let commandLabel = NSTextField(labelWithString: ":")
    let commandField = NSTextField()
    lazy var commandRow = NSStackView(views: [commandLabel, commandField])
    var commandPrompt: Character = ":"
    let layout = HidingLayoutManager()
    let preview = PreviewView(frame: NSRect(x: 0, y: 0, width: 450, height: 600))
    lazy var findBar = FindBar(self)
    let picker = PickerPanel(frame: .zero)
    var renderTimer: Timer?
    var fontSize = AppDelegate.fontSizes.clamped(UserDefaults.standard.object(forKey: AppDelegate.fontSizeKey) as? Int ?? AppDelegate.defaultFontSize)
    var view: EditorView!
    var editor: EditorBuffer!
    var path: URL? {
        didSet { preview.folder = path?.deletingLastPathComponent() }
    }
    var pendingOpen: URL?

    func applicationDidFinishLaunching(_ notification: Notification) {
        buildWindow()
        buildMenu()

        // 찾기 창의 Ctrl+J, Ctrl+K는 입력칸의 편집 명령보다 먼저 받는다.
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [unowned self] event in
            picker.handleControlKey(event) ? nil : event
        }
        if let pendingOpen { open(pendingOpen) } else { updateTitle() }

        if CommandLine.arguments.contains("--self-test") {
            // 메인 큐의 블록 안에서는 미리보기의 응답(메인 큐로 온다)을 기다릴 수 없으므로 타이머로 시작한다.
            Timer.scheduledTimer(withTimeInterval: 0, repeats: false) { _ in exit(SelfTest(self).run() ? 0 : 1) }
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
        applyFontSize()

        editor = EditorBuffer(store: TextViewStore(view))
        editor.display = self
        view.editor = editor
        layout.editor = editor
        editor.onHighlightChanged = { [unowned self] in applyHighlights() }
        editor.onVisibilityChanged = { [unowned self] in
            layout.refresh()
            updateTitle()
            scheduleRender()
        }
        view.onVimChanged = { [unowned self] in updateStatus() }
        view.onOptionKey = { [unowned self] in handleOptionKey($0) }
        setVim(UserDefaults.standard.object(forKey: AppDelegate.vimKey) as? Bool ?? true)
        preview.onLink = { [unowned self] in
            view.vim?.recordJump()
            if let problem = linkProblem($0) { notice(problem) } else if !Links.isWebAddress($0) { window.makeFirstResponder(view) }
        }

        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 450, height: 600))
        scroll.documentView = view
        scroll.hasVerticalScroller = true
        scroll.contentView.postsBoundsChangedNotifications = true
        status.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        status.textColor = .secondaryLabelColor
        status.translatesAutoresizingMaskIntoConstraints = false

        let split = NSSplitView()
        split.isVertical = true
        split.dividerStyle = .thin
        split.translatesAutoresizingMaskIntoConstraints = false
        split.addArrangedSubview(scroll)
        split.addArrangedSubview(preview)

        for label in [commandLabel] { label.font = .monospacedSystemFont(ofSize: 12, weight: .regular) }
        commandField.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        commandField.isBordered = false
        commandField.drawsBackground = false
        commandField.focusRingType = .none
        commandField.delegate = self
        commandRow.translatesAutoresizingMaskIntoConstraints = false
        commandRow.isHidden = true

        let content = NSView()
        content.addSubview(split)
        content.addSubview(status)
        content.addSubview(commandRow)
        content.addSubview(findBar)
        content.addSubview(picker)
        NSLayoutConstraint.activate([
            split.topAnchor.constraint(equalTo: content.topAnchor),
            split.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            split.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            preview.widthAnchor.constraint(greaterThanOrEqualToConstant: 200),
            commandRow.centerYAnchor.constraint(equalTo: status.centerYAnchor),
            commandRow.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 12),
            commandRow.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -12),
            picker.topAnchor.constraint(equalTo: scroll.topAnchor, constant: 12),
            picker.centerXAnchor.constraint(equalTo: scroll.centerXAnchor),
            picker.widthAnchor.constraint(equalTo: scroll.widthAnchor, multiplier: 0.9),
            findBar.topAnchor.constraint(equalTo: scroll.topAnchor, constant: 8),
            findBar.trailingAnchor.constraint(equalTo: scroll.trailingAnchor, constant: -20),
            status.topAnchor.constraint(equalTo: split.bottomAnchor, constant: 4),
            status.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 12),
            status.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -4),
        ])
        window.contentView = content
        window.delegate = self
        window.makeFirstResponder(view)
        split.setPosition(window.frame.width / 2, ofDividerAt: 0)
    }

    // 영문은 Maple Mono, 한글은 Paperlogy. 없으면 시스템 글꼴로 넘어간다.
    static func writingFont(_ points: Int) -> NSFont {
        let size = CGFloat(points)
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
        add("서식", formatMenuItems(item) + [.separator(), item("링크 넣기…", #selector(insertLink), "k")])
        add("찾기", [
            item("문서에서 찾기", #selector(find), "f"),
            item("찾아 바꾸기", #selector(findReplace), "f", [.command, .option]),
            item("다음 찾기", #selector(findNext), "g"),
            item("이전 찾기", #selector(findPrevious), "g", [.command, .shift]),
            .separator(),
        ] + finderMenuItems(item))
        add("보기", [
            item("구역만 보기", #selector(toggleNarrow), "n", [.command, .shift]),
            item("Vim 모드", #selector(toggleVim), ""),
            .separator(),
            item("글자 크게", #selector(increaseFontSize), "="),
            item("글자 작게", #selector(decreaseFontSize), "-"),
            item("기본 글자 크기", #selector(resetFontSize), "0"),
        ])
        NSApp.mainMenu = main
    }

    func setVim(_ on: Bool) {
        if on {
            let vim = VimMode(editor, host: self)
            vim.onChanged = { [unowned self] in updateStatus() }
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
        status.stringValue = ["-- \(vim.modeLabel) --", vim.pendingKeys, vim.message]
            .filter { !$0.isEmpty }
            .joined(separator: "   ")
    }

    func updateTitle() {
        window.title = (path?.lastPathComponent ?? "제목 없음") + (editor.isNarrowed ? " [구역만 보기]" : "")
        window.representedURL = path
    }

    func textDidChange(_ notification: Notification) {
        window.isDocumentEdited = true
        scheduleRender()
        if findBar.isOpen { findBar.update(jumpFromOrigin: false) } else if editor.highlight != nil { applyHighlights() }
    }

    // MARK: 찾기

    @objc func find() { findBar.open(replace: false) }
    @objc func findReplace() { findBar.open(replace: true) }

    @objc func findNext() {
        if findBar.isOpen || !findBar.query.isEmpty { findBar.isHidden = false; findBar.step(forward: true) }
    }

    @objc func findPrevious() {
        if findBar.isOpen || !findBar.query.isEmpty { findBar.isHidden = false; findBar.step(forward: false) }
    }

    // 찾은 곳을 편집기 배경에 표시한다. 글에는 넣지 않는다.
    func applyHighlights() {
        guard let storage = view.textStorage else { return }
        let all = NSRange(location: 0, length: storage.length)
        layout.removeTemporaryAttribute(.backgroundColor, forCharacterRange: all)
        for (range, isCurrent) in editor.highlightRanges() where NSMaxRange(range) <= storage.length {
            let color = isCurrent ? NSColor.systemOrange.withAlphaComponent(0.7) : NSColor.systemYellow.withAlphaComponent(0.45)
            layout.addTemporaryAttribute(.backgroundColor, value: color, forCharacterRange: range)
        }
    }

    // MARK: 미리보기

    // 커서가 움직일 때만 따라간다. 미리보기나 편집기를 굴려서 읽는 동안에는 끌어오지 않는다.
    func textViewDidChangeSelection(_ notification: Notification) {
        // 마우스로 옮긴 커서나 고른 글을 Vim이 따라간다.
        if let vim = view.vim, !view.isProcessingKey { vim.syncFromEditor() }
        followCaret()
    }

    func scheduleRender() {
        renderTimer?.invalidate()
        renderTimer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: false) { [weak self] _ in self?.renderPreview() }
    }

    func renderPreview() {
        renderTimer?.invalidate()
        // 미리보기 글자는 편집기보다 1 크게 둔다.
        preview.render(editor.text as String, fontSize: fontSize + 1)
        followCaret()
    }

    func followCaret() {
        let text = editor.text
        let caret = editor.selectionStart
        let spans = Outline.lineSpans(text)
        let (line, column) = Outline.locate(text, caret)
        // 줄 끝도 그 줄 안이다. 1에 닿으면 다음 줄의 시작과 같아져 미리보기가 다음 블록으로 넘어간다.
        let along = Double(column) / Double(spans[line].end - spans[line].start + 1)

        var height = 0.0
        if let scroll = view.enclosingScrollView, scroll.contentView.bounds.height > 0, layout.numberOfGlyphs > 0 {
            let glyph = layout.glyphIndexForCharacter(at: min(caret + editor.base, max(layout.numberOfGlyphs - 1, 0)))
            let top = layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).minY + view.textContainerOrigin.y
            height = min(max((top - scroll.contentView.bounds.minY) / scroll.contentView.bounds.height, 0), AppDelegate.maxFollowHeight)
        }
        preview.follow(line: Double(line) + along, lines: Double(spans.count), height: height)
    }

    // 링크를 따라간다. 웹 주소는 기본 브라우저로, 파일은 이 창에서, #제목은 그 제목으로 간다. 따라가지 못한 이유를 돌려준다.
    func linkProblem(_ target: String) -> String? {
        if Links.isWebAddress(target) {
            if let url = URL(string: target) { NSWorkspace.shared.open(url) }
            return nil
        }

        let (file, anchor) = Links.splitTarget(target)
        if !file.isEmpty {
            guard let path else { return "문서를 저장해야 상대 경로 링크를 따라갈 수 있습니다." }
            let folder = path.deletingLastPathComponent()
            guard let found = Links.resolveFile(file, documentFolder: folder, projectRoot: Links.projectRoot(folder)) else {
                return "파일을 찾을 수 없습니다: \(file)"
            }
            if let problem = openPath(found.path) { return problem }
        }
        if let anchor, !anchor.isEmpty {
            let text = editor.text
            guard let line = Links.headingLine(text, anchor: anchor) else { return "제목을 찾을 수 없습니다: \(anchor)" }
            goTo(Outline.lineSpans(text)[line].start, record: false)
        }
        return nil
    }

    // 문서의 한 곳으로 간다. 접혀 있으면 펴고, Vim이면 Ctrl+O로 돌아올 수 있다.
    func goTo(_ index: Int, record: Bool = true) {
        if let vim = view.vim {
            vim.jumpTo(index, record: record)
            return
        }
        editor.folds.reveal(index)
        editor.select(index)
        editor.scrollIntoView(index)
    }

    // 상태 표시줄에 잠시 알린다.
    func notice(_ message: String) {
        status.stringValue = message
    }

    // MARK: 글자 크기

    // 편집기와 미리보기를 함께 바꾸고, 다음 실행에도 크기를 기억한다.
    func setFontSize(_ size: Int) {
        fontSize = AppDelegate.fontSizes.clamped(size)
        UserDefaults.standard.set(fontSize, forKey: AppDelegate.fontSizeKey)
        applyFontSize()
        renderPreview()
    }

    func applyFontSize() {
        let font = AppDelegate.writingFont(fontSize)
        let style = NSMutableParagraphStyle()
        style.lineHeightMultiple = 1.2
        view.font = font
        view.typingAttributes = [.font: font, .foregroundColor: NSColor.textColor, .paragraphStyle: style]
        if let storage = view.textStorage, storage.length > 0 {
            storage.addAttributes([.font: font, .paragraphStyle: style], range: NSRange(location: 0, length: storage.length))
        }
    }

    @objc func increaseFontSize() { setFontSize(fontSize + 1) }
    @objc func decreaseFontSize() { setFontSize(fontSize - 1) }
    @objc func resetFontSize() { setFontSize(AppDelegate.defaultFontSize) }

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
        guard let text = TextFile.decode(data) else {
            show("UTF-8 텍스트 파일이 아니라 열지 않았습니다.\n\(url.path)")
            return
        }
        path = url
        load(text)
        updateTitle()
        AppDelegate.recentFiles.add(url.path)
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
        renderPreview()
    }

    func show(_ message: String) {
        let alert = NSAlert()
        alert.messageText = message
        alert.runModal()
    }

    @objc func newDocument() {
        guard confirmDiscard() else { return }
        path = nil
        load("")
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

extension ClosedRange where Bound == Int {
    func clamped(_ value: Int) -> Int {
        Swift.min(Swift.max(value, lowerBound), upperBound)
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
