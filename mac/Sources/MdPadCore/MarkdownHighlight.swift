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
