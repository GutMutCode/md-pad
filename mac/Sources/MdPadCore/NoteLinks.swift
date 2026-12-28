import Foundation

// 새 노트로 뺄 구역. start와 length는 글에서의 자리(UTF-16)이고, 구역 뒤의 빈 줄은 넣지 않는다.
public struct NoteSection: Equatable {
    public let start: Int
    public let length: Int
    public let title: String

    public init(start: Int, length: Int, title: String) {
        (self.start, self.length, self.title) = (start, length, title)
    }
}

// 구역을 뺀 결과. 새 노트의 글과, 원래 글의 start부터 length만큼을 대신할 글이다.
public struct ExtractedNote: Equatable {
    public let noteText: String
    public let start: Int
    public let length: Int
    public let replacement: String

    public init(noteText: String, start: Int, length: Int, replacement: String) {
        (self.noteText, self.start, self.length, self.replacement) = (noteText, start, length, replacement)
    }
}

// 노트 사이를 잇는 일: 구역을 새 노트로 빼기, 이 노트를 가리키는 노트 찾기, 여러 노트의 빈 체크박스 모으기.
// Windows의 NoteLinks.cs와 같은 규칙이다.
public enum NoteLinks {
    static let maxFileSize = 5 * 1024 * 1024
    static let scheme = try! NSRegularExpression(pattern: #"^[A-Za-z][A-Za-z0-9+.\-]*:"#)

    // index(UTF-16)가 있는 구역(하위 제목 포함). 제목 아래가 아니면 nil.
    public static func sectionAt(_ text: NSString, _ index: Int) -> NoteSection? {
        let map = OutlineMap(text)
        let clamped = min(max(index, 0), text.length)
        guard let lines = map.sectionLines(map.locate(clamped), includeTrailingBlanks: false) else { return nil }
        let heading = map.spans[lines.first]
        let start = heading.start
        let headingLine = text.substring(with: NSRange(location: heading.start, length: heading.end - heading.start))
        return NoteSection(start: start, length: map.spans[lines.last].end - start, title: plainTitle(Links.headingText(headingLine)))
    }

    // 제목에서 링크는 글만 남기고 대괄호를 뺀다. 링크의 글로 다시 쓰므로 대괄호가 있으면 링크가 깨진다.
    public static func plainTitle(_ heading: String) -> String {
        withoutBrackets(Links.withoutAddresses(heading))
    }

    static func withoutBrackets(_ text: String) -> String {
        text.replacingOccurrences(of: "[", with: "")
            .replacingOccurrences(of: "]", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // 구역을 새 노트의 글로 바꾼다. 맨 위 제목이 1단계가 되도록 하위 제목까지 같은 만큼 올리고, 원래 글과 새 노트가 서로 링크한다.
    public static func extract(_ text: NSString, section: NoteSection, sourcePath: String, notePath: String, title: String, newline: String) -> ExtractedNote {
        let sourceFolder = (sourcePath as NSString).deletingLastPathComponent
        let noteFolder = (notePath as NSString).deletingLastPathComponent
        let body = text.substring(with: NSRange(location: section.start, length: section.length)) as NSString
        let map = OutlineMap(body)
        let promote = map.headings.first.map { $0.level - 1 } ?? 0
        var anchors = Set<String>()
        var headingLines = Set<Int>()
        for h in map.headings {
            headingLines.insert(h.line)
            let span = map.spans[h.line]
            let hLine = body.substring(with: NSRange(location: span.start, length: span.end - span.start))
            anchors.insert(Links.slug(Links.headingText(hLine)))
        }

        let sourceName = ((sourcePath as NSString).lastPathComponent as NSString).deletingPathExtension.precomposedStringWithCanonicalMapping
        var lines: [String] = [
            "# \(title)",
            "",
            "> 나온 곳: [\(withoutBrackets(sourceName))](\(address(sourcePath, relativeTo: noteFolder)))",
        ]
        for i in 1..<map.spans.count {
            let span = map.spans[i]
            var line = body.substring(with: NSRange(location: span.start, length: span.end - span.start))
            if i == 1 && !line.trimmingCharacters(in: .whitespaces).isEmpty { lines.append("") }
            if headingLines.contains(i), promote > 0, line.count >= promote {
                line = String(line.dropFirst(promote))
            }
            lines.append(map.isCode(i) ? line : rebase(line, sourcePath: sourcePath, sourceFolder: sourceFolder, noteFolder: noteFolder, movedAnchors: anchors))
        }

        // 링크가 앞뒤 문단에 붙지 않게 빈 줄로 띄운다.
        let before = text.substring(to: section.start) as NSString
        let after = text.substring(from: section.start + section.length) as NSString
        var replacement = ""
        if before.length > 0 && !endsWithBlankLine(before) { replacement += newline }
        replacement += "[\(withoutBrackets(title))](\(address(notePath, relativeTo: sourceFolder)))"
        if !(after as String).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !startsWithBlankLine(after) { replacement += newline }

        return ExtractedNote(noteText: lines.joined(separator: newline) + newline, start: section.start, length: section.length, replacement: replacement)
    }

    static func endsWithBlankLine(_ before: NSString) -> Bool {
        let spans = Outline.lineSpans(before)
        guard spans.count >= 2 else { return true }
        let span = spans[spans.count - 2]
        return before.substring(with: NSRange(location: span.start, length: span.end - span.start)).trimmingCharacters(in: .whitespaces).isEmpty
    }

    static func startsWithBlankLine(_ after: NSString) -> Bool {
        // after의 첫 줄은 구역 마지막 줄의 남은 자리라 비어 있다.
        let spans = Outline.lineSpans(after)
        guard spans.count >= 2 else { return true }
        let span = spans[1]
        return after.substring(with: NSRange(location: span.start, length: span.end - span.start)).trimmingCharacters(in: .whitespaces).isEmpty
    }

    // 다른 폴더로 옮긴 줄의 상대 링크가 같은 파일을 가리키게 고친다.
    // #제목 링크는 그 제목이 함께 옮겨 왔으면 그대로 두고, 아니면 원래 글의 제목을 가리키게 한다.
    static func rebase(_ line: String, sourcePath: String, sourceFolder: String, noteFolder: String, movedAnchors: Set<String>) -> String {
        let result = NSMutableString(string: line)
        for (start, target) in Links.addresses(line).reversed() {
            if target.isEmpty || isOutside(target) || target.hasPrefix("/") || target.hasPrefix("\\") { continue }

            let hash = target.firstIndex(of: "#")
            let anchor = hash.map { String(target[$0...]) } ?? ""
            let (path, slug) = Links.splitTarget(target)
            let newAddress: String
            if path.isEmpty {
                if movedAnchors.contains(Links.slug(slug ?? "")) { continue }
                newAddress = address(sourcePath, relativeTo: noteFolder) + anchor
            } else {
                if FileTree.samePath(FileTreeModel.normalize(sourceFolder), FileTreeModel.normalize(noteFolder)) { continue }
                guard let file = fullPath(path, relativeTo: sourceFolder) else { continue }
                newAddress = address(file, relativeTo: noteFolder) + anchor
            }
            result.replaceCharacters(in: NSRange(location: start, length: (target as NSString).length), with: newAddress)
        }
        return result as String
    }

    static func isOutside(_ target: String) -> Bool {
        Links.looksLikeWebAddress(target)
            || scheme.firstMatch(in: target, range: NSRange(location: 0, length: (target as NSString).length)) != nil
    }

    static func fullPath(_ path: String, relativeTo folder: String) -> String? {
        let normalized = path.replacingOccurrences(of: "\\", with: "/")
        return URL(fileURLWithPath: normalized, relativeTo: URL(fileURLWithPath: folder, isDirectory: true)).standardizedFileURL.path
    }

    // 괄호나 #이 든 파일 이름도 링크가 끊기지 않게 쓴다.
    public static func address(_ file: String, relativeTo folder: String) -> String {
        let from = URL(fileURLWithPath: folder.precomposedStringWithCanonicalMapping.replacingOccurrences(of: "%", with: "%25")).standardizedFileURL
        let to = URL(fileURLWithPath: file.precomposedStringWithCanonicalMapping.replacingOccurrences(of: "%", with: "%25")).standardizedFileURL
        return Links.address(for: to, documentFolder: from)
            .precomposedStringWithCanonicalMapping
            .replacingOccurrences(of: "#", with: "%23")
            .replacingOccurrences(of: "(", with: "%28")
            .replacingOccurrences(of: ")", with: "%29")
    }

    // query와 같은 제목의 자리(UTF-16). 같은 제목이 없으면 query가 든 첫 제목, 그것도 없으면 nil.
    public static func headingStart(_ text: NSString, query: String) -> Int? {
        let wanted = query.trimmingCharacters(in: .whitespaces).drop { $0 == "#" }.trimmingCharacters(in: .whitespaces)
        if wanted.isEmpty { return nil }

        let map = OutlineMap(text)
        let headings: [(start: Int, title: String)] = map.headings.map { heading in
            let span = map.spans[heading.line]
            let raw = text.substring(with: NSRange(location: span.start, length: span.end - span.start))
            return (span.start, Links.headingText(raw))
        }
        if let exact = headings.first(where: { $0.title.compare(wanted, options: .caseInsensitive) == .orderedSame }) {
            return exact.start
        }
        if let partial = headings.first(where: { $0.title.range(of: wanted, options: .caseInsensitive) != nil }) {
            return partial.start
        }
        return nil
    }

    // target을 가리키는 링크가 있는 곳. 저장된 파일의 글을 보고, target 자신은 뺀다. /로 시작하는 링크는 root 기준이다.
    public static func backlinks(root: String, target: String, cancellation: Cancellation = Cancellation()) throws -> [SearchHit] {
        var hits: [SearchHit] = []
        let targetFull = FileTreeModel.normalize(target)
        let rootFull = FileTreeModel.normalize(root)
        for (file, text) in try notes(in: rootFull, cancellation: cancellation) {
            let filePath = FileTreeModel.normalize(file.path)
            if FileTree.samePath(filePath, targetFull) || !(text as String).contains("](") { continue }

            let folder = (filePath as NSString).deletingLastPathComponent
            let map = OutlineMap(text)
            for line in 0..<map.spans.count {
                if map.isCode(line) { continue }
                let span = map.spans[line]
                let content = text.substring(with: NSRange(location: span.start, length: span.end - span.start))
                for (start, addr) in Links.addresses(content) {
                    guard pointsTo(addr, folder: folder, root: rootFull, target: targetFull) else { continue }
                    hits.append(SearchHit(path: file, line: line, column: start, text: content.trimmingCharacters(in: .whitespaces)))
                    break
                }
            }
        }
        return hits
    }

    static func pointsTo(_ address: String, folder: String, root: String, target: String) -> Bool {
        if address.isEmpty || isOutside(address) { return false }
        let path = Links.splitTarget(address).path
        if path.isEmpty { return false }
        let full: String?
        if path.hasPrefix("/") || path.hasPrefix("\\") {
            let trimmed = String(path.drop { $0 == "/" || $0 == "\\" })
            full = fullPath(trimmed, relativeTo: root)
        } else {
            full = fullPath(path, relativeTo: folder)
        }
        guard let resolved = full.map(FileTreeModel.normalize) else { return false }
        if FileTree.samePath(resolved, target) { return true }
        return (resolved as NSString).pathExtension.isEmpty && FileTree.samePath(resolved + ".md", target)
    }

    // 노트마다의 빈 체크박스. 아직 아무 말도 쓰지 않은 것과 템플릿은 뺀다. text는 체크박스 뒤의 글이다.
    public static func openCheckboxes(root: String, notesRoot: String, cancellation: Cancellation = Cancellation()) throws -> [(hit: SearchHit, heading: String)] {
        var found: [(SearchHit, String)] = []
        let templates = FileTreeModel.normalize(Templates.folder(notesRoot))
        let rootFull = FileTreeModel.normalize(root)
        for (file, text) in try notes(in: rootFull, cancellation: cancellation) {
            let filePath = FileTreeModel.normalize(file.path)
            if FileTree.isInside(filePath, templates) || !(text as String).contains("[ ]") { continue }

            let map = OutlineMap(text)
            for line in 0..<map.spans.count {
                if map.isCode(line) { continue }
                let span = map.spans[line]
                let content = text.substring(with: NSRange(location: span.start, length: span.end - span.start))
                guard let box = Outline.checkbox(content), !box.checked, !box.text.isEmpty else { continue }
                let owner = map.nearestHeading(line)
                let heading: String
                if owner < 0 {
                    heading = ""
                } else {
                    let hSpan = map.spans[owner]
                    heading = Links.headingText(text.substring(with: NSRange(location: hSpan.start, length: hSpan.end - hSpan.start)))
                }
                let leadingSpaces = (content as NSString).length - (content.drop { $0 == " " || $0 == "\t" } as Substring).utf16.count
                found.append((SearchHit(path: file, line: line, column: leadingSpaces, text: box.text), heading))
            }
        }
        return found
    }

    // 폴더의 마크다운 글. 읽을 수 없거나 UTF-8이 아니거나 너무 큰 파일은 건너뛴다.
    static func notes(in root: String, cancellation: Cancellation) throws -> [(file: URL, text: NSString)] {
        var result: [(URL, NSString)] = []
        for file in try ProjectFiles.list(URL(fileURLWithPath: root, isDirectory: true), cancellation) {
            try cancellation.check()
            let ext = file.pathExtension.lowercased()
            guard ext == "md" || ext == "markdown" else { continue }
            // 남겨 둔 버전에는 원래 글의 링크와 체크박스가 그대로 들어 있어 두 번 나온다.
            if SceneVersions.isVersion(file.path) { continue }
            let size = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            if size > maxFileSize { continue }
            if let text = TextFile.read(file) { result.append((file, text as NSString)) }
        }
        return result
    }
}
