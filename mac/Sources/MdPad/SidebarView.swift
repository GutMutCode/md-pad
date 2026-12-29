import AppKit
import Carbon.HIToolbox
import MdPadCore

// 사이드바 목록. 키는 FileSidebar가 처리한다. 한글 입력 상태에서도 물리 키로 판단한다.
final class SidebarTable: NSTableView {
    weak var sidebar: FileSidebar?

    override func keyDown(with event: NSEvent) {
        guard let sidebar else { return super.keyDown(with: event) }
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if flags.contains(.command) { return super.keyDown(with: event) }

        if flags == [.option, .shift] {
            switch Int(event.keyCode) {
            case kVK_ANSI_H: sidebar.rootUp()
            case kVK_ANSI_L: sidebar.rootDown()
            default: super.keyDown(with: event)
            }
            return
        }
        if flags.contains(.option) { return }
        if flags.contains(.control) {
            let key = PhysicalKeys.translate(event.keyCode, shift: false)
            if key == "w" { sidebar.process(FileSidebar.ctrlW) }
            else if (key == "h" || key == "l") && sidebar.isWaiting { sidebar.process(key!) }
            else if key == "l" && flags == .control { sidebar.process(FileSidebar.ctrlL) }
            return
        }

        let c: Character?
        switch Int(event.keyCode) {
        case kVK_Escape: c = FileSidebar.escape
        case kVK_Return, kVK_ANSI_KeypadEnter: c = FileSidebar.enter
        case kVK_Tab: c = FileSidebar.tab
        case kVK_DownArrow: c = "j"
        case kVK_UpArrow: c = "k"
        case kVK_LeftArrow: c = "h"
        case kVK_RightArrow: c = "l"
        case kVK_Home: c = FileSidebar.home
        case kVK_End: c = "G"
        case kVK_ForwardDelete: c = "d"
        case kVK_F2: c = "R"
        default:
            let typed = PhysicalKeys.translate(event.keyCode, shift: flags.contains(.shift))
            c = flags.contains(.shift) || typed == nil ? typed : (event.modifierFlags.contains(.capsLock) ? Character(typed!.uppercased()) : typed)
        }
        if let c { sidebar.process(c) }
    }
}

// 왼쪽의 파일 사이드바. 지금 문서의 프로젝트 폴더(.git이 있는 곳)에서 시작한다.
final class SidebarPane: NSView, NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate {
    let scroll = NSScrollView()
    let table = SidebarTable()
    let message = NSTextField(wrappingLabelWithString: "")
    let promptLabel = NSTextField(labelWithString: "")
    let promptField = NSTextField()
    let sidebar: FileSidebar
    var promptAccept: ((String) -> Void)?
    var syncing = false
    // 아이콘 색 이름(blue, muted 등)을 지금 테마의 색으로 바꾼다. 테마를 바꾸면 applyTheme이 다시 정하고 줄을 다시 그린다.
    var iconColor: (String) -> NSColor = { _ in .secondaryLabelColor }

    init(_ host: FileSidebarHost) {
        sidebar = FileSidebar(host)
        super.init(frame: NSRect(x: 0, y: 0, width: 220, height: 600))
        table.sidebar = sidebar

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("name"))
        table.addTableColumn(column)
        table.headerView = nil
        table.rowHeight = 20
        table.style = .sourceList
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(clicked)
        table.doubleAction = #selector(doubleClicked)
        table.menu = contextMenu()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        // 넘치지 않을 때는 스크롤 막대 자리를 비워, 편집기와의 경계에 줄이 둘로 보이지 않게 한다.
        scroll.autohidesScrollers = true
        scroll.drawsBackground = true

        message.font = .systemFont(ofSize: 11)
        message.textColor = .secondaryLabelColor
        promptLabel.font = .systemFont(ofSize: 11)
        promptField.delegate = self
        let prompt = NSStackView(views: [promptLabel, promptField])
        prompt.orientation = .vertical
        prompt.alignment = .leading
        prompt.isHidden = true
        prompt.identifier = NSUserInterfaceItemIdentifier("prompt")

        let stack = NSStackView(views: [scroll, prompt, message])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 4
        stack.edgeInsets = NSEdgeInsets(top: 0, left: 0, bottom: 6, right: 0)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.widthAnchor.constraint(equalTo: stack.widthAnchor),
            prompt.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -12),
            promptField.widthAnchor.constraint(equalTo: prompt.widthAnchor),
            message.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -12),
        ])
        sidebar.onChanged = { [weak self] in self?.sync() }
    }

    required init?(coder: NSCoder) {
        fatalError("코드에서만 만든다")
    }

    var prompt: NSView { promptField.superview! }

    // 오른쪽 클릭 메뉴. 키와 같은 명령을 부른다.
    func contextMenu() -> NSMenu {
        let menu = NSMenu()
        // 맨 위 폴더를 바꾸는 두 명령은 ⌥⇧ 키라 키 글자 대신 이름을 넘긴다(menuChosen).
        for (title, keys) in [("열기", "l"), ("새 파일…", "cf"), ("새 폴더…", "cd"), ("이름 바꾸기…", "R"), ("옮기기…", "m"), ("복사…", "yf"), ("휴지통으로 보내기", "d"), ("전체 경로 복사", "ya"), ("상대 경로 복사", "yr"), ("이름 복사", "yn"), ("새로 고침", "gr"), ("숨김 파일 보이기·숨기기", "th"), ("위 폴더 보기 (⌥⇧H)", "rootUp"), ("이 폴더를 맨 위로 (⌥⇧L)", "rootDown")] {
            let item = NSMenuItem(title: title, action: #selector(menuChosen(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = keys
            menu.addItem(item)
        }
        return menu
    }

    @objc func menuChosen(_ sender: NSMenuItem) {
        if table.clickedRow >= 0 { sidebar.tree.select(table.clickedRow) }
        switch sender.representedObject as! String {
        case "rootUp": sidebar.rootUp()
        case "rootDown": sidebar.rootDown()
        case let keys: for c in keys { sidebar.process(c) }
        }
        window?.makeFirstResponder(table)
    }

    // 폴더 이름 앞의 ▸ ▾를 누르면 펴고 접는다.
    @objc func clicked() {
        let row = table.clickedRow
        guard row >= 0, let event = NSApp.currentEvent,
              let view = table.view(atColumn: 0, row: row, makeIfNecessary: false) as? SidebarRowView,
              view.arrowContains(view.convert(event.locationInWindow, from: nil)) else { return }
        sidebar.clickArrow(row)
    }

    // 폴더는 펴고 접고, 파일은 연다.
    @objc func doubleClicked() {
        if table.clickedRow >= 0 { sidebar.doubleClick(table.clickedRow) }
    }

    // 폴더를 펴고 접어도 스크롤이 튀지 않도록 선택한 줄만 보이게 한다.
    func sync() {
        syncing = true
        table.reloadData()
        let selected = sidebar.tree.selected
        if selected < table.numberOfRows {
            table.selectRowIndexes(IndexSet(integer: selected), byExtendingSelection: false)
            table.scrollRowToVisible(selected)
        }
        syncing = false
        markSelectedRow()
        message.stringValue = sidebar.message
        message.isHidden = sidebar.message.isEmpty
        if !sidebar.tree.root.isEmpty { UserDefaults.standard.set(sidebar.tree.root, forKey: SidebarPane.rootKey) }
    }

    static let rootKey = "SidebarRoot"

    // 마지막으로 보던 사이드바의 맨 위 폴더. 없거나 지워졌으면 글 폴더에서 시작한다.
    static func lastRoot() -> String {
        if let saved = UserDefaults.standard.string(forKey: rootKey), !saved.isEmpty, FileManager.default.fileExists(atPath: saved) { return FileTreeModel.normalize(saved) }
        return FileTreeModel.normalize(NotesFolder.ensure().path)
    }

    func ask(_ label: String, _ initial: String, _ selectionLength: Int, _ accept: @escaping (String) -> Void) {
        promptAccept = accept
        promptLabel.stringValue = label
        promptField.stringValue = initial
        prompt.isHidden = false
        window?.makeFirstResponder(promptField)
        promptField.currentEditor()?.selectedRange = NSRange(location: 0, length: selectionLength)
    }

    func closePrompt() {
        promptAccept = nil
        prompt.isHidden = true
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)):
            let accept = promptAccept
            let input = promptField.stringValue
            closePrompt()
            window?.makeFirstResponder(table)
            accept?(input)
        case #selector(NSResponder.cancelOperation(_:)):
            closePrompt()
            window?.makeFirstResponder(table)
        default:
            return false
        }
        return true
    }

    func numberOfRows(in tableView: NSTableView) -> Int {
        sidebar.tree.items.count
    }

    // 사이드바를 열 때처럼 목록이 바뀌고 표를 아직 맞추기 전에 표가 그리면, 없는 줄은 그리지 않는다. 곧 sync가 다시 그린다.
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard row < sidebar.tree.items.count else { return nil }
        return SidebarRowView(sidebar.tree.items[row], selected: row == sidebar.tree.selected, iconColor: iconColor)
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        if !syncing && table.selectedRow >= 0 { sidebar.tree.select(table.selectedRow) }
        markSelectedRow()
    }

    // 커서 줄만 이름을 다 보여 주므로, 커서가 옮겨 가면 보이는 줄을 다시 맞춘다.
    func markSelectedRow() {
        table.enumerateAvailableRowViews { rowView, row in
            (rowView.view(atColumn: 0) as? SidebarRowView)?.selected = row == table.selectedRow
        }
    }
}

// 사이드바 한 줄. 폭이 바뀔 때마다 들여쓰기를 다시 정한다(SidebarRow.indent).
final class SidebarRowView: NSView {
    static let step = 14.0
    let label: NSTextField
    let marker = NSTextField(labelWithString: "…")
    let depth: Int
    let hasArrow: Bool
    private var rowFont = NSFont.systemFont(ofSize: 13)
    var selected: Bool { didSet { if selected != oldValue { needsLayout = true } } }
    // 줄의 글(화살표, 아이콘, 이름)과 그 글을 자르는 방식.
    private var text = NSAttributedString()
    private var breakMode: NSLineBreakMode?

    init(_ item: FileTreeItem, selected: Bool, iconColor: (String) -> NSColor) {
        depth = item.depth
        hasArrow = item.isDirectory && item.depth > 0
        self.selected = selected
        label = NSTextField(labelWithString: "")
        super.init(frame: .zero)
        let font = AppDelegate.writingFont(13)
        // 화살표, 종류별 아이콘(Nerd Font 글자, Doom의 nerd-icons), 이름. 지금 문서만 이름을 굵게 쓴다.
        let row = NSMutableAttributedString(string: "\(item.arrow.isEmpty ? " " : item.arrow) ", attributes: [.font: font, .foregroundColor: NSColor.labelColor])
        row.append(NSAttributedString(string: item.icon.glyph + " ", attributes: [.font: font, .foregroundColor: iconColor(item.icon.color)]))
        row.append(NSAttributedString(string: item.name, attributes: [.font: item.isCurrent ? font.bold : font, .foregroundColor: NSColor.labelColor]))
        text = row
        label.attributedStringValue = row
        rowFont = font
        marker.font = font
        marker.textColor = .tertiaryLabelColor
        toolTip = item.fullPath
        addSubview(marker)
        addSubview(label)
    }

    required init?(coder: NSCoder) {
        fatalError("코드에서만 만든다")
    }

    // 고른 줄은 이름이 넘치면 가운데를 잘라 확장자를 남긴다.
    override func layout() {
        super.layout()
        let size = label.intrinsicContentSize
        let markerWidth = marker.intrinsicContentSize.width
        let fit = SidebarRow.indent(depth: depth, step: SidebarRowView.step, textWidth: size.width, room: bounds.width, selected: selected, ellipsis: markerWidth)
        let y = ((bounds.height - size.height) / 2).rounded()
        marker.isHidden = !fit.elided
        marker.frame = NSRect(x: fit.indent - markerWidth, y: y, width: markerWidth, height: size.height)
        truncate(selected ? .byTruncatingMiddle : .byTruncatingTail)
        label.frame = NSRect(x: fit.indent, y: y, width: max(0, bounds.width - fit.indent), height: size.height)
    }

    // 넘치는 이름을 …로 자른다. 꾸민 글(attributedStringValue)은 칸의 lineBreakMode를 따르지 않고 글의 문단 모양을 따르는데,
    // 문단 모양이 없으면 단어에서 줄을 바꿔 둘째 줄로 넘어간 이름이 줄 높이 밖으로 잘려 보이지 않았다.
    private func truncate(_ mode: NSLineBreakMode) {
        guard breakMode != mode else { return }
        breakMode = mode
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = mode
        let styled = NSMutableAttributedString(attributedString: text)
        styled.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: 0, length: styled.length))
        label.attributedStringValue = styled
    }

    // 누른 곳이 폴더의 ▸ ▾ 위인가. 화살표가 작으므로 앞뒤로 조금 넉넉히 본다.
    func arrowContains(_ point: NSPoint) -> Bool {
        guard hasArrow else { return false }
        let width = ("▸ " as NSString).size(withAttributes: [.font: rowFont]).width
        return point.x >= label.frame.minX - 4 && point.x < label.frame.minX + width + 2
    }
}

extension NSFont {
    var bold: NSFont {
        NSFont(descriptor: fontDescriptor.withSymbolicTraits(.bold), size: pointSize) ?? self
    }
}

// 사이드바와 편집기를 나누는 칸. 평소에는 사이드바와 편집기의 배경 색 차이로만 나누고,
// 경계(양옆 2pt씩 5pt)에 마우스를 올리거나 끌 때만 1pt 줄(테마의 border 색)을 보여 준다.
// 사이드바를 닫으면 경계선과 끄는 자리를 모두 그리지 않고 편집기가 전체 폭을 채운다.
final class SidebarSplitView: NSView {
    static let dividerWidth: CGFloat = 1
    static let minPaneWidth: CGFloat = 120
    static let defaultSidebarWidth: CGFloat = 220

    let sidebar: NSView
    let content: NSView
    var sidebarWidth: CGFloat = SidebarSplitView.defaultSidebarWidth
    var lineColor: NSColor = .separatorColor {
        didSet { needsDisplay = true }
    }
    var panelColor: NSColor = .windowBackgroundColor {
        didSet { needsDisplay = true }
    }
    private(set) var hovering = false
    private var dragging = false
    private var dragOffset: CGFloat = 0
    private var dividerTrackingArea: NSTrackingArea?

    init(sidebar: NSView, content: NSView) {
        self.sidebar = sidebar
        self.content = content
        super.init(frame: .zero)
        sidebar.translatesAutoresizingMaskIntoConstraints = true
        content.translatesAutoresizingMaskIntoConstraints = true
        sidebar.autoresizingMask = []
        content.autoresizingMask = []
        addSubview(sidebar)
        addSubview(content)
    }

    required init?(coder: NSCoder) {
        fatalError("코드에서만 만든다")
    }

    override var isFlipped: Bool { true }

    var isSidebarOpen: Bool { !sidebar.isHidden }
    var dividerThickness: CGFloat { isSidebarOpen ? SidebarSplitView.dividerWidth : 0 }
    var dividerColor: NSColor { lineColor }
    var showsDivider: Bool { isSidebarOpen && (hovering || dragging) }

    func setHoveringDivider(_ on: Bool) {
        guard hovering != on else { return }
        hovering = on
        needsDisplay = true
    }

    func clampedWidth(_ width: CGFloat) -> CGFloat {
        let available = bounds.width - SidebarSplitView.dividerWidth
        guard available > 0 else { return max(width, SidebarSplitView.minPaneWidth) }
        let maxWidth = max(SidebarSplitView.minPaneWidth, available - SidebarSplitView.minPaneWidth)
        return min(max(width, SidebarSplitView.minPaneWidth), min(maxWidth, available)).rounded()
    }

    func setSidebarOpen(_ open: Bool) {
        sidebar.isHidden = !open
        if !open {
            hovering = false
            dragging = false
        }
        needsLayout = true
        layoutSubtreeIfNeeded()
        updateTrackingAreas()
        needsDisplay = true
        window?.invalidateCursorRects(for: self)
    }

    func setPosition(_ position: CGFloat, ofDividerAt _: Int) {
        sidebarWidth = clampedWidth(position)
        needsLayout = true
        layoutSubtreeIfNeeded()
        updateTrackingAreas()
        needsDisplay = true
        window?.invalidateCursorRects(for: self)
    }

    override func layout() {
        super.layout()
        guard isSidebarOpen else {
            content.frame = bounds
            updateTrackingAreas()
            return
        }
        let left = clampedWidth(sidebarWidth)
        sidebar.frame = NSRect(x: 0, y: 0, width: left, height: bounds.height)
        content.frame = NSRect(x: left + SidebarSplitView.dividerWidth, y: 0,
                               width: max(0, bounds.width - left - SidebarSplitView.dividerWidth), height: bounds.height)
        updateTrackingAreas()
    }

    override func resizeSubviews(withOldSize oldSize: NSSize) {
        needsLayout = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard isSidebarOpen else { return }
        (showsDivider ? lineColor : panelColor).setFill()
        NSRect(x: sidebar.frame.maxX, y: 0, width: SidebarSplitView.dividerWidth, height: bounds.height).fill()
    }

    private var dividerHitRect: NSRect {
        NSRect(x: sidebar.frame.maxX - 2, y: 0, width: 5, height: bounds.height)
    }

    private func hitsDivider(_ local: NSPoint) -> Bool {
        guard isSidebarOpen else { return false }
        let x = sidebar.frame.maxX
        return local.x >= x - 2 && local.x < x + 3
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        if bounds.contains(local), hitsDivider(local) { return self }
        return super.hitTest(point)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = dividerTrackingArea {
            removeTrackingArea(existing)
            dividerTrackingArea = nil
        }
        guard isSidebarOpen, bounds.height > 0 else { return }
        let area = NSTrackingArea(rect: dividerHitRect, options: [.mouseEnteredAndExited, .activeInKeyWindow], owner: self, userInfo: nil)
        addTrackingArea(area)
        dividerTrackingArea = area
    }

    override func resetCursorRects() {
        guard isSidebarOpen else { return }
        addCursorRect(dividerHitRect, cursor: .resizeLeftRight)
    }

    override func mouseEntered(with event: NSEvent) {
        setHoveringDivider(true)
    }

    override func mouseExited(with event: NSEvent) {
        setHoveringDivider(false)
    }

    override func mouseDown(with event: NSEvent) {
        let local = convert(event.locationInWindow, from: nil)
        dragging = hitsDivider(local)
        dragOffset = local.x - sidebar.frame.maxX
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard dragging, isSidebarOpen else { return }
        let local = convert(event.locationInWindow, from: nil)
        setPosition(local.x - dragOffset, ofDividerAt: 0)
    }

    override func mouseUp(with event: NSEvent) {
        dragging = false
        let local = convert(event.locationInWindow, from: nil)
        hovering = isSidebarOpen && bounds.contains(local) && hitsDivider(local)
        needsDisplay = true
    }
}

// 사이드바가 앱에 부탁하는 일.
extension AppDelegate: FileSidebarHost {
    var isSidebarOpen: Bool { !sidebarPane.isHidden }

    @objc func toggleSidebarPane() {
        if isSidebarOpen { closeSidebar() } else { openSidebar() }
    }

    func openSidebar() {
        let tree = sidebarPane.sidebar.tree
        tree.current = path?.path
        // 켠 뒤 처음 열 때는 작업 폴더(마지막으로 보던 맨 위 폴더)에서 시작한다. 보는 파일이 작업 폴더 밖에
        // 있어 사이드바에 보이지 않으면, 그 파일을 기준으로 다시 고른다(scopeFor).
        if let path {
            if tree.root.isEmpty || !tree.reveal(path.path) {
                tree.setRoot(scopeFor(path.deletingLastPathComponent().path))
                tree.reveal(path.path)
            }
        } else if tree.root.isEmpty {
            tree.setRoot(SidebarPane.lastRoot())
        } else {
            tree.refresh()
        }
        showSidebarPane()
        updateFileWatch()
    }

    // 글 폴더(MdPad의 기본 폴더)를 작업 폴더로 삼아 사이드바에 연다. 보던 문서는 그대로 둔다.
    // 바꾼 작업 폴더는 기억하므로 파일 찾기와 폴더에서 찾기, 다음 실행도 글 폴더에서 시작한다.
    @objc func openNotesFolder() {
        let tree = sidebarPane.sidebar.tree
        let notes = FileTreeModel.normalize(NotesFolder.ensure().path)
        tree.current = path?.path
        tree.setRoot(notes)
        if let path { tree.reveal(path.path) }
        showSidebarPane()
        updateFileWatch()
        notice("글 폴더를 엽니다: \(notes)")
    }

    func showSidebarPane() {
        // 켜자마자 지난번 사이드바를 되살릴 때는 창이 아직 자리를 잡지 않아 폭이 0이다. 먼저 자리를 잡게 한 뒤 연다.
        window.contentView?.layoutSubtreeIfNeeded()
        mainSplit.setSidebarOpen(true)
        sidebarPane.sync()
        window.makeFirstResponder(sidebarPane.table)
        scheduleSessionSave()
    }

    // 작업 폴더: 사이드바의 맨 위 폴더. 사이드바를 아직 열지 않았으면 마지막으로 보던 곳, 처음이면 글 폴더다.
    // 사이드바, 파일 찾기, 폴더 검색, /로 시작하는 링크가 모두 이 폴더를 기준으로 한다(VS Code의 폴더 열기, Obsidian의 보관함).
    func workFolder() -> String {
        let root = sidebarPane.sidebar.tree.root
        return root.isEmpty ? SidebarPane.lastRoot() : root
    }

    // folder에 있는 파일의 기준 폴더. 작업 폴더 안이면 작업 폴더이고, 밖이면 대신할 곳을 고른다:
    // Git 저장소 안이면 그 맨 위(.git이 있는 곳), 아니면 그 파일의 폴더다. 화면에는 작업 폴더라는 말만 쓴다.
    func scopeFor(_ folder: String) -> String {
        let work = workFolder()
        let folder = FileTreeModel.normalize(folder)
        return FileTree.isInside(folder, work) ? work : FileTreeModel.projectRoot(folder)
    }

    func closeSidebar() {
        sidebarPane.closePrompt()
        mainSplit.setSidebarOpen(false)
        window.makeFirstResponder(isDashboardOpen ? dashboard : view)
        scheduleSessionSave()
    }

    // 지금 문서가 바뀌면 사이드바의 굵은 표시도 따라간다.
    func refreshSidebarDocument() {
        sidebarPane.sidebar.tree.current = path?.path
        guard isSidebarOpen else { return }
        sidebarPane.sidebar.tree.refresh()
        sidebarPane.sync()
    }

    func openDocument(_ path: String) -> String? {
        view.vim?.recordJump()
        let problem = openFile(URL(fileURLWithPath: path))
        if problem == nil { window.makeFirstResponder(view) }
        return problem
    }

    func focusEditor() {
        window.makeFirstResponder(isDashboardOpen ? dashboard : view)
    }

    func askForText(_ label: String, _ initial: String, _ selectionLength: Int, _ accept: @escaping (String) -> Void) {
        sidebarPane.ask(label, initial, selectionLength, accept)
    }

    // 지우는 파일이나 폴더에 든 문서를 모두 묻는다.
    func beforeDeleting(_ path: String) -> Bool {
        documents.items.filter { $0.isInside(path) }.allSatisfy(confirmDiscard)
    }

    func afterDeleted(_ path: String) {
        for document in documents.items where document.isInside(path) { removeDocument(document) }
    }

    func documentMoved(_ from: String, _ to: String) {
        for document in documents.items where document.isInside(from) {
            document.path = URL(fileURLWithPath: to + String(document.path!.path.dropFirst(from.count)))
            saveRecoveryCopy(document)
        }
        sidebarPane.sidebar.tree.current = path?.path
        updateFileWatch()
        updateTitle()
    }

    // 자체 검사는 휴지통 대신 임시 폴더로 보낸다.
    func sendToTrash(_ path: String) -> Bool {
        let url = URL(fileURLWithPath: path)
        if CommandLine.arguments.contains("--self-test") {
            let trash = FileManager.default.temporaryDirectory.appendingPathComponent("mdpad-self-test-trash-\(UUID().uuidString)")
            return (try? FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)) != nil
                && (try? FileManager.default.moveItem(at: url, to: trash.appendingPathComponent(url.lastPathComponent))) != nil
        }
        return (try? FileManager.default.trashItem(at: url, resultingItemURL: nil)) != nil
    }

    func filesChanged(_ path: String) {
        pushLater(path)
    }

    func copyText(_ text: String) {
        writeClipboard(text)
    }

    func showKeys() {
        openKeySearch()
    }
}
