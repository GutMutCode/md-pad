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

// Git 동기화 설정: 터미널 없이 글 폴더를 원격 저장소와 잇는다. 진짜 git으로 경우마다 본다.
func gitSetupChecks() {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("mdpad-setup-\(UUID().uuidString)").standardizedFileURL.path
    let manager = FileManager.default
    func path(_ folder: String, _ name: String) -> String { (folder as NSString).appendingPathComponent(name) }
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
    func bare(_ name: String) -> String {
        run(root, "init", "-q", "--bare", "-b", "main", name)
        return path(root, name)
    }
    func write(_ folder: String, _ name: String, _ text: String) {
        try? manager.createDirectory(atPath: folder, withIntermediateDirectories: true)
        try? text.write(toFile: path(folder, name), atomically: true, encoding: .utf8)
    }
    func outcome(_ folder: String, _ remote: String, name: String = "test", email: String = "test@example.com") -> String {
        do { return "\(try GitSetup.prepare(folder: folder, remote: remote, name: name, email: email))" } catch let error as GitSyncError { return error.message } catch { return "\(error)" }
    }
    // 이 컴퓨터의 git 전체 설정을 보지 않도록 빈 설정 파일을 쓴다.
    let globalConfig = path(root, "gitconfig")
    try? manager.createDirectory(atPath: root, withIntermediateDirectories: true)
    manager.createFile(atPath: globalConfig, contents: Data())
    setenv("GIT_CONFIG_GLOBAL", globalConfig, 1)
    defer {
        unsetenv("GIT_CONFIG_GLOBAL")
        try? manager.removeItem(atPath: root)
    }

    // 글이 있는 폴더 + 빈 원격 → 저장소로 만들고 첫 커밋을 올린다.
    let first = bare("first.git")
    let notes = path(root, "notes")
    write(notes, "할일.md", "- [ ] 장보기\n")
    check("notes and an empty remote: created", outcome(notes, first), "created")
    check("the first commit reached the remote", run(root, "--git-dir", first, "log", "--format=%s", "main").contains("MdPad 글 첫 커밋"))
    check("the folder now syncs", GitSync.at(notes) != nil)
    check("the author is kept in the repo", GitSetup.identity(notes).name == "test" && GitSetup.identity(notes).email == "test@example.com")

    // 빈 폴더 + 글이 있는 원격 → 받아 온다. Finder의 .DS_Store는 빈 폴더로 본다.
    let other = path(root, "other")
    write(other, ".DS_Store", "x")
    check("an empty folder: cloned", outcome(other, first), "cloned")
    check("the notes arrived", (try? String(contentsOfFile: path(other, "할일.md"), encoding: .utf8)) == "- [ ] 장보기\n")
    check("the clone syncs", GitSync.at(other) != nil)

    // 글이 있는 폴더 + 글이 있는 원격 → 섞지 않고 멈춘다.
    let mixed = path(root, "mixed")
    write(mixed, "다른.md", "다른 글\n")
    check("notes on both sides are not mixed", outcome(mixed, first), "원격 저장소에 이미 글이 있습니다. 비어 있는 폴더를 글 폴더로 고르면 그 글을 받아 옵니다.")
    check("the folder is left alone", !manager.fileExists(atPath: path(mixed, ".git")))

    // 이미 Git 저장소인데 origin이 없으면 잇고 올린다.
    let second = bare("second.git")
    let local = path(root, "local")
    write(local, "a.md", "a\n")
    run(local, "init", "-q", "-b", "main")
    check("a repo without origin: connected", outcome(local, second), "connected")
    check("its notes reached the remote", run(root, "--git-dir", second, "log", "--format=%s", "main").contains("MdPad 글 첫 커밋"))
    check("it syncs", GitSync.at(local) != nil)

    // 작성자가 없으면 묻는다.
    let third = bare("third.git")
    let nobody = path(root, "nobody")
    write(nobody, "a.md", "a\n")
    var askedName = false
    do { try GitSetup.prepare(folder: nobody, remote: third) } catch let error as GitSyncError { askedName = error.needsIdentity } catch {}
    check("without an author it asks for one", askedName)
    check("asking changes nothing", !manager.fileExists(atPath: path(nobody, ".git")))

    // 잘못된 주소와 빈 주소.
    check("a wrong address is explained", outcome(path(root, "x"), path(root, "없는.git")), "원격 저장소를 찾을 수 없습니다. 주소를 확인하세요. 비공개 저장소면 로그인도 되어 있어야 합니다.")
    check("an empty address is refused", outcome(path(root, "x"), "  "), "원격 저장소 주소를 입력하세요.")
    check("a login failure says what to do", GitSetup.explain("fatal: Authentication failed for 'https://github.com/a/b.git/'", "https://github.com/a/b.git").hasPrefix("원격 저장소에 로그인하지 못했습니다."))
}
