import AppKit
import MdPadCore

// 편집 칸(Vim의 창) 하나. 칸마다 편집기, 배치, 편집 버퍼, 줄 번호, 꾸밈 기호를 따로 두고, 문서는 칸끼리 나눠 쓴다.
// 같은 문서를 두 칸에 띄우면 두 배치가 한 글(NSTextStorage)을 함께 본다. Windows의 EditorPane과 같다.
final class EditorPane {
    let layout = HidingLayoutManager()
    let view: EditorView
    let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 450, height: 600))
    // 칸을 나누었을 때만 보이는 문서 이름 줄.
    let label = NSTextField(labelWithString: "")
    let root = PaneRootView()
    var lineNumbers: LineNumberRuler!
    var editor: EditorBuffer!
    var document: OpenDocument!
    // Vim 입력 모드에서 제목을 본문 크기로 두는 줄(EditorLook).
    var rawLine: NSRange?
    // 이미지 파일을 연 문서는 편집기 위에 그림을 덮어 보여 준다.
    let cover = ImageCover()
    // 버전을 견줄 때 다른 곳의 자리(ChangeMarks).
    private(set) var changeMarks: [NSRange] = []
    private var imageObserver: NSObjectProtocol?

    init() {
        let container = NSTextContainer(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        NSTextStorage().addLayoutManager(layout)
        layout.addTextContainer(container)
        view = EditorView(frame: NSRect(x: 0, y: 0, width: 900, height: 600), textContainer: container)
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

        scroll.documentView = EditorDocumentView(view)
        scroll.hasVerticalScroller = true
        scroll.contentView.postsBoundsChangedNotifications = true
        lineNumbers = LineNumberRuler(view, in: scroll)
        scroll.verticalRulerView = lineNumbers
        scroll.hasVerticalRuler = true

        label.font = .systemFont(ofSize: 11)
        label.lineBreakMode = .byTruncatingMiddle
        label.isHidden = true
        root.label = label
        root.scroll = scroll
        root.cover = cover
        root.addSubview(label)
        root.addSubview(scroll)
        root.addSubview(cover)
        cover.isHidden = true
        // 그림을 눌러도 이 칸이 지금 칸이 된다. 키는 그 아래의 편집기가 받는다.
        cover.onClick = { [unowned self] in view.window?.makeFirstResponder(view) }
        imageObserver = NotificationCenter.default.addObserver(forName: ImageCache.changed, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            layout.picturesChanged()
            if !cover.isHidden { showImage() }
        }
    }

    var store: TextViewStore { document.state.store as! TextViewStore }

    var isShowing: Bool { document != nil }

    // 이 칸에 문서를 띄운다. 처음이면 편집 버퍼를 만든다.
    func show(_ next: OpenDocument) {
        document = next
        if let editor { editor.switchTo(next.state) } else { editor = EditorBuffer(document: next.state) }
        attachStorage()
        showImage()
        loadReadingMarks()
    }

    func loadReadingMarks() {
        let notes = ReadingNotes.read(for: document?.path?.path).filter { !$0.done && !$0.quote.isEmpty }
        layout.setReadingNotes(notes)
    }

    func setChangeMarks(_ marks: [NSRange]) -> Bool {
        guard marks != changeMarks else { return false }
        changeMarks = marks
        return true
    }

    // 그림 파일이 바뀌었을 수 있을 때(다른 프로그램에서 돌아왔을 때). 다시 그리면서 파일을 한 번 더 본다.
    func refreshImages() {
        showImage()
        layout.recheckPictures()
    }

    // 문서가 이미지 파일이면 그림을 덮어 보여 주고, 아니면 걷는다. 그림을 띄운 동안에는 그 아래의 빈 글을 고치지 못하게 한다.
    func showImage() {
        let path = document?.isImage == true ? document.path?.path : nil
        cover.isHidden = path == nil
        view.isEditable = path == nil
        editor?.readOnly = path != nil
        guard let path else {
            cover.show(nil, note: "")
            return
        }

        // 그림은 뒤에서 읽는다. 다 읽으면 ImageCache.changed로 다시 부른다.
        let picture = ImageCache.get(path)
        cover.show(picture, note: picture.map { "\($0.width) × \($0.height)" } ?? (ImageCache.isLoading(path) ? "" : "이 그림은 보여 줄 수 없습니다."))
    }

    // 배치를 이 칸의 문서의 글로 옮긴다. replaceTextStorage는 같은 글을 보는 다른 칸의 배치까지 옮기므로 하나만 뗀다.
    func attachStorage() {
        let store = self.store
        if layout.textStorage !== store.storage {
            layout.textStorage?.removeLayoutManager(layout)
            store.storage.addLayoutManager(layout)
        }
        store.view = view
    }

    // 칸을 닫는다. 문서는 문서 목록에 남는다.
    func close() {
        if let imageObserver { NotificationCenter.default.removeObserver(imageObserver) }
        editor.detach()
        layout.textStorage?.removeLayoutManager(layout)
        root.removeFromSuperview()
    }
}

// 칸 나누기, 옮기기, 닫기. 편집 명령과 찾기는 지금 칸(focused)을 따른다.
extension AppDelegate {
    // 칸을 만들고 앱에 잇는다. 줄 번호와 글 모양, 테마, 글자 크기는 다른 칸과 같게 둔다.
    func makePane() -> EditorPane {
        let pane = EditorPane()
        let view = pane.view
        view.delegate = self
        view.onVimChanged = { [unowned self] in
            updateStatus()
            updateShownLine()
        }
        view.onMouseUp = { [unowned self, unowned pane] in updateShownLine(pane) }
        view.onOptionKey = { [unowned self] in handleOptionKey($0) }
        view.onEscapeWithoutVim = { [unowned self] in
            guard isZen else { return false }
            exitZen()
            return true
        }
        // 마우스로 누르거나 Ctrl+W로 옮겨 오면 그 칸이 지금 칸이 된다.
        view.onFocus = { [unowned self, unowned pane] in usePane(pane) }
        view.vim = focused?.view.vim
        panes.append(pane)
        return pane
    }

    // 칸의 편집 버퍼를 앱에 잇는다. 처음 문서를 띄운 뒤에 부른다.
    func connect(_ pane: EditorPane) {
        let editor = pane.editor!
        editor.display = self
        editor.onSwitch = { [unowned pane] _ in pane.attachStorage() }
        pane.view.editor = editor
        pane.layout.editor = editor
        editor.onHighlightChanged = { [unowned self, unowned pane] in applyHighlights(pane) }
        editor.onVisibilityChanged = { [unowned self, unowned pane] in
            pane.layout.refresh()
            pane.lineNumbers.refresh()
            // 접기는 제목을 바꾸지 않는다. 제목은 저장 여부를 보려고 글 전체를 비교하므로 큰 문서에서는 이것도 몇 ms 걸린다.
            if pane === focused && editor.isNarrowed != titleShowsNarrow { updateTitle() }
        }
        pane.lineNumbers.set(number: lineNumbersShown.number, relative: lineNumbersShown.relative)
        applyTheme(to: pane)
        applyFontSize(to: pane)
    }

    // pane을 지금 칸으로 삼는다. Vim, 탭, 창 제목, 사이드바가 그 칸의 문서를 따라간다.
    func usePane(_ pane: EditorPane) {
        guard pane !== focused, panes.contains(where: { $0 === pane }) else { return }
        let previous = focused!
        if previous.view.hasMarkedText() { previous.view.unmarkText() }
        if previous.rawLine != nil {
            previous.rawLine = nil
            applyLookFonts()
        }
        if findBar.isOpen { previous.editor.highlight(nil) }
        previousPane = previous

        focused = pane
        pane.store.view = pane.view
        view.vim?.useEditor(pane.editor)
        documents.use(pane.document)
        afterDocumentShown()
        updatePaneLabels()
    }

    // 지금 칸으로 삼고 키보드 포커스도 옮긴다.
    func enterPane(_ pane: EditorPane) {
        usePane(pane)
        window.makeFirstResponder(pane.view)
    }

    // 칸을 나누었을 때만 칸마다 문서 이름을 보여 준다. 지금 칸의 이름은 굵게 쓴다.
    func updatePaneLabels() {
        let split = panes.count > 1
        updateTitleStrip()
        refreshCompare()
        for pane in panes {
            pane.label.isHidden = !split
            pane.root.needsLayout = true
            guard split else { continue }
            pane.label.stringValue = (pane.document.isDirty ? "*" : "") + pane.document.name
            pane.label.font = pane === focused ? .boldSystemFont(ofSize: 11) : .systemFont(ofSize: 11)
            pane.label.textColor = pane === focused ? color("link", .controlAccentColor) : color("muted", .secondaryLabelColor)
        }
    }

    // Doom Emacs처럼 새 칸은 오른쪽이나 아래에 생기고, 새 칸으로 간다. 새 칸은 지금 문서를 같은 자리에서 띄운다.
    // path가 있으면 새 칸에 그 파일을 연다(:vs 파일).
    @discardableResult
    func splitPane(sideBySide: Bool, path: String?) -> String? {
        let from = focused!
        if from.view.hasMarkedText() { from.view.unmarkText() }
        let caret = from.view.selectedRange()
        let top = from.scroll.contentView.bounds.origin
        from.editor.current.caret = caret.location
        let pane = makePane()
        pane.show(from.document)
        connect(pane)
        // 새 칸이 붙이면서 문서의 글을 보여 주는 편집기가 바뀌었으므로 원래 칸으로 돌려 둔다.
        from.store.view = from.view

        // 같은 쪽으로 나눈 칸 안이면 그 자리를 반으로 나누고, 아니면 지금 칸 자리에 새 칸 묶음을 놓는다.
        if let grid = from.root.superview as? SplitGrid, grid.sideBySide == sideBySide {
            grid.insert(pane.root, after: from.root)
        } else {
            let grid = SplitGrid(sideBySide: sideBySide)
            replaceInLayout(from.root, grid)
            grid.insert(from.root, after: nil)
            grid.insert(pane.root, after: from.root)
        }

        enterPane(pane)
        pane.view.setSelectedRange(caret)
        pane.scroll.contentView.scroll(to: top)
        pane.scroll.reflectScrolledClipView(pane.scroll.contentView)
        updatePaneLabels()
        return path.flatMap { openPath($0) }
    }

    // 지금 칸을 닫고 바로 전 칸으로 간다. 칸에 띄운 문서는 닫지 않는다. 마지막 칸이면 false.
    @discardableResult
    func closePane() -> Bool {
        guard panes.count > 1 else { return false }
        let pane = focused!
        let order = orderedPanes()
        let index = order.firstIndex { $0 === pane }!
        let next = previousPane.flatMap { previous in panes.contains { $0 === previous } && previous !== pane ? previous : nil } ?? order[index > 0 ? index - 1 : 1]

        // 칸을 떼기 전에 다른 칸으로 옮겨야 떼면서 생기는 일이 닫는 칸을 지금 칸으로 보지 않는다.
        enterPane(next)
        panes.removeAll { $0 === pane }
        let grid = pane.root.superview as? SplitGrid
        grid?.remove(pane.root)
        pane.close()
        if let grid, grid.items.count == 1, let only = grid.items.first {
            grid.remove(only)
            replaceInLayout(grid, only)
        }
        if previousPane === pane { previousPane = nil }
        next.store.view = next.view
        updatePaneLabels()
        return true
    }

    // 지금 칸만 남긴다(Ctrl+W o). 다른 칸에 띄운 문서는 문서 목록에 남는다. 이미 하나뿐이면 false.
    @discardableResult
    func onlyPane() -> Bool {
        guard panes.count > 1 else { return false }
        let keep = focused!
        for pane in panes where pane !== keep { pane.close() }
        panes = [keep]
        keep.root.removeFromSuperview()
        paneHost.subviews.forEach { $0.removeFromSuperview() }
        place(keep.root, in: paneHost)
        previousPane = nil
        keep.store.view = keep.view
        window.makeFirstResponder(keep.view)
        updatePaneLabels()
        return true
    }

    func equalizePanes() {
        (paneHost.subviews.first as? SplitGrid)?.equalize()
    }

    // old가 있던 자리에 replacement를 놓는다.
    func replaceInLayout(_ old: NSView, _ replacement: NSView) {
        if let grid = old.superview as? SplitGrid {
            grid.replace(old, with: replacement)
        } else {
            old.removeFromSuperview()
            place(replacement, in: paneHost)
        }
    }

    // 칸을 놓는 자리를 꽉 채운다.
    func place(_ child: NSView, in host: NSView) {
        child.translatesAutoresizingMaskIntoConstraints = true
        child.frame = host.bounds
        child.autoresizingMask = [.width, .height]
        host.addSubview(child)
    }

    // 화면에 놓인 차례(왼쪽에서 오른쪽, 위에서 아래). Ctrl+W w가 이 차례로 돈다.
    func orderedPanes() -> [EditorPane] {
        var order: [EditorPane] = []
        func walk(_ element: NSView) {
            if let grid = element as? SplitGrid {
                grid.items.forEach(walk)
            } else if let pane = panes.first(where: { $0.root === element }) {
                order.append(pane)
            }
        }
        paneHost.subviews.forEach(walk)
        return order
    }

    // h j k l은 그쪽 칸으로, w W는 다음·이전 칸으로, p는 바로 전 칸으로 간다. 갈 칸이 없으면 false.
    func focusPane(_ direction: Character) -> Bool {
        let order = orderedPanes()
        guard order.count > 1, let index = order.firstIndex(where: { $0 === focused }) else { return false }
        let target: EditorPane?
        switch direction {
        case "w": target = order[(index + 1) % order.count]
        case "W": target = order[(index - 1 + order.count) % order.count]
        case "p": target = previousPane.flatMap { previous in panes.contains { $0 === previous } ? previous : nil }
        default: target = neighbor(direction)
        }
        guard let target else { return false }
        enterPane(target)
        return true
    }

    // h j k l 쪽으로 맞닿은 칸. 여럿이면 커서가 있는 높이(좌우로 갈 때)나 가로 자리(위아래로 갈 때)에 가장 가까운 칸이다.
    func neighbor(_ direction: Character) -> EditorPane? {
        func bounds(_ pane: EditorPane) -> NSRect { pane.root.convert(pane.root.bounds, to: paneHost) }
        let from = bounds(focused)
        var aim = NSPoint(x: from.midX, y: from.midY)
        let caret = view.firstRect(forCharacterRange: NSRange(location: view.selectedRange().location, length: 0), actualRange: nil)
        if let window = view.window, caret.height > 0 {
            let inWindow = window.convertFromScreen(caret)
            aim = paneHost.convert(NSPoint(x: inWindow.minX, y: inWindow.midY), from: nil)
        }
        let sideways = direction == "h" || direction == "l"
        // paneHost는 아래가 0이다. 위쪽 칸은 y가 크다.
        var best: EditorPane?
        var bestGap = CGFloat.greatestFiniteMagnitude, bestOff = CGFloat.greatestFiniteMagnitude
        for pane in panes where pane !== focused {
            let to = bounds(pane)
            let gap: CGFloat
            switch direction {
            case "h": gap = from.minX - to.maxX
            case "l": gap = to.minX - from.maxX
            case "k": gap = to.minY - from.maxY
            default: gap = from.minY - to.maxY
            }
            let overlaps = sideways ? to.minY < from.maxY && to.maxY > from.minY : to.minX < from.maxX && to.maxX > from.minX
            if gap.rounded() < -1 || !overlaps { continue }
            func outside(_ value: CGFloat, _ low: CGFloat, _ high: CGFloat) -> CGFloat { value < low ? low - value : value > high ? value - high : 0 }
            let off = sideways ? outside(aim.y, to.minY, to.maxY) : outside(aim.x, to.minX, to.maxX)
            if gap.rounded() < bestGap || (gap.rounded() == bestGap && off < bestOff) {
                best = pane
                bestGap = gap.rounded()
                bestOff = off
            }
        }
        return best
    }

    @objc func splitPaneRight() { splitPane(sideBySide: true, path: nil) }
    @objc func splitPaneDown() { splitPane(sideBySide: false, path: nil) }
    @objc func closePaneCommand() { if !closePane() { notice("마지막 칸은 닫지 않습니다.") } }
    @objc func onlyPaneCommand() { onlyPane() }
    @objc func equalizePanesCommand() { equalizePanes() }
    @objc func nextPaneCommand() { _ = focusPane("w") }
}

// 칸 하나의 화면: 칸을 나누었을 때 위에 문서 이름 줄, 그 아래 편집기. 칸 나누기는 프레임으로 놓으므로 자동 배치를 쓰지 않는다.
final class PaneRootView: NSView {
    weak var label: NSTextField?
    weak var scroll: NSScrollView?
    weak var cover: NSView?

    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        let labelHeight: CGFloat = label?.isHidden == false ? 18 : 0
        label?.frame = NSRect(x: 8, y: 2, width: max(0, bounds.width - 16), height: max(0, labelHeight - 2))
        scroll?.frame = NSRect(x: 0, y: labelHeight, width: bounds.width, height: max(0, bounds.height - labelHeight))
        cover?.frame = scroll?.frame ?? bounds
    }

    override func resizeSubviews(withOldSize oldSize: NSSize) {
        needsLayout = true
    }
}

// 칸들을 좌우(sideBySide)나 위아래로 늘어놓는 묶음. 칸마다 비율을 두고, 사이 막대를 끌어 크기를 바꾼다.
// 묶음 안에 또 다른 묶음이 들어갈 수 있다. Windows의 SplitGrid와 같다.
final class SplitGrid: NSView {
    static let divider: CGFloat = 1
    let sideBySide: Bool
    private(set) var items: [NSView] = []
    private var weights: [CGFloat] = []
    private var dragging: Int?

    init(sideBySide: Bool) {
        self.sideBySide = sideBySide
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) {
        fatalError("코드에서만 만든다")
    }

    override var isFlipped: Bool { true }

    // after 다음 자리에 넣는다. after의 몫을 반으로 나눠 새 칸에 준다. after가 없으면 맨 앞에 넣는다.
    func insert(_ view: NSView, after: NSView?) {
        view.autoresizingMask = []
        addSubview(view)
        if let after, let index = items.firstIndex(of: after) {
            let half = weights[index] / 2
            weights[index] = half
            items.insert(view, at: index + 1)
            weights.insert(half, at: index + 1)
        } else {
            items.insert(view, at: 0)
            weights.insert(1, at: 0)
        }
        needsLayout = true
    }

    func remove(_ view: NSView) {
        guard let index = items.firstIndex(of: view) else { return }
        let freed = weights.remove(at: index)
        items.remove(at: index)
        view.removeFromSuperview()
        if !weights.isEmpty { weights[max(0, index - 1)] += freed }
        needsLayout = true
    }

    func replace(_ old: NSView, with new: NSView) {
        guard let index = items.firstIndex(of: old) else { return }
        old.removeFromSuperview()
        new.autoresizingMask = []
        addSubview(new)
        items[index] = new
        needsLayout = true
    }

    // 칸 크기를 똑같이 맞춘다. 안쪽 묶음도 맞춘다.
    func equalize() {
        weights = Array(repeating: 1, count: items.count)
        for case let inner as SplitGrid in items { inner.equalize() }
        needsLayout = true
    }

    private var length: CGFloat { (sideBySide ? bounds.width : bounds.height) - SplitGrid.divider * CGFloat(max(0, items.count - 1)) }

    override func layout() {
        super.layout()
        let total = weights.reduce(0, +)
        var at: CGFloat = 0
        for (index, item) in items.enumerated() {
            let size = total > 0 ? (length * weights[index] / total).rounded() : 0
            let end = index == items.count - 1 ? (sideBySide ? bounds.width : bounds.height) : at + size
            item.frame = sideBySide
                ? NSRect(x: at, y: 0, width: max(0, end - at), height: bounds.height)
                : NSRect(x: 0, y: at, width: bounds.width, height: max(0, end - at))
            at = end + SplitGrid.divider
        }
    }

    override func resizeSubviews(withOldSize oldSize: NSSize) {
        needsLayout = true
    }

    // 사이 막대. 칸 사이의 1포인트 자리를 칠하고, 그 둘레를 끌 수 있다.
    override func draw(_ dirtyRect: NSRect) {
        NSColor.separatorColor.setFill()
        for item in items.dropLast() {
            let rect = sideBySide
                ? NSRect(x: item.frame.maxX, y: 0, width: SplitGrid.divider, height: bounds.height)
                : NSRect(x: 0, y: item.frame.maxY, width: bounds.width, height: SplitGrid.divider)
            rect.fill()
        }
    }

    private func dividerIndex(at point: NSPoint) -> Int? {
        for (index, item) in items.dropLast().enumerated() {
            let edge = sideBySide ? item.frame.maxX : item.frame.maxY
            if abs((sideBySide ? point.x : point.y) - edge) <= 4 { return index }
        }
        return nil
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        if bounds.contains(local), dividerIndex(at: local) != nil { return self }
        return super.hitTest(point)
    }

    override func resetCursorRects() {
        for (index, item) in items.dropLast().enumerated() {
            _ = index
            let rect = sideBySide
                ? NSRect(x: item.frame.maxX - 3, y: 0, width: 7, height: bounds.height)
                : NSRect(x: 0, y: item.frame.maxY - 3, width: bounds.width, height: 7)
            addCursorRect(rect, cursor: sideBySide ? .resizeLeftRight : .resizeUpDown)
        }
    }

    override func mouseDown(with event: NSEvent) {
        dragging = dividerIndex(at: convert(event.locationInWindow, from: nil))
    }

    // 막대를 끌면 앞뒤 두 칸의 몫만 바꾼다.
    override func mouseDragged(with event: NSEvent) {
        guard let index = dragging else { return }
        let point = convert(event.locationInWindow, from: nil)
        let start = sideBySide ? items[index].frame.minX : items[index].frame.minY
        let end = sideBySide ? items[index + 1].frame.maxX : items[index + 1].frame.maxY
        let position = min(max(sideBySide ? point.x : point.y, start + 80), end - 80)
        let pair = weights[index] + weights[index + 1]
        let span = end - start - SplitGrid.divider
        guard span > 0 else { return }
        weights[index] = pair * (position - start) / span
        weights[index + 1] = pair - weights[index]
        needsLayout = true
        window?.invalidateCursorRects(for: self)
    }

    override func mouseUp(with event: NSEvent) {
        dragging = nil
    }
}

// 이미지 파일을 연 문서의 칸에 덮는 그림과 크기. 그림은 칸에 맞춰 줄이고, 원래 크기보다 키우지는 않는다. Windows의 EditorPane.ShowImage와 같다.
final class ImageCover: NSView {
    let imageView = NSImageView()
    let note = NSTextField(labelWithString: "")
    var onClick: (() -> Void)?
    var background = NSColor.textBackgroundColor {
        didSet { needsDisplay = true }
    }

    init() {
        super.init(frame: .zero)
        imageView.imageScaling = .scaleProportionallyDown
        imageView.imageAlignment = .alignCenter
        imageView.setAccessibilityIdentifier("ImageView")
        note.alignment = .center
        note.font = .systemFont(ofSize: 12)
        note.setAccessibilityIdentifier("ImageNote")
        addSubview(imageView)
        addSubview(note)
    }

    required init?(coder: NSCoder) {
        fatalError("코드에서만 만든다")
    }

    override var isFlipped: Bool { true }

    func show(_ picture: ImageCache.Picture?, note text: String) {
        imageView.image = picture?.image
        note.stringValue = text
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let noteHeight: CGFloat = 26
        note.frame = NSRect(x: 12, y: max(0, bounds.height - noteHeight), width: max(0, bounds.width - 24), height: 16)
        imageView.frame = NSRect(x: 16, y: 16, width: max(0, bounds.width - 32), height: max(0, bounds.height - noteHeight - 16))
    }

    override func draw(_ dirtyRect: NSRect) {
        background.setFill()
        dirtyRect.fill()
    }

    // 그림과 글자 위를 눌러도 이 뷰가 받는다.
    override func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point) == nil ? nil : self
    }

    override func mouseDown(with event: NSEvent) {
        onClick?()
    }
}
