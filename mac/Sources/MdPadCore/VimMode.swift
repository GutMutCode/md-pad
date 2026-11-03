import Foundation

public enum VimState {
    case normal
    case insert
}

// 편집기 위에서 Vim을 흉내 낸다. 지금은 접기와 구역만 보기를 확인하는 데 필요한 키만 있다.
public final class VimMode {
    public static let escape: Character = "\u{1b}"
    public static let ctrlR: Character = "\u{12}"
    public static let backTab: Character = "\u{19}"

    enum MotionKind {
        case exclusive
        case inclusive
        case linewise
    }

    struct Motion {
        var target: Int
        var kind: MotionKind
        var keepColumn = false
    }

    let editor: EditorBuffer
    public private(set) var state = VimState.normal
    public private(set) var pending = ""
    public private(set) var message = ""
    public var readClipboard: (() -> String?)?
    public var writeClipboard: ((String) -> Void)?
    var register = ""
    var registerLinewise = false
    var seenClipboard: String?
    var wantedColumn = 0
    var lastSearch = ""

    public init(_ editor: EditorBuffer) {
        self.editor = editor
    }

    public var cursor: Int { editor.selectionStart }
    var text: NSString { editor.text }

    public func process(_ c: Character) {
        message = ""
        if state == .insert {
            if c == VimMode.escape { stopInsert() }
            return
        }
        if c == VimMode.escape {
            pending = ""
            moveTo(cursor)
            return
        }

        let keys = pending + String(c)
        pending = ""
        if isPrefix(keys) { pending = keys } else { run(keys) }
    }

    // 입력 모드를 끝낸다. 조합 중인 글자는 앱이 먼저 확정한다.
    func stopInsert() {
        state = .normal
        let at = cursor
        moveTo(at > lineStart(at) ? stepLeft(at) : at)
    }

    func isPrefix(_ keys: String) -> Bool {
        if ["g", "z", "]", "[", " ", " s", "d", "c", "y"].contains(keys) { return true }
        return keys.count == 2 && "dcy".contains(keys.first!) && "g][".contains(keys.last!)
    }

    func run(_ keys: String) {
        if let op = keys.first, "dcy".contains(op), keys.count > 1 {
            runOperator(op, String(keys.dropFirst()))
            return
        }
        if let move = motion(keys) {
            moveTo(move.target, keepColumn: move.keepColumn)
            return
        }
        switch keys {
        case "\t", "za": toggleFold()
        case String(VimMode.backTab), "zA": withFolds { $0.cycleAll() }
        case "zc", "zC": withFolds { _ = $0.close(cursor) }
        case "zo": withFolds { $0.open(cursor) }
        case "zO": withFolds { $0.openSubtree(cursor) }
        case "zM": withFolds { $0.closeAll() }
        case "zR": withFolds { $0.openAll() }
        case "zm": withFolds { $0.showFewerLevels() }
        case "zr": withFolds { $0.showMoreLevels() }
        case "zn", " sn": narrowToSection()
        case "zN", " sN": editor.widen()
        case "x":
            let at = cursor
            if at < lineEnd(at) { replaceRange(at, stepRight(at), ""); moveTo(at) }
        case "D":
            let at = cursor
            replaceRange(at, lineEnd(at), "")
            moveTo(at)
        case "i": startInsert(cursor)
        case "a": startInsert(cursor < lineEnd(cursor) ? stepRight(cursor) : cursor)
        case "I": startInsert(firstNonBlank(lineStart(cursor)))
        case "A": startInsert(lineEnd(cursor))
        case "o": openLine(below: true)
        case "O": openLine(below: false)
        case "p": paste(after: true)
        case "P": paste(after: false)
        case "u": undo(editor.undo, nothing: "되돌릴 것이 없습니다.")
        case String(VimMode.ctrlR): undo(editor.redo, nothing: "다시 할 것이 없습니다.")
        default: message = "없는 명령입니다: \(keys)"
        }
    }

    // `/`로 찾는다. 접힌 곳에 가면 그곳을 편다.
    public func search(_ query: String) {
        let all = text
        let from = min(cursor + 1, all.length)
        var found = all.range(of: query, options: [], range: NSRange(location: from, length: all.length - from))
        if found.location == NSNotFound { found = all.range(of: query) }
        guard found.location != NSNotFound else {
            message = "찾지 못했습니다: \(query)"
            return
        }
        editor.folds.reveal(found.location)
        moveTo(found.location)
    }

    func toggleFold() {
        withFolds { _ = $0.toggle(cursor) }
    }

    func withFolds(_ run: (Folds) -> Void) {
        let folds = editor.folds
        run(folds)
        if let fold = folds.around(cursor) { moveTo(firstNonBlank(lineStart(fold.start))) } else { moveTo(cursor) }
    }

    func narrowToSection() {
        let all = text
        guard let section = Outline.sectionLines(all, Outline.locate(all, cursor).line, includeTrailingBlanks: false) else {
            message = "제목 아래에서 쓸 수 있습니다."
            return
        }
        let spans = Outline.lineSpans(all)
        let keep = editor.store.selection
        editor.narrow(spans[section.first].start, spans[section.last].end)
        editor.store.selection = keep
        moveTo(cursor)
    }

    func undo(_ run: () -> Bool, nothing: String) {
        let hadNarrow = editor.isNarrowed
        let before = editor.store.text.copy() as! NSString
        let done = run()
        if hadNarrow && !done { message = "구역 밖의 변경은 전체 보기에서 되돌립니다." }
        else if before.isEqual(to: editor.store.text as String) { message = nothing }
        moveTo(cursor)
    }

    // MARK: 움직임

    func motion(_ keys: String) -> Motion? {
        let at = cursor
        switch keys {
        case "h": return Motion(target: at > lineStart(at) ? stepLeft(at) : at, kind: .exclusive)
        case "l": return Motion(target: at < lineEnd(at) ? stepRight(at) : at, kind: .exclusive)
        case "j": return vertical(+1)
        case "k": return vertical(-1)
        case "0": return Motion(target: lineStart(at), kind: .exclusive)
        case "^": return Motion(target: firstNonBlank(lineStart(at)), kind: .exclusive)
        case "$":
            let end = lineEnd(at)
            return Motion(target: end > lineStart(at) ? stepLeft(end) : end, kind: .inclusive)
        case "w": return Motion(target: wordForward(at), kind: .exclusive)
        case "e": return Motion(target: wordEnd(at), kind: .inclusive)
        case "b": return Motion(target: wordBackward(at), kind: .exclusive)
        case "gg": return Motion(target: firstNonBlank(0), kind: .linewise)
        case "G":
            let target = Outline.lineSpans(text).last!.start
            let shown = editor.folds.around(target).map { lineStart($0.start) } ?? target
            return Motion(target: firstNonBlank(shown), kind: .linewise)
        case "]]": return headingJump(forward: true)
        case "[[": return headingJump(forward: false)
        default: return nil
        }
    }

    func vertical(_ delta: Int) -> Motion? {
        let next = delta > 0 ? nextVisibleLine(lineStart(cursor)) : previousVisibleLine(lineStart(cursor))
        guard next >= 0 else { return nil }
        return Motion(target: atColumn(next), kind: .linewise, keepColumn: true)
    }

    func headingJump(forward: Bool) -> Motion? {
        let all = text
        let spans = Outline.lineSpans(all)
        let line = Outline.locate(all, cursor).line
        let candidates = Outline.headings(all).map(\.line).filter {
            (forward ? $0 > line : $0 < line) && editor.folds.around(spans[$0].start) == nil
        }
        guard let target = forward ? candidates.first : candidates.last else { return nil }
        return Motion(target: spans[target].start, kind: .exclusive)
    }

    // 접힌 줄을 건너뛴 다음 줄의 시작. 없으면 -1.
    func nextVisibleLine(_ i: Int) -> Int {
        nextLineStart(editor.folds.endOwned(by: lineEnd(i)) ?? i)
    }

    func previousVisibleLine(_ i: Int) -> Int {
        let previous = previousLineStart(i)
        if previous >= 0, let fold = editor.folds.around(previous) { return lineStart(fold.start) }
        return previous
    }

    func atColumn(_ start: Int) -> Int {
        let end = lineEnd(start)
        let last = end > start ? stepLeft(end) : end
        return min(start + wantedColumn, last)
    }

    func moveTo(_ index: Int, keepColumn: Bool = false) {
        var at = min(max(index, 0), text.length)
        let end = lineEnd(at)
        if at == end && end > lineStart(at) { at = stepLeft(end) }
        editor.select(at)
        if !keepColumn { wantedColumn = at - lineStart(at) }
    }

    func lineStart(_ i: Int) -> Int {
        let all = text
        var i = min(i, all.length)
        while i > 0 && all.character(at: i - 1) != 10 { i -= 1 }
        return i
    }

    func lineEnd(_ i: Int) -> Int {
        let all = text
        var i = min(i, all.length)
        while i < all.length && all.character(at: i) != 10 && all.character(at: i) != 13 { i += 1 }
        return i
    }

    func nextLineStart(_ i: Int) -> Int {
        let all = text
        let end = lineEnd(i)
        if end >= all.length { return -1 }
        return all.character(at: end) == 13 && end + 1 < all.length ? end + 2 : end + 1
    }

    func previousLineStart(_ i: Int) -> Int {
        let start = lineStart(i)
        return start > 0 ? lineStart(start - 1) : -1
    }

    func firstNonBlank(_ start: Int) -> Int {
        let all = text
        var i = start
        let end = lineEnd(start)
        while i < end && (all.character(at: i) == 32 || all.character(at: i) == 9) { i += 1 }
        return i
    }

    func stepLeft(_ i: Int) -> Int {
        i > 0 ? text.rangeOfComposedCharacterSequence(at: i - 1).location : 0
    }

    func stepRight(_ i: Int) -> Int {
        i < text.length ? NSMaxRange(text.rangeOfComposedCharacterSequence(at: i)) : i
    }

    // 0: 공백, 1: 낱말, 2: 기호
    func kind(_ i: Int) -> Int {
        let c = text.character(at: i)
        guard let scalar = Unicode.Scalar(c) else { return 1 }
        if CharacterSet.whitespacesAndNewlines.contains(scalar) { return 0 }
        return CharacterSet.alphanumerics.contains(scalar) || c == 95 ? 1 : 2
    }

    func wordForward(_ from: Int) -> Int {
        let length = text.length
        var i = from
        if i < length {
            let first = kind(i)
            while i < length && first != 0 && kind(i) == first { i += 1 }
        }
        while i < length && kind(i) == 0 { i += 1 }
        // 접힌 곳은 없는 것처럼 건너뛴다.
        if let fold = editor.folds.around(i) {
            let after = nextLineStart(fold.end)
            i = after >= 0 ? firstNonBlank(after) : fold.start
        }
        return i
    }

    func wordEnd(_ from: Int) -> Int {
        let length = text.length
        var i = min(from + 1, length)
        while i < length && kind(i) == 0 { i += 1 }
        if i >= length { return max(length - 1, 0) }
        let current = kind(i)
        while i + 1 < length && kind(i + 1) == current { i += 1 }
        return i
    }

    func wordBackward(_ from: Int) -> Int {
        var i = from
        while i > 0 && kind(i - 1) == 0 { i -= 1 }
        if i == 0 { return 0 }
        let current = kind(i - 1)
        while i > 0 && kind(i - 1) == current { i -= 1 }
        if let fold = editor.folds.around(i) { return lineStart(fold.start) }
        return i
    }

    // MARK: 편집

    func runOperator(_ op: Character, _ keys: String) {
        if keys == String(op) {
            applyLinewise(op, cursor, cursor)
            return
        }
        guard let move = motion(keys) else {
            message = "없는 명령입니다: \(op)\(keys)"
            return
        }
        if move.kind == .linewise {
            applyLinewise(op, min(cursor, move.target), max(cursor, move.target))
            return
        }

        var (from, to) = (min(cursor, move.target), max(cursor, move.target))
        if keys == "w" {
            // 줄을 넘지 않는다. cw는 낱말 뒤의 공백을 남긴다.
            to = min(to, lineEnd(from))
            if op == "c" { to = min(wordEnd(from) + 1, to) }
        } else if move.kind == .inclusive {
            to = stepRight(to)
        }
        applyCharwise(op, from, to)
    }

    func applyCharwise(_ op: Character, _ from: Int, _ to: Int) {
        let body = text.substring(with: NSRange(location: from, length: to - from))
        switch op {
        case "y":
            yank(body, linewise: false)
            moveTo(from)
        case "d":
            setRegister(body, linewise: false)
            replaceRange(from, to, "")
            moveTo(from)
        default:
            setRegister(body, linewise: false)
            replaceRange(from, to, "")
            startInsert(from)
        }
    }

    func applyLinewise(_ op: Character, _ a: Int, _ b: Int) {
        var b = b
        // Vim처럼 접힌 줄은 한 줄로 친다. cc는 보이는 제목만 바꾸고 숨은 글은 남긴다.
        if op != "c", let foldEnd = editor.folds.endOwned(by: lineEnd(b)) {
            b = foldEnd
            message = op == "d" ? "접힌 줄까지 잘라냈습니다. u로 되돌립니다." : "접힌 줄까지 복사했습니다."
        }

        let first = lineStart(a)
        let lastEnd = lineEnd(b)
        let next = nextLineStart(b)
        let body = text.substring(with: NSRange(location: first, length: lastEnd - first))
        switch op {
        case "y":
            yank(body, linewise: true)
            moveTo(lineStart(cursor) != first ? atColumn(first) : cursor)
        case "d":
            setRegister(body, linewise: true)
            if next >= 0 {
                replaceRange(first, next, "")
                moveTo(firstNonBlank(first))
            } else if first > 0 {
                let previousEnd = lineEnd(first - 1)
                replaceRange(previousEnd, lastEnd, "")
                let shown = editor.folds.around(previousEnd)?.start ?? previousEnd
                moveTo(firstNonBlank(lineStart(shown)))
            } else {
                replaceRange(first, lastEnd, "")
                moveTo(first)
            }
        default:
            setRegister(body, linewise: true)
            replaceRange(first, lastEnd, "")
            startInsert(first)
        }
    }

    func openLine(below: Bool) {
        let start = lineStart(cursor)
        let indent = text.substring(with: NSRange(location: start, length: firstNonBlank(start) - start))
        if below {
            let end = editor.folds.endOwned(by: lineEnd(cursor)) ?? lineEnd(cursor)
            replaceRange(end, end, "\n" + indent)
            startInsert(end + 1 + (indent as NSString).length)
        } else {
            replaceRange(start, start, indent + "\n")
            startInsert(start + (indent as NSString).length)
        }
    }

    func paste(after: Bool) {
        pickUpClipboard()
        if registerLinewise {
            if after {
                let end = editor.folds.endOwned(by: lineEnd(cursor)) ?? lineEnd(cursor)
                replaceRange(end, end, "\n" + register)
                moveTo(firstNonBlank(end + 1))
            } else {
                let start = lineStart(cursor)
                replaceRange(start, start, register + "\n")
                moveTo(firstNonBlank(start))
            }
        } else if !register.isEmpty {
            let at = after && cursor < lineEnd(cursor) ? stepRight(cursor) : cursor
            replaceRange(at, at, register)
            moveTo(register.contains("\n") ? at : at + (register as NSString).length - 1)
        }
    }

    // 다른 프로그램에서 복사한 글이 있으면 p가 그 글을 쓴다.
    func pickUpClipboard() {
        guard let clip = readClipboard?(), clip != seenClipboard else { return }
        seenClipboard = clip
        setRegister(clip, linewise: false)
    }

    func setRegister(_ body: String, linewise: Bool) {
        register = body
        registerLinewise = linewise
    }

    // y는 클립보드에도 쓰고, 지운 글은 내부에만 둔다.
    func yank(_ body: String, linewise: Bool) {
        setRegister(body, linewise: linewise)
        seenClipboard = body
        writeClipboard?(body)
    }

    func replaceRange(_ from: Int, _ to: Int, _ value: String) {
        editor.replace(from, to - from, value)
    }

    func startInsert(_ at: Int) {
        state = .insert
        editor.select(at)
    }

    // 찾기 막대에서 찾던 글을 n, N으로 이어서 찾는다.
    public func useSearch(_ query: String) {
        if !query.isEmpty { lastSearch = query }
    }

    // 메뉴나 단축키로 글을 바꾼 뒤. 새 제목·항목을 만들었으면 바로 쓸 수 있게 입력 모드로 간다.
    public func afterExternalEdit(enterInsert: Bool) {
        pending = ""
        if enterInsert {
            state = .insert
        } else {
            state = .normal
            moveTo(cursor)
        }
    }

    // 앱에서 Vim 모드를 끄거나 입력 모드로 시작할 때 쓴다.
    public func enterNormal() {
        pending = ""
        state = .normal
        moveTo(cursor)
    }
}
