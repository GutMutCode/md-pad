import Foundation

// 글을 고쳐도 같은 자리를 따라가는 위치. 지워진 곳에 있었으면 지운 자리로 간다.
public final class Anchor {
    public internal(set) var offset: Int

    init(_ offset: Int) {
        self.offset = offset
    }
}

// 편집기에 올렸다 내렸다 하는 문서 하나. 글과 실행 취소 기록은 store가 갖고 있어서 그대로 남는다.
public final class DocumentState {
    public let store: TextStore
    public var caret = 0
    public var closedFolds: [Span] = []
    public var narrowRange: Span?
    public var isClosed = false

    // Vim의 m a 같은 마크.
    public var marks: [Character: Anchor] = [:]

    // 위치를 따라가야 하는 앵커. 버린 앵커는 저절로 빠진다.
    var anchors: [WeakAnchor] = []

    struct WeakAnchor {
        weak var anchor: Anchor?
    }

    public init(store: TextStore) {
        self.store = store
    }

    public func createAnchor(_ offset: Int) -> Anchor {
        let anchor = Anchor(offset)
        anchors.removeAll { $0.anchor == nil }
        anchors.append(WeakAnchor(anchor: anchor))
        return anchor
    }

    func moveAnchors(_ offset: Int, _ removed: Int, _ inserted: Int) {
        for entry in anchors {
            guard let anchor = entry.anchor else { continue }
            anchor.offset = EditorBuffer.moved(anchor.offset, offset, removed, inserted, afterInsertion: false)
        }
    }

    // 줄 번호(1부터)와 그 줄의 글. 마크와 점프 목록에 쓴다.
    public func lineLabel(_ offset: Int) -> String {
        let text = store.text
        let (line, _) = Outline.locate(text, offset)
        let span = Outline.lineSpans(text)[line]
        let body = text.substring(with: NSRange(location: span.start, length: span.end - span.start))
        return "\(line + 1): \(body.trimmingCharacters(in: .whitespaces))"
    }
}

// Vim의 Ctrl+O, Ctrl+I가 다니는 점프 기록. 문서를 넘나든다.
public final class JumpList {
    static let maxEntries = 100

    var entries: [(document: DocumentState, anchor: Anchor)] = []
    var index = 0

    public init() {}

    public var list: [(document: DocumentState, offset: Int)] {
        entries.filter { !$0.document.isClosed }.map { ($0.document, $0.anchor.offset) }.reversed()
    }

    // 점프하기 전 자리를 기록한다. 같은 줄의 옛 기록은 지운다.
    public func push(_ document: DocumentState, _ offset: Int) {
        let line = Outline.locate(document.store.text, offset).line
        entries.removeAll { $0.document === document && Outline.locate(document.store.text, $0.anchor.offset).line == line }
        append(document, offset)
        index = entries.count
    }

    public func back(_ document: DocumentState, _ offset: Int) -> (document: DocumentState, offset: Int)? {
        // 맨 끝에서 돌아갈 때는 지금 자리도 남겨서 Ctrl+I로 돌아올 수 있게 한다. Vim처럼 같은 줄의 기록을 지우지 않으므로 한 줄 안의 점프도 되돌아간다.
        if index >= entries.count {
            append(document, offset)
            index = entries.count - 1
        }

        for i in stride(from: index - 1, through: 0, by: -1) where !entries[i].document.isClosed {
            index = i
            return (entries[i].document, entries[i].anchor.offset)
        }
        return nil
    }

    public func forward() -> (document: DocumentState, offset: Int)? {
        for i in (index + 1)..<max(index + 1, entries.count) where !entries[i].document.isClosed {
            index = i
            return (entries[i].document, entries[i].anchor.offset)
        }
        return nil
    }

    func append(_ document: DocumentState, _ offset: Int) {
        entries.append((document, document.createAnchor(offset)))
        if entries.count > JumpList.maxEntries { entries.removeFirst() }
    }
}

// 찾기 창의 후보 하나. value는 고른 뒤에 쓸 값이고, words는 보이지 않지만 찾을 때 함께 보는 말이다.
public struct PickerItem {
    public let label: String
    public let detail: String
    public let value: Any?
    public let words: String

    public init(_ label: String, _ detail: String = "", _ value: Any? = nil, words: String = "") {
        self.label = label
        self.detail = detail
        self.value = value
        self.words = words
    }
}

// Vim 키와 메뉴가 함께 쓰는 앱 명령.
public enum HostCommand {
    case findFile
    case recentFiles
    case searchFolder
    case headings
    case searchLines
    case documents
    case otherDocument
    case nextDocument
    case previousDocument
    case closeDocument
    case discardDocument
    case newDocument
    case insertLink
    case findReplace
    case toggleZen
    case toggleZenFullscreen
    case saveAs
    case keySearch
}

// Vim 모드가 앱에 부탁하는 일. 확인 프로그램은 가짜로 바꿔 끼운다.
public protocol VimHost: AnyObject {
    var isDirty: Bool { get }
    func save() -> Bool
    func closeWindow(discardChanges: Bool)
    func openCommandLine(_ prompt: Character)
    func readClipboard() -> String?
    func writeClipboard(_ text: String)
    func toggleSidebar()

    // 사이드바가 열려 있으면 포커스를 옮기고 true를 돌려준다.
    func focusSidebar() -> Bool

    func run(_ command: HostCommand)

    // 링크를 따라간다. 따라가지 못한 이유가 있으면 돌려준다.
    func followLink(_ target: String) -> String?

    // 파일을 연다. 열지 못한 이유가 있으면 돌려준다.
    func openPath(_ path: String) -> String?
    func switchTo(_ document: DocumentState)
    func pick(_ title: String, _ items: [PickerItem], _ accept: @escaping (PickerItem) -> Void)
    func saveAll() -> Bool

    // 모든 문서를 닫고 창을 닫는다. 닫지 못한 이유가 있으면 돌려준다.
    func closeAll(discardChanges: Bool) -> String?
}

// 화면 줄 계산. 앱은 실제 배치로, 확인 프로그램은 글의 줄로 답한다.
public protocol DisplayLines: AnyObject {
    func viewLines() -> Int
    func moveDisplayLines(_ index: Int, _ delta: Int) -> Int
    func scrollIntoView(_ index: Int)
}
