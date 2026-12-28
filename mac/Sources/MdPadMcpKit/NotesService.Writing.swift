import Foundation
import MdPadCore

// 글쓰기를 돕는 도구: 읽다가 걸린 곳에 메모 붙이기, 원고의 단어를 설정 노트에서 찾기, 대화에서 나온 생각 쌓기, 장면 버전, 글쓰기 규칙.
// Windows의 mcp/MdPadNotesService.Writing.cs와 같다.
extension NotesService {
    public func addReadingNote(path input: String?, comment: String, quote quoteInput: String?) throws -> JSON {
        if comment.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { throw ToolError("메모(comment)를 입력하세요.") }
        let (source, text, live) = try sourceText(input)
        if ReadingNotes.isNotesFile(source) { throw ToolError("읽기 메모 노트입니다. 메모를 붙일 원래 글의 경로를 지정하세요.") }

        let ns = text as NSString
        var quote = (quoteInput ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if quote.contains("\n") { throw ToolError("quote는 글의 한 줄 안에서 고르세요.") }
        if quote.isEmpty, let live, let len = live.selectionLength, len > 0 {
            let start = min(max(live.selectionStart ?? 0, 0), ns.length)
            quote = ReadingNotes.quoteAt(ns, start: start, length: min(len, ns.length - start))
        }
        var line = 0
        if !quote.isEmpty {
            let first = ns.range(of: quote, options: .literal)
            if first.location == NSNotFound {
                throw ToolError("글에 '\(NotesService.shorten(quote))'이(가) 없습니다. read_note나 get_active_editor로 읽은 글자 그대로 인용하세요.")
            }
            let searchFrom = first.location + 1
            if searchFrom < ns.length,
               ns.range(of: quote, options: .literal, range: NSRange(location: searchFrom, length: ns.length - searchFrom)).location != NSNotFound {
                throw ToolError("'\(NotesService.shorten(quote))'이(가) 여러 곳에 있습니다. 한 곳만 맞도록 앞뒤 글까지 인용하세요.")
            }
            line = OutlineMap(ns).locate(first.location) + 1
        }

        let path = ReadingNotes.pathFor(source)
        let existing = try readOrEmpty(path)
        try write(path, ReadingNotes.add(existing: existing, source: source, sourceText: ns, quote: quote, comment: comment))
        let reloaded = notifyChanged(path)
        return [
            "path": .string(relative(path)),
            "source": .string(relative(source)),
            "quote": .string(quote),
            "line": .int(line),
            "reloaded_in_app": .bool(reloaded),
        ]
    }

    public func findSetting(path input: String?, word: String) throws -> JSON {
        if word.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { throw ToolError("찾을 단어(word)를 입력하세요.") }
        let (source, _, _) = try sourceText(input)
        let files = (try? SettingTerms.filesFor(source, notesRoot: notesRoot)) ?? []
        let found = (try? SettingTerms.find(source: source, notesRoot: notesRoot, word: word)) ?? []
        let items = found.prefix(30).map { term in
            JSON.object([
                ("term", .string(term.term)),
                ("text", .string(term.body)),
                ("heading", .string(term.heading)),
                ("path", .string(relative(term.hit.path.path))),
                ("line", .int(term.hit.line + 1)),
            ])
        }
        return [
            "word": .string(word),
            "settings_files": .array(files.map { .string(relative($0)) }),
            "total": .int(found.count),
            "items": .array(Array(items)),
        ]
    }

    public func recordIdea(text: String, kind kindInput: String?, speaker: String?, about: String?) throws -> JSON {
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { throw ToolError("적을 생각(text)을 입력하세요.") }
        let kind = (kindInput?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()).flatMap { $0.isEmpty ? nil : $0 } ?? "idea"
        guard kind == "idea" || kind == "decision" || kind == "question" else {
            throw ToolError("kind는 idea, decision, question 중 하나입니다.")
        }
        let who = speaker?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard who == "user" || who == "ai" else {
            throw ToolError("speaker는 user나 ai입니다. 누가 꺼낸 말인지 적으세요.")
        }
        let fromAi = who == "ai"

        // 쓰고 있는 글의 폴더에 쌓아, 작품마다 따로 모이게 한다.
        var folder = notesRoot
        if let about, !about.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let full = try resolve(about)
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: full, isDirectory: &isDir) {
                folder = isDir.boolValue ? full : (full as NSString).deletingLastPathComponent
            } else {
                throw ToolError("about의 노트나 폴더를 찾을 수 없습니다: \(relative(full))")
            }
        }

        let path = (folder as NSString).appendingPathComponent(IdeaNotes.fileName)
        let existing = try readOrEmpty(path)
        let line = IdeaNotes.line(text, kind: kind, fromAi: fromAi)
        let updated = IdeaNotes.add(existing: existing, line: line, date: now())
        var reloaded = false
        if let updated {
            try write(path, updated)
            reloaded = notifyChanged(path)
        }
        return [
            "path": .string(relative(path)),
            "line": .string(line),
            "added": .bool(updated != nil),
            "reloaded_in_app": .bool(reloaded),
        ]
    }

    // 장면을 고쳐 쓰기 전의 글을 남긴다. draft를 주면 아직 글에 넣지 않은 초안을 남긴다.
    public func saveVersion(path input: String?, heading headingQuery: String?, text draft: String?, title: String?) throws -> JSON {
        let (source, text, live) = try sourceText(input)
        if SceneVersions.isVersion(source) { throw ToolError("남겨 둔 버전 파일입니다. 원래 글의 경로를 지정하세요.") }

        let ns = text as NSString
        let body: String
        let name: String
        if let draft, !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let given = (title?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false ? title : headingQuery)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if given.isEmpty { throw ToolError("초안(text)을 남길 때는 장면의 제목(title)을 지정하세요.") }
            (body, name) = (draft, given)
        } else if let headingQuery, !headingQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let heading = try NotesService.findHeading(NotesService.headings(text), query: headingQuery)
            let start = Outline.lineSpans(ns)[heading.line - 1].start
            let scene = SceneVersions.sceneAt(ns, start)
            (body, name) = (ns.substring(with: NSRange(location: scene.start, length: scene.length)), scene.title)
        } else {
            let scene = live == nil
                ? (start: 0, length: ns.length, title: SceneVersions.whole)
                : SceneVersions.sceneAt(ns, min(max(live?.caretOffset ?? 0, 0), ns.length))
            (body, name) = (ns.substring(with: NSRange(location: scene.start, length: scene.length)), scene.title)
        }

        let saved: (version: SceneVersion, added: Bool)
        do {
            saved = try SceneVersions.save(source: source, title: name, text: body, now: now())
        } catch {
            throw ToolError("버전을 남기지 못했습니다: \(error.localizedDescription)")
        }
        if saved.added { _ = notifyChanged(saved.version.path) }
        return [
            "path": .string(relative(saved.version.path)),
            "source": .string(relative(source)),
            "title": .string(saved.version.title),
            "added": .bool(saved.added),
        ]
    }

    public func listVersions(path input: String?) throws -> JSON {
        let (rawSource, _, _) = try sourceText(input)
        let source = SceneVersions.sourceOf(rawSource) ?? rawSource
        let versions = SceneVersions.list(source)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let items = versions.prefix(50).map { version in
            JSON.object([
                ("path", .string(relative(version.path))),
                ("time", .string(formatter.string(from: version.time))),
                ("title", .string(version.title)),
            ])
        }
        return [
            "source": .string(relative(source)),
            "total": .int(versions.count),
            "versions": .array(Array(items)),
        ]
    }

    public func compareVersion(path input: String) throws -> JSON {
        let full = try resolve(input)
        guard let source = SceneVersions.sourceOf(full), FileManager.default.fileExists(atPath: full) else {
            throw ToolError("남겨 둔 버전 파일이 아닙니다. list_versions로 경로를 찾으세요.")
        }
        guard let response = send(BridgeRequest("compare", path: full), timeout: 3) else {
            throw ToolError("MdPad 앱이 실행 중이 아닙니다.")
        }
        guard response.ok else { throw ToolError(response.error ?? "버전을 비교할 수 없습니다.") }
        return [
            "message": JSON(response.message),
            "source": .string(relative(source)),
        ]
    }

    public func getWritingRules(path input: String?) throws -> JSON {
        let (source, _, _) = try sourceText(input)
        let files = (try? WritingRules.filesFor(source, notesRoot: notesRoot)) ?? []
        var rules: [JSON] = []
        for file in files {
            guard let text = TextFile.read(URL(fileURLWithPath: file)) else { continue }
            for section in WritingRules.readSections(text) {
                for rule in section.rules {
                    let sources = (section.sources + rule.links).map { link in
                        JSON.object([("text", .string(link.text)), ("target", .string(link.target))])
                    }
                    rules.append([
                        "title": .string(rule.title),
                        "details": .array(rule.details.map(JSON.string)),
                        "section": .string(section.title),
                        "sources": .array(sources),
                        "path": .string(relative(file)),
                        "line": .int(rule.line + 1),
                    ])
                }
            }
        }
        return [
            "rules_files": .array(files.map { .string(relative($0)) }),
            "rules": .array(rules),
        ]
    }

    // 경로를 주지 않으면 앱에서 지금 보는 글이다. 지금 보는 글이면 저장하지 않은 글자까지 본다.
    func sourceText(_ input: String?) throws -> (full: String, text: String, live: BridgeResponse?) {
        let live = send(BridgeRequest("get_active"))
        let full: String
        if let input, !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            full = try resolve(input)
        } else {
            guard let live, live.ok, let active = live.path else {
                throw ToolError("MdPad에서 보고 있는 저장된 글이 없습니다. path를 지정하세요.")
            }
            full = FileTreeModel.normalize(active)
        }
        if !FileTree.isInside(full, notesRoot) {
            throw ToolError("글 폴더(\(notesRoot)) 밖의 글에는 쓸 수 없습니다.")
        }
        if let live, live.ok, let shown = live.path, let content = live.content,
           FileTree.samePath(FileTreeModel.normalize(shown), full) {
            return (full, content, live)
        }
        guard FileManager.default.fileExists(atPath: full) else {
            throw ToolError("파일을 찾을 수 없습니다: \(relative(full))")
        }
        guard let text = TextFile.read(URL(fileURLWithPath: full)) else {
            throw ToolError("UTF-8 텍스트 파일이 아닙니다.")
        }
        return (full, text, nil)
    }

    // 더해 쓸 노트의 글. 없으면 "". 저장하지 않은 편집이 있으면 막는다.
    func readOrEmpty(_ path: String) throws -> String {
        if let unsaved = unsavedEdits(path) { throw ToolError(unsaved) }
        guard FileManager.default.fileExists(atPath: path) else { return "" }
        guard let text = TextFile.read(URL(fileURLWithPath: path)) else {
            throw ToolError("UTF-8 텍스트 파일이 아니라 수정할 수 없습니다.")
        }
        return text
    }
}
