import Foundation
import MdPadCore

// tests/logic/Program.cs의 DocumentModel, DocumentSwitching을 옮겼다.

final class Name {
    let value: String
    init(_ value: String) { self.value = value }
}

func documentModel() {
    let list = DocumentList<Name>()
    let (a, b, c) = (Name("a"), Name("b"), Name("c"))
    func names(_ items: [Name]) -> String { items.map(\.value).joined(separator: ",") }

    check("no current document at first", list.current == nil)
    check("nothing to go to at first", list.next(1) == nil && list.other == nil)
    list.add(a)
    list.use(a)
    check("one document has no next", list.next(1) == nil)
    check("one document has no other", list.other == nil)
    list.add(b)
    check("a new document goes after the current one", names(list.items), "a,b")
    list.add(c)
    check("another one too", names(list.items), "a,c,b")
    check("next", list.next(1)?.value ?? "", "c")
    check("previous wraps", list.next(-1)?.value ?? "", "b")
    check("an unseen document is still another document", list.other?.value ?? "", "c")
    list.use(b)
    check("next wraps", list.next(1)?.value ?? "", "a")
    check("other is the one seen just before", list.other?.value ?? "", "a")
    list.use(c)
    check("recent order ends with the current one", names(list.byRecentUse()), "b,a,c")
    list.use(a)
    check("recent order follows use", names(list.byRecentUse()), "c,b,a")
    list.remove(a)
    check("removing the current one leaves no current", list.current == nil)
    check("removing takes it off the list", names(list.items), "c,b")

    let store = MemoryStore("")
    let document = OpenDocument(DocumentState(store: store))
    check("a new document is blank", document.isBlank)
    check("a new document is clean", !document.isDirty)
    check("a new document has the untitled name", document.name, "제목 없음")
    store.replace(NSRange(location: 0, length: 0), with: "x")
    check("text makes it dirty", document.isDirty)
    check("text makes it not blank", !document.isBlank)
    document.savedText = "x"
    check("matching the saved text makes it clean", !document.isDirty)
    document.path = URL(fileURLWithPath: "/notes/today.md")
    check("the name comes from the path", document.name, "today.md")
    let withPath = OpenDocument(DocumentState(store: MemoryStore("")))
    withPath.path = URL(fileURLWithPath: "/a.md")
    check("a document with a path is not blank", !withPath.isBlank)
    check("inside its folder", document.isInside("/notes"))
    check("inside itself", document.isInside("/notes/today.md"))
    check("a similar folder name is not its folder", !document.isInside("/note"))

    // 저장한 파일은 줄바꿈을 맞춰 쓰므로, 편집기의 글에 줄바꿈이 섞였어도 같은 글로 본다(Git 동기화가 다시 읽지 않는다).
    document.savedText = "a\r\nb\nc"
    check("the file gets LF", document.fileContent(document.savedText) == "a\nb\nc")
    check("a saved file with mixed newlines in the editor is the same", document.isSavedAs("a\nb\nc"))
    check("a changed file is not", !document.isSavedAs("a\nb\nd"))
    document.newline = "\r\n"
    check("a CRLF file gets CRLF", document.fileContent(document.savedText) == "a\r\nb\r\nc")
    check("a CRLF file read back is the same", document.isSavedAs("a\r\nb\r\nc"))
    document.newline = "\n"

    // 명령이 넣는 줄바꿈은 문서를 따른다. CRLF가 LF 글에 섞이면 저장한 파일과 글이 달라진다.
    let host = FakeHost()
    let (editor, vim, _) = run("|a\nb", "yyp", host)
    host.clipboard = "c1\r\nc2\r\n"
    feed(editor, vim, "P")
    feed(editor, vim, "ox")
    feed(editor, vim, String(VimMode.escape))
    feed(editor, vim, "Ox")
    check("an LF document gets no CRLF from p, P, o, O", !(editor.text as String).contains("\r"))
    let crlf = run("|a\r\nb", "yypox").0
    check("a CRLF document keeps CRLF", !(crlf.text as String).replacingOccurrences(of: "\r\n", with: "").contains("\n"))
}

func documentSwitching() {
    let (editor, _) = makeEditor("# A\na\n\n# |B\nb\n")
    let first = editor.current
    let firstText = editor.text as String
    let second = DocumentState(store: MemoryStore("second text"))
    var narrowEvents = 0
    editor.onVisibilityChanged = { narrowEvents += 1 }

    // 실행 취소는 문서마다 따로다.
    editor.replace(0, 0, "x")
    editor.select(6)
    narrowEvents = 0
    editor.switchTo(second)
    check("the other document is shown", editor.text as String, "second text")
    check("the other document has its own undo", !editor.canUndo)
    check("the other document starts at its own caret", editor.selectionStart == 0)
    check("switching tells the title to update", narrowEvents == 1, "\(narrowEvents)")
    editor.replace(0, 0, "y")
    check("editing the other document", editor.text as String, "ysecond text")
    editor.switchTo(first)
    check("the first text is back", editor.text as String, "x" + firstText)
    check("the caret is back", editor.selectionStart == 6)
    check("undo is still there", editor.canUndo)
    _ = editor.undo()
    check("undo works on the right document", editor.text as String, firstText)
    check("the other document did not change", second.store.text as String, "ysecond text")
    editor.switchTo(second)
    _ = editor.undo()
    check("the other document keeps its own undo", editor.text as String, "second text")

    // 접힘.
    editor.switchTo(first)
    editor.folds.close(0)
    let folded = shown(editor)
    check("folded before switching", folded, "# A...\n# B\nb\n")
    editor.switchTo(second)
    check("folds do not leak into the other document", editor.folds.closed.isEmpty)
    editor.switchTo(first)
    check("folds come back", shown(editor), folded)
    editor.folds.openAll()

    // 구역만 보기.
    let spans = Outline.lineSpans(editor.text)
    editor.narrow(spans[3].start, spans[4].end)
    let narrowed = editor.text as String
    check("narrowed before switching", editor.isNarrowed)
    editor.select(2)
    editor.switchTo(second)
    check("narrowing does not leak", !editor.isNarrowed)
    check("the other document is whole", editor.text as String, "second text")
    check("the base is back to the start", editor.base == 0)
    editor.switchTo(first)
    check("narrowing comes back", editor.isNarrowed)
    check("the narrowed text comes back", editor.text as String, narrowed)
    check("the narrowed caret comes back", editor.selectionStart == 2)
    editor.widen()
    check("widening still works", editor.text as String, firstText)

    // 마크는 문서마다 따로다.
    let host = FakeHost()
    host.editor = editor
    let vim = VimMode(editor, host: host)
    editor.select(0)
    vim.afterDocumentSwitch()
    feed(editor, vim, "ma")
    editor.switchTo(second)
    vim.afterDocumentSwitch()
    feed(editor, vim, "`a")
    check("marks belong to one document", vim.message, "마크가 없습니다: a")

    // 문서를 넘나드는 Ctrl+O.
    editor.switchTo(first)
    vim.afterDocumentSwitch()
    vim.recordJump()
    editor.switchTo(second)
    vim.afterDocumentSwitch()
    feed(editor, vim, String(VimMode.ctrlO))
    check("Ctrl+O goes back to the other document", host.switchedTo.last === first)
    check("Ctrl+O shows that document", editor.current === first)
    feed(editor, vim, String(VimMode.ctrlI))
    check("Ctrl+I comes forward again", editor.current === second)

    // 찾은 글자 표시는 문서를 넘어가도 남는다.
    editor.highlight("text")
    editor.switchTo(first)
    check("the search stays highlighted in the next document", editor.highlighted ?? "none", "text")
    editor.highlight(nil)
}

// 커서가 움직일 때마다 접힘을 펴 보므로, 편 것이 없으면 화면을 다시 그리게 하지 않는다.
// 그리면 키마다 문서 전체를 다시 배치해 큰 문서에서 j, k가 밀린다.
func revealOnlyRedrawsWhenItOpens() {
    let (editor, _) = makeEditor("# |A\na\n\n# B\nb\n")
    let vim = VimMode(editor, host: FakeHost())
    editor.folds.toggle(0)
    var redraws = 0
    editor.onVisibilityChanged = { redraws += 1 }
    editor.folds.reveal(0)
    check("revealing a visible place does not redraw", redraws == 0, "\(redraws)")
    vim.process("j")
    vim.process("k")
    check("j and k over a fold do not redraw", redraws == 0, "\(redraws)")
    editor.folds.reveal(5)
    check("revealing a hidden place redraws once", redraws == 1, "\(redraws)")
    check("revealing opens the fold", editor.folds.closed.isEmpty)
}

func runDocumentChecks() {
    documentModel()
    documentSwitching()
    revealOnlyRedrawsWhenItOpens()
}
