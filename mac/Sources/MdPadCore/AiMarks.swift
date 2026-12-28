import Foundation

// 노트에서 AI가 꺼낸 말의 자리(UTF-16). 글쓴이의 말과 한눈에 구분하도록 편집기가 다른 색으로 그린다.
// 줄이 (AI)로 시작하면 그 줄이 AI의 말이다. (내가 맞다고 함)처럼 받아들였다고 적은 줄은 표시만 칠하고 글은 그대로 둔다.
// 그래서 칠해진 글은 아직 내 것으로 정하지 않은 말이다. Windows의 AiMarks.cs와 같은 규칙이다.
public enum AiMarks {
    // 인용, 목록 기호, 체크박스, "정함:" 뒤에 오는 (AI). (AI가 꺼냈고 …)처럼 괄호 안에 말이 더 있을 수 있다.
    static let opening = try! NSRegularExpression(pattern: #"^[ \t]*(?:>[ \t]?)*[ \t]*(?:(?:[-*+]|\d{1,9}[.)])[ \t]+)?(?:\[[ xX]\][ \t]+)?(?:정함:[ \t]*)?(\(AI(?![A-Za-z0-9])[^)\r\n]*\))"#)
    static let takenTag = try! NSRegularExpression(pattern: #"\(AI(?![A-Za-z0-9])[^)\r\n]*내가[^)\r\n]*\)"#)
    static let taken = try! NSRegularExpression(pattern: #"\(내가 [^)\r\n]*\)[ \t]*$"#)
    static let fence = try! NSRegularExpression(pattern: #"^ {0,3}(`{3,}|~{3,})"#)

    // 칠할 자리(UTF-16). 한 줄을 넘지 않는다.
    public static func spans(_ text: NSString) -> [NSRange] {
        guard text.range(of: "(AI", options: .literal).location != NSNotFound else { return [] }
        var result: [NSRange] = []
        var inCode = false
        for span in Outline.lineSpans(text) {
            var end = span.end
            while end > span.start && (text.character(at: end - 1) == 32 || text.character(at: end - 1) == 9) { end -= 1 }
            let length = end - span.start
            let line = text.substring(with: NSRange(location: span.start, length: length))
            let lineRange = NSRange(location: 0, length: length)
            if fence.firstMatch(in: line, range: lineRange) != nil { inCode.toggle() }
            if inCode || !line.contains("(AI") { continue }

            if let match = opening.firstMatch(in: line, range: lineRange) {
                let tag = match.range(at: 1)
                let tagText = (line as NSString).substring(with: tag)
                let takenMatch = taken.firstMatch(in: line, range: lineRange)
                if tagText.contains("내가") {
                    result.append(NSRange(location: span.start + tag.location, length: tag.length))
                } else if let takenMatch {
                    result.append(NSRange(location: span.start + tag.location, length: tag.length))
                    result.append(NSRange(location: span.start + takenMatch.range.location, length: length - takenMatch.range.location))
                } else {
                    result.append(NSRange(location: span.start + tag.location, length: length - tag.location))
                }
                continue
            }
            for match in takenTag.matches(in: line, range: lineRange) {
                result.append(NSRange(location: span.start + match.range.location, length: match.range.length))
            }
        }
        return result
    }
}
