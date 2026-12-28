import AppKit
import CoreServices
import MdPadCore

// macOS FSEvents로 폴더 안의 외부 파일 변경을 감시한다. atomic 저장(임시 파일→이름 바꾸기)과 새 파일 생성까지 모두 잡는다.
final class FolderWatcher {
    let roots: [String]
    private let onEvents: ([String]) -> Void
    private let queue = DispatchQueue(label: "MdPad.FileWatch", qos: .utility)
    private var stream: FSEventStreamRef?

    init?(roots: [String], latency: CFTimeInterval = 0.12, onEvents: @escaping ([String]) -> Void) {
        let minimal = FolderWatcher.minimalRoots(roots)
        guard !minimal.isEmpty else { return nil }
        self.roots = minimal
        self.onEvents = onEvents

        var context = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil,
            release: nil,
            copyDescription: nil
        )
        let flags = FSEventStreamCreateFlags(
            kFSEventStreamCreateFlagUseCFTypes
                | kFSEventStreamCreateFlagFileEvents
                | kFSEventStreamCreateFlagNoDefer
        )
        let callback: FSEventStreamCallback = { _, info, _, eventPaths, _, _ in
            guard let info,
                  let paths = Unmanaged<CFArray>.fromOpaque(eventPaths).takeUnretainedValue() as? [String] else { return }
            let watcher = Unmanaged<FolderWatcher>.fromOpaque(info).takeUnretainedValue()
            let relevant = paths.filter { !FolderWatcher.isGitInternal($0) }
            guard !relevant.isEmpty else { return }
            DispatchQueue.main.async { [weak watcher] in
                guard let watcher, watcher.stream != nil else { return }
                watcher.onEvents(relevant)
            }
        }
        guard let stream = FSEventStreamCreate(
            nil,
            callback,
            &context,
            minimal as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            latency,
            flags
        ) else { return nil }

        self.stream = stream
        FSEventStreamSetDispatchQueue(stream, queue)
        FSEventStreamStart(stream)
    }

    deinit {
        stop()
    }

    func stop() {
        guard let stream else { return }
        self.stream = nil
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
    }

    // 중복되거나 이미 감시하는 상위 폴더 아래에 들어간 폴더를 줄인다.
    static func minimalRoots(_ paths: [String]) -> [String] {
        var unique: [String] = []
        let manager = FileManager.default
        for raw in paths where !raw.isEmpty {
            let normalized = URL(fileURLWithPath: raw).resolvingSymlinksInPath().standardizedFileURL.path
            var isDir: ObjCBool = false
            guard manager.fileExists(atPath: normalized, isDirectory: &isDir), isDir.boolValue else { continue }
            if !unique.contains(normalized) { unique.append(normalized) }
        }
        unique.sort { $0.count < $1.count || ($0.count == $1.count && $0 < $1) }
        var result: [String] = []
        for path in unique {
            let covered = result.contains { root in
                path == root || path.hasPrefix(root == "/" ? "/" : root + "/")
            }
            if !covered { result.append(path) }
        }
        return result.sorted()
    }

    // .git 내부 파일(인덱스·오브젝트 등) 변동은 작업 파일 변경이 아니므로 무시한다.
    static func isGitInternal(_ path: String) -> Bool {
        URL(fileURLWithPath: path).pathComponents.contains(".git")
    }
}

// 앱 밖에서 파일이 바뀌면 고치는 중이 아닌 문서는 바로 다시 읽고, 사이드바 목록도 맞춘다.
extension AppDelegate {
    static let fileWatchDebounce: TimeInterval = 0.12

    func initFileWatch() {
        fileWatchEnabled = true
        updateFileWatch()
    }

    func stopFileWatch() {
        fileWatchEnabled = false
        fileWatchTimer?.invalidate()
        fileWatchTimer = nil
        pendingWatchPaths.removeAll()
        fileWatcher?.stop()
        fileWatcher = nil
    }

    func watchedFolders() -> [String] {
        var folders: [String] = []
        let notes = NotesFolder.current.path
        if !notes.isEmpty { folders.append(notes) }
        let sidebarRoot = sidebarPane.sidebar.tree.root
        if !sidebarRoot.isEmpty { folders.append(sidebarRoot) }
        for document in documents.items {
            if let folder = document.path?.deletingLastPathComponent().path { folders.append(folder) }
        }
        return FolderWatcher.minimalRoots(folders)
    }

    // 열린 문서나 작업 폴더가 바뀔 때 감시 대상을 맞춘다. 감시할 상위 폴더가 그대로면 다시 열지 않는다.
    func updateFileWatch() {
        guard fileWatchEnabled else { return }
        let roots = watchedFolders()
        if fileWatcher?.roots == roots { return }
        fileWatcher?.stop()
        fileWatcher = FolderWatcher(roots: roots) { [weak self] paths in
            self?.scheduleExternalCheck(paths)
        }
    }

    func scheduleExternalCheck(_ paths: [String]) {
        pendingWatchPaths.formUnion(paths)
        fileWatchTimer?.invalidate()
        fileWatchTimer = Timer.scheduledTimer(withTimeInterval: AppDelegate.fileWatchDebounce, repeats: false) { [weak self] _ in
            guard let self else { return }
            let changed = pendingWatchPaths
            pendingWatchPaths.removeAll()
            checkExternalChanges(paths: changed)
        }
    }

    // 디스크에서 바뀐 열린 문서를 다시 읽고, 사이드바와 그림도 필요하면 맞춘다.
    // paths가 nil이면 창이 앞으로 왔을 때처럼 전체 안전망 확인이다.
    func checkExternalChanges(paths: Set<String>? = nil) {
        guard !syncBusy else { return }

        // 다른 프로그램이나 AI가 앱을 거치지 않고 만들거나 고친 글도 올린다.
        if let outside = paths?.first(where: { sync?.contains($0) == true }) { pushLater(outside) }

        refreshReadingMarks()
        let result = reloadChanged { _ in true }
        for document in result.reloaded {
            externalSkippedHashes.removeValue(forKey: ObjectIdentifier(document))
            if let path = document.path?.path, sync?.contains(path) == true { pushLater(path) }
        }

        if paths == nil || paths!.contains(where: { MarkdownImages.isImageFile($0) }) {
            for pane in panes { pane.refreshImages() }
        }

        // 사이드바는 실제 목록이 달라졌을 때만 다시 그려 스크롤이 튀지 않게 한다.
        if isSidebarOpen, sidebarPane.promptAccept == nil, shouldRefreshSidebar(for: paths) {
            let before = sidebarPane.sidebar.tree.items
            sidebarPane.sidebar.tree.refresh()
            if sidebarPane.sidebar.tree.items != before { sidebarPane.sync() }
        }

        // 고치는 중인 문서가 밖에서 바뀌었으면, 같은 외부 내용에 대해 한 번만 알린다.
        var newlySkipped: [String] = []
        for document in documents.items where !document.isImage && document.isDirty {
            guard let path = document.path?.path, FileManager.default.fileExists(atPath: path),
                  let text = TextFile.read(URL(fileURLWithPath: path)), !document.isSavedAs(text) else { continue }
            let hash = RecoveryStore.hash(text)
            let key = ObjectIdentifier(document)
            if externalSkippedHashes[key] != hash {
                externalSkippedHashes[key] = hash
                newlySkipped.append(document.name)
            }
        }

        if !result.reloaded.isEmpty && newlySkipped.isEmpty {
            let message = result.reloaded.count == 1
                ? "외부에서 바뀐 '\(result.reloaded[0].name)'을 다시 읽었습니다."
                : "외부에서 바뀐 문서 \(result.reloaded.count)개를 다시 읽었습니다."
            notice(message)
        } else if !newlySkipped.isEmpty {
            notice("외부에서 파일이 바뀌었지만 고치는 중인 '\(newlySkipped.joined(separator: ", "))'은 다시 읽지 않았습니다.")
        }
    }

    private func shouldRefreshSidebar(for paths: Set<String>?) -> Bool {
        guard let paths else { return true }
        let root = sidebarPane.sidebar.tree.root
        guard !root.isEmpty else { return false }
        let resolvedRoot = URL(fileURLWithPath: root).resolvingSymlinksInPath().standardizedFileURL.path
        let prefix = resolvedRoot == "/" ? "/" : resolvedRoot + "/"
        return paths.contains { path in
            let resolved = URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL.path
            return resolved == resolvedRoot || resolved.hasPrefix(prefix)
        }
    }
}
