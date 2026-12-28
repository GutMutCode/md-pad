import Foundation

// 마크다운 링크 읽기. Windows의 MarkdownLinks와 같다.
public enum Links {
    static let inlineLink = try! NSRegularExpression(pattern: #"!?\[([^\]\n]*)\]\(\s*<?([^)\s>]*)>?(?:\s+"[^"\n]*")?\s*\)"#)
    static let bareLink = try! NSRegularExpression(pattern: #"<(https?://[^>\s]+)>|(?:https?://|www\.)[^\s<>()\[\]]+"#)
    static let inlineCode = try! NSRegularExpression(pattern: #"(`+)(?!`).*?(?<!`)\1(?!`)"#)

    // 줄에 있는 []() 링크와 이미지의 주소와 그 자리(UTF-16). 인라인 코드 안의 것은 링크가 아니므로 뺀다.
    public static func addresses(_ line: String) -> [(start: Int, target: String)] {
        guard line.contains("](") else { return [] }
        let text = line as NSString
        let all = NSRange(location: 0, length: text.length)
        let code = inlineCode.matches(in: line, range: all).map(\.range)
        return inlineLink.matches(in: line, range: all)
            .filter { link in !code.contains { NSLocationInRange(link.range.location, $0) } }
            .map { (start: $0.range(at: 2).location, target: text.substring(with: $0.range(at: 2))) }
    }

    // 줄에 있는 []() 링크의 글과 주소. 이미지와 인라인 코드 안의 것은 뺀다.
    public static func links(_ line: String) -> [(text: String, target: String)] {
        guard line.contains("](") else { return [] }
        let text = line as NSString
        let all = NSRange(location: 0, length: text.length)
        let code = inlineCode.matches(in: line, range: all).map(\.range)
        return inlineLink.matches(in: line, range: all).compactMap { link in
            guard text.character(at: link.range.location) != 33, link.range(at: 2).length > 0,
                  !code.contains(where: { NSLocationInRange(link.range.location, $0) }) else { return nil }
            return (text.substring(with: link.range(at: 1)), text.substring(with: link.range(at: 2)))
        }
    }

    // []() 링크를 그 글로 바꾼다.
    public static func withoutAddresses(_ text: String) -> String {
        inlineLink.stringByReplacingMatches(in: text, range: NSRange(location: 0, length: (text as NSString).length), withTemplate: "$1")
    }

    // 줄의 column 칸에 있는 링크 주소. 없으면 nil.
    public static func at(_ line: String, _ column: Int) -> String? {
        let text = line as NSString
        let all = NSRange(location: 0, length: text.length)
        for match in inlineLink.matches(in: line, range: all) where NSLocationInRange(column, match.range) {
            return text.substring(with: match.range(at: 2))
        }
        for match in bareLink.matches(in: line, range: all) where NSLocationInRange(column, match.range) {
            let url = match.range(at: 1).location != NSNotFound
                ? text.substring(with: match.range(at: 1))
                : String(text.substring(with: match.range).reversed().drop { ".,;:!?".contains($0) }.reversed())
            return url.lowercased().hasPrefix("www.") ? "https://" + url : url
        }
        return nil
    }

    public static func isWebAddress(_ target: String) -> Bool {
        let lower = target.lowercased()
        return lower.hasPrefix("http://") || lower.hasPrefix("https://")
    }

    // 입력한 주소가 파일 목록에서 고르는 것이 아니라 웹 주소인가.
    public static func looksLikeWebAddress(_ text: String) -> Bool {
        isWebAddress(text) || text.lowercased().hasPrefix("www.")
    }

    // 파일 경로와 #제목 부분으로 나눈다. %20 같은 표기는 푼다.
    public static func splitTarget(_ target: String) -> (path: String, anchor: String?) {
        guard let hash = target.firstIndex(of: "#") else { return (decode(target), nil) }
        return (decode(String(target[..<hash])), decode(String(target[target.index(after: hash)...])))
    }

    static func decode(_ text: String) -> String {
        text.removingPercentEncoding ?? text
    }

    // 링크가 가리키는 파일. /로 시작하면 프로젝트 폴더 기준이고, 확장자가 없으면 .md도 찾아본다. 없으면 nil.
    public static func resolveFile(_ path: String, documentFolder: URL, projectRoot: URL) -> URL? {
        let candidate = path.hasPrefix("/")
            ? projectRoot.appendingPathComponent(String(path.drop { $0 == "/" }))
            : documentFolder.appendingPathComponent(path)
        let full = candidate.standardizedFileURL
        var isFolder: ObjCBool = false
        if FileManager.default.fileExists(atPath: full.path, isDirectory: &isFolder), !isFolder.boolValue { return full }
        let withExtension = full.appendingPathExtension("md")
        return full.pathExtension.isEmpty && FileManager.default.fileExists(atPath: withExtension.path) ? withExtension : nil
    }

    // 링크에 넣을 파일 주소: 지금 문서 기준의 상대 경로이고, 공백은 %20으로 쓴다.
    public static func address(for file: URL, documentFolder: URL) -> String {
        let from = documentFolder.standardizedFileURL.pathComponents
        let to = file.standardizedFileURL.pathComponents
        let common = zip(from, to).prefix { $0 == $1 }.count
        let parts = Array(repeating: "..", count: from.count - common) + to[common...]
        return parts.joined(separator: "/").replacingOccurrences(of: " ", with: "%20")
    }

    // .git이 있는 가장 가까운 위 폴더. 없으면 그 폴더 자신이다.
    // URL의 deletingLastPathComponent()는 /에서 멈추지 않고 /..을 만들므로 경로 글로 올라간다.
    public static func projectRoot(_ folder: URL) -> URL {
        var dir = folder.standardizedFileURL.path
        while true {
            if FileManager.default.fileExists(atPath: (dir as NSString).appendingPathComponent(".git")) { return URL(fileURLWithPath: dir) }
            let parent = (dir as NSString).deletingLastPathComponent
            if parent.isEmpty || parent == dir { return folder.standardizedFileURL }
            dir = parent
        }
    }

    // GitHub 방식의 제목 주소: 소문자로, 공백은 -로, 기호는 뺀다.
    public static func slug(_ heading: String) -> String {
        var slug = ""
        for c in heading.trimmingCharacters(in: .whitespaces).lowercased() {
            if c.isLetter || c.isNumber || c == "-" || c == "_" { slug.append(c) } else if c == " " { slug.append("-") }
        }
        return slug
    }

    // 제목 줄에서 # 를 뺀 글.
    public static func headingText(_ line: String) -> String {
        line.trimmingCharacters(in: .whitespaces)
            .drop { $0 == "#" }
            .reversed().drop { $0 == "#" }.reversed()
            .map(String.init).joined()
            .trimmingCharacters(in: .whitespaces)
    }

    // #제목 링크가 가리키는 줄. 없으면 nil.
    public static func headingLine(_ text: NSString, anchor: String) -> Int? {
        let spans = Outline.lineSpans(text)
        let wanted = slug(anchor)
        return Outline.headings(text).map(\.line).first { line in
            let span = spans[line]
            return slug(headingText(text.substring(with: NSRange(location: span.start, length: span.end - span.start)))) == wanted
        }
    }
}
