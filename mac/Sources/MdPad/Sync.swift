import AppKit
import MdPadCore

// 글 폴더의 Git 동기화(GitSync). Windows의 MainWindow.Sync.cs와 같다.
// 앱이 앞으로 올 때 받아 오고, 글 폴더의 파일을 저장하면 잠시 뒤 커밋해서 올린다.
// 끝낼 때 올리지 않은 저장이 있으면 올리고 닫는다. 파일 메뉴에서 끄고 켜며, 다음 실행에도 기억한다.
extension AppDelegate {
    static let gitSyncKey = "GitSync"
    // 저장한 뒤 이만큼 더 저장이 없으면 올린다. 저장할 때마다 커밋하지 않도록 모은다.
    static let pushDelay: TimeInterval = 20
    // 앱이 앞으로 올 때마다 받지 않고, 마지막으로 받은 뒤 이만큼 지났을 때만 받는다.
    static let pullInterval: TimeInterval = 120

    // 자가 검사는 사용자의 글 폴더를 건드리지 않도록 동기화를 켜지 않는다.
    func initSync() {
        syncOn = UserDefaults.standard.object(forKey: AppDelegate.gitSyncKey) as? Bool ?? true
        sync = CommandLine.arguments.contains("--self-test") ? nil : GitSync.at(NotesFolder.current.path)
        updateSyncMenu()
    }

    var syncActive: Bool { syncOn && sync != nil }

    func updateSyncMenu() {
        syncMenuItem.state = syncActive ? .on : .off
        syncMenuItem.toolTip = sync.map { "\($0.folder)를 Git 원격 저장소와 맞춥니다." }
            ?? "글 폴더(\(NotesFolder.current.path))가 원격 저장소(origin)가 있는 Git 저장소일 때 쓸 수 있습니다."
    }

    @objc func toggleSync() {
        syncOn.toggle()
        UserDefaults.standard.set(syncOn, forKey: AppDelegate.gitSyncKey)
        updateSyncMenu()
        notice(syncOn ? "글 폴더를 Git으로 자동 동기화합니다." : "Git 자동 동기화를 껐습니다.")
        if syncActive { pushNow() }
    }

    // 메뉴로 부르면 꺼져 있어도 한 번 맞춘다.
    @objc func syncNow() {
        if sync != nil { pushNow(force: true) }
    }


    // 글 폴더 안의 파일을 저장했다. 저장이 잠시 멈추면 올린다.
    func afterSaved(_ path: String) {
        guard syncActive, sync!.contains(path) else { return }
        pushPending = true
        pushTimer?.invalidate()
        pushTimer = Timer.scheduledTimer(withTimeInterval: AppDelegate.pushDelay, repeats: false) { [weak self] _ in self?.pushNow() }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        if Date().timeIntervalSince(lastPull) >= AppDelegate.pullInterval { pullNow() }
    }

    func pullNow() {
        guard syncActive, !syncBusy, let sync else { return }
        syncBusy = true
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = Result { try sync.pull() }
            DispatchQueue.main.async {
                guard let self else { return }
                self.syncBusy = false
                self.lastPull = Date()
                switch result {
                case .success(let changed): if changed { self.afterPulled("다른 컴퓨터에서 고친 글을 받았습니다.") }
                case .failure(let error): self.reportSyncError(error)
                }
            }
        }
    }

    func pushNow(force: Bool = false) {
        guard let sync, syncOn || force else { return }
        if syncBusy {
            // 받는 중이면 끝난 뒤에 다시 한다.
            pushTimer?.invalidate()
            pushTimer = Timer.scheduledTimer(withTimeInterval: AppDelegate.pushDelay, repeats: false) { [weak self] _ in self?.pushNow(force: force) }
            return
        }
        syncBusy = true
        pushPending = false
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = Result { try sync.commitAndPush() }
            DispatchQueue.main.async {
                guard let self else { return }
                self.syncBusy = false
                self.lastPull = Date()
                switch result {
                case .success(let files): self.afterPulled(files.isEmpty ? "Git 원격 저장소와 맞췄습니다." : "글 \(files.count)개를 올렸습니다.")
                case .failure(let error):
                    self.pushPending = true
                    self.reportSyncError(error, asked: force)
                }
            }
        }
    }

    // 받은 글로 열린 문서를 다시 읽고, 사이드바도 새로 고친다.
    func afterPulled(_ message: String) {
        let skipped = reloadChangedDocuments()
        if isSidebarOpen {
            sidebarPane.sidebar.tree.refresh()
            sidebarPane.sync()
        }
        notice(skipped.isEmpty ? message : "\(message) 고치는 중인 \(skipped.joined(separator: ", "))은 다시 읽지 않았습니다.")
    }

    // 파일이 바뀐 문서를 다시 읽는다. 고치는 중인 문서는 글을 잃지 않도록 그대로 두고 이름을 돌려준다.
    func reloadChangedDocuments() -> [String] {
        var skipped: [String] = []
        for document in documents.items {
            guard let path = document.path?.path, sync?.contains(path) == true, FileManager.default.fileExists(atPath: path),
                  let text = TextFile.read(URL(fileURLWithPath: path)), text != document.savedText else { continue }
            if document.isDirty {
                skipped.append(document.name)
                continue
            }

            if document === current {
                let caret = view.selectedRange().location
                editor.load(text)
                view.setSelectedRange(NSRange(location: min(caret, (view.string as NSString).length), length: 0))
                view.vim?.afterDocumentSwitch()
            } else {
                store(document).load(text)
            }
            document.newline = text.contains("\r\n") ? "\r\n" : "\n"
            document.savedText = document.text
            document.baseHash = RecoveryStore.hash(text)
        }
        applyFontSize()
        for pane in panes { applySyntax(pane) }
        updateTitle()
        return skipped
    }

    // 합치지 못한 것은 직접 해결해야 하므로, 메뉴로 직접 부른 동기화의 실패와 함께 창으로 알린다.
    // 오프라인 같은 일시적인 실패는 상태 줄에만 쓰고, 다음 동기화 때 다시 해 본다.
    func reportSyncError(_ error: Error, asked: Bool = false) {
        let syncError = error as? GitSyncError
        let message = syncError?.message ?? "Git 동기화를 하지 못했습니다: \(error.localizedDescription)"
        if asked || syncError?.isConflict == true { show(message) } else { notice(message) }
    }

    // 끝내기 전에 올리지 않은 저장을 올린다. 너무 오래 걸리면 그대로 끝내고 다음 실행 때 올린다.
    func pushBeforeClosing() {
        guard syncActive, pushPending, let sync else { return }
        pushTimer?.invalidate()
        let done = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            _ = try? sync.commitAndPush()
            done.signal()
        }
        _ = done.wait(timeout: .now() + 15)
    }
}

// 동기화할 수 없으면(글 폴더가 origin이 있는 Git 저장소가 아니면) 동기화 메뉴를 흐리게 둔다.
extension AppDelegate: NSMenuItemValidation {
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if item.action == #selector(syncNow) || item.action == #selector(toggleSync) { return sync != nil }
        return true
    }
}
