import Foundation

public enum HeadingJump {
    case next
    case previous
    case nextSameLevel
    case previousSameLevel
    case parent
}

typealias Position = (line: Int, column: Int)

// org-mode와 Doom Emacs에서 가져온 구조 편집: 제목·목록 추가, 단계 변경, 구역 이동.
// 문서를 줄 목록으로 계산한 뒤 달라진 줄만 편집기에 반영하므로, 실행 취소 한 번으로 되돌아간다.
// 위치와 길이는 모두 NSString과 같은 UTF-16 기준이다.
extension Outline {
    static let headingPattern = try! NSRegularExpression(pattern: #"^(#{1,6})(?:[ \t]+|$)"#)
    static let checkboxPattern = try! NSRegularExpression(pattern: #"^([ \t]*(?:[-+*]|\d{1,9}[.)])[ \t]+)\[( |x|X)\](?:[ \t]+|$)"#)
    static let tableRulePattern = try! NSRegularExpression(pattern: #"^\s*\|?\s*:?-+:?\s*(\|\s*:?-+:?\s*)*\|?\s*$"#)
    static let itemGroups = try! NSRegularExpression(pattern: #"^([ \t]*)([-+*]|\d{1,9}[.)])(?:[ \t]+|$)"#)

    // MARK: 추가

    // org-mode의 C-RET: 어디에 있든 지금 구역(하위 제목 포함)이 끝나는 곳에 같은 단계의 제목을 만든다.
    public static func addHeading(_ editor: EditorBuffer) {
        addHeadingAtSectionEnd(editor, levelChange: 0)
    }

    static func addHeadingAtSectionEnd(_ editor: EditorBuffer, levelChange: Int) {
        let text = editor.text
        let before = splitLines(text)
        let code = codeLines(before)
        let line = locate(text, editor.selectionStart).line
        let owner = nearestHeading(before, code, line)
        let marker = String(repeating: "#", count: owner < 0 ? 1 : min(headingLevel(before[owner]) + levelChange, 6)) + " "

        var last = sectionEnd(before, code, owner) - 1
        while last >= 0 && isBlank(before[last]) { last -= 1 }

        var lines = before
        if last < 0 {
            lines[0] = marker
            commit(editor, before, lines, (0, length(marker)))
            return
        }

        var at = last + 1
        lines.insert("", at: at)
        at += 1
        lines.insert(marker, at: at)
        if at + 1 < lines.count && !isBlank(lines[at + 1]) { lines.insert("", at: at + 1) }
        commit(editor, before, lines, (at, length(marker)))
    }

    // Doom Emacs의 C-RET: 줄을 나누지 않고, 목록이면 하위 항목 뒤에 새 항목, 표면 새 행, 그 밖이면 구역 끝에 새 제목을 만든다.
    public static func addSibling(_ editor: EditorBuffer) {
        addSameKind(editor, below: true)
    }

    // Doom Emacs의 C-S-RET: 목록이면 위에 새 항목, 표면 위에 새 행, 그 밖이면 지금 구역의 제목 위에 새 제목을 만든다.
    public static func addAbove(_ editor: EditorBuffer) {
        addSameKind(editor, below: false)
    }

    static func addSameKind(_ editor: EditorBuffer, below: Bool) {
        let text = editor.text
        let before = splitLines(text)
        let code = codeLines(before)
        let line = locate(text, editor.selectionStart + editor.selectionLength).line

        if let item = itemAt(before, code, line) { addItem(editor, before, code, item, below: below) }
        else if !code[line] && isTableRow(before[line]) { addTableRow(editor, before, line, below: below) }
        else if below { addHeadingAtSectionEnd(editor, levelChange: 0) }
        else { addHeadingAboveSection(editor, before, code, line) }
    }

    // 줄이 속한 목록 항목의 첫 줄. 항목 줄 자신과 항목 안의 들여쓴 글, 항목 사이의 빈 줄이 여기에 든다. 없으면 nil.
    static func itemAt(_ lines: [String], _ code: [Bool], _ line: Int) -> Int? {
        if code[line] || headingLevel(lines[line]) > 0 { return nil }
        if isItem(lines[line]) { return line }

        if isBlank(lines[line]) {
            // 뒤에 항목이 이어질 때만 목록 안의 빈 줄이다.
            var next = line + 1
            while next < lines.count && isBlank(lines[next]) { next += 1 }
            if next >= lines.count || code[next] || !isItem(lines[next]) { return nil }

            var previous = line - 1
            while previous >= 0 && isBlank(lines[previous]) { previous -= 1 }
            return previous >= 0 ? itemAt(lines, code, previous) : nil
        }

        let indent = indentOf(lines[line])
        if indent == 0 { return nil }

        for i in stride(from: line - 1, through: 0, by: -1) {
            if isBlank(lines[i]) { continue }
            if code[i] || headingLevel(lines[i]) > 0 { return nil }
            if isItem(lines[i]) && indentOf(lines[i]) < indent { return i }
            if indentOf(lines[i]) == 0 { return nil }
        }
        return nil
    }

    static func addItem(_ editor: EditorBuffer, _ before: [String], _ code: [Bool], _ line: Int, below: Bool) {
        var lines = before
        let (indent, bullet) = itemParts(before[line])!

        // 체크박스 목록이면 새 항목에도 체크박스를 붙인다.
        let box = matches(checkboxPattern, before[line]) ? "[ ] " : ""
        let at = insertItem(&lines, code, line, "\(indent)\(below ? nextBullet(bullet) : bullet) \(box)", below: below)
        commit(editor, before, lines, (at, length(lines[at])))
    }

    // 항목의 위나 아래(하위 항목 뒤)에 새 항목 줄을 넣고 번호를 다시 매긴다. 넣은 줄의 번호를 돌려준다.
    static func insertItem(_ lines: inout [String], _ code: [Bool], _ item: Int, _ newItem: String, below: Bool) -> Int {
        let gap = Array(repeating: "", count: itemGap(lines, code, item))
        var at = item
        if below {
            at = lastDescendant(lines, code, item) + 1
            lines.insert(contentsOf: gap, at: at)
            at += gap.count
            lines.insert(newItem, at: at)
        } else {
            lines.insert(newItem, at: at)
            lines.insert(contentsOf: gap, at: at + 1)
        }
        renumber(&lines, at)
        return at
    }

    // org-mode의 org-list-separating-blank-lines-number: 항목 사이를 띄운 목록이면 새 항목도 같은 줄 수만큼 띄운다.
    static func itemGap(_ lines: [String], _ code: [Bool], _ item: Int) -> Int {
        let last = lastDescendant(lines, code, item)
        let next = nextItemAtIndent(lines, code, last, indentOf(lines[item]))
        if next >= 0 { return blankLinesAbove(lines, next) }
        if previousSibling(lines, code, item) >= 0 { return blankLinesAbove(lines, item) }

        // 항목이 하나뿐이면 그 안에 빈 줄이 있을 때만 띄운다.
        return (item + 1..<max(item + 1, last)).contains { isBlank(lines[$0]) } ? 1 : 0
    }

    static func blankLinesAbove(_ lines: [String], _ line: Int) -> Int {
        var count = 0
        while line - count > 0 && isBlank(lines[line - count - 1]) { count += 1 }
        return count
    }

    static func addTableRow(_ editor: EditorBuffer, _ before: [String], _ line: Int, below: Bool) {
        var lines = before
        let cells = max(before[line].filter { $0 == "|" }.count - 1, 1)
        var at = below ? line + 1 : line

        // 머리글 바로 아래에는 구분선이 있어야 하므로 그 뒤에 넣는다.
        if below && at < before.count && matches(tableRulePattern, before[at]) { at += 1 }
        lines.insert("|" + String(repeating: "  |", count: cells), at: at)
        commit(editor, before, lines, (at, 2))
    }

    static func addHeadingAboveSection(_ editor: EditorBuffer, _ before: [String], _ code: [Bool], _ line: Int) {
        var lines = before
        let owner = nearestHeading(before, code, line)
        let marker = String(repeating: "#", count: owner < 0 ? 1 : headingLevel(before[owner])) + " "
        if owner < 0 && isBlank(before[line]) {
            lines[line] = marker
            commit(editor, before, lines, (line, length(marker)))
            return
        }

        var at = owner < 0 ? line : owner
        if at > 0 && !isBlank(lines[at - 1]) {
            lines.insert("", at: at)
            at += 1
        }
        lines.insert(marker, at: at)
        lines.insert("", at: at + 1)
        commit(editor, before, lines, (at, length(marker)))
    }

    // Doom Emacs의 C-M-RET: 목록이면 바로 아래에 하위 항목을, 그 밖이면 지금 구역 끝에 하위 제목을 만든다.
    public static func addSubheading(_ editor: EditorBuffer) {
        let text = editor.text
        let before = splitLines(text)
        let code = codeLines(before)
        let line = locate(text, editor.selectionStart).line
        guard !code[line], let (_, bullet) = itemParts(before[line]) else {
            addHeadingAtSectionEnd(editor, levelChange: 1)
            return
        }

        var lines = before
        let childBullet = isNumbered(bullet) ? "1\(bullet.last!)" : bullet
        lines.insert(String(repeating: " ", count: contentColumn(before[line])) + childBullet + " ", at: line + 1)
        renumber(&lines, line + 1)
        commit(editor, before, lines, (line + 1, length(lines[line + 1])))
    }

    // org-mode의 M-S-RET: 체크박스가 있는 새 항목을 만든다. 일반 글 아래에서는 새 목록을 시작한다.
    public static func addCheckboxItem(_ editor: EditorBuffer) {
        let text = editor.text
        let before = splitLines(text)
        let code = codeLines(before)
        let line = locate(text, editor.selectionStart).line
        var lines = before

        if let owner = itemAt(before, code, line) {
            let (indent, bullet) = itemParts(before[owner])!
            let at = insertItem(&lines, code, owner, "\(indent)\(nextBullet(bullet)) [ ] ", below: true)
            commit(editor, before, lines, (at, length(lines[at])))
        } else if isBlank(before[line]) {
            lines[line] = "- [ ] "
            commit(editor, before, lines, (line, length(lines[line])))
        } else {
            lines.insert("- [ ] ", at: line + 1)
            commit(editor, before, lines, (line + 1, length(lines[line + 1])))
        }
    }

    // MARK: 켜고 끄기

    // 고른 줄의 범위. 끝이 다음 줄 맨 앞이면 그 줄은 고르지 않은 것으로 본다.
    static func selectedLines(_ editor: EditorBuffer) -> (from: Position, to: Position, last: Int) {
        let text = editor.text
        let from = locate(text, editor.selectionStart)
        let to = locate(text, editor.selectionStart + editor.selectionLength)
        return (from, to, to.column == 0 && to.line > from.line ? to.line - 1 : to.line)
    }

    // org-mode의 org-toggle-checkbox: 체크를 켜고 끈다. 체크박스가 없는 줄에는 새로 붙인다. 빈 항목을 새로 만들었으면 true.
    @discardableResult
    public static func toggleCheckbox(_ editor: EditorBuffer) -> Bool {
        let before = splitLines(editor.text)
        let code = codeLines(before)
        let (from, to, last) = selectedLines(editor)

        var lead = from.line
        while lead < last && isBlank(before[lead]) { lead += 1 }
        let leadMark = code[lead] ? nil : checkboxMatch(before[lead])?.mark
        let mark = leadMark == " " ? "x" : " "

        var lines = before
        for i in from.line...last where !(code[i] || (isBlank(before[i]) && from.line != last)) {
            lines[i] = withCheckbox(before[i], mark)
        }

        commit(editor, before, lines, shiftStart(from, to, before, lines), shiftColumn(to, before, lines))
        return from.line == last && isBlank(before[from.line])
    }

    static func withCheckbox(_ line: String, _ mark: String) -> String {
        if let box = checkboxMatch(line) { return "\(box.prefix)[\(mark)]\(substring(line, from: length(box.prefix) + 3))" }
        if let item = itemMatch(line) { return "\(item.indent)\(item.bullet) [ ] \(substring(line, from: item.length))" }
        if headingLevel(line) > 0 { return line }

        let indent = indentOf(line)
        return "\(substring(line, to: indent))- [ ] \(substring(line, from: indent))"
    }

    // org-mode의 C-c -: 고른 줄을 목록 항목으로 바꾸고, 이미 항목이면 되돌린다. 빈 항목을 새로 만들었으면 true.
    @discardableResult
    public static func toggleListItem(_ editor: EditorBuffer) -> Bool {
        let before = splitLines(editor.text)
        let code = codeLines(before)
        let (from, to, last) = selectedLines(editor)

        var lead = from.line
        while lead < last && isBlank(before[lead]) { lead += 1 }
        let remove = !code[lead] && isItem(before[lead])

        var lines = before
        for i in from.line...last where !(code[i] || (isBlank(before[i]) && from.line != last)) {
            lines[i] = remove ? removeBullet(before[i]) : addBullet(before[i])
        }

        commit(editor, before, lines, shiftStart(from, to, before, lines), shiftColumn(to, before, lines))
        return !remove && from.line == last && isBlank(before[from.line])
    }

    // org-mode의 org-toggle-heading: 고른 줄을 제목으로 바꾸고, 이미 제목이면 일반 글로 되돌린다. 빈 제목을 새로 만들었으면 true.
    @discardableResult
    public static func toggleHeading(_ editor: EditorBuffer) -> Bool {
        let before = splitLines(editor.text)
        let code = codeLines(before)
        let (from, to, last) = selectedLines(editor)

        var lead = from.line
        while lead < last && isBlank(before[lead]) { lead += 1 }
        let remove = !code[lead] && headingLevel(before[lead]) > 0
        let leadIsItem = !code[lead] && isItem(before[lead])

        // 새 제목은 지금 구역의 하위 단계가 된다.
        let owner = nearestHeading(before, code, from.line)
        let marker = String(repeating: "#", count: owner < 0 ? 1 : min(headingLevel(before[owner]) + 1, 6)) + " "

        var lines = before
        for i in from.line...last where !(code[i] || (isBlank(before[i]) && from.line != last)) {
            let heading = headingLength(before[i])
            let item = itemMatch(before[i])
            if remove {
                if let heading { lines[i] = substring(before[i], from: heading) }
            } else if leadIsItem {
                // 첫 줄이 목록이면 목록 항목만, 일반 글이면 일반 글만 바꾼다.
                if let item { lines[i] = marker + substring(before[i], from: item.length) }
            } else if heading == nil && item == nil {
                lines[i] = marker + before[i].drop { $0 == " " || $0 == "\t" }
            }
        }

        commit(editor, before, lines, shiftStart(from, to, before, lines), shiftColumn(to, before, lines))
        return !remove && from.line == last && isBlank(before[from.line])
    }

    static func addBullet(_ line: String) -> String {
        if isItem(line) { return line }
        if let heading = headingLength(line) { return "- " + substring(line, from: heading) }

        let indent = indentOf(line)
        return "\(substring(line, to: indent))- \(substring(line, from: indent))"
    }

    static func removeBullet(_ line: String) -> String {
        guard let item = itemMatch(line) else { return line }
        return item.indent + substring(line, from: item.length)
    }

    // MARK: 옮기기

    // org-mode의 M-↑/↓: 제목이면 구역 전체, 목록이면 하위 항목까지, 일반 글이면 문단을 앞뒤의 같은 단계와 맞바꾼다.
    // 여러 줄을 골랐으면 그 줄들을 옮긴다. 옮길 수 없으면 false.
    @discardableResult
    public static func move(_ editor: EditorBuffer, _ direction: Int) -> Bool {
        let (from, _, last) = selectedLines(editor)
        if last > from.line { return moveLines(editor, direction) }

        let before = splitLines(editor.text)
        let code = codeLines(before)
        let line = from.line
        guard let moved = currentBlock(before, code, line), let other = neighborBlock(before, code, line, moved, direction) else { return false }

        let (upper, lower) = direction < 0 ? (other, moved) : (moved, other)
        var lines = swap(before, upper, lower)
        let newFirst = direction < 0 ? upper.first : upper.first + lower.last - upper.last
        let newLine = newFirst + line - moved.first

        // 번호 목록은 원래 첫 번호부터 다시 매긴다.
        if !code[line] && isItem(before[line]) {
            let firstBullet = itemParts(before[siblings(before, code, line)[0]])!.bullet
            if isNumbered(firstBullet) {
                let first = siblings(lines, codeLines(lines), newLine)[0]
                lines[first] = withNumber(lines[first], Int(firstBullet.dropLast())!)
            }
            renumber(&lines, newLine)
        }

        commit(editor, before, lines, (newLine, from.column))
        return true
    }

    // org-mode의 M-S-↑/↓: 구조와 상관없이 고른 줄만 옮긴다. 옮길 수 없으면 false.
    @discardableResult
    public static func moveLines(_ editor: EditorBuffer, _ direction: Int) -> Bool {
        let before = splitLines(editor.text)
        let (from, to, last) = selectedLines(editor)

        let neighbor = direction < 0 ? from.line - 1 : last + 1
        if neighbor < 0 || neighbor >= before.count { return false }

        let lines = direction < 0
            ? swap(before, (neighbor, neighbor), (from.line, last))
            : swap(before, (from.line, last), (neighbor, neighbor))
        commit(editor, before, lines, (from.line + direction, from.column), (to.line + direction, to.column))
        return true
    }

    static func swap(_ lines: [String], _ upper: (first: Int, last: Int), _ lower: (first: Int, last: Int)) -> [String] {
        Array(lines[..<upper.first])
            + lines[lower.first...lower.last]
            + lines[(upper.last + 1)..<lower.first]
            + lines[upper.first...upper.last]
            + lines[(lower.last + 1)...]
    }

    static func currentBlock(_ lines: [String], _ code: [Bool], _ line: Int) -> (first: Int, last: Int)? {
        if isBlank(lines[line]) { return nil }
        if code[line] { return isFence(lines[line]) ? group(lines, code, line) : (line, line) }
        if isTableRow(lines[line]) { return (line, line) }
        if headingLevel(lines[line]) > 0 { return (line, lastContentLine(lines, sectionEnd(lines, code, line) - 1)) }
        if isItem(lines[line]) { return (line, lastDescendant(lines, code, line)) }
        return group(lines, code, line)
    }

    static func neighborBlock(_ lines: [String], _ code: [Bool], _ line: Int, _ block: (first: Int, last: Int), _ direction: Int) -> (first: Int, last: Int)? {
        let current = lines[line]
        if code[line] && !isFence(current) {
            let i = line + direction
            return i >= 0 && i < lines.count && code[i] && !isFence(lines[i]) ? (i, i) : nil
        }
        if !code[line] && isTableRow(current) {
            let i = line + direction
            let movable = i >= 0 && i < lines.count && isTableRow(lines[i]) && !matches(tableRulePattern, lines[i]) && !matches(tableRulePattern, current)
            return movable ? (i, i) : nil
        }
        if !code[line] && headingLevel(current) > 0 { return neighborSection(lines, code, line, direction) }
        if !code[line] && isItem(current) { return neighborItem(lines, code, line, direction) }

        // 문단은 빈 줄 건너의 글 묶음과 맞바꾸고, 제목은 넘어가지 않는다.
        var next = direction < 0 ? block.first - 1 : block.last + 1
        while next >= 0 && next < lines.count && !code[next] && isBlank(lines[next]) { next += direction }
        if next < 0 || next >= lines.count || (!code[next] && headingLevel(lines[next]) > 0) { return nil }
        return group(lines, code, next)
    }

    static func neighborSection(_ lines: [String], _ code: [Bool], _ line: Int, _ direction: Int) -> (first: Int, last: Int)? {
        let level = headingLevel(lines[line])
        if direction > 0 {
            let next = sectionEnd(lines, code, line)
            if next >= lines.count || headingLevel(lines[next]) != level { return nil }
            return (next, lastContentLine(lines, sectionEnd(lines, code, next) - 1))
        }

        for i in stride(from: line - 1, through: 0, by: -1) {
            let other = code[i] ? 0 : headingLevel(lines[i])
            if other == 0 || other > level { continue }
            return other == level ? (i, lastContentLine(lines, line - 1)) : nil
        }
        return nil
    }

    static func neighborItem(_ lines: [String], _ code: [Bool], _ line: Int, _ direction: Int) -> (first: Int, last: Int)? {
        let sibling = direction < 0
            ? previousSibling(lines, code, line)
            : nextItemAtIndent(lines, code, lastDescendant(lines, code, line), indentOf(lines[line]))
        return sibling < 0 ? nil : (sibling, lastDescendant(lines, code, sibling))
    }

    // 빈 줄과 제목으로 나뉜 글 묶음. 코드 블록은 통째로 한 묶음이다.
    static func group(_ lines: [String], _ code: [Bool], _ line: Int) -> (first: Int, last: Int) {
        if code[line] { return codeGroup(code, line) }

        func inGroup(_ i: Int) -> Bool { !code[i] && !isBlank(lines[i]) && headingLevel(lines[i]) == 0 }
        var first = line
        var last = line
        while first > 0 && inGroup(first - 1) { first -= 1 }
        while last + 1 < lines.count && inGroup(last + 1) { last += 1 }
        return (first, last)
    }

    static func isTableRow(_ line: String) -> Bool {
        line.drop { $0.isWhitespace }.hasPrefix("|")
    }

    // MARK: 제목 이동과 글 시작

    // 제목으로 건너뛸 줄. 없으면 -1.
    public static func findHeading(_ text: NSString, _ line: Int, _ jump: HeadingJump) -> Int {
        let lines = splitLines(text)
        let code = codeLines(lines)
        let owner = nearestHeading(lines, code, line)
        switch jump {
        case .next:
            return (line + 1..<max(line + 1, lines.count)).first { !code[$0] && headingLevel(lines[$0]) > 0 } ?? -1
        case .previous:
            return stride(from: line - 1, through: 0, by: -1).first { !code[$0] && headingLevel(lines[$0]) > 0 } ?? -1
        case .nextSameLevel:
            if owner < 0 { return findHeading(text, line, .next) }
            return neighborSection(lines, code, owner, 1)?.first ?? -1
        case .previousSameLevel:
            if owner < 0 { return -1 }
            return line != owner ? owner : neighborSection(lines, code, owner, -1)?.first ?? -1
        case .parent:
            if owner < 0 { return -1 }
            if line != owner { return owner }
            let level = headingLevel(lines[owner])
            return stride(from: owner - 1, through: 0, by: -1).first {
                !code[$0] && headingLevel(lines[$0]) > 0 && headingLevel(lines[$0]) < level
            } ?? -1
        }
    }

    // 줄에서 글이 시작하는 칸: 제목 기호, 목록 기호, 체크박스, 들여쓰기의 뒤.
    public static func textStart(_ line: String) -> Int {
        if let heading = headingLength(line) { return heading }
        if let box = checkboxMatch(line) { return box.length }
        return itemMatch(line)?.length ?? indentOf(line)
    }

    public static func isCheckboxLine(_ text: NSString, _ line: Int) -> Bool {
        let lines = splitLines(text)
        return !codeLines(lines)[line] && matches(checkboxPattern, lines[line])
    }

    // MARK: 단계

    // org-mode의 M-←/→, M-S-←/→: 제목이나 목록의 단계를 바꾼다. delta는 -1(위로) 또는 +1(아래로). 바꾸지 못하면 false.
    @discardableResult
    public static func changeLevel(_ editor: EditorBuffer, _ delta: Int, withChildren: Bool) -> Bool {
        let (from, to, last) = selectedLines(editor)
        return shift(editor, from, to, from.line, last, delta, withChildren: withChildren, shiftPlainLines: false)
    }

    // Vim의 >>, <<: 고른 줄의 단계를 바꾼다. 제목도 목록도 아닌 줄은 두 칸 들여쓴다.
    @discardableResult
    public static func shiftLines(_ editor: EditorBuffer, _ firstLine: Int, _ lastLine: Int, _ delta: Int) -> Bool {
        let caret = locate(editor.text, editor.selectionStart)
        return shift(editor, caret, caret, firstLine, lastLine, delta, withChildren: false, shiftPlainLines: true)
    }

    static func shift(_ editor: EditorBuffer, _ from: Position, _ to: Position, _ first: Int, _ last: Int, _ delta: Int, withChildren: Bool, shiftPlainLines: Bool) -> Bool {
        let before = splitLines(editor.text)
        let code = codeLines(before)
        var lines = before

        var lead = first
        while lead < last && isBlank(before[lead]) { lead += 1 }

        let changed: Bool
        if !code[lead] && headingLevel(before[lead]) > 0 {
            let end = withChildren && first == last ? sectionEnd(before, code, lead) - 1 : last
            changed = shiftHeadings(&lines, code, lead, end, delta)
        } else if !code[lead] && isItem(before[lead]) {
            let end = withChildren && first == last ? lastDescendant(before, code, lead) : last
            changed = shiftItems(&lines, code, lead, end, delta)
        } else {
            changed = shiftPlainLines && Outline.shiftPlainLines(&lines, lead, last, delta)
        }
        if !changed { return false }

        commit(editor, before, lines, shiftStart(from, to, before, lines), shiftColumn(to, before, lines))
        return true
    }

    static func shiftHeadings(_ lines: inout [String], _ code: [Bool], _ first: Int, _ last: Int, _ delta: Int) -> Bool {
        var headings: [Int] = []
        for i in first...last where !code[i] && headingLevel(lines[i]) > 0 {
            // 마크다운 제목은 1~6단계뿐이다. 하나라도 벗어나면 구조가 어긋나므로 아무것도 바꾸지 않는다.
            let level = headingLevel(lines[i]) + delta
            if level < 1 || level > 6 { return false }
            headings.append(i)
        }
        for i in headings { lines[i] = delta > 0 ? "#" + lines[i] : String(lines[i].dropFirst()) }
        return true
    }

    static func shiftItems(_ lines: inout [String], _ code: [Bool], _ first: Int, _ last: Int, _ delta: Int) -> Bool {
        let indent = indentOf(lines[first])
        let target: Int
        if delta > 0 {
            // 바로 위 같은 단계 항목의 하위로 들어간다. 그런 항목이 없으면 내릴 수 없다.
            let previous = previousSibling(lines, code, first)
            if previous < 0 { return false }
            target = contentColumn(lines[previous])
        } else {
            if indent == 0 { return false }
            let parent = parentItem(lines, code, first)
            target = parent < 0 ? 0 : indentOf(lines[parent])
        }

        let shift = target - indent
        for i in first...last where !(isBlank(lines[i]) || code[i] || headingLevel(lines[i]) > 0) {
            lines[i] = shift > 0 ? String(repeating: " ", count: shift) + lines[i] : substring(lines[i], from: min(-shift, indentOf(lines[i])))
        }

        // 번호 목록은 옮긴 쪽과 남은 쪽의 번호를 다시 매긴다. 새 목록의 첫 항목은 1부터 시작한다.
        if siblings(lines, code, first)[0] == first { lines[first] = withNumber(lines[first], 1) }
        renumber(&lines, first)
        let next = nextItemAtIndent(lines, code, last, indent)
        if next >= 0 {
            if siblings(lines, code, next)[0] == next { lines[next] = withNumber(lines[next], 1) }
            renumber(&lines, next)
        }
        return true
    }

    static func shiftPlainLines(_ lines: inout [String], _ first: Int, _ last: Int, _ delta: Int) -> Bool {
        let width = 2
        var changed = false
        for i in first...last where !isBlank(lines[i]) {
            let updated = delta > 0 ? String(repeating: " ", count: width) + lines[i] : substring(lines[i], from: min(width, indentOf(lines[i])))
            changed = changed || updated != lines[i]
            lines[i] = updated
        }
        return changed
    }

    // MARK: 목록

    static func nextItemAtIndent(_ lines: [String], _ code: [Bool], _ line: Int, _ indent: Int) -> Int {
        for i in listLines(lines, code, line, 1) {
            if indentOf(lines[i]) == indent { return i }
            if indentOf(lines[i]) < indent { return -1 }
        }
        return -1
    }

    static func previousSibling(_ lines: [String], _ code: [Bool], _ line: Int) -> Int {
        let indent = indentOf(lines[line])
        for i in listLines(lines, code, line, -1) {
            if indentOf(lines[i]) == indent { return i }
            if indentOf(lines[i]) < indent { return -1 }
        }
        return -1
    }

    static func parentItem(_ lines: [String], _ code: [Bool], _ line: Int) -> Int {
        let indent = indentOf(lines[line])
        return listLines(lines, code, line, -1).first { indentOf(lines[$0]) < indent } ?? -1
    }

    static func siblings(_ lines: [String], _ code: [Bool], _ line: Int) -> [Int] {
        let indent = indentOf(lines[line])
        var result = [line]
        for i in listLines(lines, code, line, -1) {
            if indentOf(lines[i]) < indent { break }
            if indentOf(lines[i]) == indent { result.insert(i, at: 0) }
        }
        for i in listLines(lines, code, line, 1) {
            if indentOf(lines[i]) < indent { break }
            if indentOf(lines[i]) == indent { result.append(i) }
        }
        return result
    }

    // 목록 항목 줄을 차례로 돌려준다. 제목, 코드, 들여쓰지 않은 일반 줄을 만나면 그 목록은 끝이다.
    static func listLines(_ lines: [String], _ code: [Bool], _ line: Int, _ step: Int) -> [Int] {
        var result: [Int] = []
        var i = line + step
        while i >= 0 && i < lines.count {
            defer { i += step }
            if isBlank(lines[i]) { continue }
            if code[i] || headingLevel(lines[i]) > 0 { break }
            if isItem(lines[i]) { result.append(i) } else if indentOf(lines[i]) == 0 { break }
        }
        return result
    }

    static func renumber(_ lines: inout [String], _ line: Int) {
        var number = -1
        for i in siblings(lines, codeLines(lines), line) {
            let bullet = itemParts(lines[i])!.bullet
            if !isNumbered(bullet) { continue }

            if number < 0 { number = Int(bullet.dropLast())! }
            lines[i] = withNumber(lines[i], number)
            number += 1
        }
    }

    static func withNumber(_ line: String, _ number: Int) -> String {
        guard let item = itemMatch(line), isNumbered(item.bullet) else { return line }
        let start = length(item.indent)
        return substring(line, to: start) + "\(number)\(item.bullet.last!)" + substring(line, from: start + length(item.bullet))
    }

    static func nextBullet(_ bullet: String) -> String {
        isNumbered(bullet) ? "\(Int(bullet.dropLast())! + 1)\(bullet.last!)" : bullet
    }

    static func isNumbered(_ bullet: String) -> Bool {
        bullet.first.map { $0.isASCII && $0.isNumber } ?? false
    }

    static func contentColumn(_ itemLine: String) -> Int {
        let item = itemMatch(itemLine)!
        return max(item.length, length(item.indent) + length(item.bullet) + 1)
    }

    // MARK: 줄 읽기

    static func length(_ text: String) -> Int {
        (text as NSString).length
    }

    static func substring(_ line: String, from: Int) -> String {
        (line as NSString).substring(from: min(from, length(line)))
    }

    static func substring(_ line: String, to: Int) -> String {
        (line as NSString).substring(to: min(to, length(line)))
    }

    static func matches(_ pattern: NSRegularExpression, _ line: String) -> Bool {
        pattern.firstMatch(in: line, range: NSRange(location: 0, length: length(line))) != nil
    }

    static func headingLength(_ line: String) -> Int? {
        headingPattern.firstMatch(in: line, range: NSRange(location: 0, length: length(line)))?.range.length
    }

    static func itemMatch(_ line: String) -> (indent: String, bullet: String, length: Int)? {
        guard let match = itemGroups.firstMatch(in: line, range: NSRange(location: 0, length: length(line))) else { return nil }
        let text = line as NSString
        return (text.substring(with: match.range(at: 1)), text.substring(with: match.range(at: 2)), match.range.length)
    }

    static func itemParts(_ line: String) -> (indent: String, bullet: String)? {
        itemMatch(line).map { ($0.indent, $0.bullet) }
    }

    static func checkboxMatch(_ line: String) -> (prefix: String, mark: String, length: Int)? {
        guard let match = checkboxPattern.firstMatch(in: line, range: NSRange(location: 0, length: length(line))) else { return nil }
        let text = line as NSString
        return (text.substring(with: match.range(at: 1)), text.substring(with: match.range(at: 2)), match.range.length)
    }

    static func shiftColumn(_ position: Position, _ before: [String], _ after: [String]) -> Position {
        (position.line, max(0, position.column + length(after[position.line]) - length(before[position.line])))
    }

    // 줄 맨 앞에서 시작한 선택은 줄 전체를 고른 것이므로 그대로 줄 맨 앞에 둔다.
    static func shiftStart(_ from: Position, _ to: Position, _ before: [String], _ after: [String]) -> Position {
        from.column == 0 && (from.line != to.line || from.column != to.column) ? from : shiftColumn(from, before, after)
    }

    // 달라진 줄 범위만 한 번에 바꾼다.
    static func commit(_ editor: EditorBuffer, _ before: [String], _ after: [String], _ from: Position, _ to: Position? = nil) {
        var first = 0
        while first < before.count && first < after.count && before[first] == after[first] { first += 1 }

        var lastBefore = before.count - 1
        var lastAfter = after.count - 1
        while lastBefore >= first && lastAfter >= first && before[lastBefore] == after[lastAfter] {
            lastBefore -= 1
            lastAfter -= 1
        }

        let text = editor.text
        let spans = lineSpans(text)
        let newline = editor.newline
        let added = lastAfter >= first ? after[first...lastAfter].joined(separator: newline) : ""
        var (changeStart, changeEnd, value) = (0, 0, "")
        if lastBefore >= first && lastAfter >= first {
            (changeStart, changeEnd, value) = (spans[first].start, spans[lastBefore].end, added)
        } else if lastBefore >= first {
            (changeStart, changeEnd) = lastBefore + 1 < spans.count
                ? (spans[first].start, spans[lastBefore + 1].start)
                : (spans[first - 1].end, spans[lastBefore].end)
        } else if lastAfter >= first {
            (changeStart, changeEnd, value) = first < spans.count
                ? (spans[first].start, spans[first].start, added + newline)
                : (spans.last!.end, spans.last!.end, newline + added)
        }

        let changed = text.replacingCharacters(in: NSRange(location: changeStart, length: changeEnd - changeStart), with: value) as NSString
        let newSpans = lineSpans(changed)
        func index(_ position: Position) -> Int {
            let span = newSpans[min(position.line, newSpans.count - 1)]
            return span.start + min(position.column, span.end - span.start)
        }

        let start = index(from)
        let end = to.map(index) ?? start

        editor.beginChange()
        if changeEnd > changeStart || !value.isEmpty { editor.replace(changeStart, changeEnd - changeStart, value) }
        editor.select(start, end - start)
        editor.endChange()
    }
}
