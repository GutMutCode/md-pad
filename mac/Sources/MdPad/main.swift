import AppKit
import MdPadCore

// 왼쪽에 쓰면 오른쪽 미리보기에 바로 반영되는 창 하나.
final class AppDelegate: NSObject, NSApplicationDelegate, NSTextViewDelegate, NSWindowDelegate {
    static let vimKey = "VimMode"
    static let fontSizeKey = "FontSize"
    static let previewKey = "PreviewShown"
    static let previewFollowKey = "PreviewFollowsCaret"
    static let previewFollowTopKey = "PreviewFollowsAtTop"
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
    // 미리보기에 마지막으로 그린 글.
    var renderedText = ""
    var titleShowsNarrow = false
    let preview = PreviewView(frame: NSRect(x: 0, y: 0, width: 450, height: 600))
    lazy var findBar = FindBar(self)
    let picker = PickerPanel(frame: .zero)
    // 다음 키 안내.
    let keyHint = KeyHintPanel(frame: .zero)
    var keyHintTimer: Timer?
    var keyHintGroup: String?
    var keyHintAtTop = false
    var keyHintTop: NSLayoutConstraint!
    var keyHintBottom: NSLayoutConstraint!
    lazy var sidebarPane = SidebarPane(self)
    let mainSplit = NSSplitView()
    var renderTimer: Timer?
    var fontSize = AppDelegate.fontSizes.clamped(UserDefaults.standard.object(forKey: AppDelegate.fontSizeKey) as? Int ?? AppDelegate.defaultFontSize)
    var view: EditorView!
    var editor: EditorBuffer!
    let documents = DocumentList<OpenDocument>()
    var current: OpenDocument!
    // 문서 탭. 문서가 둘 이상일 때만 보인다.
    let tabs = NSStackView()
    var tabLabels: [String] = []
    var isZen = false
    var zenFullscreen = false
    var sidebarBeforeZen = false
    var previewShown = UserDefaults.standard.object(forKey: AppDelegate.previewKey) as? Bool ?? true
    var previewWidthBeforeHiding: CGFloat = 0
    var previewMenuItem: NSMenuItem!
    var previewFollows = UserDefaults.standard.object(forKey: AppDelegate.previewFollowKey) as? Bool ?? true
    // 켰을 때 커서 줄을 편집기에서와 같은 높이가 아니라 미리보기 맨 위에 둔다.
    var previewFollowsAtTop = UserDefaults.standard.bool(forKey: AppDelegate.previewFollowTopKey)
    var previewFollowOffMenuItem: NSMenuItem!
    var previewFollowSameMenuItem: NSMenuItem!
    var previewFollowTopMenuItem: NSMenuItem!
    // 편집기 왼쪽의 줄 번호 칸(LineNumbers).
    var lineNumbers: LineNumberRuler!
    var lineNumbersMenuItem: NSMenuItem?
    var relativeLineNumbersMenuItem: NSMenuItem?
    // 편집기 안의 글 모양(EditorLook). 둘 다 처음에는 켜져 있다.
    var scaleHeadings = UserDefaults.standard.object(forKey: AppDelegate.headingSizeKey) as? Bool ?? true
    var hideMarkup = UserDefaults.standard.object(forKey: AppDelegate.hideMarkupKey) as? Bool ?? true
    lazy var headingSizeMenuItem: NSMenuItem = {
        let item = NSMenuItem(title: "제목 크게", action: #selector(toggleHeadingSize), keyEquivalent: "")
        item.state = scaleHeadings ? .on : .off
        return item
    }()
    lazy var hideMarkupMenuItem: NSMenuItem = {
        let item = NSMenuItem(title: "꾸밈 기호 숨기기", action: #selector(toggleHideMarkup), keyEquivalent: "")
        item.state = hideMarkup ? .on : .off
        return item
    }()
    // 마지막으로 칠한 마크다운 자리. 커서 줄이 바뀔 때 글꼴만 다시 맞추려고 둔다.
    var lookSpans: [MarkdownHighlight.Span] = []
    var lookFonts: [EditorLook.Style: NSFont] = [:]
    var rawLine: NSRange?
    var previewDetached = UserDefaults.standard.object(forKey: AppDelegate.previewDetachedKey) as? Bool ?? false
    var previewWindow: NSWindow?
    var previewWindowMenuItem: NSMenuItem!
    // 마지막으로 저장한 작업 상태(SessionRestore).
    var savedSession: Session?
    // 색 테마(ThemeCommands).
    var themes: [Theme] = []
    var themeID = UserDefaults.standard.string(forKey: AppDelegate.themeKey) ?? Theme.defaultID
    var theme: Theme?
    let themeMenu = NSMenu(title: "테마")
    var appearanceObservation: NSKeyValueObservation?
    var sessionTimer: Timer?
    var restoringSession = false
    // 사용자가 창 닫기를 확인했는가. 확인 없이 꺼지면 다음 실행 때 복구할 수 있게 복사본을 남긴다.
    var closeConfirmed = false
    var pendingOpen: [URL] = []
    var focusObservation: NSKeyValueObservation?
    // 문서마다의 자동 복구 복사본.
    var recoveries: [ObjectIdentifier: RecoveryStore] = [:]
    var recoveryTimer: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        buildWindow()
        buildMenu()
        themes = Theme.loadAll(AppDelegate.themeFolder)
        buildThemeMenu()
        applyTheme()
        // 시스템 따라가기 중에 macOS의 밝음·어두움이 바뀌면 따라 바꾼다.
        appearanceObservation = NSApp.observe(\.effectiveAppearance) { [unowned self] _, _ in
            DispatchQueue.main.async { [self] in
                if themeID == Theme.systemID && resolveTheme()?.id != theme?.id { applyTheme() }
            }
        }

        // 찾기 창의 Ctrl+J, Ctrl+K는 입력칸의 편집 명령보다 먼저 받는다. : 명령 줄의 글자는 입력기보다 먼저 받는다.
        // 찾기 창 밖으로 포커스가 가면 찾기 창을 닫는다. 다른 프로그램으로 갔다 오는 것은 창 안의 포커스가 그대로라 닫지 않는다.
        // 포커스를 옮기는 동안에는 잠깐 창 자신이 포커스를 가지므로, 옮기기가 끝난 뒤에 본다.
        focusObservation = window.observe(\.firstResponder, options: [.new]) { [unowned self] window, _ in
            DispatchQueue.main.async { [self] in
                if picker.isOpen && !picker.holds(window.firstResponder) { picker.hide() }
            }
        }

        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [unowned self] event in
            picker.handleControlKey(event) || handleCommandLineKey(event) ? nil : event
        }
        updateTitle()

        if CommandLine.arguments.contains("--self-test") {
            for url in pendingOpen { open(url) }
            // 메인 큐의 블록 안에서는 미리보기의 응답(메인 큐로 온다)을 기다릴 수 없으므로 타이머로 시작한다.
            Timer.scheduledTimer(withTimeInterval: 0, repeats: false) { _ in exit(SelfTest(self).run() ? 0 : 1) }
            return
        }
        if !window.setFrameUsingName(AppDelegate.mainWindowFrameName) { window.center() }
        window.setFrameAutosaveName(AppDelegate.mainWindowFrameName)
        window.makeKeyAndOrderFront(nil)
        if previewDetached { setPreviewDetached(true) }

        // 지난번 상태를 연 다음, 파일을 두 번 눌러 켰으면 그 파일을 열어 앞에 둔다.
        restoreSession()
        for url in pendingOpen { open(url) }
        NSApp.activate(ignoringOtherApps: true)
        DispatchQueue.main.async { [self] in checkRecovery() }
    }

    func applicationWillTerminate(_ notification: Notification) {
        if !CommandLine.arguments.contains("--self-test") { saveSession() }
        finishRecovery()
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
        // 정하지 않으면 처음 창 높이보다 커지지 않아 긴 문서가 굴러가지 않는다.
        view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        // 편집기 뷰는 글 높이 그대로다. 창을 채우는 것과 마지막 줄 아래 빈 공간은 감싸는 뷰가 한다.
        view.minSize = .zero
        view.autoresizingMask = .width
        let first = makeDocument()
        current = first
        documents.use(first)
        layout.replaceTextStorage(store(first).storage)
        applyFontSize()

        editor = EditorBuffer(document: first.state)
        editor.display = self
        editor.onSwitch = { [unowned self] in show(storeOf: $0) }
        view.editor = editor
        layout.editor = editor
        editor.onHighlightChanged = { [unowned self] in applyHighlights() }
        editor.onVisibilityChanged = { [unowned self] in
            layout.refresh()
            lineNumbers?.refresh()
            // 접기는 제목을 바꾸지 않는다. 제목은 저장 여부를 보려고 글 전체를 비교하므로 큰 문서에서는 이것도 몇 ms 걸린다.
            if editor.isNarrowed != titleShowsNarrow { updateTitle() }
            // 접기는 글을 바꾸지 않으므로 미리보기를 다시 그리지 않는다. 구역만 보기는 미리보기도 그 구역만 보인다.
            if editor.text as String != renderedText { scheduleRender() }
        }
        view.onVimChanged = { [unowned self] in
            updateStatus()
            updateShownLine()
        }
        view.onMouseUp = { [unowned self] in updateShownLine() }
        view.onOptionKey = { [unowned self] in handleOptionKey($0) }
        view.onEscapeWithoutVim = { [unowned self] in
            guard isZen else { return false }
            exitZen()
            return true
        }
        setVim(UserDefaults.standard.object(forKey: AppDelegate.vimKey) as? Bool ?? true)
        preview.onJump = { [unowned self] line, end, before, after in
            let index = PreviewJump.caret(editor.text as String, line: line, end: end, before: before, after: after)
            // 따로 띄운 미리보기에서 눌렀으면 글 작성 창을 앞으로 가져온다.
            window.makeKeyAndOrderFront(nil)
            window.makeFirstResponder(view)
            goTo(index)
        }
        preview.onLink = { [unowned self] in
            view.vim?.recordJump()
            if let problem = linkProblem($0) {
                notice(problem)
            } else if !Links.isWebAddress($0) {
                window.makeKeyAndOrderFront(nil)
                window.makeFirstResponder(view)
            }
        }

        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 450, height: 600))
        scroll.documentView = EditorDocumentView(view)
        scroll.hasVerticalScroller = true
        scroll.contentView.postsBoundsChangedNotifications = true
        buildLineNumbers(scroll)
        status.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        status.textColor = .secondaryLabelColor
        status.translatesAutoresizingMaskIntoConstraints = false

        let split = mainSplit
        split.isVertical = true
        split.dividerStyle = .thin
        split.translatesAutoresizingMaskIntoConstraints = false
        sidebarPane.isHidden = true
        split.addArrangedSubview(sidebarPane)
        split.addArrangedSubview(scroll)
        split.addArrangedSubview(preview)
        preview.isHidden = !previewShown

        for label in [commandLabel] { label.font = .monospacedSystemFont(ofSize: 12, weight: .regular) }
        commandField.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        commandField.isBordered = false
        commandField.drawsBackground = false
        commandField.focusRingType = .none
        commandField.delegate = self
        commandRow.translatesAutoresizingMaskIntoConstraints = false
        commandRow.isHidden = true

        tabs.orientation = .horizontal
        tabs.spacing = 2
        tabs.edgeInsets = NSEdgeInsets(top: 4, left: 8, bottom: 4, right: 8)
        tabs.translatesAutoresizingMaskIntoConstraints = false
        tabs.isHidden = true
        let tabArea = NSStackView(views: [tabs, split])
        tabArea.orientation = .vertical
        tabArea.alignment = .leading
        tabArea.spacing = 0
        tabArea.translatesAutoresizingMaskIntoConstraints = false

        let content = NSView()
        content.addSubview(tabArea)
        content.addSubview(status)
        content.addSubview(commandRow)
        content.addSubview(findBar)
        content.addSubview(picker)
        content.addSubview(keyHint)
        keyHintTop = keyHint.topAnchor.constraint(equalTo: scroll.topAnchor, constant: 8)
        keyHintBottom = keyHint.bottomAnchor.constraint(equalTo: scroll.bottomAnchor, constant: -8)
        NSLayoutConstraint.activate([
            tabArea.topAnchor.constraint(equalTo: content.topAnchor),
            tabArea.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            tabArea.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            split.widthAnchor.constraint(equalTo: tabArea.widthAnchor),
            preview.widthAnchor.constraint(greaterThanOrEqualToConstant: 200),
            commandRow.centerYAnchor.constraint(equalTo: status.centerYAnchor),
            commandRow.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 12),
            commandRow.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -12),
            keyHint.leadingAnchor.constraint(equalTo: scroll.leadingAnchor, constant: 12),
            keyHint.trailingAnchor.constraint(lessThanOrEqualTo: scroll.trailingAnchor, constant: -12),
            keyHintBottom,
            picker.topAnchor.constraint(equalTo: scroll.topAnchor, constant: 12),
            picker.centerXAnchor.constraint(equalTo: scroll.centerXAnchor),
            picker.widthAnchor.constraint(equalTo: scroll.widthAnchor, multiplier: 0.9),
            findBar.topAnchor.constraint(equalTo: scroll.topAnchor, constant: 8),
            findBar.trailingAnchor.constraint(equalTo: scroll.trailingAnchor, constant: -20),
            status.topAnchor.constraint(equalTo: tabArea.bottomAnchor, constant: 4),
            status.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 12),
            status.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -4),
        ])
        window.contentView = content
        window.delegate = self
        window.makeFirstResponder(view)
        split.setPosition(window.frame.width / 2, ofDividerAt: 1)
    }

    // 앱과 함께 배포하는 글꼴(Maple Mono NF KR)이 있는 폴더. build.sh가 앱에 넣고, swift run에서는 저장소에서 읽는다.
    static var fontFolder: URL {
        Bundle.main.url(forResource: "fonts", withExtension: nil)
            ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../assets/fonts").standardized
    }

    // 앱 글꼴은 설치하지 않고 이 앱에서만 쓰도록 등록한다. 처음 글꼴을 찾을 때 한 번 한다.
    static let registeredFonts: Bool = {
        let files = (try? FileManager.default.contentsOfDirectory(at: fontFolder, includingPropertiesForKeys: nil)) ?? []
        let fonts = files.filter { $0.pathExtension.lowercased() == "ttf" }
        for font in fonts { CTFontManagerRegisterFontsForURL(font as CFURL, .process, nil) }
        return !fonts.isEmpty
    }()

    // 글 쓰는 곳의 글꼴. 영문, 한글, 아이콘은 앱에 넣은 Maple Mono NF KR로 나온다.
    // 한자는 KR에 없으므로 설치된 Maple Mono NF CN이 있으면 그것으로, 없으면 시스템 글꼴로 나온다.
    static func writingFont(_ points: Int) -> NSFont {
        _ = registeredFonts
        let size = CGFloat(points)
        let base = NSFont(name: "MapleMono-NF-KR-Regular", size: size)
            ?? NSFont(name: "Maple Mono NF CN", size: size)
            ?? .monospacedSystemFont(ofSize: size, weight: .regular)
        let cascade = ["Maple Mono NF CN", "Paperlogy 4", "Paperlogy", "Apple SD Gothic Neo"].map { NSFontDescriptor(name: $0, size: size) }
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
        func submenu(_ title: String, _ menu: NSMenu) -> NSMenuItem {
            let holder = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            holder.submenu = menu
            return holder
        }

        add("MdPad", [item("MdPad 종료", #selector(NSApplication.terminate(_:)), "q")])
        add("파일", [
            item("새로 만들기", #selector(newDocument), "n"),
            item("열기…", #selector(showOpenPanel), "o"),
            item("저장", #selector(saveDocument), "s"),
            item("다른 이름으로 저장…", #selector(saveDocumentAs), "s", [.command, .shift]),
            .separator(),
            item("문서 닫기", #selector(closeCurrentDocument), "w"),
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
        previewMenuItem = item("미리보기", #selector(togglePreview), "p", [.command, .option])
        previewMenuItem.state = previewShown ? .on : .off
        previewFollowOffMenuItem = item("따라가지 않기", #selector(previewFollowOff), "")
        previewFollowSameMenuItem = item("편집기와 같은 높이", #selector(previewFollowSame), "")
        previewFollowTopMenuItem = item("커서 줄을 맨 위에", #selector(previewFollowTop), "")
        updatePreviewFollowMenu()
        let previewFollowMenu = NSMenu(title: "미리보기가 커서 따라가기")
        for entry in [previewFollowOffMenuItem!, previewFollowSameMenuItem!, previewFollowTopMenuItem!] { previewFollowMenu.addItem(entry) }
        lineNumbersMenuItem = item("줄 번호", #selector(toggleLineNumbers), "")
        relativeLineNumbersMenuItem = item("상대 줄 번호", #selector(toggleRelativeLineNumbers), "")
        showLineNumbers(number: lineNumbers.number, relative: lineNumbers.relative)
        previewWindowMenuItem = item("미리보기를 따로 띄우기", #selector(togglePreviewWindow), "", [])
        previewWindowMenuItem.state = previewDetached ? .on : .off
        add("보기", [
            item("파일 사이드바", #selector(toggleSidebarPane), "e", [.command, .shift]),
            item("구역만 보기", #selector(toggleNarrow), "n", [.command, .shift]),
            previewMenuItem,
            submenu("미리보기가 커서 따라가기", previewFollowMenu),
            previewWindowMenuItem,
            submenu("테마", themeMenu),
            item("테마 고르기…", #selector(pickTheme), ""),
            item("Vim 모드", #selector(toggleVim), ""),
            lineNumbersMenuItem!,
            relativeLineNumbersMenuItem!,
            headingSizeMenuItem,
            hideMarkupMenuItem,
            .separator(),
            item("이 구역 접기·펴기 (Tab)", #selector(toggleFoldCommand), ""),
            item("문서 전체 접기·펴기 (⇧Tab)", #selector(cycleFoldsCommand), ""),
            item("집중 모드", #selector(zenMenu), "\r", [.command, .control]),
            // macOS의 전체 화면 키 ⌃⌘F. macOS 15는 이것을 fn F(지구본 F)로 바꿔 보여 준다.
            item("전체 화면 집중 모드", #selector(zenFullscreenMenu), "f", [.command, .control]),
            .separator(),
            item("다음 문서", #selector(nextDocument), "\t", .control),
            item("이전 문서", #selector(previousDocument), "\t", [.control, .shift]),
            item("문서 목록…", #selector(pickDocument), "b", [.command, .shift]),
            .separator(),
            item("글자 크게", #selector(increaseFontSize), "="),
            item("글자 작게", #selector(decreaseFontSize), "-"),
            item("기본 글자 크기", #selector(resetFontSize), "0"),
        ])
        add("도움말", [
            item("단축키 찾기…", #selector(keySearch), String(UnicodeScalar(NSF1FunctionKey)!), []),
            item("명령 찾기…", #selector(keySearch), "p", [.command, .shift]),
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
        updateKeyHint()
        guard let vim = view.vim else {
            status.stringValue = ""
            return
        }
        status.stringValue = ["-- \(vim.modeLabel) --", vim.pendingKeys, vim.message]
            .filter { !$0.isEmpty }
            .joined(separator: "   ")
    }

    func updateTitle() {
        guard let current else { return }
        let failed = recoveryFailed ? " [자동 복구 저장 실패]" : ""
        titleShowsNarrow = editor.isNarrowed
        window.title = current.name + (editor.isNarrowed ? " [구역만 보기]" : "") + failed
        window.representedURL = current.path
        window.isDocumentEdited = current.isDirty
        previewWindow?.title = "미리보기 — " + current.name
        updateTabs()
    }

    // 문서마다 실행 취소 기록이 따로다.
    func undoManager(for view: NSTextView) -> UndoManager? {
        store(current).undoManager
    }

    func textDidChange(_ notification: Notification) {
        updateTitle()
        scheduleRecoveryCopy()
        scheduleRender()
        if findBar.isOpen { findBar.update(jumpFromOrigin: false) } else if editor.highlight != nil { applyHighlights() }
        applySyntax()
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
            let color = isCurrent ? self.color("searchCurrent", NSColor.systemOrange.withAlphaComponent(0.7)) : self.color("search", NSColor.systemYellow.withAlphaComponent(0.45))
            layout.addTemporaryAttribute(.backgroundColor, value: color, forCharacterRange: range)
        }
    }

    // MARK: 미리보기

    // 커서가 움직일 때만 따라간다. 미리보기나 편집기를 굴려서 읽는 동안에는 끌어오지 않는다.
    func textViewDidChangeSelection(_ notification: Notification) {
        // 마우스로 옮긴 커서나 고른 글을 Vim이 따라간다.
        if let vim = view.vim, !view.isProcessingKey { vim.syncFromEditor() }
        followCaret()
        lineNumbers?.caretMoved()
        updateShownLine()
        scheduleSessionSave()
    }

    func scheduleRender() {
        renderTimer?.invalidate()
        renderTimer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: false) { [weak self] _ in self?.renderPreview() }
    }

    func renderPreview() {
        renderTimer?.invalidate()
        // 꺼 둔 미리보기는 그리지 않는다. 켤 때 다시 그린다.
        if preview.isHidden { return }
        // 미리보기 글자는 편집기보다 1 크게 둔다.
        renderedText = editor.text as String
        preview.render(renderedText, fontSize: fontSize + 1)
        followCaret()
    }

    func followCaret() {
        guard previewFollows else { return }
        let text = editor.text
        let caret = editor.selectionStart
        let spans = Outline.lineSpans(text)
        let (line, column) = Outline.locate(text, caret)
        // 줄 끝도 그 줄 안이다. 1에 닿으면 다음 줄의 시작과 같아져 미리보기가 다음 블록으로 넘어간다.
        let along = Double(column) / Double(spans[line].end - spans[line].start + 1)

        // 맨 위에 두는 방식이면 0, 아니면 편집기에서 커서가 있는 높이다.
        var height = 0.0
        if !previewFollowsAtTop, let scroll = view.enclosingScrollView, scroll.contentView.bounds.height > 0, layout.numberOfGlyphs > 0 {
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
        let foreground = color("foreground", .textColor)
        view.typingAttributes = [.font: font, .foregroundColor: foreground, .paragraphStyle: style]
        for document in documents.items {
            let storage = store(document).storage
            if storage.length > 0 { storage.addAttributes([.font: font, .foregroundColor: foreground, .paragraphStyle: style], range: NSRange(location: 0, length: storage.length)) }
        }
        lineNumbers?.refresh()
        applyLookFonts()
    }

    @objc func increaseFontSize() { setFontSize(fontSize + 1) }
    @objc func decreaseFontSize() { setFontSize(fontSize - 1) }
    @objc func resetFontSize() { setFontSize(AppDelegate.defaultFontSize) }

    // MARK: 파일

    func application(_ sender: NSApplication, openFile filename: String) -> Bool {
        let url = URL(fileURLWithPath: filename)
        if view == nil { pendingOpen.append(url) } else { open(url) }
        return true
    }

    func show(_ message: String) {
        let alert = NSAlert()
        alert.messageText = message
        alert.runModal()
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
delegate.pendingOpen = CommandLine.arguments.dropFirst().filter { !$0.hasPrefix("-") }.map { URL(fileURLWithPath: $0) }
app.run()
