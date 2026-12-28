import Foundation

// 설정 노트의 항목 하나. term은 항목의 이름, body는 그 줄이나 제목 아래 첫 줄의 설명이다.
public struct SettingTerm: Equatable {
    public let term: String
    public let body: String
    public let heading: String
    public let hit: SearchHit

    public init(term: String, body: String, heading: String, hit: SearchHit) {
        (self.term, self.body, self.heading, self.hit) = (term, body, heading, hit)
    }
}

// 원고의 단어로 설정 노트의 항목을 찾는다. 설정 노트는 파일 이름에 설정·세계관·용어·인물이 든 노트이고,
// 항목은 제목, 표의 첫 칸, 굵은 글로 시작하는 목록이다. Windows의 SettingTerms.cs와 같은 규칙이다.
public enum SettingTerms {
    static let fileWords = ["설정", "세계관", "용어", "인물"]
    // 조사로 볼 끝 글자의 가장 긴 길이(염주에게서는).
    static let maxEnding = 4

    public static func isSettingsFile(_ path: String) -> Bool {
        let ext = (path as NSString).pathExtension.lowercased()
        guard ext == "md" || ext == "markdown" else { return false }
        let base = ((path as NSString).lastPathComponent as NSString).deletingPathExtension.precomposedStringWithCanonicalMapping
        return fileWords.contains { base.contains($0) }
    }

    // 글과 가장 가까운 설정 노트. 글의 폴더와 그 아래에서 찾고, 없으면 글 폴더까지 한 단계씩 올라간다.
    // 다른 작품의 설정이 섞이지 않게, 찾은 단계에서 멈춘다.
    public static func filesFor(_ source: String, notesRoot: String, cancellation: Cancellation = Cancellation()) throws -> [String] {
        try nearest(SceneVersions.sourceOf(source) ?? source, notesRoot: notesRoot, wanted: isSettingsFile, cancellation: cancellation)
    }

    public static func nearest(_ source: String, notesRoot: String, wanted: (String) -> Bool, cancellation: Cancellation = Cancellation()) throws -> [String] {
        let fullSource = FileTreeModel.normalize(source)
        var folder = (fullSource as NSString).deletingLastPathComponent
        let root = FileTreeModel.normalize(notesRoot)
        let templates = FileTreeModel.normalize(Templates.folder(root))
        while true {
            let files = try ProjectFiles.list(URL(fileURLWithPath: folder, isDirectory: true), cancellation)
                .map { FileTreeModel.normalize($0.path) }
                .filter { file in
                    wanted(file)
                        && !SceneVersions.isVersion(file)
                        && !FileTree.samePath(file, fullSource)
                        && !FileTree.isInside(file, templates)
                }
            if !files.isEmpty || FileTree.samePath(folder, root) || !FileTree.isInside(folder, root) { return files }
            let parent = (folder as NSString).deletingLastPathComponent
            if parent.isEmpty || parent == folder { return files }
            folder = parent
        }
    }

    public static func read(file: String, text: String) -> [SettingTerm] {
        let ns = text as NSString
        let url = URL(fileURLWithPath: file)
        var terms: [SettingTerm] = []
        let map = OutlineMap(ns)
        func lineAt(_ i: Int) -> String {
            let span = map.spans[i]
            return ns.substring(with: NSRange(location: span.start, length: span.end - span.start))
        }

        var heading = ""
        var inTable = false
        for i in 0..<map.spans.count {
            if map.isCode(i) { continue }
            let line = lineAt(i)
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            let column = (line as NSString).length - (line.drop { $0 == " " || $0 == "\t" } as Substring).utf16.count
            if map.nearestHeading(i) == i {
                heading = plain(Links.headingText(line))
                var body = ""
                if i + 1 < map.spans.count {
                    for next in (i + 1)..<map.spans.count {
                        if map.nearestHeading(next) != i { break }
                        let candidate = plain(String(lineAt(next).trimmingCharacters(in: .whitespaces).drop { $0 == ">" || $0 == "-" || $0 == " " }))
                        if !candidate.isEmpty {
                            body = candidate
                            break
                        }
                    }
                }
                terms.append(SettingTerm(term: heading, body: body, heading: "", hit: SearchHit(path: url, line: i, column: 0, text: trimmed)))
                inTable = false
                continue
            }

            if trimmed.hasPrefix("|") {
                // 표의 머리와 그 아래 줄표는 항목이 아니다.
                let stripped = trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "|"))
                let cells = stripped.split(separator: "|", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
                if !cells.isEmpty && cells.allSatisfy({ !$0.isEmpty && $0.trimmingCharacters(in: CharacterSet(charactersIn: ":-")).isEmpty }) {
                    inTable = true
                } else if inTable, let first = cells.first {
                    let name = plain(first)
                    if !name.isEmpty {
                        terms.append(SettingTerm(term: name, body: plain(cells.dropFirst().joined(separator: " · ")), heading: heading, hit: SearchHit(path: url, line: i, column: column, text: trimmed)))
                    }
                }
                continue
            }
            inTable = false

            var item = trimmed
            let digits = item.prefix { $0 >= "0" && $0 <= "9" }.count
            if digits > 0, item.count > digits {
                let mark = item[item.index(item.startIndex, offsetBy: digits)]
                if mark == "." || mark == ")" {
                    item = String(item.dropFirst(digits + 1)).trimmingCharacters(in: .whitespaces)
                } else {
                    continue
                }
            } else if item.hasPrefix("- ") || item.hasPrefix("* ") || item.hasPrefix("+ ") {
                item = String(item.dropFirst(2)).trimmingCharacters(in: .whitespaces)
            } else {
                continue
            }

            guard item.hasPrefix("**") else { continue }
            let afterOpen = item.index(item.startIndex, offsetBy: 2)
            guard let closeRange = item.range(of: "**", range: afterOpen..<item.endIndex), closeRange.lowerBound > afterOpen else { continue }
            let termName = plain(String(item[afterOpen..<closeRange.lowerBound]))
            let rest = String(item[closeRange.upperBound...]).drop { " :—-".contains($0) }
            terms.append(SettingTerm(term: termName, body: plain(String(rest)), heading: heading, hit: SearchHit(path: url, line: i, column: column, text: trimmed)))
        }
        return terms
    }

    static func plain(_ text: String) -> String {
        Links.withoutAddresses(text)
            .replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "*", with: "")
            .replacingOccurrences(of: "`", with: "")
            .trimmingCharacters(in: .whitespaces)
    }

    // 단어에 맞는 항목. 이름이 같은 것, 이름에 든 것, 설명에 든 것 차례다.
    // 조사가 붙은 단어(염주를)는 끝에서 한 글자씩 떼며 찾는다. 떼고 남는 글은 두 글자 이상이다.
    public static func match(_ terms: [SettingTerm], word rawWord: String) -> [SettingTerm] {
        let word = rawWord.trimmingCharacters(in: .whitespacesAndNewlines)
        if word.isEmpty { return [] }

        var found: [SettingTerm] = []
        if let name = stem(word, in: terms.map(\.term)) {
            let matches = terms.filter { has($0.term, name) }.sorted { a, b in
                let aExact = a.term.compare(name, options: .caseInsensitive) == .orderedSame ? 0 : 1
                let bExact = b.term.compare(name, options: .caseInsensitive) == .orderedSame ? 0 : 1
                if aExact != bExact { return aExact < bExact }
                return a.term.count < b.term.count
            }
            found.append(contentsOf: matches)
        }
        if let said = stem(word, in: terms.map(\.body)) {
            let matches = terms.filter { has($0.body, said) && !found.contains($0) }
            found.append(contentsOf: matches)
        }
        return found
    }

    static func stem(_ word: String, in texts: [String]) -> String? {
        let chars = Array(word)
        let minLen = max(min(2, chars.count), chars.count - maxEnding)
        var length = chars.count
        while length >= minLen {
            let part = String(chars[0..<length]).trimmingCharacters(in: .whitespaces)
            if !part.isEmpty && texts.contains(where: { has($0, part) }) { return part }
            length -= 1
        }
        return nil
    }

    static func has(_ text: String, _ part: String) -> Bool {
        text.range(of: part, options: .caseInsensitive) != nil
    }

    // index(UTF-16)에 있는 단어. 단어 바로 뒤에 있어도 그 단어다. 없으면 "".
    public static func wordAt(_ text: NSString, _ index: Int) -> String {
        var start = min(max(index, 0), text.length)
        var end = start
        func isWordChar(_ i: Int) -> Bool {
            guard let scalar = UnicodeScalar(text.character(at: i)) else { return false }
            return CharacterSet.alphanumerics.contains(scalar)
        }
        while start > 0 && isWordChar(start - 1) { start -= 1 }
        while end < text.length && isWordChar(end) { end += 1 }
        return text.substring(with: NSRange(location: start, length: end - start))
    }

    public static func find(source: String, notesRoot: String, word: String, cancellation: Cancellation = Cancellation()) throws -> [SettingTerm] {
        var terms: [SettingTerm] = []
        for file in try filesFor(source, notesRoot: notesRoot, cancellation: cancellation) {
            try cancellation.check()
            if let text = TextFile.read(URL(fileURLWithPath: file)) {
                terms.append(contentsOf: read(file: file, text: text))
            }
        }
        return match(terms, word: word)
    }
}
