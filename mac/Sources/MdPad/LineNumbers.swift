import AppKit
import MdPadCore

// 편집기 왼쪽의 줄 번호 칸. 커서 줄은 글자색, 나머지는 흐린 색이다. 구역만 보기 중에는 구역의 첫 줄이 1이다.
final class LineNumberRuler: NSRulerView {
    static let gap: CGFloat = 14

    unowned let editor: EditorView
    private(set) var number = false
    private(set) var relative = false
    var lineColor = NSColor.secondaryLabelColor
    var caretLineColor = NSColor.textColor
    // 마지막으로 그린 커서 줄. 커서가 다른 줄로 갔을 때만 다시 그린다.
    private var drawnCaretLine = -1
    // 줄의 시작 위치. 글이 바뀌면 다시 센다.
    private var lines: LineIndex?
    private var linesKey: LinesKey?

    private struct LinesKey: Equatable {
        let storage: ObjectIdentifier
        let version: Int
        let base: Int
        let length: Int
    }

    init(_ editor: EditorView, in scroll: NSScrollView) {
        self.editor = editor
        super.init(scrollView: scroll, orientation: .verticalRuler)
        clientView = editor
        reservedThicknessForMarkers = 0
        reservedThicknessForAccessoryView = 0
        clipsToBounds = true
        NotificationCenter.default.addObserver(self, selector: #selector(scrolled), name: NSView.boundsDidChangeNotification, object: scroll.contentView)
        // 줄이 늘거나 줄면 편집기 높이가 바뀐다. Vim 명령처럼 글을 바로 고치는 편집도 여기로 안다.
        editor.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(resized), name: NSView.frameDidChangeNotification, object: editor)
    }

    required init(coder: NSCoder) {
        fatalError("코드에서만 만든다")
    }

    override var isFlipped: Bool { true }

    var isShown: Bool { number || relative }

    func set(number: Bool, relative: Bool) {
        self.number = number
        self.relative = relative
        scrollView?.rulersVisible = isShown
        fit()
        scrollView?.tile()
        (scrollView?.documentView as? EditorDocumentView)?.fit()
        needsDisplay = true
    }

    @objc private func resized() { refresh() }

    @objc private func scrolled() {
        if isShown { needsDisplay = true }
    }

    // 글이나 접힘이 바뀌었다. 자리 수가 바뀌면 칸 너비도 바꾼다.
    func refresh() {
        guard isShown else { return }
        fit()
        needsDisplay = true
    }

    // 커서가 다른 줄로 가면 다시 그린다. 상대 줄 번호는 모든 줄이 바뀐다.
    func caretMoved() {
        guard isShown, let buffer = editor.editor else { return }
        if caretLine(buffer, lineIndex(buffer)) != drawnCaretLine { needsDisplay = true }
    }

    private var font: NSFont { editor.font ?? .monospacedSystemFont(ofSize: 13, weight: .regular) }

    func fit() {
        guard isShown, let buffer = editor.editor else { return }
        let digits = LineNumbering.digits(lineIndex(buffer).count)
        let width = (String(repeating: "9", count: digits) as NSString).size(withAttributes: [.font: font]).width
        let thickness = ceil(width + LineNumberRuler.gap)
        guard ruleThickness != thickness else { return }
        ruleThickness = thickness
        scrollView?.tile()
        (scrollView?.documentView as? EditorDocumentView)?.fit()
    }

    private func lineIndex(_ buffer: EditorBuffer) -> LineIndex {
        let storage = editor.textStorage ?? NSTextStorage()
        let version = (editor.layoutManager as? HidingLayoutManager)?.editVersion ?? 0
        let key = LinesKey(storage: ObjectIdentifier(storage), version: version, base: buffer.base, length: storage.length)
        if let lines, linesKey == key { return lines }
        let made = LineIndex(buffer.text)
        lines = made
        linesKey = key
        return made
    }

    private func hiddenLines(_ buffer: EditorBuffer, _ lines: LineIndex) -> RangeSet {
        let length = buffer.text.length
        let folds = buffer.folds.closed.compactMap { fold -> Span? in
            fold.start >= 0 && fold.start < length ? (fold.start, min(fold.end, length)) : nil
        }
        return LineNumbering.hiddenLines(folds, lines)
    }

    private func caretLine(_ buffer: EditorBuffer, _ lines: LineIndex) -> Int {
        LineNumbering.visibleLine(hiddenLines(buffer, lines), lines.line(buffer.selectionStart))
    }

    struct Label {
        let text: String
        let isCaretLine: Bool
        // 편집기 기준. 번호의 글자 기준선이다.
        let baseline: CGFloat
    }

    // 지금 화면에 보이는 줄마다 쓸 번호. 숨은 줄과 줄바꿈된 줄의 둘째 조각부터는 없다.
    func visibleLabels() -> [Label] {
        guard isShown, let buffer = editor.editor, let layout = editor.layoutManager, let container = editor.textContainer,
              let storage = editor.textStorage else { return [] }

        let lines = lineIndex(buffer)
        let hidden = hiddenLines(buffer, lines)
        let caret = LineNumbering.visibleLine(hidden, lines.line(buffer.selectionStart))
        drawnCaretLine = caret
        let base = buffer.base
        let length = buffer.text.length
        let text = storage.string as NSString
        let origin = editor.textContainerOrigin
        var labels: [Label] = []

        func add(_ line: Int, _ baseline: CGFloat) {
            let label = LineNumbering.label(line, caretLine: caret, distance: LineNumbering.distance(hidden, line, caret), number: number, relative: relative)
            labels.append(Label(text: label, isCaretLine: line == caret, baseline: baseline + origin.y))
        }

        var visible = editor.visibleRect
        visible.origin.y -= origin.y
        let glyphs = layout.glyphRange(forBoundingRect: visible, in: container)
        var lastBaseline: CGFloat?
        layout.enumerateLineFragments(forGlyphRange: glyphs) { rect, _, _, range, _ in
            guard rect.height > 0 else { return }
            let start = layout.characterIndexForGlyph(at: range.location)
            // 글이 막 줄었는데 배치가 아직 옛 글의 것이면 글 끝을 넘는 위치가 온다. 그런 조각은 건너뛴다.
            guard start <= text.length else { return }
            guard start == 0 || text.character(at: start - 1) == 10 else { return }
            let index = start - base
            guard index >= 0, index <= length else { return }
            let baseline = layout.location(forGlyphAt: range.location).y
            lastBaseline = baseline
            add(lines.line(index), rect.minY + baseline)
        }

        // 글이 줄바꿈으로 끝나면 마지막 빈 줄은 따로 배치된다.
        let extra = layout.extraLineFragmentRect
        if extra.height > 0, base + length == storage.length, extra.intersects(visible) {
            add(lines.count, extra.minY + (lastBaseline ?? extra.height + font.descender))
        }
        return labels
    }

    override func draw(_ dirtyRect: NSRect) {
        // macOS 14부터 뷰는 제 영역 밖에도 그릴 수 있다. 영역 안만 칠해야 옆의 글을 덮지 않는다.
        editor.backgroundColor.setFill()
        dirtyRect.intersection(bounds).fill()
        let font = self.font
        for label in visibleLabels() {
            let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: label.isCaretLine ? caretLineColor : lineColor]
            let size = (label.text as NSString).size(withAttributes: attributes)
            let y = convert(NSPoint(x: 0, y: label.baseline), from: editor).y - font.ascender
            (label.text as NSString).draw(at: NSPoint(x: bounds.width - LineNumberRuler.gap / 2 - size.width, y: y), withAttributes: attributes)
        }
    }
}

extension AppDelegate {
    static let lineNumbersKey = "LineNumbers"
    static let relativeLineNumbersKey = "RelativeLineNumbers"

    // 처음에는 둘 다 꺼져 있다.
    func loadLineNumbers() {
        let defaults = UserDefaults.standard
        showLineNumbers(number: defaults.bool(forKey: AppDelegate.lineNumbersKey), relative: defaults.bool(forKey: AppDelegate.relativeLineNumbersKey))
    }

    @objc func toggleLineNumbers() { setLineNumbers(number: !lineNumbersShown.number, relative: lineNumbersShown.relative) }
    @objc func toggleRelativeLineNumbers() { setLineNumbers(number: lineNumbersShown.number, relative: !lineNumbersShown.relative) }

    // 줄 번호(Vim의 number)와 상대 줄 번호(relativenumber). 둘은 따로 켜고 끄며, 다음 실행에도 기억한다.
    func setLineNumbers(number: Bool?, relative: Bool?) {
        let number = number ?? lineNumbersShown.number
        let relative = relative ?? lineNumbersShown.relative
        showLineNumbers(number: number, relative: relative)
        UserDefaults.standard.set(number, forKey: AppDelegate.lineNumbersKey)
        UserDefaults.standard.set(relative, forKey: AppDelegate.relativeLineNumbersKey)
        switch (number, relative) {
        case (true, true): notice("줄 번호와 상대 줄 번호를 보여 줍니다.")
        case (true, false): notice("줄 번호를 보여 줍니다.")
        case (false, true): notice("상대 줄 번호를 보여 줍니다.")
        default: notice("줄 번호를 감춥니다.")
        }
    }

    func showLineNumbers(number: Bool, relative: Bool) {
        lineNumbersShown = (number, relative)
        for pane in panes { pane.lineNumbers.set(number: number, relative: relative) }
        lineNumbersMenuItem?.state = number ? .on : .off
        relativeLineNumbersMenuItem?.state = relative ? .on : .off
    }
}
