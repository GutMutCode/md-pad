import Foundation
import MdPadCore

// 글 폴더의 Git 동기화. 임시 bare 저장소와 두 복제본으로 진짜 git을 돌려 본다.
// tests/logic/Program.cs의 GitSyncing을 옮겼다.
func gitSyncChecks() {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("mdpad-sync-\(UUID().uuidString)").standardizedFileURL.path
    @discardableResult
    func run(_ folder: String, _ args: String...) -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["git"] + args
        process.currentDirectoryURL = URL(fileURLWithPath: folder)
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try? process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }
    func path(_ folder: String, _ name: String) -> String { (folder as NSString).appendingPathComponent(name) }
    func write(_ folder: String, _ name: String, _ text: String) { try? text.write(toFile: path(folder, name), atomically: true, encoding: .utf8) }
    func read(_ folder: String, _ name: String) -> String { ((try? String(contentsOfFile: path(folder, name), encoding: .utf8)) ?? "").replacingOccurrences(of: "\r\n", with: "\n") }
    func clone(_ name: String) -> String {
        run(root, "clone", "-q", path(root, "remote.git"), name)
        let folder = path(root, name)
        run(folder, "config", "user.name", "test")
        run(folder, "config", "user.email", "test@example.com")
        return folder
    }
    defer { try? FileManager.default.removeItem(atPath: root) }

    try? FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
    run(root, "init", "-q", "--bare", "-b", "main", "remote.git")
    let a = clone("a")
    write(a, "처음.md", "# 처음\n")
    run(a, "add", "-A")
    run(a, "commit", "-q", "-m", "first")
    run(a, "push", "-q", "-u", "origin", "main")
    let b = clone("b")

    check("a notes repo with origin syncs", GitSync.at(a) != nil)
    check("a folder inside the repo is not the repo itself", GitSync.at(path(a, "sub")) == nil)
    try? FileManager.default.createDirectory(atPath: path(root, "plain"), withIntermediateDirectories: true)
    check("a folder without git does not sync", GitSync.at(path(root, "plain")) == nil)
    run(root, "init", "-q", "-b", "main", "local-only")
    check("a repo without origin does not sync", GitSync.at(path(root, "local-only")) == nil)

    guard let syncA = GitSync.at(a), let syncB = GitSync.at(b) else { return check("both clones sync", false) }
    check("a file inside counts", syncA.contains(path(path(a, "글"), "x.md")))
    check("a file outside does not count", !syncA.contains(path(path(root, "plain"), "x.md")))

    write(a, "할일.md", "- [ ] 장보기\n")
    check("a saved note is committed and pushed", ((try? syncA.commitAndPush()) ?? []).joined(separator: ","), "할일.md")
    check("nothing changed commits nothing", "\(((try? syncA.commitAndPush()) ?? ["x"]).count)", "0")
    check("the other computer pulls it", ((try? syncB.pull()) ?? false) && read(b, "할일.md") == "- [ ] 장보기\n")
    check("pulling again changes nothing", (try? syncB.pull()) == false)

    // 다른 줄을 고치면 합쳐진다.
    write(a, "처음.md", "# 처음\n\nA가 쓴 줄\n")
    _ = try? syncA.commitAndPush()
    write(b, "할일.md", "- [x] 장보기\n")
    _ = try? syncB.commitAndPush()
    _ = try? syncA.pull()
    check("edits to different files merge", read(a, "할일.md") == "- [x] 장보기\n" && read(b, "처음.md").contains("A가 쓴 줄"))

    // 같은 줄을 두 곳에서 고치면 합치지 못하고, 고친 글을 잃지 않은 채 알린다.
    write(a, "할일.md", "- [x] 장보기 (A)\n")
    _ = try? syncA.commitAndPush()
    write(b, "할일.md", "- [x] 장보기 (B)\n")
    var conflict = false
    do { try syncB.commitAndPush() } catch let error as GitSyncError { conflict = error.isConflict } catch {}
    check("the same line edited on both sides is reported as a conflict", conflict)
    check("the local edit is kept after a conflict", read(b, "할일.md"), "- [x] 장보기 (B)\n")
    let manager = FileManager.default
    check("no half-done rebase is left", !manager.fileExists(atPath: path(path(b, ".git"), "rebase-merge")) && !manager.fileExists(atPath: path(path(b, ".git"), "rebase-apply")))

    check("a commit message names the notes", GitSync.commitMessage(["양심/욕심.md", "할일.md"], machine: "맥").hasPrefix("MdPad 자동 저장: 욕심, 할일 ("))
    check("a long list is shortened", GitSync.commitMessage(["a.md", "b.md", "c.md", "d.md", "e.md"], machine: "맥"), "MdPad 자동 저장: a, b, c 외 2개 (맥)")
}
