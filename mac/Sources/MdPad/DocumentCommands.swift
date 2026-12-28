import AppKit
import MdPadCore

// 한 창의 여러 문서. 문서마다 커서, 접기, 구역만 보기, 실행 취소 기록, 저장 안 한 글이 따로 남는다.
// 파일을 열거나 새 문서를 만들어도 쓰던 문서는 묻지 않고 탭에 남고, 묻는 때는 문서를 닫을 때다.
extension AppDelegate {
    var path: URL? {
        get { current.path }
        set { current.path = newValue }
    }

    func store(_ document: OpenDocument) -> TextViewStore {
        document.state.store as! TextViewStore
    }

    func makeDocument() -> OpenDocument {
        let document = OpenDocument(DocumentState(store: TextViewStore(view)))
        documents.add(document)
        return document
    }

    // 파일이 들어갈 자리. 지금 문서가 손대지 않은 빈 문서면 그 자리를 쓴다.
    func blankOrNewDocument() -> OpenDocument {
        current.isBlank ? current : makeDocument()
    }

    func findDocument(_ url: URL) -> OpenDocument? {
        documents.items.first { $0.path.map { FileTree.samePath($0.standardizedFileURL.path, url.standardizedFileURL.path) } ?? false }
    }

    // 편집기에 문서를 올린다. 내린 문서의 커서, 접힘, 구역만 보기, 실행 취소 기록은 그대로 남는다.
    func showDocument(_ document: OpenDocument) {
        if isDashboardOpen { hideDashboard(focusEditor: true) }
        if document === current { return }

        // 찾기 창의 후보는 지금 문서의 것이므로 다른 문서로 가면 닫는다.
        if picker.isOpen { picker.close() }

        // 조합 중인 글자가 다른 문서로 들어가지 않게 지금 문서에 넣는다.
        if view.hasMarkedText() { view.unmarkText() }
        saveRecoveryCopy(current)
        recoveryTimer?.invalidate()
        // 글을 바꿔 끼우고, 접힘과 커서를 되살리고, 색을 입히는 걸음마다 글자를 다시 놓으면 한문처럼 놓기 느린 글에서
        // 눈에 띄게 늦다. 다 바꾼 뒤에 한 번만 놓는다.
        let shown = view!
        shown.defersLayout = true
        current = document
        documents.use(document)
        editor.switchTo(document.state)
        view.vim?.afterDocumentSwitch()
        afterDocumentShown()
        shown.endDeferredLayout()
    }

    // 사용자가 다른 문서로 갈 때. Ctrl+O로 돌아올 수 있다.
    func goToDocument(_ document: OpenDocument) {
        if document === current { return }
        view.vim?.recordJump()
        showDocument(document)
    }

    // 편집기가 보여 주는 글을 그 문서의 것으로 바꾼다.
    func show(storeOf document: DocumentState) {
        guard let store = document.store as? TextViewStore, view.textStorage !== store.storage else { return }
        layout.replaceTextStorage(store.storage)
        applyFontSize()
    }

    func afterDocumentShown() {
        // 문서가 이미지 파일이면 그 문서를 띄운 칸마다 그림을 덮는다.
        for pane in panes { pane.showImage() }
        refreshReadingMarks()
        scheduleSessionSave()
        refreshSidebarDocument()
        updateTitle()
        layout.refresh()
        applyHighlights()
        applySyntax()
        if findBar.isOpen {
            findBar.current = -1
            findBar.update(jumpFromOrigin: false)
        }
    }

    func setDocument(_ url: URL?, _ text: String) {
        if isDashboardOpen { hideDashboard(focusEditor: true) }
        current.path = url
        current.newline = text.contains("\r\n") ? "\r\n" : "\n"
        editor.load(text)
        current.savedText = current.text
        current.baseHash = url == nil ? nil : RecoveryStore.hash(text)
        externalSkippedHashes.removeValue(forKey: ObjectIdentifier(current))
        scheduleRecoveryCopy()
        view.vim?.reset()
        afterDocumentShown()
        updateFileWatch()
    }

    // 지금 문서를 제목 없는 새 글로 바꾼다. 자체 검사가 쓴다.
    func load(_ text: String) {
        setDocument(nil, text)
    }

    // 파일을 열고, 열지 못하면 알린다.
    func open(_ url: URL) {
        if let problem = openFile(url) { show(problem) }
    }

    // 파일을 연다. 이미 열려 있으면 그 문서로 간다. 열지 못한 이유가 있으면 돌려준다.
    func openFile(_ url: URL) -> String? {
        let url = url.standardizedFileURL
        if let open = findDocument(url) {
            showDocument(open)
            return nil
        }

        if MarkdownImages.isImageFile(url.path) {
            guard FileManager.default.fileExists(atPath: url.path) else { return "파일을 열 수 없습니다. 그런 파일이 없습니다." }
            openImage(url)
            return nil
        }

        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            return "파일을 열 수 없습니다. \(error.localizedDescription)"
        }
        // 다른 인코딩을 열어 저장하면 원본이 망가질 수 있다.
        guard let text = TextFile.decode(data) else { return "UTF-8 텍스트 파일이 아니라 열지 않았습니다." }

        showDocument(blankOrNewDocument())
        setDocument(url, text)
        editor.folds.restore(FoldMemory.locate(editor.text, foldMemory.folds(for: url.path)))
        AppDelegate.recentFiles.add(url.path)
        return nil
    }

    // 이미지 파일을 문서로 연다. 칸에는 그림을 보여 주고(EditorPane.showImage), 글은 비어 있으며 저장하지 않는다.
    func openImage(_ url: URL) {
        let document = blankOrNewDocument()
        showDocument(document)
        document.isImage = true
        setDocument(url, "")
        AppDelegate.recentFiles.add(url.path)
    }

    // 문서의 지금 접힘을 기억한다. 칸에 띄워 둔 문서는 그 칸의 접힘을 쓴다.
    func rememberFolds(_ document: OpenDocument) {
        guard let path = document.path?.path else { return }
        let folds = panes.first { $0.document === document }?.editor.folds.closedInDocument ?? document.state.closedFolds
        foldMemory.remember(path, FoldMemory.describe(store(document).text, folds))
    }

    // Vim의 :e처럼, 없는 파일이면 그 이름의 빈 문서를 연다. 파일은 저장할 때 생긴다.
    func openOrCreate(_ url: URL) -> String? {
        let url = url.standardizedFileURL
        if FileManager.default.fileExists(atPath: url.path) || findDocument(url) != nil { return openFile(url) }

        showDocument(blankOrNewDocument())
        setDocument(url, "")
        return nil
    }

    @objc func newDocument() {
        if isDashboardOpen {
            hideDashboard(focusEditor: true)
            return
        }
        if current.isBlank { return }
        view.vim?.recordJump()
        showDocument(makeDocument())
    }

    @objc func showOpenPanel() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        for url in panel.urls {
            view.vim?.recordJump()
            open(url)
        }
    }

    @objc func saveDocument() {
        _ = save(current)
    }

    @objc func saveDocumentAs() {
        _ = saveAs(current)
    }

    func save() -> Bool {
        save(current)
    }

    func save(_ document: OpenDocument) -> Bool {
        if refuseToSaveImage(document) { return true }
        guard let url = document.path else { return saveAs(document) }
        return writeFile(document, url)
    }

    // 이미지 파일을 연 문서는 저장할 글이 없다. 저장하면 그림 파일이 빈 글로 덮어써진다.
    func refuseToSaveImage(_ document: OpenDocument) -> Bool {
        guard document.isImage else { return false }

        // Vim은 저장 명령 뒤에 "저장했습니다."를 적으므로, 그 뒤에 알려야 이 말이 남는다.
        DispatchQueue.main.async { [weak self] in self?.notice("이미지는 저장하지 않습니다.") }
        return true
    }

    func saveAs(_ document: OpenDocument) -> Bool {
        if refuseToSaveImage(document) { return true }

        // 어느 글을 저장하는지 보이도록 그 문서를 올린다.
        showDocument(document)
        let panel = NSSavePanel()
        panel.nameFieldStringValue = document.path?.lastPathComponent ?? "제목 없음.md"
        // 처음 저장하는 글은 글 폴더에 둔다.
        panel.directoryURL = document.path?.deletingLastPathComponent() ?? NotesFolder.ensure()
        guard panel.runModal() == .OK, let url = panel.url else { return false }

        // 다른 문서에 열려 있는 파일을 덮어쓰면 그 문서의 글과 파일이 어긋난다.
        if let taken = findDocument(url), taken !== document {
            show("'\(taken.name)'은 다른 문서로 열려 있어 덮어쓰지 않았습니다. 그 문서를 먼저 닫으세요.")
            return false
        }
        return writeFile(document, url)
    }

    // 접기와 구역만 보기는 화면에서 숨길 뿐이라 항상 문서 전체를 저장한다.
    func writeFile(_ document: OpenDocument, _ url: URL) -> Bool {
        // 어느 길로 왔든 그림 파일에는 글을 쓰지 않는다.
        if document.isImage { return true }

        let text = document.text

        // 편집 중 섞인 줄바꿈을 원래 파일의 방식(LF 또는 CRLF)으로 맞춘다.
        let content = document.fileContent(text)

        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(content.utf8).write(to: url, options: .atomic)
        } catch {
            show("파일을 저장할 수 없습니다.\n\(error.localizedDescription)")
            return false
        }

        let pathChanged = url != document.path
        if pathChanged {
            document.path = url
            AppDelegate.recentFiles.add(url.path)
        }
        document.savedText = text
        document.baseHash = RecoveryStore.hash(text)
        externalSkippedHashes.removeValue(forKey: ObjectIdentifier(document))
        clearRecovery(document)
        updateTitle()
        if pathChanged { updateFileWatch() }
        pushLater(url.path)
        refreshReadingMarks()
        return true
    }

    // 저장하지 않은 변경이 있으면 저장 여부를 묻는다. 하던 동작을 계속해도 되면 true.
    func confirmDiscard(_ document: OpenDocument) -> Bool {
        if !document.isDirty { return true }

        // 어느 글을 묻는지 보이도록 그 문서를 올린다.
        showDocument(document)
        let alert = NSAlert()
        alert.messageText = "변경 내용을 '\(document.name)'에 저장할까요?"
        alert.informativeText = "저장하지 않으면 변경 내용을 잃습니다."
        alert.addButton(withTitle: "저장")
        alert.addButton(withTitle: "취소")
        alert.addButton(withTitle: "저장 안 함")
        switch alert.runModal() {
        case .alertFirstButtonReturn: return save(document)
        case .alertSecondButtonReturn: return false
        default: return true
        }
    }

    @objc func closeCurrentDocument() {
        closeDocument(current)
    }

    func closeDocument(_ document: OpenDocument) {
        if confirmDiscard(document) { removeDocument(document) }
    }

    // 지금 문서 말고 모두 닫는다(Doom의 SPC b O). 저장하지 않은 문서는 하나씩 보여 주며 묻고, 취소하면 거기서 멈춘다.
    @objc func closeOtherDocuments() {
        let keep = current!
        let closed = closeDocuments(documents.items.filter { $0 !== keep })
        if !keep.state.isClosed && current !== keep { goToDocument(keep) }
        notice(closed == 0 ? "닫을 다른 문서가 없습니다." : "다른 문서 \(closed)개를 닫았습니다.")
    }

    // 모든 문서를 닫는다(Doom의 SPC b K). 다 닫으면 빈 문서가 남는다.
    @objc func closeAllDocuments() {
        let closed = closeDocuments(documents.items)
        notice("문서 \(closed)개를 닫았습니다.")
    }

    // 차례대로 닫고 닫은 수를 돌려준다. 저장할지 물었을 때 취소하면 남은 문서는 그대로 둔다.
    func closeDocuments(_ list: [OpenDocument]) -> Int {
        var closed = 0
        for document in list {
            guard confirmDiscard(document) else { break }
            removeDocument(document)
            closed += 1
        }
        return closed
    }

    // 묻지 않고 문서를 닫는다. 마지막 문서면 빈 문서가 그 자리에 온다.
    func removeDocument(_ document: OpenDocument) {
        rememberFolds(document)
        if document === current { showDocument(documents.other ?? makeDocument()) }
        // 다른 칸에 띄운 문서면 그 칸에는 지금 문서를 띄운다.
        for pane in panes where pane !== focused && pane.document === document {
            pane.show(current)
            focused.store.view = view
            applyHighlights(pane)
            applySyntax(pane)
        }

        document.state.isClosed = true
        clearRecovery(document)
        // 닫은 문서의 복구 저장소도 뺀다. 남겨 두면 그 문서가 있던 메모리 자리에 새 문서가 생겼을 때
        // ObjectIdentifier가 같아 옛 저장소를 이어 쓰고, 지운 잠금 파일 때문에 살아 있는 글을 복구 대상으로 본다.
        recoveries.removeValue(forKey: ObjectIdentifier(document))?.dispose()
        externalSkippedHashes.removeValue(forKey: ObjectIdentifier(document))
        documents.remove(document)
        updateFileWatch()
        updateTitle()
        scheduleSessionSave()
    }

    func cycleDocument(_ direction: Int) {
        if let next = documents.next(direction) { goToDocument(next) } else { view.vim?.showMessage("열린 문서가 하나뿐입니다.") }
    }

    @objc func nextDocument() { cycleDocument(1) }
    @objc func previousDocument() { cycleDocument(-1) }

    func goToOtherDocument() {
        if let other = documents.other { goToDocument(other) } else { view.vim?.showMessage("열린 문서가 하나뿐입니다.") }
    }

    @objc func pickDocument() {
        let items = documents.byRecentUse().map {
            PickerItem(($0.isDirty ? "*" : "") + $0.name, $0.path?.deletingLastPathComponent().path ?? "", $0)
        }
        picker.open("문서 목록", items: items) { [unowned self] item, _ in
            if let document = item?.value as? OpenDocument { goToDocument(document) }
        }
    }

    // 창을 닫을 때 저장하지 않은 문서를 지금 문서부터 하나씩 묻는다. 하나라도 취소하면 창을 닫지 않고, 그때까지 고친 글도 모두 남는다.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        // 끝내며 올리기를 마쳤으면 다시 묻지 않고 닫는다.
        if closingPushDone { return true }
        if closingOverlay != nil {
            closingOverlay?.skip()
            return false
        }
        let order = [current!] + documents.items.filter { $0 !== current }
        for document in order where !confirmDiscard(document) { return false }
        closeConfirmed = true
        // 올릴 글이 있으면 올리는 중임을 보여 주고, 다 올린 뒤에 닫는다.
        if pushThenClose({ [weak self] in
            self?.closingPushDone = true
            self?.window.close()
        }) { return false }
        return true
    }

    // MARK: 탭

    // 문서가 둘 이상일 때만 탭을 보여 준다.
    @objc func tabMenuChosen(_ sender: NSMenuItem) {
        guard let (document, action) = sender.representedObject as? (OpenDocument, String) else { return }
        switch action {
        case "close": closeDocument(document)
        case "others":
            goToDocument(document)
            closeOtherDocuments()
        default: closeAllDocuments()
        }
        window.makeFirstResponder(view)
    }

    func updateTabs() {
        let documents = self.documents.items
        tabs.isHidden = documents.count < 2 || isZen
        updateTitleStrip()
        guard !tabs.isHidden else { return }

        let labels = documents.map { ($0.isDirty ? "*" : "") + $0.name }
        if labels == tabLabels && tabs.arrangedSubviews.count == documents.count * 2 {
            for (index, document) in documents.enumerated() {
                (tabs.arrangedSubviews[index * 2] as? NSButton)?.state = document === current ? .on : .off
            }
            return
        }

        tabLabels = labels
        tabs.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for (index, document) in documents.enumerated() {
            let tab = NSButton(title: labels[index], target: self, action: #selector(tabClicked(_:)))
            tab.setButtonType(.pushOnPushOff)
            tab.bezelStyle = .recessed
            tab.controlSize = .small
            tab.tag = index
            tab.state = document === current ? .on : .off
            tab.toolTip = document.path?.path ?? document.name
            // 오른쪽 클릭 메뉴. "다른 문서 모두 닫기"는 누른 탭을 남긴다.
            let menu = NSMenu()
            for (title, action) in [("닫기", "close"), ("다른 문서 모두 닫기", "others"), ("모든 문서 닫기", "all")] {
                let item = NSMenuItem(title: title, action: #selector(tabMenuChosen(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = (document, action)
                menu.addItem(item)
            }
            tab.menu = menu
            let close = NSButton(title: "×", target: self, action: #selector(tabCloseClicked(_:)))
            close.isBordered = false
            close.controlSize = .small
            close.tag = index
            close.toolTip = "문서 닫기"
            tabs.addArrangedSubview(tab)
            tabs.addArrangedSubview(close)
        }
    }

    @objc func tabClicked(_ sender: NSButton) {
        if sender.tag < documents.items.count { goToDocument(documents.items[sender.tag]) }
        window.makeFirstResponder(view)
        updateTabs()
    }

    @objc func tabCloseClicked(_ sender: NSButton) {
        if sender.tag < documents.items.count { closeDocument(documents.items[sender.tag]) }
        window.makeFirstResponder(view)
    }
}
