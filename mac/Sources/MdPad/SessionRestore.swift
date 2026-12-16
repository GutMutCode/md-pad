import AppKit
import MdPadCore

// 끝낼 때의 문서, 커서, 사이드바, 집중 모드를 저장했다가 다음에 켤 때 다시 연다.
// 미리보기 설정과 따로 띄운 미리보기 창, 글 작성 창의 자리는 각자 따로 기억한다.
extension AppDelegate {
    static var sessionFile: URL { dataFolder.appendingPathComponent("session.json") }
    static let mainWindowFrameName = "MdPadMain"

    func currentSession() -> Session {
        let saved = documents.items.filter { $0.path != nil }
        return Session(
            documents: saved.map { Session.Document(path: $0.path!.path, caret: $0 === current ? view.selectedRange().location : $0.state.caret) },
            current: saved.firstIndex { $0 === current },
            // 집중 모드는 사이드바를 닫으므로, 나갈 때 다시 열 사이드바를 기억한다.
            sidebarOpen: isZen ? sidebarBeforeZen : isSidebarOpen,
            zen: isZen,
            zenFullscreen: isZen && window.styleMask.contains(.fullScreen)
        )
    }

    // 커서를 옮길 때마다 쓰지 않도록 잠시 모았다가 쓴다. 갑자기 꺼져도 열려 있던 문서는 남는다.
    func scheduleSessionSave() {
        if restoringSession { return }
        sessionTimer?.invalidate()
        sessionTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: false) { [weak self] _ in self?.saveSession() }
    }

    func saveSession() {
        sessionTimer?.invalidate()
        // 대시보드가 열려 있고 문서를 열지 않은 상태에서는 지난 세션 파일(session.json)을 빈 상태로 덮어쓰지 않는다.
        if isDashboardOpen && documents.items.allSatisfy({ $0.path == nil }) { return }
        let session = currentSession()
        if session == savedSession { return }
        // 쓰지 못하면 다음에 다시 쓴다. 글은 자동 복구와 파일에 있으므로 알리지 않는다.
        guard (try? session.save(AppDelegate.sessionFile)) != nil else { return }
        savedSession = session
        if !session.documents.isEmpty { pendingSession = nil }
    }

    func restoreSession() {
        if let saved = Session.load(AppDelegate.sessionFile) { restore(saved) }
    }

    // 없어진 파일은 건너뛰고 알린다. 다시 여는 동안에는 상태를 저장하지 않는다.
    func restore(_ saved: Session) {
        var (session, missing) = saved.existing()
        restoringSession = true
        defer { restoringSession = false }

        for document in session.documents {
            if openFile(URL(fileURLWithPath: document.path)) == nil {
                goTo(min(document.caret, (editor.text as NSString).length), record: false)
            } else {
                missing += 1
            }
        }
        if let index = session.current, let document = findDocument(URL(fileURLWithPath: session.documents[index].path)) { showDocument(document) }
        if session.sidebarOpen {
            openSidebar()
            window.makeFirstResponder(view)
        }
        if session.zen { enterZen(fullscreen: session.zenFullscreen) }
        if missing > 0 { notice("지난번에 열려 있던 파일 \(missing)개를 찾지 못해 열지 않았습니다.") }
    }
}
