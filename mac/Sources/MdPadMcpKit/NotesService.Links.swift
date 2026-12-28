import Foundation
import MdPadCore

// 노트 사이를 잇는 도구: 가리키는 노트, 빈 체크박스, 구역을 새 노트로 빼기, 체크박스 표시. 논리는 앱과 같은 NoteLinks를 쓴다.
// Windows의 mcp/MdPadNotesService.Links.cs와 같다.
extension NotesService {
    static let maxLinkItems = 500

    public func getBacklinks(path input: String, limit: Int) throws -> JSON {
        let full = try resolve(input)
        guard FileManager.default.fileExists(atPath: full) else { throw ToolError("파일을 찾을 수 없습니다: \(relative(full))") }
        let hits = (try? NoteLinks.backlinks(root: notesRoot, target: full)) ?? []
        let shown = hits.prefix(min(max(limit, 1), NotesService.maxLinkItems)).map { hit in
            JSON.object([
                ("path", .string(relative(hit.path.path))),
                ("line", .int(hit.line + 1)),
                ("text", .string(NotesService.shorten(hit.text))),
            ])
        }
        return [
            "path": .string(relative(full)),
            "total": .int(hits.count),
            "backlinks": .array(Array(shown)),
        ]
    }

    public func listOpenCheckboxes(subfolder: String?, query: String?, limit: Int) throws -> JSON {
        var root = notesRoot
        if let subfolder, !subfolder.trimmingCharacters(in: .whitespaces).isEmpty {
            let full = try resolve(subfolder, allowMissingExtension: false)
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: full, isDirectory: &isDir), isDir.boolValue else {
                throw ToolError("폴더를 찾을 수 없습니다: \(relative(full))")
            }
            root = full
        }

        // 앱의 목록처럼 글, 노트 이름, 제목으로 거른다.
        var found = (try? NoteLinks.openCheckboxes(root: root, notesRoot: notesRoot)) ?? []
        if let query, !query.trimmingCharacters(in: .whitespaces).isEmpty {
            let parts = query.split(separator: " ", omittingEmptySubsequences: true)
            found = found.filter { item in
                let words = "\(item.hit.text) \(relative(item.hit.path.path)) \(item.heading)"
                return parts.allSatisfy { words.range(of: $0, options: .caseInsensitive) != nil }
            }
        }
        let shown = found.prefix(min(max(limit, 1), NotesService.maxLinkItems)).map { item in
            JSON.object([
                ("path", .string(relative(item.hit.path.path))),
                ("line", .int(item.hit.line + 1)),
                ("heading", .string(item.heading)),
                ("text", .string(item.hit.text)),
            ])
        }
        return [
            "total": .int(found.count),
            "items": .array(Array(shown)),
        ]
    }

    // 새 노트를 먼저 쓰고 원래 노트를 바꾼다. 원래 노트를 쓰지 못하면 방금 만든 새 노트를 지워 처음 상태로 둔다.
    public func extractSection(path input: String, heading query: String, title titleInput: String?) throws -> JSON {
        let (full, text) = try readForEdit(input)
        let heading = try NotesService.findHeading(NotesService.headings(text), query: query)
        let ns = text as NSString
        let spans = Outline.lineSpans(ns)
        let start = spans[heading.line - 1].start
        guard let section = NoteLinks.sectionAt(ns, start), section.start == start else {
            throw ToolError("'\(heading.title)' 구역의 범위를 알 수 없어 옮기지 않았습니다.")
        }

        // 제목을 따로 주지 않았으면 제목의 /는 하위 폴더가 아니라 글자다.
        let typed: String
        if let titleInput, !titleInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            typed = titleInput
        } else {
            typed = section.title.replacingOccurrences(of: "/", with: " ").replacingOccurrences(of: "\\", with: " ")
        }
        let folder = (full as NSString).deletingLastPathComponent
        guard let note = NotesFolder.newNote(folder, typed) else {
            throw ToolError("새 노트의 이름으로 쓸 수 있는 글자가 없습니다. title을 지정하세요.")
        }
        let notePath = FileTreeModel.normalize(note.path)
        if !FileTree.isInside(notePath, notesRoot) {
            throw ToolError("글 폴더(\(notesRoot)) 밖에는 노트를 만들 수 없습니다.")
        }
        if FileManager.default.fileExists(atPath: notePath) {
            throw ToolError("같은 이름의 노트가 있어 옮기지 않았습니다: \(relative(notePath)). 다른 title을 지정하세요.")
        }

        let newline = text.contains("\r\n") ? "\r\n" : "\n"
        let extracted = NoteLinks.extract(ns, section: section, sourcePath: full, notePath: notePath, title: note.title, newline: newline)
        do {
            try FileManager.default.createDirectory(atPath: (notePath as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            try Data(extracted.noteText.utf8).write(to: URL(fileURLWithPath: notePath), options: .withoutOverwriting)
        } catch {
            throw ToolError("새 노트를 만들 수 없어 옮기지 않았습니다: \(error.localizedDescription)")
        }

        do {
            let replaced = ns.replacingCharacters(in: NSRange(location: extracted.start, length: extracted.length), with: extracted.replacement)
            try write(full, replaced)
        } catch {
            try? FileManager.default.removeItem(atPath: notePath)
            throw ToolError("원래 노트를 고칠 수 없어 옮기지 않았습니다: \(error.localizedDescription)")
        }

        _ = notifyChanged(notePath)
        let reloaded = notifyChanged(full)
        return [
            "path": .string(relative(notePath)),
            "title": .string(note.title),
            "source": .string(relative(full)),
            "link": .string(extracted.replacement.trimmingCharacters(in: .whitespacesAndNewlines)),
            "reloaded_in_app": .bool(reloaded),
        ]
    }

    // 글로 항목을 찾는다. 줄 번호는 그 사이 바뀔 수 있어, 같은 글이 여럿일 때 고르는 데만 쓴다.
    public func setCheckbox(path input: String, text item: String, checked isChecked: Bool, line: Int) throws -> JSON {
        let wanted = item.trimmingCharacters(in: .whitespacesAndNewlines)
        if wanted.isEmpty { throw ToolError("체크박스의 글(text)을 입력하세요.") }

        let (full, text) = try readForEdit(input)
        let ns = text as NSString
        let map = OutlineMap(ns)
        var boxes: [(line: Int, mark: Int, checked: Bool, text: String)] = []
        for i in 0..<map.spans.count {
            if map.isCode(i) { continue }
            let span = map.spans[i]
            let content = ns.substring(with: NSRange(location: span.start, length: span.end - span.start))
            if let box = Outline.checkbox(content) {
                boxes.append((i + 1, span.start + box.mark, box.checked, box.text))
            }
        }

        var matches = boxes.filter { $0.text.compare(wanted, options: .caseInsensitive) == .orderedSame }
        if matches.isEmpty { matches = boxes.filter { $0.text.range(of: wanted, options: .caseInsensitive) != nil } }
        if line > 0 { matches = matches.filter { $0.line == line } }
        if matches.isEmpty { throw ToolError("'\(wanted)' 체크박스를 찾지 못했습니다: \(relative(full))") }
        if matches.count > 1 {
            let list = matches.map { "L\($0.line) \($0.text)" }.joined(separator: ", ")
            throw ToolError("'\(wanted)'에 맞는 체크박스가 여러 개입니다: \(list). 글을 정확히 쓰거나 line을 지정하세요.")
        }

        let target = matches[0]
        let changed = target.checked != isChecked
        var reloaded = false
        if changed {
            let updated = ns.replacingCharacters(in: NSRange(location: target.mark, length: 1), with: isChecked ? "x" : " ")
            try write(full, updated)
            reloaded = notifyChanged(full)
        }
        return [
            "path": .string(relative(full)),
            "line": .int(target.line),
            "text": .string(target.text),
            "checked": .bool(isChecked),
            "changed": .bool(changed),
            "reloaded_in_app": .bool(reloaded),
        ]
    }

    // 고칠 노트를 읽는다. 저장하지 않은 편집이 있으면 막는다.
    func readForEdit(_ input: String) throws -> (full: String, text: String) {
        let full = try resolve(input)
        guard FileManager.default.fileExists(atPath: full) else { throw ToolError("파일을 찾을 수 없습니다: \(relative(full))") }
        if let unsaved = unsavedEdits(full) { throw ToolError(unsaved) }
        guard let text = TextFile.read(URL(fileURLWithPath: full)) else { throw ToolError("UTF-8 텍스트 파일이 아니라 수정할 수 없습니다.") }
        return (full, text)
    }

    // 정확히 같은 제목을 먼저 찾고, 없으면 그 글이 든 제목을 찾는다.
    static func findHeading(_ headings: [(line: Int, level: Int, title: String)], query: String) throws -> (line: Int, level: Int, title: String) {
        let wanted = headingTitle(query)
        if wanted.isEmpty { throw ToolError("제목(heading)을 입력하세요.") }

        var matches = headings.filter { $0.title.compare(wanted, options: .caseInsensitive) == .orderedSame }
        if matches.isEmpty { matches = headings.filter { $0.title.range(of: wanted, options: .caseInsensitive) != nil } }
        if matches.isEmpty {
            throw ToolError("'\(query)' 제목을 찾지 못했습니다. 문서 제목: \(headings.map(\.title).joined(separator: ", "))")
        }
        if matches.count > 1 {
            throw ToolError("'\(query)'에 맞는 제목이 여러 개입니다: \(matches.map { "L\($0.line) \($0.title)" }.joined(separator: ", ")). 정확한 제목을 지정하세요.")
        }
        return matches[0]
    }

    static func shorten(_ text: String) -> String {
        text.count > maxSnippetLength ? String(text.prefix(maxSnippetLength)) + "…" : text
    }
}
