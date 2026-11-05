import Foundation

// 새 글을 저장하는 기본 폴더. 문서 폴더 안의 MdPad이고, 문서 폴더가 OneDrive 안에 있으면 홈 폴더 안의 MdPad다.
// Mac의 OneDrive는 ~/Library/CloudStorage/OneDrive-*에 있고, 폴더 백업을 켜면 문서 폴더가 그 안으로 옮겨진다.
// 글 폴더를 Git으로 관리하면 OneDrive가 .git을 동기화하다 충돌을 낼 수 있어서 피한다. Windows의 NotesFolder와 같다.
public enum NotesFolder {
    static let name = "MdPad"

    // documents는 링크를 따라간 실제 경로다. "OneDrive"로 시작하는 폴더(OneDrive-개인, OneDrive-회사 등) 안이면 피한다.
    public static func choose(documents: String, home: String) -> String {
        let synced = documents.split(separator: "/").contains { $0.lowercased().hasPrefix("onedrive") }
        return ((documents.isEmpty || synced ? home : documents) as NSString).appendingPathComponent(name)
    }

    // 확인 프로그램과 자체 검사가 사용자의 폴더를 건드리지 않도록 MDPAD_NOTES_DIR로 폴더를 바꿀 수 있다.
    public static var current: URL {
        if let custom = ProcessInfo.processInfo.environment["MDPAD_NOTES_DIR"], !custom.isEmpty {
            return URL(fileURLWithPath: custom, isDirectory: true)
        }
        let files = FileManager.default
        let documents = files.urls(for: .documentDirectory, in: .userDomainMask).first?.resolvingSymlinksInPath().path ?? ""
        return URL(fileURLWithPath: choose(documents: documents, home: files.homeDirectoryForCurrentUser.path), isDirectory: true)
    }

    // 대화 상자와 사이드바가 그 폴더에서 시작하도록 없으면 만든다. 만들지 못하면 홈 폴더다.
    public static func ensure() -> URL {
        let folder = current
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            return folder
        } catch {
            return FileManager.default.homeDirectoryForCurrentUser
        }
    }
}
