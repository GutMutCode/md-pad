import Foundation
import MdPadCore
import MdPadMcpKit

// 노트 잇기, 다시 읽기, 설정 찾기, 아이디어 쌓기, 장면 버전, diff, 글쓰기 규칙, AI 표시, 작품 분석 틀, 백그라운드 Git 동기화, MCP 11종 검사.
// Windows의 tests/logic/Program.cs 추가 검사와 같다.
func runWritingChecks() {
    writingVimCommands()
    extractingNotesChecks()
    backlinksAndCheckboxesChecks()
    readingAndSettingsChecks()
    rewritingAndRulesChecks()
    backgroundSyncChecks()
    writingMcpChecks()
}

private func writingVimCommands() {
    func command(_ keys: String, _ expected: HostCommand) {
        let store = MemoryStore("abc")
        let editor = EditorBuffer(store: store)
        let host = FakeHost()
        host.editor = editor
        let vim = VimMode(editor, host: host)
        for c in keys { vim.process(c) }
        check("vim space n: \(keys)", String(describing: host.commands), String(describing: [expected]))
    }
    command(" ne", .extractNote)
    command(" nb", .backlinks)
    command(" nq", .openCheckboxes)
    command(" nr", .addReadingNote)
    command(" nR", .pickReadingNote)
    command(" ns", .findSetting)
    command(" nv", .saveVersion)
    command(" nV", .compareVersion)
    command(" ng", .toggleRules)
}

private func withTempFolder(_ body: (URL) -> Void) {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("mdpad-writing-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    body(root)
}

private func writeFile(_ root: URL, _ relative: String, _ content: String) -> URL {
    let file = root.appendingPathComponent(relative)
    try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try? Data(content.utf8).write(to: file)
    return file
}

private func readFile(_ url: URL) -> String {
    (try? String(contentsOf: url, encoding: .utf8)) ?? ""
}

private func extractingNotesChecks() {
    func checkExtract(_ name: String, _ input: String, _ note: String, _ left: String, _ made: String, title: String? = nil) {
        let ns = input as NSString
        let at = ns.range(of: "|").location
        let text = ns.replacingCharacters(in: NSRange(location: at, length: 1), with: "") as NSString
        guard let section = NoteLinks.sectionAt(text, at) else {
            check("extract: \(name): section found", "nil", "section")
            return
        }
        let newline = (text as String).contains("\r\n") ? "\r\n" : "\n"
        let result = NoteLinks.extract(text, section: section, sourcePath: "/n/a/src.md", notePath: "/n/" + note, title: title ?? section.title, newline: newline)
        let actualLeft = text.replacingCharacters(in: NSRange(location: result.start, length: result.length), with: result.replacement)
        if left.contains("\r\n") || made.contains("\r\n") {
            check("extract: \(name): what is left", actualLeft == left, actualLeft)
            check("extract: \(name): the new note", result.noteText == made, result.noteText)
        } else {
            check("extract: \(name): what is left", actualLeft, left)
            check("extract: \(name): the new note", result.noteText, made)
        }
    }

    checkExtract("a section with its subsections moves up to level 1",
        "# A\n\n## B\n\nb|ody\n\n### C\nc\n\n## D\nd\n", "a/B.md",
        "# A\n\n[B](B.md)\n\n## D\nd\n",
        "# B\n\n> 나온 곳: [src](src.md)\n\nbody\n\n## C\nc\n")
    checkExtract("the link is kept apart from the text around it",
        "intro\n## B|\nbody\n## C\n", "a/B.md",
        "intro\n\n[B](B.md)\n\n## C\n",
        "# B\n\n> 나온 곳: [src](src.md)\n\nbody\n")
    checkExtract("a heading alone, and the end of a file without a newline",
        "x\n\n## B|", "a/B.md", "x\n\n[B](B.md)", "# B\n\n> 나온 곳: [src](src.md)\n")
    checkExtract("CRLF stays CRLF",
        "# A\r\n\r\n## B|\r\nb\r\n", "a/B.md",
        "# A\r\n\r\n[B](B.md)\r\n",
        "# B\r\n\r\n> 나온 곳: [src](src.md)\r\n\r\nb\r\n")
    checkExtract("relative links still lead to the same files from another folder",
        "## B|\n[x](x.md#t) ![i](../img/p%20q.png) [w](https://e.com/a) [m](mailto:a@b.c) [r](/r.md) `[c](c.md)`\n", "a/q/B.md",
        "[B](q/B.md)\n",
        "# B\n\n> 나온 곳: [src](../src.md)\n\n[x](../x.md#t) ![i](../../img/p%20q.png) [w](https://e.com/a) [m](mailto:a@b.c) [r](/r.md) `[c](c.md)`\n")
    checkExtract("links in the same folder are left as written",
        "## B|\n[x](./x.md)\n", "a/B.md", "[B](B.md)\n", "# B\n\n> 나온 곳: [src](src.md)\n\n[x](./x.md)\n")
    checkExtract("a #heading left behind is found in the old note, one that moved stays",
        "# A\n\n## B|\n[a](#a) [c](#c)\n### C\n", "a/B.md",
        "# A\n\n[B](B.md)\n",
        "# B\n\n> 나온 곳: [src](src.md)\n\n[a](src.md#a) [c](#c)\n## C\n")
    checkExtract("code is not touched",
        "## B|\n```\n### no\n[x](x.md)\n```\n", "a/q/B.md", "[B](q/B.md)\n",
        "# B\n\n> 나온 곳: [src](../src.md)\n\n```\n### no\n[x](x.md)\n```\n")
    checkExtract("a link in the heading gives its words",
        "## [B](b.md) [z]|\n", "a/B.md", "[B z](B.md)\n", "# B z\n\n> 나온 곳: [src](src.md)\n")
    checkExtract("a name with parentheses makes a whole link",
        "## B|\n", "a/B(1).md", "[B(1)](B%281%29.md)\n", "# B(1)\n\n> 나온 곳: [src](src.md)\n", title: "B(1)")

    check("extract: nothing above the first heading", NoteLinks.sectionAt("text\n\n# A\n", 1) == nil)
    check("extract: a # in code is not a heading", NoteLinks.sectionAt("```\n# a\n```\n", 5) == nil)
    check("heading: the same title wins over one that has it", "\(NoteLinks.headingStart("# 양심이란\n## 양심\n", query: "양심") ?? -1)", "7")
    check("heading: part of a title, not in code", "\(NoteLinks.headingStart("```\n# 양심\n```\n# 내 양심\n", query: "양심") ?? -1)", "13")
    check("heading: none", NoteLinks.headingStart("# a\n", query: "b") == nil)
}

private func backlinksAndCheckboxesChecks() {
    withTempFolder { root in
        _ = writeFile(root, "질문/흔들리는 사람.md", "# 나\n[나](흔들리는%20사람.md)\n")
        _ = writeFile(root, "질문/세상.md", "# 세상\n\n> 나온 곳: [x](흔들리는%20사람.md)\n[a](흔들리는%20사람.md#끝) [b](흔들리는%20사람)\n")
        _ = writeFile(root, "root.md", "[a](질문/흔들리는%20사람.md)\n[b](/질문/흔들리는%20사람.md)\n[다른](질문/세상.md)\n")
        _ = writeFile(root, "no.md", "```\n[a](질문/흔들리는%20사람.md)\n```\n`[a](질문/흔들리는%20사람.md)`\n[w](https://e.com/질문/흔들리는%20사람.md)\n[bad](a:b|c.md) []()\n")

        let base = FileTreeModel.normalize(root.path)
        func rel(_ url: URL) -> String {
            let p = FileTreeModel.normalize(url.path)
            return String(p.dropFirst(base.count + 1)).precomposedStringWithCanonicalMapping
        }
        func links(_ target: String) -> String {
            let hits = (try? NoteLinks.backlinks(root: root.path, target: root.appendingPathComponent(target).path)) ?? []
            return hits.map { "\(rel($0.path)):\($0.line)" }.sorted().joined(separator: " ")
        }
        check("backlinks: found from other folders, once a line, not from itself or code",
              links("질문/흔들리는 사람.md"),
              ["root.md:0", "root.md:1", "질문/세상.md:2", "질문/세상.md:3"].sorted().joined(separator: " "))
        check("backlinks: another note", links("질문/세상.md"), "root.md:2")
        check("backlinks: none", links("root.md"), "")

        _ = writeFile(root, "_templates/질문.md", "- [ ] 틀\n")
        _ = writeFile(root, "할일.md", "- [ ] 위\n# 나눈 질문\n- [ ] 하나?\n- [x] 둘\n  1. [ ] 셋\n- [ ] \n```\n- [ ] 코드\n```\n글 [ ] 아님\n")
        let open = (try? NoteLinks.openCheckboxes(root: root.path, notesRoot: root.path)) ?? []
        check("checkboxes: only empty ones with words, outside code and templates",
              open.map { "\($0.hit.text)/\($0.heading)/\($0.hit.line):\($0.hit.column)" }.joined(separator: " "),
              "위//0:0 하나?/나눈 질문/2:0 셋/나눈 질문/4:2")
    }
}

private func readingAndSettingsChecks() {
    let draft = "# 1장\n\n## 장면 0 — 맨손\n직원이 3.5를 봤다. “팔찌를 빼세요.” 도현은 뺐다\n\n끝.\n"
    func quote(_ marked: String) -> String {
        let ns = marked as NSString
        let at = ns.range(of: "|").location
        let plain = ns.replacingCharacters(in: NSRange(location: at, length: 1), with: "") as NSString
        return ReadingNotes.quoteAt(plain, start: at, length: 0)
    }
    check("reading: the sentence at the caret, not cut at 3.5", quote("직원이 |3.5를 봤다. 다음."), "직원이 3.5를 봤다.")
    check("reading: closing quotes stay with the sentence", quote("앞. “팔찌를 |빼세요.” 뒤"), "“팔찌를 빼세요.”")
    check("reading: the last sentence without a period", quote("앞.\n가. 도현은 뺐다|\n뒤"), "도현은 뺐다")
    check("reading: after the last period", quote("가. 나.|"), "가. 나.")
    check("reading: a blank line has no quote", quote("가\n|\n나"), "")
    check("reading: a selection gives its first line", ReadingNotes.quoteAt("가나\n다라", start: 1, length: 3), "나")

    let source = "/tmp/1장_초고.md"
    let first = ReadingNotes.add(existing: "", source: source, sourceText: draft as NSString, quote: "도현은 뺐다", comment: "왜\n빼지?")
    check("reading: a new notes file", first,
          "# 1장 초고 읽기 메모\n\n> 읽은 글: [1장_초고](1장_초고.md)\n\n- [ ] 왜 빼지?\n  자리: [장면 0 — 맨손](1장_초고.md#\(Links.slug("장면 0 — 맨손")))\n  > 도현은 뺐다\n")
    let both = ReadingNotes.add(existing: first.replacingOccurrences(of: "\n", with: "\r\n"), source: source, sourceText: draft as NSString, quote: "", comment: "전체가 느리다")
    check("reading: added below, keeping CRLF", both.hasSuffix("\r\n\r\n- [ ] 전체가 느리다\r\n") && !both.replacingOccurrences(of: "\r\n", with: "").contains("\n"))
    let parsed = ReadingNotes.parse(both.replacingOccurrences(of: "- [ ] 전체", with: "- [x] 전체"))
    check("reading: read back",
          parsed.map { "\($0.comment)|\($0.quote)|\($0.done)" }.joined(separator: "; "),
          "왜 빼지?|도현은 뺐다|false; 전체가 느리다||true")
    let located = ReadingNotes.locate(parsed, in: ("새 줄\n" + draft) as NSString)
    check("reading: the place follows an edited draft", "\(located[0].start)", "\((draft as NSString).range(of: "도현은").location + 4)")
    check("reading: a rewritten sentence has no place", "\(ReadingNotes.locate(parsed, in: "다른 글")[0].start)", "-1")

    let settings = "# 용어\n\n## 기운이란\n몸의 신호.\n\n- **빌린 출력**: 염주는 걸러 낸다.\n- 그냥 목록 염주\n1. **증폭기** — 신호를 키운다\n\n| 이름 | 뜻 |\n|---|---|\n| **성물 — 백옥 염주** | 기념품 |\n| **도현** | 옛 동문 |\n```\n- **코드**: 염주\n```\n"
    let terms = SettingTerms.read(file: "/tmp/s.md", text: settings)
    check("settings: headings, bold items and table rows",
          terms.map { "\($0.term)=\($0.body)@\($0.hit.line)" }.joined(separator: "; "),
          "용어=@0; 기운이란=몸의 신호.@2; 빌린 출력=염주는 걸러 낸다.@5; 증폭기=신호를 키운다@7; 성물 — 백옥 염주=기념품@11; 도현=옛 동문@12")
    func matched(_ word: String) -> String { SettingTerms.match(terms, word: word).map(\.term).joined(separator: "; ") }
    check("settings: a name first, then where it is told", matched("염주를"), "성물 — 백옥 염주; 빌린 출력")
    check("settings: a name with an ending", matched("도현에게는"), "도현")
    check("settings: nothing", matched("커피"), "")
    check("settings: the word at the caret", SettingTerms.wordAt("그 염주를 찼다", 5), "염주를")

    withTempFolder { root in
        for name in ["작품/설정.md", "작품/장면/1장.md", "다른/인물.md", "인물.md"] {
            _ = writeFile(root, name, "# x\n")
        }
        let base = FileTreeModel.normalize(root.path)
        func files(_ name: String) -> String {
            let found = (try? SettingTerms.filesFor(root.appendingPathComponent(name).path, notesRoot: root.path)) ?? []
            return found.map { String(FileTreeModel.normalize($0).dropFirst(base.count + 1)).precomposedStringWithCanonicalMapping }.sorted().joined(separator: " ")
        }
        check("settings: only the nearest work's notes", files("작품/장면/1장.md"), "작품/설정.md")
        check("settings: a note does not look in itself", files("다른/인물.md"), "인물.md 작품/설정.md")
    }

    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(secondsFromGMT: 0)!
    let day = cal.date(from: DateComponents(year: 2026, month: 12, day: 24))!
    let nextDay = cal.date(from: DateComponents(year: 2026, month: 12, day: 25))!
    var idea = IdeaNotes.add(existing: "", line: IdeaNotes.line("미래\n세계", kind: "idea", fromAi: true), date: day) ?? ""
    check("ideas: a new note", idea, "# 아이디어 모음\n\n## 2026-12-24\n\n- (AI) 미래 세계\n")
    idea = IdeaNotes.add(existing: idea, line: IdeaNotes.line("칼을 쓸까?", kind: "question", fromAi: false), date: day) ?? ""
    check("ideas: the same day continues", idea.hasSuffix("- (AI) 미래 세계\n- [ ] 칼을 쓸까?\n"))
    check("ideas: an answered question is not asked again", IdeaNotes.add(existing: idea.replacingOccurrences(of: "[ ]", with: "[x]"), line: "- [ ] 칼을 쓸까?", date: day) == nil)
    check("ideas: the next day gets a heading", (IdeaNotes.add(existing: idea, line: "- 새 생각", date: nextDay) ?? "").hasSuffix("- [ ] 칼을 쓸까?\n\n## 2026-12-25\n\n- 새 생각\n"))
}

private func rewritingAndRulesChecks() {
    func ai(_ text: String) -> String {
        let ns = text as NSString
        return AiMarks.spans(ns).map { ns.substring(with: $0) }.joined(separator: "|")
    }
    check("ai: a line that starts with (AI)", ai("- 내 말\n- (AI) 꺼낸 말\n  > - [ ] (AI) 물음?\r\n"), "(AI) 꺼낸 말|(AI) 물음?")
    check("ai: an accepted line keeps its own color", ai("- (AI) 꺼낸 말. (내가 맞다고 함)"), "(AI)|(내가 맞다고 함)")
    check("ai: a decided line", ai("- 정함: (AI가 꺼냄) 말"), "(AI가 꺼냄) 말")
    check("ai: an accepted note at the end", ai("- 스승의 시선 (AI가 꺼냈고 내가 좋다고 함)"), "(AI가 꺼냈고 내가 좋다고 함)")
    check("ai: only a mention", ai("여기서 (AI)라고 적힌 것은\n(AIDS) x\n```\n(AI) 코드\n```"), "")

    func changed(_ a: String, _ b: String) -> String {
        let nsA = a as NSString
        let nsB = b as NSString
        let (first, second) = TextDiff.changes(nsA, nsB)
        return first.map { nsA.substring(with: $0) }.joined(separator: "|") + " => " + second.map { nsB.substring(with: $0) }.joined(separator: "|")
    }
    check("diff: the same", changed("가\n나", "가\r\n나 "), " => ")
    check("diff: one word", changed("앞\n제자는 문을 벌컥 열고 들어왔다.\n뒤", "앞\n제자는 문을 살며시 열고 들어왔다.\n뒤"), "벌컥 => 살며시")
    check("diff: a new line", changed("가나\n다라", "가나\n새 줄이다\n다라"), " => 새 줄이다")
    check("diff: words in a row join", changed("그는 아주 천천히 걸어서 집으로 돌아갔다", "그는 집으로 돌아갔다"), "아주 천천히 걸어서 => ")
    check("diff: a rewritten line is marked whole", changed("국은 식었다. 끝.", "비가 오는 밤이었고 그는 뛰었다."), "국은 식었다. 끝. => 비가 오는 밤이었고 그는 뛰었다.")
    check("diff: from nothing", changed("", "가"), " => 가")

    var state: UInt64 = 7
    func nextInt(_ upper: Int) -> Int {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return Int((state >> 33) % UInt64(upper))
    }
    let pieces = ["가", "나", " ", "\n", ".", "다"]
    var fuzzOk = true
    for round in 0..<200 {
        func make() -> String { (0..<nextInt(30)).map { _ in pieces[nextInt(6)] }.joined() }
        let a = make() as NSString
        let b = make() as NSString
        let (first, second) = TextDiff.changes(a, b)
        func rest(_ text: NSString, _ marks: [NSRange]) -> String {
            var out: [unichar] = []
            for i in 0..<text.length {
                let c = text.character(at: i)
                if c == 32 || c == 9 || c == 10 || c == 13 { continue }
                if marks.contains(where: { NSLocationInRange(i, $0) }) { continue }
                out.append(c)
            }
            return String(utf16CodeUnits: out, count: out.count)
        }
        if rest(a, first) != rest(b, second) {
            fuzzOk = false
            check("diff: what is left is the same (\(round))", rest(a, first), rest(b, second))
            break
        }
    }
    if fuzzOk { check("diff: 200 random rounds keep identical unmarked text", true) }

    let draft = "# 1장\n\n## 장면 0 — 맨손?\n하나.\n\n### 뒤\n둘.\n\n## 장면 1\n셋.\n" as NSString
    check("versions: the scene at the caret", SceneVersions.sceneAt(draft, draft.range(of: "하나").location).title, "장면 0 — 맨손?")
    let whole = SceneVersions.sceneAt("그냥 글", 2)
    check("versions: no heading is the whole note", whole.start == 0 && whole.length == 4 && whole.title == "전체")
    check("versions: a file name", SceneVersions.safeTitle(" 장면 0 — 맨손? a/b "), "장면_0_—_맨손_a_b")
    let place = SceneVersions.counterpart(draft, title: "장면_1")
    check("versions: finds the same scene", draft.substring(with: NSRange(location: place.start, length: place.length)), "## 장면 1\n셋.")
    let missing = SceneVersions.counterpart(draft, title: "없음")
    check("versions: a renamed scene compares the whole", missing.start == 0 && missing.length == draft.length)

    withTempFolder { root in
        let source = writeFile(root, "작품/1장.md", draft as String).path
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone.current
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 24, hour: 15, minute: 0, second: 0))!
        let saved = try? SceneVersions.save(source: source, title: "장면 1", text: "## 장면 1\r\n셋.\r\n- [ ] 물음\r\n", now: now)
        let base = FileTreeModel.normalize(root.path)
        let rel = saved.map { String(FileTreeModel.normalize($0.version.path).dropFirst(base.count + 1)).precomposedStringWithCanonicalMapping } ?? ""
        check("versions: saved beside the note", saved?.added == true && rel == "작품/_버전/1장/2026-12-24_150000_장면_1.md", rel)
        let dup = try? SceneVersions.save(source: source, title: "장면 1", text: "## 장면 1\n셋.\n- [ ] 물음", now: now.addingTimeInterval(3600))
        check("versions: the same text is not saved again", dup?.added == false)
        let two = try? SceneVersions.save(source: source, title: "장면 1", text: "## 장면 1\n넷.", now: now)
        check("versions: the same second keeps both", two != nil && two!.version.path != saved!.version.path && readFile(URL(fileURLWithPath: saved!.version.path)).contains("셋"))
        check("versions: newest first", SceneVersions.list(source).map(\.path) == [two!.version.path, saved!.version.path])
        check("versions: knows its note", FileTree.samePath(SceneVersions.sourceOf(saved!.version.path) ?? "", source) && SceneVersions.sourceOf(source) == nil)
        check("versions: checkboxes are not listed twice", ((try? NoteLinks.openCheckboxes(root: root.path, notesRoot: root.path)) ?? []).count == 0)

        _ = writeFile(root, "작품/문장_규칙.md", "# x\n")
        let ruleFiles = (try? WritingRules.filesFor(saved!.version.path, notesRoot: root.path)) ?? []
        check("rules: a version uses its note's rules", ruleFiles.map { ($0 as NSString).lastPathComponent.precomposedStringWithCanonicalMapping } == ["문장_규칙.md"])
    }

    let rules = WritingRules.read("# 규칙\n\n- 머리말\n\n## 핵심 규칙\n\n1. **쉬운 말** (날짜)\n   - 하나\n     - 둘\n2. 짧게\n\n## 기록\n- **좋은 문장** — 예\n")
    check("rules: only the rules section",
          rules.map { "\($0.title)[\($0.details.joined(separator: "/"))]@\($0.line)" }.joined(separator: "; "),
          "쉬운 말 (날짜)[· 하나/  · 둘]@6; 짧게[]@9")
    let sections = WritingRules.readSections("# 규칙\n\n## 문장 규칙\n1. 하나\n   - 예: [장면](장면.md)\n\n## 이야기 규칙\n\n[림버스 7장](../분석.md#7장)에서 나왔다. ![그림](a.png) `[x](y.md)`\n\n1. 둘\n\n[뒤](뒤.md)\n\n### 싸움\n- 셋\n\n## 기록\n- 넷")
    check("rules: sections and where they came from",
          sections.map { section in
              let src = section.sources.map { "\($0.text)>\($0.target)" }.joined(separator: ",")
              let rs = section.rules.map { $0.title + $0.links.map { "@" + $0.target }.joined() }.joined(separator: ",")
              return "\(section.title)<\(src)>\(rs)"
          }.joined(separator: "; "),
          "문장 규칙<>하나@장면.md; 이야기 규칙<림버스 7장>../분석.md#7장>둘; 싸움<>셋")

    withTempFolder { root in
        let made = (try? Templates.createSample(root.path, name: Templates.analysisName)) ?? ""
        check("templates: the analysis form",
              (made as NSString).lastPathComponent.precomposedStringWithCanonicalMapping == "작품_분석.md"
                  && Templates.list(root.path).map(\.name) == ["작품_분석"]
                  && readFile(URL(fileURLWithPath: made)).contains("뽑아낸 규칙"))
        try? "내 틀".write(toFile: made, atomically: true, encoding: .utf8)
        _ = try? Templates.createSample(root.path, name: Templates.analysisName)
        check("templates: a changed form is kept", readFile(URL(fileURLWithPath: made)), "내 틀")
    }
    check("rules: bold items when there is no such section",
          WritingRules.read("# 규칙\n- 그냥\n- **굵게** 쓰기").map(\.title).joined(separator: "; "),
          "굵게 쓰기")
}

private func backgroundSyncChecks() {
    withTempFolder { root in
        let data = root.appendingPathComponent("data")
        let remote = root.appendingPathComponent("remote.git")
        let notes = root.appendingPathComponent("notes")
        let socket = "/tmp/mp-bg-\(UUID().uuidString.prefix(8)).sock"
        defer { unlink(socket) }
        try? FileManager.default.createDirectory(at: data, withIntermediateDirectories: true)

        @discardableResult
        func git(_ dir: URL, _ args: [String]) -> String {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
            p.arguments = args
            p.currentDirectoryURL = dir
            let out = Pipe()
            p.standardOutput = out
            p.standardError = out
            try? p.run()
            p.waitUntilExit()
            return String(data: out.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        }

        git(root, ["init", "-q", "--bare", "-b", "main", remote.path])
        git(root, ["init", "-q", "-b", "main", notes.path])
        git(notes, ["config", "user.name", "test"])
        git(notes, ["config", "user.email", "test@example.com"])
        git(notes, ["remote", "add", "origin", remote.path])
        _ = writeFile(notes, "a.md", "a\n")
        git(notes, ["add", "-A"])
        git(notes, ["commit", "-q", "-m", "first"])
        git(notes, ["push", "-q", "-u", "origin", "main"])
        func pushed() -> Int { Int(git(remote, ["rev-list", "--count", "main"])) ?? -1 }

        let sync = BackgroundSync(dataFolder: data, socketPath: socket, delay: 3600)
        _ = writeFile(notes, "b.md", "b\n")
        sync.flush()
        check("background: nothing asked, nothing pushed", "\(pushed())", "1")
        sync.later(notes.path)
        check("background: waits", sync.isPending && pushed() == 1)
        sync.flush()
        check("background: pushes a new note", pushed() == 2 && !sync.isPending && sync.lastError == nil, sync.lastError ?? "")

        _ = writeFile(notes, "c.md", "c\n")
        sync.later(notes.path)
        let app = AppBridgeServer(socketPath: socket, handler: { _ in BridgeResponse(ok: true) })
        check("background: test bridge started", app != nil)
        if let app {
            sync.flush()
            app.stop()
            check("background: leaves it to a running app", "\(pushed())", "2")
        }

        try? "off".write(to: data.appendingPathComponent("git-sync.txt"), atomically: true, encoding: .utf8)
        sync.later(notes.path)
        check("background: follows the app's setting", !sync.isPending)

        try? "on".write(to: data.appendingPathComponent("git-sync.txt"), atomically: true, encoding: .utf8)
        git(notes, ["remote", "set-url", "origin", root.appendingPathComponent("gone.git").path])
        sync.later(notes.path)
        sync.flush()
        check("background: a failure is told", (sync.lastError ?? "").isEmpty == false)
    }
}

private func writingMcpChecks() {
    withTempFolder { root in
        let notes = root.appendingPathComponent("notes")
        let data = root.appendingPathComponent("data")
        let socket = "/tmp/mp-mcp-\(UUID().uuidString.prefix(8)).sock"
        defer { unlink(socket) }
        try? FileManager.default.createDirectory(at: notes, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: data, withIntermediateDirectories: true)

        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone.current
        let moment = { cal.date(from: DateComponents(year: 2026, month: 12, day: 24, hour: 15, minute: 0, second: 0))! }
        let service = NotesService(dataFolder: data, notesRoot: notes.path, socketPath: socket, pushDelay: 3600, isSyncEnabled: { false }, now: moment)
        let server = McpServer(service)

        @discardableResult
        func call(_ tool: String, _ args: [String: Any], fails: Bool = false) -> [String: Any]? {
            let reqData = try! JSONSerialization.data(withJSONObject: [
                "jsonrpc": "2.0",
                "id": 9,
                "method": "tools/call",
                "params": ["name": tool, "arguments": args],
            ])
            let raw = server.handle(String(data: reqData, encoding: .utf8)!)
            let parsed = raw.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
            let result = parsed?["result"] as? [String: Any]
            let isError = result?["isError"] as? Bool ?? true
            let text = ((result?["content"] as? [[String: Any]])?.first?["text"] as? String) ?? ""
            check("mcp-w: \(tool) \(fails ? "refuses" : "succeeds")", isError == fails, text)
            guard !fails else { return nil }
            return try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]
        }

        _ = writeFile(notes, "guide.md", "# 안내\n")
        let asked = writeFile(notes, "질문.md", "# 질문\n\n## 양심\n[안내](guide.md)\n- [ ] 왜?\n- [ ] 왜 지금?\n\n## 욕심\n- [ ] 왜?\n- [x] 답함\n")
        let moved = call("extract_section", ["path": "질문.md", "heading": "양심", "title": "나눔/양심이란"])
        check("mcp-w: extract_section tells the new note", moved?["path"] as? String ?? "", "나눔/양심이란.md")
        let askedPart = notes.appendingPathComponent("나눔/양심이란.md")
        check("mcp-w: extract_section moves the section", readFile(askedPart), "# 양심이란\n\n> 나온 곳: [질문](../질문.md)\n\n[안내](../guide.md)\n- [ ] 왜?\n- [ ] 왜 지금?\n")
        check("mcp-w: extract_section leaves a link", readFile(asked), "# 질문\n\n[양심이란](나눔/양심이란.md)\n\n## 욕심\n- [ ] 왜?\n- [x] 답함\n")

        let askedText = readFile(asked)
        call("extract_section", ["path": "질문.md", "heading": "욕심", "title": "나눔/양심이란"], fails: true)
        call("extract_section", ["path": "질문.md", "heading": "없는 제목"], fails: true)
        check("mcp-w: a refused extract_section changes nothing", readFile(asked), askedText)

        let links = call("get_backlinks", ["path": "나눔/양심이란"])
        let firstBacklink = (links?["backlinks"] as? [[String: Any]])?.first
        check("mcp-w: get_backlinks", "\(links?["total"] as? Int ?? -1) \(firstBacklink?["path"] as? String ?? ""):\(firstBacklink?["line"] as? Int ?? -1)", "1 질문.md:3")

        func openBoxes(_ args: [String: Any]) -> String {
            let items = (call("list_open_checkboxes", args)?["items"] as? [[String: Any]]) ?? []
            return items.map { "\($0["path"] as? String ?? ""):\($0["line"] as? Int ?? 0)/\($0["heading"] as? String ?? "")/\($0["text"] as? String ?? "")" }.joined(separator: " ")
        }
        check("mcp-w: list_open_checkboxes in a folder", openBoxes(["subfolder": "나눔"]), "나눔/양심이란.md:6/양심이란/왜? 나눔/양심이란.md:7/양심이란/왜 지금?")
        check("mcp-w: list_open_checkboxes by words", openBoxes(["query": "욕심 왜"]), "질문.md:6/욕심/왜?")
        call("list_open_checkboxes", ["subfolder": "../밖"], fails: true)

        call("set_checkbox", ["path": "나눔/양심이란", "text": "지금"])
        check("mcp-w: set_checkbox marks one item", readFile(askedPart).hasSuffix("- [ ] 왜?\n- [x] 왜 지금?\n"))
        call("set_checkbox", ["path": "나눔/양심이란", "text": "왜 지금?", "checked": false])
        check("mcp-w: set_checkbox clears it", readFile(askedPart).hasSuffix("- [ ] 왜?\n- [ ] 왜 지금?\n"))
        _ = writeFile(notes, "질문.md", "- [ ] 같음\r\n- [ ] 같음\r\n")
        call("set_checkbox", ["path": "질문.md", "text": "같음"], fails: true)
        call("set_checkbox", ["path": "질문.md", "text": "같음", "line": 2])
        check("mcp-w: set_checkbox picks by line and keeps CRLF", readFile(asked) == "- [ ] 같음\r\n- [x] 같음\r\n", readFile(asked))

        // 읽기 메모, 설정 찾기, 아이디어 쌓기
        let draft = writeFile(notes, "작품/장면/1장.md", "# 1장\n\n## 장면 0\n팔찌를 풀었다. 염주는 없었다.\n같은 말.\n같은 말.\n")
        let draftText = readFile(draft)
        let remark = call("add_reading_note", ["path": "작품/장면/1장.md", "quote": "팔찌를 풀었다.", "comment": "왜 푸는지\n모르겠다"])
        check("mcp-w: add_reading_note tells the place", "\(remark?["path"] as? String ?? ""):\(remark?["line"] as? Int ?? 0)", "작품/장면/1장_읽기메모.md:4")
        check("mcp-w: add_reading_note leaves the draft alone", readFile(draft), draftText)
        call("add_reading_note", ["path": "작품/장면/1장.md", "quote": "없는 글", "comment": "x"], fails: true)
        call("add_reading_note", ["path": "작품/장면/1장.md", "quote": "같은 말.", "comment": "x"], fails: true)
        call("add_reading_note", ["quote": "팔찌", "comment": "앱이 꺼져 있으면 경로가 있어야 한다"], fails: true)

        _ = writeFile(notes, "작품/세계관.md", "- **빌린 출력은 쳐 주지 않는다**: 염주로 올린 출력은 뺀다.\n")
        let setting = call("find_setting", ["path": "작품/장면/1장", "word": "염주는"])
        let firstTerm = (setting?["items"] as? [[String: Any]])?.first
        check("mcp-w: find_setting", "\(setting?["total"] as? Int ?? -1) \(firstTerm?["path"] as? String ?? ""):\(firstTerm?["line"] as? Int ?? 0) \(firstTerm?["term"] as? String ?? "")",
              "1 작품/세계관.md:1 빌린 출력은 쳐 주지 않는다")

        call("record_idea", ["text": "양심을 이용하는 사람", "speaker": "user", "kind": "decision", "about": "작품/장면/1장.md"])
        let again = call("record_idea", ["text": "양심을 이용하는 사람", "speaker": "user", "kind": "decision", "about": "작품/장면"])
        check("mcp-w: record_idea writes a line once", again?["added"] as? Bool == false)
        check("mcp-w: record_idea keeps ideas next to the work", readFile(notes.appendingPathComponent("작품/장면/\(IdeaNotes.fileName)")).hasSuffix("\n- 정함: 양심을 이용하는 사람\n"))
        call("record_idea", ["text": "누구 말인지 모름"], fails: true)
        call("record_idea", ["text": "x", "speaker": "user", "about": "../밖"], fails: true)

        // 버전과 규칙
        let kept = call("save_version", ["path": "작품/장면/1장.md", "heading": "장면 0"])
        check("mcp-w: save_version keeps the scene", "\(kept?["title"] as? String ?? "") \(kept?["added"] as? Bool ?? false)", "장면_0 true")
        check("mcp-w: save_version leaves the draft alone", readFile(draft), draftText)
        check("mcp-w: the same version once", call("save_version", ["path": "작품/장면/1장.md", "heading": "장면 0"])?["added"] as? Bool == false)
        call("save_version", ["path": "작품/장면/1장.md", "text": "초안"], fails: true)
        call("save_version", ["path": "작품/장면/1장.md", "text": "다시 쓴 글", "title": "장면 0"])
        check("mcp-w: list_versions", "\(call("list_versions", ["path": "작품/장면/1장.md"])?["total"] as? Int ?? -1)", "2")
        call("save_version", ["path": kept?["path"] as? String ?? ""], fails: true)
        call("compare_version", ["path": "작품/장면/1장.md"], fails: true)

        _ = writeFile(notes, "작품/문장_규칙.md", "# 문장 규칙\n\n1. **쉬운 말로 쓰기**\n   - 보고서 말투를 피한다\n")
        let ruled = call("get_writing_rules", ["path": "작품/장면/1장.md"])
        let firstRule = (ruled?["rules"] as? [[String: Any]])?.first
        check("mcp-w: get_writing_rules", "\(firstRule?["title"] as? String ?? "") \(firstRule?["path"] as? String ?? "")", "쉬운 말로 쓰기 작품/문장_규칙.md")

        // 실행 중인 브리지 연동: open heading, visible lines, compare, dirty extract 차단
        var lastRequest: BridgeRequest?
        let bridge = AppBridgeServer(socketPath: socket) { req in
            lastRequest = req
            switch req.action {
            case "get_active":
                var r = BridgeResponse(ok: true, path: draft.path, name: "1장.md")
                r.content = draftText
                r.caretOffset = 10
                r.visibleFirstLine = 2
                r.visibleLastLine = 6
                return r
            case "check_dirty":
                var r = BridgeResponse(ok: true)
                r.isDirty = FileTree.samePath(req.path ?? "", notes.appendingPathComponent("guide.md").path)
                return r
            case "open":
                return BridgeResponse(ok: true, message: "열었습니다")
            case "compare":
                return BridgeResponse(ok: true, message: "비교했습니다")
            default:
                return BridgeResponse(ok: true)
            }
        }
        defer { bridge?.stop() }
        check("mcp-w: test bridge started", bridge != nil)

        let active = call("get_active_editor", [:])
        check("mcp-w: active editor reports visible lines", active?["visible_first_line"] as? Int == 2 && active?["visible_last_line"] as? Int == 6)
        _ = call("open_note_in_app", ["path": "작품/장면/1장.md", "heading": "장면 0"])
        check("mcp-w: open_note_in_app passes heading", lastRequest?.heading == "장면 0")
        let compared = call("compare_version", ["path": kept?["path"] as? String ?? ""])
        check("mcp-w: compare_version calls bridge", lastRequest?.action == "compare" && compared?["source"] as? String == "작품/장면/1장.md")
        call("extract_section", ["path": "guide.md", "heading": "안내"], fails: true)
    }
}
