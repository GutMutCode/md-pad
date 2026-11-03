import Foundation

// 글자 그대로 찾기. 대문자를 쓰지 않으면 대소문자를 구분하지 않는다. 정규식은 쓰지 않으므로 ** 같은 마크다운 기호도 그대로 찾는다.
public enum TextSearch {
    public static func ignoresCase(_ query: String) -> Bool {
        !query.contains { $0.isUppercase }
    }

    public static func findAll(_ text: NSString, _ query: String, wholeWord: Bool = false, ignoreCase: Bool? = nil) -> [Int] {
        let length = (query as NSString).length
        if length == 0 { return [] }

        let options: NSString.CompareOptions = ignoreCase ?? ignoresCase(query) ? [.caseInsensitive, .literal] : [.literal]
        var found: [Int] = []
        var from = 0
        while from + length <= text.length {
            let match = text.range(of: query, options: options, range: NSRange(location: from, length: text.length - from))
            if match.location == NSNotFound { break }
            if !wholeWord || isWholeWord(text, match.location, match.length) { found.append(match.location) }
            from = match.location + max(match.length, 1)
        }
        return found
    }

    // 앞뒤가 같은 단어로 이어지지 않는가. *와 #이 찾는 범위다.
    public static func isWholeWord(_ text: NSString, _ start: Int, _ length: Int) -> Bool {
        let end = start + length
        return (start == 0 || !isWordChar(text, start - 1) || !isWordChar(text, start))
            && (end >= text.length || !isWordChar(text, end) || !isWordChar(text, end - 1))
    }

    static func isWordChar(_ text: NSString, _ i: Int) -> Bool {
        let c = text.character(at: i)
        guard let scalar = Unicode.Scalar(c) else { return true }
        return CharacterSet.alphanumerics.contains(scalar) || c == 95
    }

    // from 다음의 일치(뒤로면 앞의 일치). 끝까지 없으면 처음부터 다시 찾고 wrapped를 알린다. 없으면 -1.
    public static func next(_ text: NSString, _ query: String, from: Int, forward: Bool, wholeWord: Bool = false) -> (index: Int, wrapped: Bool) {
        let all = findAll(text, query, wholeWord: wholeWord)
        guard let first = all.first, let last = all.last else { return (-1, false) }
        if forward { return all.first { $0 > from }.map { ($0, false) } ?? (first, true) }
        return all.last { $0 < from }.map { ($0, false) } ?? (last, true)
    }
}
