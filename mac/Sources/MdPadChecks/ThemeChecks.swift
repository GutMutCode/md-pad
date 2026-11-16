import Foundation
import MdPadCore

// spec/themes의 테마는 모두 같은 이름의 색을 다 갖고, 색은 읽을 수 있어야 한다. Windows 앱도 같은 파일을 읽는다.
func themeChecks(_ folder: URL) {
    let themes = Theme.loadAll(folder)
    let files = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension == "json" }
    check("every theme file reads", themes.count == files.count && themes.count >= 9, "\(themes.count)/\(files.count)")
    check("the list starts with the default theme", themes.first?.id ?? "", Theme.defaultID)
    check("the system theme's pair exists", themes.contains { $0.id == Theme.systemLight } && themes.contains { $0.id == Theme.systemDark })
    for theme in themes {
        check("\(theme.id): the file name is the id", files.contains { $0.deletingPathExtension().lastPathComponent == theme.id })
        check("\(theme.id): light or dark", theme.appearance == "light" || theme.appearance == "dark", theme.appearance)
        check("\(theme.id): has every color", Set(theme.colors.keys) == Set(Theme.keys), "\(Set(Theme.keys).symmetricDifference(theme.colors.keys))")
        check("\(theme.id): every color reads", Theme.keys.allSatisfy { theme.rgba($0) != nil })
    }
    check("a color with transparency", "\(Theme.parse("#ff800080").map { [$0.red, $0.green, $0.blue, $0.alpha].map { Int(($0 * 255).rounded()) } } ?? [])", "[255, 128, 0, 128]")
    check("a broken color", Theme.parse("#12345") == nil && Theme.parse("123456") == nil)
}

// 사이드바 아이콘: 폴더는 펼침에 따라, 파일은 이름이나 확장자로 고르고, 색은 모든 테마에 있는 색 이름이다.
// tests/logic/Program.cs의 SidebarIcons를 옮겼다.
func sidebarIconChecks(_ folder: URL) {
    func glyph(_ name: String, isDirectory: Bool = false, isExpanded: Bool = false) -> String {
        FileIcons.icon(name, isDirectory: isDirectory, isExpanded: isExpanded).glyph
    }
    check("a closed folder", glyph("notes", isDirectory: true), FileIcons.folder.glyph)
    check("an open folder", glyph("notes", isDirectory: true, isExpanded: true), FileIcons.openFolder.glyph)
    check("a folder named like a file is still a folder", glyph("a.md", isDirectory: true), FileIcons.folder.glyph)
    check("markdown", glyph("할일.md"), "\u{F48A}")
    check("the extension ignores case", glyph("README.MD"), "\u{F48A}")
    check("an image", glyph("사진.PNG"), "\u{F1C5}")
    check("a name wins over the extension", glyph("LICENSE.md"), "\u{E60A}")
    check("a dot file by name", glyph(".gitignore"), "\u{E702}")
    check("an unknown extension", glyph("data.xyz"), FileIcons.file.glyph)
    check("no extension", glyph("Makefile"), FileIcons.file.glyph)
    withFolder { root in
        let tree = FileTreeModel()
        tree.setRoot(root.path)
        check("a row carries its icon", tree.items.first { $0.name == "a.md" }?.icon.glyph ?? "", "\u{F48A}")
        check("a folder row carries the folder icon", tree.items.first { $0.name == "docs" }?.icon.glyph ?? "", FileIcons.folder.glyph)
    }
    check("every icon color is a hue or a theme color", Set(FileIcons.all.map(\.color)).filter { Theme.hues[$0] == nil && !Theme.keys.contains($0) }.sorted().joined(separator: ","), "")

    // 색 이름이 뜻으로 붙어 있어 테마마다 다르므로, 색상각으로 고른 색이 그 이름에 맞는지 본다.
    let themes = Theme.loadAll(folder)
    // 같은 색을 여러 이름이 쓰기도 하므로 이름이 아니라 색으로 비교한다.
    func accent(_ id: String, _ hue: String) -> String {
        let theme = themes.first { $0.id == id }!
        return theme.colors[theme.accentKey(Theme.hues[hue]!)] ?? ""
    }
    func hex(_ id: String, _ key: String) -> String { themes.first { $0.id == id }!.colors[key] ?? "" }
    check("Latte blue is its link, not its red heading1", accent("catppuccin-latte", "blue"), hex("catppuccin-latte", "link"))
    check("Moon blue is its heading1", accent("tokyonight-moon", "blue"), hex("tokyonight-moon", "heading1"))
    check("Moon yellow is its heading2", accent("tokyonight-moon", "yellow"), hex("tokyonight-moon", "heading2"))
    check("Mocha green is its code color", accent("catppuccin-mocha", "green"), hex("catppuccin-mocha", "code"))
    check("every theme finds a color for every hue", themes.allSatisfy { theme in Theme.hues.values.allSatisfy { theme.accentKey($0) != "foreground" } })
}
