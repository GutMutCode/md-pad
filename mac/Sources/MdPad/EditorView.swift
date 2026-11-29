import AppKit
import Carbon.HIToolbox
import MdPadCore

// 접힘과 구역 밖의 글을 화면에서 숨긴다. TextKit 2에는 글리프를 숨기는 길이 없어서 TextKit 1을 쓴다.
final class HidingLayoutManager: NSLayoutManager, NSLayoutManagerDelegate {
    weak var editor: EditorBuffer?
    private(set) var hidden: [NSRange] = []
    // 배치할 때 글자마다 묻는다. 접힌 곳이 수백 개여도 빨리 찾도록 합쳐서 정렬해 둔다.
    private var hiddenSet = RangeSet([])
    var placeholderColor = NSColor.secondaryLabelColor
    // 글이 바뀔 때마다 는다. 줄 번호 칸이 줄을 다시 셀 때를 안다.
    private(set) var editVersion = 0

    // 커서가 없는 줄에서 숨길 꾸밈 기호(문서 전체 기준, 차례대로). 꺼 두면 비어 있다(EditorLook).
    private(set) var marks: [MarkdownHighlight.Mark] = []
    // 기호를 보여 주는 줄(문서 전체 기준). 보통은 커서 줄이다.
    private(set) var shownLine = NSRange(location: NSNotFound, length: 0)
    // 기호 글자는 한 칸 폭이라 한글(두 칸) 옆에서 작아 보이므로 이만큼 키워 그린다. Windows와 같다.
    static let symbolScale: CGFloat = 1.4

    override init() {
        super.init()
        delegate = self
        allowsNonContiguousLayout = true
    }

    required init?(coder: NSCoder) {
        fatalError("코드에서만 만든다")
    }

    override func processEditing(for textStorage: NSTextStorage, edited editMask: NSTextStorageEditActions, range newCharRange: NSRange, changeInLength delta: Int, invalidatedRange invalidatedCharRange: NSRange) {
        if editMask.contains(.editedCharacters) { editVersion += 1 }
        super.processEditing(for: textStorage, edited: editMask, range: newCharRange, changeInLength: delta, invalidatedRange: invalidatedCharRange)
    }

    func isHidden(_ index: Int) -> Bool {
        hiddenSet.contains(index)
    }

    // 꾸밈 기호를 바꾼다. 앞뒤가 같은 기호는 그대로 두고, 달라진 곳만 다시 배치한다.
    // 글이 바뀐 곳 뒤의 기호는 글 끝에서의 거리가 같으므로 그것으로 맞춰 본다.
    func setMarks(_ new: [MarkdownHighlight.Mark]) {
        let old = marks
        let oldLength = marksTextLength
        marks = new
        guard let storage = textStorage else { return }
        marksTextLength = storage.length
        guard old != new || oldLength != storage.length else { return }

        var prefix = 0
        while prefix < old.count && prefix < new.count && old[prefix] == new[prefix] { prefix += 1 }
        var suffix = 0
        while suffix < old.count - prefix && suffix < new.count - prefix {
            let a = old[old.count - 1 - suffix], b = new[new.count - 1 - suffix]
            guard a.symbol == b.symbol, a.end - a.start == b.end - b.start, oldLength - a.start == storage.length - b.start else { break }
            suffix += 1
        }
        let changed = old[prefix..<(old.count - suffix)].map { ($0.start, $0.end) } + new[prefix..<(new.count - suffix)].map { ($0.start, $0.end) }
        guard let from = changed.map(\.0).min(), let to = changed.map(\.1).max() else { return }
        invalidate(NSRange(location: from, length: to - from))
    }

    // setMarks가 글 끝에서의 거리를 재려고 기억하는 글 길이.
    private var marksTextLength = 0

    // 기호를 보여 줄 줄을 바꾼다. 떠난 줄과 들어온 줄만 다시 배치한다.
    func showLine(_ line: NSRange) {
        guard line != shownLine else { return }
        let previous = shownLine
        shownLine = line
        guard !marks.isEmpty else { return }
        if previous.location != NSNotFound { invalidate(previous) }
        if line.location != NSNotFound { invalidate(line) }
    }

    private func invalidate(_ range: NSRange) {
        guard let storage = textStorage else { return }
        let clipped = NSIntersectionRange(range, NSRange(location: 0, length: storage.length))
        guard clipped.length > 0 || range.length == 0 else { return }
        invalidateGlyphs(forCharacterRange: clipped, changeInLength: 0, actualCharacterRange: nil)
        invalidateLayout(forCharacterRange: clipped, actualCharacterRange: nil)
        // 편집기 전체를 다시 그리게 하면 NSTextView가 글 전체를 배치하므로 그 줄만 다시 그린다.
        invalidateDisplay(forCharacterRange: clipped)
    }

    // index를 덮은 기호(커서 줄의 것은 빼고). 기호는 차례대로 겹치지 않게 들어 있다.
    func mark(at index: Int) -> MarkdownHighlight.Mark? {
        var low = 0
        var high = marks.count
        while low < high {
            let mid = (low + high) / 2
            if marks[mid].end <= index { low = mid + 1 } else { high = mid }
        }
        guard low < marks.count, marks[low].start <= index, !NSLocationInRange(marks[low].start, shownLine) else { return nil }
        return marks[low]
    }

    // 숨긴 줄은 줄바꿈까지 통째로 숨겨야 빈 줄이 남지 않는다. 글이 거기서 끝나면 제목 줄의 줄바꿈을 대신 숨긴다.
    func recalculate() {
        guard let editor else { return }
        let text = editor.store.text
        var ranges: [NSRange] = []
        for fold in editor.folds.closedInDocument {
            let after = HidingLayoutManager.newlineLength(text, fold.end)
            let start = after > 0 ? fold.start + HidingLayoutManager.newlineLength(text, fold.start) : fold.start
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

        let all = NSRange(location: 0, length: storage.length)
        invalidateGlyphs(forCharacterRange: all, changeInLength: 0, actualCharacterRange: nil)
        invalidateLayout(forCharacterRange: all, actualCharacterRange: nil)
        for view in textContainers.compactMap(\.textView) {
            view.needsDisplay = true
            view.sizeToFit()
        }
    }

    func layoutManager(
        _ layoutManager: NSLayoutManager,
        shouldGenerateGlyphs glyphs: UnsafePointer<CGGlyph>,
        properties: UnsafePointer<NSLayoutManager.GlyphProperty>,
        characterIndexes: UnsafePointer<Int>,
        font: NSFont,
        forGlyphRange range: NSRange
    ) -> Int {
        if hidden.isEmpty && marks.isEmpty { return 0 }

        var changed = Array(UnsafeBufferPointer(start: properties, count: range.length))
        var replaced = Array(UnsafeBufferPointer(start: glyphs, count: range.length))
        var space: CGGlyph?
        for i in 0..<range.length {
            let index = characterIndexes[i]
            // 줄바꿈은 남긴다. 함께 숨기면 앞뒤 줄이 한 줄로 붙어 다음에 보이는 줄이 엉뚱한 곳에서 꺾인다.
            if changed[i].contains(.controlCharacter) { continue }
            if isHidden(index) {
                changed[i] = .null
            } else if let mark = mark(at: index) {
                // 기호(◉ , ☐)를 그릴 자리는 그 글자 수만큼 빈칸을 두고 drawGlyphs가 그 위에 그린다. 나머지는 폭 없이 숨긴다.
                if let symbol = mark.symbol, index - mark.start < (symbol as NSString).length {
                    if space == nil {
                        var unit: UniChar = 32
                        var glyph: CGGlyph = 0
                        CTFontGetGlyphsForCharacters(font as CTFont, &unit, &glyph, 1)
                        space = glyph
                    }
                    replaced[i] = space!
                    changed[i] = []
                } else {
                    changed[i] = .null
                }
            }
        }
        layoutManager.setGlyphs(replaced, properties: changed, characterIndexes: characterIndexes, font: font, forGlyphRange: range)
        return range.length
    }

    // 글리프를 숨겨도 줄의 높이는 남으므로 없앤다.
    func layoutManager(
        _ layoutManager: NSLayoutManager,
        shouldSetLineFragmentRect lineFragmentRect: UnsafeMutablePointer<NSRect>,
        lineFragmentUsedRect: UnsafeMutablePointer<NSRect>,
        baselineOffset: UnsafeMutablePointer<CGFloat>,
        in textContainer: NSTextContainer,
        forGlyphRange glyphRange: NSRange
    ) -> Bool {
        let chars = layoutManager.characterRange(forGlyphRange: glyphRange, actualGlyphRange: nil)
        guard chars.length > 0, hiddenSet.covers(chars.location, NSMaxRange(chars)) else { return false }

        lineFragmentRect.pointee.size.height = 0
        lineFragmentUsedRect.pointee.size = .zero
        baselineOffset.pointee = 0
        return true
    }

    // 접힌 줄 끝에 `...`을 그린다. 글에는 넣지 않으므로 저장에도 들어가지 않는다.
    override func drawGlyphs(forGlyphRange range: NSRange, at origin: NSPoint) {
        super.drawGlyphs(forGlyphRange: range, at: origin)
        guard let editor, let font = textStorage?.attribute(.font, at: 0, effectiveRange: nil) as? NSFont else { return }

        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: placeholderColor]
        // 그리는 범위에 든 접힘만 본다. 접힘마다 글리프 위치를 찾으면 그만큼 배치를 다시 묻는다.
        let chars = characterRange(forGlyphRange: range, actualGlyphRange: nil)
        for fold in editor.folds.closedInDocument
        where fold.start > chars.location && fold.start <= NSMaxRange(chars) && !isHidden(fold.start - 1) {
            let glyph = glyphIndexForCharacter(at: fold.start - 1)
            guard NSLocationInRange(glyph, range) else { continue }

            let used = lineFragmentUsedRect(forGlyphAt: glyph, effectiveRange: nil)
            ("..." as NSString).draw(at: NSPoint(x: origin.x + used.maxX, y: origin.y + used.minY), withAttributes: attributes)
        }
        drawSymbols(chars, at: origin)
    }

    // 제목의 단계 아이콘과 체크박스를 비워 둔 칸에 키워 그린다. 키운 글자는 원래 글자 칸의 가운데에 맞춘다.
    private func drawSymbols(_ chars: NSRange, at origin: NSPoint) {
        guard !marks.isEmpty, let storage = textStorage else { return }
        var low = 0
        var high = marks.count
        while low < high {
            let mid = (low + high) / 2
            if marks[mid].end <= chars.location { low = mid + 1 } else { high = mid }
        }
        for mark in marks[low...] {
            if mark.start >= NSMaxRange(chars) { break }
            guard let symbol = mark.symbol, mark.start < storage.length, !NSLocationInRange(mark.start, shownLine), !isHidden(mark.start),
                  let font = storage.attribute(.font, at: mark.start, effectiveRange: nil) as? NSFont else { continue }
            let glyph = glyphIndexForCharacter(at: mark.start)
            let fragment = lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            guard fragment.height > 0 else { continue }

            let baseline = origin.y + fragment.minY + location(forGlyphAt: glyph).y
            let x = origin.x + fragment.minX + location(forGlyphAt: glyph).x
            let center = baseline - (font.ascender + font.descender) / 2
            let big = NSFontManager.shared.convert(font, toSize: font.pointSize * HidingLayoutManager.symbolScale)
            let color = temporaryAttribute(.foregroundColor, atCharacterIndex: mark.start, effectiveRange: nil) as? NSColor
                ?? storage.attribute(.foregroundColor, at: mark.start, effectiveRange: nil) as? NSColor ?? .textColor
            let icon = String(symbol.prefix(1)) as NSString
            let attributes: [NSAttributedString.Key: Any] = [.font: big, .foregroundColor: color]
            let width = icon.size(withAttributes: attributes).width
            let cell = (" " as NSString).size(withAttributes: [.font: font]).width
            let bigBaseline = center + (big.ascender + big.descender) / 2
            icon.draw(at: NSPoint(x: x + (cell - width) / 2, y: bigBaseline - big.ascender), withAttributes: attributes)
        }
    }
}

// 문서 하나의 글. 글(NSTextStorage)과 실행 취소 기록을 문서마다 따로 갖고, 편집기에 올라와 있을 때는 NSTextView를 거쳐 고친다.
final class TextViewStore: NSObject, TextStore, NSTextStorageDelegate {
    // 이 글을 고치는 편집기. 같은 글을 여러 칸에 띄우면 지금 칸의 편집기다(EditorPane).
    unowned var view: NSTextView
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
            view.scrollRangeToVisible(newValue)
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
        for layout in storage.layoutManagers { (layout as? HidingLayoutManager)?.recalculate() }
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
        // Vim처럼 Ctrl+W 뒤의 키는 Ctrl을 누른 채여도 같다(Ctrl+W Ctrl+V, Ctrl+W Ctrl+W).
        if vim.waitingFor == "Ctrl+W", c.isLetter { return flags.contains(.shift) ? Character(c.uppercased()) : c }
        switch c {
        case "r": return VimMode.ctrlR
        case "w": return VimMode.ctrlW
        case "o" where !vim.isVisual && flags == .control: return VimMode.ctrlO
        case "i" where !vim.isVisual && flags == .control: return VimMode.ctrlI
        // 칸 옮기기.
        case "h" where !vim.isVisual && flags == .control: return VimMode.ctrlH
        case "j" where !vim.isVisual && flags == .control: return VimMode.ctrlJ
        case "k" where !vim.isVisual && flags == .control: return VimMode.ctrlK
        case "l" where !vim.isVisual && flags == .control: return VimMode.ctrlL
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
    var vim: VimMode?
    var onVimChanged: (() -> Void)?
    // 마우스를 놓았다. 꾸밈 기호를 보여 줄 줄은 놓은 뒤에 바꾼다(EditorLook).
    var onMouseUp: (() -> Void)?
    // 키보드 포커스를 받았다. 그 칸이 지금 칸이 된다(EditorPane).
    var onFocus: (() -> Void)?

    override func becomeFirstResponder() -> Bool {
        let became = super.becomeFirstResponder()
        if became { onFocus?() }
        return became
    }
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
        onVimChanged?()
    }

    // NSTextView는 누른 뒤 놓을 때까지 여기서 돌아오지 않는다.
    override func mouseDown(with event: NSEvent) {
        super.mouseDown(with: event)
        onMouseUp?()
    }

    override func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags.contains(.option), !flags.contains(.command), !hasMarkedText(), onOptionKey?(event) == true {
            needsDisplay = true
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
            onVimChanged?()
            return
        }

        // Normal 모드의 키는 입력기에 넘기지 않는다.
        let c = flags.contains(.control) ? PhysicalKeys.control(event, vim: vim) : PhysicalKeys.character(event)
        if let c { vim.process(c) }
        needsDisplay = true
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
    override func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting: Bool) {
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

    // 마지막 줄 아래에 둘 빈 공간. 화면 높이에서 한 줄과 위 여백을 뺀 만큼이라, 마지막 줄까지 화면 맨 위로 올릴 수 있다
    // (Vim의 zt, Windows의 AllowScrollBelowDocument). 편집기 뷰는 글 높이 그대로 두고 빈 공간은 감싸는 뷰(EditorDocumentView)에 둔다.
    var scrollRoomBelow: CGFloat {
        guard let clip = enclosingScrollView?.contentView else { return 0 }
        let line = layoutManager?.defaultLineHeight(for: font ?? .systemFont(ofSize: 15)) ?? 18
        return max(0, clip.bounds.height - line * 1.2 - textContainerInset.height)
    }

    // 굴릴 수 있는 문서 전체의 높이. 글 아래 빈 공간까지 들어간다.
    var scrollableHeight: CGFloat {
        enclosingScrollView?.documentView?.frame.height ?? frame.height
    }

    override var font: NSFont? {
        didSet { (superview as? EditorDocumentView)?.fit() }
    }

    // 꾸밈 기호가 나타나거나 숨어 줄의 글이 밀렸다. NSTextView는 커서 자리를 재어 기억해 두고, 글이 고쳐지거나 선택이 바뀔 때만 다시 잰다.
    // 선택을 바꾸는 도중(손쉬운 사용으로 옮기거나 마우스로 누를 때)에 먼저 잰 자리가 남으면, 커서가 #이 숨은 때의 자리에 그려진다.
    // 그 줄의 글자 모양이 바뀐 것으로 알려 다시 재게 한다. 글자는 그대로라 실행 취소와 저장에는 들어가지 않는다.
    func remeasureCaret(_ line: NSRange) {
        guard let storage = textStorage, storage.editedMask.isEmpty, line.location != NSNotFound else { return }
        let clipped = NSIntersectionRange(line, NSRange(location: 0, length: storage.length))
        guard clipped.length > 0 else { return }
        storage.beginEditing()
        storage.edited(.editedAttributes, range: clipped, changeInLength: 0)
        storage.endEditing()
    }

    // Normal 모드에서는 글자를 덮는 커서로 그린다.
    override func drawInsertionPoint(in rect: NSRect, color: NSColor, turnedOn flag: Bool) {
        guard vim?.state == .normal else {
            super.drawInsertionPoint(in: rect, color: color, turnedOn: flag)
            return
        }
        guard flag else {
            setNeedsDisplay(blockRect(rect), avoidAdditionalLayout: true)
            return
        }
        color.withAlphaComponent(0.45).setFill()
        blockRect(rect).fill(using: .sourceOver)
    }

    // 커서 아래 글자의 폭으로 그린다. 글꼴의 가장 넓은 글자 폭(두 칸짜리 글자)으로 그리면 영문 위에서 두 배로 넓다.
    func blockRect(_ rect: NSRect) -> NSRect {
        var block = rect
        block.size.width = characterWidth(at: selectedRange().location)
        return block
    }

    // 줄 끝이나 글의 끝에서는 영문 한 글자 폭이다. 한글처럼 여러 코드로 된 글자는 한 글자로 잰다.
    func characterWidth(at index: Int) -> CGFloat {
        let fallback = ("a" as NSString).size(withAttributes: [.font: font ?? .systemFont(ofSize: 15)]).width
        let text = string as NSString
        guard let layoutManager, let textContainer, index < text.length, text.character(at: index) != 10, text.character(at: index) != 13 else { return fallback }
        let glyphs = layoutManager.glyphRange(forCharacterRange: text.rangeOfComposedCharacterSequence(at: index), actualCharacterRange: nil)
        let width = layoutManager.boundingRect(forGlyphRange: glyphs, in: textContainer).width
        return width > 0 ? width : fallback
    }

    override func setNeedsDisplay(_ invalidRect: NSRect, avoidAdditionalLayout flag: Bool) {
        var rect = invalidRect
        if vim?.state == .normal { rect.size.width += (font ?? .systemFont(ofSize: 15)).maximumAdvancement.width }
        super.setNeedsDisplay(rect, avoidAdditionalLayout: flag)
    }
}

// 편집기를 담는 문서 뷰. 편집기 아래에 빈 공간을 둔다. 폭은 화면을 따르고, 높이는 편집기 높이에 빈 공간을 더한 만큼이다.
final class EditorDocumentView: NSView {
    unowned let editor: EditorView

    init(_ editor: EditorView) {
        self.editor = editor
        super.init(frame: editor.frame)
        autoresizingMask = .width
        // 편집기의 폭은 fit이 맞춘다. 자동으로 맞추게 두면 TextKit 1이 배치하는 도중 편집기 크기가 바뀌어 AppKit이 앱을 멈춘다.
        autoresizesSubviews = false
        editor.autoresizingMask = []
        addSubview(editor)
        editor.postsFrameChangedNotifications = true
    }

    required init?(coder: NSCoder) {
        fatalError("코드에서만 만든다")
    }

    override var isFlipped: Bool { true }

    @objc func resized() { fit() }

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        NotificationCenter.default.removeObserver(self)
        NotificationCenter.default.addObserver(self, selector: #selector(resized), name: NSView.frameDidChangeNotification, object: editor)
        if let clip = superview as? NSClipView {
            clip.postsFrameChangedNotifications = true
            NotificationCenter.default.addObserver(self, selector: #selector(resized), name: NSView.frameDidChangeNotification, object: clip)
        }
        fit()
    }

    func fit() {
        guard let clip = superview as? NSClipView else { return }
        // 줄 번호 칸은 클립 뷰 위에 겹쳐 놓이고 그만큼 왼쪽 여백(contentInsets)을 둔다. 글은 그 오른쪽에 둔다.
        let insets = clip.contentInsets
        let width = max(0, clip.bounds.width - insets.left - insets.right)
        if editor.frame.origin != .zero { editor.setFrameOrigin(.zero) }
        if editor.frame.width != width { editor.setFrameSize(NSSize(width: width, height: editor.frame.height)) }
        let size = NSSize(width: width, height: max(editor.frame.height + editor.scrollRoomBelow, clip.bounds.height))
        if frame.size != size { setFrameSize(size) }
        // 여백이 바뀌면 클립 뷰가 왼쪽 여백만큼 앞으로 굴러 있어야 글이 줄 번호 칸 밑에 깔리지 않는다.
        let origin = clip.constrainBoundsRect(clip.bounds).origin
        if clip.bounds.origin != origin {
            clip.setBoundsOrigin(origin)
            enclosingScrollView?.reflectScrolledClipView(clip)
        }
    }

    // 글 아래 빈 곳을 누르면 마지막 줄에 커서를 둔다.
    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(editor)
        editor.setSelectedRange(NSRange(location: (editor.string as NSString).length, length: 0))
    }

    override func draw(_ dirtyRect: NSRect) {
        editor.backgroundColor.setFill()
        dirtyRect.fill()
    }
}
