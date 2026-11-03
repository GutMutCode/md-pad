import Foundation

// 사이드바와 찾기 창이 함께 쓰는 파일 규칙.
public enum FileTree {
    // Doom Emacs의 neotree가 숨기는 것들.
    static let hiddenPattern = try! NSRegularExpression(
        pattern: #"^\.(git|hg|svn|sync|export|attach|project|cask|yardoc|sass-cache)$|^(node_modules|vendor)$|\.(pyc|o|elc|lock|css\.map|class)$|~$|^#.*#$"#,
        options: [.caseInsensitive]
    )

    // Windows의 숨김 속성 자리에는 macOS의 숨김(점으로 시작하는 이름 포함)을 쓴다.
    public static func isHidden(_ entry: URL) -> Bool {
        let name = entry.lastPathComponent
        if hiddenPattern.firstMatch(in: name, range: NSRange(location: 0, length: (name as NSString).length)) != nil { return true }
        return (try? entry.resourceValues(forKeys: [.isHiddenKey]).isHidden) ?? name.hasPrefix(".")
    }

    // macOS의 기본 파일 시스템은 대소문자를 가리지 않는다.
    public static func samePath(_ a: String, _ b: String) -> Bool {
        a.compare(b, options: .caseInsensitive) == .orderedSame
    }

    // path가 folder 자신이거나 그 안에 있는가.
    public static func isInside(_ path: String, _ folder: String) -> Bool {
        if samePath(path, folder) { return true }
        let prefix = folder.hasSuffix("/") ? folder : folder + "/"
        return path.lowercased().hasPrefix(prefix.lowercased())
    }
}

public enum TextFile {
    // UTF-8(또는 BOM이 있는 유니코드) 글만 읽는다. 다른 인코딩을 읽으면 글자가 깨지고, 그대로 저장하면 원본까지 망가진다.
    public static func read(_ url: URL) -> String? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return decode(data)
    }

    public static func decode(_ data: Data) -> String? {
        let bytes = [UInt8](data.prefix(3))
        let text: String?
        if bytes.starts(with: [0xEF, 0xBB, 0xBF]) {
            text = String(data: data.dropFirst(3), encoding: .utf8)
        } else if bytes.starts(with: [0xFF, 0xFE]) {
            text = String(data: data.dropFirst(2), encoding: .utf16LittleEndian)
        } else if bytes.starts(with: [0xFE, 0xFF]) {
            text = String(data: data.dropFirst(2), encoding: .utf16BigEndian)
        } else {
            text = String(data: data, encoding: .utf8)
        }
        guard let text, !text.contains("\0") else { return nil }
        return text
    }
}
