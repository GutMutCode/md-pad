import Foundation

// 읽다가 남긴 메모 하나. quote는 메모가 붙은 글의 한 줄 안에 있는 글자 그대로다. 없으면 글 전체에 대한 메모다.
public struct ReadingNote: Equatable {
    public let comment: String
    public let quote: String
    public let done: Bool

    public init(comment: String, quote: String, done: Bool) {
        (self.comment, self.quote, self.done) = (comment, quote, done)
    }
}

// 읽기 메모: 글을 고치지 않고, 읽다가 걸린 곳에 메모를 붙인다.
// 메모는 글 옆의 "이름_읽기메모.md"에 체크박스로 쌓인다. 줄 번호가 아니라 인용한 글자로 자리를 찾으므로 글을 고쳐도 따라간다.
// Windows의 ReadingNotes.cs와 같은 규칙이다.
public enum ReadingNotes {
    public static let suffix = "_읽기메모"

    // 문장을 닫는 글자. 뒤에 따라오는 닫는 따옴표와 괄호까지 한 문장이다.
    static let enders = Set<Character>([".", "!", "?", "。", "…"])
    static let closers = Set<Character>(["\"", "'", "”", "’", "」", "』", ")", "]", "*", "_"])
    static let blanks = try! NSRegularExpression(pattern: #"\s+"#)

    public static func pathFor(_ source: String) -> String {
        let ns = source as NSString
        let folder = ns.deletingLastPathComponent
        let base = (ns.lastPathComponent as NSString).deletingPathExtension.precomposedStringWithCanonicalMapping
        return (folder as NSString).appendingPathComponent(base + suffix + ".md")
    }

    public static func isNotesFile(_ path: String) -> Bool {
        let base = ((path as NSString).lastPathComponent as NSString).deletingPathExtension.precomposedStringWithCanonicalMapping
        return base.lowercased().hasSuffix(suffix.lowercased())
    }

    // 메모를 붙일 글자. 고른 글이 있으면 그 첫 줄, 없으면 커서가 있는 문장이다. 빈 줄이면 "".
    public static func quoteAt(_ text: NSString, start rawStart: Int, length: Int) -> String {
        let clampedStart = min(max(rawStart, 0), text.length)
        if length > 0 {
            let safeLen = min(length, text.length - clampedStart)
            let selected = text.substring(with: NSRange(location: clampedStart, length: safeLen))
                .split(separator: "\n", omittingEmptySubsequences: false)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .first { !$0.isEmpty }
            if let selected { return selected }
        }

        let lineRange = text.lineRange(for: NSRange(location: clampedStart, length: 0))
        var lineEnd = NSMaxRange(lineRange)
        while lineEnd > lineRange.location && (text.character(at: lineEnd - 1) == 10 || text.character(at: lineEnd - 1) == 13) {
            lineEnd -= 1
        }
        let row = text.substring(with: NSRange(location: lineRange.location, length: lineEnd - lineRange.location))
        let caretUTF16 = clampedStart - lineRange.location

        let chars = Array(row)
        var utf16Offsets: [Int] = []
        utf16Offsets.reserveCapacity(chars.count + 1)
        var offset = 0
        for c in chars {
            utf16Offsets.append(offset)
            offset += c.utf16.count
        }
        utf16Offsets.append(offset)

        var begin = 0
        var i = 0
        while i < chars.count {
            if !enders.contains(chars[i]) {
                i += 1
                continue
            }
            var end = i + 1
            while end < chars.count && (enders.contains(chars[end]) || closers.contains(chars[end])) { end += 1 }
            // 3.5나 a.md의 점은 문장의 끝이 아니다.
            if end < chars.count && !chars[end].isWhitespace {
                i += 1
                continue
            }
            if caretUTF16 < utf16Offsets[end] {
                return String(chars[begin..<end]).trimmingCharacters(in: .whitespaces)
            }
            begin = end
            i = end
        }
        let rest = String(chars[begin...]).trimmingCharacters(in: .whitespaces)
        return rest.isEmpty ? row.trimmingCharacters(in: .whitespaces) : rest
    }

    // 메모 파일의 글에 메모 하나를 더한다. existing이 비어 있으면 새로 만든다. 인용이 있는 제목으로 가는 링크를 함께 적는다.
    public static func add(existing rawExisting: String, source: String, sourceText: NSString, quote rawQuote: String, comment: String) -> String {
        let newline = rawExisting.contains("\r\n") ? "\r\n" : "\n"
        let folder = (source as NSString).deletingLastPathComponent
        let baseName = ((source as NSString).lastPathComponent as NSString).deletingPathExtension.precomposedStringWithCanonicalMapping
        let name = NoteLinks.plainTitle(baseName)
        let address = NoteLinks.address(source, relativeTo: folder)

        var existing = rawExisting
        var lines: [String] = []
        if existing.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            existing = ""
            lines.append(contentsOf: ["# \(name.replacingOccurrences(of: "_", with: " ")) 읽기 메모", "", "> 읽은 글: [\(name)](\(address))", ""])
        }
        let cleanComment = blanks.stringByReplacingMatches(in: comment, range: NSRange(location: 0, length: (comment as NSString).length), withTemplate: " ").trimmingCharacters(in: .whitespaces)
        lines.append("- [ ] \(cleanComment)")
        let quote = rawQuote.trimmingCharacters(in: .whitespacesAndNewlines)
        if !quote.isEmpty {
            let at = sourceText.range(of: quote, options: .literal).location
            if at != NSNotFound {
                let map = OutlineMap(sourceText)
                let owner = map.nearestHeading(map.locate(at))
                if owner >= 0 {
                    let span = map.spans[owner]
                    let heading = Links.headingText(sourceText.substring(with: NSRange(location: span.start, length: span.end - span.start)))
                    lines.append("  자리: [\(NoteLinks.plainTitle(heading))](\(address)#\(Links.slug(heading)))")
                }
            }
            lines.append("  > \(quote)")
        }

        let before = String(existing.reversed().drop { $0 == "\r" || $0 == "\n" }.reversed())
        return (before.isEmpty ? "" : before + newline + newline) + lines.joined(separator: newline) + newline
    }

    public static func parse(_ text: String) -> [ReadingNote] {
        let ns = text as NSString
        var notes: [ReadingNote] = []
        let map = OutlineMap(ns)
        for i in 0..<map.spans.count {
            if map.isCode(i) { continue }
            let span = map.spans[i]
            let line = ns.substring(with: NSRange(location: span.start, length: span.end - span.start))
            if let box = Outline.checkbox(line) {
                notes.append(ReadingNote(comment: box.text, quote: "", done: box.checked))
            } else if !notes.isEmpty, notes[notes.count - 1].quote.isEmpty,
                      let first = line.first, first.isWhitespace,
                      line.trimmingCharacters(in: .whitespaces).hasPrefix(">") {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                let quote = String(trimmed.dropFirst()).trimmingCharacters(in: .whitespaces)
                let last = notes[notes.count - 1]
                notes[notes.count - 1] = ReadingNote(comment: last.comment, quote: quote, done: last.done)
            }
        }
        return notes
    }

    // 아직 남은 메모와 글에서의 자리(UTF-16). 인용한 글이 고쳐져 없으면 자리는 -1이다.
    public static func locate(_ notes: [ReadingNote], in sourceText: NSString) -> [(note: ReadingNote, start: Int)] {
        notes.filter { !$0.done && !$0.comment.isEmpty }.map { note in
            guard !note.quote.isEmpty else { return (note, -1) }
            let range = sourceText.range(of: note.quote, options: .literal)
            return (note, range.location == NSNotFound ? -1 : range.location)
        }
    }

    // source의 메모 파일을 읽는다. 저장하지 않은 문서이거나 메모 파일 자신이거나 없으면 빈 목록.
    public static func read(for source: String?) -> [ReadingNote] {
        guard let source, !isNotesFile(source) else { return [] }
        let path = pathFor(source)
        guard FileManager.default.fileExists(atPath: path),
              let text = TextFile.read(URL(fileURLWithPath: path)) else { return [] }
        return parse(text)
    }
}
