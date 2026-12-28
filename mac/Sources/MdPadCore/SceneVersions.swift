import Foundation

// 남겨 둔 버전 하나. title은 장면의 제목(파일 이름으로 쓸 수 있게 바꾼 것)이다.
public struct SceneVersion: Equatable {
    public let path: String
    public let time: Date
    public let title: String

    public init(path: String, time: Date, title: String) {
        (self.path, self.time, self.title) = (path, time, title)
    }
}

// 장면을 고쳐 쓰기 전의 글을 남긴다. 글 옆의 _버전/글이름/ 폴더에 버전마다 파일 하나로 두어, 보통 노트처럼 열고 GitHub에도 올라간다.
// Windows의 SceneVersions.cs와 같은 규칙이다.
public enum SceneVersions {
    public static let folderName = "_버전"
    // 구역이 아니라 글 전체를 남겼을 때의 제목.
    public static let whole = "전체"

    static let timeFormat = "yyyy-MM-dd_HHmmss"
    static let timeLength = 17
    static let maxTitle = 40
    static let invalidChars = Set<Character>(["/", "\\", ":", "*", "?", "\"", "<", ">", "|", "\0"])

    static func makeFormatter() -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = timeFormat
        return formatter
    }

    public static func folderFor(_ source: String) -> String {
        let ns = source as NSString
        let parent = ns.deletingLastPathComponent
        let name = (ns.lastPathComponent as NSString).deletingPathExtension.precomposedStringWithCanonicalMapping
        return ((parent as NSString).appendingPathComponent(folderName) as NSString).appendingPathComponent(name)
    }

    // 버전 파일이면 어느 글의 버전인지. 아니면 nil.
    public static func sourceOf(_ path: String) -> String? {
        let folder = (path as NSString).deletingLastPathComponent
        if folder.isEmpty || folder == path { return nil }
        let versions = (folder as NSString).deletingLastPathComponent
        if versions.isEmpty || versions == folder { return nil }
        if (versions as NSString).lastPathComponent.precomposedStringWithCanonicalMapping != folderName { return nil }
        let home = (versions as NSString).deletingLastPathComponent
        if home.isEmpty || home == versions { return nil }
        let noteName = (folder as NSString).lastPathComponent.precomposedStringWithCanonicalMapping + ".md"
        return (home as NSString).appendingPathComponent(noteName)
    }

    public static func isVersion(_ path: String) -> Bool {
        sourceOf(path) != nil
    }

    // 커서가 있는 장면(하위 제목 포함). 제목 아래가 아니면 글 전체다. 위치와 길이는 UTF-16.
    public static func sceneAt(_ text: NSString, _ index: Int) -> (start: Int, length: Int, title: String) {
        if let section = NoteLinks.sectionAt(text, index), !section.title.isEmpty {
            return (section.start, section.length, section.title)
        }
        return (0, text.length, whole)
    }

    // title 버전과 견줄 자리(UTF-16). 같은 제목의 장면이 없으면 글 전체다.
    public static func counterpart(_ text: NSString, title: String) -> (start: Int, length: Int) {
        let map = OutlineMap(text)
        for (line, _) in map.headings {
            if let section = NoteLinks.sectionAt(text, map.spans[line].start), safeTitle(section.title) == title {
                return (section.start, section.length)
            }
        }
        return (0, text.length)
    }

    public static func safeTitle(_ title: String) -> String {
        var safe = ""
        for c in title.trimmingCharacters(in: .whitespacesAndNewlines) {
            if !invalidChars.contains(c) && !c.isWhitespace {
                safe.append(c)
            } else if !safe.isEmpty && safe.last != "_" {
                safe.append("_")
            }
        }
        if safe.count > maxTitle { safe = String(safe.prefix(maxTitle)) }
        let name = safe.trimmingCharacters(in: CharacterSet(charactersIn: "_."))
        return name.isEmpty ? whole : name
    }

    // 새것부터.
    public static func list(_ source: String) -> [SceneVersion] {
        let folder = folderFor(source)
        guard let entries = try? FileManager.default.contentsOfDirectory(atPath: folder) else { return [] }
        return entries
            .filter { ($0 as NSString).pathExtension.lowercased() == "md" }
            .compactMap { read((folder as NSString).appendingPathComponent($0)) }
            .sorted { a, b in
                if a.time != b.time { return a.time > b.time }
                return a.path > b.path
            }
    }

    public static func read(_ path: String) -> SceneVersion? {
        let name = ((path as NSString).lastPathComponent as NSString).deletingPathExtension.precomposedStringWithCanonicalMapping
        guard name.count > timeLength + 1 else { return nil }
        let sepIndex = name.index(name.startIndex, offsetBy: timeLength)
        guard name[sepIndex] == "_" else { return nil }
        let stamp = String(name[..<sepIndex])
        guard let time = makeFormatter().date(from: stamp) else { return nil }
        let title = String(name[name.index(after: sepIndex)...])
        return SceneVersion(path: path, time: time, title: title)
    }

    // 버전을 남긴다. 같은 장면의 마지막 버전과 글이 같으면 새로 만들지 않고 그것을 돌려준다.
    public static func save(source: String, title: String, text: String, now: Date) throws -> (version: SceneVersion, added: Bool) {
        let safe = safeTitle(title)
        let unified = text.replacingOccurrences(of: "\r\n", with: "\n")
        let body = unified.trimmingCharacters(in: CharacterSet(charactersIn: "\n")) + "\n"
        if let last = list(source).first(where: { $0.title == safe }),
           TextFile.read(URL(fileURLWithPath: last.path))?.replacingOccurrences(of: "\r\n", with: "\n") == body {
            return (last, false)
        }

        let folder = folderFor(source)
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        let formatter = makeFormatter()
        let data = Data(body.utf8)

        // 같은 초에 두 번 남겨도 앞의 것을 덮어쓰지 않는다.
        var time = now
        while true {
            let path = (folder as NSString).appendingPathComponent("\(formatter.string(from: time))_\(safe).md")
            if FileManager.default.fileExists(atPath: path) {
                time = time.addingTimeInterval(1)
                continue
            }
            try data.write(to: URL(fileURLWithPath: path), options: .withoutOverwriting)
            return (read(path)!, true)
        }
    }
}
