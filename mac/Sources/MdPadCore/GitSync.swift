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
}
