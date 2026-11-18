import Foundation
import MdPadCore

// 닫을 때의 접힘을 줄로 적어 두었다가, 다시 열 때 같은 제목을 찾아 접는다. tests/logic/Program.cs의 RememberedFolds를 옮겼다.
func foldMemoryChecks() {
    let text = "# A\na\n## B\nb\nb2\n# C\nc" as NSString
    let spans = Outline.lineSpans(text)
    let folds: [Span] = [(spans[0].end, spans[4].end), (spans[2].end, spans[4].end)]
    func same(_ a: [Span], _ b: [Span]) -> Bool { a.count == b.count && zip(a, b).allSatisfy { $0 == $1 } }
    let saved = FoldMemory.describe(text, folds)
    check("folds: written as lines", saved.map { "\($0.line),\($0.lines),\($0.owner)" }.joined(separator: ";"), "0,4,# A;2,2,## B")
    check("folds: the same text folds the same", same(FoldMemory.locate(text, saved), folds))

    // 위에 줄이 생겨도 같은 제목을 찾는다. 사라진 제목의 접힘은 버린다.
    let moved = ("새 줄\n\n" + (text as String)) as NSString
    let movedSpans = Outline.lineSpans(moved)
    check("folds: a heading pushed down is found", same(FoldMemory.locate(moved, saved), [(movedSpans[2].end, movedSpans[6].end), (movedSpans[4].end, movedSpans[6].end)]))
    check("folds: a removed heading is dropped", "\(FoldMemory.locate((text as String).replacingOccurrences(of: "## B", with: "## X") as NSString, saved).count)", "1")
    check("folds: a shorter file folds to its end", same(FoldMemory.locate("# A\na", saved), [(3, 5)]))
    check("folds: CRLF lines match", "\(FoldMemory.locate((text as String).replacingOccurrences(of: "\n", with: "\r\n") as NSString, saved).count)", "2")

    let file = FileManager.default.temporaryDirectory.appendingPathComponent("mdpad-checks-folds-\(UUID().uuidString).json")
    defer { try? FileManager.default.removeItem(at: file) }
    let memory = FoldMemory(file)
    check("folds: nothing remembered at first", memory.folds(for: "/a.md").isEmpty)
    memory.remember("/a.md", saved)
    check("folds: remembered across runs", "\(FoldMemory(file).folds(for: "/A.md").count)", "2")
    check("folds: written like Windows", ((try? String(contentsOf: file, encoding: .utf8)) ?? "").contains("\"Owner\":\"# A\""))
    memory.remember("/a.md", [])
    check("folds: unfolding forgets", FoldMemory(file).folds(for: "/a.md").isEmpty)
    try? "{ broken".write(to: file, atomically: true, encoding: .utf8)
    check("folds: a broken file is no memory", FoldMemory(file).folds(for: "/a.md").isEmpty)
}
