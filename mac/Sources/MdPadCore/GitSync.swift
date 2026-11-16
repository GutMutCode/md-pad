import Foundation

// 글 폴더를 Git 저장소로 여러 컴퓨터와 맞춘다(Obsidian Git 플러그인과 같은 방식). Windows의 GitSync.cs와 같다.
// 글 폴더 자신이 저장소의 맨 위이고 origin이 있을 때만 쓴다. 코드 저장소 안의 .md는 건드리지 않는다.
// 모든 명령은 git을 실행해서 하고, 화면을 막지 않도록 부르는 쪽이 다른 스레드에서 돌린다. 한 번에 하나씩만 돈다.
public final class GitSync {
    public let folder: String
    private let gate = NSLock()

    init(_ folder: String) {
        self.folder = folder
    }

    // 동기화할 수 있는 폴더면 만든다. .git이 그 폴더에 바로 있어야 하고 origin이 있어야 한다.
    public static func at(_ folder: String) -> GitSync? {
        guard FileManager.default.fileExists(atPath: (folder as NSString).appendingPathComponent(".git")) else { return nil }
        let sync = GitSync(FileTreeModel.normalize(folder))
        let remote = sync.git("remote", "get-url", "origin")
        return remote.ok && !remote.output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? sync : nil
    }

    public func contains(_ path: String) -> Bool {
        FileTree.isInside(FileTreeModel.normalize(path), folder)
    }

    // 원격의 변경을 받는다. 받은 커밋이 있으면 true. 실패하면 이유를 던진다.
    public func pull() throws -> Bool {
        gate.lock()
        defer { gate.unlock() }
        return try pullLocked()
    }

    // 바뀐 글을 커밋하고, 원격을 받아 합친 뒤 올린다. 커밋한 파일 이름들을 돌려준다(없으면 빈 목록).
    @discardableResult
    public func commitAndPush() throws -> [String] {
        gate.lock()
        defer { gate.unlock() }
        try require(git("add", "-A"), "바뀐 글을 모으지 못했습니다")
        let staged = git("diff", "--cached", "--name-only", "-z")
        try require(staged, "바뀐 글을 읽지 못했습니다")
        let files = staged.output.split(separator: "\0").map(String.init).filter { !$0.isEmpty }
        if !files.isEmpty { try require(git("commit", "-q", "-m", GitSync.commitMessage(files)), "커밋하지 못했습니다") }

        _ = try pullLocked()
        if !files.isEmpty || ahead() { try require(git("push", "-q", "origin", "HEAD"), "올리지 못했습니다") }
        return files
    }

    public static func commitMessage(_ files: [String], machine: String = GitSync.machineName) -> String {
        var names: [String] = []
        for file in files {
            let name = ((file as NSString).lastPathComponent as NSString).deletingPathExtension
            if !names.contains(name) { names.append(name) }
        }
        let shown = names.prefix(3).joined(separator: ", ") + (names.count > 3 ? " 외 \(names.count - 3)개" : "")
        return "MdPad 자동 저장: \(shown) (\(machine))"
    }

    public static var machineName: String {
        Host.current().localizedName ?? ProcessInfo.processInfo.hostName
    }

    private func pullLocked() throws -> Bool {
        let before = git("rev-parse", "HEAD").output.trimmingCharacters(in: .whitespacesAndNewlines)
        let pull = git("pull", "-q", "--rebase", "--autostash")
        if !pull.ok {
            // 같은 줄을 두 곳에서 고쳐 합치지 못했다. 반쯤 합친 상태로 두지 않고 되돌린 뒤 알린다.
            let gitFolder = (folder as NSString).appendingPathComponent(".git")
            let manager = FileManager.default
            if manager.fileExists(atPath: (gitFolder as NSString).appendingPathComponent("rebase-merge")) || manager.fileExists(atPath: (gitFolder as NSString).appendingPathComponent("rebase-apply")) {
                _ = git("rebase", "--abort")
                throw GitSyncError(message: "다른 컴퓨터에서 같은 곳을 고쳐 자동으로 합치지 못했습니다. 글 폴더에서 git pull로 직접 합쳐 주세요.", isConflict: true)
            }
            throw GitSyncError(message: "받아 오지 못했습니다: " + GitSync.firstLine(pull.output))
        }
        return git("rev-parse", "HEAD").output.trimmingCharacters(in: .whitespacesAndNewlines) != before
    }

    private func ahead() -> Bool {
        let count = git("rev-list", "--count", "@{upstream}..HEAD")
        return !count.ok || count.output.trimmingCharacters(in: .whitespacesAndNewlines) != "0"
    }

    private func require(_ result: (ok: Bool, output: String), _ failure: String) throws {
        if !result.ok { throw GitSyncError(message: "\(failure): \(GitSync.firstLine(result.output))") }
    }

    static func firstLine(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: "\n").first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
    }

    func git(_ args: String...) -> (ok: Bool, output: String) {
        run(args)
    }

    func run(_ args: [String]) -> (ok: Bool, output: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        // 한글 파일 이름을 \354\225... 대신 그대로 받는다.
        process.arguments = ["git", "-c", "core.quotepath=false"] + args
        process.currentDirectoryURL = URL(fileURLWithPath: folder)
        var environment = ProcessInfo.processInfo.environment
        // 비밀번호를 물으면 창 없이 멈추므로 묻지 않고 실패하게 한다. 로그인은 키체인의 자격 증명이 맡는다.
        environment["GIT_TERMINAL_PROMPT"] = "0"
        process.environment = environment
        let output = Pipe()
        process.standardOutput = output
        process.standardError = output
        do {
            try process.run()
        } catch {
            return (false, "git을 실행하지 못했습니다: \(error.localizedDescription)")
        }
        // 출력을 다 읽어야 파이프가 차서 멈추지 않는다.
        var data = Data()
        let reader = DispatchQueue(label: "mdpad.git.output")
        let done = DispatchSemaphore(value: 0)
        reader.async {
            data = output.fileHandleForReading.readDataToEndOfFile()
            done.signal()
        }
        let deadline = Date().addingTimeInterval(60)
        while process.isRunning && Date() < deadline { Thread.sleep(forTimeInterval: 0.02) }
        if process.isRunning {
            process.terminate()
            return (false, "git이 60초 안에 끝나지 않았습니다.")
        }
        done.wait()
        return (process.terminationStatus == 0, String(decoding: data, as: UTF8.self))
    }
}

public struct GitSyncError: Error {
    public let message: String
    public var isConflict = false
    // 커밋에 쓸 이름과 이메일이 없어 멈췄다.
    public var needsIdentity = false
}

// 글 폴더를 Git 원격 저장소와 잇는다(파일 메뉴의 "Git 동기화 설정…"). 터미널 없이 앱에서 처음 한 번 준비한다.
// - 글 폴더가 비어 있으면 원격 저장소를 받아 온다(clone).
// - 글이 있고 Git 저장소가 아니면 저장소로 만들고 첫 커밋을 올린다. 원격에 이미 글이 있으면 섞지 않고 멈춘다.
// - 이미 Git 저장소면 origin을 그 주소로 잇고, 원격이 비어 있으면 올린다.
// Windows의 GitSetup과 같다.
public enum GitSetup {
    public enum Outcome: Equatable {
        case cloned, created, connected
    }

    // git이 쓸 작성자. 글 폴더(저장소면 그 설정, 아니면 전체 설정)에서 읽는다. 없으면 빈 글자다.
    public static func identity(_ folder: String) -> (name: String, email: String) {
        let at = FileManager.default.fileExists(atPath: (folder as NSString).appendingPathComponent(".git")) ? folder : NSHomeDirectory()
        func read(_ key: String) -> String {
            let result = run(at, "config", key)
            return result.ok ? result.output.trimmingCharacters(in: .whitespacesAndNewlines) : ""
        }
        return (read("user.name"), read("user.email"))
    }

    // 준비한다. name과 email이 있으면 이 저장소의 작성자로 정한다. 없는데 git에도 작성자가 없으면 멈춘다.
    @discardableResult
    public static func prepare(folder: String, remote: String, name: String = "", email: String = "") throws -> Outcome {
        let remote = remote.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !remote.isEmpty else { throw GitSyncError(message: "원격 저장소 주소를 입력하세요.") }
        guard run(NSHomeDirectory(), "--version").ok else {
            throw GitSyncError(message: "git이 설치되어 있지 않습니다. git을 설치한 뒤 다시 해 주세요(macOS는 터미널에서 xcode-select --install).")
        }
        let name = name.trimmingCharacters(in: .whitespaces), email = email.trimmingCharacters(in: .whitespaces)
        let current = identity(folder)
        if (name.isEmpty && current.name.isEmpty) || (email.isEmpty && current.email.isEmpty) {
            throw GitSyncError(message: "커밋에 쓸 이름과 이메일을 입력하세요.", needsIdentity: true)
        }

        // 원격에 닿는지와 원격이 비어 있는지 먼저 본다. 로그인이 안 되면 여기서 알린다.
        let heads = run(NSHomeDirectory(), "ls-remote", "--heads", remote)
        guard heads.ok else { throw GitSyncError(message: explain(heads.output, remote)) }
        let remoteEmpty = heads.output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        let manager = FileManager.default
        try? manager.createDirectory(atPath: folder, withIntermediateDirectories: true)
        func setIdentity() throws {
            if !name.isEmpty { try require(run(folder, "config", "user.name", name), "이름을 정하지 못했습니다") }
            if !email.isEmpty { try require(run(folder, "config", "user.email", email), "이메일을 정하지 못했습니다") }
        }

        if manager.fileExists(atPath: (folder as NSString).appendingPathComponent(".git")) {
            let origin = run(folder, "remote", "get-url", "origin")
            try require(origin.ok ? run(folder, "remote", "set-url", "origin", remote) : run(folder, "remote", "add", "origin", remote), "원격 저장소를 잇지 못했습니다")
            try setIdentity()
            try commitAll(folder)
            if remoteEmpty {
                try require(run(folder, "push", "-u", "origin", "HEAD"), "올리지 못했습니다")
            } else {
                try require(run(folder, "fetch", "-q", "origin"), "받아 오지 못했습니다")
                let branch = run(folder, "rev-parse", "--abbrev-ref", "HEAD").output.trimmingCharacters(in: .whitespacesAndNewlines)
                try require(run(folder, "branch", "--set-upstream-to", "origin/\(branch)"), "원격의 \(branch) 브랜치와 잇지 못했습니다")
                let pull = run(folder, "pull", "-q", "--rebase", "--autostash")
                if !pull.ok {
                    _ = run(folder, "rebase", "--abort")
                    throw GitSyncError(message: "원격 저장소의 글과 합치지 못했습니다. 글 폴더에서 git pull로 직접 합쳐 주세요: " + GitSync.firstLine(pull.output))
                }
                try require(run(folder, "push", "-q", "origin", "HEAD"), "올리지 못했습니다")
            }
            return .connected
        }

        // Finder가 만드는 .DS_Store만 있으면 빈 폴더로 본다.
        let entries = ((try? manager.contentsOfDirectory(atPath: folder)) ?? []).filter { $0 != ".DS_Store" }
        if entries.isEmpty {
            try? manager.removeItem(atPath: (folder as NSString).appendingPathComponent(".DS_Store"))
            try require(run((folder as NSString).deletingLastPathComponent, "clone", "-q", remote, folder), "받아 오지 못했습니다")
            try setIdentity()
            return .cloned
        }

        // 글이 있는 폴더에 원격의 다른 글을 섞으면 같은 이름의 파일이 부딪치므로 하지 않는다.
        guard remoteEmpty else {
            throw GitSyncError(message: "원격 저장소에 이미 글이 있습니다. 비어 있는 폴더를 글 폴더로 고르면 그 글을 받아 옵니다.")
        }
        try require(run(folder, "init", "-q", "-b", "main"), "Git 저장소로 만들지 못했습니다")
        try require(run(folder, "remote", "add", "origin", remote), "원격 저장소를 잇지 못했습니다")
        try setIdentity()
        try commitAll(folder)
        try require(run(folder, "push", "-q", "-u", "origin", "main"), "올리지 못했습니다")
        return .created
    }

    // 바뀐 글이 있으면 첫 커밋으로 남긴다.
    static func commitAll(_ folder: String) throws {
        try require(run(folder, "add", "-A"), "글을 모으지 못했습니다")
        let staged = run(folder, "diff", "--cached", "--name-only")
        if staged.ok && !staged.output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            try require(run(folder, "commit", "-q", "-m", "MdPad 글 첫 커밋"), "커밋하지 못했습니다")
        }
    }

    // git의 실패를 무엇을 하면 되는지로 바꿔 알린다.
    public static func explain(_ output: String, _ remote: String) -> String {
        let text = output.lowercased()
        if text.contains("authentication failed") || text.contains("could not read username") || text.contains("terminal prompts disabled")
            || text.contains("permission denied") || text.contains("invalid username or password") || text.contains("403") {
            return "원격 저장소에 로그인하지 못했습니다. 터미널에서 git ls-remote \(remote)를 한 번 실행해 로그인해 두세요"
                + "(GitHub는 gh auth login이나 개인 액세스 토큰, SSH 주소면 SSH 키를 등록). 그 뒤 다시 설정하면 됩니다."
        }
        if text.contains("not found") || text.contains("does not appear to be a git repository") || text.contains("does not exist") {
            return "원격 저장소를 찾을 수 없습니다. 주소를 확인하세요. 비공개 저장소면 로그인도 되어 있어야 합니다."
        }
        if text.contains("could not resolve host") || text.contains("unable to access") {
            return "원격 저장소에 닿지 못했습니다. 인터넷 연결과 주소를 확인하세요: " + GitSync.firstLine(output)
        }
        return "원격 저장소를 읽지 못했습니다: " + GitSync.firstLine(output)
    }

    // 글 폴더가 이어진 원격 저장소의 주소. 없으면 nil.
    public static func remote(_ folder: String) -> String? {
        let origin = run(folder, "remote", "get-url", "origin")
        let url = origin.output.trimmingCharacters(in: .whitespacesAndNewlines)
        return origin.ok && !url.isEmpty ? url : nil
    }

    static func require(_ result: (ok: Bool, output: String), _ failure: String) throws {
        if !result.ok { throw GitSyncError(message: "\(failure): \(GitSync.firstLine(result.output))") }
    }

    static func run(_ folder: String, _ args: String...) -> (ok: Bool, output: String) {
        GitSync(folder).run(args)
    }
}
