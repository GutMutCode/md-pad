import Foundation

// 사이드바의 한 줄.
public struct FileTreeItem: Equatable {
    public let fullPath: String
    public let name: String
    public let depth: Int
    public let isDirectory: Bool
    public let isExpanded: Bool
    public let isCurrent: Bool

    public var arrow: String { isDirectory ? (isExpanded ? "▾" : "▸") : "" }
    public var icon: FileIcon { FileIcons.icon(name, isDirectory: isDirectory, isExpanded: isExpanded) }
}

// 사이드바 한 줄의 들여쓰기. 깊이 들어가도 커서 줄의 이름은 다 보이도록, 넘치면 들여쓰기부터 줄이고 줄인 자리에 …를 둔다.
// 이름만으로도 넘치면 … 자리만 남기고, 이름은 화면이 가운데를 잘라 확장자를 남긴다. 다른 줄은 트리 모양을 지킨다.
public enum SidebarRow {
    public static func indent(depth: Int, step: Double, textWidth: Double, room: Double, selected: Bool, ellipsis: Double) -> (indent: Double, elided: Bool) {
        let full = Double(depth) * step
        if !selected || full + textWidth <= room { return (full, false) }
        let indent = max(ellipsis, room - textWidth)
        return indent < full ? (indent, true) : (full, false)
    }
}

// 폴더를 줄 목록으로 펼쳐 둔다. 폴더는 펼칠 때 읽고, 파일 시스템을 감시하지는 않는다.
public final class FileTreeModel {
    var expanded = Set<String>()
    public private(set) var root = ""
    public private(set) var items: [FileTreeItem] = []
    public private(set) var selected = 0
    public private(set) var showHidden = false

    // 편집 중인 문서. 굵게 표시한다.
    public var current: String?

    public init() {}

    public var selectedItem: FileTreeItem? {
        selected >= 0 && selected < items.count ? items[selected] : nil
    }

    public static func normalize(_ path: String) -> String {
        let standardized = URL(fileURLWithPath: path).standardizedFileURL.path
        return standardized.count > 1 && standardized.hasSuffix("/") ? String(standardized.dropLast()) : standardized
    }

    // 작업 폴더 밖의 파일을 열었을 때 대신 쓸 기준 폴더. Git 저장소 안이면 그 맨 위(.git이 있는 곳), 아니면 그 폴더 자신이다.
    public static func projectRoot(_ folder: String) -> String {
        Links.projectRoot(URL(fileURLWithPath: folder)).path
    }

    static func key(_ path: String) -> String { path.lowercased() }

    public func setRoot(_ folder: String) {
        root = FileTreeModel.normalize(folder)
        selected = 0
        refresh()
    }

    public func refresh() {
        let previous = selectedItem?.fullPath
        var rows: [FileTreeItem] = []
        if !root.isEmpty { addFolder(&rows, root, 0) }
        items = rows

        if let previous, let index = rows.firstIndex(where: { FileTree.samePath($0.fullPath, previous) }) {
            selected = index
        } else {
            selected = min(max(selected, 0), max(rows.count - 1, 0))
        }
    }

    func addFolder(_ rows: inout [FileTreeItem], _ folder: String, _ depth: Int) {
        let isExpanded = depth == 0 || expanded.contains(FileTreeModel.key(folder))
        let name = (folder as NSString).lastPathComponent
        rows.append(FileTreeItem(fullPath: folder, name: name.isEmpty ? folder : name, depth: depth, isDirectory: true, isExpanded: isExpanded, isCurrent: false))
        if !isExpanded { return }

        for (path, isDirectory) in list(folder) {
            if isDirectory {
                addFolder(&rows, path, depth + 1)
            } else {
                let isCurrent = current.map { FileTree.samePath(path, $0) } ?? false
                rows.append(FileTreeItem(fullPath: path, name: (path as NSString).lastPathComponent, depth: depth + 1, isDirectory: false, isExpanded: false, isCurrent: isCurrent))
            }
        }
    }

    // 읽을 수 없는 폴더는 비어 있는 것처럼 보여 준다.
    func list(_ folder: String) -> [(String, Bool)] {
        let url = URL(fileURLWithPath: folder)
        guard let entries = try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: [.isDirectoryKey, .isHiddenKey]) else { return [] }
        return entries
            .filter { showHidden || !FileTree.isHidden($0) }
            .map { ($0.standardizedFileURL.path, (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true) }
            .sorted { a, b in
                if a.1 != b.1 { return a.1 }
                return (a.0 as NSString).lastPathComponent.localizedStandardCompare((b.0 as NSString).lastPathComponent) == .orderedAscending
            }
    }

    public func toggleHidden() {
        showHidden.toggle()
        refresh()
    }

    public func select(_ index: Int) {
        selected = min(max(index, 0), max(items.count - 1, 0))
    }

    public func selectParent() {
        let parent = parentIndex(selected)
        if parent >= 0 { selected = parent }
    }

    public func parentIndex(_ index: Int) -> Int {
        guard index < items.count else { return -1 }
        for i in stride(from: index - 1, through: 0, by: -1) where items[i].depth < items[index].depth { return i }
        return -1
    }

    public func setExpanded(_ folder: String, _ open: Bool) {
        if open { expanded.insert(FileTreeModel.key(folder)) } else { expanded.remove(FileTreeModel.key(folder)) }
        refresh()
    }

    // 파일이 보이도록 위 폴더를 펼치고 그 줄을 고른다. 트리 밖의 파일이면 false.
    @discardableResult
    public func reveal(_ path: String) -> Bool {
        if root.isEmpty { return false }

        let full = FileTreeModel.normalize(path)
        if !FileTree.isInside(full, root) { return false }

        var dir = (full as NSString).deletingLastPathComponent
        while FileTree.isInside(dir, root) && !FileTree.samePath(dir, root) {
            expanded.insert(FileTreeModel.key(dir))
            dir = (dir as NSString).deletingLastPathComponent
        }
        refresh()

        guard let index = items.firstIndex(where: { FileTree.samePath($0.fullPath, full) }) else { return false }
        selected = index
        return true
    }

    // 옮기거나 이름을 바꾼 폴더가 펼쳐져 있었으면 새 경로에서도 펼친다.
    public func moved(_ from: String, _ to: String) {
        for folder in expanded where FileTree.isInside(folder, FileTreeModel.key(from)) {
            expanded.remove(folder)
            expanded.insert(FileTreeModel.key(to + String(folder.dropFirst(from.count))))
        }
    }
}

// 사이드바가 앱에 부탁하는 일. 확인 프로그램은 가짜로 바꿔 끼운다.
public protocol FileSidebarHost: AnyObject {
    // 문서를 연다. 열지 못한 이유가 있으면 돌려준다.
    func openDocument(_ path: String) -> String?
    func closeSidebar()
    func focusEditor()

    // 입력 줄을 열어 글을 받는다. 취소하면 accept를 부르지 않는다.
    func askForText(_ label: String, _ initial: String, _ selectionLength: Int, _ accept: @escaping (String) -> Void)

    // path(또는 그 안)의 문서를 편집 중이면 저장 여부를 묻는다. 지우면 안 되면 false.
    func beforeDeleting(_ path: String) -> Bool
    func afterDeleted(_ path: String)
    func documentMoved(_ from: String, _ to: String)
    func sendToTrash(_ path: String) -> Bool

    // 사이드바가 path의 파일을 만들거나 옮기거나 지웠다. 저장처럼 Git 동기화가 올리게 한다.
    func filesChanged(_ path: String)
    func copyText(_ text: String)
    func showKeys()
}

// 파일 사이드바의 키. treemacs-evil과 Doom Emacs의 neotree를 따른다. 파일을 덮어쓰거나 바로 지우는 명령은 없다.
public final class FileSidebar {
    public static let escape: Character = VimMode.escape
    public static let enter: Character = "\r"
    public static let tab: Character = "\t"
    public static let ctrlW: Character = VimMode.ctrlW
    public static let ctrlL: Character = VimMode.ctrlL
    public static let home: Character = "\u{1c}"

    let host: FileSidebarHost
    var pending: Character?
    var count = 0
    var confirm: (() -> Void)?

    public let tree = FileTreeModel()
    public private(set) var message = ""
    public var onChanged: (() -> Void)?

    public init(_ host: FileSidebarHost) {
        self.host = host
    }

    public var isWaiting: Bool { pending != nil || confirm != nil }

    // Option+Shift+H는 맨 위 폴더를 한 단계 위로, Option+Shift+L은 고른 폴더로.
    public func rootUp() {
        message = ""
        let parent = (tree.root as NSString).deletingLastPathComponent
        if parent.isEmpty || parent == tree.root {
            message = "더 위 폴더가 없습니다."
            onChanged?()
            return
        }

        let previous = tree.root
        tree.setRoot(parent)
        tree.setExpanded(previous, true)
        tree.reveal(previous)
        onChanged?()
    }

    public func rootDown() {
        message = ""
        if let item = tree.selectedItem, item.isDirectory, item.depth > 0 { tree.setRoot(item.fullPath) } else { message = "폴더에서 쓸 수 있습니다." }
        onChanged?()
    }

    // 마우스. 폴더를 두 번 누르면 펴고 접고, 파일을 두 번 누르면 연다.
    public func doubleClick(_ index: Int) {
        tree.select(index)
        process(tree.selectedItem?.isDirectory == true ? FileSidebar.tab : FileSidebar.enter)
    }

    // 폴더 이름 앞의 ▸ ▾를 누르면 펴고 접는다.
    public func clickArrow(_ index: Int) {
        tree.select(index)
        process(FileSidebar.tab)
    }

    public func process(_ c: Character) {
        message = ""
        if let confirm {
            self.confirm = nil
            if c == "y" || c == "Y" { confirm() } else { message = "취소했습니다." }
        } else if let waiting = pending {
            pending = nil
            if c != FileSidebar.escape { handlePending(waiting, c) }
        } else if c.isASCII && c.isNumber && (c != "0" || count > 0) {
            count = count * 10 + Int(String(c))!
            onChanged?()
            return
        } else {
            handleKey(c)
        }

        count = 0
        onChanged?()
    }

    func handleKey(_ c: Character) {
        let item = tree.selectedItem
        switch c {
        case "j": tree.select(tree.selected + max(count, 1))
        case "k": tree.select(tree.selected - max(count, 1))
        case "G": tree.select(tree.items.count - 1)
        case FileSidebar.home: tree.select(0)
        case "l", FileSidebar.enter: openOrExpand(item)
        case "h": collapseOrUp(item)
        case FileSidebar.tab:
            if let item, item.isDirectory, item.depth > 0 { tree.setExpanded(item.fullPath, !item.isExpanded) }
        case "H": collapseParent()
        case "u": tree.selectParent()
        case "g", "c", "y", "t", FileSidebar.ctrlW, " ": pending = c
        case "d": delete(item)
        case "R": rename(item)
        case "m": askForTarget(item, "옮길 곳", move)
        case "q": host.closeSidebar()
        case "?": host.showKeys()
        case FileSidebar.escape, FileSidebar.ctrlL: host.focusEditor()
        default: break
        }
    }

    func handlePending(_ waiting: Character, _ c: Character) {
        let item = tree.selectedItem
        switch waiting {
        case "g":
            if c == "g" { tree.select(0) } else if c == "r" { tree.refresh() }
        case "c":
            if c == "f" { create(item, isFolder: false) } else if c == "d" { create(item, isFolder: true) }
        case "y":
            guard let item else { break }
            if c == "f" { askForTarget(item, "복사할 곳", copy) }
            else if c == "a" { copyText(item.fullPath) }
            else if c == "n" { copyText(item.name) }
            else if c == "r" { copyText(relative(item.fullPath)) }
        case "t":
            if c == "h" {
                tree.toggleHidden()
                message = tree.showHidden ? "숨김 파일을 보여 줍니다." : "숨김 파일을 숨깁니다."
            }
        case FileSidebar.ctrlW:
            if c == "l" { host.focusEditor() }
        case " ":
            if c == "e" { host.closeSidebar() }
            else if c == "?" { host.showKeys() }
            else if c == "o" { pending = "o" }
        case "o":
            if c == "p" { host.closeSidebar() }
        default:
            break
        }
    }

    func relative(_ path: String) -> String {
        FileTree.samePath(path, tree.root) ? "." : String(path.dropFirst(tree.root.count + 1))
    }

    func openOrExpand(_ item: FileTreeItem?) {
        guard let item else { return }

        if item.isDirectory {
            if item.depth > 0 { tree.setExpanded(item.fullPath, true) }
            return
        }
        message = host.openDocument(item.fullPath) ?? ""
    }

    func collapseOrUp(_ item: FileTreeItem?) {
        if let item, item.isDirectory, item.isExpanded, item.depth > 0 { tree.setExpanded(item.fullPath, false) } else { tree.selectParent() }
    }

    func collapseParent() {
        let parent = tree.parentIndex(tree.selected)
        if parent <= 0 { return }

        let folder = tree.items[parent].fullPath
        tree.select(parent)
        tree.setExpanded(folder, false)
    }

    func create(_ item: FileTreeItem?, isFolder: Bool) {
        guard let item else { return }

        let parent = item.isDirectory ? item.fullPath : (item.fullPath as NSString).deletingLastPathComponent
        let whereText = relative(parent)
        let label = "\(isFolder ? "새 폴더" : "새 파일") (\(whereText == "." ? (tree.root as NSString).lastPathComponent : whereText)/)"
        host.askForText(label, "", 0) { [weak self] input in
            guard let self else { return }
            self.message = ""
            self.attempt("만들 수 없습니다") {
                guard var target = self.resolveTarget(parent, input) else { return }
                if !isFolder && (target as NSString).pathExtension.isEmpty { target += ".md" }
                if FileSidebar.exists(target) {
                    self.message = "이미 있습니다: \((target as NSString).lastPathComponent)"
                    return
                }

                let manager = FileManager.default
                if isFolder {
                    try manager.createDirectory(atPath: target, withIntermediateDirectories: true)
                } else {
                    try manager.createDirectory(atPath: (target as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
                    if !manager.createFile(atPath: target, contents: Data()) { throw CocoaError(.fileWriteUnknown) }

                    // 빈 폴더는 Git이 담지 않으므로 파일만 알린다.
                    self.host.filesChanged(target)
                }
                self.tree.reveal(target)
            }
            self.onChanged?()
        }
    }

    func rename(_ item: FileTreeItem?) {
        guard let item, item.depth > 0 else {
            message = "맨 위 폴더는 이름을 바꿀 수 없습니다."
            return
        }

        let stem = item.isDirectory ? (item.name as NSString).length : ((item.name as NSString).deletingPathExtension as NSString).length
        host.askForText("새 이름", item.name, stem) { [weak self] input in
            guard let self else { return }
            self.message = ""
            self.attempt("이름을 바꿀 수 없습니다") {
                let name = input.trimmingCharacters(in: .whitespaces)
                if name.isEmpty || name == item.name { return }
                if FileSidebar.hasInvalidCharacter(name) || name.contains("/") {
                    self.message = "이름에 쓸 수 없는 글자가 있습니다: \(name)"
                    return
                }

                let target = ((item.fullPath as NSString).deletingLastPathComponent as NSString).appendingPathComponent(name)

                // 대소문자만 바꾸는 경우는 같은 파일이므로 막지 않는다.
                if FileSidebar.exists(target) && !FileTree.samePath(target, item.fullPath) {
                    self.message = "이미 있습니다: \(name)"
                    return
                }
                try self.moveEntry(item, target)
            }
            self.onChanged?()
        }
    }

    // 옮기기와 복사: 입력한 곳이 있는 폴더면 그 안으로, 없으면 새 경로로 본다. treemacs와 같다.
    func askForTarget(_ item: FileTreeItem?, _ label: String, _ apply: @escaping (FileTreeItem, String) throws -> Void) {
        guard let item, item.depth > 0 else {
            message = "맨 위 폴더는 옮기거나 복사할 수 없습니다."
            return
        }

        let initial = relative(item.fullPath)
        host.askForText(label, initial, (initial as NSString).length) { [weak self] input in
            guard let self else { return }
            self.message = ""
            self.attempt("\(label)에 쓸 수 없습니다") {
                guard var target = self.resolveTarget(self.tree.root, input) else { return }
                var isFolder: ObjCBool = false
                if FileManager.default.fileExists(atPath: target, isDirectory: &isFolder), isFolder.boolValue {
                    target = (target as NSString).appendingPathComponent(item.name)
                }
                if FileTree.samePath(target, item.fullPath) { return }
                if FileSidebar.exists(target) {
                    self.message = "이미 있습니다: \(target)"
                    return
                }
                if FileTree.isInside(target, item.fullPath) {
                    self.message = "폴더를 자기 안으로 넣을 수 없습니다."
                    return
                }
                try apply(item, target)
            }
            self.onChanged?()
        }
    }

    func move(_ item: FileTreeItem, _ target: String) throws {
        try moveEntry(item, target)
    }

    func moveEntry(_ item: FileTreeItem, _ target: String) throws {
        let manager = FileManager.default
        try manager.createDirectory(atPath: (target as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        if FileTree.samePath(target, item.fullPath) {
            // 대소문자만 바꾸면 같은 파일로 보이므로 다른 이름을 거쳐 옮긴다.
            let step = item.fullPath + ".mdpad-rename"
            try manager.moveItem(atPath: item.fullPath, toPath: step)
            try manager.moveItem(atPath: step, toPath: target)
        } else {
            try manager.moveItem(atPath: item.fullPath, toPath: target)
        }

        tree.moved(item.fullPath, target)
        host.documentMoved(item.fullPath, target)

        // 글 폴더 밖으로 나가거나 안으로 들어올 수도 있으니 두 곳 다 알린다.
        host.filesChanged(item.fullPath)
        host.filesChanged(target)
        tree.reveal(target)
    }

    func copy(_ item: FileTreeItem, _ target: String) throws {
        let manager = FileManager.default
        try manager.createDirectory(atPath: (target as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try manager.copyItem(atPath: item.fullPath, toPath: target)
        host.filesChanged(target)
        tree.reveal(target)
    }

    func delete(_ item: FileTreeItem?) {
        guard let item, item.depth > 0 else {
            message = "맨 위 폴더는 지울 수 없습니다."
            return
        }

        message = item.isDirectory ? "\(item.name) 폴더를 안의 내용까지 휴지통으로 보낼까요? (y/n)" : "\(item.name) 휴지통으로 보낼까요? (y/n)"
        confirm = { [weak self] in
            guard let self else { return }
            if !self.host.beforeDeleting(item.fullPath) {
                self.message = "취소했습니다."
                return
            }
            if !self.host.sendToTrash(item.fullPath) {
                self.message = "휴지통으로 보내지 못했습니다. 파일은 그대로입니다."
                return
            }

            self.host.afterDeleted(item.fullPath)
            self.host.filesChanged(item.fullPath)
            self.tree.refresh()
            self.message = "휴지통으로 보냈습니다."
        }
    }

    func copyText(_ text: String) {
        host.copyText(text)
        message = "복사했습니다: \(text)"
    }

    // macOS의 Finder는 :를 이름에 쓰지 못하게 한다.
    static func hasInvalidCharacter(_ name: String) -> Bool {
        name.contains(":") || name.contains("\0")
    }

    // 입력한 경로를 기준 폴더에서 풀어 전체 경로로 만든다. 쓸 수 없는 글자가 있으면 알리고 nil을 돌려준다.
    func resolveTarget(_ base: String, _ input: String) -> String? {
        let text = input.trimmingCharacters(in: .whitespaces)
        if text.isEmpty { return nil }

        let full = FileTreeModel.normalize(text.hasPrefix("/") ? text : (base as NSString).appendingPathComponent(text))
        if full.split(separator: "/").contains(where: { FileSidebar.hasInvalidCharacter(String($0)) }) {
            message = "경로에 쓸 수 없는 글자가 있습니다: \(input)"
            return nil
        }
        return full
    }

    static func exists(_ path: String) -> Bool {
        FileManager.default.fileExists(atPath: path)
    }

    func attempt(_ failure: String, _ action: () throws -> Void) {
        do {
            try action()
        } catch {
            message = "\(failure): \(error.localizedDescription)"
            tree.refresh()
        }
    }
}
