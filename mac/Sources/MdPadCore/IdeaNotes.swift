import Foundation

// 대화하다 나온 생각을 쌓는 노트. 날짜 제목 아래에 한 줄씩 더하고, AI가 꺼낸 말에는 (AI)를 붙여 사용자의 말과 가른다.
// Windows의 IdeaNotes.cs와 같은 규칙이다.
public enum IdeaNotes {
    public static let fileName = "아이디어_모음.md"
    static let blanks = try! NSRegularExpression(pattern: #"\s+"#)

    // kind: decision(정한 것), question(아직 답하지 않은 질문), 그 밖에는 떠오른 생각.
    public static func line(_ text: String, kind: String, fromAi: Bool) -> String {
        let mark: String
        switch kind {
        case "question": mark = "[ ] "
        case "decision": mark = "정함: "
        default: mark = ""
        }
        let clean = blanks.stringByReplacingMatches(in: text, range: NSRange(location: 0, length: (text as NSString).length), withTemplate: " ").trimmingCharacters(in: .whitespaces)
        return "- \(mark)\(fromAi ? "(AI) " : "")\(clean)"
    }

    // 같은 줄이 이미 있으면 nil.
    public static func add(existing: String, line: String, date: Date) -> String? {
        let newline = existing.contains("\r\n") ? "\r\n" : "\n"
        var lines = existing.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        if lines.contains(where: { old in
            let trimmed = old.trimmingCharacters(in: .whitespaces)
            return trimmed == line || trimmed.replacingOccurrences(of: "- [x] ", with: "- [ ] ") == line
        }) {
            return nil
        }
        while let last = lines.last, last.trimmingCharacters(in: .whitespaces).isEmpty { lines.removeLast() }

        if lines.isEmpty { lines.append("# 아이디어 모음") }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        let today = "## \(formatter.string(from: date))"
        let lastHeading = lines.last(where: { $0.hasPrefix("## ") || $0.hasPrefix("# ") })?.trimmingCharacters(in: .whitespaces)
        if lastHeading != today {
            lines.append(contentsOf: ["", today, ""])
        }
        lines.append(line)
        return lines.joined(separator: newline) + newline
    }
}
