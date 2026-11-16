import Foundation

// 편집기의 마크다운 색 칠하기. 줄마다 제목·코드 블록·인용·목록 기호를 보고, 그 밖의 글에서 링크·굵게·기울임·인라인 코드를 찾는다.
// 완전한 마크다운 해석이 아니라 눈으로 구분하기 위한 것이다. Windows 앱도 같은 규칙이고 사례는 spec/highlight/markdown.json이다.
// 칠하는 차례대로 돌려주므로 겹치면 뒤의 것이 이긴다(인라인 코드가 마지막이다). 위치는 UTF-16 단위다.
public enum MarkdownHighlight {
    public enum Kind: String {
        case heading1, heading2, heading3, heading4, heading5, heading6
        case codeBlock, marker, quote, link, url, strong, emphasis, code
    }

    public struct Span: Equatable {
        public let kind: Kind
        public let range: NSRange
    }

    static let heading = try! NSRegularExpression(pattern: "^ {0,3}(#{1,6})(?=[ \\t]|$)")
    static let fence = try! NSRegularExpression(pattern: "^ {0,3}(`{3,}|~{3,})")
    static let fenceEnd = try! NSRegularExpression(pattern: "^ {0,3}(`{3,}|~{3,})[ \\t]*$")
    static let link = try! NSRegularExpression(pattern: "!?\\[[^\\]\\n]*\\](\\([^)\\n]*\\))")
    static let strong = try! NSRegularExpression(pattern: "\\*\\*(?=\\S).+?(?<=\\S)\\*\\*|__(?=\\S).+?(?<=\\S)__")
    static let emphasis = try! NSRegularExpression(pattern: "(?<!\\*)\\*(?=[^\\s*]).+?(?<=[^\\s*])\\*(?!\\*)|(?<![\\p{L}\\p{N}_])_(?=[^\\s_]).+?(?<=[^\\s_])_(?![\\p{L}\\p{N}_])")

    static let headingMark = try! NSRegularExpression(pattern: "^ {0,3}#{1,6}[ \\t]+")

    // 숨길 꾸밈 기호 하나. symbol이 있으면 숨기는 대신 그 글자를 그린다(제목의 단계 아이콘, 체크박스).
    public struct Mark: Equatable {
        public var start: Int
        public var end: Int
        public var symbol: String?
    }

    // 제목 단계마다의 아이콘. Doom의 org-superstar와 같은 차례이고, 앱에 넣은 글꼴에 없는 ✜ 대신 ◆를 쓴다.
    public static let headingIcons = ["◉", "○", "✸", "✿", "✤", "◆"]

    // 체크박스 [ ]와 [x]를 그릴 기호. Doom의 ligatures +extra와 같다.
    public static let openCheckbox = "☐"
    public static let doneCheckbox = "☑"

    public static func headingLevel(_ kind: Kind) -> Int? {
        switch kind {
        case .heading1: 1
        case .heading2: 2
        case .heading3: 3
        case .heading4: 4
        case .heading5: 5
        case .heading6: 6
        default: nil
        }
    }

    // 커서가 없는 줄에서 숨길 꾸밈 기호의 자리(Doom의 markdown-hide-markup, Obsidian의 라이브 미리보기). Windows의 Marks와 같다.
    // 제목의 #과 뒤 공백, 굵게·기울임의 별표와 밑줄, 인라인 코드의 백틱, 링크의 [ ]와 (주소)를 숨긴다.
    // 이미지(![...](...))는 숨기면 대체 글만 남아 헷갈리므로 그대로 둔다. 겹치는 자리는 합쳐 차례대로 돌려준다.
    public static func marks(_ text: NSString, _ spans: [Span]) -> [Mark] {
        var marks: [Mark] = []
        func add(_ from: Int, _ to: Int, _ symbol: String? = nil) {
            if to > from { marks.append(Mark(start: from, end: to, symbol: symbol)) }
        }

        for (i, span) in spans.enumerated() {
            let start = span.range.location
            let end = NSMaxRange(span.range)
            if let level = headingLevel(span.kind) {
                // 제목 글이 없으면 # 자체가 보이는 전부이므로 숨기지 않는다.
                if let mark = headingMark.firstMatch(in: text as String, range: span.range), mark.range.location == start, mark.range.length < span.range.length {
                    add(start, start + mark.range.length, headingIcons[level - 1] + " ")
                }
                continue
            }
            switch span.kind {
            case .marker where span.range.length == 3 && text.character(at: start) == 91 && text.character(at: end - 1) == 93:
                // 목록 기호 뒤의 체크박스만 marker로 칠해지므로, [ ]가 marker면 체크박스다.
                add(start, end, text.character(at: start + 1) == 32 ? openCheckbox : doneCheckbox)
            case .strong:
                add(start, start + 2)
                add(end - 2, end)
            case .emphasis:
                add(start, start + 1)
                add(end - 1, end)
            case .code:
                var ticks = 0
                while ticks < span.range.length && text.character(at: start + ticks) == 96 { ticks += 1 }
                if ticks * 2 < span.range.length {
                    add(start, start + ticks)
                    add(end - ticks, end)
                }
            case .link where text.character(at: start) == 91 && i + 1 < spans.count && spans[i + 1].kind == .url && spans[i + 1].range.location == end:
                add(start, start + 1)
                add(end - 1, NSMaxRange(spans[i + 1].range))
            default:
                break
            }
        }

        // 제목의 #은 줄 맨 앞에 혼자 있으므로 다른 기호와 합쳐지지 않는다.
        marks.sort { $0.start != $1.start ? $0.start < $1.start : $0.end < $1.end }
        var merged: [Mark] = []
        for mark in marks {
            if let last = merged.last, mark.start <= last.end {
                merged[merged.count - 1].end = max(last.end, mark.end)
            } else {
                merged.append(mark)
            }
        }
        return merged
    }

    public static func spans(_ text: NSString) -> [Span] {
        var spans: [Span] = []
        var openFence: (char: unichar, length: Int)?
        var lineStart = 0
        while lineStart <= text.length {
            let newline = text.range(of: "\n", range: NSRange(location: lineStart, length: text.length - lineStart)).location
            let next = newline == NSNotFound ? text.length + 1 : newline + 1
            var end = newline == NSNotFound ? text.length : newline
            if end > lineStart && text.character(at: end - 1) == 13 { end -= 1 }
            let line = NSRange(location: lineStart, length: end - lineStart)
            highlight(text, line, &openFence, &spans)
            lineStart = next
        }
        return spans
    }

    static func highlight(_ text: NSString, _ line: NSRange, _ openFence: inout (char: unichar, length: Int)?, _ spans: inout [Span]) {
        func add(_ kind: Kind, _ start: Int, _ end: Int) {
            if end > start { spans.append(Span(kind: kind, range: NSRange(location: start, length: end - start))) }
        }
        let end = NSMaxRange(line)

        if let open = openFence {
            if let match = fenceEnd.firstMatch(in: text as String, range: line) {
                let run = match.range(at: 1)
                if text.character(at: run.location) == open.char && run.length >= open.length { openFence = nil }
            }
            add(.codeBlock, line.location, end)
            return
        }
        if let match = fence.firstMatch(in: text as String, range: line) {
            let run = match.range(at: 1)
            openFence = (text.character(at: run.location), run.length)
            add(.codeBlock, line.location, end)
            return
        }
        if let match = heading.firstMatch(in: text as String, range: line) {
            add(Kind(rawValue: "heading\(match.range(at: 1).length)")!, line.location, end)
            return
        }

        // 인용 기호 >는 겹칠 수 있고, 그 안에 목록 기호와 체크박스가 올 수 있다.
        var at = line.location
        func char(_ i: Int) -> unichar? { i < end ? text.character(at: i) : nil }
        func isBlank(_ c: unichar?) -> Bool { c == nil || c == 32 || c == 9 }
        var spaces = 0
        while spaces < 3 && char(at) == 32 { at += 1; spaces += 1 }
        var quoted = false
        while char(at) == 62 {
            add(.marker, at, at + 1)
            at += 1
            if char(at) == 32 { at += 1 }
            quoted = true
        }
        if quoted { add(.quote, at, end) }

        var item = at
        while char(item) == 32 || char(item) == 9 { item += 1 }
        if let c = char(item), c == 45 || c == 42 || c == 43, isBlank(char(item + 1)) {
            add(.marker, item, item + 1)
            at = item + 1
        } else {
            var digits = item
            while let c = char(digits), c >= 48 && c <= 57, digits - item < 9 { digits += 1 }
            if digits > item, let c = char(digits), c == 46 || c == 41, isBlank(char(digits + 1)) {
                add(.marker, item, digits + 1)
                at = digits + 1
            }
        }
        if at > item {
            if char(at) == 32 || char(at) == 9 { at += 1 }
            if char(at) == 91, let mark = char(at + 1), mark == 32 || mark == 120 || mark == 88, char(at + 2) == 93, isBlank(char(at + 3)) {
                add(.marker, at, at + 3)
                at += 3
            }
        }

        inline(text, NSRange(location: at, length: end - at), &spans)
    }

    // 인라인 코드를 먼저 찾아 그 안은 가리고, 링크 주소도 가린 뒤 굵게와 기울임을 찾는다.
    static func inline(_ text: NSString, _ range: NSRange, _ spans: inout [Span]) {
        guard range.length > 0 else { return }
        let masked = NSMutableString(string: text.substring(with: range))
        var codes: [NSRange] = []
        var i = 0
        while i < masked.length {
            guard masked.character(at: i) == 96 else { i += 1; continue }
            var run = i
            while run < masked.length && masked.character(at: run) == 96 { run += 1 }
            let length = run - i
            var j = run
            var close: Int?
            while j < masked.length {
                guard masked.character(at: j) == 96 else { j += 1; continue }
                var k = j
                while k < masked.length && masked.character(at: k) == 96 { k += 1 }
                if k - j == length { close = k; break }
                j = k
            }
            guard let close else { i = run; continue }
            codes.append(NSRange(location: i, length: close - i))
            i = close
        }
        func mask(_ r: NSRange) { masked.replaceCharacters(in: r, with: String(repeating: "\u{1}", count: r.length)) }
        codes.forEach(mask)

        var links: [Span] = []
        for match in link.matches(in: masked as String, range: NSRange(location: 0, length: masked.length)) {
            let url = match.range(at: 1)
            links.append(Span(kind: .link, range: NSRange(location: range.location + match.range.location, length: url.location - match.range.location)))
            links.append(Span(kind: .url, range: NSRange(location: range.location + url.location, length: url.length)))
        }
        for span in links where span.kind == .url { mask(NSRange(location: span.range.location - range.location, length: span.range.length)) }
        spans += links

        let all = NSRange(location: 0, length: masked.length)
        for (pattern, kind) in [(strong, Kind.strong), (emphasis, Kind.emphasis)] {
            for match in pattern.matches(in: masked as String, range: all) {
                spans.append(Span(kind: kind, range: NSRange(location: range.location + match.range.location, length: match.range.length)))
            }
        }
        spans += codes.map { Span(kind: .code, range: NSRange(location: range.location + $0.location, length: $0.length)) }
    }
}
