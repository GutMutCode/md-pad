import AppKit
import Carbon.HIToolbox
import MdPadCore

// 접힘과 구역 밖의 글을 화면에서 숨긴다. TextKit 2는 화면에 보이는 곳만 배치하므로, 큰 문서에서도 접고 펴는 시간이
// 문서 길이에 따라 늘지 않는다(Emacs가 창에 보이는 줄만 다시 그리는 것과 같다). 숨긴 줄은 문단(줄) 째로 배치에서 뺀다.
// 이 앱의 NSTextView에서 layoutManager를 읽으면 TextKit 1로 바뀌어 이 이점이 사라지므로 읽지 않는다.
final class EditorLayout: NSObject, NSTextContentStorageDelegate {
    let textLayoutManager = NSTextLayoutManager()
    let contentStorage = NSTextContentStorage()
    weak var editor: EditorBuffer?
    private(set) var hidden: [NSRange] = []
    // 배치할 때 문단마다 묻는다. 접힌 곳이 수백 개여도 빨리 찾도록 합쳐서 정렬해 둔다.
    private var hiddenSet = RangeSet([])
    var placeholderColor = NSColor.secondaryLabelColor

    override init() {
        super.init()
        contentStorage.addTextLayoutManager(textLayoutManager)
        contentStorage.delegate = self
    }

    var textStorage: NSTextStorage? { contentStorage.textStorage }
    var textView: NSTextView? { textLayoutManager.textContainer?.textView }

    // 편집기에 다른 문서의 글을 올린다.
    func show(_ storage: NSTextStorage) {
        contentStorage.textStorage = storage
    }

    func isHidden(_ index: Int) -> Bool {
        hiddenSet.contains(index)
    }

    // 숨긴 줄은 줄바꿈까지 통째로 숨겨야 빈 줄이 남지 않는다. 글이 거기서 끝나면 제목 줄의 줄바꿈을 대신 숨긴다.
    // 문단은 시작 위치가 이 범위에 들면 숨는다.
    func recalculate() {
        guard let editor else { return }
        let text = editor.store.text
        var ranges: [NSRange] = []
        for fold in editor.folds.closedInDocument {
            let after = EditorLayout.newlineLength(text, fold.end)
            let start = after > 0 ? fold.start + EditorLayout.newlineLength(text, fold.start) : fold.start
            ranges.append(NSRange(location: start, length: fold.end + after - start))
        }
        if let narrow = editor.narrow {
            ranges.append(NSRange(location: 0, length: narrow.start))
            ranges.append(NSRange(location: narrow.end, length: text.length - narrow.end))
        }
        hidden = ranges.filter { $0.length > 0 }
        hiddenSet = RangeSet(hidden.map { ($0.location, NSMaxRange($0)) })
    }

    static func newlineLength(_ text: NSString, _ i: Int) -> Int {
        guard i < text.length else { return 0 }
        let c = text.character(at: i)
        if c == 10 { return 1 }
        return c == 13 && i + 1 < text.length && text.character(at: i + 1) == 10 ? 2 : 0
    }

    func refresh() {
        recalculate()
        guard let storage = textStorage else { return }

        // 글을 지우다 접힘이 사라진 경우다. 편집이 끝나기 전에는 배치를 건드릴 수 없다.
        if !storage.editedMask.isEmpty {
            DispatchQueue.main.async { [weak self] in self?.refresh() }
            return
        }

        // 무르기만 하고 실제 배치는 보이는 곳만 한다.
        textLayoutManager.invalidateLayout(for: textLayoutManager.documentRange)
        textLayoutManager.textViewportLayoutController.layoutViewport()
        textView?.needsDisplay = true
        (textView as? EditorView)?.updateBlockCursor()
    }

    func textContentManager(
        _ textContentManager: NSTextContentManager,
        shouldEnumerate textElement: NSTextElement,
        options: NSTextContentManager.EnumerationOptions = []
    ) -> Bool {
        guard !hiddenSet.isEmpty, let range = textElement.elementRange else { return true }
        return !hiddenSet.contains(offset(range.location))
    }

    // MARK: 위치와 화면

    func location(_ index: Int) -> NSTextLocation? {
        contentStorage.location(contentStorage.documentRange.location, offsetBy: max(0, min(index, textStorage?.length ?? 0)))
    }

    func offset(_ location: NSTextLocation) -> Int {
        contentStorage.offset(from: contentStorage.documentRange.location, to: location)
    }

    func ensureAll() {
        textLayoutManager.ensureLayout(for: textLayoutManager.documentRange)
    }

    // 문단의 화면 줄. 글 끝 줄바꿈 뒤의 빈 줄은 문단이 그것뿐일 때만 친다.
    static func lines(_ fragment: NSTextLayoutFragment) -> [NSTextLineFragment] {
        let lines = fragment.textLineFragments
        let real = lines.filter { $0.characterRange.length > 0 }
        return real.isEmpty ? Array(lines.prefix(1)) : real
    }

    // 위치가 든 문단과 화면 줄. 글 끝이면 마지막 문단의 마지막 줄이다.
    func lineFragment(at index: Int) -> (fragment: NSTextLayoutFragment, line: NSTextLineFragment, column: Int)? {
        let length = textStorage?.length ?? 0
        let index = max(0, min(index, length))
        guard let location = location(index) else { return nil }
        textLayoutManager.ensureLayout(for: NSTextRange(location: location))
        var fragment = textLayoutManager.textLayoutFragment(for: location)
        if fragment == nil {
            textLayoutManager.enumerateTextLayoutFragments(from: contentStorage.documentRange.endLocation, options: [.reverse, .ensuresLayout]) {
                fragment = $0
                return false
            }
        }
        guard let fragment else { return nil }
        let column = index - offset(fragment.rangeInElement.location)
        let all = fragment.textLineFragments
        let line = all.last { $0.characterRange.location <= column && ($0.characterRange.length > 0 || $0 === all.first) } ?? all.first
        return line.map { (fragment, $0, column) }
    }

    // 화면 줄의 사각형. 글 상자 기준이다.
    static func rect(_ fragment: NSTextLayoutFragment, _ line: NSTextLineFragment) -> NSRect {
        line.typographicBounds.offsetBy(dx: fragment.layoutFragmentFrame.minX, dy: fragment.layoutFragmentFrame.minY)
    }

    func lineRect(at index: Int) -> NSRect? {
        lineFragment(at: index).map { EditorLayout.rect($0.fragment, $0.line) }
    }

    // 글자가 그려진 사각형. 글 상자 기준이다.
    func characterRect(_ range: NSRange) -> NSRect? {
        guard let start = location(range.location), let end = location(NSMaxRange(range)), let textRange = NSTextRange(location: start, end: end) else { return nil }
        textLayoutManager.ensureLayout(for: textRange)
        var result: NSRect?
        textLayoutManager.enumerateTextSegments(in: textRange, type: .standard, options: [.rangeNotRequired]) { _, frame, _, _ in
            result = result.map { $0.union(frame) } ?? frame
            return true
        }
        return result
    }

    // 다음(앞) 화면 줄. 숨긴 문단은 배치에 없으므로 저절로 건너뛴다.
    func neighbor(_ fragment: NSTextLayoutFragment, _ line: NSTextLineFragment, forward: Bool) -> (NSTextLayoutFragment, NSTextLineFragment)? {
        let lines = EditorLayout.lines(fragment)
        if let i = lines.firstIndex(where: { $0 === line }) {
            let j = forward ? i + 1 : i - 1
            if lines.indices.contains(j) { return (fragment, lines[j]) }
        }
        var found: NSTextLayoutFragment?
        let from = forward ? fragment.rangeInElement.endLocation : fragment.rangeInElement.location
        textLayoutManager.enumerateTextLayoutFragments(from: from, options: forward ? [.ensuresLayout] : [.reverse, .ensuresLayout]) {
            if $0 === fragment || (!forward && $0.rangeInElement.location.compare(fragment.rangeInElement.location) != .orderedAscending) { return true }
            found = $0
            return false
        }
        guard let found, let next = forward ? EditorLayout.lines(found).first : EditorLayout.lines(found).last else { return nil }
        return (found, next)
    }

    // 줄바꿈된 긴 문장도 화면에 보이는 줄 단위로 움직인다.
    func moveDisplayLines(_ index: Int, _ delta: Int) -> Int {
        guard var (fragment, line, column) = lineFragment(at: index) else { return index }
        let x = line.locationForCharacter(at: column).x
        for _ in 0..<abs(delta) {
            guard let next = neighbor(fragment, line, forward: delta > 0) else { break }
            (fragment, line) = next
        }
        column = line.characterIndex(for: CGPoint(x: x, y: line.typographicBounds.height / 2))
        let start = offset(fragment.rangeInElement.location)
        let first = line.characterRange.location
        // TextKit 1처럼 화면 줄의 마지막 글자(문단 끝이면 줄바꿈)를 넘지 않는다. 넘으면 다음 줄로 간다.
        var last = max(first, line.characterRange.location + line.characterRange.length - 1)
        let text = textStorage?.string as NSString? ?? ""
        if last > first, start + last < text.length, text.character(at: start + last) == 10, text.character(at: start + last - 1) == 13 { last -= 1 }
        return start + min(max(column, first), last)
    }

    // 문단(논리 줄) 전체의 사각형. 글 상자 기준이다. 앞의 배치를 모두 마쳐야 위치가 정확하다.
    func paragraphRect(at index: Int) -> NSRect? {
        guard let location = location(index), let range = NSTextRange(location: contentStorage.documentRange.location, end: location) else { return nil }
        textLayoutManager.ensureLayout(for: range)
        guard let (fragment, _, _) = lineFragment(at: index) else { return nil }
        let lines = EditorLayout.lines(fragment)
        guard let first = lines.first, let last = lines.last else { return nil }
        return EditorLayout.rect(fragment, first).union(EditorLayout.rect(fragment, last))
    }

    // MARK: 화면에만 칠하는 색

    func removeColor(_ key: NSAttributedString.Key) {
        textLayoutManager.removeRenderingAttribute(key, for: textLayoutManager.documentRange)
    }

    func addColor(_ key: NSAttributedString.Key, _ color: NSColor, _ range: NSRange) {
        guard let start = location(range.location), let end = location(NSMaxRange(range)), let textRange = NSTextRange(location: start, end: end) else { return }
        textLayoutManager.addRenderingAttribute(key, value: color, for: textRange)
    }

    func color(_ key: NSAttributedString.Key, at index: Int) -> Any? {
        guard let location = location(index) else { return nil }
        var value: Any?
        textLayoutManager.enumerateRenderingAttributes(from: location, reverse: false) { _, attributes, range in
            if range.contains(location) { value = attributes[key] }
            return false
        }
        return value
    }

    // MARK: 접힌 줄 끝의 ...

    // 접힌 제목 줄 끝에 `...`을 그린다. 글에는 넣지 않으므로 저장에도 들어가지 않는다.
    func drawPlaceholders(in dirtyRect: NSRect, origin: NSPoint) {
        guard let editor, let storage = textStorage, let font = storage.length > 0 ? storage.attribute(.font, at: 0, effectiveRange: nil) as? NSFont : nil else { return }
        let viewport = textLayoutManager.textViewportLayoutController.viewportRange
        let first = viewport.map { offset($0.location) } ?? 0
        let last = viewport.map { offset($0.endLocation) } ?? storage.length
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: placeholderColor]
        for fold in editor.folds.closedInDocument where fold.start > 0 && fold.start >= first && fold.start <= last && !isHidden(fold.start - 1) {
            guard let (fragment, line, _) = lineFragment(at: fold.start - 1) else { continue }
            let rect = EditorLayout.rect(fragment, line).offsetBy(dx: origin.x, dy: origin.y)
            guard rect.intersects(dirtyRect.insetBy(dx: -1000, dy: 0)) else { continue }
            let x = origin.x + fragment.layoutFragmentFrame.minX + line.typographicBounds.minX + line.locationForCharacter(at: fold.start - offset(fragment.rangeInElement.location)).x
            ("..." as NSString).draw(at: NSPoint(x: x, y: rect.minY), withAttributes: attributes)
        }
    }
}

// 문서 하나의 글. 글(NSTextStorage)과 실행 취소 기록을 문서마다 따로 갖고, 편집기에 올라와 있을 때는 NSTextView를 거쳐 고친다.
final class TextViewStore: NSObject, TextStore, NSTextStorageDelegate {
    unowned let view: NSTextView
    let storage = NSTextStorage()
    let undoManager = UndoManager()
    var onChange: ((Int, Int, Int) -> Void)?
    // 편집기에 올라와 있지 않을 때의 선택.
    var savedSelection = NSRange(location: 0, length: 0)

    init(_ view: NSTextView) {
        self.view = view
        super.init()
        storage.delegate = self
    }

    var isShown: Bool { view.textStorage === storage }
    var text: NSString { storage.string as NSString }

    var selection: NSRange {
        get { isShown ? view.selectedRange() : savedSelection }
        set {
            guard isShown else {
                savedSelection = newValue
                return
            }
            view.setSelectedRange(newValue)
            if let editorView = view as? EditorView { editorView.scrollIntoView(newValue.location) } else { view.scrollRangeToVisible(newValue) }
        }
    }

    func replace(_ range: NSRange, with value: String) {
        let attributed = NSAttributedString(string: value, attributes: view.typingAttributes)
        guard isShown else {
            storage.replaceCharacters(in: range, with: attributed)
            return
        }
        guard view.shouldChangeText(in: range, replacementString: value) else { return }
        storage.replaceCharacters(in: range, with: attributed)
        view.didChangeText()
        // NSTextView는 이어진 변경을 입력처럼 한 번에 되돌리므로, 명령으로 바꾼 글은 따로 되돌리게 끊는다.
        view.breakUndoCoalescing()
    }

    // 한 키의 편집은 NSUndoManager가 이벤트 단위로 묶어 준다.
    func beginChange() {}
    func endChange() {}

    var canUndo: Bool { undoManager.canUndo }
    var canRedo: Bool { undoManager.canRedo }

    func sealUndo() {
        if isShown { view.breakUndoCoalescing() }
    }

    func load(_ text: String) {
        storage.setAttributedString(NSAttributedString(string: text, attributes: view.typingAttributes))
        undoManager.removeAllActions()
        selection = NSRange(location: 0, length: 0)
    }

    func undo() -> Bool {
        guard undoManager.canUndo else { return false }
        undoManager.undo()
        return true
    }

    func redo() -> Bool {
        guard undoManager.canRedo else { return false }
        undoManager.redo()
        return true
    }

    // 입력기의 조합과 실행 취소도 여기로 지나간다.
    func textStorage(
        _ textStorage: NSTextStorage,
        didProcessEditing editedMask: NSTextStorageEditActions,
        range editedRange: NSRange,
        changeInLength delta: Int
    ) {
        guard editedMask.contains(.editedCharacters) else { return }
        onChange?(editedRange.location, editedRange.length - delta, editedRange.length)
        if isShown { (view as? EditorView)?.foldLayout?.recalculate() }
    }
}

// 키보드의 물리 키를 영문 배열의 글자로 바꾼다. 한글 입력 상태에서도 Vim 명령이 그대로 동작하는 이유다.
enum PhysicalKeys {
    // Normal·Visual 모드의 키. Ctrl 조합은 따로 받는다.
    static func character(_ event: NSEvent) -> Character? {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        switch Int(event.keyCode) {
        case kVK_Escape: return VimMode.escape
        case kVK_Return, kVK_ANSI_KeypadEnter: return VimMode.enter
        case kVK_Tab: return flags.contains(.shift) ? VimMode.backTab : VimMode.tab
        case kVK_LeftArrow, kVK_Delete: return "h"
        case kVK_DownArrow: return "j"
        case kVK_UpArrow: return "k"
        case kVK_RightArrow: return "l"
        case kVK_ForwardDelete: return "x"
        case kVK_Home: return "0"
        case kVK_End: return "$"
        case kVK_PageDown: return VimMode.pageDown
        case kVK_PageUp: return VimMode.pageUp
        default: break
        }

        guard let c = translate(event.keyCode, shift: flags.contains(.shift)) else { return nil }
        return flags.contains(.capsLock) && c.isLetter ? Character(c.isUppercase ? c.lowercased() : c.uppercased()) : c
    }

    // Normal·Visual 모드의 Ctrl 조합. Vim이 쓰지 않는 조합이면 nil이다.
    static func control(_ event: NSEvent, vim: VimMode) -> Character? {
        let flags = event.modifierFlags.intersection([.control, .shift, .option, .command])
        guard let c = translate(event.keyCode, shift: false) else { return nil }
        switch c {
        case "r": return VimMode.ctrlR
        case "w": return VimMode.ctrlW
        case "o" where !vim.isVisual && flags == .control: return VimMode.ctrlO
        case "i" where !vim.isVisual && flags == .control: return VimMode.ctrlI
        case "h" where vim.waitingFor == "Ctrl+W": return "h"
        case "l" where vim.waitingFor == "Ctrl+W": return "l"
        case "d": return VimMode.ctrlD
        case "u": return VimMode.ctrlU
        case "[": return VimMode.escape
        default: return nil
        }
    }

    // 글자가 아니라 편집이나 이동을 하는 키.
    static func isControlKey(_ keyCode: UInt16) -> Bool {
        [kVK_Return, kVK_ANSI_KeypadEnter, kVK_Escape, kVK_Delete, kVK_ForwardDelete, kVK_Tab, kVK_LeftArrow, kVK_RightArrow, kVK_UpArrow,
         kVK_DownArrow, kVK_Home, kVK_End, kVK_PageUp, kVK_PageDown, kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9,
         kVK_F10, kVK_F11, kVK_F12].contains(Int(keyCode))
    }

    static func translate(_ keyCode: UInt16, shift: Bool) -> Character? {
        guard
            let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
            let pointer = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData)
        else { return nil }

        let data = Unmanaged<CFData>.fromOpaque(pointer).takeUnretainedValue() as Data
        var dead: UInt32 = 0
        var length = 0
        var chars = [UniChar](repeating: 0, count: 4)
        let status = data.withUnsafeBytes { bytes -> OSStatus in
            UCKeyTranslate(
                bytes.bindMemory(to: UCKeyboardLayout.self).baseAddress!,
                keyCode,
                UInt16(kUCKeyActionDown),
                shift ? UInt32(shiftKey >> 8) : 0,
                UInt32(LMGetKbdType()),
                OptionBits(kUCKeyTranslateNoDeadKeysBit),
                &dead,
                chars.count,
                &length,
                &chars
            )
        }
        guard status == noErr, length == 1 else { return nil }
        return String(utf16CodeUnits: chars, count: 1).first
    }
}

final class EditorView: NSTextView {
    var editor: EditorBuffer!
    var vim: VimMode? {
        didSet { updateBlockCursor() }
    }
    weak var foldLayout: EditorLayout?
    // Normal 모드의 글자를 덮는 커서. TextKit 2의 NSTextView는 drawInsertionPoint를 부르지 않으므로 따로 그린다.
    let blockCursor = BlockCursorView()
    // 자체 검사가 포커스를 가져가지 않고 화면을 찍을 때만 켠다.
    var showsCursorWithoutFocus = false

    // 글 둘레의 여백.
    private(set) var insets = NSSize(width: 12, height: 12)

    func setInsets(_ insets: NSSize) {
        self.insets = insets
        textContainerInset = insets
        updateScrollRoom()
    }

    // 마지막 줄 아래에 둘 빈 공간. 화면 높이에서 한 줄과 위 여백을 뺀 만큼이라, 마지막 줄까지 화면 맨 위로 올릴 수 있다
    // (Vim의 zt, Windows의 AllowScrollBelowDocument). NSTextView는 글 높이만큼만 커지므로 높이를 정할 때 더한다.
    var scrollRoomBelow: CGFloat {
        guard let clip = enclosingScrollView?.contentView else { return 0 }
        let line = AppDelegate.lineHeights.defaultLineHeight(for: font ?? .systemFont(ofSize: 15)) * 1.2
        return max(0, clip.bounds.height - line - insets.height)
    }

    // 글의 높이. NSTextView가 요청하는 높이도 같은 배치에서 나오지만, 이미 빈 공간을 더한 높이를 다시 요청하기도 하므로 직접 잰다.
    var textHeight: CGFloat {
        guard let foldLayout else { return 0 }
        return foldLayout.textLayoutManager.usageBoundsForTextContainer.height + insets.height * 2
    }

    override func setFrameSize(_ newSize: NSSize) {
        var size = newSize
        if isVerticallyResizable, foldLayout != nil { size.height = max(textHeight, minSize.height) + scrollRoomBelow }
        super.setFrameSize(size)
    }

    func updateScrollRoom() {
        setFrameSize(frame.size)
    }

    // 위치가 화면에 보이게 굴린다. TextKit 2는 아직 배치하지 않은 줄의 위치를 어림해서 NSTextView가 엉뚱한 곳으로 굴리기도 하므로,
    // 굴린 뒤 화면을 배치해 실제 위치를 보고 다시 맞춘다.
    func scrollIntoView(_ index: Int) {
        let index = min(index, (string as NSString).length)
        scrollRangeToVisible(NSRange(location: index, length: 0))
        guard let foldLayout, let scroll = enclosingScrollView else { return }
        let clip = scroll.contentView
        for _ in 0..<4 {
            foldLayout.textLayoutManager.textViewportLayoutController.layoutViewport()
            guard let line = foldLayout.lineRect(at: index) else { return }
            let rect = line.offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y)
            let visible = clip.bounds
            let y: CGFloat
            if rect.minY < visible.minY {
                y = rect.minY - insets.height
            } else if rect.maxY > visible.maxY {
                y = rect.maxY + insets.height - visible.height
            } else {
                return
            }
            clip.scroll(to: NSPoint(x: visible.minX, y: min(max(0, y), max(0, frame.height - visible.height))))
            scroll.reflectScrolledClipView(clip)
        }
    }

    override var font: NSFont? {
        didSet { updateScrollRoom() }
    }

    @objc func clipResized() { updateScrollRoom() }
    var onVimChanged: (() -> Void)?
    var onEscapeWithoutVim: (() -> Bool)?
    // Vim이 키를 처리하는 동안 바뀌는 선택은 Vim이 직접 정한 것이다.
    var isProcessingKey = false
    // Option 조합의 구조 편집 키. 처리했으면 true. Option+글자는 특수 문자가 되므로 메뉴보다 먼저 물리 키로 받는다.
    var onOptionKey: ((NSEvent) -> Bool)?

    // 조합 중인 글자를 확정한 뒤 Normal 모드로 간다. 입력기는 그대로 두므로 입력 모드로 돌아오면 한글 상태가 유지된다.
    func stopInsert() {
        if hasMarkedText() {
            unmarkText()
            inputContext?.discardMarkedText()
        }
        vim?.process(VimMode.escape)
        breakUndoCoalescing()
        needsDisplay = true
        modeMayHaveChanged()
        onVimChanged?()
    }

    override func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags.contains(.option), !flags.contains(.command), !hasMarkedText(), onOptionKey?(event) == true {
            needsDisplay = true
            modeMayHaveChanged()
            onVimChanged?()
            return
        }
        // Vim 모드가 아니면 Esc로 집중 모드를 나간다.
        if vim == nil, event.keyCode == UInt16(kVK_Escape), !hasMarkedText(), onEscapeWithoutVim?() == true { return }
        guard let vim, !flags.contains(.command) else {
            if vim == nil, !flags.contains(.command), !hasMarkedText(), event.keyCode == UInt16(kVK_Tab), toggleFoldWithTab(event) { return }
            super.keyDown(with: event)
            return
        }

        isProcessingKey = true
        defer { isProcessingKey = false }

        if vim.state == .insert {
            let ctrl = flags.contains(.control)
            let key = PhysicalKeys.translate(event.keyCode, shift: false)
            // 평소 Ctrl+W는 문서를 닫지만, Insert에서는 Vim에 익은 손이 눌러도 아무 일이 없게 한다.
            if ctrl && key == "w" { return }
            if event.keyCode == UInt16(kVK_Escape) || (ctrl && key == "[") { stopInsert() } else { super.keyDown(with: event) }
            modeMayHaveChanged()
            onVimChanged?()
            return
        }

        // Normal 모드의 키는 입력기에 넘기지 않는다.
        let c = flags.contains(.control) ? PhysicalKeys.control(event, vim: vim) : PhysicalKeys.character(event)
        if let c { vim.process(c) }
        needsDisplay = true
        modeMayHaveChanged()
        onVimChanged?()
    }

    // Vim 모드가 아니어도 제목에서 Tab은 접고 펴고, Shift+Tab은 전체를 순환한다.
    func toggleFoldWithTab(_ event: NSEvent) -> Bool {
        if event.modifierFlags.contains(.shift) {
            editor.folds.cycleAll()
        } else if !editor.folds.toggle(editor.selectionStart) {
            return false
        }
        moveCaretOutOfFold()
        return true
    }

    func moveCaretOutOfFold() {
        if let fold = editor.folds.around(editor.selectionStart) { editor.select(fold.start) }
    }

    // 짝 글자(AutoPairs). 입력기가 글자를 조합하는 중에는 하지 않는다. Vim의 Normal 모드 키는 여기까지 오지 않는다.
    override func insertText(_ string: Any, replacementRange: NSRange) {
        let typed = Array(((string as? NSAttributedString)?.string ?? string as? String ?? "").utf16)
        if replacementRange.location == NSNotFound, typed.count == 1, typePair(typed[0]) { return }
        super.insertText(string, replacementRange: replacementRange)
    }

    override func insertNewline(_ sender: Any?) {
        if typePair(10) { return }
        super.insertNewline(sender)
    }

    override func deleteBackward(_ sender: Any?) {
        if !hasMarkedText(), applyPair(AutoPairs.backspace(editor.text, editor.selectionStart, editor.selectionLength)) { return }
        super.deleteBackward(sender)
    }

    func typePair(_ c: unichar) -> Bool {
        guard !hasMarkedText(), AutoPairs.handles(c) else { return false }
        return applyPair(AutoPairs.type(editor.text, editor.selectionStart, editor.selectionLength, c))
    }

    func applyPair(_ edit: AutoPairs.Edit?) -> Bool {
        guard let edit else { return false }
        editor.replace(edit.start, edit.length, edit.text)
        editor.select(edit.caret, edit.selected)
        return true
    }

    // 구역 밖은 고칠 수 없다.
    override func shouldChangeText(in range: NSRange, replacementString: String?) -> Bool {
        if let narrow = editor?.narrow, range.location < narrow.start || NSMaxRange(range) > narrow.end { return false }
        return super.shouldChangeText(in: range, replacementString: replacementString)
    }

    // 숨긴 곳에는 커서를 두지 않는다.
    func hideOutOfReach(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting: Bool) {
        guard
            let editor, ranges.count == 1, let range = ranges.first?.rangeValue, range.length == 0
        else {
            super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: stillSelecting)
            return
        }

        var at = range.location
        if let narrow = editor.narrow { at = min(max(at, narrow.start), narrow.end) }
        if let fold = editor.folds.around(at - editor.base) { at = fold.start + editor.base }
        super.setSelectedRanges([NSValue(range: NSRange(location: at, length: 0))], affinity: affinity, stillSelecting: stillSelecting)
    }

    // Normal과 Insert를 오가면 시스템 커서와 덮는 커서를 바꿔 보인다.
    func modeMayHaveChanged() {
        updateInsertionPointStateAndRestartTimer(true)
        updateBlockCursor()
    }

    // Normal 모드에서는 시스템 커서 대신 글자를 덮는 커서를 보인다.
    override var shouldDrawInsertionPoint: Bool {
        vim?.state == .normal ? false : super.shouldDrawInsertionPoint
    }

    func updateBlockCursor() {
        let shown = vim?.state == .normal && (showsCursorWithoutFocus || (window?.isKeyWindow == true && window?.firstResponder === self))
        guard shown, let rect = blockCursorRect() else {
            blockCursor.isHidden = true
            return
        }
        if blockCursor.superview !== self || subviews.last !== blockCursor { addSubview(blockCursor, positioned: .above, relativeTo: nil) }
        blockCursor.color = insertionPointColor.withAlphaComponent(0.45)
        blockCursor.frame = rect
        blockCursor.isHidden = false
    }

    // 커서 아래 글자의 사각형. 폭은 그 글자의 폭이다. 글꼴의 가장 넓은 글자 폭(두 칸짜리 글자)으로 그리면 영문 위에서 두 배로 넓다.
    func blockCursorRect() -> NSRect? {
        let index = selectedRange().location
        guard let foldLayout, let line = foldLayout.lineRect(at: index) else { return nil }
        let x = foldLayout.lineFragment(at: index).map { $0.fragment.layoutFragmentFrame.minX + $0.line.typographicBounds.minX + $0.line.locationForCharacter(at: $0.column).x } ?? line.minX
        let origin = textContainerOrigin
        return NSRect(x: origin.x + x, y: origin.y + line.minY, width: characterWidth(at: index), height: line.height)
    }

    // 줄 끝이나 글의 끝에서는 영문 한 글자 폭이다. 한글처럼 여러 코드로 된 글자는 한 글자로 잰다.
    func characterWidth(at index: Int) -> CGFloat {
        let fallback = ("a" as NSString).size(withAttributes: [.font: font ?? .systemFont(ofSize: 15)]).width
        let text = string as NSString
        guard let foldLayout, index < text.length, text.character(at: index) != 10, text.character(at: index) != 13,
              let rect = foldLayout.characterRect(text.rangeOfComposedCharacterSequence(at: index)) else { return fallback }
        return rect.width > 0 ? rect.width : fallback
    }

    override func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting: Bool) {
        hideOutOfReach(ranges, affinity: affinity, stillSelecting: stillSelecting)
        updateBlockCursor()
    }

    override func didChangeText() {
        super.didChangeText()
        updateBlockCursor()
    }

    override func layout() {
        super.layout()
        updateBlockCursor()
    }

    override func becomeFirstResponder() -> Bool {
        let became = super.becomeFirstResponder()
        DispatchQueue.main.async { [weak self] in self?.updateBlockCursor() }
        return became
    }

    override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        DispatchQueue.main.async { [weak self] in self?.updateBlockCursor() }
        return resigned
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let clip = enclosingScrollView?.contentView {
            clip.postsFrameChangedNotifications = true
            NotificationCenter.default.removeObserver(self, name: NSView.frameDidChangeNotification, object: nil)
            NotificationCenter.default.addObserver(self, selector: #selector(clipResized), name: NSView.frameDidChangeNotification, object: clip)
            updateScrollRoom()
        }
        NotificationCenter.default.removeObserver(self, name: NSWindow.didBecomeKeyNotification, object: nil)
        NotificationCenter.default.removeObserver(self, name: NSWindow.didResignKeyNotification, object: nil)
        guard let window else { return }
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(windowKeyChanged), name: name, object: window)
        }
    }

    @objc func windowKeyChanged() { updateBlockCursor() }

    // 접힌 제목 줄 끝의 `...`. 글자는 TextKit 2가 따로 된 뷰에 그리므로, 바탕 위 글자 옆 빈자리에 그린다.
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        foldLayout?.drawPlaceholders(in: dirtyRect, origin: textContainerOrigin)
    }
}

// Normal 모드의 글자를 덮는 커서.
final class BlockCursorView: NSView {
    var color = NSColor.textColor {
        didSet { layer?.backgroundColor = color.cgColor }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        isHidden = true
    }

    required init?(coder: NSCoder) {
        fatalError("코드에서만 만든다")
    }

    // 마우스는 아래 글이 받는다.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
