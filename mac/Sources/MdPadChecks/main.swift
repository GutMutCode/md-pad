import Foundation
import MdPadCore

// spec/cases의 사례를 창 없이 실행한다. 실패가 있으면 종료 코드 1로 끝난다.
struct Step: Decodable {
    var keys: String?
    var search: String?
    var shown: String?
    var whole: String?
    var text: String?
    var caret: String?
    var narrowed: Bool?
    var hasMessage: Bool?
}

struct Case: Decodable {
    var name: String
    var input: String
    var steps: [Step]
}

// 앱 대신 Vim의 부탁을 받아 적는다.
final class FakeHost: VimHost {
    var dirty = false
    var saveResult = true
    var saves = 0
    var closed = false
    var discarded = false
    var prompt: Character?
    var clipboard: String?
    var clipboardWrites = 0
    var sidebarToggles = 0
    var sidebarOpen = false
    var sidebarFocuses = 0
    var commands: [HostCommand] = []
    var followedLinks: [String] = []
    var linkProblem: String?
    var openedPaths: [String] = []
    var switchedTo: [DocumentState] = []
    var pickTitle: String?
    var pickItems: [PickerItem] = []
    var pickAccept: ((PickerItem) -> Void)?
    var saveAllResult = true
    var saveAlls = 0
    var closeAllProblem: String?
    var closeAlls: [Bool] = []
    weak var editor: EditorBuffer?

    var isDirty: Bool { dirty }
    func save() -> Bool { saves += 1; return saveResult }
    func closeWindow(discardChanges: Bool) { closed = true; discarded = discardChanges }
    func openCommandLine(_ prompt: Character) { self.prompt = prompt }
    func readClipboard() -> String? { clipboard }
    func writeClipboard(_ text: String) { clipboard = text; clipboardWrites += 1 }
    func toggleSidebar() { sidebarToggles += 1 }
    func focusSidebar() -> Bool { sidebarFocuses += 1; return sidebarOpen }
    func run(_ command: HostCommand) { commands.append(command) }
    var lineNumberSets: [(number: Bool?, relative: Bool?)] = []
    func setLineNumbers(number: Bool?, relative: Bool?) { lineNumberSets.append((number, relative)) }

    // 칸 명령은 차례대로 적어 둔다. panes는 지금 칸의 수다.
    var panes = 1
    var paneCalls: [String] = []
    var isSplit: Bool { panes > 1 }

    func splitPane(sideBySide: Bool, path: String?) -> String? {
        paneCalls.append((sideBySide ? "vsplit" : "split") + (path.map { " " + $0 } ?? ""))
        panes += 1
        return nil
    }

    func focusPane(_ direction: Character) -> Bool {
        paneCalls.append("focus \(direction)")
        return panes > 1
    }

    func closePane() -> Bool {
        paneCalls.append("close")
        guard panes > 1 else { return false }
        panes -= 1
        return true
    }

    func onlyPane() -> Bool {
        paneCalls.append("only")
        let closed = panes > 1
        panes = 1
        return closed
    }

    func equalizePanes() { paneCalls.append("equalize") }
    func followLink(_ target: String) -> String? { followedLinks.append(target); return linkProblem }
    func openPath(_ path: String) -> String? { openedPaths.append(path); return nil }
    func switchTo(_ document: DocumentState) { switchedTo.append(document); editor?.switchTo(document) }
    func pick(_ title: String, _ items: [PickerItem], _ accept: @escaping (PickerItem) -> Void) { pickTitle = title; pickItems = items; pickAccept = accept }
    func saveAll() -> Bool { saveAlls += 1; return saveAllResult }
    func closeAll(discardChanges: Bool) -> String? { closeAlls.append(discardChanges); return closeAllProblem }
}

var passed = 0
var failed = 0

// 줄바꿈은 \n으로 비교한다.
func check(_ name: String, _ actual: String, _ expected: String) {
    let actual = actual.replacingOccurrences(of: "\r\n", with: "\n")
    if actual == expected {
        passed += 1
    } else {
        failed += 1
        print("FAIL \(name)\n  expected: \(show(expected))\n  actual:   \(show(actual))")
    }
}

func show(_ text: String) -> String {
    text.replacingOccurrences(of: "\n", with: "\\n").replacingOccurrences(of: "\u{1b}", with: "<Esc>")
}

func shown(_ editor: EditorBuffer) -> String {
    let closed = editor.folds.closed
    let outer = closed.filter { fold in
        !closed.contains { $0 != fold && $0.start <= fold.start && fold.end <= $0.end }
    }
    var text = editor.text as String as NSString
    for fold in outer.sorted(by: { $0.start > $1.start }) {
        text = text.replacingCharacters(in: NSRange(location: fold.start, length: fold.end - fold.start), with: "...") as NSString
    }
    return text as String
}

func feed(_ keys: String, _ editor: EditorBuffer, _ vim: VimMode) {
    for c in keys {
        if vim.state == .insert && c != VimMode.escape {
            let at = editor.selectionStart
            let typed = String(c)
            editor.replace(at, 0, typed)
            editor.select(at + (typed as NSString).length)
        } else {
            vim.process(c)
        }
    }
}

func run(_ item: Case) {
    let caret = (item.input as NSString).range(of: "|")
    let store = MemoryStore(item.input.replacingOccurrences(of: "|", with: ""))
    let editor = EditorBuffer(store: store)
    let host = FakeHost()
    host.editor = editor
    editor.select(caret.location == NSNotFound ? 0 : caret.location)
    let vim = VimMode(editor, host: host)

    for (n, step) in item.steps.enumerated() {
        let name = "\(item.name) #\(n + 1)"
        if let keys = step.keys { feed(keys, editor, vim) }
        if let query = step.search { vim.executeCommandLine("/", query) }
        if let expected = step.shown { check("\(name) shown", shown(editor), expected) }
        if let expected = step.whole { check("\(name) whole", store.text as String, expected) }
        if let expected = step.text { check("\(name) text", editor.text as String, expected) }
        if let expected = step.caret {
            let marked = editor.text.replacingCharacters(in: NSRange(location: vim.cursor, length: 0), with: "|")
            check("\(name) caret", marked, expected)
        }
        if let expected = step.narrowed { check("\(name) narrowed", String(editor.isNarrowed), String(expected)) }
        if let expected = step.hasMessage { check("\(name) message", String(!vim.message.isEmpty), String(expected)) }
    }
}

// 함수 하나의 입력과 결과. 결과의 null은 "없음"이다.
func call(_ function: String, _ args: [Any]) -> Any? {
    let text = args.first as? String ?? ""
    switch function {
    case "linkAt": return Links.at(text, args[1] as! Int)
    case "isWebAddress": return Links.isWebAddress(text)
    case "looksLikeWebAddress": return Links.looksLikeWebAddress(text)
    case "splitTarget":
        let split = Links.splitTarget(text)
        return [split.path, split.anchor.map { $0 as Any } ?? NSNull()]
    case "slug": return Links.slug(text)
    case "headingText": return Links.headingText(text)
    case "findAll": return TextSearch.findAll(text as NSString, args[1] as! String, wholeWord: args[2] as! Bool)
    case "pendingClosers": return AutoPairs.pendingClosers(text, args[1] as! String)
    case "previewJump":
        let at = PreviewJump.caret(text, line: args[1] as! Int, end: args[2] as! Int, before: args[3] as! String, after: args[4] as! String)
        return (text as NSString).replacingCharacters(in: NSRange(location: at, length: 0), with: "|")
    case "sidebarIndent":
        let n = args.map { ($0 as? NSNumber)?.doubleValue ?? 0 }
        let fit = SidebarRow.indent(depth: Int(n[0]), step: n[1], textWidth: n[2], room: n[3], selected: args[4] as! Bool, ellipsis: n[5])
        return [Int(fit.indent.rounded()), fit.elided]
    case "rangeMerge", "rangeContains", "rangeCovers":
        let spans = (args[0] as! [[Int]]).map { (start: $0[0], end: $0[1]) }
        let set = RangeSet(spans)
        if function == "rangeMerge" { return set.ranges.map { [$0.start, $0.end] } }
        if function == "rangeContains" { return set.contains(args[1] as! Int) }
        return set.covers(args[1] as! Int, args[2] as! Int)
    case "searchNext":
        let found = TextSearch.next(text as NSString, args[1] as! String, from: args[2] as! Int, forward: args[3] as! Bool)
        return [found.index, found.wrapped]
    default:
        print("모르는 함수: \(function)")
        return nil
    }
}

func encoded(_ value: Any?) -> String {
    let data = try! JSONSerialization.data(withJSONObject: [value ?? NSNull()])
    return String(data: data, encoding: .utf8)!
}

// 편집기의 색 칠하기. "종류:칠한 글"을 칠하는 차례대로 비교한다.
func runHighlight(_ file: URL) throws {
    let items = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as! [[String: Any]]
    for item in items {
        let text = item["text"] as! String as NSString
        let actual = MarkdownHighlight.spans(text).map { "\($0.kind.rawValue):\(text.substring(with: $0.range))" }
        check("색 칠하기: \(item["name"] as! String)", actual.joined(separator: " | "), (item["expected"] as! [String]).joined(separator: " | "))
    }
}

func runFunctions(_ file: URL) throws {
    let items = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as! [[String: Any]]
    for item in items {
        let actual = call(item["function"] as! String, item["args"] as! [Any])
        check(item["name"] as! String, encoded(actual), encoded(item["expect"]))
    }
}

// 파일을 찾는 링크는 실제 폴더가 있어야 하므로 여기서 확인한다.
func checkResolve() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("mdpad-links-\(UUID().uuidString)")
    let docs = root.appendingPathComponent("docs")
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: docs.appendingPathComponent("sub"), withIntermediateDirectories: true)
    for path in ["a.md", "docs/one.md", "docs/sub/two.md"] {
        try Data().write(to: root.appendingPathComponent(path))
    }

    func resolve(_ path: String) -> String {
        guard let file = Links.resolveFile(path, documentFolder: docs, projectRoot: root) else { return "none" }
        return String(file.path.dropFirst(root.standardizedFileURL.path.count + 1))
    }
    check("문서 옆의 파일", resolve("one.md"), "docs/one.md")
    check("하위 폴더", resolve("sub/two.md"), "docs/sub/two.md")
    check("위 폴더", resolve("../a.md"), "a.md")
    check("프로젝트 폴더 기준", resolve("/a.md"), "a.md")
    check("확장자 생략", resolve("one"), "docs/one.md")
    check("없는 파일", resolve("missing.md"), "none")
    check("문서 옆의 주소", Links.address(for: docs.appendingPathComponent("one.md"), documentFolder: docs), "one.md")
    check("위 폴더의 주소", Links.address(for: root.appendingPathComponent("a.md"), documentFolder: docs), "../a.md")
    check("공백이 있는 주소", Links.address(for: docs.appendingPathComponent("my note.md"), documentFolder: docs), "my%20note.md")
}

// 표처럼 글에 | 가 있으면 빈 « » 로 커서를 표시하고, « » 사이의 글은 선택이다.
func makeEditor(_ marked: String) -> (EditorBuffer, MemoryStore) {
    let text = marked as NSString
    let open = text.range(of: "«")
    let plain = open.location != NSNotFound
        ? marked.replacingOccurrences(of: "«", with: "").replacingOccurrences(of: "»", with: "")
        : marked.replacingOccurrences(of: "|", with: "")
    let store = MemoryStore(plain)
    let editor = EditorBuffer(store: store)
    if open.location != NSNotFound {
        editor.select(open.location, text.range(of: "»").location - 1 - open.location)
    } else {
        editor.select(max(text.range(of: "|").location, 0))
    }
    return (editor, store)
}

func marked(_ editor: EditorBuffer, _ caret: Int) -> String {
    editor.text.replacingCharacters(in: NSRange(location: caret, length: 0), with: "|")
}

// 구조 편집 명령. 돌려주는 값이 없는 명령은 nil이다.
func command(_ name: String, _ args: [Any], _ editor: EditorBuffer) -> Bool? {
    func int(_ i: Int) -> Int { args[i] as! Int }
    switch name {
    case "addHeading": Outline.addHeading(editor)
    case "addSibling": Outline.addSibling(editor)
    case "addAbove": Outline.addAbove(editor)
    case "addSubheading": Outline.addSubheading(editor)
    case "addCheckboxItem": Outline.addCheckboxItem(editor)
    case "toggleCheckbox": return Outline.toggleCheckbox(editor)
    case "toggleListItem": return Outline.toggleListItem(editor)
    case "toggleHeading": return Outline.toggleHeading(editor)
    case "move": return Outline.move(editor, int(0))
    case "moveLines": return Outline.moveLines(editor, int(0))
    case "changeLevel": return Outline.changeLevel(editor, int(0), withChildren: args[1] as! Bool)
    case "shiftLines": return Outline.shiftLines(editor, int(0), int(1), int(2))
    case "bold": Emphasis.apply(editor, Emphasis.bold)
    case "italic": Emphasis.apply(editor, Emphasis.italic)
    default: print("모르는 명령: \(name)")
    }
    return nil
}

// 짝 글자 사례. 글자를 차례로 친다. \b는 Backspace다. 짝 글자 규칙이 고치지 않는 글자는 평소처럼 넣고 지운다.
func runTyping(_ file: URL) throws {
    let items = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as! [[String: Any]]
    for item in items {
        let (editor, _) = makeEditor(item["input"] as! String)
        for c in (item["typed"] as! String).utf16 {
            let start = editor.selectionStart
            let length = editor.selectionLength
            let edit = c == 8
                ? AutoPairs.backspace(editor.text, start, length)
                : AutoPairs.type(editor.text, start, length, c)
            if let edit {
                editor.replace(edit.start, edit.length, edit.text)
                editor.select(edit.caret, edit.selected)
            } else if c == 8 {
                let from = length > 0 ? start : max(start - 1, 0)
                editor.replace(from, length > 0 ? length : start - from, "")
                editor.select(from)
            } else {
                editor.replace(start, length, String(utf16CodeUnits: [c], count: 1))
                editor.select(start + 1)
            }
        }

        let start = editor.selectionStart
        let length = editor.selectionLength
        var result = marked(editor, start)
        if length > 0 {
            let selection = NSMutableString(string: editor.text as String)
            selection.insert("»", at: start + length)
            selection.insert("«", at: start)
            result = selection as String
        }
        check("pairs: \(item["name"] as! String)", result, item["expected"] as! String)
    }
}

func runCommands(_ file: URL) throws {
    let items = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as! [[String: Any]]
    for item in items {
        let name = item["name"] as! String
        let (editor, store) = makeEditor(item["input"] as! String)
        let original = store.text as String
        let selection = store.selection
        let result = command(item["command"] as! String, item["args"] as? [Any] ?? [], editor)

        if let returns = item["returns"] as? Bool {
            check("\(name) 돌려주는 값", String(describing: result), String(describing: Optional(returns)))
            continue
        }
        if item["refused"] as? Bool == true {
            check("\(name) 거부", String(describing: result), "Optional(false)")
            check("\(name) 글은 그대로", store.text as String, original)
            continue
        }
        check(name, marked(editor, editor.selectionStart), item["expected"] as! String)
        // 실행 취소 한 번으로 글과 선택이 돌아온다.
        if store.text as String != original {
            _ = editor.undo()
            check("\(name) 실행 취소", store.text as String, original)
            check("\(name) 실행 취소 뒤의 선택", "\(store.selection)", "\(selection)")
        }
    }
}

let spec = CommandLine.arguments.count > 1
    ? URL(fileURLWithPath: CommandLine.arguments[1])
    : URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../spec").standardized

func jsonFiles(_ folder: String) throws -> [URL] {
    try FileManager.default.contentsOfDirectory(at: spec.appendingPathComponent(folder), includingPropertiesForKeys: nil)
        .filter { $0.pathExtension == "json" }
        .sorted { $0.path < $1.path }
}

let caseFiles = try jsonFiles("cases")
if caseFiles.isEmpty {
    print("사례 파일이 없습니다: \(spec.path)")
    exit(1)
}
for file in caseFiles {
    for item in try JSONDecoder().decode([Case].self, from: Data(contentsOf: file)) { run(item) }
}
for file in try jsonFiles("functions") { try runFunctions(file) }
for file in try jsonFiles("commands") { try runCommands(file) }
for file in try jsonFiles("typing") { try runTyping(file) }
try checkResolve()
runVimChecks()
paneVimKeys()
runFinderChecks()
runDocumentChecks()
runSidebarChecks()
recovery()
runKeyGuideChecks()
runNotesFolderChecks()
runLineNumberChecks()
runMarkupChecks()
runImageChecks()
gitSyncChecks()
gitSetupChecks()
foldMemoryChecks()
templateChecks()
bridgeChecks()
mcpChecks()
runWritingChecks()
try sessionChecks()
for file in try jsonFiles("highlight") { try runHighlight(file) }
themeChecks(spec.appendingPathComponent("themes"))
sidebarIconChecks(spec.appendingPathComponent("themes"))
print("\(passed) passed, \(failed) failed")
exit(failed == 0 ? 0 : 1)
