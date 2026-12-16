import Foundation
import MdPadCore

// 사례 파일로 나타내기 어려운 Vim 확인: 앱에 부탁하는 일, 명령 줄, 클립보드, 마크와 점프.
// tests/logic/Program.cs의 같은 이름 함수를 옮겼다.

func vimEditor(_ input: String, _ host: FakeHost = FakeHost()) -> (EditorBuffer, VimMode, FakeHost) {
    let (editor, _) = makeEditor(input)
    host.editor = editor
    return (editor, VimMode(editor, host: host), host)
}

func feed(_ editor: EditorBuffer, _ vim: VimMode, _ keys: String) {
    feed(keys, editor, vim)
}

func result(_ editor: EditorBuffer, _ vim: VimMode) -> String {
    marked(editor, vim.cursor)
}

func run(_ input: String, _ keys: String, _ host: FakeHost = FakeHost()) -> (EditorBuffer, VimMode, FakeHost) {
    let (editor, vim, host) = vimEditor(input, host)
    feed(editor, vim, keys)
    return (editor, vim, host)
}

func check(_ name: String, _ condition: Bool, _ detail: @autoclosure () -> String = "") {
    check(name, condition ? "true" : "false \(detail())", "true")
}

func vimSearch() {
    func search(_ input: String, _ prompt: Character, _ pattern: String, _ keys: String, _ expected: String) {
        let (editor, vim, _) = vimEditor(input)
        vim.executeCommandLine(prompt, pattern)
        feed(editor, vim, keys)
        check("search \(show(input)) \(prompt)\(pattern) \(show(keys))", result(editor, vim), expected)
    }

    search("|one two one two", "/", "two", "", "one |two one two")
    search("|one two one two", "/", "two", "n", "one two one |two")
    search("|one two one two", "/", "two", "nn", "one |two one two")
    search("|one two one two", "/", "two", "nN", "one |two one two")
    search("one two |x", "?", "one", "", "|one two x")
    search("|one two", "?", "two", "", "one |two")
    search("|가나 다라", "/", "다라", "", "가나 |다라")
    search("|ab AB", "/", "AB", "", "ab |AB")
    search("|xx ab", "/", "AB", "", "|xx ab")
    search("|AB ab", "/", "ab", "", "AB |ab")
    search("|a x b x", "/", "x", "dn", "a |x")
    search("|abc", "/", "zzz", "", "|abc")

    let (_, vim, _) = vimEditor("|abc")
    vim.executeCommandLine("/", "zzz")
    check("not found message", vim.message.contains("zzz"))
    vim.process("n")
    check("n keeps the cursor when nothing matches", "\(vim.cursor)", "0")
}

func vimCommandLine() {
    func ex(_ command: String, dirty: Bool = false, saveResult: Bool = true) -> FakeHost {
        let host = FakeHost()
        host.dirty = dirty
        host.saveResult = saveResult
        let (_, vim, _) = vimEditor("|a", host)
        vim.executeCommandLine(":", command)
        return host
    }

    check(":w saves", ex("w").saves == 1)
    check(":w does not close", !ex("w").closed)
    let wq = ex("wq")
    check(":wq saves and closes", wq.saves == 1 && wq.closed && !wq.discarded)
    check(":wq stays open if the save was cancelled", !ex("wq", saveResult: false).closed)
    let x = ex("x")
    check(":x on a clean document only closes", x.saves == 0 && x.closed)
    let xDirty = ex("x", dirty: true)
    check(":x on a changed document saves", xDirty.saves == 1 && xDirty.closed)
    check(":q on a clean document closes", ex("q").closed)
    check(":q on a changed document stays", !ex("q", dirty: true).closed)
    let discard = ex("q!", dirty: true)
    check(":q! discards", discard.closed && discard.discarded)

    check(": opens the command line", run("|a", ":").2.prompt == ":")
    check("/ opens the search line", run("|a", "/").2.prompt == "/")
    check("ZZ closes", run("|a", "ZZ").2.closed)
    let dirty = FakeHost()
    dirty.dirty = true
    check("ZQ discards", run("|a", "ZQ", dirty).2.discarded)

    let (editor, vim, _) = vimEditor("|a\nb\nc")
    vim.executeCommandLine(":", "3")
    check(":3 goes to the line", result(editor, vim), "a\nb\n|c")
    vim.executeCommandLine(":", "nope")
    check("unknown command message", vim.message.contains("nope"))
}

func vimSubstitute() {
    func s(_ input: String, _ command: String, _ keys: String = "") -> String {
        let (editor, vim, _) = vimEditor(input)
        feed(editor, vim, keys)
        vim.executeCommandLine(":", command)
        return result(editor, vim)
    }

    check(":s changes the first on the line", s("a a\n|a a\na a", "s/a/b/"), "a a\n|b a\na a")
    check(":s///g changes the whole line", s("a a\n|a a\na a", "s/a/b/g"), "a a\n|b b\na a")
    check(":%s changes the first on each line", s("|a a\na a", "%s/a/b/"), "b a\n|b a")
    check(":%s///g changes everything", s("|a a\na a", "%s/a/b/g"), "b b\n|b b")
    check(":N,Ms changes those lines", s("|a\na\na\na", "2,3s/a/b/"), "a\nb\n|b\na")
    check(":Ns changes that line", s("|a\na", "2s/a/b/"), "a\n|b")
    check(":.,$s goes to the end", s("a\n|a\na", ".,$s/a/b/"), "a\nb\n|b")
    check("reversed line numbers still work", s("|a\na\na", "3,2s/a/b/"), "a\nb\n|b")
    check("the cursor goes to the last changed line", s("|a\nx\na\nx", "%s/a/b/"), "b\nx\n|b\nx")
    check("only lines with a match count", s("|a\nx", "%s/a/b/"), "|b\nx")
    check("another delimiter", s("|a/b", "s#a/b#c#"), "|c")
    check("an escaped slash", s("|a/b", #"s/a\/b/c/"#), "|c")
    check("markdown symbols are literal", s("|**bold**", "s/**/__/g"), "|__bold__")
    check("a dot is literal", s("|abc a.c", "s/a.c/x/"), "|abc x")
    check("a line break in the replacement", s("|a b", #"s/ /\n/"#), "a\n|b")
    check("a tab in the replacement", s("|a b", #"s/ /\t/"#), "|a\tb")
    check("replacing with nothing", s("|a b", "s/ //"), "|ab")
    check("the last delimiter can be left out", s("|a b", "s/a/x"), "|x b")
    check("Visual lines", s("|a\na\na", "s/a/b/", "Vj"), "b\n|b\na")
    check("Visual lines with the range typed", s("|a\na\na", "'<,'>s/a/b/", "Vj"), "b\n|b\na")
    check("lowercase ignores case", s("|A a", "s/a/b/g"), "|b b")
    check("uppercase is exact", s("|A a", "s/A/b/g"), "|b a")
    check("the i flag ignores case", s("|A a", "s/A/b/gi"), "|b b")
    check("the I flag is exact", s("|A a", "s/a/b/gI"), "|A b")
    check("Hangul", s("|가나 가나", "s/가/다/g"), "|다나 다나")

    let (editor, vim, _) = vimEditor("|a a\na")
    vim.executeCommandLine(":", "%s/a/b/g")
    check("the count is reported", vim.message, "3곳을 바꿨습니다.")
    check("the highlight is gone after replacing", editor.highlighted ?? "none", "none")
    feed(editor, vim, "u")
    check(":s is one undo", editor.text as String, "a a\na")

    let (missing, notFound, _) = vimEditor("|a")
    notFound.executeCommandLine(":", "s/x/y/")
    check("nothing found is told", notFound.message, "찾을 수 없습니다: x")
    check("nothing found changes nothing", missing.text as String, "a")
    check("nothing found adds no undo step", !missing.canUndo)

    let (asking, confirm, _) = vimEditor("|a")
    confirm.executeCommandLine(":", "s/a/b/c")
    check("the c flag points to the find bar", confirm.message.contains("찾아 바꾸기"))
    check("the c flag changes nothing", asking.text as String, "a")

    let (last, lastSearch, _) = vimEditor("|one two")
    lastSearch.executeCommandLine("/", "two")
    lastSearch.executeCommandLine(":", "s//2/")
    check("an empty pattern uses the last search", last.text as String, "one 2")

    let (empty, nothing, _) = vimEditor("|a")
    nothing.executeCommandLine(":", "s//x/")
    check("an empty pattern without a search is told", !nothing.message.isEmpty && empty.text as String == "a")

    let (_, other, _) = vimEditor("|a")
    other.executeCommandLine(":", "foo")
    check("other commands are still unknown", other.message, "지원하지 않는 명령입니다: foo")

    // 구역만 보기 중에는 보이는 곳만 바꾼다.
    let (narrowed, _) = makeEditor("# A\nsame\n\n# |B\nsame\n\n# C\nsame")
    let spans = Outline.lineSpans(narrowed.text)
    narrowed.narrow(spans[3].start, spans[4].end)
    let host = FakeHost()
    let inRegion = VimMode(narrowed, host: host)
    inRegion.executeCommandLine(":", "%s/same/new/")
    narrowed.widen()
    check("a narrowed :%s only changes the region", narrowed.text as String, "# A\nsame\n\n# B\nnew\n\n# C\nsame")
}

func vimStates() {
    let (_, insert, _) = run("|a", "i")
    check("i enters insert", insert.modeLabel, "INSERT")
    insert.process(VimMode.escape)
    check("esc leaves insert", insert.modeLabel, "NORMAL")

    // y는 클립보드에도 쓰고, 지운 글은 클립보드를 덮어쓰지 않는다.
    var host = FakeHost()
    host.clipboard = "before"
    var (editor, vim, _) = run("|one\ntwo", "dd", host)
    check("delete leaves clipboard", host.clipboard ?? "", "before")
    feed(editor, vim, "p")
    check("delete then paste uses the deleted line", result(editor, vim), "two\n|one")
    feed(editor, vim, "yy")
    check("yank writes clipboard", host.clipboard ?? "", "one\n")

    // 다른 프로그램에서 복사한 글은 p가 가져온다.
    host = FakeHost()
    (editor, vim, _) = run("|ab", "yl", host)
    host.clipboard = "XYZ"
    feed(editor, vim, "p")
    check("paste picks up outside copy", result(editor, vim), "aXY|Zb")
    host.clipboard = "L1\r\n"
    feed(editor, vim, "p")
    check("outside copy ending in a newline pastes as a line", result(editor, vim), "aXYZb\n|L1")

    (editor, vim, _) = run("|abc\nd", "vl")
    check("visual selects under the cursor", editor.selectedText, "ab")
    check("visual mode label", vim.modeLabel, "VISUAL")
    feed(editor, vim, "V")
    check("line visual selects the line break too", editor.selectedText, "abc\n")
    check("line visual mode label", vim.modeLabel, "V-LINE")
    feed(editor, vim, "y")
    check("visual yank returns to normal", vim.modeLabel, "NORMAL")
    feed(editor, vim, "P")
    check("line visual yank pastes as a line", result(editor, vim), "|abc\nabc\nd")
    (editor, vim, _) = run("|abc", "vl")
    feed(editor, vim, "o")
    check("o swaps the selection ends", "\(vim.cursor)", "0")
    feed(editor, vim, "\u{1b}")
    check("esc collapses the selection", "\(editor.selectionLength)", "0")

    let (sectionEditor, needsHeading, _) = run("a|b", " sd")
    check("section commands need a heading", !needsHeading.message.isEmpty)
    _ = sectionEditor
    let (_, waiting, _) = run("# A|", " s")
    check("space s shows the section choices", waiting.pendingKeys, "SPC s")
    check("space s waits for a section key", waiting.waitingFor ?? "", "Space s")
    check("a section that cannot move says so", !run("# A|", " sj").1.message.isEmpty)
    (editor, vim, _) = run("|a", " ")
    check("space waits for the next key", vim.pendingKeys, "SPC")
    check("space waits for a leader key", vim.waitingFor ?? "", "Space")
    feed(editor, vim, "m")
    check("m keeps waiting", vim.pendingKeys, "SPC m")
    feed(editor, vim, "z")
    check("unknown key clears the wait", vim.pendingKeys, "")
    check("unknown key says so", vim.message.contains("SPC z"))
    check("unknown key changes nothing", result(editor, vim), "|a")

    (editor, vim, _) = run("# A\nx|\n\n# B", "vaR")
    check("vaR selects whole lines", vim.modeLabel, "V-LINE")
    check("vaR selects the section", editor.selectedText, "# A\nx\n\n")
}

func vimRobustness() {
    for keys in ["x", "X", "dd", "dw", "D", "p", "P", "j", "k", "h", "l", "w", "b", "e", "G", "gg", "$", "^", "0", "}", "{", "J", "~", "u", "yy", "vd", "Vd", "cc", ">>", "<<", "diw", "ci\"", "di(", "rX"] {
        let (editor, vim, _) = run("|", keys)
        check("empty document + \(keys)", editor.text.length <= 3 && vim.cursor <= editor.text.length)
    }

    // 마우스나 Cmd+A로 바뀐 선택을 따라간다.
    var (editor, vim, _) = vimEditor("|abc\ndef")
    editor.select(1, 2)
    vim.syncFromEditor()
    check("outside selection becomes visual", vim.modeLabel, "VISUAL")
    feed(editor, vim, "d")
    check("delete the outside selection", result(editor, vim), "|a\ndef")
    editor.select(1, 0)
    vim.syncFromEditor()
    check("a click past the last letter stays on it", result(editor, vim), "|a\ndef")

    // 실행 취소처럼 Vim 밖에서 글이 짧아져도 커서가 글 안으로 돌아온다.
    (editor, vim, _) = vimEditor("abcde|f")
    editor.load("ab")
    editor.select(1, 0)
    vim.syncFromEditor()
    check("cursor follows a shorter text", result(editor, vim), "a|b")
    editor.load("")
    vim.syncFromEditor()
    check("cursor follows an emptied text", result(editor, vim), "|")

    // 화면을 그릴 때마다 맞춰 보므로, 바뀐 것이 없으면 알리지 않아야 화면 갱신이 되풀이되지 않는다.
    for (input, label) in [("a|b\ncd", "caret"), ("«ab\ncd»", "selection"), ("«ab\n»cd", "selection with a line break"), ("«ab\r\n»cd", "selection with CRLF")] {
        let (synced, syncVim, _) = vimEditor(input)
        if input.contains("«") { synced.select(0, (input as NSString).range(of: "»").location - 1) }
        syncVim.syncFromEditor()
        var changes = 0
        syncVim.onChanged = { changes += 1 }
        syncVim.syncFromEditor()
        syncVim.syncFromEditor()
        check("nothing to report after syncing a \(label)", changes == 0, "\(changes) changes")
    }

    // 명령을 입력하는 동안 입력한 키를 보여 준다.
    let (_, pendingVim, _) = run("|a", "2d")
    check("pending keys", pendingVim.pendingKeys, "2d")
    pendingVim.process(VimMode.escape)
    check("esc clears pending keys", pendingVim.pendingKeys, "")

    // 제목 추가처럼 밖에서 실행한 명령 뒤 상태.
    (editor, vim, _) = vimEditor("|- a")
    Outline.addSibling(editor)
    vim.afterExternalEdit(enterInsert: true)
    check("adding an item from normal mode goes below and starts typing", vim.modeLabel, "INSERT")
    check("adding an item from normal mode keeps the line", marked(editor, editor.selectionStart), "- a\n- |")
}

func vimSearchWord() {
    let (_, counted, _) = run("|cat concat cat", "*")
    check("the count is shown", counted.message, "[2/2]")
    let (_, wrapped, _) = run("|cat concat cat", "*n")
    check("wrapping is told with the count", wrapped.message, "[1/2] 끝까지 찾아서 처음으로 돌아왔습니다.")

    // 찾은 글자 표시: Esc와 :noh로 지우고, n으로 다시 켠다.
    let (editor, vim, _) = vimEditor("|one two one")
    vim.executeCommandLine("/", "one")
    check("a search highlights", editor.highlighted ?? "none", "one")
    feed(editor, vim, "\u{1b}")
    check("Esc clears the highlight", editor.highlighted ?? "none", "none")
    feed(editor, vim, "n")
    check("n shows it again", editor.highlighted ?? "none", "one")
    vim.executeCommandLine(":", "noh")
    check(":noh clears the highlight", editor.highlighted ?? "none", "none")
    feed(editor, vim, "n")
    check("n after :noh shows it again", editor.highlighted ?? "none", "one")
    feed(editor, vim, "d")
    feed(editor, vim, "\u{1b}")
    check("Esc that only cancels a command keeps the highlight", editor.highlighted ?? "none", "one")
    feed(editor, vim, "v")
    feed(editor, vim, "\u{1b}")
    check("Esc that only leaves Visual keeps the highlight", editor.highlighted ?? "none", "one")

    // / 를 입력하는 동안.
    let (previewEditor, preview, _) = vimEditor("|one two")
    preview.previewSearch("two", forward: true)
    check("typing a search highlights", previewEditor.highlighted ?? "none", "two")
    check("typing a search does not move the cursor", preview.cursor == 0)
    preview.restoreSearch()
    check("cancelling a search removes the preview", previewEditor.highlighted ?? "none", "none")
    preview.executeCommandLine("/", "one")
    preview.previewSearch("two", forward: true)
    preview.restoreSearch()
    check("cancelling a search restores the last one", previewEditor.highlighted ?? "none", "one")
    preview.previewSearch("", forward: true)
    check("an empty preview shows the last search", previewEditor.highlighted ?? "none", "one")

    // 찾기 막대에서 찾은 글을 n이 이어받는다.
    let (usedEditor, used, _) = vimEditor("|a b a b")
    usedEditor.highlight(nil)
    used.useSearch("b", show: false)
    check("taking a search does not highlight by itself", usedEditor.highlighted ?? "none", "none")
    feed(usedEditor, used, "n")
    check("n continues a search from the find bar", result(usedEditor, used), "a |b a b")
    used.useSearch("a", show: true)
    check("the search can be shown right away", usedEditor.highlighted ?? "none", "a")
    used.useSearch("", show: false)
    feed(usedEditor, used, "n")
    check("an empty search is ignored", usedEditor.highlighted ?? "none", "a")
}

func vimMarksAndJumps() {
    let back = String(VimMode.ctrlO)
    check("a missing mark is told", run("|a", "`z").1.message, "마크가 없습니다: z")
    check("marks are letters", run("|a", "m1").1.message, "마크 이름은 a부터 z까지입니다.")
    check("setting a mark is told", run("|a", "mq").1.message, "마크 q")
    let (_, visual, _) = run("|a b c", "mbv$`b")
    check("a mark works in Visual", visual.cursor == 0 && visual.state == .visual)
    let (reopened, marks, _) = run("|a", "ma")
    reopened.load("new text")
    marks.reset()
    feed(reopened, marks, "`a")
    check("a new text has no old marks", marks.message, "마크가 없습니다: a")

    // 마크 목록.
    let (markEditor, markVim, markHost) = run("first\n|second", "mb" + "k" + "ma" + " sr")
    check("the marks list opens", markHost.pickTitle ?? "", "마크")
    check("the marks list has the lines", markHost.pickItems.map(\.label).joined(separator: "/"), "a  1: first/b  2: second")
    markHost.pickAccept?(markHost.pickItems[1])
    check("picking a mark goes there", result(markEditor, markVim), "first\n|second")
    let (_, noMarks, noMarksHost) = run("|a", " sr")
    check("an empty marks list is told", !noMarks.message.isEmpty && noMarksHost.pickTitle == nil)

    // 점프.
    check("nothing to go back to is told", run("|a", back).1.message, "더 갈 곳이 없습니다.")
    var (editor, vim, _) = vimEditor("|a\nb\nc")
    vim.executeCommandLine("/", "c")
    feed(editor, vim, back)
    check("a search can be undone with Ctrl+O", result(editor, vim), "|a\nb\nc")
    (editor, vim, _) = vimEditor("|a\nb\nc")
    vim.executeCommandLine(":", "3")
    feed(editor, vim, back)
    check("a line number can be undone with Ctrl+O", result(editor, vim), "|a\nb\nc")
    (editor, vim, _) = vimEditor("|a\nb\nc")
    vim.jumpTo(4)
    check("jumping from a list moves the cursor", result(editor, vim), "a\nb\n|c")
    feed(editor, vim, back)
    check("jumping from a list can be undone", result(editor, vim), "|a\nb\nc")

    // 점프 목록.
    let (jumpEditor, jumpVim, jumpHost) = run("|first\nsecond\nthird", "G" + " sJ")
    check("the jumps list opens", jumpHost.pickTitle ?? "", "점프 기록")
    check("the jumps list has the lines", jumpHost.pickItems.count == 1 && jumpHost.pickItems[0].label == "1: first")
    jumpHost.pickAccept?(jumpHost.pickItems[0])
    check("picking a jump goes there", result(jumpEditor, jumpVim), "|first\nsecond\nthird")
}

func vimLinks() {
    func followed(_ input: String, _ keys: String) -> FakeHost {
        run(input, keys).2
    }

    check("Enter follows a link", followed("see [|x](a.md) end", "\r").followedLinks.joined(separator: ","), "a.md")
    check("Enter on the address follows too", followed("see [x](a|.md) end", "\r").followedLinks.joined(separator: ","), "a.md")
    check("gx follows a link", followed("[|x](a.md)", "gx").followedLinks.joined(separator: ","), "a.md")
    check("gf follows a link", followed("[|x](a.md)", "gf").followedLinks.joined(separator: ","), "a.md")
    check("Enter follows a bare address", followed("|https://a.example", "\r").followedLinks.joined(separator: ","), "https://a.example")
    check("Enter off a link does not follow", followed("|see [x](a.md)", "\r").followedLinks.isEmpty)
    check("gx off a link is told", run("|plain", "gx").1.message, "커서가 링크 위에 있어야 합니다.")
    let refusing = FakeHost()
    refusing.linkProblem = "없습니다"
    check("a link that cannot be followed is told", run("[|x](a.md)", "\r", refusing).1.message, "없습니다")

    // 따라간 곳에서 Ctrl+O로 돌아온다.
    let (editor, vim, _) = vimEditor("[|x](a.md)\nb")
    feed(editor, vim, "\r")
    vim.jumpTo(11, record: false)
    feed(editor, vim, String(VimMode.ctrlO))
    check("Ctrl+O comes back from a link", result(editor, vim), "[|x](a.md)\nb")
}

func vimHostCommands() {
    func command(_ keys: String, _ expected: HostCommand) {
        check("\(show(keys)) runs \(expected)", run("|a", keys).2.commands.map { "\($0)" }.joined(separator: ","), "\(expected)")
    }

    command("  ", .findFile)
    command(" .", .findFile)
    command(" ff", .findFile)
    command(" fr", .recentFiles)
    command(" fS", .saveAs)
    command(" m.", .headings)
    command(" si", .headings)
    command(" msi", .headings)
    command(" ss", .searchLines)
    command(" sb", .searchLines)
    command(" /", .searchFolder)
    command(" sp", .searchFolder)
    command(" sR", .findReplace)
    command(" ,", .documents)
    command(" bb", .documents)
    command(" `", .otherDocument)
    command(" bn", .nextDocument)
    command(" b]", .nextDocument)
    command(" bp", .previousDocument)
    command(" b[", .previousDocument)
    command("]b", .nextDocument)
    command("[b", .previousDocument)
    command("L", .nextDocument)
    command("H", .previousDocument)
    command(" bd", .closeDocument)
    command(" bk", .closeDocument)
    command(" bN", .newDocument)
    command(" bO", .closeOtherDocuments)
    command(" bK", .closeAllDocuments)
    command(" no", .openNotesFolder)
    command(" nd", .openTodayNote)
    command(" nn", .newNote)
    command(" nt", .insertTemplate)
    command(" ll", .insertLink)
    command(" mll", .insertLink)
    command(" tz", .toggleZen)
    command(" uz", .toggleZen)
    command(" tZ", .toggleZenFullscreen)
    command(" tl", .toggleLineNumbers)
    command(" tr", .toggleRelativeLineNumbers)
    command(" ti", .toggleImages)
    command(" tc", .pickTheme)
    command(" qq", .quit)

    // SPC p는 Doom Emacs의 프로젝트 명령 자리라 비워 둔다.
    let (_, noPreview, notToggled) = run("|a", " p")
    check("SPC p is left empty", noPreview.message, "없는 명령입니다: SPC p")
    check("SPC p runs nothing", notToggled.commands.isEmpty)

    // zt zz zb는 화면만 굴리고 커서는 그대로다. 화면이 없는 여기서는 커서만 보고, 화면 위치는 Windows의 tests/logic이 본다.
    let screenLines = "|" + (1...20).map { "  line \($0)" }.joined(separator: "\n")
    func lineAfter(_ keys: String, _ number: Int) -> String {
        let (editor, vim, _) = run(screenLines, keys)
        return marked(editor, vim.cursor).components(separatedBy: "\n")[number - 1]
    }
    check("zt leaves the cursor where it is", lineAfter("5G4lzt", 5), "  line| 5")
    check("zz and zb leave the cursor too", lineAfter("5G4lzzzb", 5), "  line| 5")
    check("a count goes to that line and keeps the column", lineAfter("5G4l10zt", 10), "  line| 10")
    check("z Enter goes to the first letter", lineAfter("5G4lz\r", 5), "  |line 5")
    check("z. and z- go to the first letter", lineAfter("5G4lz.", 5) + lineAfter("5G4lz-", 5), "  |line 5  |line 5")

    // Doom Emacs에서 SPC .과 SPC m .은 다른 명령이다. 앞선 키가 남지 않는다.
    check("SPC m . does not change SPC .", run("|a", " m. .").2.commands.map { "\($0)" }.joined(separator: ","), "headings,findFile")
    check("SPC m f f does not change SPC .", run("|a", " mff .").2.commands.map { "\($0)" }.joined(separator: ","), "findFile,findFile")
    check("SPC f s saves", run("|a", " fs").2.saves == 1)
    check("an unknown key is told", run("|a", " fq").1.message, "없는 명령입니다: SPC f q")
    check("an unknown document key is told", run("|a", " bq").1.message, "없는 명령입니다: SPC b q")

    func ex(_ command: String, _ host: FakeHost = FakeHost()) -> FakeHost {
        let (_, vim, _) = vimEditor("|a", host)
        vim.executeCommandLine(":", command)
        return host
    }
    check(":wa saves all", ex("wa").saveAlls == 1)
    check(":qa closes all without discarding", ex("qa").closeAlls.map { "\($0)" }.joined(separator: ","), "false")
    check(":qa! closes all discarding", ex("qa!").closeAlls.map { "\($0)" }.joined(separator: ","), "true")
    let wqa = ex("wqa")
    check(":wqa saves and closes", wqa.saveAlls == 1 && wqa.closeAlls.count == 1)
    let cancelled = FakeHost()
    cancelled.saveAllResult = false
    check(":wqa stays open if a save was cancelled", ex("wqa", cancelled).closeAlls.isEmpty)
    check(":bn", ex("bn").commands.map { "\($0)" }.joined(separator: ","), "nextDocument")
    check(":bp", ex("bp").commands.map { "\($0)" }.joined(separator: ","), "previousDocument")
    check(":bd", ex("bd").commands.map { "\($0)" }.joined(separator: ","), "closeDocument")
    check(":bd!", ex("bd!").commands.map { "\($0)" }.joined(separator: ","), "discardDocument")
    check(":ls", ex("ls").commands.map { "\($0)" }.joined(separator: ","), "documents")
    check(":enew", ex("enew").commands.map { "\($0)" }.joined(separator: ","), "newDocument")
    check(":e opens a path", ex("e notes/a b.md").openedPaths.joined(separator: ","), "notes/a b.md")
    check(":edit opens a path", ex("edit a.md").openedPaths.joined(separator: ","), "a.md")
    let refusing = FakeHost()
    refusing.closeAllProblem = "저장하세요"
    let (_, refused, _) = vimEditor("|a", refusing)
    refused.executeCommandLine(":", "qa")
    check(":qa says why it stayed", refused.message, "저장하세요")

    // 문서를 바꾸면 하던 명령과 Visual이 끝나고, 그 문서의 커서로 간다.
    let (editor, vim, _) = vimEditor("|abc")
    feed(editor, vim, "v")
    let other = DocumentState(store: MemoryStore("xyz"))
    other.caret = 2
    let first = editor.current
    editor.switchTo(other)
    vim.afterDocumentSwitch()
    check("a document switch ends Visual", vim.state == .normal)
    check("a document switch uses that document's caret", vim.cursor == 2)
    editor.switchTo(first)
    vim.afterDocumentSwitch()

    let checkbox = "- [ ] a\n- b" as NSString
    check("a checkbox line is seen", Outline.isCheckboxLine(checkbox, 0))
    check("a plain item is not a checkbox", !Outline.isCheckboxLine(checkbox, 1))
    check("a checkbox in a code block is not one", !Outline.isCheckboxLine("```\n- [ ] a\n```", 1))
}

func runVimChecks() {
    vimSearch()
    vimCommandLine()
    vimSubstitute()
    vimStates()
    vimRobustness()
    vimSearchWord()
    vimMarksAndJumps()
    vimLinks()
    vimHostCommands()
}

// 편집 칸(Vim의 창). tests/logic/Program.cs의 PaneVimKeys를 옮겼다.
func paneVimKeys() {
    func calls(_ keys: String, _ host: FakeHost = FakeHost()) -> String {
        run("|a", keys, host).2.paneCalls.joined(separator: ",")
    }
    let ctrlW = String(VimMode.ctrlW)
    check("Ctrl+W v splits side by side", calls(ctrlW + "v"), "vsplit")
    check("Ctrl+W s splits top and bottom", calls(ctrlW + "s"), "split")
    check("Space w v is Doom's split", calls(" wv"), "vsplit")
    check("Ctrl+W l moves to the pane on the right", calls(ctrlW + "l"), "focus l")
    check("Ctrl+W w moves to the next pane", calls(ctrlW + "w"), "focus w")
    check("Ctrl+W = evens the panes", calls(ctrlW + "="), "equalize")

    // Ctrl+h j k l은 Ctrl+W 없이 바로 옮긴다.
    let twoPanes = FakeHost()
    twoPanes.panes = 2
    check("Ctrl+H moves to the pane on the left", calls(String(VimMode.ctrlH), twoPanes), "focus h")
    check("Ctrl+J moves to the pane below", calls(String(VimMode.ctrlJ)), "focus j")
    check("Ctrl+K moves to the pane above", calls(String(VimMode.ctrlK)), "focus k")
    check("Ctrl+L moves to the pane on the right", calls(String(VimMode.ctrlL)), "focus l")
    check("a count before Ctrl+L is dropped", calls("3" + String(VimMode.ctrlL) + "x"), "focus l")

    // 맨 왼쪽 칸에서 Ctrl+W h는 사이드바로 간다.
    let two = FakeHost()
    two.panes = 2
    var host = run("|a", ctrlW + "h", two).2
    check("Ctrl+W h tries a pane first", host.paneCalls.joined(separator: ","), "focus h")
    check("Ctrl+W h with a pane on the left stays out of the sidebar", host.sidebarFocuses == 0)
    host = run("|a", ctrlW + "h").2
    check("Ctrl+W h from the leftmost pane tries the sidebar", host.sidebarFocuses == 1)
    host = run("|a", String(VimMode.ctrlH)).2
    check("Ctrl+H from the leftmost pane tries the sidebar", host.sidebarFocuses == 1)

    // 칸을 나누었으면 :q와 Ctrl+W q는 저장하지 않은 문서가 있어도 칸만 닫는다(closeWindow가 칸을 닫는다).
    let split = FakeHost()
    split.panes = 2
    split.dirty = true
    _ = run("|a", ctrlW + "q", split)
    check("Ctrl+W q in a split closes it", split.closed)
    let single = FakeHost()
    single.dirty = true
    var vim = run("|a", ctrlW + "q", single).1
    check("Ctrl+W q on the last pane keeps unsaved text", !single.closed)
    check("Ctrl+W q on the last pane says why", vim.message.contains(":q!"), vim.message)

    vim = run("|a", ctrlW + "c").1
    check("Ctrl+W c keeps the last pane", !vim.message.isEmpty, vim.message)
    let three = FakeHost()
    three.panes = 3
    let only = run("|a", ctrlW + "o", three)
    check("Ctrl+W o keeps only this pane", only.2.panes == 1)
    check("Ctrl+W o says nothing when it worked", only.1.message, "")
    let other = FakeHost()
    other.panes = 2
    check("Space w d closes the pane like Doom", calls(" wd", other), "close")
    check("Ctrl+W d is not a pane command", run("|a", ctrlW + "d").1.message, "없는 명령입니다: Ctrl+W d")

    for (command, expected) in [("vs", "vsplit"), ("vsplit notes.md", "vsplit notes.md"), ("sp", "split"), ("split  a b.md ", "split a b.md"), ("close", "close"), ("only", "only")] {
        let commandHost = FakeHost()
        let (_, commandVim, _) = vimEditor("|a", commandHost)
        commandVim.executeCommandLine(":", command)
        check(":\(command) runs the pane command", commandHost.paneCalls.joined(separator: ","), expected)
    }
    let newHost = FakeHost()
    let (_, newVim, _) = vimEditor("|a", newHost)
    newVim.executeCommandLine(":", "vnew")
    check(":vnew splits and opens a new document", newHost.paneCalls.joined(separator: ",") + "|" + newHost.commands.map { "\($0)" }.joined(separator: ","), "vsplit|newDocument")
}
