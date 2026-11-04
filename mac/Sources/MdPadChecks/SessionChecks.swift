import Foundation
import MdPadCore

// 끝낼 때의 작업 상태를 저장하고 다시 읽는다.
func sessionChecks() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("mdpad-session-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    let file = folder.appendingPathComponent("session.json")

    check("no session before the first quit", Session.load(file) == nil)

    let session = Session(
        documents: [Session.Document(path: "/a.md", caret: 3), Session.Document(path: "/b.md", caret: 0)],
        current: 1, sidebarOpen: true, zen: true, zenFullscreen: true,
        window: Session.Window(left: 10, top: 20, width: 800, height: 600, maximized: false)
    )
    try session.save(file)
    check("a saved session reads back the same", Session.load(file) == session)

    try Data("{\"documents\": [{\"path\": \"/a.md\", \"caret\": 2}], \"later\": 1}".utf8).write(to: file)
    check("missing values take their first value and unknown ones are skipped", Session.load(file) == Session(documents: [Session.Document(path: "/a.md", caret: 2)]))
    try Data("not json".utf8).write(to: file)
    check("a broken file is no session", Session.load(file) == nil)

    func kept(_ paths: [String], current: Int?, gone: Set<String>) -> String {
        let (left, missing) = Session(documents: paths.map { Session.Document(path: $0, caret: 0) }, current: current).existing { !gone.contains($0) }
        return "\(left.documents.map(\.path).joined(separator: ",")) current \(left.current.map(String.init) ?? "none") missing \(missing)"
    }
    check("files still there are all kept", kept(["a", "b", "c"], current: 1, gone: []), "a,b,c current 1 missing 0")
    check("a removed file is skipped and the current one follows", kept(["a", "b", "c"], current: 2, gone: ["a"]), "b,c current 1 missing 1")
    check("if the current one is gone the one before it is shown", kept(["a", "b", "c"], current: 1, gone: ["b"]), "a,c current 0 missing 1")
    check("if the first one is current and gone the next one is shown", kept(["a", "b"], current: 0, gone: ["a"]), "b current 0 missing 1")
    check("nothing left means no current", kept(["a"], current: 0, gone: ["a"]), " current none missing 1")
}
