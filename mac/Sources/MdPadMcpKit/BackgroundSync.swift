import Foundation
import MdPadCore

// 앱이 꺼져 있을 때 도구로 고친 글을 Git에 올린다. 앱이 켜져 있으면 앱이 올리므로 나서지 않는다.
// 앱의 "Git 동기화" 설정을 따르고, 고치기가 잠시 멈추면 한 번에 올린다. MCP 서버가 끝날 때 남은 것도 올린다.
// Windows의 mcp/BackgroundSync.cs와 같다.
public final class BackgroundSync {
    let dataFolder: URL
    let socketPath: String
    let delay: TimeInterval
    let isSyncEnabled: () -> Bool

    let lock = NSLock()
    let queue = DispatchQueue(label: "MdPad.Mcp.BackgroundSync", qos: .utility)
    var timer: DispatchSourceTimer?
    var pendingRoot: String?
    var _lastError: String?

    public init(dataFolder: URL, socketPath: String, delay: TimeInterval = 60, isSyncEnabled: (() -> Bool)? = nil) {
        self.dataFolder = dataFolder
        self.socketPath = socketPath
        self.delay = delay
        self.isSyncEnabled = isSyncEnabled ?? {
            let file = dataFolder.appendingPathComponent("git-sync.txt")
            if let text = try? String(contentsOf: file, encoding: .utf8) {
                return text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() != "off"
            }
            let settings = Bundle.main.bundleIdentifier == NotesFolder.appID ? UserDefaults.standard : UserDefaults(suiteName: NotesFolder.appID)
            return settings?.object(forKey: "GitSync") as? Bool ?? true
        }
    }

    public var lastError: String? {
        lock.lock()
        defer { lock.unlock() }
        return _lastError
    }

    public var isPending: Bool {
        lock.lock()
        defer { lock.unlock() }
        return pendingRoot != nil
    }

    public func later(_ notesRoot: String) {
        guard isSyncEnabled(), FileManager.default.fileExists(atPath: (notesRoot as NSString).appendingPathComponent(".git")) else { return }
        lock.lock()
        pendingRoot = notesRoot
        timer?.cancel()
        let next = DispatchSource.makeTimerSource(queue: queue)
        next.schedule(deadline: .now() + delay)
        next.setEventHandler { [weak self] in self?.flush() }
        timer = next
        next.resume()
        lock.unlock()
    }

    public func flush() {
        lock.lock()
        let root = pendingRoot
        pendingRoot = nil
        timer?.cancel()
        timer = nil
        lock.unlock()

        guard let root else { return }
        // 그 사이 앱을 켰으면 앱이 켜면서 올린다.
        guard isSyncEnabled(), AppBridge.send(BridgeRequest("ping"), socketPath: socketPath) == nil else { return }
        do {
            _ = try GitSync.at(root)?.commitAndPush()
            lock.lock()
            _lastError = nil
            lock.unlock()
        } catch let error as GitSyncError {
            lock.lock()
            _lastError = error.message
            lock.unlock()
        } catch {
            lock.lock()
            _lastError = error.localizedDescription
            lock.unlock()
        }
    }
}
