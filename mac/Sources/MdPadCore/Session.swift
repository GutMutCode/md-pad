import Foundation

// 끝낼 때의 작업 상태. 다음에 켜면 그대로 다시 연다. 저장하지 않은 글은 자동 복구가 맡으므로 파일이 있는 문서만 담는다.
// Windows 앱도 같은 모양의 JSON(session.json)을 쓴다.
public struct Session: Codable, Equatable {
    public struct Document: Codable, Equatable {
        public var path: String
        public var caret: Int

        public init(path: String, caret: Int) {
            self.path = path
            self.caret = caret
        }
    }

    // 창의 자리와 크기. macOS는 창이 스스로 기억하므로 Windows만 쓴다.
    public struct Window: Codable, Equatable {
        public var left, top, width, height: Double
        public var maximized: Bool

        public init(left: Double, top: Double, width: Double, height: Double, maximized: Bool) {
            (self.left, self.top, self.width, self.height, self.maximized) = (left, top, width, height, maximized)
        }
    }

    public var documents: [Document]
    // documents 안에서 보던 문서의 번호.
    public var current: Int?
    public var sidebarOpen: Bool
    public var zen: Bool
    public var zenFullscreen: Bool
    public var window: Window?

    public init(documents: [Document] = [], current: Int? = nil, sidebarOpen: Bool = false, zen: Bool = false, zenFullscreen: Bool = false, window: Window? = nil) {
        self.documents = documents
        self.current = current
        self.sidebarOpen = sidebarOpen
        self.zen = zen
        self.zenFullscreen = zenFullscreen
        self.window = window
    }

    // 없는 값은 처음 값으로 읽는다. 나중에 값을 더해도 옛 파일을 그대로 읽는다.
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        documents = try values.decodeIfPresent([Document].self, forKey: .documents) ?? []
        current = try values.decodeIfPresent(Int.self, forKey: .current)
        sidebarOpen = try values.decodeIfPresent(Bool.self, forKey: .sidebarOpen) ?? false
        zen = try values.decodeIfPresent(Bool.self, forKey: .zen) ?? false
        zenFullscreen = try values.decodeIfPresent(Bool.self, forKey: .zenFullscreen) ?? false
        window = try values.decodeIfPresent(Window.self, forKey: .window)
    }

    // 읽지 못하면(처음 켰거나 파일이 망가졌으면) 없다.
    public static func load(_ file: URL) -> Session? {
        guard let data = try? Data(contentsOf: file) else { return nil }
        return try? JSONDecoder().decode(Session.self, from: data)
    }

    public func save(_ file: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encoder.encode(self).write(to: file, options: .atomic)
    }

    // 그동안 지우거나 옮긴 파일은 뺀다. 보던 문서가 빠지면 남은 문서 중 그 앞의 것을 본다.
    public func existing(_ exists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) -> (session: Session, missing: Int) {
        var kept = self
        kept.documents = []
        var current: Int?
        for (index, document) in documents.enumerated() where exists(document.path) {
            if let at = self.current, index <= at { current = kept.documents.count }
            kept.documents.append(document)
        }
        kept.current = kept.documents.isEmpty ? nil : current ?? 0
        return (kept, documents.count - kept.documents.count)
    }
}
