import AppKit
import MdPadCore

// 자동 복구. 다음 단계에서 채운다.
extension AppDelegate {
    var recoveryFailed: Bool { false }
    func scheduleRecoveryCopy() {}
    func clearRecovery(_ document: OpenDocument) {}
    func saveRecoveryCopy(_ document: OpenDocument) {}
    func openKeySearch() { notice("단축키 찾기는 아직 Mac 앱에 없습니다.") }
}
