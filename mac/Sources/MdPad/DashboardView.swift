import AppKit
import Carbon.HIToolbox
import MdPadCore

// 앱을 처음 켰을 때 보여 주는 Doom Emacs 스타일 시작 대시보드.
// 빠른 실행(지난 세션 이어하기·오늘 노트·새 노트·파일 찾기·글 폴더·빈 문서·단축키·종료)과 최근 파일 목록을
// 키보드(↑↓/j k, Enter, 단축 글자, 1~8, Esc)와 마우스로 바로 고를 수 있다.
final class DashboardView: NSView {
    struct Palette {
        var background: NSColor = .textBackgroundColor
        var foreground: NSColor = .textColor
        var muted: NSColor = .secondaryLabelColor
        var accent: NSColor = .controlAccentColor
        var selection: NSColor = .selectedTextBackgroundColor
        var border: NSColor = .separatorColor
        var iconColor: (String) -> NSColor = { _ in .secondaryLabelColor }
    }

    struct Item {
        let id: String
        let key: Character?
        let glyph: String
        let glyphColor: String
        let title: String
        let detail: String
        let shortcut: String
        let action: () -> Void
    }

    private let scroll = NSScrollView()
    private let canvas = DashboardCanvas()
    private let titleLabel = NSTextField(labelWithString: "MdPad")
    private let subtitleLabel = NSTextField(labelWithString: "")
    private let actionsHeader = NSTextField(labelWithString: "빠른 실행")
    private let actionsStack = NSStackView()
    private let separator = NSBox()
    private let recentHeader = NSTextField(labelWithString: "최근 파일")
    private let recentStack = NSStackView()
    private let emptyRecentLabel = NSTextField(labelWithString: "최근에 연 파일이 없습니다.")
    private let footerLabel = NSTextField(labelWithString: "↑↓ · j k 이동   Enter 열기   1–8 최근 파일   Esc 닫기   q 종료")

    private(set) var items: [Item] = []
    private var rows: [DashboardRowView] = []
    private(set) var selectedIndex = 0
    var palette = Palette() {
        didSet { applyPalette() }
    }
    var onDismiss: (() -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        isHidden = true

        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = true
        scroll.documentView = canvas
        addSubview(scroll)

        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: topAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])

        titleLabel.font = AppDelegate.writingFont(26).bold
        titleLabel.lineBreakMode = .byTruncatingTail
        subtitleLabel.font = AppDelegate.writingFont(12)
        subtitleLabel.lineBreakMode = .byTruncatingMiddle

        for header in [actionsHeader, recentHeader] {
            header.font = .systemFont(ofSize: 11, weight: .semibold)
        }
        emptyRecentLabel.font = AppDelegate.writingFont(12)
        footerLabel.font = .systemFont(ofSize: 11)

        separator.boxType = .separator
        separator.translatesAutoresizingMaskIntoConstraints = false

        for stack in [actionsStack, recentStack] {
            stack.orientation = .vertical
            stack.alignment = .leading
            stack.spacing = 2
            stack.translatesAutoresizingMaskIntoConstraints = false
        }

        let column = NSStackView(views: [
            titleLabel,
            subtitleLabel,
            actionsHeader,
            actionsStack,
            separator,
            recentHeader,
            recentStack,
            emptyRecentLabel,
            footerLabel,
        ])
        column.orientation = .vertical
        column.alignment = .leading
        column.spacing = 6
        column.setCustomSpacing(4, after: titleLabel)
        column.setCustomSpacing(24, after: subtitleLabel)
        column.setCustomSpacing(6, after: actionsHeader)
        column.setCustomSpacing(14, after: actionsStack)
        column.setCustomSpacing(14, after: separator)
        column.setCustomSpacing(6, after: recentHeader)
        column.setCustomSpacing(18, after: recentStack)
        column.setCustomSpacing(18, after: emptyRecentLabel)
        column.translatesAutoresizingMaskIntoConstraints = false

        canvas.attach(column)
        NSLayoutConstraint.activate([
            actionsStack.widthAnchor.constraint(equalTo: column.widthAnchor),
            recentStack.widthAnchor.constraint(equalTo: column.widthAnchor),
            separator.widthAnchor.constraint(equalTo: column.widthAnchor),
            subtitleLabel.widthAnchor.constraint(lessThanOrEqualTo: column.widthAnchor),
        ])
        applyPalette()
    }

    required init?(coder: NSCoder) {
        fatalError("코드에서만 만든다")
    }

    var isOpen: Bool { !isHidden }

    override var acceptsFirstResponder: Bool { true }

    override func layout() {
        super.layout()
        canvas.fit(in: scroll.contentView.bounds.size)
    }

    func update(subtitle: String, actions: [Item], recent: [Item]) {
        subtitleLabel.stringValue = subtitle
        items = actions + recent
        rows.removeAll()
        actionsStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        recentStack.arrangedSubviews.forEach { $0.removeFromSuperview() }

        for (index, item) in actions.enumerated() {
            let row = makeRow(item, index: index)
            rows.append(row)
            actionsStack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: actionsStack.widthAnchor).isActive = true
        }
        for (offset, item) in recent.enumerated() {
            let index = actions.count + offset
            let row = makeRow(item, index: index)
            rows.append(row)
            recentStack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: recentStack.widthAnchor).isActive = true
        }

        recentStack.isHidden = recent.isEmpty
        emptyRecentLabel.isHidden = !recent.isEmpty
        selectedIndex = items.isEmpty ? 0 : min(selectedIndex, items.count - 1)
        applyPalette()
        syncSelection()
        canvas.fit(in: scroll.contentView.bounds.size)
    }

    private func makeRow(_ item: Item, index: Int) -> DashboardRowView {
        let row = DashboardRowView(item: item)
        row.onHover = { [weak self] inside in
            guard let self, inside, index < self.rows.count else { return }
            self.select(index)
        }
        row.onActivate = { [weak self] in
            guard let self, index < self.items.count else { return }
            self.select(index)
            self.activateSelected()
        }
        return row
    }

    func select(_ index: Int) {
        guard !items.isEmpty else { return }
        selectedIndex = min(max(index, 0), items.count - 1)
        syncSelection()
    }

    func activateSelected() {
        guard selectedIndex >= 0, selectedIndex < items.count else { return }
        items[selectedIndex].action()
    }

    private func syncSelection() {
        for (index, row) in rows.enumerated() {
            row.selected = index == selectedIndex
        }
        if selectedIndex >= 0, selectedIndex < rows.count {
            rows[selectedIndex].scrollToVisible(rows[selectedIndex].bounds)
        }
    }

    private func applyPalette() {
        layer?.backgroundColor = palette.background.cgColor
        scroll.backgroundColor = palette.background
        titleLabel.textColor = palette.accent
        subtitleLabel.textColor = palette.muted
        actionsHeader.textColor = palette.muted
        recentHeader.textColor = palette.muted
        emptyRecentLabel.textColor = palette.muted
        footerLabel.textColor = palette.muted
        for row in rows { row.apply(palette) }
    }

    override func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if flags.contains(.command) || flags.contains(.control) || flags.contains(.option) {
            return super.keyDown(with: event)
        }

        switch Int(event.keyCode) {
        case kVK_Escape:
            onDismiss?()
            return
        case kVK_Return, kVK_ANSI_KeypadEnter, kVK_Space:
            activateSelected()
            return
        case kVK_DownArrow:
            select(selectedIndex + 1)
            return
        case kVK_UpArrow:
            select(selectedIndex - 1)
            return
        case kVK_Home:
            select(0)
            return
        case kVK_End:
            select(items.count - 1)
            return
        default:
            break
        }

        // 한글 입력 상태에서도 물리 키로 이동과 빠른 실행 키를 받는다.
        guard let typed = PhysicalKeys.translate(event.keyCode, shift: flags.contains(.shift)) else { return }
        switch typed {
        case "j": select(selectedIndex + 1)
        case "k": select(selectedIndex - 1)
        case "g": select(0)
        case "G": select(items.count - 1)
        case "l": activateSelected()
        default:
            if let index = items.firstIndex(where: { $0.key == typed }) {
                select(index)
                activateSelected()
            }
        }
    }
}

// 대시보드 본문을 가운데에 놓는 캔버스. 창이 충분히 크면 세로도 가운데 근처에 두고, 좁으면 스크롤한다.
private final class DashboardCanvas: NSView {
    private weak var column: NSView?
    private var widthConstraint: NSLayoutConstraint?
    private var topConstraint: NSLayoutConstraint?

    override var isFlipped: Bool { true }

    func attach(_ column: NSView) {
        self.column = column
        addSubview(column)
        let width = column.widthAnchor.constraint(equalToConstant: 480)
        let top = column.topAnchor.constraint(equalTo: topAnchor, constant: 36)
        widthConstraint = width
        topConstraint = top
        NSLayoutConstraint.activate([
            column.centerXAnchor.constraint(equalTo: centerXAnchor),
            top,
            width,
        ])
    }

    func fit(in viewport: NSSize) {
        guard let column, viewport.width > 0 else { return }
        let horizontalMargin: CGFloat = 28
        let columnWidth = min(520, max(240, viewport.width - horizontalMargin * 2))
        widthConstraint?.constant = columnWidth
        column.layoutSubtreeIfNeeded()
        let contentHeight = column.fittingSize.height
        let topPadding = max(32, ((viewport.height - contentHeight) * 0.42).rounded())
        topConstraint?.constant = topPadding
        let totalHeight = max(viewport.height, contentHeight + topPadding + 32)
        let totalWidth = max(viewport.width, columnWidth + horizontalMargin * 2)
        frame = NSRect(x: 0, y: 0, width: totalWidth, height: totalHeight)
        layoutSubtreeIfNeeded()
    }
}

// 대시보드 한 줄(빠른 실행 항목 또는 최근 파일).
private final class DashboardRowView: NSView {
    let item: DashboardView.Item
    private let iconLabel = NSTextField(labelWithString: "")
    private let titleLabel = NSTextField(labelWithString: "")
    private let detailLabel = NSTextField(labelWithString: "")
    private let shortcutLabel = NSTextField(labelWithString: "")
    private var tracking: NSTrackingArea?
    private var palette = DashboardView.Palette()
    var selected = false { didSet { if selected != oldValue { updateBackground() } } }
    var onHover: ((Bool) -> Void)?
    var onActivate: (() -> Void)?

    init(item: DashboardView.Item) {
        self.item = item
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = 6

        let font = AppDelegate.writingFont(13)
        iconLabel.stringValue = item.glyph
        iconLabel.font = font
        iconLabel.alignment = .center

        titleLabel.stringValue = item.title
        titleLabel.font = font
        titleLabel.lineBreakMode = .byTruncatingMiddle
        titleLabel.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)

        detailLabel.stringValue = item.detail
        detailLabel.font = AppDelegate.writingFont(11)
        detailLabel.lineBreakMode = .byTruncatingMiddle
        detailLabel.isHidden = item.detail.isEmpty
        detailLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        shortcutLabel.stringValue = item.shortcut
        shortcutLabel.font = AppDelegate.writingFont(11)
        shortcutLabel.alignment = .right
        shortcutLabel.setContentHuggingPriority(.required, for: .horizontal)
        shortcutLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        spacer.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let row = NSStackView(views: [iconLabel, titleLabel, detailLabel, spacer, shortcutLabel])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 8
        row.edgeInsets = NSEdgeInsets(top: 5, left: 10, bottom: 5, right: 10)
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 30),
            iconLabel.widthAnchor.constraint(equalToConstant: 20),
            row.topAnchor.constraint(equalTo: topAnchor),
            row.bottomAnchor.constraint(equalTo: bottomAnchor),
            row.leadingAnchor.constraint(equalTo: leadingAnchor),
            row.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("코드에서만 만든다")
    }

    func apply(_ palette: DashboardView.Palette) {
        self.palette = palette
        iconLabel.textColor = palette.iconColor(item.glyphColor)
        titleLabel.textColor = palette.foreground
        detailLabel.textColor = palette.muted
        shortcutLabel.textColor = palette.muted
        updateBackground()
    }

    private func updateBackground() {
        layer?.backgroundColor = selected ? palette.selection.withAlphaComponent(0.55).cgColor : NSColor.clear.cgColor
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) {
        onHover?(true)
    }

    override func mouseUp(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if bounds.contains(point) { onActivate?() }
    }
}

// 대시보드 열기·닫기와 항목 구성.
extension AppDelegate {
    var isDashboardOpen: Bool { dashboard.isOpen }

    @objc func showDashboard() {
        refreshDashboard()
        dashboard.isHidden = false
        dashboard.select(0)
        window.contentView?.layoutSubtreeIfNeeded()
        dashboard.needsLayout = true
        window.makeFirstResponder(dashboard)
        updateTitle()
    }

    func hideDashboard(focusEditor: Bool = false) {
        guard isDashboardOpen else { return }
        dashboard.isHidden = true
        if focusEditor { window.makeFirstResponder(view) }
        updateTitle()
    }

    // 대시보드에서 '지난 세션 이어하기'로 복원할 수 있는 지난 세션(존재하는 파일이 하나 이상일 때).
    func restorableSession() -> Session? {
        guard let saved = pendingSession ?? Session.load(AppDelegate.sessionFile) else { return nil }
        let (existing, _) = saved.existing()
        return existing.documents.isEmpty ? nil : saved
    }

    @objc func restoreSavedSession() {
        guard let saved = restorableSession() else {
            notice("복원할 지난 세션이 없습니다.")
            return
        }
        pendingSession = nil
        hideDashboard()
        restore(saved)
    }

    func applyDashboardTheme() {
        dashboard.palette = DashboardView.Palette(
            background: color("background", .textBackgroundColor),
            foreground: color("foreground", .textColor),
            muted: color("muted", .secondaryLabelColor),
            accent: color("heading1", color("link", .controlAccentColor)),
            selection: color("selection", .selectedTextBackgroundColor),
            border: color("border", .separatorColor),
            iconColor: { [unowned self] name in color(theme?.colorKey(name) ?? name, .secondaryLabelColor) }
        )
    }

    func refreshDashboard() {
        let notes = FileTreeModel.normalize(NotesFolder.ensure().path)
        let today = DashboardView.todayLabel(Date())
        let todayFile = AppDelegate.relative(URL(fileURLWithPath: NotesFolder.dailyNote(notes, Date())), to: URL(fileURLWithPath: notes))
        let subtitle = "\(today)  ·  \(DashboardView.shortenHome(notes))"

        var actions: [DashboardView.Item] = []
        if let saved = restorableSession() {
            let (existing, _) = saved.existing()
            let summary = DashboardView.sessionSummary(existing)
            actions.append(DashboardView.Item(
                id: "restore-session",
                key: "r",
                glyph: "\u{F1DA}",
                glyphColor: "orange",
                title: "지난 세션 이어하기",
                detail: summary,
                shortcut: "r",
                action: { [unowned self] in restoreSavedSession() }
            ))
        }
        actions.append(contentsOf: [
            DashboardView.Item(
                id: "today-note",
                key: "d",
                glyph: "\u{F073}",
                glyphColor: "teal",
                title: "오늘 노트 열기",
                detail: todayFile,
                shortcut: "⇧⌘D",
                action: { [unowned self] in openTodayNote() }
            ),
            DashboardView.Item(
                id: "new-note",
                key: "n",
                glyph: "\u{F044}",
                glyphColor: "green",
                title: "제목으로 새 노트",
                detail: "",
                shortcut: "⇧⌘M",
                action: { [unowned self] in newNote() }
            ),
            DashboardView.Item(
                id: "find-file",
                key: "f",
                glyph: "\u{F002}",
                glyphColor: "blue",
                title: "파일 찾기",
                detail: "",
                shortcut: "⌘P",
                action: { [unowned self] in pickFile() }
            ),
            DashboardView.Item(
                id: "open-notes-folder",
                key: "o",
                glyph: "\u{F07C}",
                glyphColor: "yellow",
                title: "글 폴더 열기",
                detail: "",
                shortcut: "⌥⌘N",
                action: { [unowned self] in openNotesFolder() }
            ),
            DashboardView.Item(
                id: "blank-document",
                key: "e",
                glyph: "\u{F15B}",
                glyphColor: "muted",
                title: "빈 문서로 시작",
                detail: "",
                shortcut: "⌘N",
                action: { [unowned self] in hideDashboard(focusEditor: true) }
            ),
            DashboardView.Item(
                id: "key-search",
                key: "?",
                glyph: "\u{F059}",
                glyphColor: "purple",
                title: "단축키 찾기",
                detail: "",
                shortcut: "F1",
                action: { [unowned self] in openKeySearch() }
            ),
            // 앱을 켜자마자 바로 끌 수 있다. 저장 안 한 글 확인과 Git 올리기는 ⌘Q와 같은 길로 간다.
            DashboardView.Item(
                id: "quit",
                key: "q",
                glyph: "\u{F011}",
                glyphColor: "red",
                title: "MdPad 종료",
                detail: "",
                shortcut: "q",
                action: { NSApp.terminate(nil) }
            ),
        ])

        let notesURL = URL(fileURLWithPath: notes)
        let recentPaths = Array(AppDelegate.recentFiles.existing().prefix(8))
        let recent = recentPaths.enumerated().map { index, fullPath -> DashboardView.Item in
            let url = URL(fileURLWithPath: fullPath)
            let name = url.lastPathComponent
            let icon = FileIcons.icon(name, isDirectory: false, isExpanded: false)
            let parent = url.deletingLastPathComponent()
            let folderLabel: String
            if FileTree.isInside(parent.path, notes) {
                let rel = AppDelegate.relative(parent, to: notesURL)
                folderLabel = rel == notesURL.path || rel.isEmpty ? "" : rel
            } else {
                folderLabel = DashboardView.shortenHome(parent.path)
            }
            return DashboardView.Item(
                id: "recent-\(index + 1)",
                key: Character("\(index + 1)"),
                glyph: icon.glyph,
                glyphColor: icon.color,
                title: name,
                detail: folderLabel,
                shortcut: "\(index + 1)",
                action: { [unowned self] in
                    _ = goToFile(url)
                }
            )
        }

        dashboard.update(subtitle: subtitle, actions: actions, recent: recent)
        applyDashboardTheme()
    }
}

private extension DashboardView {
    static func todayLabel(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ko_KR")
        formatter.dateFormat = "yyyy년 M월 d일 (E)"
        return formatter.string(from: date)
    }

    static func shortenHome(_ path: String) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        if path == home { return "~" }
        if path.hasPrefix(home + "/") { return "~" + String(path.dropFirst(home.count)) }
        return path
    }

    static func sessionSummary(_ session: Session) -> String {
        guard !session.documents.isEmpty else { return "" }
        let index = session.current.flatMap { $0 >= 0 && $0 < session.documents.count ? $0 : nil } ?? 0
        let first = URL(fileURLWithPath: session.documents[index].path).lastPathComponent
        return session.documents.count == 1 ? first : "\(first) 외 \(session.documents.count - 1)개"
    }
}
