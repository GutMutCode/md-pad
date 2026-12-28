import Foundation

// 입력하는 대로 후보를 줄이는 기준. 공백으로 나눈 조각은 순서와 상관없이 모두 맞아야 한다.
// 이어져 있으면 점수가 높고, 글자가 순서대로만 있어도 맞는 것으로 친다. 한글은 초성과 조합 중인 글자도 맞춘다.
public enum FuzzyMatch {
    static let initials = Array("ㄱㄲㄴㄷㄸㄹㅁㅂㅃㅅㅆㅇㅈㅉㅊㅋㅌㅍㅎ".unicodeScalars)
    static let firstSyllable: UInt32 = 0xAC00
    static let lastSyllable: UInt32 = 0xD7A3

    // 맞지 않으면 -1.
    public static func score(_ text: String, _ query: String) -> Int {
        var total = 0
        for part in query.split(separator: " ", omittingEmptySubsequences: true) {
            let score = scorePart(text, String(part))
            if score < 0 { return -1 }
            total += score
        }
        return total
    }

    static func scorePart(_ text: String, _ part: String) -> Int {
        let ns = text as NSString
        let found = ns.range(of: part, options: [.caseInsensitive, .literal])
        if found.location != NSNotFound {
            let atWordStart = found.location == 0 || !isLetterOrDigit(ns.character(at: found.location - 1))
            return 2000 - min(found.location, 500) + (atWordStart ? 500 : 0)
        }

        // 순서대로만 있는 경우. 띄엄띄엄할수록 낮다.
        let chars = Array(text.unicodeScalars)
        var position = 0
        var gaps = 0
        for c in part.unicodeScalars {
            var found = position
            while found < chars.count && !matches(chars[found], c) { found += 1 }
            if found >= chars.count { return -1 }

            gaps += found - position
            position = found + 1
        }
        return max(1, 1000 - gaps)
    }

    static func isLetterOrDigit(_ c: unichar) -> Bool {
        guard let scalar = Unicode.Scalar(c) else { return true }
        return CharacterSet.alphanumerics.contains(scalar)
    }

    static func matches(_ textChar: Unicode.Scalar, _ queryChar: Unicode.Scalar) -> Bool {
        if String(textChar).uppercased() == String(queryChar).uppercased() { return true }
        let t = textChar.value
        if t < firstSyllable || t > lastSyllable { return false }

        // 초성만 입력한 경우.
        if let initial = initials.firstIndex(of: queryChar) { return Int((t - firstSyllable) / 588) == initial }

        // 받침을 아직 입력하지 않은 조합 중인 글자.
        let q = queryChar.value
        if q < firstSyllable || q > lastSyllable { return false }
        return (q - firstSyllable) % 28 == 0 && (t - firstSyllable) / 28 == (q - firstSyllable) / 28
    }
}

// 찾기 창의 상태. 화면과 분리되어 있어 확인 프로그램으로 확인한다.
public final class PickerModel {
    static let maxResults = 300

    var items: [PickerItem] = []
    public private(set) var query = ""
    public private(set) var results: [PickerItem] = []
    public private(set) var selected = 0

    // 전체 후보 수. 표시 개수를 넘을 수 있다.
    public private(set) var matchCount = 0

    public init() {}

    public var selectedItem: PickerItem? {
        selected >= 0 && selected < results.count ? results[selected] : nil
    }

    public func setItems(_ items: [PickerItem]) {
        self.items = items
        refilter()
    }

    public func setQuery(_ query: String) {
        self.query = query
        refilter()
    }

    // 폴더 검색처럼 입력에 따라 후보를 새로 만드는 경우. 이미 걸러졌으므로 그대로 보여 준다.
    public func setFilteredItems(_ items: [PickerItem]) {
        self.items = items
        matchCount = items.count
        results = Array(items.prefix(PickerModel.maxResults))
        selected = 0
    }

    public func select(_ index: Int) {
        if index >= 0 && index < results.count { selected = index }
    }

    public func move(_ delta: Int) {
        if results.isEmpty { return }

        // 맨 끝에서 더 가면 반대쪽으로 돌아간다.
        selected = (selected + delta % results.count + results.count) % results.count
    }

    func refilter() {
        if query.trimmingCharacters(in: .whitespaces).isEmpty {
            matchCount = items.count
            results = Array(items.prefix(PickerModel.maxResults))
        } else {
            let matched = items.enumerated()
                .map { (index: $0.offset, item: $0.element, score: FuzzyMatch.score($0.element.searchText, query)) }
                .filter { $0.score >= 0 }
                .sorted { a, b in
                    if a.score != b.score { return a.score > b.score }
                    if a.item.label.count != b.item.label.count { return a.item.label.count < b.item.label.count }
                    return a.index < b.index
                }
                .map(\.item)
            matchCount = matched.count
            results = Array(matched.prefix(PickerModel.maxResults))
        }
        selected = 0
    }
}

extension PickerItem {
    public var searchText: String {
        [label, detail, words].filter { !$0.isEmpty }.joined(separator: " ")
    }
}

// 일을 그만두라는 표시. 다른 스레드에서 켤 수 있다.
public final class Cancellation: @unchecked Sendable {
    let lock = NSLock()
    var cancelled = false

    public init() {}

    public var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    public func cancel() {
        lock.lock()
        cancelled = true
        lock.unlock()
    }

    func check() throws {
        if isCancelled { throw CancellationError() }
    }
}

public struct SearchHit: Equatable {
    public let path: URL
    public let line: Int
    public let column: Int
    public let text: String

    public init(path: URL, line: Int, column: Int, text: String) {
        (self.path, self.line, self.column, self.text) = (path, line, column, text)
    }
}

// 프로젝트의 파일 목록과 내용 검색. 사이드바와 같은 것을 숨긴다.
public enum ProjectFiles {
    static let maxFiles = 20000
    static let maxSearchedFileSize = 5 * 1024 * 1024

    public static func list(_ root: URL, _ cancellation: Cancellation = Cancellation()) throws -> [URL] {
        var files: [URL] = []
        var pending = [root]
        let keys: [URLResourceKey] = [.isDirectoryKey, .isHiddenKey]
        while let folder = pending.popLast(), files.count < maxFiles {
            try cancellation.check()
            // 읽을 수 없는 폴더는 건너뛴다.
            guard let entries = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys) else { continue }
            for entry in entries where !FileTree.isHidden(entry) {
                if (try? entry.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true { pending.append(entry) } else { files.append(entry) }
            }
        }
        return files.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
    }

    // 폴더의 글에서 찾는다. UTF-8 텍스트가 아니거나 너무 큰 파일은 건너뛴다. 찾은 곳을 limit개까지 돌려준다.
    public static func search(_ root: URL, _ query: String, limit: Int, _ cancellation: Cancellation = Cancellation()) throws -> [SearchHit] {
        var hits: [SearchHit] = []
        if query.isEmpty { return hits }

        for file in try list(root, cancellation) {
            try cancellation.check()
            let size = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            if size > maxSearchedFileSize { continue }
            guard let text = TextFile.read(file) as NSString? else { continue }

            let found = TextSearch.findAll(text, query)
            if found.isEmpty { continue }

            let spans = Outline.lineSpans(text)
            var line = 0
            for index in found {
                while line + 1 < spans.count && spans[line + 1].start <= index { line += 1 }

                let body = text.substring(with: NSRange(location: spans[line].start, length: spans[line].end - spans[line].start))
                hits.append(SearchHit(path: file, line: line, column: index - spans[line].start, text: body.trimmingCharacters(in: .whitespaces)))
                if hits.count >= limit { return hits }
            }
        }
        return hits
    }
}

// 최근에 연 파일. 새로 연 것이 맨 앞에 온다.
public final class RecentFiles {
    static let maxEntries = 50
    let file: URL

    public init(_ file: URL) {
        self.file = file
    }

    public func load() -> [String] {
        guard let text = try? String(contentsOf: file, encoding: .utf8) else { return [] }
        return text.split(separator: "\n").map(String.init).filter { !$0.isEmpty }
    }

    public func add(_ path: String) {
        var entries = load()
        entries.removeAll { FileTree.samePath($0, path) }
        entries.insert(path, at: 0)
        // 기억하지 못해도 편집에는 지장이 없다.
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? (entries.prefix(RecentFiles.maxEntries).joined(separator: "\n") + "\n").write(to: file, atomically: true, encoding: .utf8)
    }

    // 지금 있는 파일만.
    public func existing() -> [String] {
        load().filter { FileManager.default.fileExists(atPath: $0) }
    }
}
