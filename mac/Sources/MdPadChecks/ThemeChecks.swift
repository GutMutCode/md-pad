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
