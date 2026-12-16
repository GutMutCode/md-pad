import Foundation

// 새 글을 저장하는 기본 폴더. 문서 폴더 안의 MdPad이고, 문서 폴더가 OneDrive 안에 있으면 홈 폴더 안의 MdPad다.
// Mac의 OneDrive는 ~/Library/CloudStorage/OneDrive-*에 있고, 폴더 백업을 켜면 문서 폴더가 그 안으로 옮겨진다.
// 글 폴더를 Git으로 관리하면 OneDrive가 .git을 동기화하다 충돌을 낼 수 있어서 피한다. Windows의 NotesFolder와 같다.
public enum NotesFolder {
    static let name = "MdPad"
    // 앱의 설정이 있는 곳과 사용자가 고른 글 폴더의 키. MCP 서버가 앱과 같은 글 폴더를 쓰도록 여기서 읽는다.
    public static let appID = "com.gutmutcode.mdpad"
    public static let settingsKey = "NotesFolder"

    // documents는 링크를 따라간 실제 경로다. "OneDrive"로 시작하는 폴더(OneDrive-개인, OneDrive-회사 등) 안이면 피한다.
    public static func choose(documents: String, home: String) -> String {
        let synced = documents.split(separator: "/").contains { $0.lowercased().hasPrefix("onedrive") }
        return ((documents.isEmpty || synced ? home : documents) as NSString).appendingPathComponent(name)
    }

    // 사용자가 고른 글 폴더(Git 동기화 설정). 없으면 문서 폴더의 MdPad다. 앱이 켤 때 설정에서 읽어 둔다.
    public static var chosen: String?

    // 확인 프로그램과 자체 검사가 사용자의 폴더를 건드리지 않도록 MDPAD_NOTES_DIR로 폴더를 바꿀 수 있다.
    public static var current: URL {
        if let custom = ProcessInfo.processInfo.environment["MDPAD_NOTES_DIR"], !custom.isEmpty {
            return URL(fileURLWithPath: custom, isDirectory: true)
        }
        if let chosen, !chosen.isEmpty { return URL(fileURLWithPath: chosen, isDirectory: true) }
        let files = FileManager.default
        let documents = files.urls(for: .documentDirectory, in: .userDomainMask).first?.resolvingSymlinksInPath().path ?? ""
        return URL(fileURLWithPath: choose(documents: documents, home: files.homeDirectoryForCurrentUser.path), isDirectory: true)
    }

    // 날짜 노트를 모으는 글 폴더 안의 폴더.
    public static let dailyFolder = "노트"

    // 그날의 날짜 노트: 글 폴더/노트/20261118.md. 주제와 상관없는 하루 노트다. Windows와 같은 이름이다.
    public static func dailyNote(_ notes: String, _ date: Date) -> String {
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: date)
        let name = String(format: "%04d%02d%02d.md", parts.year!, parts.month!, parts.day!)
        return ((notes as NSString).appendingPathComponent(dailyFolder) as NSString).appendingPathComponent(name)
    }

    // 제목 한 줄로 만드는 새 노트. "카론의 노래"는 folder/카론의_노래.md이고 제목은 "카론의 노래"다.
    // 파일 이름은 지금 노트들처럼 띄어쓰기를 _로 바꾸고 파일 이름에 못 쓰는 글자(? : 등)는 뺀다. 제목은 그대로 둔다.
    // 글 폴더를 Git으로 Windows와 함께 쓰므로 Windows에서 못 쓰는 글자도 뺀다(Windows의 NotesFolder.NewNote와 같은 이름).
    // "스토리/악역"처럼 쓰면 그 하위 폴더에 만든다. 글 폴더 밖으로 나가지 않도록 ..은 무시한다. 이름이 없으면 nil.
    public static func newNote(_ folder: String, _ typed: String) -> (path: String, title: String)? {
        let parts = typed.replacingOccurrences(of: "\\", with: "/").split(separator: "/").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard var title = parts.last else { return nil }
        if title.lowercased().hasSuffix(".md") { title = String(title.dropLast(3)).trimmingCharacters(in: .whitespaces) }
        let name = fileName(title.split(separator: " ").joined(separator: "_"))
        if name.isEmpty { return nil }

        let folders = parts.dropLast().map(fileName).filter { !$0.isEmpty && $0 != ".." }
        let path = (folders + [name + ".md"]).reduce(folder) { ($0 as NSString).appendingPathComponent($1) }
        return (path, title)
    }

    static func fileName(_ text: String) -> String {
        let invalid = Set("<>:\"/\\|?*")
        let kept = String(text.filter { !invalid.contains($0) && !($0.unicodeScalars.first.map { $0.value < 32 } ?? false) })
        return kept.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "."))
    }

    // 고르지 않았을 때의 글 폴더.
    public static var standard: URL {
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
