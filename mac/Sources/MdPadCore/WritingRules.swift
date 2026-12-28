import Foundation

// 규칙과 구역의 링크 하나.
public struct RuleLink: Equatable {
    public let text: String
    public let target: String

    public init(text: String, target: String) {
        (self.text, self.target) = (text, target)
    }
}

// 글쓰기 규칙 하나. details는 규칙 아래에 들여 쓴 설명, links는 규칙과 설명에 있는 링크, line은 규칙 노트에서의 줄(0부터)이다.
public final class WritingRule: Equatable {
    public let title: String
    public var details: [String]
    public var links: [RuleLink]
    public let line: Int

    public init(title: String, details: [String] = [], links: [RuleLink] = [], line: Int) {
        (self.title, self.details, self.links, self.line) = (title, details, links, line)
    }

    public static func == (lhs: WritingRule, rhs: WritingRule) -> Bool {
        lhs.title == rhs.title && lhs.details == rhs.details && lhs.links == rhs.links && lhs.line == rhs.line
    }
}

// 한 제목 아래의 규칙들. sources는 규칙 앞의 소개 글에 있는 링크로, 이 규칙들이 나온 곳이다. 제목이 없으면 title은 비어 있다.
public final class RuleSection: Equatable {
    public let title: String
    public var sources: [RuleLink]
    public var rules: [WritingRule]

    public init(title: String, sources: [RuleLink] = [], rules: [WritingRule] = []) {
        (self.title, self.sources, self.rules) = (title, sources, rules)
    }

    public static func == (lhs: RuleSection, rhs: RuleSection) -> Bool {
        lhs.title == rhs.title && lhs.sources == rhs.sources && lhs.rules == rhs.rules
    }
}

// 글을 쓰며 옆에 띄워 두고 볼 규칙. 이름에 "규칙"이 든 가장 가까운 노트에서 읽는다.
// 제목에 규칙·기준·원칙이 든 구역의 맨 바깥 목록이 규칙이고, 그런 구역이 없으면 굵은 글로 시작하는 목록이다.
// Windows의 WritingRules.cs와 같은 규칙이다.
public enum WritingRules {
    static let sectionWords = ["규칙", "기준", "원칙"]

    public static func isRulesFile(_ path: String) -> Bool {
        let ext = (path as NSString).pathExtension.lowercased()
        guard ext == "md" || ext == "markdown" else { return false }
        let base = ((path as NSString).lastPathComponent as NSString).deletingPathExtension.precomposedStringWithCanonicalMapping
        return base.contains("규칙")
    }

    public static func filesFor(_ source: String, notesRoot: String, cancellation: Cancellation = Cancellation()) throws -> [String] {
        try SettingTerms.nearest(SceneVersions.sourceOf(source) ?? source, notesRoot: notesRoot, wanted: isRulesFile, cancellation: cancellation)
    }

    public static func read(_ text: String) -> [WritingRule] {
        readSections(text).flatMap(\.rules)
    }

    public static func readSections(_ text: String) -> [RuleSection] {
        let ns = text as NSString
        var all: [(section: RuleSection, isRules: Bool)] = []
        var bold = Set<ObjectIdentifier>()
        let map = OutlineMap(ns)
        var headings: [Int: Int] = [:]
        for h in map.headings { headings[h.line] = h.level }

        // 규칙 구역의 제목 단계. 0이면 규칙 구역이 아니다. 노트의 제목(1단계)에는 늘 "규칙"이 있으므로 세지 않는다.
        var level = 0
        var section = RuleSection(title: "")
        all.append((section, false))
        var current: WritingRule?

        for i in 0..<map.spans.count {
            let span = map.spans[i]
            let raw = ns.substring(with: NSRange(location: span.start, length: span.end - span.start))
            let line = String(raw.reversed().drop { $0 == " " || $0 == "\t" }.reversed())
            if let depth = headings[i] {
                current = nil
                let title = Links.headingText(line)
                if level == 0 || depth <= level {
                    level = depth > 1 && sectionWords.contains(where: { title.contains($0) }) ? depth : 0
                }
                section = RuleSection(title: depth > 1 ? plain(title) : "")
                all.append((section, level > 0))
                continue
            }
            if line.isEmpty { continue }

            if !map.isCode(i), let item = listItem(line) {
                let rule = WritingRule(
                    title: plain(item),
                    details: [],
                    links: Links.links(item).map { RuleLink(text: $0.text, target: $0.target) },
                    line: i
                )
                current = rule
                section.rules.append(rule)
                if item.hasPrefix("**") { bold.insert(ObjectIdentifier(rule)) }
            } else if let rule = current, let first = line.first, first.isWhitespace {
                let detail = String(line.drop { $0 == " " || $0 == "\t" })
                let indent = (line.count - detail.count) / 2
                let prefix = String(repeating: " ", count: max(0, indent - 1) * 2)
                let shown = listItem(detail).map { "· " + plain($0) } ?? plain(detail)
                rule.details.append(prefix + shown)
                rule.links.append(contentsOf: Links.links(detail).map { RuleLink(text: $0.text, target: $0.target) })
            } else {
                current = nil
                if section.rules.isEmpty && !map.isCode(i) {
                    section.sources.append(contentsOf: Links.links(line).map { RuleLink(text: $0.text, target: $0.target) })
                }
            }
        }

        if all.contains(where: { $0.isRules && !$0.section.rules.isEmpty }) {
            all.removeAll { !$0.isRules }
        } else {
            for entry in all {
                entry.section.rules.removeAll { !bold.contains(ObjectIdentifier($0)) }
            }
        }
        return all.map(\.section).filter { !$0.rules.isEmpty }
    }

    // 들여 쓰지 않은 목록 줄이면 기호 뒤의 글.
    static func listItem(_ line: String) -> String? {
        if line.count > 2, let first = line.first, first == "-" || first == "*" || first == "+" {
            let second = line[line.index(after: line.startIndex)]
            if second == " " { return String(line.dropFirst(2)).trimmingCharacters(in: .whitespaces) }
        }
        let digits = line.prefix { $0 >= "0" && $0 <= "9" }.count
        if digits > 0, line.count > digits + 2 {
            let mark = line[line.index(line.startIndex, offsetBy: digits)]
            let space = line[line.index(line.startIndex, offsetBy: digits + 1)]
            if (mark == "." || mark == ")") && space == " " {
                return String(line.dropFirst(digits + 2)).trimmingCharacters(in: .whitespaces)
            }
        }
        return nil
    }

    static func plain(_ text: String) -> String {
        Links.withoutAddresses(text)
            .replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "`", with: "")
            .replacingOccurrences(of: "[ ] ", with: "")
            .trimmingCharacters(in: .whitespaces)
    }
}
