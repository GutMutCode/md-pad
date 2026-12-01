import Foundation

// 글을 실제로 가진 쪽. 앱에서는 NSTextView, 확인 프로그램에서는 MemoryStore다.
public protocol TextStore: AnyObject {
    var text: NSString { get }
    var selection: NSRange { get set }
    // 어떤 경로로 글이 바뀌든(입력기, 실행 취소 포함) (위치, 지운 길이, 넣은 길이)로 알려 준다.
    var onChange: ((Int, Int, Int) -> Void)? { get set }
    func replace(_ range: NSRange, with value: String)
    func beginChange()
    func endChange()
    func undo() -> Bool
    func redo() -> Bool
    var canUndo: Bool { get }
    var canRedo: Bool { get }
    // 이어서 친 글을 한 번에 되돌리는 묶음을 끝낸다.
    func sealUndo()
    // 글을 통째로 바꾼다. 실행 취소 기록은 지운다.
    func load(_ text: String)
}

// 편집 명령이 보는 글. 평소에는 문서 전체이고, 구역만 보기 중에는 그 구역이 문서 전체인 것처럼 보인다.
public final class EditorBuffer {
    public private(set) var current: DocumentState
    public var store: TextStore { current.store }
    public private(set) var narrow: Span?
    public weak var display: DisplayLines?
    // 다른 문서가 올라왔을 때. 앱은 보여 주는 글을 바꾼다.
    public var onSwitch: ((DocumentState) -> Void)?
    public private(set) lazy var folds = Folds(self)
    // 접힘이나 구역이 바뀌어 화면을 다시 그려야 할 때.
    public var onVisibilityChanged: (() -> Void)?
    // 찾은 곳 표시가 바뀌었을 때.
    public var onHighlightChanged: (() -> Void)?
    // 찾은 곳 표시. current는 문서 전체 기준의 지금 일치 위치이고, 더 진하게 그린다.
    public private(set) var highlight: (query: String, wholeWord: Bool, current: Int)?
    var watch: ((Int, Int) -> Void)?

    public convenience init(store: TextStore) {
        self.init(document: DocumentState(store: store))
    }

    public init(document: DocumentState) {
        current = document
        bind(document)
    }

    // 같은 문서를 여러 칸에 띄우면 칸마다 편집기가 있으므로, 글이 바뀐 것을 문서가 모든 편집기에 알린다.
    func bind(_ document: DocumentState) {
        document.listen(self) { [unowned self, unowned document] offset, removed, inserted in
            guard document === current else { return }
            watch?(offset, removed)
            if let range = narrow {
                // 구역 끝에 쓴 글은 구역에 들어간다.
                narrow = (
                    EditorBuffer.moved(range.start, offset, removed, inserted, afterInsertion: false),
                    EditorBuffer.moved(range.end, offset, removed, inserted, afterInsertion: true)
                )
            }
            folds.documentChanged(offset, removed, inserted)
        }
    }

    // 칸을 닫을 때. 띄운 문서가 이 편집기에 더는 알리지 않는다.
    public func detach() {
        current.caret = store.selection.location
        current.closedFolds = folds.folds
        current.narrowRange = narrow
        current.listen(self, nil)
    }

    // 다른 문서를 올린다. 지금 문서의 커서, 접힘, 구역은 그 문서에 남겨 두고, 올린 문서의 것을 되살린다.
    public func switchTo(_ next: DocumentState) {
        if next === current { return }
        current.caret = store.selection.location
        current.closedFolds = folds.folds
        current.narrowRange = narrow

        current.listen(self, nil)
        current = next
        bind(next)
        folds.folds = next.closedFolds
        narrow = next.narrowRange
        onSwitch?(next)
        store.selection = NSRange(location: min(next.caret, store.text.length), length: 0)
        onVisibilityChanged?()
    }

    public var canUndo: Bool { store.canUndo }
    public var canRedo: Bool { store.canRedo }
    public func sealUndo() { store.sealUndo() }

    public func scrollIntoView(_ index: Int) {
        display?.scrollIntoView(index + base)
    }

    // Vim의 zt zz zb. 화면이 없으면 아무 일도 없다.
    public func scrollLine(_ index: Int, to place: Double) {
        display?.scrollLine(index + base, to: place)
    }

    // 화면에 들어가는 줄 수.
    public func viewLines() -> Int {
        max(2, display?.viewLines() ?? 20)
    }

    // 줄바꿈된 긴 문장을 화면 줄 단위로 움직인다. 화면이 없으면 글의 줄로 움직인다.
    public func moveDisplayLines(_ index: Int, _ delta: Int) -> Int {
        if let display { return min(max(display.moveDisplayLines(index + base, delta) - base, 0), text.length) }
        let all = text
        let spans = Outline.lineSpans(all)
        let (line, column) = Outline.locate(all, index)
        let target = spans[min(max(line + delta, 0), spans.count - 1)]
        return target.start + min(column, target.end - target.start)
    }

    public var selectedText: String {
        text.substring(with: NSRange(location: selectionStart, length: min(selectionLength, text.length - selectionStart)))
    }

    // 문서를 통째로 바꾼다. 실행 취소 기록에는 남지 않는다.
    public func load(_ text: String) {
        showEverything()
        current.marks.removeAll()
        store.load(text)
        select(0)
    }

    // 화면 오류에서 벗어날 때도 쓴다. 문서는 그대로다.
    public func showEverything() {
        widen()
        folds.openAll()
    }

    public var isNarrowed: Bool { narrow != nil }

    public var highlighted: String? { highlight?.query }

    // 찾은 곳을 모두 표시한다. current는 이 글 기준이고, nil이나 빈 글이면 표시를 지운다.
    public func highlight(_ query: String?, wholeWord: Bool = false, current: Int = -1) {
        if let query, !query.isEmpty {
            highlight = (query, wholeWord, current >= 0 ? current + base : -1)
        } else {
            highlight = nil
        }
        onHighlightChanged?()
    }

    // 표시할 일치 위치(문서 전체 기준). 구역만 보기 중에는 그 구역 안만이다.
    public func highlightRanges() -> [(range: NSRange, isCurrent: Bool)] {
        guard let highlight else { return [] }
        let length = (highlight.query as NSString).length
        return TextSearch.findAll(text, highlight.query, wholeWord: highlight.wholeWord).map {
            (NSRange(location: $0 + base, length: length), $0 + base == highlight.current)
        }
    }
    public var base: Int { narrow?.start ?? 0 }

    public var text: NSString {
        guard let narrow else { return store.text }
        return store.text.substring(with: NSRange(location: narrow.start, length: narrow.end - narrow.start)) as NSString
    }

    // 새로 넣는 줄바꿈. 파일의 줄바꿈 방식(LF/CRLF)을 따른다.
    // 명령이 줄을 넣을 때 쓰는 줄바꿈. 문서의 첫 줄바꿈을 따른다(Mac에서 만든 글은 LF, Windows 메모장 글은 CRLF).
    // 다른 줄바꿈을 섞어 넣으면 저장한 파일과 편집기의 글이 달라져 Git 동기화가 문서를 다시 읽는다. Windows와 같다.
    public var newline: String {
        let text = store.text
        let first = text.range(of: "\n").location
        return first != NSNotFound && first > 0 && text.character(at: first - 1) == 13 ? "\r\n" : "\n"
    }

    public var selectionStart: Int { min(max(store.selection.location - base, 0), text.length) }
    public var selectionLength: Int { store.selection.length }

    public func select(_ start: Int, _ length: Int = 0) {
        store.selection = NSRange(location: start + base, length: length)
    }

    public func replace(_ start: Int, _ length: Int, _ value: String) {
        if !readOnly { store.replace(NSRange(location: start + base, length: length), with: value) }
    }

    // 그림을 띄운 칸에서는 명령이 글을 고치지 않는다. 키로 치는 글은 편집기의 isEditable이 막는다.
    public var readOnly = false

    public func beginChange() { store.beginChange() }
    public func endChange() { store.endChange() }

    public func undo() -> Bool { stayInside(store.undo, revert: store.redo) }
    public func redo() -> Bool { stayInside(store.redo, revert: store.undo) }

    // Emacs처럼 구역 밖을 바꾸는 실행 취소는 하지 않는다. 보이지 않는 글이 바뀌기 때문이다.
    func stayInside(_ run: () -> Bool, revert: () -> Bool) -> Bool {
        guard let before = narrow else { return run() }

        var outside = false
        watch = { [unowned self] offset, removed in
            if let narrow { outside = outside || offset < narrow.start || offset + removed > narrow.end }
        }
        _ = run()
        watch = nil
        if !outside { return true }

        _ = revert()
        narrow = before
        return false
    }

    // 지금 보이는 글의 일부만 남기고 숨긴다.
    public func narrow(_ start: Int, _ end: Int) {
        folds.prepareToNarrow(start, end)
        narrow = (start + base, end + base)
        onVisibilityChanged?()
    }

    public func widen() {
        if narrow == nil { return }
        narrow = nil
        onVisibilityChanged?()
    }

    // 글이 바뀐 뒤의 위치. 넣은 자리에 있던 위치는 afterInsertion에 따라 넣은 글의 앞이나 뒤로 간다.
    static func moved(_ position: Int, _ offset: Int, _ removed: Int, _ inserted: Int, afterInsertion: Bool) -> Int {
        if position < offset { return position }
        if position > offset + removed { return position + inserted - removed }
        return afterInsertion ? offset + inserted : offset
    }
}

// 메모리에만 있는 글. 창 없이 명세를 확인할 때 쓴다.
public final class MemoryStore: TextStore {
    struct Edit {
        let offset: Int
        let old: String
        let new: String
    }

    // 실행 취소 한 번에 되돌리는 묶음. 되돌리면 묶음을 시작할 때의 선택으로 돌아간다.
    struct Group {
        var edits: [Edit]
        let selection: NSRange
    }

    let storage: NSMutableString
    public var selection = NSRange(location: 0, length: 0)
    public var onChange: ((Int, Int, Int) -> Void)?
    var undoStack: [Group] = []
    var redoStack: [Group] = []
    var open: Group?
    var depth = 0

    public init(_ text: String) {
        storage = NSMutableString(string: text)
    }

    public var text: NSString { storage }
    public var canUndo: Bool { !undoStack.isEmpty }
    public var canRedo: Bool { !redoStack.isEmpty }
    public func sealUndo() {}

    public func load(_ text: String) {
        let old = storage.length
        storage.setString(text)
        undoStack = []
        redoStack = []
        selection = NSRange(location: 0, length: 0)
        onChange?(0, old, storage.length)
    }

    public func replace(_ range: NSRange, with value: String) {
        let edit = Edit(offset: range.location, old: storage.substring(with: range), new: value)
        let selectionBefore = selection
        apply(range, value)
        redoStack = []
        if open != nil { open!.edits.append(edit) } else { undoStack.append(Group(edits: [edit], selection: selectionBefore)) }
    }

    func apply(_ range: NSRange, _ value: String) {
        storage.replaceCharacters(in: range, with: value)
        onChange?(range.location, range.length, (value as NSString).length)
    }

    public func beginChange() {
        if depth == 0 { open = Group(edits: [], selection: selection) }
        depth += 1
    }

    public func endChange() {
        depth -= 1
        if depth == 0, let group = open {
            if !group.edits.isEmpty { undoStack.append(group) }
            open = nil
        }
    }

    public func undo() -> Bool {
        guard let group = undoStack.popLast() else { return false }
        for edit in group.edits.reversed() {
            apply(NSRange(location: edit.offset, length: (edit.new as NSString).length), edit.old)
        }
        selection = group.selection
        redoStack.append(group)
        return true
    }

    public func redo() -> Bool {
        guard let group = redoStack.popLast() else { return false }
        for edit in group.edits {
            apply(NSRange(location: edit.offset, length: (edit.old as NSString).length), edit.new)
            selection = NSRange(location: edit.offset + (edit.new as NSString).length, length: 0)
        }
        undoStack.append(group)
        return true
    }
}
