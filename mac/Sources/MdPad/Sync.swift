import AppKit
import MdPadCore

// 글 폴더의 Git 동기화(GitSync). Windows의 MainWindow.Sync.cs와 같다.
// 앱이 앞으로 올 때 받아 오고, 글 폴더의 파일을 저장했으면 글쓰기를 멈췄을 때, 다른 앱으로 넘어갔을 때,
// 끝낼 때 커밋해서 올린다. 저장할 때마다 올리면 커밋이 1~2분마다 생겨 기록이 잘게 쪼개지므로 저장과 올리기를 떼어 둔다.
// 파일 메뉴에서 끄고 켜며, 다음 실행에도 기억한다.
extension AppDelegate {
    static let gitSyncKey = "GitSync"
    // 마지막 저장 뒤 이만큼 더 저장이 없으면(글쓰기를 멈췄으면) 올린다.
    static let pushDelay: TimeInterval = 300
    // 다른 앱으로 넘어가고 이만큼 돌아오지 않으면 올린다. 잠깐 다른 앱을 보고 오는 것으로는 올리지 않는다.
    static let leavePushDelay: TimeInterval = 60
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


    // 글 폴더 안의 파일을 저장하거나 만들거나 옮기거나 지웠다. 이런 일이 pushDelay 동안 멈추면 올린다.
    func pushLater(_ path: String) {
        guard syncActive, sync!.contains(path) else { return }
        pushPending = true
        leaveTimer?.invalidate()
        pushTimer?.invalidate()
        pushTimer = Timer.scheduledTimer(withTimeInterval: AppDelegate.pushDelay, repeats: false) { [weak self] _ in self?.pushNow() }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        // 다른 프로그램에서 글이나 그림을 바꿨을 수 있다. 바뀌었으면 다시 읽는다.
        checkExternalChanges()
        // 돌아왔으면 넘어갈 때 잡아 둔 올리기는 그만두고, 글쓰기를 멈췄을 때 올리기로 둔다.
        leaveTimer?.invalidate()
        guard Date().timeIntervalSince(lastPull) >= AppDelegate.pullInterval else { return }
        // 켜고 처음에는 앱이 꺼져 있는 동안 바뀐 글과 지난번에 못 올린 커밋도 올린다.
        if lastPull == .distantPast { pushNow() } else { pullNow() }
    }

    func applicationDidResignActive(_ notification: Notification) {
        guard syncActive, pushPending else { return }
        leaveTimer?.invalidate()
        leaveTimer = Timer.scheduledTimer(withTimeInterval: AppDelegate.leavePushDelay, repeats: false) { [weak self] _ in self?.pushNow() }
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
        pushTimer?.invalidate()
        leaveTimer?.invalidate()
        if syncBusy {
            // 받는 중이면 끝난 뒤에 다시 한다. 메뉴로 직접 부른 동기화는 그렇다고 알린다.
            if force { notice("받는 중입니다. 끝나면 바로 맞춥니다.") }
            DispatchQueue.main.asyncAfter(deadline: .now() + (force ? 1 : 5)) { [weak self] in
                guard let self, force || pushPending else { return }
                pushNow(force: force)
            }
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

    // 글 폴더에서 파일이 바뀐 문서를 다시 읽는다. 고치는 중인 문서는 글을 잃지 않도록 그대로 두고 이름을 돌려준다.
    func reloadChangedDocuments() -> [String] {
        reloadChanged { [sync] in $0.path.map { sync?.contains($0.path) == true } ?? false }.skipped
    }

    // wanted가 고른 문서 가운데 파일이 바뀐 것을 다시 읽는다. 다시 읽은 문서와, 고치는 중이라 그대로 둔 문서의 이름을 돌려준다.
    func reloadChanged(where wanted: (OpenDocument) -> Bool) -> (reloaded: [OpenDocument], skipped: [String]) {
        var reloaded: [OpenDocument] = []
        var skipped: [String] = []
        for document in documents.items where !document.isImage && wanted(document) {
            guard let path = document.path?.path, FileManager.default.fileExists(atPath: path),
                  let text = TextFile.read(URL(fileURLWithPath: path)), !document.isSavedAs(text) else { continue }
            if document.isDirty || (document === current && view.hasMarkedText()) {
                skipped.append(document.name)
                continue
            }

            let showing = panes.filter { $0.document === document }
            let savedViews = showing.map { (pane: $0, caret: $0.view.selectedRange().location, origin: $0.scroll.contentView.bounds.origin) }
            for pane in showing { pane.editor.showEverything() }
            document.state.closedFolds.removeAll()
            document.state.narrowRange = nil
            document.state.marks.removeAll()
            store(document).load(text)
            let length = store(document).text.length
            for item in savedViews {
                item.pane.view.setSelectedRange(NSRange(location: min(item.caret, length), length: 0))
                item.pane.layout.refresh()
                item.pane.lineNumbers.refresh()
                item.pane.scroll.contentView.scroll(to: item.origin)
                item.pane.scroll.reflectScrolledClipView(item.pane.scroll.contentView)
            }
            if document === current { view.vim?.afterDocumentSwitch() }

            document.newline = text.contains("\r\n") ? "\r\n" : "\n"
            document.savedText = document.text
            document.baseHash = RecoveryStore.hash(text)
            clearRecovery(document)
            externalSkippedHashes.removeValue(forKey: ObjectIdentifier(document))
            reloaded.append(document)
        }
        guard !reloaded.isEmpty else { return (reloaded, skipped) }
        applyFontSize()
        for pane in panes {
            applyHighlights(pane)
            applySyntax(pane)
        }
        updateTitle()
        updateStatus()
        updatePaneLabels()
        return (reloaded, skipped)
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
        leaveTimer?.invalidate()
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

// 파일 메뉴의 "Git 동기화 설정…". 터미널 없이 글 폴더를 고르고 원격 저장소와 잇는다(GitSetup).
extension AppDelegate {
    static let notesFolderKey = NotesFolder.settingsKey

    // 켤 때 사용자가 고른 글 폴더를 읽어 둔다. 자가 검사는 사용자의 설정을 쓰지 않는다.
    static func loadNotesFolder() {
        guard !CommandLine.arguments.contains("--self-test") else { return }
        NotesFolder.chosen = UserDefaults.standard.string(forKey: notesFolderKey)
    }

    @objc func showSyncSetup() {
        let folderField = NSTextField(string: NotesFolder.current.path)
        let remoteField = NSTextField(string: "")
        remoteField.placeholderString = "https://github.com/이름/notes.git"
        remoteField.stringValue = GitSetup.remote(NotesFolder.current.path) ?? ""
        let author = GitSetup.identity(NotesFolder.current.path)
        let nameField = NSTextField(string: author.name)
        let emailField = NSTextField(string: author.email)
        nameField.placeholderString = "커밋에 쓸 이름"
        emailField.placeholderString = "커밋에 쓸 이메일"
        let choose = NSButton(title: "고르기…", target: nil, action: nil)
        let chooser = FolderChooser(field: folderField)
        choose.target = chooser
        choose.action = #selector(FolderChooser.choose)
        let hint = NSTextField(wrappingLabelWithString: "주소를 비워 두면 글 폴더만 바꿉니다. 글 폴더가 비어 있으면 원격 저장소의 글을 받아 오고, 글이 있으면 그 글을 원격 저장소에 올립니다. 비공개 저장소는 미리 로그인해 두어야 합니다.")
        hint.textColor = .secondaryLabelColor
        hint.font = .systemFont(ofSize: 11)
        // 줄을 바꿔 다 보이도록 폭을 정해 둔다. 정하지 않으면 한 줄로 잘린다.
        hint.preferredMaxLayoutWidth = 480

        for field in [folderField, remoteField, nameField, emailField] { field.widthAnchor.constraint(equalToConstant: 340).isActive = true }
        let grid = NSGridView(views: [
            [NSTextField(labelWithString: "글 폴더"), folderField, choose],
            [NSTextField(labelWithString: "원격 저장소"), remoteField, NSGridCell.emptyContentView],
            [NSTextField(labelWithString: "이름"), nameField, NSGridCell.emptyContentView],
            [NSTextField(labelWithString: "이메일"), emailField, NSGridCell.emptyContentView],
        ])
        grid.rowSpacing = 8
        grid.columnSpacing = 8
        let stack = NSStackView(views: [grid, hint])
        stack.orientation = .vertical
        stack.alignment = .leading
        hint.widthAnchor.constraint(equalToConstant: 480).isActive = true
        stack.frame = NSRect(x: 0, y: 0, width: 520, height: 180)
        stack.layoutSubtreeIfNeeded()
        stack.frame.size = stack.fittingSize

        let alert = NSAlert()
        alert.messageText = "Git 동기화 설정"
        alert.informativeText = "글 폴더를 Git 원격 저장소와 이어 여러 컴퓨터에서 같은 글을 씁니다."
        alert.accessoryView = stack
        alert.addButton(withTitle: "설정")
        alert.addButton(withTitle: "취소")
        alert.window.initialFirstResponder = remoteField
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        _ = chooser
        applySyncSetup(folder: folderField.stringValue, remote: remoteField.stringValue, name: nameField.stringValue, email: emailField.stringValue) { [weak self] problem in
            if let problem { self?.show(problem) }
        }
    }

    // 글 폴더를 바꾸고, 주소가 있으면 원격 저장소와 잇는다. 끝나면 문제를 알린다(없으면 nil).
    func applySyncSetup(folder: String, remote: String, name: String, email: String, done: @escaping (String?) -> Void) {
        let folder = FileTreeModel.normalize((folder.trimmingCharacters(in: .whitespaces) as NSString).expandingTildeInPath)
        guard !folder.isEmpty, folder != "/" else { return done("글 폴더를 고르세요.") }
        // 기본 자리를 고르면 따로 기억하지 않는다.
        let chosen = folder == FileTreeModel.normalize(NotesFolder.standard.path) ? nil : folder

        func finish(_ message: String) {
            NotesFolder.chosen = chosen
            if !CommandLine.arguments.contains("--self-test") { UserDefaults.standard.set(chosen, forKey: AppDelegate.notesFolderKey) }
            _ = NotesFolder.ensure()
            sync = GitSync.at(NotesFolder.current.path)
            if sync != nil && !syncOn {
                syncOn = true
                UserDefaults.standard.set(true, forKey: AppDelegate.gitSyncKey)
            }
            updateSyncMenu()
            if isSidebarOpen { openNotesFolder() }
            updateFileWatch()
            notice(message)
            done(nil)
        }

        guard !remote.trimmingCharacters(in: .whitespaces).isEmpty else {
            return finish("글 폴더를 \(folder)로 바꿨습니다.")
        }
        notice("Git 동기화를 준비하는 중…")
        syncBusy = true
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try GitSetup.prepare(folder: folder, remote: remote, name: name, email: email) }
            DispatchQueue.main.async { [self] in
                syncBusy = false
                switch result {
                case .success(.cloned): finish("원격 저장소의 글을 \(folder)로 받았습니다. 이제 자동으로 동기화합니다.")
                case .success(.created): finish("\(folder)의 글을 원격 저장소에 올렸습니다. 이제 자동으로 동기화합니다.")
                case .success(.connected): finish("\(folder)를 원격 저장소와 이었습니다. 이제 자동으로 동기화합니다.")
                case .failure(let error):
                    notice("")
                    done((error as? GitSyncError)?.message ?? error.localizedDescription)
                }
            }
        }
    }
}

// 설정 창의 "고르기…". 글 폴더로 쓸 폴더를 고른다.
final class FolderChooser: NSObject {
    let field: NSTextField

    init(field: NSTextField) {
        self.field = field
    }

    @objc func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = URL(fileURLWithPath: field.stringValue)
        panel.prompt = "글 폴더로"
        if panel.runModal() == .OK, let url = panel.url { field.stringValue = url.path }
    }
}
