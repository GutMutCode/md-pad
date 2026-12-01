import Foundation
import MdPadCore

// tests/logic/Program.cs의 SidebarTree, SidebarFileManagement, SidebarVimKeys를 옮겼다.

final class FakeSidebarHost: FileSidebarHost {
    var opened: String?
    var openProblem: String?
    var closed = false
    var editorFocuses = 0
    var promptLabel: String?
    var promptInitial: String?
    var promptSelection = 0
    var accept: ((String) -> Void)?
    var allowDelete = true
    var trashWorks = true
    var trashed: [String] = []
    var deleted: [String] = []
    var moved: [(String, String)] = []
    var copied: String?
    var changed: [String] = []
    var keySearches = 0

    func openDocument(_ path: String) -> String? {
        if let openProblem { return openProblem }
        opened = path
        return nil
    }
    func closeSidebar() { closed = true }
    func focusEditor() { editorFocuses += 1 }
    func askForText(_ label: String, _ initial: String, _ selectionLength: Int, _ accept: @escaping (String) -> Void) {
        promptLabel = label
        promptInitial = initial
        promptSelection = selectionLength
        self.accept = accept
    }
    func beforeDeleting(_ path: String) -> Bool { allowDelete }
    func afterDeleted(_ path: String) { deleted.append(path) }
    func documentMoved(_ from: String, _ to: String) { moved.append((from, to)) }
    func sendToTrash(_ path: String) -> Bool {
        if !trashWorks { return false }
        trashed.append(path)
        try? FileManager.default.removeItem(atPath: path)
        return true
    }
    func filesChanged(_ path: String) { changed.append(path) }
    func copyText(_ text: String) { copied = text }
    func showKeys() { keySearches += 1 }
}

func rows(_ tree: FileTreeModel) -> String {
    tree.items.dropFirst().map { String(repeating: "-", count: $0.depth - 1) + $0.name }.joined(separator: " ")
}

func keys(_ sidebar: FileSidebar, _ keys: String) {
    for c in keys { sidebar.process(c) }
}

func read(_ path: String) -> String {
    (try? String(contentsOfFile: path, encoding: .utf8)) ?? "(none)"
}

func sidebarTree() {
    withFolder { rootURL in
        let root = FileTreeModel.normalize(rootURL.path)
        let host = FakeSidebarHost()
        let sidebar = FileSidebar(host)
        let tree = sidebar.tree
        tree.setRoot(root)

        // 폴더가 먼저 오고, Doom Emacs가 숨기는 것은 보이지 않는다.
        check("rows", rows(tree), "docs a.md b.txt")
        check("the first row is the root", tree.items[0].fullPath, root)

        keys(sidebar, "j")
        check("j moves down", tree.selectedItem?.name ?? "", "docs")
        keys(sidebar, "2j")
        check("a count moves further", tree.selectedItem?.name ?? "", "b.txt")
        keys(sidebar, "9j")
        check("j stops at the last row", tree.selectedItem?.name ?? "", "b.txt")
        keys(sidebar, "k")
        check("k moves up", tree.selectedItem?.name ?? "", "a.md")
        keys(sidebar, "gg")
        check("gg goes to the top", tree.selected == 0)
        keys(sidebar, "G")
        check("G goes to the bottom", tree.selectedItem?.name ?? "", "b.txt")

        // 펴기와 접기.
        keys(sidebar, "ggjl")
        check("l expands a folder", rows(tree), "docs -sub -one.md a.md b.txt")
        check("l stays on the folder", tree.selectedItem?.name ?? "", "docs")
        keys(sidebar, "l")
        check("l again changes nothing", rows(tree), "docs -sub -one.md a.md b.txt")
        keys(sidebar, "h")
        check("h collapses an open folder", rows(tree), "docs a.md b.txt")
        keys(sidebar, "h")
        check("h on a closed folder goes to the parent", tree.selected == 0)
        keys(sidebar, "h")
        check("h at the root stays", tree.selected == 0)
        keys(sidebar, "l")
        check("the root stays open", rows(tree), "docs a.md b.txt")
        keys(sidebar, "j\t")
        check("Tab opens a folder", rows(tree), "docs -sub -one.md a.md b.txt")
        keys(sidebar, "\t")
        check("Tab closes it", rows(tree), "docs a.md b.txt")
        keys(sidebar, "ljj")
        check("selection inside the folder", tree.selectedItem?.name ?? "", "one.md")
        keys(sidebar, "h")
        check("h on a file goes to its folder", tree.selectedItem?.name ?? "", "docs")
        keys(sidebar, "jj")
        keys(sidebar, "u")
        check("u goes to the parent", tree.selectedItem?.name ?? "", "docs")
        keys(sidebar, "jjH")
        check("H closes the parent", rows(tree), "docs a.md b.txt")
        check("H selects the parent", tree.selectedItem?.name ?? "", "docs")

        // 마우스. 폴더를 두 번 누르거나 ▸ ▾를 누르면 펴고 접는다. 맨 위 폴더는 접히지 않는다.
        sidebar.clickArrow(0)
        check("the root arrow does nothing", rows(tree), "docs a.md b.txt")
        sidebar.doubleClick(1)
        check("double-click opens a folder", rows(tree), "docs -sub -one.md a.md b.txt")
        sidebar.doubleClick(1)
        check("double-click closes it", rows(tree), "docs a.md b.txt")
        sidebar.clickArrow(1)
        check("the arrow opens a folder", rows(tree), "docs -sub -one.md a.md b.txt")
        sidebar.clickArrow(1)
        check("the arrow closes it", rows(tree), "docs a.md b.txt")
        check("the clicked folder is selected", tree.selectedItem?.name ?? "", "docs")

        // 파일 열기.
        keys(sidebar, "jl")
        check("l opens a file", host.opened ?? "", root + "/a.md")
        host.openProblem = "cannot open"
        keys(sidebar, "l")
        check("the reason a file did not open is shown", sidebar.message, "cannot open")
        host.openProblem = nil
        host.opened = nil
        sidebar.doubleClick(2)
        check("double-click opens a file", host.opened ?? "", root + "/a.md")

        // 닫기와 포커스.
        keys(sidebar, "q")
        check("q closes", host.closed)
        host.closed = false
        keys(sidebar, " e")
        check("Space e closes", host.closed)
        host.closed = false
        keys(sidebar, " op")
        check("Space o p closes", host.closed)
        sidebar.process(FileSidebar.escape)
        check("Esc returns to the editor", host.editorFocuses == 1)
        sidebar.process(FileSidebar.ctrlW)
        keys(sidebar, "l")
        check("Ctrl+W l returns to the editor", host.editorFocuses == 2)
        sidebar.process(FileSidebar.ctrlL)
        check("Ctrl+L returns to the editor", host.editorFocuses == 3)

        // 숨긴 것 보기.
        keys(sidebar, "th")
        check("th shows hidden entries", rows(tree).contains(".git") && rows(tree).contains("node_modules") && rows(tree).contains("backup~"), rows(tree))
        keys(sidebar, "th")
        check("th hides them again", rows(tree), "docs a.md b.txt")

        // 다른 프로그램이 만든 파일은 새로 고치면 보인다.
        FileManager.default.createFile(atPath: root + "/c.md", contents: Data())
        check("no watching", rows(tree), "docs a.md b.txt")
        keys(sidebar, "gr")
        check("gr refreshes", rows(tree), "docs a.md b.txt c.md")
        try? FileManager.default.removeItem(atPath: root + "/c.md")
        tree.refresh()

        // 지금 문서를 찾아 펼친다.
        let two = root + "/docs/sub/two.md"
        tree.current = two
        check("reveal finds a nested file", tree.reveal(two))
        check("reveal opens the folders", rows(tree), "docs -sub --two.md -one.md a.md b.txt")
        check("reveal selects the file", tree.selectedItem?.name ?? "", "two.md")
        check("the current document is marked", tree.selectedItem?.isCurrent ?? false)
        check("a file outside the tree is not found", !tree.reveal(NSTemporaryDirectory() + "elsewhere.md"))

        // 맨 위 폴더 바꾸기.
        let parent = (root as NSString).deletingLastPathComponent
        sidebar.rootUp()
        check("Option+Shift+H goes above the root", tree.root, parent)
        check("the old root stays selected", tree.selectedItem?.fullPath ?? "", root)
        sidebar.rootDown()
        check("Option+Shift+L makes a folder the root", tree.root, root)

        // 프로젝트 폴더 찾기.
        check("the project root is where .git is", FileTreeModel.projectRoot(root + "/docs/sub"), root)

        // Git 저장소 밖이면 디스크 맨 위까지 올라간 뒤 그 폴더 자신으로 돌아온다.
        try? FileManager.default.removeItem(atPath: root + "/.git")
        check("without .git the folder itself is the root", FileTreeModel.projectRoot(root + "/docs"), root + "/docs")
        check("the top of the disk is its own root", FileTreeModel.projectRoot("/"), "/")
    }
}

func sidebarFileManagement() {
    withFolder { rootURL in
        let root = FileTreeModel.normalize(rootURL.path)
        let host = FakeSidebarHost()
        let sidebar = FileSidebar(host)
        let tree = sidebar.tree
        tree.setRoot(root)
        func at(_ parts: String...) -> String { ([root] + parts).joined(separator: "/") }
        func select(_ name: String) { tree.reveal(at(name)) }
        func exists(_ path: String) -> Bool { FileManager.default.fileExists(atPath: path) }

        // 새 파일: 고른 줄의 폴더에 만들고, 확장자가 없으면 .md를 붙인다. Doom Emacs처럼 바로 열지는 않는다.
        select("a.md")
        keys(sidebar, "cf")
        check("cf asks for a name", host.promptInitial ?? "x", "")
        host.accept?("new")
        check("cf creates an empty file", exists(at("new.md")) && read(at("new.md")) == "")
        check("cf selects the new file", tree.selectedItem?.name ?? "", "new.md")
        check("cf does not open it", host.opened == nil)
        check("cf tells the host to sync", host.changed.last ?? "", at("new.md"))

        tree.reveal(at("docs"))
        keys(sidebar, "cf")
        host.accept?("inside.txt")
        check("cf on a folder creates inside it", exists(at("docs", "inside.txt")))
        keys(sidebar, "ggcf")
        host.accept?("deep/er/file.md")
        check("cf can create folders on the way", exists(at("deep", "er", "file.md")))
        check("the new file is visible", tree.selectedItem?.name ?? "", "file.md")

        // 있는 파일은 절대 덮어쓰지 않는다.
        keys(sidebar, "ggcf")
        host.accept?("a.md")
        check("cf never overwrites", read(at("a.md")), "first")
        check("cf says it exists", sidebar.message.contains("a.md"), sidebar.message)
        keys(sidebar, "ggcf")
        host.accept?("a")
        check("cf with the extension added never overwrites either", read(at("a.md")), "first")
        keys(sidebar, "ggcf")
        host.accept?("bad:name.md")
        check("cf refuses a bad name", !exists(at("bad")) && !sidebar.message.isEmpty, sidebar.message)
        keys(sidebar, "ggcf")
        host.accept?("   ")
        check("cf with nothing does nothing", sidebar.message, "")

        // 새 폴더.
        keys(sidebar, "ggcd")
        host.accept?("folder")
        var isFolder: ObjCBool = false
        check("cd creates a folder", FileManager.default.fileExists(atPath: at("folder"), isDirectory: &isFolder) && isFolder.boolValue)
        check("an empty folder is nothing to sync", host.changed.last != at("folder"))
        keys(sidebar, "ggcd")
        host.accept?("a.md")
        check("cd does not replace a file", read(at("a.md")) == "first" && sidebar.message.contains("a.md"), sidebar.message)

        // 이름 바꾸기.
        select("new.md")
        keys(sidebar, "R")
        check("R starts with the name", host.promptInitial ?? "", "new.md")
        check("R selects the name without the extension", host.promptSelection == 3)
        host.accept?("renamed.md")
        check("R renames", exists(at("renamed.md")) && !exists(at("new.md")))
        check("R follows the file", tree.selectedItem?.name ?? "", "renamed.md")
        check("R tells the host", host.moved.last.map { $0 == at("new.md") && $1 == at("renamed.md") } ?? false)
        check("R tells the host to sync both names", host.changed.suffix(2).joined(separator: "|"), at("new.md") + "|" + at("renamed.md"))

        keys(sidebar, "R")
        host.accept?("a.md")
        check("R never overwrites", read(at("a.md")), "first")
        check("R keeps the file when refused", exists(at("renamed.md")))
        keys(sidebar, "R")
        host.accept?("Renamed.md")
        check("R can change only the case", (try? FileManager.default.contentsOfDirectory(atPath: root))?.contains("Renamed.md") ?? false)
        keys(sidebar, "R")
        host.accept?("sub/dir.md")
        check("R refuses a path", !sidebar.message.isEmpty && exists(at("Renamed.md")), sidebar.message)

        // 펼쳐 둔 폴더는 이름을 바꿔도 펼쳐져 있다.
        tree.reveal(at("docs", "one.md"))
        check("the folder is open", tree.items.contains { $0.name == "one.md" })
        tree.reveal(at("docs"))
        keys(sidebar, "R")
        check("a folder name is selected whole", host.promptSelection == 4)
        host.accept?("papers")
        check("a renamed folder stays open", tree.items.contains { $0.name == "one.md" && $0.fullPath == at("papers", "one.md") })

        // 옮기기와 복사: 있는 폴더면 그 안으로, 없으면 새 이름으로.
        select("Renamed.md")
        keys(sidebar, "m")
        check("m starts with the relative path", host.promptInitial ?? "", "Renamed.md")
        host.accept?("papers")
        check("m moves into a folder", exists(at("papers", "Renamed.md")) && !exists(at("Renamed.md")))
        check("m tells the host", host.moved.last.map { $0 == at("Renamed.md") && $1 == at("papers", "Renamed.md") } ?? false)
        keys(sidebar, "m")
        host.accept?("papers/moved.md")
        check("m can rename too", exists(at("papers", "moved.md")))
        keys(sidebar, "m")
        host.accept?("brand/new/place.md")
        check("m creates the folders on the way", exists(at("brand", "new", "place.md")))
        keys(sidebar, "m")
        host.accept?("a.md")
        check("m never overwrites", read(at("a.md")), "first")
        check("m keeps the file when refused", exists(at("brand", "new", "place.md")))

        tree.reveal(at("papers"))
        keys(sidebar, "m")
        host.accept?("papers/sub/inside")
        check("a folder cannot move into itself", exists(at("papers")) && !sidebar.message.isEmpty, sidebar.message)

        select("a.md")
        keys(sidebar, "yf")
        host.accept?("copy.md")
        check("yf copies", read(at("copy.md")), "first")
        check("yf keeps the original", exists(at("a.md")))
        check("yf tells the host to sync", host.changed.last ?? "", at("copy.md"))
        keys(sidebar, "yf")
        host.accept?("b.txt")
        check("yf never overwrites", read(at("b.txt")), "second")
        tree.reveal(at("papers"))
        keys(sidebar, "yf")
        host.accept?("papers2")
        check("yf copies a folder with its contents", exists(at("papers2", "sub", "two.md")) && exists(at("papers", "sub", "two.md")))

        // 지우기: 항상 확인을 받고 휴지통으로 보낸다.
        select("copy.md")
        keys(sidebar, "d")
        check("d asks first", sidebar.message.contains("(y/n)") && exists(at("copy.md")), sidebar.message)
        keys(sidebar, "n")
        check("n keeps the file", exists(at("copy.md")))
        check("n says it was cancelled", !sidebar.message.isEmpty)
        keys(sidebar, "d")
        sidebar.process(FileSidebar.escape)
        check("Esc keeps the file", exists(at("copy.md")))
        keys(sidebar, "dy")
        check("y sends it to the trash", host.trashed.last ?? "", at("copy.md"))
        check("y tells the host", host.deleted.last ?? "", at("copy.md"))
        check("y tells the host to sync", host.changed.last ?? "", at("copy.md"))
        check("the file is gone", !exists(at("copy.md")))

        select("b.txt")
        host.trashWorks = false
        keys(sidebar, "dy")
        check("a failed trash keeps the file", exists(at("b.txt")) && !sidebar.message.isEmpty, sidebar.message)
        host.trashWorks = true
        host.allowDelete = false
        keys(sidebar, "dy")
        check("cancelling the save question keeps the file", exists(at("b.txt")))
        host.allowDelete = true

        tree.reveal(at("papers2"))
        keys(sidebar, "d")
        check("a folder says its contents go too", sidebar.message.contains("폴더"), sidebar.message)
        keys(sidebar, "y")
        check("a folder goes to the trash", !exists(at("papers2")))

        // 맨 위 폴더는 건드리지 못한다.
        keys(sidebar, "ggd")
        check("the root cannot be deleted", exists(root) && !sidebar.message.contains("(y/n)"), sidebar.message)
        keys(sidebar, "ggR")
        check("the root cannot be renamed", !sidebar.message.isEmpty, sidebar.message)
        keys(sidebar, "ggm")
        check("the root cannot be moved", !sidebar.message.isEmpty, sidebar.message)

        // 경로 복사.
        select("a.md")
        keys(sidebar, "ya")
        check("ya copies the full path", host.copied ?? "", at("a.md"))
        keys(sidebar, "yn")
        check("yn copies the name", host.copied ?? "", "a.md")
        tree.reveal(at("papers", "one.md"))
        keys(sidebar, "yr")
        check("yr copies the relative path", host.copied ?? "", "papers/one.md")
    }
}

func sidebarVimKeys() {
    check("Space e toggles the sidebar", run("|a", " e").2.sidebarToggles == 1)
    check("Space o p toggles the sidebar", run("|a", " op").2.sidebarToggles == 1)
    let (editor, vim, closedHost) = run("|a", String(VimMode.ctrlW) + "h")
    check("Ctrl+W h tries the sidebar", closedHost.sidebarFocuses == 1)
    check("Ctrl+W h says it is closed", !vim.message.isEmpty, vim.message)
    check("the keys leave the text alone", result(editor, vim), "|a")
    let openHost = FakeHost()
    openHost.sidebarOpen = true
    check("Ctrl+W h with an open sidebar says nothing", run("|a", String(VimMode.ctrlW) + "h", openHost).1.message, "")
}

func runSidebarChecks() {
    sidebarTree()
    sidebarFileManagement()
    sidebarVimKeys()
}
