import AppKit
import MdPadCore

// 자동 복구. 다음 단계에서 채운다.
extension AppDelegate {
    var recoveryFailed: Bool { false }
    func scheduleRecoveryCopy() {}
    func clearRecovery(_ document: OpenDocument) {}
}
