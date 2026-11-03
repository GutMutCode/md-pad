import Foundation

// 짝 글자: 여는 글자를 치면 닫는 글자를 붙이고, 닫는 글자를 다시 치면 건너뛰고, 빈 짝은 함께 지운다.
// Doom Emacs가 마크다운 파일에서 쓰는 smartparens 규칙을 옮겼다. 다른 점은 닫는 *다:
// Doom은 닫는 *를 건너뛰지 않아 *글*|*처럼 별이 남고, *가 **를 한 번에 건너뛰어 **글**을 끝까지 치면 별이 남는다.
// 여기서는 *도 다른 짝처럼 한 글자씩 건너뛴다. Windows의 AutoPairs.cs와 같은 규칙이고, 사례는 spec/typing/pairs.json이다.
public enum AutoPairs {
    // start부터 length 글자를 text로 바꾸고, caret부터 selected 글자를 고른다.
    public struct Edit: Equatable {
        public var start: Int
        public var length: Int
        public var text: String
        public var caret: Int
        public var selected = 0
    }

    // 빈 짝을 알아보는 순서. 긴 것부터 맞춘다. Doom은 **를 짝으로 두지 않으므로 **|**는 *|* 두 겹이다.
    static let pairs: [(open: String, close: String)] = [
        ("```", "```"), ("<!--", "-->"), ("(", ")"), ("[", "]"), ("{", "}"), ("\"", "\""), ("'", "'"), ("`", "`"), ("*", "*"), ("_", "_"),
    ]

    static let brackets: [unichar] = Array("([{".utf16)
    static let closers: [unichar] = Array(")]}".utf16)
    // 여는 글자와 닫는 글자가 같은 짝.
    static let quotes: [unichar] = Array("\"'`*_".utf16)
    // 고른 글을 감싸는 글자. Doom의 *는 감싸지 않는다.
    static let wrappers: [unichar] = Array("([{)]}\"'`_".utf16)

    // 짝 글자 규칙이 보는 글자. 나머지는 글을 읽지 않고 그대로 넣는다.
    public static func handles(_ c: unichar) -> Bool { Array("([{)]}\"'`*_ \n-".utf16).contains(c) }

    public static func type(_ text: NSString, _ caret: Int, _ selected: Int, _ c: unichar, newline: String = "\n") -> Edit? {
        if selected > 0 { return wrap(text, caret, selected, c) }

        let prev: unichar = caret > 0 ? text.character(at: caret - 1) : 0
        let next: unichar = caret < text.length ? text.character(at: caret) : 0
        let empty = emptyPair(text, caret, caret)

        // 빈 *|* 안에서 *를 한 번 더 치면 굵게 쓰는 **|**가 된다.
        if c == ch("*") && empty == "*" { return Edit(start: caret, length: 0, text: "**", caret: caret + 1) }

        // 빈 짝 안의 Space: *|*는 목록 기호가 되고, 괄호와 주석은 양쪽에 공백을 둔다. 마크다운의 [는 그대로다.
        if c == ch(" ") && empty == "*" { return Edit(start: caret, length: 1, text: " ", caret: caret + 1) }
        if c == ch(" "), let empty, ["(", "{", "<!--"].contains(empty) { return Edit(start: caret, length: 0, text: "  ", caret: caret + 1) }

        // 빈 괄호와 코드 블록 안의 Enter는 닫는 글자를 다음 줄로 내린다.
        if c == ch("\n"), let empty, ["(", "[", "{", "```"].contains(empty) {
            let ind = indent(text, caret)
            let line = (newline as NSString).length + (ind as NSString).length
            return Edit(start: caret, length: 0, text: newline + ind + newline + ind, caret: caret + line)
        }

        if skips(text, caret, c) { return Edit(start: caret, length: 0, text: "", caret: caret + 1) }

        if let bracket = brackets.firstIndex(of: c) {
            // 단어나 같은 괄호 앞에서는 닫지 않는다. :( 같은 이모티콘도 그대로 둔다.
            if isWord(next) || next == c || (c == ch("(") && (before(text, caret, ":") || before(text, caret, ":-"))) { return nil }
            return Edit(start: caret, length: 0, text: string(c) + string(closers[bracket]), caret: caret + 1)
        }

        if c == ch("`") && before(text, caret, "``") { return Edit(start: caret, length: 0, text: "````", caret: caret + 1) }
        if c == ch("-") && before(text, caret, "<!-") && !isWord(next) && !at(text, caret, "<!--") {
            return Edit(start: caret, length: 0, text: "--->", caret: caret + 1)
        }

        let closes: Bool
        switch string(c) {
        // 따옴표는 단어에 붙어 있으면 닫지 않는다. it's의 '도 그렇다.
        case "\"", "'": closes = !isWord(prev) && !isWord(next) && next != c
        case "`": closes = !isWord(next) && next != c
        // *와 _는 단어 뒤에서는 곱셈이나 이름 속의 글자다.
        case "*", "_": closes = !isWord(prev)
        default: closes = false
        }
        return closes ? Edit(start: caret, length: 0, text: string(c) + string(c), caret: caret + 1) : nil
    }

    // 빈 짝은 함께 지우고, 괄호 안쪽 양쪽의 같은 수의 공백은 하나씩 지우고, 짝 사이의 빈 줄은 짝을 한 줄로 붙인다.
    public static func backspace(_ text: NSString, _ caret: Int, _ selected: Int) -> Edit? {
        if selected > 0 || caret == 0 { return nil }

        if let empty = emptyPair(text, caret, caret) {
            let open = (empty as NSString).length
            return Edit(start: caret - open, length: open + (closeOf(empty) as NSString).length, text: "", caret: caret - open)
        }

        var spacesBefore = 0
        while caret - spacesBefore > 0 && text.character(at: caret - spacesBefore - 1) == ch(" ") { spacesBefore += 1 }
        var spacesAfter = 0
        while caret + spacesAfter < text.length && text.character(at: caret + spacesAfter) == ch(" ") { spacesAfter += 1 }
        if spacesBefore > 0 && spacesBefore == spacesAfter, let pair = emptyPair(text, caret - spacesBefore, caret + spacesAfter),
           ["(", "[", "{", "<!--"].contains(pair) {
            return Edit(start: caret - 1, length: 2, text: "", caret: caret - 1)
        }

        let lineBefore = before(text, caret, "\r\n") ? 2 : before(text, caret, "\n") ? 1 : 0
        let lineAfter = at(text, caret, "\r\n") ? 2 : at(text, caret, "\n") ? 1 : 0
        if lineBefore > 0 && lineAfter > 0, let pair = emptyPair(text, caret - lineBefore, caret + lineAfter) {
            let open = (pair as NSString).length
            let close = closeOf(pair)
            let start = caret - lineBefore - open
            return Edit(start: start, length: open + lineBefore + lineAfter + (close as NSString).length, text: pair + close, caret: start + open)
        }
        return nil
    }

    // Vim의 .이 되풀이할 글. 입력 모드에서 친 글에 열린 채인 짝이 있으면, 그 뒤에 붙여 둔 닫는 글자까지 함께 되풀이한다.
    public static func pendingClosers(_ inserted: String, _ after: String) -> String {
        let text = inserted as NSString
        var open: [String] = []
        var i = 0
        while i < text.length {
            let c = text.character(at: i)
            if at(text, i, "```") {
                toggle(&open, "```")
                i += 2
            } else if at(text, i, "<!--") {
                open.append("-->")
                i += 3
            } else if at(text, i, "-->") && open.last == "-->" {
                open.removeLast()
                i += 2
            } else if let bracket = brackets.firstIndex(of: c) {
                open.append(string(closers[bracket]))
            } else if closers.contains(c) && open.last == string(c) {
                open.removeLast()
            } else if quotes.contains(c) && isDelimiter(text, i) {
                // **처럼 이어진 글자는 함께 열거나 함께 닫는다.
                var run = 1
                while i + run < text.length && text.character(at: i + run) == c { run += 1 }
                let closes = open.last == string(c)
                for _ in 0..<run {
                    if !closes { open.append(string(c)) } else if open.last == string(c) { open.removeLast() }
                }
                i += run - 1
            }
            i += 1
        }

        // 안쪽 짝부터 닫는다. 지우거나 건너뛰지 않고 그대로 남아 있는 만큼만 되풀이한다.
        let expected = Array(open.reversed().joined().utf16)
        let rest = Array(after.utf16)
        var n = 0
        while n < expected.count && n < rest.count && rest[n] == expected[n] { n += 1 }
        return String(utf16CodeUnits: expected, count: n)
    }

    // 고른 글을 짝으로 감싸고, 감싼 글 전체를 고른 채로 둔다. 닫는 글자로도 감싼다.
    static func wrap(_ text: NSString, _ start: Int, _ length: Int, _ c: unichar) -> Edit? {
        if !wrappers.contains(c) { return nil }

        let open = closers.firstIndex(of: c).map { string(brackets[$0]) } ?? string(c)
        let inner = text.substring(with: NSRange(location: start, length: length))
        return Edit(start: start, length: length, text: open + inner + closeOf(open), caret: start, selected: length + 2)
    }

    // 바로 뒤의 닫는 글자를 다시 치면 건너뛴다. 괄호는 앞에서 열려 있을 때다.
    // 같은 글자 짝은 이 줄에서 열려 있을 때인데, **굵게|**처럼 두 겹으로 열렸으면 글 바로 뒤에서만이다.
    static func skips(_ text: NSString, _ caret: Int, _ c: unichar) -> Bool {
        if caret >= text.length || text.character(at: caret) != c { return false }

        if let closer = closers.firstIndex(of: c) { return isOpen(text, caret, brackets[closer], c) }
        if !quotes.contains(c) { return false }

        let count = delimiters(text, lineStart(text, caret), caret, c)
        if count % 2 == 1 { return true }
        guard count >= 2 && at(text, caret, string(c) + string(c)) else { return false }
        return !(Unicode.Scalar(text.character(at: caret - 1))?.properties.isWhitespace ?? false)
    }

    static func isOpen(_ text: NSString, _ caret: Int, _ open: unichar, _ close: unichar) -> Bool {
        var depth = 0
        var i = caret - 1
        while i >= 0 {
            let c = text.character(at: i)
            if c == close {
                depth += 1
            } else if c == open {
                if depth == 0 { return true }
                depth -= 1
            }
            i -= 1
        }
        return false
    }

    // start 앞에서 열고 end에서 닫는 짝의 여는 글자. 같은 글자 짝은 start 앞의 글자가 이 줄에서 여는 쪽일 때만이다.
    // 그래서 "a"|"b"와 **굵게*|*는 빈 짝이 아니다. 단어 바로 뒤의 글자는 닫는 쪽이다.
    static func emptyPair(_ text: NSString, _ start: Int, _ end: Int) -> String? {
        for (open, close) in pairs where before(text, start, open) && at(text, end, close) {
            let c = (open as NSString).character(at: 0)
            if !quotes.contains(c) { return open }

            var run = start
            while run > 0 && text.character(at: run - 1) == c { run -= 1 }
            if delimiters(text, lineStart(text, run), run, c) % 2 == 0 && !(run > 0 && isWord(text.character(at: run - 1))) { return open }
        }
        return nil
    }

    static func closeOf(_ open: String) -> String { pairs.first { $0.open == open }!.close }

    // 짝을 이루는 c의 수.
    static func delimiters(_ text: NSString, _ start: Int, _ end: Int, _ c: unichar) -> Int {
        var count = 0
        for i in start..<max(start, end) where text.character(at: i) == c && isDelimiter(text, i) { count += 1 }
        return count
    }

    // 짝을 이루는 글자인가. 단어 속의 글자(it's의 ', snake_case의 _)와 줄 맨 앞의 목록 기호 *는 아니다.
    static func isDelimiter(_ text: NSString, _ i: Int) -> Bool {
        let prev: unichar = i > 0 ? text.character(at: i - 1) : 0
        let next: unichar = i + 1 < text.length ? text.character(at: i + 1) : 0
        if isWord(prev) && isWord(next) { return false }
        return !(text.character(at: i) == ch("*") && i == lineStart(text, i) && next == ch(" "))
    }

    static func toggle(_ open: inout [String], _ close: String) {
        if open.last == close { open.removeLast() } else { open.append(close) }
    }

    static func before(_ text: NSString, _ end: Int, _ s: String) -> Bool {
        let length = (s as NSString).length
        return end >= length && end <= text.length && text.substring(with: NSRange(location: end - length, length: length)) == s
    }

    static func at(_ text: NSString, _ start: Int, _ s: String) -> Bool {
        let length = (s as NSString).length
        return start >= 0 && start + length <= text.length && text.substring(with: NSRange(location: start, length: length)) == s
    }

    static func lineStart(_ text: NSString, _ i: Int) -> Int {
        var start = i
        while start > 0 && text.character(at: start - 1) != ch("\n") { start -= 1 }
        return start
    }

    static func indent(_ text: NSString, _ caret: Int) -> String {
        let start = lineStart(text, caret)
        var end = start
        while end < caret && [ch(" "), ch("\t")].contains(text.character(at: end)) { end += 1 }
        return text.substring(with: NSRange(location: start, length: end - start))
    }

    // Windows의 char.IsLetterOrDigit와 같게, 글자와 십진 숫자와 _만 단어로 본다.
    static func isWord(_ c: unichar) -> Bool {
        guard c != 0, let scalar = Unicode.Scalar(c) else { return false }
        switch scalar.properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter, .decimalNumber: return true
        default: return c == ch("_")
        }
    }

    static func ch(_ s: String) -> unichar { s.utf16.first! }

    static func string(_ c: unichar) -> String { String(utf16CodeUnits: [c], count: 1) }
}
