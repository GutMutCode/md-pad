import AppKit
import MdPadCore

// 마크다운 글을 쓰는 창 하나. 미리보기 칸은 따로 없고, 편집기 안에서 글 모양을 보여 준다(EditorLook).
final class AppDelegate: NSObject, NSApplicationDelegate, NSTextViewDelegate, NSWindowDelegate {
    static let vimKey = "VimMode"
    static let fontSizeKey = "FontSize"
    static let defaultFontSize = 15
    static let fontSizes = 8...48

    let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 900, height: 640),
        styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
        backing: .buffered,
        defer: false
    )
    let status = NSTextField(labelWithString: "")
    // 제목 표시줄 자리. 제목 표시줄은 투명하고 이름이 없어서, 이 띠의 색이 창 맨 위까지 보인다.
    let titleStrip = NSBox()
    // 지금 문서의 이름. 제목 표시줄에 이름이 없으므로 상태 표시줄 오른쪽에 보여 준다.
    let fileLabel = NSTextField(labelWithString: "")
    // Vim의 : / ? 명령 줄. 상태 표시줄 자리에 열린다.
    let commandLabel = NSTextField(labelWithString: ":")
    let commandField = NSTextField()
    lazy var commandRow = NSStackView(views: [commandLabel, commandField])
    var commandPrompt: Character = ":"
    var titleShowsNarrow = false
    lazy var findBar = FindBar(self)
    let dashboard = DashboardView(frame: .zero)
    let picker = PickerPanel(frame: .zero)
    // 다음 키 안내.
    let keyHint = KeyHintPanel(frame: .zero)
    var keyHintTimer: Timer?
    var keyHintGroup: String?
    var keyHintAtTop = false
    var keyHintTop: NSLayoutConstraint!
    var keyHintBottom: NSLayoutConstraint!
    lazy var sidebarPane = SidebarPane(self)
    lazy var mainSplit = SidebarSplitView(sidebar: sidebarPane, content: paneHost)
    // 글쓰기 규칙 사이드 패널(RulesPanel).
    let rulesPanel = RulesPanelView(frame: .zero)
    let rulesDivider = NSBox()
    var fontSize = AppDelegate.fontSizes.clamped(UserDefaults.standard.object(forKey: AppDelegate.fontSizeKey) as? Int ?? AppDelegate.defaultFontSize)
    // 편집 칸(EditorPane). 편집 명령은 모두 지금 칸(focused)의 편집기와 문서를 쓴다.
    var panes: [EditorPane] = []
    var focused: EditorPane!
    var previousPane: EditorPane?
    // 칸들을 놓는 자리. 칸을 나누면 NSSplitView가 그 안에 들어간다.
    let paneHost = NSView()
    var view: EditorView! { focused?.view }
    var editor: EditorBuffer! { focused?.editor }
    var layout: HidingLayoutManager { focused.layout }
    let documents = DocumentList<OpenDocument>()
    var current: OpenDocument! {
        get { focused?.document }
        set { focused.document = newValue }
    }
    // 문서 탭. 문서가 둘 이상일 때만 보인다.
    let tabs = NSStackView()
    var tabLabels: [String] = []
    var isZen = false
    var zenFullscreen = false
    var sidebarBeforeZen = false
    // 지금 칸의 줄 번호 칸(LineNumbers). 켜고 끄는 것은 모든 칸이 같다.
    var lineNumbers: LineNumberRuler! { focused?.lineNumbers }
    var lineNumbersShown = (number: false, relative: false)
    // 파일마다 닫을 때의 접힘. 다시 열면 되살린다(FoldMemory).
    lazy var foldMemory = FoldMemory(AppDelegate.dataFolder.appendingPathComponent("folds.json"))
    // 글 폴더의 Git 동기화(Sync).
    var sync: GitSync?
    var syncOn = true
    var syncBusy = false
    var pushPending = false
    var lastPull = Date.distantPast
    var pushTimer: Timer?
    var leaveTimer: Timer?
    // 끝내며 Git에 올리는 중의 덮개, 그리고 올리기를 마쳐 그대로 닫아도 되는지(ClosingPush).
    var closingOverlay: ClosingOverlay?
    var closingPushDone = false
    lazy var syncMenuItem = NSMenuItem(title: "Git 자동 동기화", action: #selector(toggleSync), keyEquivalent: "")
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
    // 글 속 이미지 보기(InlineImages). 처음에는 켜져 있다.
    var showImages = UserDefaults.standard.object(forKey: AppDelegate.imagesKey) as? Bool ?? true
    lazy var imagesMenuItem: NSMenuItem = {
        let item = NSMenuItem(title: "글 속 이미지 보기", action: #selector(toggleImages), keyEquivalent: "")
        item.state = showImages ? .on : .off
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
    // 마지막으로 저장한 작업 상태(SessionRestore). 처음 켤 때는 바로 열지 않고 대시보드에서 이어할 수 있게 둔다.
    var savedSession: Session?
    var pendingSession: Session?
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
    // 로컬 MCP 서버의 요청을 받는 소켓(BridgeCommands).
    var bridge: AppBridgeServer?
    // AI가 오른쪽 칸에 띄운 초안과 띄울 때의 글. 적용한 뒤 닫아 달라는 부탁(close_draft)이 이 문서들을 닫는다.
    var bridgeDrafts: [(document: OpenDocument, text: String)] = []
    // 외부 파일 변경 감시(FileWatch).
    var fileWatcher: FolderWatcher?
    var fileWatchTimer: Timer?
    var pendingWatchPaths: Set<String> = []
    var externalSkippedHashes: [ObjectIdentifier: String] = [:]
    var fileWatchEnabled = false
    // 장면 버전 비교(VersionCommands).
    var comparePair: (left: OpenDocument, right: OpenDocument, title: String)?
    var compareTimer: Timer?
    // 글쓰기 규칙 패널 상태(RulesPanel).
    lazy var rulesMenuItem: NSMenuItem = {
        let item = NSMenuItem(title: "글쓰기 규칙", action: #selector(toggleRules), keyEquivalent: "g")
        item.keyEquivalentModifierMask = [.command, .option]
        return item
    }()
    var checkedRules: [ObjectIdentifier: Set<String>] = [:]
    var rulesData: [(file: String, section: RuleSection)] = []
    var foldedRules: Set<String> = []
    weak var rulesDocument: OpenDocument?
    var rulesRequest = 0
    var rulesSectionHeaders: [(button: NSButton, name: String, item: (file: String, section: RuleSection))] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        AppDelegate.loadNotesFolder()
        buildWindow()
        buildMenu()
        initSync()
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
            initRules()
            for url in pendingOpen { open(url) }
            // 메인 큐의 블록 안에서는 미리보기의 응답(메인 큐로 온다)을 기다릴 수 없으므로 타이머로 시작한다.
            Timer.scheduledTimer(withTimeInterval: 0, repeats: false) { _ in exit(SelfTest(self).run() ? 0 : 1) }
            return
        }
        if !window.setFrameUsingName(AppDelegate.mainWindowFrameName) { window.center() }
        window.setFrameAutosaveName(AppDelegate.mainWindowFrameName)
        window.makeKeyAndOrderFront(nil)

        // 지난번 상태는 바로 열지 않고 대시보드에서 '지난 세션 이어하기'로 열 수 있게 보관한다.
        // 파일을 직접 열며 켠 경우에는 대시보드 없이 그 파일로 바로 들어간다.
        pendingSession = Session.load(AppDelegate.sessionFile)
        if pendingOpen.isEmpty {
            showDashboard()
        } else {
            for url in pendingOpen { open(url) }
        }
        initBridge()
        initRules()
        initFileWatch()
        NSApp.activate(ignoringOtherApps: true)
        DispatchQueue.main.async { [self] in checkRecovery() }
    }

    func applicationWillTerminate(_ notification: Notification) {
        if !CommandLine.arguments.contains("--self-test") { saveSession() }
        for document in documents.items { rememberFolds(document) }
        stopFileWatch()
        stopBridge()
        finishRecovery()
        pushBeforeClosing()
    }

    func buildWindow() {
        let pane = makePane()
        focused = pane
        let first = makeDocument()
        documents.use(first)
        pane.show(first)
        connect(pane)
        setVim(UserDefaults.standard.object(forKey: AppDelegate.vimKey) as? Bool ?? true)
        loadLineNumbers()
        place(pane.root, in: paneHost)

        status.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        status.textColor = .secondaryLabelColor
        status.translatesAutoresizingMaskIntoConstraints = false
        status.lineBreakMode = .byTruncatingTail
        status.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        fileLabel.font = .systemFont(ofSize: 11)
        fileLabel.textColor = .secondaryLabelColor
        fileLabel.lineBreakMode = .byTruncatingMiddle
        fileLabel.translatesAutoresizingMaskIntoConstraints = false

        // 제목 표시줄을 글 쓰는 곳과 하나로 보이게 한다. 닫기·최소화·확대 단추만 남는다.
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        titleStrip.boxType = .custom
        titleStrip.borderWidth = 0
        titleStrip.titlePosition = .noTitle
        titleStrip.fillColor = .clear
        titleStrip.translatesAutoresizingMaskIntoConstraints = false

        let split = mainSplit
        split.translatesAutoresizingMaskIntoConstraints = false
        sidebarPane.isHidden = true
        rulesDivider.boxType = .custom
        rulesDivider.borderWidth = 0
        rulesDivider.translatesAutoresizingMaskIntoConstraints = false
        rulesDivider.widthAnchor.constraint(equalToConstant: 1).isActive = true
        rulesDivider.isHidden = true
        rulesPanel.isHidden = true
        let bodyArea = NSStackView(views: [split, rulesDivider, rulesPanel])
        bodyArea.orientation = .horizontal
        bodyArea.alignment = .top
        bodyArea.spacing = 0
        bodyArea.distribution = .fill
        bodyArea.translatesAutoresizingMaskIntoConstraints = false
        split.setContentHuggingPriority(.defaultLow, for: .horizontal)
        split.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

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
        let tabArea = NSStackView(views: [tabs, bodyArea])
        tabArea.orientation = .vertical
        tabArea.alignment = .leading
        tabArea.spacing = 0
        tabArea.translatesAutoresizingMaskIntoConstraints = false

        dashboard.onDismiss = { [unowned self] in hideDashboard(focusEditor: true) }

        let content = NSView()
        content.addSubview(titleStrip)
        content.addSubview(tabArea)
        content.addSubview(status)
        content.addSubview(fileLabel)
        content.addSubview(commandRow)
        content.addSubview(dashboard)
        content.addSubview(findBar)
        content.addSubview(picker)
        content.addSubview(keyHint)
        keyHintTop = keyHint.topAnchor.constraint(equalTo: paneHost.topAnchor, constant: 8)
        keyHintBottom = keyHint.bottomAnchor.constraint(equalTo: paneHost.bottomAnchor, constant: -8)
        NSLayoutConstraint.activate([
            titleStrip.topAnchor.constraint(equalTo: content.topAnchor),
            titleStrip.leadingAnchor.constraint(equalTo: paneHost.leadingAnchor),
            titleStrip.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            tabArea.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            tabArea.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            bodyArea.widthAnchor.constraint(equalTo: tabArea.widthAnchor),
            split.heightAnchor.constraint(equalTo: bodyArea.heightAnchor),
            rulesDivider.heightAnchor.constraint(equalTo: bodyArea.heightAnchor),
            rulesPanel.heightAnchor.constraint(equalTo: bodyArea.heightAnchor),
            dashboard.topAnchor.constraint(equalTo: paneHost.topAnchor),
            dashboard.bottomAnchor.constraint(equalTo: paneHost.bottomAnchor),
            dashboard.leadingAnchor.constraint(equalTo: paneHost.leadingAnchor),
            dashboard.trailingAnchor.constraint(equalTo: paneHost.trailingAnchor),
            commandRow.centerYAnchor.constraint(equalTo: status.centerYAnchor),
            commandRow.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 12),
            commandRow.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -12),
            keyHint.leadingAnchor.constraint(equalTo: paneHost.leadingAnchor, constant: 12),
            keyHint.trailingAnchor.constraint(lessThanOrEqualTo: paneHost.trailingAnchor, constant: -12),
            keyHintBottom,
            picker.topAnchor.constraint(equalTo: paneHost.topAnchor, constant: 12),
            picker.centerXAnchor.constraint(equalTo: paneHost.centerXAnchor),
            picker.widthAnchor.constraint(equalTo: paneHost.widthAnchor, multiplier: 0.9),
            findBar.topAnchor.constraint(equalTo: paneHost.topAnchor, constant: 8),
            findBar.trailingAnchor.constraint(equalTo: paneHost.trailingAnchor, constant: -20),
            status.topAnchor.constraint(equalTo: tabArea.bottomAnchor, constant: 4),
            status.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 12),
            status.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -4),
            fileLabel.centerYAnchor.constraint(equalTo: status.centerYAnchor),
            fileLabel.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -12),
            fileLabel.leadingAnchor.constraint(greaterThanOrEqualTo: status.trailingAnchor, constant: 12),
        ])
        window.contentView = content
        // 글은 제목 표시줄 아래에서 시작한다. 전체 화면에서는 제목 표시줄이 없어 띠도 사라진다.
        if let guide = window.contentLayoutGuide as? NSLayoutGuide {
            NSLayoutConstraint.activate([
                tabArea.topAnchor.constraint(equalTo: guide.topAnchor),
                titleStrip.bottomAnchor.constraint(equalTo: guide.topAnchor),
            ])
        } else {
            tabArea.topAnchor.constraint(equalTo: content.topAnchor).isActive = true
        }
        window.delegate = self
        window.makeFirstResponder(view)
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

        add("MdPad", [
            // macOS 관례대로 ⌘,로 설정을 연다. 지금은 글 폴더와 Git 동기화 설정이다.
            item("설정…", #selector(showSyncSetup), ","),
            .separator(),
            item("MdPad 종료", #selector(NSApplication.terminate(_:)), "q"),
        ])
        add("파일", [
            item("새로 만들기", #selector(newDocument), "n"),
            item("열기…", #selector(showOpenPanel), "o"),
            item("지난 세션 이어하기", #selector(restoreSavedSession), ""),
            item("글 폴더 열기", #selector(openNotesFolder), "n", [.command, .option]),
            item("오늘 노트 열기", #selector(openTodayNote), "d", [.command, .shift]),
            item("제목으로 새 노트…", #selector(newNote), "m", [.command, .shift]),
            item("저장", #selector(saveDocument), "s"),
            item("다른 이름으로 저장…", #selector(saveDocumentAs), "s", [.command, .shift]),
            .separator(),
            item("문서 닫기", #selector(closeCurrentDocument), "w"),
            item("다른 문서 모두 닫기", #selector(closeOtherDocuments), ""),
            item("모든 문서 닫기", #selector(closeAllDocuments), ""),
            .separator(),
            item("지금 동기화", #selector(syncNow), ""),
            syncMenuItem,
            item("Git 동기화 설정…", #selector(showSyncSetup), ""),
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
        add("서식", formatMenuItems(item) + [
            .separator(),
            item("링크 넣기…", #selector(insertLink), "k"),
            item("템플릿 넣기…", #selector(insertTemplate), "t", [.command, .shift]),
            item("구역을 새 노트로 빼기…", #selector(extractNote), "e", [.command, .option]),
        ])
        add("찾기", [
            item("문서에서 찾기", #selector(find), "f"),
            item("찾아 바꾸기", #selector(findReplace), "f", [.command, .option]),
            item("다음 찾기", #selector(findNext), "g"),
            item("이전 찾기", #selector(findPrevious), "g", [.command, .shift]),
            .separator(),
        ] + finderMenuItems(item) + [
            .separator(),
            item("이 노트를 가리키는 노트…", #selector(pickBacklink), "b", [.command, .option]),
            item("빈 체크박스 모아 보기…", #selector(pickOpenCheckbox), "q", [.command, .option]),
            .separator(),
            item("읽기 메모 남기기…", #selector(addReadingNote), "r", [.command, .option]),
            item("읽기 메모 모아 보기…", #selector(pickReadingNote), "r", [.command, .option, .shift]),
            item("설정에서 찾기…", #selector(pickSetting), "s", [.command, .option]),
            .separator(),
            item("장면의 버전 남기기", #selector(saveVersion), "v", [.command, .option]),
            item("장면의 버전과 견주기…", #selector(compareVersion), "v", [.command, .option, .shift]),
        ])
        lineNumbersMenuItem = item("줄 번호", #selector(toggleLineNumbers), "")
        relativeLineNumbersMenuItem = item("상대 줄 번호", #selector(toggleRelativeLineNumbers), "")
        showLineNumbers(number: lineNumbers.number, relative: lineNumbers.relative)
        add("보기", [
            item("시작 대시보드", #selector(showDashboard), ""),
            item("파일 사이드바", #selector(toggleSidebarPane), "e", [.command, .shift]),
            rulesMenuItem,
            item("구역만 보기", #selector(toggleNarrow), "n", [.command, .shift]),
            submenu("테마", themeMenu),
            item("테마 고르기…", #selector(pickTheme), ""),
            item("Vim 모드", #selector(toggleVim), ""),
            lineNumbersMenuItem!,
            relativeLineNumbersMenuItem!,
            headingSizeMenuItem,
            hideMarkupMenuItem,
            imagesMenuItem,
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
        // 편집 칸(Vim의 창). Vim 모드에서는 Ctrl+W와 Space w로도 쓴다.
        add("칸", [
            item("좌우로 나누기", #selector(splitPaneRight), ""),
            item("위아래로 나누기", #selector(splitPaneDown), ""),
            .separator(),
            item("다음 칸", #selector(nextPaneCommand), ""),
            item("칸 닫기", #selector(closePaneCommand), ""),
            item("이 칸만 남기기", #selector(onlyPaneCommand), ""),
            item("칸 크기 똑같이 맞추기", #selector(equalizePanesCommand), ""),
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
            // Vim은 하나를 모든 칸이 함께 쓴다(레지스터, 찾기, 점프 기록, .). 칸을 옮기면 useEditor로 바꾼다.
            for pane in panes { pane.view.vim = vim }
            vim.enterNormal()
        } else {
            for pane in panes { pane.view.vim = nil }
        }
        UserDefaults.standard.set(on, forKey: AppDelegate.vimKey)
        for pane in panes { pane.view.needsDisplay = true }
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
        if isDashboardOpen {
            window.title = "MdPad"
            window.representedURL = nil
            window.isDocumentEdited = false
            fileLabel.stringValue = ""
            updateTabs()
            updatePaneLabels()
            return
        }
        let failed = recoveryFailed ? " [자동 복구 저장 실패]" : ""
        titleShowsNarrow = editor.isNarrowed
        window.title = current.name + (editor.isNarrowed ? " [구역만 보기]" : "") + failed
        window.representedURL = current.path
        window.isDocumentEdited = current.isDirty
        fileLabel.stringValue = (current.isDirty ? "*" : "") + window.title
        updateTabs()
        updatePaneLabels()
    }

    // 문서마다 실행 취소 기록이 따로다.
    func undoManager(for view: NSTextView) -> UndoManager? {
        store(current).undoManager
    }

    func textDidChange(_ notification: Notification) {
        updateTitle()
        scheduleRecoveryCopy()
        refreshCompareSoon()
        if findBar.isOpen { findBar.update(jumpFromOrigin: false) } else if editor.highlight != nil { applyHighlights() }
        applySyntax()
        // 같은 문서를 띄운 다른 칸도 다시 칠한다.
        for pane in panes where pane !== focused && pane.document === current { applySyntax(pane) }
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

    // 찾은 곳과 버전 비교의 다른 곳을 편집기 배경에 표시한다. 글에는 넣지 않는다.
    func applyHighlights(_ pane: EditorPane? = nil) {
        let pane = pane ?? focused!
        guard let storage = pane.view.textStorage, let editor = pane.editor else { return }
        let all = NSRange(location: 0, length: storage.length)
        pane.layout.removeTemporaryAttribute(.backgroundColor, forCharacterRange: all)
        let changeColor = self.color("search", NSColor.systemYellow.withAlphaComponent(0.45))
        for range in pane.changeMarks where NSMaxRange(range) <= storage.length {
            pane.layout.addTemporaryAttribute(.backgroundColor, value: changeColor, forCharacterRange: range)
        }
        for (range, isCurrent) in editor.highlightRanges() where NSMaxRange(range) <= storage.length {
            let color = isCurrent ? self.color("searchCurrent", NSColor.systemOrange.withAlphaComponent(0.7)) : changeColor
            pane.layout.addTemporaryAttribute(.backgroundColor, value: color, forCharacterRange: range)
        }
    }

    // MARK: 커서

    func textViewDidChangeSelection(_ notification: Notification) {
        // 지금 칸이 아닌 칸은 줄 번호와 꾸밈 기호만 맞춘다.
        if let other = panes.first(where: { $0.view === notification.object as? NSTextView && $0 !== focused }) {
            other.lineNumbers.caretMoved()
            updateShownLine(other)
            return
        }
        // 마우스로 옮긴 커서나 고른 글을 Vim이 따라간다.
        if let vim = view.vim, !view.isProcessingKey { vim.syncFromEditor() }
        lineNumbers?.caretMoved()
        updateShownLine()
        scheduleSessionSave()
    }

    // 링크를 따라간다. 웹 주소는 기본 브라우저로, 파일은 이 창에서, #제목은 그 제목으로 간다. 따라가지 못한 이유를 돌려준다.
    // from은 링크가 적힌 파일이고, 주지 않으면 지금 문서다.
    func linkProblem(_ target: String, from: URL? = nil) -> String? {
        if Links.isWebAddress(target) {
            if let url = URL(string: target) { NSWorkspace.shared.open(url) }
            return nil
        }

        let (file, anchor) = Links.splitTarget(target)
        if !file.isEmpty {
            guard let base = from ?? path else { return "문서를 저장해야 상대 경로 링크를 따라갈 수 있습니다." }
            let folder = base.deletingLastPathComponent()
            guard let found = Links.resolveFile(file, documentFolder: folder, projectRoot: URL(fileURLWithPath: scopeFor(folder.path))) else {
                return "파일을 찾을 수 없습니다: \(file)"
            }
            if let problem = openPath(found.path) { return problem }
        } else if let from, let problem = openPath(from.path) {
            return problem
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

    // 다음 실행에도 크기를 기억한다.
    func setFontSize(_ size: Int) {
        fontSize = AppDelegate.fontSizes.clamped(size)
        UserDefaults.standard.set(fontSize, forKey: AppDelegate.fontSizeKey)
        applyFontSize()
    }

    func applyFontSize() {
        let font = AppDelegate.writingFont(fontSize)
        for pane in panes { applyFontSize(to: pane) }
        let style = NSMutableParagraphStyle()
        style.lineHeightMultiple = 1.2
        let foreground = color("foreground", .textColor)
        for document in documents.items {
            let storage = store(document).storage
            if storage.length > 0 { storage.addAttributes([.font: font, .foregroundColor: foreground, .paragraphStyle: style], range: NSRange(location: 0, length: storage.length)) }
        }
        for pane in panes { pane.lineNumbers.refresh() }
        applyLookFonts()
    }

    // 칸의 편집기 글꼴. 글 자체의 글꼴은 applyFontSize가 문서마다 바꾼다.
    func applyFontSize(to pane: EditorPane) {
        let font = AppDelegate.writingFont(fontSize)
        let style = NSMutableParagraphStyle()
        style.lineHeightMultiple = 1.2
        pane.view.font = font
        pane.view.typingAttributes = [.font: font, .foregroundColor: color("foreground", .textColor), .paragraphStyle: style]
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

extension AppDelegate {
    // 제목 표시줄 자리의 색. 탭도 칸 이름도 없으면 글 쓰는 곳의 바탕색이라 글이 창 맨 위까지 이어져 보이고,
    // 있으면 그 줄들과 같은 창 바탕색이다.
    func updateTitleStrip() {
        let joined = tabs.isHidden && panes.count < 2
        titleStrip.fillColor = joined ? color("background", .textBackgroundColor) : .clear
    }
}
