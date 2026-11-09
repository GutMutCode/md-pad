import AppKit
import MdPadCore

// 자동 복구: 저장하지 않은 글을 2초마다 복사해 두어서, 프로그램이 꺼지거나 정전이 나도 다음 실행 때 살린다.
// 복사본은 그냥 .md 파일이라 프로그램이 망가져도 다른 편집기로 열 수 있다. 원본 파일은 저장할 때만 바뀐다.
extension AppDelegate {
    static var recoveryFolder: URL { dataFolder.appendingPathComponent("recovery") }

    func recovery(_ document: OpenDocument) -> RecoveryStore {
        if let store = recoveries[ObjectIdentifier(document)] { return store }
        let store = RecoveryStore(AppDelegate.recoveryFolder)
        store.onErrorChanged = { [weak self] in DispatchQueue.main.async { self?.updateTitle() } }
        recoveries[ObjectIdentifier(document)] = store
        return store
    }

    // 복사본을 쓰지 못하면(디스크가 가득 찬 경우 등) 제목 표시줄에 알린다.
    var recoveryFailed: Bool {
        recoveries.values.contains { $0.lastError != nil }
    }

    func scheduleRecoveryCopy() {
        if recoveryTimer?.isValid == true { return }
        recoveryTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: false) { [weak self] _ in
            guard let self, let current = self.current else { return }
            self.saveRecoveryCopy(current)
        }
    }

    func saveRecoveryCopy(_ document: OpenDocument) {
        if document.isDirty {
            recovery(document).save(document.text, RecoveryInfo(document.path?.path, document.newline, document.baseHash))
        } else {
            recovery(document).clear()
        }
    }

    func clearRecovery(_ document: OpenDocument) {
        recoveries[ObjectIdentifier(document)]?.clear()
    }

    // 사용자가 닫기를 확인했을 때만 복사본을 지운다. 묻지 않고 꺼지면 다음 실행 때 복구할 수 있게 남긴다.
    func finishRecovery() {
        recoveryTimer?.invalidate()
        for document in documents.items {
            if closeConfirmed { clearRecovery(document) } else if document.isDirty { saveRecoveryCopy(document) }
            recoveries[ObjectIdentifier(document)]?.dispose()
        }
    }

    // 지난번에 저장하지 못하고 꺼진 글이 있으면 복구할지 묻는다. 복구한 글은 모두 이 창의 문서가 된다.
    func checkRecovery() {
        for orphan in RecoveryStore.findOrphans(AppDelegate.recoveryFolder) {
            if orphan.hasNothingNew() {
                orphan.discard()
                continue
            }

            let alert = NSAlert()
            alert.messageText = "저장하지 않은 글을 찾았습니다."
            alert.informativeText = recoveryQuestion(orphan)
            alert.addButton(withTitle: "복구")
            alert.addButton(withTitle: "다음에 묻기")
            alert.addButton(withTitle: "휴지통으로 버리기")
            switch alert.runModal() {
            case .alertFirstButtonReturn: restoreDocument(orphan)
            case .alertThirdButtonReturn: orphan.discard { (try? FileManager.default.trashItem(at: $0, resultingItemURL: nil)) != nil }
            default: orphan.release()
            }
        }
    }

    func recoveryQuestion(_ orphan: RecoveredDocument) -> String {
        let name = orphan.info.path.map { ($0 as NSString).lastPathComponent } ?? "제목 없음"
        var firstLine = orphan.text.split(separator: "\n").first { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
        if firstLine.count > 60 { firstLine = String(firstLine.prefix(60)) + "…" }

        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let warning = orphan.originalChanged() ? "\n원본 파일이 그 뒤로 바뀌었습니다. 그 내용을 덮어쓰지 않도록 제목 없는 글로 복구합니다.\n" : ""
        return "문서: \(name)\n마지막 기록: \(formatter.string(from: orphan.savedAt))\n길이: \(orphan.text.count)자\n시작: \(firstLine)\n\(warning)"
    }

    func restoreDocument(_ orphan: RecoveredDocument) {
        // 원본이 바뀌었으면 저장이 그 변경을 덮어쓰지 않도록 제목 없는 글로 연다.
        var path = orphan.originalChanged() ? nil : orphan.info.path.map { URL(fileURLWithPath: $0) }
        var original = path == nil ? nil : orphan.readOriginal()

        // 같은 파일을 벌써 열어서 고치고 있으면 그 글을 덮어쓰지 않도록 따로 연다.
        var open = path.flatMap(findDocument)
        if let document = open, document.isDirty {
            (open, path, original) = (nil, nil, nil)
        }

        showDocument(open ?? blankOrNewDocument())
        setDocument(path, orphan.text)
        current.newline = orphan.info.newline
        current.savedText = original ?? ""
        current.baseHash = original.map(RecoveryStore.hash)
        updateTitle()

        // 새 복사본을 다 쓴 뒤에 옛 복사본을 지운다. 글이 어느 쪽에도 없는 순간을 만들지 않는다.
        saveRecoveryCopy(current)
        recovery(current).flush()
        if recovery(current).lastError == nil { orphan.discard() } else { orphan.release() }
    }

    // MARK: 미리보기 켜고 끄기

    // 좁은 화면에서 글 쓰는 칸을 넓힌다. 다음 실행에도 기억한다. 집중 모드 중에는 나갈 때 적용한다.
    @objc func togglePreview() {
        setPreviewShown(!previewShown)
        UserDefaults.standard.set(previewShown, forKey: AppDelegate.previewKey)
        notice(previewShown ? "미리보기를 켰습니다." : "미리보기를 껐습니다.")
        window.makeFirstResponder(view)
    }

    func setPreviewShown(_ shown: Bool) {
        previewShown = shown
        previewMenuItem.state = shown ? .on : .off
        placePreview()
    }

    // 글 옆 칸의 미리보기를 보이고 숨긴다. 따로 띄운 미리보기는 placePreview가 맡는다.
    func showPreviewPane(_ shown: Bool) {
        if shown != preview.isHidden { return }
        if !shown { previewWidthBeforeHiding = preview.frame.width }
        preview.isHidden = !shown
        mainSplit.adjustSubviews()
        guard shown else { return }

        // 앞서 쓰던 폭으로 돌아간다. 꺼진 채로 시작했으면 글과 반씩 나눈다.
        let editorStart = view.enclosingScrollView!.frame.minX
        let width = previewWidthBeforeHiding > 0 ? previewWidthBeforeHiding : (mainSplit.bounds.width - editorStart) / 2
        mainSplit.setPosition(mainSplit.bounds.width - width - mainSplit.dividerThickness, ofDividerAt: 1)
        renderPreview()
    }

    // Space t s는 따라가기를 켜고 끈다. 다시 켜면 마지막으로 쓰던 방식으로 따라간다.
    @objc func togglePreviewFollow() { setPreviewFollow(!previewFollows, atTop: previewFollowsAtTop) }

    // Space t S는 커서 줄을 편집기와 같은 높이에 둘지 맨 위에 둘지 바꾼다. 꺼져 있었으면 켠다.
    @objc func togglePreviewFollowPlace() { setPreviewFollow(true, atTop: !previewFollowsAtTop) }

    @objc func previewFollowOff() { setPreviewFollow(false, atTop: previewFollowsAtTop) }
    @objc func previewFollowSame() { setPreviewFollow(true, atTop: false) }
    @objc func previewFollowTop() { setPreviewFollow(true, atTop: true) }

    // 미리보기가 커서를 따라가는 방식. 끄면 미리보기를 굴려 둔 자리에 그대로 두고, 켜면 바로 커서로 간다.
    // 켰을 때 커서 줄은 편집기에서와 같은 높이나 미리보기 맨 위에 둔다. 다음 실행에도 기억한다.
    func setPreviewFollow(_ follows: Bool, atTop: Bool) {
        let wasFollowing = previewFollows
        previewFollows = follows
        previewFollowsAtTop = atTop
        updatePreviewFollowMenu()
        UserDefaults.standard.set(follows, forKey: AppDelegate.previewFollowKey)
        UserDefaults.standard.set(atTop, forKey: AppDelegate.previewFollowTopKey)
        if follows { followCaret() } else if wasFollowing { preview.stopFollowing() }
        notice(!follows ? "미리보기가 커서를 따라가지 않습니다."
            : atTop ? "미리보기가 커서 줄을 맨 위에 두고 따라갑니다."
            : "미리보기가 커서를 편집기와 같은 높이에서 따라갑니다.")
    }

    func updatePreviewFollowMenu() {
        previewFollowOffMenuItem.state = previewFollows ? .off : .on
        previewFollowSameMenuItem.state = previewFollows && !previewFollowsAtTop ? .on : .off
        previewFollowTopMenuItem.state = previewFollows && previewFollowsAtTop ? .on : .off
    }

    // MARK: 집중 모드

    // 메뉴, 탭, 사이드바, 미리보기를 치우고 글만 가운데에 보여 준다.
    @objc func zenMenu() { toggleZen(fullscreen: false) }
    @objc func zenFullscreenMenu() { toggleZen(fullscreen: true) }

    func toggleZen(fullscreen: Bool) {
        if isZen { exitZen() } else { enterZen(fullscreen: fullscreen) }
    }

    func enterZen(fullscreen: Bool) {
        isZen = true
        zenFullscreen = fullscreen && !window.styleMask.contains(.fullScreen)
        sidebarBeforeZen = isSidebarOpen
        if isSidebarOpen { closeSidebar() }
        placePreview()
        if zenFullscreen { window.toggleFullScreen(nil) }
        applyZenLayout()
        window.makeFirstResponder(view)
        scheduleSessionSave()
    }

    func exitZen() {
        isZen = false
        if zenFullscreen && window.styleMask.contains(.fullScreen) { window.toggleFullScreen(nil) }
        zenFullscreen = false
        // 집중 모드 전에 꺼 두었거나 집중 모드 중에 껐으면 꺼진 채로 돌아온다. 따로 띄운 미리보기 창도 다시 보인다.
        placePreview()
        applyZenLayout()
        if sidebarBeforeZen { openSidebar() }
        scheduleSessionSave()
    }

    // 집중 모드에서 글이 차지하는 폭은 글자 크기의 48배다.
    func applyZenLayout() {
        let width = view.enclosingScrollView?.contentView.bounds.width ?? view.bounds.width
        let side = isZen ? max(12, (width - CGFloat(fontSize) * 48) / 2) : 12
        view.textContainerInset = NSSize(width: side, height: isZen ? 32 : 12)
        updateTabs()
    }

    func windowDidResize(_ notification: Notification) {
        if isZen && (notification.object as? NSWindow) === window { applyZenLayout() }
    }
}
