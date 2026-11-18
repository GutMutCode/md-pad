import Foundation
import MdPadCore

// tests/logic/Program.cs의 TextFileReading, FuzzyMatching, PickerState, ProjectFileSearch, RecentFileList를 옮겼다.

// 테스트마다 새 폴더를 만들어 쓰고, 끝나면 지운다.
func withFolder(_ test: (URL) throws -> Void) rethrows {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("mdpad-checks-\(UUID().uuidString)").standardizedFileURL
    let manager = FileManager.default
    try! manager.createDirectory(at: folder.appendingPathComponent("docs/sub"), withIntermediateDirectories: true)
    try! manager.createDirectory(at: folder.appendingPathComponent(".git"), withIntermediateDirectories: true)
    try! manager.createDirectory(at: folder.appendingPathComponent("node_modules"), withIntermediateDirectories: true)
    for (name, body) in [("a.md", "first"), ("b.txt", "second"), ("backup~", "hidden"), ("docs/one.md", "one"), ("docs/sub/two.md", "two")] {
        try! body.write(to: folder.appendingPathComponent(name), atomically: true, encoding: .utf8)
    }
    defer { try? manager.removeItem(at: folder) }
    try test(folder)
}

func relative(_ file: URL, _ root: URL) -> String {
    String(file.standardizedFileURL.path.dropFirst(root.path.count + 1))
}

func textFileReading() {
    withFolder { root in
        func write(_ name: String, _ bytes: [UInt8]) -> URL {
            let url = root.appendingPathComponent(name)
            try! Data(bytes).write(to: url)
            return url
        }

        check("utf-8 text is read", TextFile.read(write("u.md", Array("한글".utf8))) ?? "", "한글")
        check("utf-8 with a BOM is read", TextFile.read(write("b.md", [0xEF, 0xBB, 0xBF, 0x61])) ?? "", "a")
        check("utf-16 with a BOM is read", TextFile.read(write("w.md", [0xFF, 0xFE, 0x61, 0x00])) ?? "", "a")
        check("an empty file is read", TextFile.read(write("e.md", [])) ?? "x", "")
        check("EUC-KR is refused", TextFile.read(write("k.md", [0xC7, 0xD1, 0xB1, 0xDB])) == nil)
        check("binary with NUL is refused", TextFile.read(write("n.png", [0x89, 0x50, 0x00, 0x0A])) == nil)
    }
}

func fuzzyMatching() {
    func hit(_ text: String, _ query: String) -> Bool { FuzzyMatch.score(text, query) >= 0 }

    check("a substring matches", hit("readme.md", "read"))
    check("letters in order match", hit("readme.md", "rmd"))
    check("letters out of order do not match", !hit("readme.md", "dmr"))
    check("case does not matter", hit("README.md", "readme"))
    check("parts match in any order", hit("docs/notes/today.md", "today docs"))
    check("every part must match", !hit("docs/today.md", "today zzz"))
    check("an empty query matches everything", hit("anything", ""))
    check("a substring beats scattered letters", FuzzyMatch.score("abc", "abc") > FuzzyMatch.score("axbxc", "abc"))
    check("a word start beats the middle of a word", FuzzyMatch.score("x note", "note") > FuzzyMatch.score("xnote", "note"))
    check("an earlier match beats a later one", FuzzyMatch.score("note xxxxxx", "note") > FuzzyMatch.score("xxxxxx note", "note"))

    // 한글: 초성만, 조합 중인 글자.
    check("Hangul initial consonants", hit("한글 문서", "ㅎㄱ"))
    check("a wrong initial consonant", !hit("한글 문서", "ㅍ"))
    check("a syllable still being composed", hit("한글", "하"))
    check("a composed syllable matches itself", hit("한글", "글"))
    check("a different syllable does not match", !hit("한글", "달"))
}

func pickerState() {
    func items(_ labels: String...) -> [PickerItem] { labels.map { PickerItem($0, "", $0) } }
    func labels(_ picker: PickerModel) -> String { picker.results.map(\.label).joined(separator: ",") }

    let picker = PickerModel()
    check("an empty picker has no selection", picker.selectedItem == nil)
    picker.move(1)
    check("moving in an empty picker does nothing", picker.selected == 0)

    picker.setItems(items("alpha", "beta", "gamma"))
    check("all items at first", labels(picker), "alpha,beta,gamma")
    check("the first item is selected", picker.selectedItem?.label ?? "", "alpha")
    picker.move(1)
    check("moving down", picker.selectedItem?.label ?? "", "beta")
    picker.move(-2)
    check("moving past the top wraps", picker.selectedItem?.label ?? "", "gamma")
    picker.move(1)
    check("moving past the bottom wraps", picker.selectedItem?.label ?? "", "alpha")
    picker.move(10)
    check("a long move wraps", picker.selectedItem?.label ?? "", "beta")
    picker.select(2)
    check("selecting an index", picker.selectedItem?.label ?? "", "gamma")
    picker.select(9)
    check("selecting outside keeps the selection", picker.selectedItem?.label ?? "", "gamma")

    picker.setQuery("a")
    check("typing filters and sorts by the best match", labels(picker), "alpha,gamma,beta")
    check("typing goes back to the first result", picker.selected == 0)
    picker.setQuery("gam")
    check("typing more narrows", labels(picker), "gamma")
    picker.setQuery("zzz")
    check("no result", labels(picker), "")
    check("no result means no selection", picker.selectedItem == nil)
    check("no result counts zero", picker.matchCount == 0)
    picker.setQuery("  ")
    check("a blank query shows everything", labels(picker), "alpha,beta,gamma")

    // 파일 목록이 뒤늦게 와도 입력한 글이 적용된다.
    let late = PickerModel()
    late.setQuery("be")
    late.setItems(items("alpha", "beta"))
    check("items that arrive later use the typed query", labels(late), "beta")

    // 부가 정보(폴더)로도 찾는다.
    let details = PickerModel()
    details.setItems([PickerItem("a.md", "/notes", 1), PickerItem("b.md", "/work", 2)])
    details.setQuery("work")
    check("the detail text is searched too", labels(details), "b.md")

    // 많아도 표시는 제한하고 전체 수는 알려 준다.
    let many = PickerModel()
    many.setItems((0..<500).map { PickerItem("file\($0)", "", $0) })
    check("the list is capped", many.results.count == 300)
    check("the total is still known", many.matchCount == 500)

    // 폴더 검색은 이미 걸러진 결과를 그대로 보여 준다.
    let filtered = PickerModel()
    filtered.setQuery("unrelated")
    filtered.setFilteredItems(items("x", "y"))
    check("filtered items are shown as they are", labels(filtered), "x,y")
}

func projectFileSearch() {
    withFolder { root in
        func listed() -> String { (try! ProjectFiles.list(root)).map { relative($0, root) }.joined(separator: " ") }

        check("files are listed, hidden ones are not", listed(), "a.md b.txt docs/one.md docs/sub/two.md")
        try! "secret".write(to: root.appendingPathComponent(".git/config"), atomically: true, encoding: .utf8)
        try! "second".write(to: root.appendingPathComponent("node_modules/x.js"), atomically: true, encoding: .utf8)
        check("hidden folders stay hidden", listed(), "a.md b.txt docs/one.md docs/sub/two.md")

        func hits(_ query: String, _ limit: Int = 100) -> String {
            (try! ProjectFiles.search(root, query, limit: limit)).map { "\($0.path.lastPathComponent):\($0.line):\($0.column)" }.joined(separator: " ")
        }
        check("search finds text in files", hits("second"), "b.txt:0:0")
        check("an empty query finds nothing", hits(""), "")
        check("no hit", hits("nothing like this"), "")

        try! "alpha\n  find me\nfind me too\n".write(to: root.appendingPathComponent("c.md"), atomically: true, encoding: .utf8)
        check("every place is found with its line and column", hits("find"), "c.md:1:2 c.md:2:0")
        check("the limit is respected", hits("find", 1), "c.md:1:2")
        check("a hit carries its line text", (try! ProjectFiles.search(root, "find", limit: 1))[0].text, "find me")

        try! Data([0xC7, 0xD1, 0xB1, 0xDB, 0x66, 0x69, 0x6E, 0x64]).write(to: root.appendingPathComponent("legacy.md"))
        try! Data([0x66, 0x69, 0x6E, 0x64, 0x00]).write(to: root.appendingPathComponent("binary.dat"))
        check("files that are not UTF-8 text are skipped", hits("find"), "c.md:1:2 c.md:2:0")

        let cancelled = Cancellation()
        cancelled.cancel()
        check("listing stops when cancelled", (try? ProjectFiles.list(root, cancelled)) == nil)
    }
}

func recentFileList() {
    withFolder { root in
        let recent = RecentFiles(root.appendingPathComponent("data/recent.txt"))
        let a = root.appendingPathComponent("a.md").path
        let b = root.appendingPathComponent("b.txt").path
        func names() -> String { recent.load().map { ($0 as NSString).lastPathComponent }.joined(separator: " ") }

        check("empty at first", names(), "")
        recent.add(a)
        recent.add(b)
        check("the newest comes first", names(), "b.txt a.md")
        recent.add(a)
        check("opening again moves it to the front", names(), "a.md b.txt")
        recent.add(a.uppercased())
        check("the same file in another case stays one entry", recent.load().count == 2)

        recent.add(root.appendingPathComponent("gone.md").path)
        check("files that are gone are left out", !recent.existing().contains { $0.hasSuffix("gone.md") })
        for n in 0..<60 { recent.add(root.appendingPathComponent("\(n).md").path) }
        check("the list has a limit", recent.load().count == 50)
    }
}

func headingPickerChecks() {
    // 제목으로 이동: 단계 아이콘, 가까운 상위 제목, 상위 제목까지 넣어 찾기. tests/logic/Program.cs와 같다.
    let outline = "# 세계\n## 멤버\n### 단테\n#### 떡밥\n### 파우스트\n#### 떡밥\n```\n# 코드\n```\n# 끝"
    let headings = Outline.headingItems(outline as NSString)
    check("every heading outside code is a candidate", "\(headings.count)", "7")
    check("a heading shows its icon and depth", headings[3].label, "      ✿ 떡밥")
    check("a top heading has no parents", headings[0].detail, "")
    check("a heading shows its near parents", headings[2].detail, "세계 › 멤버")
    check("far parents are shortened", headings[3].detail, "… › 멤버 › 단테")
    check("a sibling section starts a new path", headings[5].detail, "… › 멤버 › 파우스트")
    check("a later top heading has no parents", headings[6].detail, "")
    check("the value is the heading's start", "\(headings[4].value as? Int ?? -1)", "\((outline as NSString).range(of: "### 파우스트").location)")
    let picker = PickerModel()
    picker.setItems(headings)
    picker.setQuery("파우스트 떡밥")
    check("a parent narrows same-named headings", picker.results.count == 1 && picker.results[0].value as? Int == (outline as NSString).range(of: "#### 떡밥", options: .backwards).location)
    picker.setQuery("세계 떡밥")
    check("a far parent is found too", "\(picker.results.count)", "2")
}

func runFinderChecks() {
    headingPickerChecks()
    textFileReading()
    fuzzyMatching()
    pickerState()
    projectFileSearch()
    recentFileList()
}
