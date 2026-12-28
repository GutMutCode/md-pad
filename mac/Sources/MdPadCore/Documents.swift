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

    // 이 문서를 띄운 편집기들(칸마다 하나). 글이 바뀌면 모두에게 알린다.
    var listeners: [ObjectIdentifier: (Int, Int, Int) -> Void] = [:]

    public init(store: TextStore) {
        self.store = store
        store.onChange = { [unowned self] offset, removed, inserted in
            moveAnchors(offset, removed, inserted)
            for listener in listeners.values { listener(offset, removed, inserted) }
        }
    }

    func listen(_ owner: AnyObject, _ listener: ((Int, Int, Int) -> Void)?) {
        listeners[ObjectIdentifier(owner)] = listener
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
    case closeOtherDocuments
    case closeAllDocuments
    case openNotesFolder
    case openTodayNote
    case newNote
    case newDocument
    case insertLink
    case insertTemplate
    case extractNote
    case backlinks
    case openCheckboxes
    case addReadingNote
    case pickReadingNote
    case findSetting
    case saveVersion
    case compareVersion
    case toggleRules
    case findReplace
    case toggleZen
    case toggleZenFullscreen
    case saveAs
    case keySearch
    case toggleLineNumbers
    case toggleRelativeLineNumbers
    case toggleHeadingSize
    case toggleHideMarkup
    case toggleImages
    case pickTheme
    case quit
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

    // 줄 번호(:set number)와 상대 줄 번호(:set relativenumber)를 켜거나 끈다. nil은 그대로 둔다.
    func setLineNumbers(number: Bool?, relative: Bool?)

    // 편집 칸(Vim의 창). 칸이 둘 이상이면 :q는 문서 대신 지금 칸을 닫는다(closeWindow).
    var isSplit: Bool { get }

    // 지금 칸을 좌우(sideBySide)나 위아래로 나누고 새 칸으로 간다. path가 있으면 새 칸에 그 파일을 연다.
    // 열지 못한 이유가 있으면 돌려준다.
    func splitPane(sideBySide: Bool, path: String?) -> String?

    // h j k l은 그쪽 칸으로, w W는 다음·이전 칸으로, p는 바로 전 칸으로 간다. 갈 칸이 없으면 false.
    func focusPane(_ direction: Character) -> Bool

    // 지금 칸을 닫는다. 마지막 칸이면 닫지 않고 false.
    func closePane() -> Bool

    // 지금 칸만 남긴다. 이미 하나뿐이면 false.
    func onlyPane() -> Bool

    // 칸들의 크기를 똑같이 맞춘다.
    func equalizePanes()
}

// 화면 줄 계산. 앱은 실제 배치로, 확인 프로그램은 글의 줄로 답한다.
public protocol DisplayLines: AnyObject {
    func viewLines() -> Int
    func moveDisplayLines(_ index: Int, _ delta: Int) -> Int
    func scrollIntoView(_ index: Int)
    // 글자가 있는 줄을 화면의 맨 위(0)·가운데(0.5)·맨 아래(1)로 굴린다.
    func scrollLine(_ index: Int, to place: Double)
}

// 창에 열린 문서 하나.
public final class OpenDocument {
    public let state: DocumentState
    public var path: URL?
    public var savedText = ""

    // 파일에 쓸 글. 편집 중 섞인 줄바꿈을 원래 파일의 방식(LF 또는 CRLF)으로 맞춘다.
    public func fileContent(_ text: String) -> String {
        let content = text.replacingOccurrences(of: "\r\n", with: "\n")
        return newline == "\r\n" ? content.replacingOccurrences(of: "\n", with: "\r\n") : content
    }

    // 파일의 글이 마지막으로 저장한 그대로인가. 편집기의 글에는 줄바꿈이 섞여 있을 수 있어 파일에 쓴 모양으로 견준다.
    public func isSavedAs(_ fileText: String) -> Bool {
        fileContent(savedText) == fileText
    }
    // 파일의 줄바꿈 방식. 저장할 때 섞인 줄바꿈을 이것으로 맞춘다.
    public var newline = "\n"
    // 문서를 열거나 저장한 때의 파일 내용. 복구할 때 원본이 그 뒤로 바뀌었는지 본다.
    public var baseHash: String?

    public init(_ state: DocumentState) {
        self.state = state
    }

    public var name: String { path?.lastPathComponent ?? "제목 없음" }
    public var text: String { state.store.text as String }
    // 글이 아니라 그림 파일을 연 문서. 칸에는 그림을 보여 주고, 글은 비어 있으며 고치거나 저장하지 않는다.
    public var isImage = false

    // 그림은 저장할 글이 없다. 그림 파일을 빈 글로 덮어쓰는 일이 없도록 고친 것으로 치지 않는다.
    public var isDirty: Bool { !isImage && text != savedText }

    // 다른 파일이 이 자리에 들어와도 잃을 것이 없는 문서.
    public var isBlank: Bool { path == nil && state.store.text.length == 0 }

    public func isInside(_ folderOrFile: String) -> Bool {
        guard let path else { return false }
        return FileTree.isInside(path.path, folderOrFile)
    }
}

// 열린 문서 목록과 순서. 바로 전에 보던 문서도 기억한다.
public final class DocumentList<T: AnyObject> {
    public private(set) var items: [T] = []
    var recentlyUsed: [T] = []
    public private(set) var current: T?

    public init() {}

    public func add(_ item: T) {
        let at = current.flatMap { current in items.firstIndex { $0 === current } }.map { $0 + 1 } ?? items.count
        items.insert(item, at: at)
    }

    public func use(_ item: T) {
        current = item
        recentlyUsed.removeAll { $0 === item }
        recentlyUsed.insert(item, at: 0)
    }

    public func remove(_ item: T) {
        items.removeAll { $0 === item }
        recentlyUsed.removeAll { $0 === item }
        if current === item { current = nil }
    }

    public func next(_ direction: Int) -> T? {
        guard let current, items.count >= 2, let index = items.firstIndex(where: { $0 === current }) else { return nil }
        return items[(index + direction + items.count) % items.count]
    }

    // 바로 전에 보던 문서.
    public var other: T? { byRecentUse().first { $0 !== current } }

    // 최근에 본 순서. 지금 문서는 맨 뒤에 둔다.
    public func byRecentUse() -> [T] {
        var order = (recentlyUsed + items.filter { item in !recentlyUsed.contains { $0 === item } }).filter { $0 !== current }
        if let current { order.append(current) }
        return order
    }
}
