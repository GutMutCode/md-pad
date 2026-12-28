import AppKit
import MdPadCore

// 장면의 버전(SceneVersions): 지금 글을 버전으로 남기고, 남긴 버전을 오른쪽 칸에 띄워 다른 곳을 칠한다.
// Windows의 MainWindow.Versions.cs와 같다.
extension AppDelegate {
    @objc func saveVersion() {
        if current.isImage { return }
        guard let source = current.path?.path else {
            notice("문서를 저장해야 버전을 남길 수 있습니다.")
            return
        }
        if SceneVersions.isVersion(source) {
            notice("남겨 둔 버전입니다. 원래 글에서 쓰세요.")
            return
        }

        // 구역만 보기 중에도 문서 전체에서 장면을 찾는다.
        let text = current.text as NSString
        let scene = SceneVersions.sceneAt(text, editor.selectionStart + editor.base)
        let body = text.substring(with: NSRange(location: scene.start, length: scene.length))
        do {
            let (version, added) = try SceneVersions.save(source: source, title: scene.title, text: body, now: Date())
            if !added {
                notice("마지막 버전과 같아 새로 남기지 않았습니다: \(scene.title)")
                return
            }
            pushLater(version.path)
            refreshSidebarFiles()
            notice("버전을 남겼습니다: \(scene.title)")
        } catch {
            show("버전을 남길 수 없습니다.\n\(error.localizedDescription)")
        }
    }

    // 남긴 버전을 고르면 오른쪽 칸에 띄운다. 지금 장면의 버전이 먼저 나온다. 버전을 보는 중이면 다른 버전과 견준다.
    @objc func compareVersion() {
        guard !current.isImage, let path = current.path?.path else {
            notice("저장한 문서에서 쓸 수 있습니다.")
            return
        }
        let source = SceneVersions.sourceOf(path) ?? path
        let here: String
        if let shown = SceneVersions.read(path), SceneVersions.isVersion(path) {
            here = shown.title
        } else {
            let scene = SceneVersions.sceneAt(current.text as NSString, editor.selectionStart + editor.base)
            here = SceneVersions.safeTitle(scene.title)
        }

        let versions = SceneVersions.list(source).filter { !FileTree.samePath($0.path, path) }
        if versions.isEmpty {
            notice("견줄 버전이 없습니다. 고쳐 쓰기 전에 ⌥⌘V로 남기세요.")
            return
        }

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "MM-dd HH:mm"
        let ordered = versions.sorted { a, b in
            let aHere = a.title == here ? 0 : 1
            let bHere = b.title == here ? 0 : 1
            if aHere != bHere { return aHere < bHere }
            return a.time > b.time
        }
        let items = ordered.map { version in
            PickerItem(
                "\(formatter.string(from: version.time))  \(version.title.replacingOccurrences(of: "_", with: " "))",
                version.title == here ? "이 장면" : "",
                version.path
            )
        }
        picker.open("버전과 견주기", items: items) { [unowned self] item, _ in
            if let versionPath = item?.value as? String, let problem = compareWith(versionPath) { notice(problem) }
        }
    }

    // 지금 문서의 오른쪽 칸에 버전을 띄우고 다른 곳을 칠한다. 이미 견주는 중이면 그 칸의 버전만 바꾼다. 잘못되면 까닭을 돌려준다.
    @discardableResult
    func compareWith(_ versionPath: String) -> String? {
        let left = focused!
        let document = current!
        let right = comparePair.flatMap { before in panes.first { $0 !== left && $0.document === before.right } }
        let problem: String?
        if let right {
            usePane(right)
            problem = openPath(versionPath)
        } else {
            problem = splitPane(sideBySide: true, path: versionPath)
        }

        if problem == nil {
            let title = SceneVersions.read(versionPath)?.title ?? SceneVersions.whole
            comparePair = (document, current, title)
        }
        enterPane(left)
        refreshCompare()
        return problem
    }

    // 두 문서가 다 화면에 있을 때만 칠한다. 하나라도 치우면 그만둔다.
    func refreshCompare() {
        if let pair = comparePair,
           pair.left !== pair.right,
           panes.contains(where: { $0.document === pair.left }),
           panes.contains(where: { $0.document === pair.right }) {
            let leftText = pair.left.text as NSString
            let rightText = pair.right.text as NSString
            let isVersion = pair.left.path.map { SceneVersions.isVersion($0.path) } ?? false
            let (start, length) = isVersion ? (0, leftText.length) : SceneVersions.counterpart(leftText, title: pair.title)
            let slice = leftText.substring(with: NSRange(location: start, length: length)) as NSString
            let diff = TextDiff.changes(slice, rightText)
            let inLeft = diff.first.map { NSRange(location: $0.location + start, length: $0.length) }
            let inRight = diff.second
            for pane in panes {
                let marks = pane.document === pair.left ? inLeft : (pane.document === pair.right ? inRight : [])
                if pane.setChangeMarks(marks) { applyHighlights(pane) }
            }
            return
        }
        comparePair = nil
        for pane in panes {
            if pane.setChangeMarks([]) { applyHighlights(pane) }
        }
    }

    // 고치는 동안에는 잠시 멈췄을 때 다시 맞춘다.
    func refreshCompareSoon() {
        guard comparePair != nil else { return }
        compareTimer?.invalidate()
        compareTimer = Timer.scheduledTimer(withTimeInterval: 0.3, repeats: false) { [weak self] _ in
            self?.refreshCompare()
        }
    }

    // AI가 부른다: 원래 글을 열고 그 장면으로 간 뒤 버전을 나란히 띄운다.
    func bridgeCompare(_ path: String?) -> BridgeResponse {
        guard let url = bridgeURL(path),
              let source = SceneVersions.sourceOf(url.path),
              let version = SceneVersions.read(url.path),
              FileManager.default.fileExists(atPath: url.path) else {
            return .failure("남겨 둔 버전 파일이 아닙니다.")
        }

        if picker.isOpen { picker.close() }
        if isDashboardOpen { hideDashboard(focusEditor: true) }
        if let pair = comparePair, let left = panes.first(where: { $0.document === pair.left }) { usePane(left) }
        if let problem = openPath(source) ?? compareWith(url.path) { return .failure(problem) }

        editor.widen()
        let start = SceneVersions.counterpart(editor.text, title: version.title).start
        goTo(start, record: false)

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "MM-dd HH:mm"
        return BridgeResponse(
            ok: true,
            message: "왼쪽은 지금 글, 오른쪽은 \(formatter.string(from: version.time)) 버전입니다. 다른 곳을 칠했습니다.",
            path: source,
            name: current.name
        )
    }
}
