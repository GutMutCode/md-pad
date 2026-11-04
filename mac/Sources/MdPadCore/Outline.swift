import Foundation

public typealias Span = (start: Int, end: Int)

// Windows의 Outline.cs 중 접기와 구역에 쓰는 부분. 위치는 NSString과 같은 UTF-16 기준이다.
public enum Outline {
    static let itemPattern = try! NSRegularExpression(pattern: #"^[ \t]*(?:[-+*]|\d{1,9}[.)])(?:[ \t]+|$)"#)

    public static func lineSpans(_ text: NSString) -> [Span] {
        var spans: [Span] = []
        var start = 0
        for i in 0..<text.length where text.character(at: i) == 10 {
            spans.append((start, i > start && text.character(at: i - 1) == 13 ? i - 1 : i))
            start = i + 1
        }
        spans.append((start, text.length))
        return spans
    }

    public static func locate(_ text: NSString, _ index: Int) -> (line: Int, column: Int) {
        let spans = lineSpans(text)
        for i in stride(from: spans.count - 1, to: 0, by: -1) where spans[i].start <= index {
            return (i, min(index, spans[i].end) - spans[i].start)
        }
        return (0, min(index, spans[0].end))
    }

    static func splitLines(_ text: NSString) -> [String] {
        lineSpans(text).map { text.substring(with: NSRange(location: $0.start, length: $0.end - $0.start)) }
    }

    static func headingLevel(_ line: String) -> Int {
        let level = line.prefix { $0 == "#" }.count
        guard (1...6).contains(level) else { return 0 }
        let after = line.dropFirst(level).first
        return after == nil || after == " " || after == "\t" ? level : 0
    }

    static func isItem(_ line: String) -> Bool {
        itemPattern.firstMatch(in: line, range: NSRange(location: 0, length: (line as NSString).length)) != nil
    }

    static func isFence(_ line: String) -> Bool {
        let body = line.drop { $0 == " " }
        return line.count - body.count <= 3 && (body.hasPrefix("```") || body.hasPrefix("~~~"))
    }

    static func codeLines(_ lines: [String]) -> [Bool] {
        var open = false
        return lines.map { line in
            let fence = isFence(line)
            let code = open || fence
            if fence { open.toggle() }
            return code
        }
    }

    static func isBlank(_ line: String) -> Bool {
        line.allSatisfy(\.isWhitespace)
    }

    static func indentOf(_ line: String) -> Int {
        line.prefix { $0 == " " || $0 == "\t" }.count
    }

    static func nearestHeading(_ lines: [String], _ code: [Bool], _ line: Int) -> Int {
        for i in stride(from: line, through: 0, by: -1) where !code[i] && headingLevel(lines[i]) > 0 {
            return i
        }
        return -1
    }

    // heading 구역이 끝난 다음 줄.
    static func sectionEnd(_ lines: [String], _ code: [Bool], _ heading: Int) -> Int {
        let level = heading < 0 ? Int.max : headingLevel(lines[heading])
        var i = heading + 1
        while i < lines.count {
            let other = code[i] ? 0 : headingLevel(lines[i])
            if other > 0 && other <= level { return i }
            i += 1
        }
        return lines.count
    }

    static func lastContentLine(_ lines: [String], _ line: Int) -> Int {
        var line = line
        while line > 0 && isBlank(lines[line]) { line -= 1 }
        return line
    }

    static func lastDescendant(_ lines: [String], _ code: [Bool], _ line: Int) -> Int {
        let indent = indentOf(lines[line])
        var last = line
        var i = line + 1
        while i < lines.count {
            defer { i += 1 }
            if isBlank(lines[i]) { continue }
            if code[i] || headingLevel(lines[i]) > 0 || indentOf(lines[i]) <= indent { break }
            last = i
        }
        return last
    }

    static func codeGroup(_ code: [Bool], _ line: Int) -> (first: Int, last: Int) {
        var first = line
        var last = line
        while first > 0 && code[first - 1] { first -= 1 }
        while last + 1 < code.count && code[last + 1] { last += 1 }
        return (first, last)
    }

    // 접으면 숨길 마지막 줄. 제목은 구역 끝(뒤 빈 줄 포함), 목록은 하위 항목 끝, 코드 블록은 닫는 줄까지. 숨길 글이 없으면 nil.
    public static func foldEnd(_ text: NSString, _ line: Int) -> Int? { OutlineMap(text).foldEnd(line) }

    // 제목의 본문만 접을 때 숨길 마지막 줄. 다음 제목 앞까지이고, 빈 줄뿐이면 nil.
    public static func bodyEnd(_ text: NSString, _ line: Int) -> Int? { OutlineMap(text).bodyEnd(line) }

    // 접을 대상이 되는 줄: 그 줄 자신이 접을 수 있으면 그 줄, 아니면 줄이 속한 구역의 제목이다.
    public static func foldTarget(_ text: NSString, _ line: Int, stopAtItem: Bool) -> Int? {
        OutlineMap(text).foldTarget(line, stopAtItem: stopAtItem)
    }

    public static func headings(_ text: NSString) -> [(line: Int, level: Int)] { OutlineMap(text).headings }

    // 바로 아래 단계의 하위 제목. 단계를 건너뛴 제목(# 아래 ###)도 직계로 친다.
    public static func childHeadings(_ text: NSString, _ line: Int) -> [Int] { OutlineMap(text).childHeadings(line) }

    // 제목이 감싸는 구역의 줄 범위. 제목 앞이면 nil.
    public static func sectionLines(_ text: NSString, _ line: Int, includeTrailingBlanks: Bool) -> (first: Int, last: Int)? {
        OutlineMap(text).sectionLines(line, includeTrailingBlanks: includeTrailingBlanks)
    }
}

// 글을 한 번만 줄로 나눠 두고 여러 번 묻는다. 접기는 제목마다 구역 끝을 물으므로, 그때마다 글 전체를 다시 나누면
// 제목 수 × 글 길이만큼 걸려 큰 문서에서 몇 초씩 멈춘다.
public struct OutlineMap {
    public let spans: [Span]
    let lines: [String]
    let code: [Bool]
    // 코드 블록 밖 제목의 단계. 제목이 아니면 0.
    let levels: [Int]

    public init(_ text: NSString) {
        spans = Outline.lineSpans(text)
        let lines = spans.map { text.substring(with: NSRange(location: $0.start, length: $0.end - $0.start)) }
        self.lines = lines
        let code = Outline.codeLines(lines)
        self.code = code
        levels = zip(lines, code).map { $1 ? 0 : Outline.headingLevel($0) }
    }

    public func locate(_ index: Int) -> Int {
        // 줄 시작이 index 이하인 마지막 줄.
        var low = 0
        var high = spans.count - 1
        while low < high {
            let mid = (low + high + 1) / 2
            if spans[mid].start <= index { low = mid } else { high = mid - 1 }
        }
        return low
    }

    public var headings: [(line: Int, level: Int)] {
        levels.indices.compactMap { levels[$0] > 0 ? ($0, levels[$0]) : nil }
    }

    func nearestHeading(_ line: Int) -> Int {
        for i in stride(from: line, through: 0, by: -1) where levels[i] > 0 { return i }
        return -1
    }

    // heading 구역이 끝난 다음 줄.
    func sectionEnd(_ heading: Int) -> Int {
        let level = heading < 0 ? Int.max : levels[heading]
        var i = heading + 1
        while i < lines.count {
            if levels[i] > 0 && levels[i] <= level { return i }
            i += 1
        }
        return lines.count
    }

    public func foldEnd(_ line: Int) -> Int? {
        if code[line] {
            let group = Outline.codeGroup(code, line)
            return line == group.first && group.last > group.first ? group.last : nil
        }
        if levels[line] > 0 {
            let end = sectionEnd(line) - 1
            return Outline.lastContentLine(lines, end) > line ? end : nil
        }
        if Outline.isItem(lines[line]) {
            let last = Outline.lastDescendant(lines, code, line)
            return last > line ? last : nil
        }
        return nil
    }

    public func bodyEnd(_ line: Int) -> Int? {
        var end = line
        while end + 1 < lines.count && levels[end + 1] == 0 { end += 1 }
        return Outline.lastContentLine(lines, end) > line ? end : nil
    }

    public func foldTarget(_ line: Int, stopAtItem: Bool) -> Int? {
        if foldEnd(line) != nil { return line }
        if stopAtItem && !code[line] && Outline.isItem(lines[line]) { return nil }

        let owner = nearestHeading(line)
        return owner >= 0 && foldEnd(owner) != nil ? owner : nil
    }

    public func childHeadings(_ line: Int) -> [Int] {
        var children: [Int] = []
        if levels[line] == 0 { return children }

        let end = sectionEnd(line)
        var i = line + 1
        while i < end {
            while i < end && levels[i] == 0 { i += 1 }
            if i >= end { break }
            children.append(i)
            i = sectionEnd(i)
        }
        return children
    }

    public func sectionLines(_ line: Int, includeTrailingBlanks: Bool) -> (first: Int, last: Int)? {
        let owner = nearestHeading(line)
        if owner < 0 { return nil }

        let last = sectionEnd(owner) - 1
        return (owner, includeTrailingBlanks ? last : Outline.lastContentLine(lines, last))
    }
}
