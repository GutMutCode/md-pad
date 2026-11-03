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

var passed = 0
var failed = 0

func check(_ name: String, _ actual: String, _ expected: String) {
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
    let vim = VimMode(editor)
    editor.select(caret.location == NSNotFound ? 0 : caret.location)

    for (n, step) in item.steps.enumerated() {
        let name = "\(item.name) #\(n + 1)"
        if let keys = step.keys { feed(keys, editor, vim) }
        if let query = step.search { vim.search(query) }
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

let folder = CommandLine.arguments.count > 1
    ? URL(fileURLWithPath: CommandLine.arguments[1])
    : URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../spec/cases").standardized

let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
    .filter { $0.pathExtension == "json" }
    .sorted { $0.path < $1.path }
if files.isEmpty {
    print("사례 파일이 없습니다: \(folder.path)")
    exit(1)
}
for file in files {
    for item in try JSONDecoder().decode([Case].self, from: Data(contentsOf: file)) { run(item) }
}
print("\(passed) passed, \(failed) failed")
exit(failed == 0 ? 0 : 1)
