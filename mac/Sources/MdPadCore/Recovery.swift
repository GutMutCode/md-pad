import CryptoKit
import Foundation

// 복사본과 함께 남기는 문서 정보. baseHash는 문서를 열거나 저장한 때의 파일 내용이다.
public struct RecoveryInfo: Codable {
    public var path: String?
    public var newline: String
    public var baseHash: String?

    public init(_ path: String?, _ newline: String, _ baseHash: String?) {
        self.path = path
        self.newline = newline
        self.baseHash = baseHash
    }

    enum CodingKeys: String, CodingKey {
        case path = "Path"
        case newline = "Newline"
        case baseHash = "BaseHash"
    }
}

// 저장하지 않은 글의 복사본. 프로그램이 꺼지거나 정전이 나도 글이 남도록 별도 폴더에 쓰고, 원본 파일은 건드리지 않는다.
// 창마다 잠금 파일을 쥐고 있으므로(flock), 잠금을 얻을 수 있는 복사본은 주인이 사라진 것이다.
public final class RecoveryStore {
    let folder: URL
    let id = UUID().uuidString.replacingOccurrences(of: "-", with: "")
    let queue = DispatchQueue(label: "mdpad.recovery")
    var lock: Int32 = -1
    var hasCopy = false
    var error: String?

    // 복사본을 쓰지 못했거나 다시 쓸 수 있게 되었을 때. 뒤에서 부르므로 화면은 메인 큐에서 고친다.
    public var onErrorChanged: (() -> Void)?

    public init(_ folder: URL) {
        self.folder = folder
    }

    deinit {
        dispose()
    }

    public var lastError: String? { queue.sync { error } }

    public func save(_ text: String, _ info: RecoveryInfo) {
        hasCopy = true
        enqueue { [folder, id] in
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            if self.lock < 0 { self.lock = try RecoveryStore.takeLock(folder, id) }
            try RecoveryStore.writeSafely(RecoveryStore.textPath(folder, id), Data(text.utf8))
            try RecoveryStore.writeSafely(RecoveryStore.infoPath(folder, id), JSONEncoder().encode(info))
        }
    }

    public func clear() {
        if !hasCopy { return }
        hasCopy = false
        enqueue { [folder, id] in RecoveryStore.deleteCopy(folder, id) }
    }

    // 지금까지 맡은 일이 끝나기를 기다린다.
    public func flush() {
        queue.sync {}
    }

    // 잠금만 푼다. clear 하지 않은 복사본은 남아서 다음 실행 때 복구할 수 있다.
    public func dispose() {
        flush()
        if lock >= 0 {
            close(lock)
            lock = -1
        }
        if !hasCopy { try? FileManager.default.removeItem(at: RecoveryStore.lockPath(folder, id)) }
    }

    // 글을 쓰는 동안 화면이 멈추지 않도록 순서대로 뒤에서 처리한다.
    func enqueue(_ action: @escaping () throws -> Void) {
        queue.async {
            var failure: String?
            do {
                try action()
            } catch {
                failure = error.localizedDescription
            }
            if failure == self.error { return }
            self.error = failure
            self.onErrorChanged?()
        }
    }

    static func takeLock(_ folder: URL, _ id: String) throws -> Int32 {
        let fd = open(lockPath(folder, id).path, O_RDWR | O_CREAT, 0o644)
        if fd < 0 { throw CocoaError(.fileWriteUnknown) }
        if flock(fd, LOCK_EX | LOCK_NB) != 0 {
            close(fd)
            throw CocoaError(.fileLocking)
        }
        return fd
    }

    // 임시 파일에 다 쓰고 디스크에 내린 뒤 이름을 바꾼다. 쓰는 도중에 꺼져도 이전 복사본이 온전히 남는다.
    static func writeSafely(_ url: URL, _ data: Data) throws {
        let temporary = url.appendingPathExtension("tmp")
        FileManager.default.createFile(atPath: temporary.path, contents: nil)
        let handle = try FileHandle(forWritingTo: temporary)
        try handle.write(contentsOf: data)
        try handle.synchronize()
        try handle.close()
        if rename(temporary.path, url.path) != 0 { throw CocoaError(.fileWriteUnknown) }
    }

    public static func hash(_ text: String) -> String {
        SHA256.hash(data: Data(text.replacingOccurrences(of: "\r\n", with: "\n").utf8)).map { String(format: "%02X", $0) }.joined()
    }

    // 주인이 사라진 복사본을 오래된 순서로 찾아 잠근다.
    public static func findOrphans(_ folder: URL) -> [RecoveredDocument] {
        let manager = FileManager.default
        guard let files = try? manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey]) else { return [] }

        func modified(_ url: URL) -> Date { (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast }
        let found = files.filter { $0.pathExtension == "md" }
            .sorted { modified($0) < modified($1) }
            .compactMap { claim(folder, $0.deletingPathExtension().lastPathComponent) }
        removeLeftovers(folder)
        return found
    }

    // 주인이 없으면 잠그고 읽는다. 주인이 살아 있거나 읽을 수 없으면 nil.
    public static func claim(_ folder: URL, _ id: String) -> RecoveredDocument? {
        guard let held = try? takeLock(folder, id) else { return nil }
        guard let text = try? String(contentsOf: textPath(folder, id), encoding: .utf8) else {
            close(held)
            return nil
        }
        let savedAt = (try? textPath(folder, id).resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date()
        return RecoveredDocument(folder: folder, id: id, text: text, info: readInfo(folder, id), savedAt: savedAt, held: held)
    }

    // 정보를 잃어도 글은 살린다. 제목 없는 글로 복구한다.
    static func readInfo(_ folder: URL, _ id: String) -> RecoveryInfo {
        guard let data = try? Data(contentsOf: infoPath(folder, id)), let info = try? JSONDecoder().decode(RecoveryInfo.self, from: data) else {
            return RecoveryInfo(nil, "\n", nil)
        }
        return info
    }

    // 글이 없는 잠금 파일, 정보 파일, 임시 파일은 쓸 일이 없다. 주인이 살아 있으면 지금 쓰는 중일 수 있으므로 그대로 둔다.
    static func removeLeftovers(_ folder: URL) {
        guard let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else { return }
        for file in files {
            let id = String(file.lastPathComponent.split(separator: ".").first ?? "")
            if FileManager.default.fileExists(atPath: textPath(folder, id).path) || ownerIsAlive(folder, id) { continue }
            try? FileManager.default.removeItem(at: file)
        }
    }

    static func ownerIsAlive(_ folder: URL, _ id: String) -> Bool {
        guard FileManager.default.fileExists(atPath: lockPath(folder, id).path) else { return false }
        guard let held = try? takeLock(folder, id) else { return true }
        close(held)
        return false
    }

    static func deleteCopy(_ folder: URL, _ id: String) {
        for url in [textPath(folder, id), infoPath(folder, id)] {
            try? FileManager.default.removeItem(at: url)
            try? FileManager.default.removeItem(at: url.appendingPathExtension("tmp"))
        }
    }

    static func textPath(_ folder: URL, _ id: String) -> URL { folder.appendingPathComponent(id + ".md") }
    static func infoPath(_ folder: URL, _ id: String) -> URL { folder.appendingPathComponent(id + ".json") }
    static func lockPath(_ folder: URL, _ id: String) -> URL { folder.appendingPathComponent(id + ".lock") }
}

// 주인이 사라진 복사본 하나. 다루는 동안 잠가 두어서 다른 창이 같은 글을 복구하지 않는다.
public final class RecoveredDocument {
    let folder: URL
    public let id: String
    public let text: String
    public let info: RecoveryInfo
    public let savedAt: Date
    var held: Int32

    init(folder: URL, id: String, text: String, info: RecoveryInfo, savedAt: Date, held: Int32) {
        self.folder = folder
        self.id = id
        self.text = text
        self.info = info
        self.savedAt = savedAt
        self.held = held
    }

    public var textFile: URL { RecoveryStore.textPath(folder, id) }

    // 파일 내용과 같거나 빈 글이면 살릴 것이 없다.
    public func hasNothingNew() -> Bool {
        if info.path == nil { return text.isEmpty }
        guard let original = readOriginal() else { return false }
        return RecoveryStore.hash(original) == RecoveryStore.hash(text)
    }

    // 복사본을 만든 뒤로 원본 파일이 바뀌었는가. 그대로 저장하면 그 변경을 덮어쓰게 된다. 원본이 없어졌으면 덮어쓸 것이 없다.
    public func originalChanged() -> Bool {
        guard let path = info.path, FileManager.default.fileExists(atPath: path) else { return false }
        guard let original = readOriginal() else { return true }
        return RecoveryStore.hash(original) != info.baseHash
    }

    public func readOriginal() -> String? {
        guard let path = info.path else { return nil }
        return TextFile.read(URL(fileURLWithPath: path))
    }

    // 다음에 다시 물을 수 있게 잠금만 푼다.
    public func release() {
        if held >= 0 {
            close(held)
            held = -1
        }
    }

    // 복사본을 없앤다. sendToTrash를 주면 글은 그쪽으로 보내고, 실패하면 남겨 두고 false를 돌려준다.
    @discardableResult
    public func discard(_ sendToTrash: ((URL) -> Bool)? = nil) -> Bool {
        if let sendToTrash, !sendToTrash(textFile) {
            release()
            return false
        }

        RecoveryStore.deleteCopy(folder, id)
        release()
        try? FileManager.default.removeItem(at: RecoveryStore.lockPath(folder, id))
        return true
    }
}
