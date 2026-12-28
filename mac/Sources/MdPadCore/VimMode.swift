import Foundation

public enum VimState {
    case normal
    case insert
    case visual
    case visualLine
}

// 편집기 위에서 Vim의 Normal·Insert·Visual 모드를 흉내 낸다. Windows의 VimMode.cs와 같다.
public final class VimMode {
    public static let escape: Character = "\u{1b}"
    public static let ctrlR: Character = "\u{12}"
    public static let ctrlW: Character = "\u{17}"
    public static let ctrlO: Character = "\u{1d}"
    public static let ctrlI: Character = "\u{1e}"
    // Ctrl+h j k l은 Ctrl+W 없이 바로 그쪽 칸으로 간다. Ctrl+K의 제 글자(\u{0b})는 Shift+Tab이 쓰고 있어 비어 있는 글자를 쓴다.
    public static let ctrlH: Character = "\u{08}"
    public static let ctrlJ: Character = "\u{0a}"
    public static let ctrlK: Character = "\u{07}"
    public static let ctrlL: Character = "\u{0c}"
    public static let enter: Character = "\r"
    public static let ctrlD: Character = "\u{04}"
    public static let ctrlU: Character = "\u{15}"
    public static let pageDown: Character = "\u{06}"
    public static let pageUp: Character = "\u{02}"
    public static let tab: Character = "\t"
    public static let backTab: Character = "\u{0b}"

    // 리더 키: 누른 뒤 다음 키로 명령을 고른다. 고를 수 있는 키는 KeyGuide가 안내한다.
    static let leader: Character = " "
    static let sectionPrefix: Character = "\u{01}"
    static let openPrefix: Character = "\u{14}"
    static let filePrefix: Character = "\u{16}"
    static let documentPrefix: Character = "\u{18}"
    static let linkPrefix: Character = "\u{19}"
    static let togglePrefix: Character = "\u{1a}"
    static let interfacePrefix: Character = "\u{1f}"
    static let quitPrefix: Character = "\u{05}"
    // Doom Emacs의 SPC w. Ctrl+W와 같은 칸 명령을 받는다.
    static let windowPrefix: Character = "\u{1d}"
    // Doom Emacs의 SPC n(노트). 글 폴더 명령을 받는다.
    static let notesPrefix: Character = "\u{03}"

    // 감싸기(vim-surround): ys는 연산자처럼 범위를 받고, cs와 ds는 바꾸거나 지울 글자를 받는다.
    static let surroundOperator: Character = "\u{0e}"
    static let surroundCharKey: Character = "\u{0f}"
    static let surroundDeleteKey: Character = "\u{10}"
    static let surroundChangeFromKey: Character = "\u{11}"
    static let surroundChangeToKey: Character = "\u{13}"
    static let none: Character = "\u{0}"

    enum MotionKind {
        case exclusive
        case inclusive
        case linewise
    }

    struct Motion {
        var target: Int
        var kind: MotionKind
        var keepColumn = false
        var stickToEnd = false
    }

    struct SurroundTarget {
        let start: Int
        let end: Int
        let linewise: Bool
    }

    // 지금 칸의 편집기. 칸을 옮기면 바뀐다(useEditor). 레지스터와 찾기, 점프 기록, . 은 모든 칸이 함께 쓴다.
    public internal(set) var editor: EditorBuffer
    // 확인 프로그램의 가짜 앱은 VimMode만 붙잡고 있으므로 강하게 잡는다. 앱은 창이 살아 있는 동안 함께 산다.
    let host: VimHost

    // 커서와 Visual 선택의 시작점. 줄을 옮겨도 가로 위치를 지키도록 column을 기억한다.
    var cursorIndex = 0
    var anchor = 0
    var column = 0
    var stickToEnd = false

    // 입력 중인 명령: 3d2w의 숫자, d 같은 연산자, f나 g 뒤에 올 글자를 기다리는 상태.
    var count = 0
    var operatorCount = 0
    var op: Character = VimMode.none
    var pending: Character = VimMode.none

    // . 으로 되풀이할 마지막 변경.
    var keys: [Character] = []
    var lastChange: [Character]?
    var lastInserted = ""
    // 되풀이한 뒤 커서를 둘 곳. 짝 글자가 붙여 둔 닫는 글자는 그 뒤에 있다.
    var lastInsertedCaret = 0
    var insertStart = 0
    var replaying = false

    // y는 클립보드에도 쓰고, 지운 글은 내부에만 둔다. 다른 프로그램에서 복사한 글은 p가 알아서 가져온다.
    var register = ""
    var registerLinewise = false
    var seenClipboard: String?

    var findKind: Character = VimMode.none
    var findTarget: Character = VimMode.none
    var search = ""
    var searchForward = true
    var searchWholeWord = false
    var searchShown = false

    let jumps = JumpList()
    var leaderViaM = false

    var surroundTarget: SurroundTarget?
    var surroundFrom: Character = VimMode.none

    public init(_ editor: EditorBuffer, host: VimHost) {
        self.editor = editor
        self.host = host
        moveTo(editor.selectionStart)
    }

    public var onChanged: (() -> Void)?
    public private(set) var state = VimState.normal
    public private(set) var message = ""

    // 입력 모드에서는 편집기의 커서가 곧 커서다.
    public var cursor: Int { state == .insert ? editor.selectionStart : cursorIndex }

    public var pendingKeys: String {
        isFresh ? "" : String(keys).replacingOccurrences(of: " ", with: "SPC ").trimmingCharacters(in: .whitespaces)
    }

    // 다음 키를 기다리는 중이면 지금까지 누른 키를 단축키 표의 표기로 돌려준다. 다음 키 안내가 이것으로 표를 찾는다.
    public var waitingFor: String? {
        if state == .insert { return nil }
        switch pending {
        case VimMode.none:
            switch op {
            case VimMode.none: return nil
            case VimMode.surroundOperator: return "ys"
            default: return String(op)
            }
        case VimMode.leader: return leaderViaM ? "Space m" : "Space"
        case VimMode.sectionPrefix: return "Space s"
        case VimMode.filePrefix: return "Space f"
        case VimMode.documentPrefix: return "Space b"
        case VimMode.linkPrefix: return "Space l"
        case VimMode.togglePrefix: return "Space t"
        case VimMode.interfacePrefix: return "Space u"
        case VimMode.quitPrefix: return "Space q"
        case VimMode.windowPrefix: return "Space w"
        case VimMode.notesPrefix: return "Space n"
        case VimMode.openPrefix: return "Space o"
        case VimMode.ctrlW: return "Ctrl+W"
        case VimMode.surroundCharKey: return "ys 글자"
        case VimMode.surroundDeleteKey: return "ds"
        case VimMode.surroundChangeFromKey: return "cs"
        case VimMode.surroundChangeToKey: return "cs 새 글자"
        default: return String(pending)
        }
    }

    // 단축키 표에 이름으로 적힌 키의 글자. 글자로 나타낼 수 없으면 nil.
    public static func namedKey(_ name: String) -> Character? {
        switch name {
        case "Space": return leader
        case "Enter": return enter
        case "Esc", "Ctrl+[": return escape
        case "Tab": return tab
        case "Shift+Tab": return backTab
        case "Ctrl+R": return ctrlR
        case "Ctrl+W": return ctrlW
        case "Ctrl+O": return ctrlO
        case "Ctrl+I": return ctrlI
        case "Ctrl+D": return ctrlD
        case "Ctrl+U": return ctrlU
        case "Ctrl+H": return ctrlH
        case "Ctrl+J": return ctrlJ
        case "Ctrl+K": return ctrlK
        case "Ctrl+L": return ctrlL
        default: return nil
        }
    }

    public var modeLabel: String {
        switch state {
        case .insert: return "INSERT"
        case .visual: return "VISUAL"
        case .visualLine: return "V-LINE"
        case .normal: return "NORMAL"
        }
    }

    var isFresh: Bool { count == 0 && op == VimMode.none && pending == VimMode.none }
    public var isVisual: Bool { state == .visual || state == .visualLine }
    var text: NSString { editor.text }

    public func process(_ c: Character) {
        message = ""
        if state == .insert {
            if c == VimMode.escape { leaveInsert() }
        } else {
            syncFromEditor()
            if !replaying {
                if isFresh { keys.removeAll() }
                keys.append(c)
            }

            if c == VimMode.escape { cancel() }
            else if pending != VimMode.none { handlePending(c) }
            else if c.isASCII && c.isNumber && (c != "0" || count > 0) { count = count * 10 + Int(String(c))! }
            else if isVisual { handleVisual(c) }
            else if op != VimMode.none { handleOperatorTarget(c) }
            else { handleNormal(c) }
        }
        onChanged?()
    }

    // 마우스나 Cmd+A처럼 Vim 밖에서 바뀐 커서와 선택을 따라간다.
    public func syncFromEditor() {
        if state == .insert { return }

        let start = editor.selectionStart
        let length = editor.selectionLength
        if isVisual {
            let (visualStart, visualEnd) = visualRange()
            if start == visualStart && length == visualEnd - visualStart { return }
        }

        if length > 0 {
            let end = clamp(stepLeft(start + length))
            if state == .visual && anchor == start && cursorIndex == end { return }

            state = .visual
            anchor = start
            cursorIndex = end
            rememberColumn()
            onChanged?()
            return
        }

        let clamped = clamp(visible(start))
        if state == .normal && clamped == cursorIndex && clamped == start { return }

        state = .normal
        moveTo(clamped)
        onChanged?()
    }

    // 새 문서를 열었을 때.
    public func reset() {
        resetCommand()
        keys.removeAll()
        state = .normal
        moveTo(0)
        onChanged?()
    }

    // 편집기에 다른 문서가 올라왔을 때. 커서는 그 문서가 있던 자리에 있다.
    public func afterDocumentSwitch() {
        resetCommand()
        keys.removeAll()
        state = .normal
        moveTo(editor.selectionStart)
        onChanged?()
    }

    // 찾기 창이나 링크로 멀리 가기 전에 부른다. Ctrl+O로 돌아올 수 있다.
    public func recordJump() {
        jumps.push(editor.current, editor.base + min(cursorIndex, text.length))
    }

    public func showMessage(_ text: String) {
        message = text
        onChanged?()
    }

    // 찾기 창에서 고른 곳으로 간다.
    public func jumpTo(_ index: Int, record: Bool = true) {
        if record { recordJump() }
        state = .normal
        moveTo(index)
        onChanged?()
    }

    // / 입력 중: 입력하는 대로 찾은 곳을 표시한다. 커서는 Enter를 눌러야 옮긴다.
    public func previewSearch(_ query: String, forward: Bool) {
        if query.isEmpty {
            restoreSearch()
            return
        }

        let found = TextSearch.next(text, query, from: cursorIndex, forward: forward).index
        editor.highlight(query, current: found)
        if found >= 0 { editor.scrollIntoView(found) }
    }

    // / 입력을 취소했을 때 전의 표시로 돌아간다.
    public func restoreSearch() {
        editor.highlight(searchShown ? search : nil, wholeWord: searchWholeWord)
        scrollCursorIntoView()
    }

    // 찾기 창에서 찾은 글을 n과 N이 이어서 찾는다. show면 찾은 글을 표시한다.
    public func useSearch(_ query: String, show: Bool = false) {
        if query.isEmpty { return }

        search = query
        searchWholeWord = false
        searchForward = true
        if show { showSearchHighlight(cursorIndex) } else { searchShown = false }
    }

    func clearSearchHighlight() {
        editor.highlight(nil)
        searchShown = false
    }

    func showSearchHighlight(_ current: Int = -1) {
        editor.highlight(search, wholeWord: searchWholeWord, current: current)
        searchShown = true
    }

    // 제목 추가처럼 Vim 밖의 명령이 글을 바꾼 뒤에 부른다.
    public func afterExternalEdit(enterInsert: Bool) {
        resetCommand()
        keys.removeAll()
        if enterInsert { state = .insert } else { syncFromEditor() }
        onChanged?()
    }

    // 앱에서 Vim 모드를 켤 때 쓴다.
    public func enterNormal() {
        resetCommand()
        state = .normal
        moveTo(editor.selectionStart)
    }

    public func executeCommandLine(_ prompt: Character, _ input: String) {
        message = ""
        resetCommand()
        if prompt == ":" {
            executeEx(input.trimmingCharacters(in: .whitespaces))
        } else {
            if !input.isEmpty {
                search = input
                searchWholeWord = false
            }
            searchForward = prompt == "/"
            let found = findSearchMatch(searchForward)
            if found >= 0 {
                recordJump()
                moveTo(found)
            }
        }
        onChanged?()
    }

    func executeEx(_ command: String) {
        // :s는 Visual로 고른 줄에 적용하므로 Visual을 끝내기 전에 기억한다.
        var visualLines: (first: Int, last: Int)?
        if isVisual {
            let all = text
            visualLines = (Outline.locate(all, min(anchor, cursorIndex)).line, Outline.locate(all, max(anchor, cursorIndex)).line)
            leaveVisual()
        }

        switch command {
        case "":
            break
        case "w":
            if host.save() { message = "저장했습니다." }
        case "wq":
            if host.save() { host.closeWindow(discardChanges: false) }
        case "x":
            if !host.isDirty || host.save() { host.closeWindow(discardChanges: false) }
        case "q", "quit":
            // 칸을 나누었으면 칸만 닫고 문서는 그대로 남으므로 저장할지 묻지 않는다.
            if host.isDirty && !host.isSplit { message = "저장하지 않은 변경이 있습니다. 저장은 :w, 버리고 닫기는 :q!" } else { host.closeWindow(discardChanges: false) }
        case "clo", "close":
            runWindowCommand("c", "")
        case "on", "only":
            runWindowCommand("o", "")
        case "new", "vnew":
            if host.splitPane(sideBySide: command == "vnew", path: nil) == nil { host.run(.newDocument) }
        case "q!":
            host.closeWindow(discardChanges: true)
        case "wa":
            if host.saveAll() { message = "모두 저장했습니다." }
        case "qa":
            if let problem = host.closeAll(discardChanges: false) { message = problem }
        case "qa!":
            _ = host.closeAll(discardChanges: true)
        case "wqa":
            if host.saveAll() { _ = host.closeAll(discardChanges: false) }
        case "noh", "nohl", "nohlsearch":
            clearSearchHighlight()
        case "bn", "bnext":
            host.run(.nextDocument)
        case "bp", "bprev", "bprevious":
            host.run(.previousDocument)
        case "bd", "bdelete":
            host.run(.closeDocument)
        case "bd!", "bdelete!":
            host.run(.discardDocument)
        case "ls", "buffers":
            host.run(.documents)
        case "enew":
            host.run(.newDocument)
        case "h", "help":
            host.run(.keySearch)
        default:
            if let line = Int(command) {
                recordJump()
                moveTo(lineTarget(line))
            } else if command.hasPrefix("e ") || command.hasPrefix("edit ") {
                let path = command[command.index(after: command.firstIndex(of: " ")!)...].trimmingCharacters(in: .whitespaces)
                if let problem = host.openPath(path) { message = problem }
            } else if let split = VimMode.splitCommand.firstMatch(in: command, range: NSRange(location: 0, length: (command as NSString).length)) {
                let name = (command as NSString).substring(with: split.range(at: 1))
                let path = split.range(at: 2).location == NSNotFound ? "" : (command as NSString).substring(with: split.range(at: 2)).trimmingCharacters(in: .whitespaces)
                if let problem = host.splitPane(sideBySide: name.hasPrefix("v"), path: path.isEmpty ? nil : path) { message = problem }
            } else if command.hasPrefix("se ") || command.hasPrefix("set ") {
                setOptions(String(command[command.index(after: command.firstIndex(of: " ")!)...]))
            } else if !trySubstitute(command, visualLines) {
                message = "지원하지 않는 명령입니다: \(command)"
            }
        }
    }

    static let substitutePattern = try! NSRegularExpression(pattern: #"^(%|'<|\d+|\.|\$)?(?:,('>|\d+|\.|\$))?s([^\sA-Za-z0-9\\])(.*)$"#)

    // :vs [파일]과 :sp [파일]. :vsplit, :vsp, :split도 같다.
    static let splitCommand = try! NSRegularExpression(pattern: "^(vs|vsp|vsplit|sp|split)(?:\\s+(.*))?$")

    // 다른 칸으로 옮겨 갔을 때. 입력 모드와 Visual은 떠난 칸에서 끝내고, 새 칸에서는 그 칸의 커서에서 Normal로 시작한다.
    // 찾은 글 표시는 새 칸으로 옮긴다.
    public func useEditor(_ next: EditorBuffer) {
        if next === editor { return }
        if isVisual { leaveVisual() }
        if searchShown { editor.highlight(nil) }
        editor = next
        if searchShown { showSearchHighlight() }
        afterDocumentSwitch()
    }

    // 칸(Vim의 창) 명령. Ctrl+W와 Space w 뒤에 누르는 키다. prefix는 없는 키를 알릴 때 쓴다.
    func runWindowCommand(_ c: Character, _ prefix: String) {
        switch c {
        case "v": _ = host.splitPane(sideBySide: true, path: nil)
        case "s": _ = host.splitPane(sideBySide: false, path: nil)
        case "h":
            // 맨 왼쪽 칸에서는 사이드바로 간다.
            if !host.focusPane("h") && !host.focusSidebar() { message = "파일 사이드바가 닫혀 있습니다. Space e로 엽니다." }
        case "j", "k", "l", "w", "W", "p":
            _ = host.focusPane(c)
        case "q": executeEx("q")
        // Doom Emacs는 SPC w d로도 닫는다. Vim의 Ctrl+W d는 다른 명령이라 받지 않는다.
        case "c", "d" where c == "c" || prefix == "SPC w":
            if !host.closePane() { message = "마지막 칸은 닫지 않습니다. 창을 닫으려면 :q" }
        case "o":
            if !host.onlyPane() { message = "칸이 하나뿐입니다." }
        case "=": host.equalizePanes()
        default: message = "없는 명령입니다: \(prefix) \(c)"
        }
    }

    // :set은 줄 번호만 안다. nu는 켜고, nonu는 끄고, nu!와 invnu는 뒤집는다. :set nu rnu처럼 여럿을 한 번에 줄 수 있다.
    func setOptions(_ options: String) {
        for option in options.split(separator: " ") {
            switch option {
            case "nu", "number": host.setLineNumbers(number: true, relative: nil)
            case "nonu", "nonumber": host.setLineNumbers(number: false, relative: nil)
            case "nu!", "number!", "invnu", "invnumber": host.run(.toggleLineNumbers)
            case "rnu", "relativenumber": host.setLineNumbers(number: nil, relative: true)
            case "nornu", "norelativenumber": host.setLineNumbers(number: nil, relative: false)
            case "rnu!", "relativenumber!", "invrnu", "invrelativenumber": host.run(.toggleRelativeLineNumbers)
            default:
                message = "지원하지 않는 설정입니다: \(option)"
                return
            }
        }
    }

    // Vim의 :s를 글자 그대로 찾아 바꾼다. [범위]s/옛/새/[g][i]. 범위는 % 또는 줄 번호이고, 없으면 지금 줄이나 Visual로 고른 줄이다.
    func trySubstitute(_ command: String, _ visualLines: (first: Int, last: Int)?) -> Bool {
        let ns = command as NSString
        guard let match = VimMode.substitutePattern.firstMatch(in: command, range: NSRange(location: 0, length: ns.length)) else { return false }
        func group(_ i: Int) -> String { match.range(at: i).location == NSNotFound ? "" : ns.substring(with: match.range(at: i)) }

        let parts = VimMode.splitSubstitute(group(4), Character(group(3)))
        let query = parts[0].isEmpty ? search : parts[0]
        if query.isEmpty {
            message = "찾을 글을 입력하세요: :s/옛/새/"
            return true
        }

        let replacement = parts.count > 1 ? parts[1] : ""
        let flags = parts.count > 2 ? parts[2] : ""
        if flags.contains("c") {
            message = "하나씩 확인하며 바꾸려면 찾아 바꾸기 막대(Cmd+Option+F)를 쓰세요."
            return true
        }

        let all = text
        let spans = Outline.lineSpans(all)
        let (first, last) = VimMode.substituteRange(group(1), group(2), visualLines, Outline.locate(all, cursorIndex).line, spans.count)
        let ignoreCase = flags.contains("i") ? true : flags.contains("I") ? false : TextSearch.ignoresCase(query)

        var places: [Int] = []
        var lastChangedLine = first
        for line in first...last {
            let lineText = all.substring(with: NSRange(location: spans[line].start, length: spans[line].end - spans[line].start)) as NSString
            let inLine = TextSearch.findAll(lineText, query, ignoreCase: ignoreCase)
            if inLine.isEmpty { continue }

            lastChangedLine = line
            for index in flags.contains("g") ? inLine : Array(inLine.prefix(1)) { places.append(spans[line].start + index) }
        }

        search = query
        searchWholeWord = false
        if places.isEmpty {
            message = "찾을 수 없습니다: \(query)"
            return true
        }

        let length = (query as NSString).length
        editor.beginChange()
        for at in places.reversed() { editor.replace(at, length, replacement) }
        editor.endChange()

        // 커서는 마지막으로 바꾼 줄에 선다. 바꾼 글에 줄바꿈이 있으면 그만큼 아래다.
        let lastLine = lastChangedLine + places.count * replacement.filter { $0 == "\n" }.count
        let newSpans = Outline.lineSpans(text)
        moveTo(firstNonBlank(newSpans[min(lastLine, newSpans.count - 1)].start))
        clearSearchHighlight()
        message = "\(places.count)곳을 바꿨습니다."
        return true
    }

    static func substituteRange(_ from: String, _ to: String, _ visualLines: (first: Int, last: Int)?, _ current: Int, _ lineCount: Int) -> (Int, Int) {
        if from == "%" { return (0, lineCount - 1) }
        if from.isEmpty || from == "'<" { return visualLines ?? (current, current) }

        func line(_ text: String) -> Int {
            switch text {
            case ".": return current
            case "$": return lineCount - 1
            default: return min(max(Int(text)! - 1, 0), lineCount - 1)
            }
        }
        let first = line(from)
        let last = to.isEmpty ? first : line(to)
        return (min(first, last), max(first, last))
    }

    // 구분 문자로 나눈다. \/ 는 글자 그대로의 /, \n은 줄바꿈, \t는 탭이다.
    static func splitSubstitute(_ rest: String, _ delimiter: Character) -> [String] {
        var parts: [String] = []
        var current = ""
        var chars = Array(rest)[...]
        while let c = chars.popFirst() {
            if c == "\\", let next = chars.popFirst() {
                switch next {
                case "n": current += "\n"
                case "t": current += "\t"
                case delimiter, "\\": current.append(next)
                default: current += "\\" + String(next)
                }
            } else if c == delimiter && parts.count < 2 {
                parts.append(current)
                current = ""
            } else {
                current.append(c)
            }
        }
        parts.append(current)
        return parts
    }

    func resetCommand() {
        count = 0
        operatorCount = 0
        op = VimMode.none

        // ys로 범위를 정했거나 cs로 바꿀 글자를 받았으면 다음 글자를 기다린다.
        pending = surroundTarget != nil ? VimMode.surroundCharKey : surroundFrom != VimMode.none ? VimMode.surroundChangeToKey : VimMode.none
    }

    func cancel() {
        let hadCommand = !isFresh
        surroundTarget = nil
        surroundFrom = VimMode.none
        leaderViaM = false
        resetCommand()
        if hadCommand { return }

        // LazyVim처럼 Esc로 찾은 글자 표시를 지운다. n을 누르면 다시 표시한다.
        if isVisual { leaveVisual() } else { clearSearchHighlight() }
    }

    func handleNormal(_ c: Character) {
        let count = max(self.count, 1)
        switch c {
        case "g", "f", "F", "t", "T", "r", "Z", "]", "[", VimMode.ctrlW, "m", "'", "`", "z":
            pending = c
            return
        case VimMode.leader:
            leaderViaM = false
            pending = c
            return
        case "d", "c", "y", ">", "<":
            op = c
            operatorCount = self.count
            self.count = 0
            return
        case "i": startInsert(cursorIndex)
        case "a": startInsert(cursorIndex < lineEnd(cursorIndex) ? stepRight(cursorIndex) : cursorIndex)
        case "I":
            // org-mode처럼 제목·목록 기호를 건너뛰고 글 앞에서 시작한다.
            let start = lineStart(cursorIndex)
            startInsert(start + Outline.textStart(substring(start, lineEnd(cursorIndex))))
        case "A": startInsert(lineEnd(cursorIndex))
        case "o": openLine(below: true)
        case "O": openLine(below: false)
        case "x": applyCharwise("d", cursorIndex, stepRightInLine(cursorIndex, count))
        case "X": applyCharwise("d", stepLeftInLine(cursorIndex, count), cursorIndex)
        case "s": applyCharwise("c", cursorIndex, stepRightInLine(cursorIndex, count))
        case "S": applyLinewise("c", cursorIndex, lineBelow(cursorIndex, count - 1))
        case "D": applyCharwise("d", cursorIndex, lineEnd(lineBelow(cursorIndex, count - 1)))
        case "C": applyCharwise("c", cursorIndex, lineEnd(lineBelow(cursorIndex, count - 1)))
        case "Y": applyLinewise("y", cursorIndex, lineBelow(cursorIndex, count - 1))
        case "p": paste(after: true, count)
        case "P": paste(after: false, count)
        case "J": joinLines(count)
        case "~": toggleCase(count)
        case "u": undo(count)
        case VimMode.ctrlR: redo(count)
        case ".": repeatLastChange(count)
        case "v": startVisual(.visual)
        case "V": startVisual(.visualLine)
        case ":", "/", "?": host.openCommandLine(c)
        case VimMode.tab: runFoldCommand("a")
        case VimMode.backTab: runFoldCommand("A")
        case "*", "#": searchWordAtCursor(forward: c == "*")
        case "H": host.run(.previousDocument)
        case "L": host.run(.nextDocument)
        case VimMode.ctrlO: goToJump(jumps.back(editor.current, editor.base + cursorIndex))
        case VimMode.ctrlI: goToJump(jumps.forward())
        case VimMode.ctrlH: runWindowCommand("h", "Ctrl+W")
        case VimMode.ctrlJ: runWindowCommand("j", "Ctrl+W")
        case VimMode.ctrlK: runWindowCommand("k", "Ctrl+W")
        case VimMode.ctrlL: runWindowCommand("l", "Ctrl+W")
        default:
            if c == VimMode.enter && actOnCursorLine() { break }
            if !tryDisplayMotion(c, count), let motion = self.motion(c, count) {
                if "GnN{}".contains(c) { recordJump() }
                move(motion)
            }
        }
        resetCommand()
    }

    // Doom Emacs의 RET: 링크면 따라가고, 체크박스면 켜고 끈다. 그 밖에는 false를 돌려주어 Vim처럼 다음 줄로 간다.
    func actOnCursorLine() -> Bool {
        if let target = linkAtCursor() {
            followLink(target)
            return true
        }

        let start = lineStart(cursorIndex)
        if !Outline.isCheckboxLine(text, Outline.locate(text, start).line) { return false }

        toggleLines(Outline.toggleCheckbox)
        return true
    }

    func linkAtCursor() -> String? {
        let start = lineStart(cursorIndex)
        return Links.at(substring(start, lineEnd(cursorIndex)), cursorIndex - start)
    }

    func followLink(_ target: String) {
        recordJump()
        if let problem = host.followLink(target) { message = problem }
    }

    func goToJump(_ target: (document: DocumentState, offset: Int)?) {
        guard let jump = target else {
            message = "더 갈 곳이 없습니다."
            return
        }

        if jump.document !== editor.current { host.switchTo(jump.document) }
        moveTo(jump.offset - editor.base)
    }

    // *, #: 커서의 단어를 통째로 찾는다.
    func searchWordAtCursor(forward: Bool) {
        guard let word = wordObject(around: false, big: false), !isSpaceAt(cursorIndex) else {
            message = "커서가 단어 위에 있어야 합니다."
            return
        }

        search = substring(word.start, word.end)
        searchWholeWord = true
        searchForward = forward

        // 커서가 단어 가운데에 있어도 같은 단어를 다시 찾지 않도록 단어의 시작에서 찾는다.
        cursorIndex = word.start
        let found = findSearchMatch(forward)
        if found < 0 { return }

        recordJump()
        moveTo(found)
    }

    func setMark(_ name: Character) {
        guard name.isASCII && name.isLowercase else {
            message = "마크 이름은 a부터 z까지입니다."
            return
        }

        editor.current.marks[name] = editor.current.createAnchor(editor.base + cursorIndex)
        message = "마크 \(name)"
    }

    // ` 는 그 글자로, ' 는 그 줄의 글 시작으로 간다.
    func markMotion(_ kind: Character, _ name: Character) -> Motion? {
        guard let mark = editor.current.marks[name] else {
            message = "마크가 없습니다: \(name)"
            return nil
        }

        let target = mark.offset - editor.base
        if target < 0 || target > text.length {
            message = "구역 밖의 마크입니다."
            return nil
        }
        return kind == "`" ? Motion(target: target, kind: .exclusive) : Motion(target: firstNonBlank(target), kind: .linewise)
    }

    func pickMark() {
        let document = editor.current
        let items = document.marks.sorted { $0.key < $1.key }.map {
            PickerItem("\($0.key)  \(document.lineLabel($0.value.offset))", "", $0.value.offset)
        }
        if items.isEmpty {
            message = "마크가 없습니다. m과 글자로 만듭니다."
            return
        }
        host.pick("마크", items) { [weak self] item in
            guard let self else { return }
            self.jumpTo((item.value as! Int) - self.editor.base)
        }
    }

    func pickJump() {
        let items = jumps.list.map { PickerItem($0.document.lineLabel($0.offset), "", $0) }
        if items.isEmpty {
            message = "점프 기록이 없습니다."
            return
        }

        host.pick("점프 기록", items) { [weak self] item in
            guard let self, let (document, offset) = item.value as? (DocumentState, Int) else { return }
            self.recordJump()
            if document !== self.editor.current { self.host.switchTo(document) }
            self.jumpTo(offset - self.editor.base, record: false)
        }
    }

    func handleOperatorTarget(_ c: Character) {
        let count = max(operatorCount, 1) * max(self.count, 1)
        if "iagfFtT][`'".contains(c) {
            pending = c
            return
        }

        if c == "s" && "ydc".contains(op) {
            startSurround()
            return
        }

        if c == "s" && op == VimMode.surroundOperator {
            // yss: 줄 전체. 제목·목록 기호와 끝 공백은 빼고 감싼다.
            let start = lineStart(cursorIndex)
            let end = lineEnd(cursorIndex)
            let textStart = start + Outline.textStart(substring(start, end))
            setSurroundTarget(min(textStart, end), end, linewise: false)
        } else if c == op {
            applyLinewise(op, cursorIndex, lineBelow(cursorIndex, count - 1))
        } else if op == "c" && (c == "w" || c == "W") && !isSpaceAt(cursorIndex) {
            // cw는 뒤 공백을 남긴다.
            var end = endOfWord(cursorIndex, big: c == "W")
            for _ in 1..<max(count, 1) { end = wordEnd(end, big: c == "W") }
            applyCharwise("c", cursorIndex, stepRight(end))
        } else if let motion = motion(c, count) {
            applyMotion(c, motion)
        }
        resetCommand()
    }

    func handlePending(_ c: Character) {
        let kind = pending
        pending = VimMode.none
        let count = max(operatorCount, 1) * max(self.count, 1)
        switch kind {
        case "g":
            if c == "g" { perform(c, goToLine(self.count > 0 ? self.count : 1), jump: true) }
            else if c == "h" { perform(c, headingMotion(.parent, count), jump: true) }
            else if c == "j" && op == VimMode.none { moveDisplayLines(count) }
            else if c == "k" && op == VimMode.none { moveDisplayLines(-count) }
            else if (c == "x" || c == "f") && op == VimMode.none {
                if let target = linkAtCursor() { followLink(target) } else { message = "커서가 링크 위에 있어야 합니다." }
            } else { message = "없는 명령입니다: g \(c)" }
        case "m":
            setMark(c)
        case "'", "`":
            perform(c, markMotion(kind, c), jump: true)
        case "]", "[":
            handleBracket(forward: kind == "]", c, count)
        case "f", "F", "t", "T":
            findKind = kind
            findTarget = c
            perform(c, findMotion(kind, c, count, again: false))
        case "r":
            replaceChars(c, count)
        case "Z":
            if c == "Z" { executeEx("x") }
            else if c == "Q" { executeEx("q!") }
            else { message = "없는 명령입니다: Z \(c)" }
        case "i", "a":
            if c == "p" || c == "R" {
                if let lines = lineObject(around: kind == "a", c) { applyLineObject(lines.first, lines.last) }
            } else if let range = textObject(around: kind == "a", c) {
                applyTextObject(range.start, range.end)
            }
        case "z":
            if ["t", "z", "b", VimMode.enter, ".", "-"].contains(c) { scrollCursorLine(c) } else { runFoldCommand(c) }
        case VimMode.ctrlW:
            runWindowCommand(c, "Ctrl+W")
        case VimMode.windowPrefix:
            runWindowCommand(c, "SPC w")
        case VimMode.notesPrefix:
            if c == "o" { host.run(.openNotesFolder) }
            // Doom Emacs의 SPC n d(날짜 노트).
            else if c == "d" { host.run(.openTodayNote) }
            // 제목 한 줄로 새 노트(Doom의 SPC n f처럼 노트를 만든다).
            else if c == "n" { host.run(.newNote) }
            // 글 폴더의 _templates/에서 템플릿을 골라 넣는다.
            else if c == "t" { host.run(.insertTemplate) }
            // 커서가 있는 구역을 새 노트로 뺀다(extract).
            else if c == "e" { host.run(.extractNote) }
            // 이 노트를 가리키는 노트(backlinks).
            else if c == "b" { host.run(.backlinks) }
            // 여러 노트의 빈 체크박스(questions).
            else if c == "q" { host.run(.openCheckboxes) }
            // 읽다가 걸린 곳에 메모를 붙이고(remark), 붙인 메모를 모아 본다.
            else if c == "r" { host.run(.addReadingNote) }
            else if c == "R" { host.run(.pickReadingNote) }
            // 커서의 단어를 설정 노트에서 찾는다(setting).
            else if c == "s" { host.run(.findSetting) }
            // 장면의 버전을 남기고(version), 남긴 버전과 견준다.
            else if c == "v" { host.run(.saveVersion) }
            else if c == "V" { host.run(.compareVersion) }
            // 글쓰기 규칙을 옆에 띄운다(guide).
            else if c == "g" { host.run(.toggleRules) }
            else { message = "없는 명령입니다: SPC n \(c)" }
        case VimMode.openPrefix:
            if c == "p" { host.toggleSidebar() } else { message = "없는 명령입니다: SPC o \(c)" }
        case VimMode.surroundCharKey:
            if let target = surroundTarget { surround(target, c) }
            surroundTarget = nil
        case VimMode.surroundDeleteKey:
            changeSurrounding(c, "", "")
        case VimMode.surroundChangeFromKey:
            surroundFrom = c
        case VimMode.surroundChangeToKey:
            let from = surroundFrom
            surroundFrom = VimMode.none
            if !VimMode.isControl(c) {
                let (open, close) = VimMode.surroundPair(c)
                changeSurrounding(from, open, close)
            }
        case VimMode.leader:
            // Doom Emacs의 org-mode 명령은 SPC m h처럼 m을 거치므로, 손에 익은 m은 건너뛴다.
            if c == "m" {
                leaderViaM = true
                pending = VimMode.leader
                return
            }
            if let prefix = VimMode.leaderPrefix(c) {
                pending = prefix
                return
            }
            runLeaderCommand(c)
        case VimMode.sectionPrefix:
            runSectionCommand(c)
        case VimMode.filePrefix:
            runFileCommand(c)
        case VimMode.documentPrefix:
            runDocumentCommand(c)
        case VimMode.linkPrefix:
            if c == "l" { host.run(.insertLink) } else { message = "없는 명령입니다: SPC l \(c)" }
        case VimMode.togglePrefix:
            if c == "z" { host.run(.toggleZen) }
            else if c == "Z" { host.run(.toggleZenFullscreen) }
            else if c == "c" { host.run(.pickTheme) }
            else if c == "l" { host.run(.toggleLineNumbers) }
            else if c == "r" { host.run(.toggleRelativeLineNumbers) }
            else if c == "h" { host.run(.toggleHeadingSize) }
            else if c == "m" { host.run(.toggleHideMarkup) }
            else if c == "i" { host.run(.toggleImages) }
            else { message = "없는 명령입니다: SPC t \(c)" }
        case VimMode.interfacePrefix:
            if c == "z" { host.run(.toggleZen) } else { message = "없는 명령입니다: SPC u \(c)" }
        case VimMode.quitPrefix:
            // Doom의 SPC q q. 저장하지 않은 문서는 창을 닫을 때처럼 하나씩 묻는다.
            if c == "q" { host.run(.quit) } else { message = "없는 명령입니다: SPC q \(c)" }
        default:
            break
        }
        resetCommand()
    }

    static func leaderPrefix(_ c: Character) -> Character? {
        switch c {
        case "s": return sectionPrefix
        case "o": return openPrefix
        case "f": return filePrefix
        case "b": return documentPrefix
        case "l": return linkPrefix
        case "t": return togglePrefix
        case "u": return interfacePrefix
        case "q": return quitPrefix
        case "w": return windowPrefix
        case "n": return notesPrefix
        default: return nil
        }
    }

    func runFileCommand(_ c: Character) {
        switch c {
        case "f": host.run(.findFile)
        case "r": host.run(.recentFiles)
        case "s": if host.save() { message = "저장했습니다." }
        case "S": host.run(.saveAs)
        default: message = "없는 명령입니다: SPC f \(c)"
        }
    }

    func runDocumentCommand(_ c: Character) {
        switch c {
        case "b": host.run(.documents)
        case "n", "]": host.run(.nextDocument)
        case "p", "[": host.run(.previousDocument)
        case "d", "k": host.run(.closeDocument)
        // Doom의 SPC b O(kill other buffers), SPC b K(kill all buffers).
        case "O": host.run(.closeOtherDocuments)
        case "K": host.run(.closeAllDocuments)
        case "N": host.run(.newDocument)
        default: message = "없는 명령입니다: SPC b \(c)"
        }
    }

    func runLeaderCommand(_ c: Character) {
        switch c {
        case "h", "*": toggleLines(Outline.toggleHeading)
        case "i": toggleLines(Outline.toggleListItem)
        case "x": toggleLines(Outline.toggleCheckbox)
        case "e": host.toggleSidebar()
        case VimMode.leader: host.run(.findFile)

        // Doom Emacs에서 SPC .은 파일 찾기이고, SPC m .은 제목 찾기다.
        case ".": host.run(leaderViaM ? .headings : .findFile)

        case ",": host.run(.documents)
        case "`": host.run(.otherDocument)
        case "/": host.run(.searchFolder)

        // Doom Emacs의 SPC h는 제목 키가 차지하므로, LazyVim의 SPC ?와 Doom의 M-x 자리인 SPC :로 연다.
        case "?", ":": host.run(.keySearch)
        default: message = "없는 명령입니다: SPC \(c)"
        }
    }

    // Doom Emacs의 SPC m s: 커서가 구역 어디에 있든 그 구역 전체에 적용한다.
    func runSectionCommand(_ c: Character) {
        switch c {
        case "N": widen(); return
        case "i": host.run(.headings); return
        case "s", "b": host.run(.searchLines); return
        case "p": host.run(.searchFolder); return
        case "r": pickMark(); return
        case "J": pickJump(); return
        case "R": host.run(.findReplace); return
        default: break
        }

        let all = text
        let line = Outline.locate(all, cursorIndex).line
        guard let section = Outline.sectionLines(all, line, includeTrailingBlanks: c == "d") else {
            message = "제목 아래에서 쓸 수 있습니다."
            return
        }

        let spans = Outline.lineSpans(all)
        let heading = spans[section.first].start
        if isVisual {
            keys.removeAll()
            state = .normal
        }

        switch c {
        case "k", "j":
            editor.select(heading)
            if !Outline.move(editor, c == "k" ? -1 : 1) { message = "더 옮길 수 없습니다." }
            moveTo(editor.selectionStart)
            completeChange()
        case "h", "l":
            editor.select(heading)
            if !Outline.changeLevel(editor, c == "h" ? -1 : 1, withChildren: true) { message = "더 옮길 수 없습니다." }
            moveTo(firstNonBlank(editor.selectionStart))
            completeChange()
        case "d":
            applyLinewise("d", heading, spans[section.last].start)
        case "y":
            applyLinewise("y", heading, spans[section.last].start)
        case "n":
            narrowTo(heading, spans[section.last].end)
        default:
            message = "없는 명령입니다: SPC s \(c)"
        }
    }

    // Doom Emacs의 접기 키. 접혀서 커서가 숨었으면 그 제목 줄로 옮긴다.
    // zt zz zb: 커서 줄을 화면의 맨 위·가운데·맨 아래로 굴린다. 커서는 그대로다. Visual 선택도 그대로 둔다.
    // 숫자를 붙이면 그 번호의 줄로 같은 열을 지켜 간다. z Enter, z., z-는 같은 곳으로 굴리고 줄의 첫 글자로 간다.
    func scrollCursorLine(_ c: Character) {
        if count > 0 {
            let spans = Outline.lineSpans(text)
            moveTo(atColumn(spans[min(count, spans.count) - 1].start), keepColumn: true)
        }
        if [VimMode.enter, ".", "-"].contains(c) { moveTo(firstNonBlank(cursorIndex)) }
        let place: Double = c == "t" || c == VimMode.enter ? 0 : c == "z" || c == "." ? 0.5 : 1
        editor.scrollLine(cursorIndex, to: place)
    }

    func runFoldCommand(_ c: Character) {
        if isVisual { return }

        let folds = editor.folds
        switch c {
        case "a": if !folds.toggle(cursorIndex) { message = "접을 내용이 없습니다." }
        case "c", "C": if !folds.close(cursorIndex) { message = "접을 내용이 없습니다." }
        case "o": folds.open(cursorIndex)
        case "O": folds.openSubtree(cursorIndex)
        case "M": folds.closeAll()
        case "R": folds.openAll()
        case "m": folds.showFewerLevels()
        case "r": folds.showMoreLevels()
        case "A": folds.cycleAll()
        case "n": narrowToSection(); return
        case "N": widen(); return
        default:
            message = "없는 명령입니다: z \(c)"
            return
        }

        if let fold = folds.around(cursorIndex) { moveTo(firstNonBlank(lineStart(fold.start))) } else { moveTo(cursorIndex) }
    }

    func narrowToSection() {
        let all = text
        guard let section = Outline.sectionLines(all, Outline.locate(all, cursorIndex).line, includeTrailingBlanks: false) else {
            message = "제목 아래에서 쓸 수 있습니다."
            return
        }

        let spans = Outline.lineSpans(all)
        narrowTo(spans[section.first].start, spans[section.last].end)
    }

    func narrowTo(_ start: Int, _ end: Int) {
        if isVisual { state = .normal }
        let keep = editor.store.selection
        editor.narrow(start, end)
        editor.store.selection = keep
        moveTo(editor.selectionStart)
    }

    func widen() {
        if !editor.isNarrowed {
            message = "구역만 보는 중이 아닙니다."
            return
        }

        let keep = editor.store.selection
        editor.widen()
        editor.store.selection = keep
        moveTo(editor.selectionStart)
    }

    // ys, ds, cs를 받은 뒤: ys는 이어서 범위를, ds와 cs는 글자를 받는다.
    func startSurround() {
        let previous = op
        count = 0
        if previous == "y" {
            op = VimMode.surroundOperator
            return
        }

        op = VimMode.none
        pending = previous == "d" ? VimMode.surroundDeleteKey : VimMode.surroundChangeFromKey
    }

    func setSurroundTarget(_ start: Int, _ end: Int, linewise: Bool) {
        surroundTarget = SurroundTarget(start: start, end: end, linewise: linewise)
    }

    // vim-surround와 같다: 여는 괄호는 안쪽에 공백을 넣고, 닫는 괄호는 붙인다. 그 밖의 글자는 양쪽에 그대로 쓴다.
    static func surroundPair(_ c: Character) -> (String, String) {
        switch c {
        case "(": return ("( ", " )")
        case "[": return ("[ ", " ]")
        case "{": return ("{ ", " }")
        case ")", "b": return ("(", ")")
        case "]", "r": return ("[", "]")
        case "}", "B": return ("{", "}")
        case "<", ">", "a": return ("<", ">")
        default: return (String(c), String(c))
        }
    }

    static func isControl(_ c: Character) -> Bool {
        c.unicodeScalars.allSatisfy { CharacterSet.controlCharacters.contains($0) }
    }

    func surround(_ target: SurroundTarget, _ c: Character) {
        if VimMode.isControl(c) { return }

        // Visual에서 한 변경은 . 으로 되풀이하지 않는다.
        if isVisual {
            keys.removeAll()
            state = .normal
        }

        var (open, close) = VimMode.surroundPair(c)
        if target.linewise {
            open += editor.newline
            close = editor.newline + close
        }

        editor.beginChange()
        replaceRange(target.end, target.end, close)
        replaceRange(target.start, target.start, open)
        editor.endChange()
        moveTo(target.start)
        completeChange()
    }

    // ds, cs: 커서를 둘러싼 한 쌍을 지우거나 바꾼다. 여는 괄호로 고르면 안쪽 공백도 함께 없앤다.
    func changeSurrounding(_ c: Character, _ open: String, _ close: String) {
        if VimMode.isControl(c) { return }

        guard let pair = surroundingRange(c) else {
            message = "둘러싼 글자를 찾을 수 없습니다: \(c)"
            return
        }

        var innerStart = pair.start + 1
        var innerEnd = pair.end - 1
        if "([{".contains(c) {
            while innerStart < innerEnd && isBlankChar(innerStart) { innerStart += 1 }
            while innerEnd > innerStart && isBlankChar(innerEnd - 1) { innerEnd -= 1 }
        }

        editor.beginChange()
        replaceRange(innerEnd, pair.end, close)
        replaceRange(pair.start, innerStart, open)
        editor.endChange()
        moveTo(pair.start)
        completeChange()
    }

    func surroundingRange(_ c: Character) -> (start: Int, end: Int)? {
        switch c {
        case "(", ")", "b", "[", "]", "{", "}", "B", "<", ">", "\"", "'", "`": return textObject(around: true, c)
        case "r": return textObject(around: true, "]")
        case "a": return textObject(around: true, ">")
        default: return nearestPair(c)
        }
    }

    // 괄호가 아닌 글자는 줄 안에서 커서에 가장 가까운 앞뒤 한 쌍을 고른다. *굵게*의 별표 같은 것이다.
    func nearestPair(_ c: Character) -> (start: Int, end: Int)? {
        guard String(c).utf16.count == 1, let unit = String(c).utf16.first else { return nil }
        let all = text
        let start = lineStart(cursorIndex)
        let end = lineEnd(cursorIndex)
        var before = -1
        var i = cursorIndex - 1
        while i >= start && before < 0 {
            if all.character(at: i) == unit { before = i }
            i -= 1
        }

        var after = -1
        i = cursorIndex + 1
        while i < end && after < 0 {
            if all.character(at: i) == unit { after = i }
            i += 1
        }

        // 커서가 그 글자 위에 있으면 뒤에 짝이 있을 때 여는 쪽으로, 없으면 닫는 쪽으로 본다.
        if cursorIndex < end && all.character(at: cursorIndex) == unit {
            if after >= 0 { before = cursorIndex } else { after = cursorIndex }
        }
        return before >= 0 && after >= 0 ? (before, after + 1) : nil
    }

    func handleBracket(forward: Bool, _ c: Character, _ count: Int) {
        if c == "h" { perform(c, headingMotion(forward ? .nextSameLevel : .previousSameLevel, count), jump: true) }
        else if c == (forward ? "]" : "[") { perform(c, headingMotion(forward ? .next : .previous, count), jump: true) }
        else if c == "b" && op == VimMode.none && !isVisual { host.run(forward ? .nextDocument : .previousDocument) }
        else if c == VimMode.leader && op == VimMode.none && !isVisual { insertBlankLines(below: forward, count) }
        else { message = "없는 명령입니다: \(forward ? "]" : "[") \(c)" }
    }

    func headingMotion(_ jump: HeadingJump, _ count: Int) -> Motion? {
        let all = text
        var line = Outline.locate(all, cursorIndex).line
        let spans = Outline.lineSpans(all)
        var moved = false
        for _ in 0..<count {
            // Doom Emacs처럼 보이는 제목으로만 간다.
            var next = Outline.findHeading(all, line, jump)
            while next >= 0 && editor.folds.around(spans[next].start) != nil { next = Outline.findHeading(all, next, jump) }
            if next < 0 { break }
            line = next
            moved = true
        }
        return moved ? Motion(target: firstNonBlank(spans[line].start), kind: .exclusive) : nil
    }

    // Doom Emacs의 ] SPC, [ SPC: 커서는 그대로 두고 빈 줄만 넣는다.
    func insertBlankLines(below: Bool, _ count: Int) {
        let lines = String(repeating: editor.newline, count: count)
        if below {
            let end = lineEnd(cursorIndex)
            replaceRange(end, end, lines)
            moveTo(cursorIndex)
        } else {
            let start = lineStart(cursorIndex)
            replaceRange(start, start, lines)
            moveTo(cursorIndex + (lines as NSString).length)
        }
        completeChange()
    }

    // 줄 단위 텍스트 객체: p는 문단, R은 evil-org처럼 제목이 감싸는 구역이다. 줄 안의 위치 두 개를 돌려준다.
    func lineObject(around: Bool, _ c: Character) -> (first: Int, last: Int)? {
        let all = text
        let spans = Outline.lineSpans(all)
        let line = Outline.locate(all, cursorIndex).line
        if c == "R" {
            guard let section = Outline.sectionLines(all, line, includeTrailingBlanks: around) else { return nil }

            // iR은 제목 줄을 뺀 본문이다.
            let first = around ? section.first : section.first + 1
            return first > section.last ? nil : (spans[first].start, spans[section.last].start)
        }

        func isBlank(_ i: Int) -> Bool {
            all.substring(with: NSRange(location: spans[i].start, length: spans[i].end - spans[i].start)).allSatisfy(\.isWhitespace)
        }
        let blank = isBlank(line)
        var top = line
        var bottom = line
        while top > 0 && isBlank(top - 1) == blank { top -= 1 }
        while bottom + 1 < spans.count && isBlank(bottom + 1) == blank { bottom += 1 }
        if around {
            // ap는 뒤 빈 줄까지, 뒤에 빈 줄이 없으면 앞 빈 줄까지 포함한다.
            var after = bottom
            while after + 1 < spans.count && isBlank(after + 1) != blank { after += 1 }
            if after > bottom { bottom = after } else { while top > 0 && isBlank(top - 1) != blank { top -= 1 } }
        }
        return (spans[top].start, spans[bottom].start)
    }

    func applyLineObject(_ first: Int, _ last: Int) {
        if isVisual {
            state = .visualLine
            anchor = first
            cursorIndex = clamp(last)
            applySelection()
        } else {
            applyLinewise(op, first, last)
        }
    }

    // 지금 줄이나 Visual로 고른 줄을 바꾼다. 빈 줄이 새 제목·항목이 되면 바로 입력할 수 있게 한다.
    func toggleLines(_ toggle: (EditorBuffer) -> Bool) {
        // Visual에서 한 변경은 . 으로 되풀이하지 않는다.
        if isVisual { keys.removeAll() }

        let startsEmptyLine = toggle(editor)
        state = .normal
        if startsEmptyLine {
            startInsert(editor.selectionStart)
        } else {
            moveTo(editor.selectionStart)
            completeChange()
        }
    }

    func applyTextObject(_ start: Int, _ end: Int) {
        if isVisual {
            state = .visual
            anchor = start
            cursorIndex = clamp(stepLeft(end))
            applySelection()
        } else {
            applyCharwise(op, start, end)
        }
    }

    func perform(_ key: Character, _ motion: Motion?, jump: Bool = false) {
        guard let motion else { return }

        if op != VimMode.none {
            applyMotion(key, motion)
            return
        }
        if jump && !isVisual { recordJump() }
        move(motion)
    }

    func move(_ motion: Motion) {
        let sticky = motion.stickToEnd || (motion.keepColumn && stickToEnd)
        moveTo(motion.target, keepColumn: motion.keepColumn)
        stickToEnd = sticky
    }

    func moveTo(_ index: Int, keepColumn: Bool = false) {
        cursorIndex = clamp(index)

        // 찾기처럼 접힌 곳으로 바로 가면 그곳을 편다. 움직임은 접힌 곳을 건너뛰므로 여기에 오지 않는다.
        editor.folds.reveal(cursorIndex)
        if !keepColumn { rememberColumn() }
        applySelection()
        scrollCursorIntoView()
    }

    func rememberColumn() {
        column = cursorIndex - lineStart(cursorIndex)
        stickToEnd = false
    }

    func applySelection() {
        if isVisual {
            let (start, end) = visualRange()
            editor.select(start, end - start)
        } else {
            editor.select(cursorIndex)
        }
    }

    func scrollCursorIntoView() {
        editor.scrollIntoView(cursorIndex)
    }

    func visualRange() -> (Int, Int) {
        let low = min(anchor, cursorIndex)
        let high = max(anchor, cursorIndex)
        if state == .visualLine {
            let next = nextVisibleLine(high)
            return (lineStart(low), next < 0 ? text.length : next)
        }
        return (low, high < lineEnd(high) ? stepRight(high) : high)
    }

    func startVisual(_ next: VimState) {
        anchor = cursorIndex
        state = next
        applySelection()
    }

    func leaveVisual() {
        state = .normal
        moveTo(cursorIndex)
    }

    func handleVisual(_ c: Character) {
        let count = max(self.count, 1)
        switch c {
        case "g", "f", "F", "t", "T", "i", "a", "]", "[", "'", "`":
            pending = c
            return
        case VimMode.leader:
            leaderViaM = false
            pending = c
            return
        case "v", "V":
            let target: VimState = c == "v" ? .visual : .visualLine
            if state == target {
                leaveVisual()
            } else {
                state = target
                applySelection()
            }
        case "o":
            (anchor, cursorIndex) = (cursorIndex, anchor)
            applySelection()
        case "d", "x": runVisualOperator("d")
        case "y": runVisualOperator("y")
        case "c", "s": runVisualOperator("c")
        case "S":
            var (selectedStart, selectedEnd) = visualRange()
            let linewise = state == .visualLine
            if linewise { selectedEnd = lineEnd(selectedEnd > selectedStart ? selectedEnd - 1 : selectedStart) }
            setSurroundTarget(selectedStart, selectedEnd, linewise: linewise)
        case ">", "<": runVisualOperator(c)
        case "p": replaceSelectionWithRegister()
        case ":", "/", "?": host.openCommandLine(c)
        default:
            if !tryDisplayMotion(c, count), let motion = motion(c, count) { move(motion) }
        }
        resetCommand()
    }

    func runVisualOperator(_ visualOp: Character) {
        let low = min(anchor, cursorIndex)
        let high = max(anchor, cursorIndex)
        let wholeLines = state == .visualLine
        let (start, end) = visualRange()

        // Visual에서 한 변경은 . 으로 되풀이하지 않는다.
        keys.removeAll()
        state = .normal
        if wholeLines { applyLinewise(visualOp, low, high) } else { applyCharwise(visualOp, start, end) }
    }

    func replaceSelectionWithRegister() {
        pickUpClipboard()
        let (start, end) = visualRange()
        let replaced = substring(start, end)
        let pasted = register

        keys.removeAll()
        state = .normal
        replaceRange(start, end, pasted)
        setRegister(replaced, linewise: false)
        moveTo(start)
    }

    func motion(_ c: Character, _ count: Int) -> Motion? {
        switch c {
        case "h": return Motion(target: stepLeftInLine(cursorIndex, count), kind: .exclusive)
        case "l": return Motion(target: stepRightInLine(cursorIndex, count), kind: .exclusive)
        case "j": return vertical(count)
        case "k": return vertical(-count)
        case "0": return Motion(target: lineStart(cursorIndex), kind: .exclusive)
        case "^": return Motion(target: firstNonBlank(cursorIndex), kind: .exclusive)
        case "$": return endOfLine(count)
        case "w": return Motion(target: repeatStep(count) { self.wordForward($0, big: false) }, kind: .exclusive)
        case "W": return Motion(target: repeatStep(count) { self.wordForward($0, big: true) }, kind: .exclusive)
        case "b": return Motion(target: repeatStep(count) { self.wordBack($0, big: false) }, kind: .exclusive)
        case "B": return Motion(target: repeatStep(count) { self.wordBack($0, big: true) }, kind: .exclusive)
        case "e": return Motion(target: repeatStep(count) { self.wordEnd($0, big: false) }, kind: .inclusive)
        case "E": return Motion(target: repeatStep(count) { self.wordEnd($0, big: true) }, kind: .inclusive)
        case "G": return goToLine(self.count > 0 ? self.count : Int.max)
        case "}": return Motion(target: repeatStep(count, paragraphForward), kind: .exclusive)
        case "%": return matchPairMotion()
        case "{": return Motion(target: repeatStep(count, paragraphBack), kind: .exclusive)
        case ";": return findKind == VimMode.none ? nil : findMotion(findKind, findTarget, count, again: true)
        case ",": return findKind == VimMode.none ? nil : findMotion(VimMode.reversed(findKind), findTarget, count, again: true)
        case "n": return searchMotion(searchForward)
        case "N": return searchMotion(!searchForward)
        case VimMode.enter, "+": return nextLineMotion(count)
        case "-": return nextLineMotion(-count)
        default: return nil
        }
    }

    func tryDisplayMotion(_ c: Character, _ count: Int) -> Bool {
        let lines: Int
        switch c {
        case VimMode.ctrlD: lines = count * editor.viewLines() / 2
        case VimMode.ctrlU: lines = -count * editor.viewLines() / 2
        case VimMode.pageDown: lines = count * editor.viewLines()
        case VimMode.pageUp: lines = -count * editor.viewLines()
        default: lines = 0
        }
        if lines == 0 { return false }

        moveDisplayLines(lines)
        return true
    }

    func moveDisplayLines(_ delta: Int) {
        moveTo(visible(editor.moveDisplayLines(cursorIndex, delta)))
    }

    func repeatStep(_ count: Int, _ step: (Int) -> Int) -> Int {
        var i = cursorIndex
        for _ in 0..<count {
            var next = step(i)

            // 접힌 곳은 없는 것처럼 건너뛴다.
            while let fold = editor.folds.around(next) { next = next > i ? afterFold(fold) : step(fold.start) }
            i = next
        }
        return i
    }

    func afterFold(_ fold: Span) -> Int {
        let after = nextLineStart(fold.end)
        return after >= 0 ? after : fold.start
    }

    // 접혀서 보이지 않는 위치면 접힌 줄의 끝, 아니면 그대로다.
    func visible(_ index: Int) -> Int {
        editor.folds.around(index)?.start ?? index
    }

    // 접힌 줄을 건너뛴 다음 줄의 시작. 없으면 -1.
    func nextVisibleLine(_ i: Int) -> Int {
        nextLineStart(editor.folds.endOwned(by: lineEnd(i)) ?? i)
    }

    func previousVisibleLine(_ i: Int) -> Int {
        let previous = previousLineStart(i)
        if previous >= 0, let fold = editor.folds.around(previous) { return lineStart(fold.start) }
        return previous
    }

    func vertical(_ delta: Int) -> Motion? {
        var start = lineStart(cursorIndex)
        var moved = false
        for _ in 0..<abs(delta) {
            let next = delta > 0 ? nextVisibleLine(start) : previousVisibleLine(start)
            if next < 0 { break }
            start = next
            moved = true
        }
        return moved ? Motion(target: atColumn(start), kind: .linewise, keepColumn: true) : nil
    }

    func nextLineMotion(_ delta: Int) -> Motion? {
        vertical(delta).map { Motion(target: firstNonBlank($0.target), kind: .linewise) }
    }

    func endOfLine(_ count: Int) -> Motion {
        let line = lineBelow(cursorIndex, count - 1)
        let end = lineEnd(line)
        return Motion(target: end > lineStart(line) ? stepLeft(end) : end, kind: .inclusive, stickToEnd: true)
    }

    func goToLine(_ number: Int) -> Motion {
        let target = lineTarget(number)
        return Motion(target: firstNonBlank(editor.folds.around(target).map { lineStart($0.start) } ?? target), kind: .linewise)
    }

    func lineTarget(_ number: Int) -> Int {
        let spans = Outline.lineSpans(text)
        let line = number == Int.max ? spans.count - 1 : min(max(number - 1, 0), spans.count - 1)
        return firstNonBlank(spans[line].start)
    }

    func atColumn(_ start: Int) -> Int {
        let end = lineEnd(start)
        return clamp(stickToEnd ? end : min(start + column, end))
    }

    func wordForward(_ from: Int, big: Bool) -> Int {
        let all = text
        var i = from
        if i < all.length && !isWhite(i) {
            let kind = charClass(i, big: big)
            while i < all.length && charClass(i, big: big) == kind { i += 1 }
        }

        // 빈 줄도 단어로 친다.
        while i < all.length && isWhite(i) {
            if all.character(at: i) == 10 && i + 1 < all.length && (all.character(at: i + 1) == 13 || all.character(at: i + 1) == 10) { return i + 1 }
            i += 1
        }
        return i
    }

    func wordEnd(_ from: Int, big: Bool) -> Int {
        let all = text
        var i = from + 1
        while i < all.length && isWhite(i) { i += 1 }
        if i >= all.length { return max(all.length - 1, 0) }
        return endOfWord(i, big: big)
    }

    func endOfWord(_ from: Int, big: Bool) -> Int {
        let all = text
        var i = from
        let kind = charClass(i, big: big)
        while i + 1 < all.length && charClass(i + 1, big: big) == kind { i += 1 }
        return i
    }

    func wordBack(_ from: Int, big: Bool) -> Int {
        if from == 0 { return 0 }

        var i = from - 1
        while i > 0 && isWhite(i) {
            // 빈 줄도 단어로 친다.
            if text.character(at: i) == 10 && lineStart(i) == lineEnd(lineStart(i)) { return lineStart(i) }
            i -= 1
        }

        let kind = charClass(i, big: big)
        while i > 0 && charClass(i - 1, big: big) == kind { i -= 1 }
        return i
    }

    func charClass(_ i: Int, big: Bool) -> Int {
        if isWhite(i) { return 0 }
        if big { return 1 }
        let c = text.character(at: i)
        guard let scalar = Unicode.Scalar(c) else { return 2 }
        return CharacterSet.alphanumerics.contains(scalar) || c == 95 ? 2 : 1
    }

    func isWhite(_ i: Int) -> Bool {
        guard let scalar = Unicode.Scalar(text.character(at: i)) else { return false }
        return CharacterSet.whitespacesAndNewlines.contains(scalar)
    }

    func isBlankChar(_ i: Int) -> Bool {
        let c = text.character(at: i)
        return c == 32 || c == 9
    }

    func isSpaceAt(_ i: Int) -> Bool {
        i >= text.length || isWhite(i)
    }

    func isBlankLine(_ start: Int) -> Bool {
        substring(start, lineEnd(start)).allSatisfy(\.isWhitespace)
    }

    func paragraphForward(_ i: Int) -> Int {
        var line = lineStart(i)
        while line >= 0 && isBlankLine(line) { line = nextLineStart(line) }
        while line >= 0 && !isBlankLine(line) { line = nextLineStart(line) }
        return line < 0 ? text.length : line
    }

    func paragraphBack(_ i: Int) -> Int {
        var line = lineStart(i)
        while line >= 0 && isBlankLine(line) { line = previousLineStart(line) }
        while line >= 0 && !isBlankLine(line) { line = previousLineStart(line) }
        return line < 0 ? 0 : line
    }

    static func reversed(_ kind: Character) -> Character {
        switch kind {
        case "f": return "F"
        case "F": return "f"
        case "t": return "T"
        default: return "t"
        }
    }

    func findMotion(_ kind: Character, _ target: Character, _ count: Int, again: Bool) -> Motion? {
        guard String(target).utf16.count == 1, let unit = String(target).utf16.first else { return nil }
        let all = text
        let start = lineStart(cursorIndex)
        let end = lineEnd(cursorIndex)
        let forward = kind == "f" || kind == "t"
        let step = forward ? 1 : -1
        let till = kind == "t" || kind == "T"

        // ; 로 되풀이할 때 t는 바로 앞 글자에 멈춰 있으므로 한 칸 건너뛰고 찾는다.
        var i = again && till ? cursorIndex + step : cursorIndex
        for _ in 0..<count {
            i += step
            while i >= start && i < end && all.character(at: i) != unit { i += step }
            if i < start || i >= end { return nil }
        }
        return Motion(target: till ? i - step : i, kind: forward ? .inclusive : .exclusive)
    }

    // %: 커서의 괄호, 괄호 위가 아니면 이 줄에서 커서 뒤의 첫 괄호와 짝인 괄호로 간다. 따옴표는 Vim처럼 다루지 않는다.
    func matchPairMotion() -> Motion? {
        let opens = Array("([{".utf16)
        let closes = Array(")]}".utf16)
        let all = text
        let end = lineEnd(cursorIndex)
        var i = cursorIndex
        while i < end && !opens.contains(all.character(at: i)) && !closes.contains(all.character(at: i)) { i += 1 }
        if i >= end { return nil }

        let found = all.character(at: i)
        let forward = opens.contains(found)
        let open = forward ? found : opens[closes.firstIndex(of: found)!]
        let close = forward ? closes[opens.firstIndex(of: found)!] : found
        var depth = 0
        var j = i
        while j >= 0 && j < all.length {
            let c = all.character(at: j)
            if c == open { depth += forward ? 1 : -1 } else if c == close { depth += forward ? -1 : 1 }
            if depth == 0 { return Motion(target: j, kind: .inclusive) }
            j += forward ? 1 : -1
        }
        return nil
    }

    func searchMotion(_ forward: Bool) -> Motion? {
        let found = findSearchMatch(forward)
        return found < 0 ? nil : Motion(target: found, kind: .exclusive)
    }

    func findSearchMatch(_ forward: Bool) -> Int {
        if search.isEmpty {
            message = "찾을 글을 먼저 입력하세요: /글자"
            return -1
        }

        let all = text
        let (found, wrapped) = TextSearch.next(all, search, from: cursorIndex, forward: forward, wholeWord: searchWholeWord)
        if found < 0 {
            clearSearchHighlight()
            message = "찾을 수 없습니다: \(search)"
            return -1
        }

        showSearchHighlight(found)
        let matches = TextSearch.findAll(all, search, wholeWord: searchWholeWord)
        let position = "[\((matches.firstIndex(of: found) ?? 0) + 1)/\(matches.count)]"
        message = wrapped ? "\(position) \(forward ? "끝까지 찾아서 처음으로 돌아왔습니다." : "처음까지 찾아서 끝으로 돌아왔습니다.")" : position
        return found
    }

    func textObject(around: Bool, _ c: Character) -> (start: Int, end: Int)? {
        switch c {
        case "w": return wordObject(around: around, big: false)
        case "W": return wordObject(around: around, big: true)
        case "\"", "'", "`": return quoteObject(around: around, c)
        case "(", ")", "b": return pairObject(around: around, "(", ")")
        case "[", "]": return pairObject(around: around, "[", "]")
        case "{", "}", "B": return pairObject(around: around, "{", "}")
        case "<", ">": return pairObject(around: around, "<", ">")
        default: return nil
        }
    }

    func wordObject(around: Bool, big: Bool) -> (start: Int, end: Int)? {
        let lineFirst = lineStart(cursorIndex)
        let lineLast = lineEnd(cursorIndex)
        if lineFirst == lineLast { return nil }

        let kind = charClass(cursorIndex, big: big)
        var start = cursorIndex
        var end = cursorIndex
        while start > lineFirst && charClass(start - 1, big: big) == kind { start -= 1 }
        while end < lineLast && charClass(end, big: big) == kind { end += 1 }
        if !around { return (start, end) }

        // aw는 뒤 공백까지, 뒤에 공백이 없으면 앞 공백까지 포함한다.
        var afterSpaces = end
        while afterSpaces < lineLast && isWhite(afterSpaces) { afterSpaces += 1 }
        if afterSpaces > end { return (start, afterSpaces) }

        while start > lineFirst && isWhite(start - 1) { start -= 1 }
        return (start, end)
    }

    func quoteObject(around: Bool, _ quote: Character) -> (start: Int, end: Int)? {
        let unit = String(quote).utf16.first!
        let all = text
        let end = lineEnd(cursorIndex)
        var open = -1
        for i in lineStart(cursorIndex)..<max(lineStart(cursorIndex), end) where all.character(at: i) == unit {
            if open < 0 {
                open = i
            } else {
                if i >= cursorIndex { return around ? (open, i + 1) : (open + 1, i) }
                open = -1
            }
        }
        return nil
    }

    func pairObject(around: Bool, _ open: Character, _ close: Character) -> (start: Int, end: Int)? {
        let all = text
        if all.length == 0 { return nil }
        let openUnit = String(open).utf16.first!
        let closeUnit = String(close).utf16.first!
        var start = -1
        var depth = 0
        var i = min(cursorIndex, all.length - 1)
        while i >= 0 {
            let c = all.character(at: i)
            if c == closeUnit && i != cursorIndex {
                depth += 1
            } else if c == openUnit {
                if depth == 0 {
                    start = i
                    break
                }
                depth -= 1
            }
            i -= 1
        }
        if start < 0 { return nil }

        depth = 0
        for i in (start + 1)..<max(start + 1, all.length) {
            let c = all.character(at: i)
            if c == openUnit {
                depth += 1
            } else if c == closeUnit {
                if depth == 0 { return around ? (start, i + 1) : (start + 1, i) }
                depth -= 1
            }
        }
        return nil
    }

    func applyMotion(_ key: Character, _ motion: Motion) {
        let from = cursorIndex
        let to = motion.target
        if motion.kind == .linewise {
            applyLinewise(op, min(from, to), max(from, to))
            return
        }

        let start = min(from, to)
        var end = max(from, to)
        if motion.kind == .inclusive && end < lineEnd(end) { end = stepRight(end) }

        if (key == "w" || key == "W") && lineStart(to) > lineStart(from) {
            // dw는 줄 끝 단어에서 다음 줄로 넘어가지 않고, 접힌 줄도 건드리지 않는다.
            let shownEnd = visible(lineEnd(lineStart(to) - 1))
            if shownEnd > start { end = shownEnd }
        } else if motion.kind == .exclusive && end > start && end == lineStart(end) {
            // 줄 맨 앞에서 끝나는 이동은 앞줄 끝까지로 본다. 시작도 줄 맨 앞이면 줄 단위로 처리한다.
            let previousEnd = lineEnd(end - 1)
            if start <= firstNonBlank(start) {
                applyLinewise(op, start, previousEnd)
                return
            }
            end = previousEnd
        }

        applyCharwise(op, start, end)
    }

    func applyCharwise(_ action: Character, _ start: Int, _ end: Int) {
        let selected = substring(start, end)
        switch action {
        case VimMode.surroundOperator:
            // 뒤 공백은 감싸지 않는다.
            var end = end
            while end > start && isWhite(end - 1) { end -= 1 }
            setSurroundTarget(start, end, linewise: false)
        case "y":
            if !selected.isEmpty { yank(selected, linewise: false) }
            moveTo(start)
        case "d":
            if selected.isEmpty { return }
            setRegister(selected, linewise: false)
            replaceRange(start, end, "")
            moveTo(start)
            completeChange()
        case "c":
            if !selected.isEmpty { setRegister(selected, linewise: false) }
            replaceRange(start, end, "")
            startInsert(start)
        default:
            applyLinewise(action, start, end > start ? end - 1 : start)
        }
    }

    func applyLinewise(_ action: Character, _ a: Int, _ b: Int) {
        if action == VimMode.surroundOperator {
            setSurroundTarget(lineStart(a), lineEnd(b), linewise: true)
            return
        }

        // Vim처럼 접힌 줄은 한 줄로 친다. cc는 보이는 제목만 바꾸고 숨은 글은 남긴다.
        var b = b
        if action != "c", let foldEnd = editor.folds.endOwned(by: lineEnd(b)) {
            b = foldEnd
            message = action == "d" ? "접힌 줄까지 잘라냈습니다. u로 되돌립니다." : action == "y" ? "접힌 줄까지 복사했습니다." : ""
        }

        let first = lineStart(a)
        let lastEnd = lineEnd(b)
        let next = nextLineStart(b)
        let body = substring(first, lastEnd)
        switch action {
        case "y":
            yank(body, linewise: true)
            moveTo(lineStart(cursorIndex) != first ? atColumn(first) : cursorIndex)
        case "d":
            setRegister(body, linewise: true)
            if next >= 0 {
                replaceRange(first, next, "")
                moveTo(firstNonBlank(first))
            } else if first > 0 {
                let previousEnd = lineEnd(first - 1)
                replaceRange(previousEnd, lastEnd, "")
                moveTo(firstNonBlank(visible(previousEnd)))
            } else {
                replaceRange(first, lastEnd, "")
                moveTo(0)
            }
            completeChange()
        case "c":
            setRegister(body, linewise: true)
            let indent = substring(first, indentEnd(first))
            replaceRange(first, lastEnd, indent)
            startInsert(first + (indent as NSString).length)
        case ">", "<":
            let all = text
            let firstLine = Outline.locate(all, first).line
            let lastLine = Outline.locate(all, lastEnd).line
            if !Outline.shiftLines(editor, firstLine, lastLine, action == ">" ? 1 : -1) { message = "더 옮길 수 없습니다." }
            moveTo(firstNonBlank(first))
            completeChange()
        default:
            break
        }
    }

    func setRegister(_ body: String, linewise: Bool) {
        register = body
        registerLinewise = linewise
        seenClipboard = host.readClipboard()
    }

    func yank(_ body: String, linewise: Bool) {
        register = body
        registerLinewise = linewise
        let copied = linewise ? body + editor.newline : body
        host.writeClipboard(copied)
        seenClipboard = copied
    }

    func pickUpClipboard() {
        guard let clipboard = host.readClipboard(), clipboard != seenClipboard else { return }

        seenClipboard = clipboard
        // Swift는 \r\n을 한 글자로 보므로 마지막 코드 포인트로 판단한다.
        registerLinewise = clipboard.unicodeScalars.last == "\n"
        if registerLinewise {
            var trimmed = clipboard
            while let last = trimmed.unicodeScalars.last, last == "\n" || last == "\r" { trimmed.unicodeScalars.removeLast() }
            register = trimmed
        } else {
            register = clipboard
        }
    }

    func paste(after: Bool, _ count: Int) {
        pickUpClipboard()
        // 다른 프로그램이나 다른 문서에서 온 글은 줄바꿈이 다를 수 있으므로 이 문서의 줄바꿈으로 맞춘다.
        let newline = editor.newline
        let register = self.register.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\n", with: newline)
        if registerLinewise {
            let lines = Array(repeating: register, count: count).joined(separator: newline)
            if after {
                let end = editor.folds.endOwned(by: lineEnd(cursorIndex)) ?? lineEnd(cursorIndex)
                replaceRange(end, end, newline + lines)
                moveTo(firstNonBlank(end + (newline as NSString).length))
            } else {
                let start = lineStart(cursorIndex)
                replaceRange(start, start, lines + newline)
                moveTo(firstNonBlank(start))
            }
        } else {
            if register.isEmpty { return }

            let at = after && cursorIndex < lineEnd(cursorIndex) ? stepRight(cursorIndex) : cursorIndex
            let pasted = String(repeating: register, count: count)
            replaceRange(at, at, pasted)
            moveTo(pasted.contains("\n") ? at : at + (pasted as NSString).length - 1)
        }
        completeChange()
    }

    func openLine(below: Bool) {
        let start = lineStart(cursorIndex)
        let indent = substring(start, indentEnd(start))
        let newline = editor.newline
        if below {
            let end = editor.folds.endOwned(by: lineEnd(cursorIndex)) ?? lineEnd(cursorIndex)
            replaceRange(end, end, newline + indent)
            startInsert(end + ((newline + indent) as NSString).length)
        } else {
            replaceRange(start, start, indent + newline)
            startInsert(start + (indent as NSString).length)
        }
    }

    func joinLines(_ count: Int) {
        let all = text
        let end = lineEnd(cursorIndex)
        var joined = ""
        var position = end
        var joinPoint = -1
        for _ in 0..<max(count - 1, 1) {
            let next = nextLineStart(position)
            if next < 0 { break }

            let nextEnd = lineEnd(next)
            let content = String(substring(next, nextEnd).drop { $0.isWhitespace })
            let leftIsSpace: Bool
            if let last = joined.unicodeScalars.last {
                leftIsSpace = CharacterSet.whitespacesAndNewlines.contains(last)
            } else if end > lineStart(cursorIndex), let scalar = Unicode.Scalar(all.character(at: end - 1)) {
                leftIsSpace = CharacterSet.whitespacesAndNewlines.contains(scalar)
            } else {
                leftIsSpace = true
            }
            let separator = content.isEmpty || leftIsSpace ? "" : " "
            joinPoint = end + (joined as NSString).length
            joined += separator + content
            position = nextEnd
        }
        if joinPoint < 0 { return }

        replaceRange(end, position, joined)
        moveTo(joinPoint)
        completeChange()
    }

    func replaceChars(_ c: Character, _ count: Int) {
        if VimMode.isControl(c) { return }

        var end = cursorIndex
        let last = lineEnd(cursorIndex)
        for _ in 0..<count {
            if end >= last { return }
            end = stepRight(end)
        }
        replaceRange(cursorIndex, end, String(repeating: String(c), count: count))
        moveTo(cursorIndex + count - 1)
        completeChange()
    }

    func toggleCase(_ count: Int) {
        let end = stepRightInLine(cursorIndex, count)
        if end == cursorIndex { return }

        let toggled = substring(cursorIndex, end).map { $0.isUppercase ? $0.lowercased() : $0.uppercased() }.joined()
        replaceRange(cursorIndex, end, toggled)
        moveTo(end)
        completeChange()
    }

    func undo(_ count: Int) {
        for _ in 0..<count where editor.canUndo {
            if editor.undo() { continue }

            message = "구역 밖의 변경은 전체 보기에서 되돌릴 수 있습니다."
            break
        }
        moveTo(editor.selectionStart)
    }

    func redo(_ count: Int) {
        for _ in 0..<count where editor.canRedo {
            if editor.redo() { continue }

            message = "구역 밖의 변경은 전체 보기에서 다시 할 수 있습니다."
            break
        }
        moveTo(editor.selectionStart)
    }

    func repeatLastChange(_ count: Int) {
        guard let repeated = lastChange else { return }

        let inserted = lastInserted
        let caretAt = lastInsertedCaret
        resetCommand()
        replaying = true
        for _ in 0..<count {
            for key in repeated { process(key) }
            if state != .insert { continue }

            let at = editor.selectionStart
            replaceRange(at, at, inserted)
            editor.select(at + caretAt)
            process(VimMode.escape)
        }
        replaying = false
    }

    func completeChange() {
        if replaying || keys.isEmpty { return }

        lastChange = keys
        lastInserted = ""
        lastInsertedCaret = 0
    }

    func startInsert(_ index: Int) {
        state = .insert
        insertStart = index
        editor.select(index)
        editor.sealUndo()
    }

    func leaveInsert() {
        let caret = editor.selectionStart + editor.selectionLength
        if !replaying && !keys.isEmpty {
            lastChange = keys
            let typed = caret >= insertStart ? substring(insertStart, caret) : ""
            lastInserted = typed + AutoPairs.pendingClosers(typed, substring(caret, text.length))
            lastInsertedCaret = (typed as NSString).length
        }

        state = .normal
        moveTo(caret > lineStart(caret) ? stepLeft(caret) : caret)
    }

    func replaceRange(_ start: Int, _ end: Int, _ value: String) {
        // 선택을 옮기기 전에 변경 묶음을 열어야 실행 취소가 원래 커서 위치로 돌아간다.
        editor.beginChange()
        editor.select(start, end - start)
        editor.replace(start, end - start, value)
        editor.endChange()
    }

    // MARK: 줄과 글자

    func substring(_ start: Int, _ end: Int) -> String {
        text.substring(with: NSRange(location: start, length: max(end - start, 0)))
    }

    func lineStart(_ i: Int) -> Int {
        let all = text
        var i = min(max(i, 0), all.length)
        while i > 0 && all.character(at: i - 1) != 10 { i -= 1 }
        return i
    }

    func lineEnd(_ i: Int) -> Int {
        let all = text
        if i >= all.length { return all.length }
        var newline = max(i, 0)
        while newline < all.length && all.character(at: newline) != 10 { newline += 1 }
        if newline >= all.length { return all.length }
        return newline > 0 && all.character(at: newline - 1) == 13 ? newline - 1 : newline
    }

    func nextLineStart(_ i: Int) -> Int {
        let all = text
        if i >= all.length { return -1 }
        var newline = max(i, 0)
        while newline < all.length && all.character(at: newline) != 10 { newline += 1 }
        return newline < all.length ? newline + 1 : -1
    }

    func previousLineStart(_ i: Int) -> Int {
        let start = lineStart(i)
        return start == 0 ? -1 : lineStart(start - 1)
    }

    func lineBelow(_ i: Int, _ lines: Int) -> Int {
        var line = lineStart(i)
        for _ in 0..<max(lines, 0) {
            let next = nextVisibleLine(line)
            if next < 0 { break }
            line = next
        }
        return line
    }

    func indentEnd(_ start: Int) -> Int {
        let end = lineEnd(start)
        var i = start
        while i < end && isBlankChar(i) { i += 1 }
        return i
    }

    func firstNonBlank(_ i: Int) -> Int {
        clamp(indentEnd(lineStart(i)))
    }

    // Normal 모드의 커서는 글자 위에만 있으므로 줄 끝을 넘어가지 않는다.
    func clamp(_ i: Int) -> Int {
        let i = min(max(i, 0), text.length)
        let end = lineEnd(i)
        return i >= end && end > lineStart(i) ? stepLeft(end) : i
    }

    func stepRight(_ i: Int) -> Int {
        i < text.length && UTF16.isLeadSurrogate(text.character(at: i)) ? i + 2 : i + 1
    }

    func stepLeft(_ i: Int) -> Int {
        i >= 2 && UTF16.isTrailSurrogate(text.character(at: i - 1)) ? i - 2 : i - 1
    }

    func stepRightInLine(_ i: Int, _ count: Int) -> Int {
        let end = lineEnd(i)
        var i = i
        for _ in 0..<count where i < end { i = stepRight(i) }
        return i
    }

    func stepLeftInLine(_ i: Int, _ count: Int) -> Int {
        let start = lineStart(i)
        var i = i
        for _ in 0..<count where i > start { i = stepLeft(i) }
        return i
    }
}
