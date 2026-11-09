import Foundation
import MdPadCore

// 줄 번호와 상대 줄 번호. 상대 줄 번호는 접혀서 숨은 줄을 세지 않으므로, '5'라고 적힌 줄로 5j가 간다.
// tests/logic/Program.cs의 LineNumbersCountWhatJMoves를 옮겼다.
func runLineNumberChecks() {
    func label(_ line: Int, _ caret: Int, _ distance: Int, _ number: Bool, _ relative: Bool) -> String {
        LineNumbering.label(line, caretLine: caret, distance: distance, number: number, relative: relative)
    }
    check("number: a line shows its number", label(7, 3, 4, true, false), "7")
    check("number: the caret line too", label(3, 3, 0, true, false), "3")
    check("relative: other lines show the distance", label(7, 3, 4, false, true), "4")
    check("relative: the caret line is 0", label(3, 3, 0, false, true), "0")
    check("both: the caret line shows its number", label(3, 3, 0, true, true), "3")
    check("both: other lines show the distance", label(1, 3, 2, true, true), "2")
    check("neither shows nothing", label(7, 3, 4, false, false), "")

    let hidden = RangeSet([(3, 6), (9, 10)])
    check("distance without folds", "\(LineNumbering.distance(RangeSet([]), 2, 8))", "6")
    check("distance skips hidden lines", "\(LineNumbering.distance(hidden, 2, 8))", "3")
    check("distance upward is the same", "\(LineNumbering.distance(hidden, 8, 2))", "3")
    check("distance past two folds", "\(LineNumbering.distance(hidden, 1, 11))", "6")
    check("a caret in hidden lines counts from the fold line", "\(LineNumbering.visibleLine(hidden, 4))", "2")
    check("a visible caret stays", "\(LineNumbering.visibleLine(hidden, 7))", "7")
    check("at least two digits", "\(LineNumbering.digits(5))", "2")
    check("digits grow with the lines", "\(LineNumbering.digits(1234))", "4")

    let lines = LineIndex("a\nb\r\nc\n" as NSString)
    check("line index counts from 1", [0, 1, 2, 4, 5, 7].map { "\(lines.line($0))" }.joined(separator: " "), "1 1 2 2 3 4")
    check("line index counts the empty last line", "\(lines.count)", "4")

    // 실제로 접은 문서에서 nj가 거리 n인 줄로 가는지 본다.
    let input = "|# A\na\nb\n# B\nc\n## C\nd\ne\n# D\nf"
    func folded() -> (EditorBuffer, VimMode) {
        let (editor, vim, _) = vimEditor(input)
        editor.folds.close(0)
        editor.folds.close(editor.text.range(of: "## C").location)
        return (editor, vim)
    }
    let (editor, _) = folded()
    let index = LineIndex(editor.text)
    let foldLines = LineNumbering.hiddenLines(editor.folds.closed, index)
    check("folds hide the lines under their headings", foldLines.ranges.map { "\($0.start)-\($0.end)" }.joined(separator: " "), "2-4 7-9")
    for n in 1...5 {
        let (editor, vim) = folded()
        feed(editor, vim, "gg\(n)j")
        check("\(n)j lands on the line labeled \(n)", "\(LineNumbering.distance(foldLines, 1, index.line(vim.cursor)))", "\(n)")
    }

    func set(_ command: String) -> String {
        let (_, vim, host) = vimEditor("|a")
        vim.executeCommandLine(":", command)
        func show(_ value: Bool?) -> String { value.map { $0 ? "True" : "False" } ?? "-" }
        return host.lineNumberSets.map { "\(show($0.number))/\(show($0.relative))" }.joined(separator: ",")
            + host.commands.map { "\($0)" }.joined(separator: ",") + vim.message
    }
    check(":set nu", set("set nu"), "True/-")
    check(":set number", set("set number"), "True/-")
    check(":se nonu", set("se nonu"), "False/-")
    check(":set rnu", set("set rnu"), "-/True")
    check(":set norelativenumber", set("set norelativenumber"), "-/False")
    check(":set nu rnu", set("set nu rnu"), "True/-,-/True")
    check(":set nu! flips", set("set nu!"), "toggleLineNumbers")
    check(":set invrnu flips", set("set invrnu"), "toggleRelativeLineNumbers")
    check(":set of something else", set("set list"), "지원하지 않는 설정입니다: list")
}
