import Foundation

// 접힌 곳 하나. 위치 대신 접힘이 시작하는 줄(대개 제목)의 번호와 글, 숨긴 줄 수로 적는다.
// 다른 컴퓨터에서 위쪽을 고쳐 줄이 밀려도 같은 글의 줄을 찾아 다시 접는다. Windows의 SavedFold와 같다.
public struct SavedFold: Codable, Equatable {
    public let line: Int
    public let lines: Int
    public let owner: String

    // Windows의 folds.json과 같은 이름으로 적는다.
    enum CodingKeys: String, CodingKey {
        case line = "Line", lines = "Lines", owner = "Owner"
    }
}

// 문서를 닫거나 끝낼 때의 접힘을 파일마다 기억했다가, 그 파일을 다시 열면 되살린다.
// 큰 문서를 접어 두고 쓰면 열 때마다 다시 접어야 했다. 오래 열지 않은 파일부터 잊는다. Windows의 FoldMemory와 같다.
public final class FoldMemory {
    static let maxFiles = 500

    struct Entry: Codable {
        let path: String
        let folds: [SavedFold]

        enum CodingKeys: String, CodingKey {
            case path = "Path", folds = "Folds"
        }
    }

    let file: URL
    private var entries: [Entry]?

    public init(_ file: URL) {
        self.file = file
    }

    // 접힌 곳(문서 기준 위치)을 줄로 적는다. 접힘은 시작 줄의 끝에서 끝 줄의 끝까지다.
    public static func describe(_ text: NSString, _ folds: [Span]) -> [SavedFold] {
        let map = OutlineMap(text)
        var saved: [SavedFold] = []
        for fold in folds {
            if fold.start < 0 || fold.end > text.length || fold.end <= fold.start { continue }
            let owner = map.locate(fold.start)
            let last = map.locate(fold.end)
            if last <= owner { continue }
            let span = map.spans[owner]
            saved.append(SavedFold(line: owner, lines: last - owner, owner: text.substring(with: NSRange(location: span.start, length: span.end - span.start))))
        }
        return saved
    }

    // 적어 둔 접힘을 이 글의 위치로 바꾼다. 그 줄의 글이 그대로면 그 줄, 아니면 같은 글의 가장 가까운 줄이다.
    // 같은 글의 줄이 없어졌으면 그 접힘은 버린다.
    public static func locate(_ text: NSString, _ saved: [SavedFold]) -> [Span] {
        let spans = Outline.lineSpans(text)
        func line(_ index: Int) -> String { text.substring(with: NSRange(location: spans[index].start, length: spans[index].end - spans[index].start)) }
        var found: [Span] = []
        for fold in saved {
            guard fold.lines > 0 else { continue }
            var owner: Int?
            if fold.line < spans.count && line(fold.line) == fold.owner {
                owner = fold.line
            } else {
                for i in spans.indices where line(i) == fold.owner {
                    if owner == nil || abs(i - fold.line) < abs(owner! - fold.line) { owner = i }
                }
            }
            guard let owner else { continue }
            let last = min(owner + fold.lines, spans.count - 1)
            if last <= owner { continue }
            let range: Span = (spans[owner].end, spans[last].end)
            if !found.contains(where: { $0 == range }) { found.append(range) }
        }
        return found
    }

    public func folds(for path: String) -> [SavedFold] {
        load().first { FoldMemory.samePath($0.path, path) }?.folds ?? []
    }

    // 접힌 곳이 없으면 잊는다. 다 펴 두고 닫은 파일은 다음에도 펴진 채로 열린다.
    public func remember(_ path: String, _ folds: [SavedFold]) {
        var list = load()
        let before = list.count
        list.removeAll { FoldMemory.samePath($0.path, path) }
        if folds.isEmpty && list.count == before { return }

        if !folds.isEmpty { list.append(Entry(path: path, folds: folds)) }
        if list.count > FoldMemory.maxFiles { list.removeFirst(list.count - FoldMemory.maxFiles) }
        entries = list

        // 쓰지 못하면 접힘만 잊는다. 글과는 상관없으므로 알리지 않는다.
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(list) { try? data.write(to: file, options: .atomic) }
    }

    private func load() -> [Entry] {
        if let entries { return entries }
        let loaded = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode([Entry].self, from: $0) } ?? []
        entries = loaded
        return loaded
    }

    static func samePath(_ a: String, _ b: String) -> Bool {
        a.compare(b, options: .caseInsensitive) == .orderedSame
    }
}
