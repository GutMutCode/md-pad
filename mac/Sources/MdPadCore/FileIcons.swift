import Foundation

// 사이드바 줄 앞의 아이콘. Doom Emacs의 nerd-icons처럼 Nerd Font 글자로 그리므로 앱에 넣은
// Maple Mono NF KR만 있으면 된다. 색은 고정색이 아니라 Theme.hues의 이름(blue 등)이나 테마 색 이름(muted 등)이라,
// 테마를 바꾸면 그 테마에서 가장 가까운 색으로 함께 바뀐다. Windows의 FileIcons.cs와 같다.
public struct FileIcon: Equatable {
    public let glyph: String
    public let color: String
}

public enum FileIcons {
    public static let folder = FileIcon(glyph: "\u{F07B}", color: "blue")
    public static let openFolder = FileIcon(glyph: "\u{F07C}", color: "blue")
    public static let file = FileIcon(glyph: "\u{F4A5}", color: "muted")

    static let markdown = FileIcon(glyph: "\u{F48A}", color: "teal")
    static let text = FileIcon(glyph: "\u{F15C}", color: "foreground")
    static let image = FileIcon(glyph: "\u{F1C5}", color: "purple")
    static let pdf = FileIcon(glyph: "\u{F1C1}", color: "red")
    static let json = FileIcon(glyph: "\u{E60B}", color: "yellow")
    static let config = FileIcon(glyph: "\u{E615}", color: "muted")
    static let yaml = FileIcon(glyph: "\u{E6A8}", color: "pink")
    static let xml = FileIcon(glyph: "\u{E619}", color: "orange")
    static let table = FileIcon(glyph: "\u{F021B}", color: "green")
    static let archive = FileIcon(glyph: "\u{F410}", color: "orange")
    static let git = FileIcon(glyph: "\u{E702}", color: "orange")
    static let license = FileIcon(glyph: "\u{E60A}", color: "yellow")
    static let font = FileIcon(glyph: "\u{F0BC2}", color: "pink")
    static let csharp = FileIcon(glyph: "\u{F031B}", color: "purple")
    static let swift = FileIcon(glyph: "\u{E699}", color: "orange")
    static let javaScript = FileIcon(glyph: "\u{E60C}", color: "yellow")
    static let typeScript = FileIcon(glyph: "\u{E628}", color: "blue")
    static let html = FileIcon(glyph: "\u{E60E}", color: "orange")
    static let css = FileIcon(glyph: "\u{E614}", color: "blue")
    static let python = FileIcon(glyph: "\u{E606}", color: "blue")
    static let shell = FileIcon(glyph: "\u{E691}", color: "green")
    static let powerShell = FileIcon(glyph: "\u{F0A0A}", color: "blue")

    // 확장자는 소문자로 찾는다.
    static let byExtension: [String: FileIcon] = {
        var found: [String: FileIcon] = [:]
        func add(_ icon: FileIcon, _ extensions: String...) { for e in extensions { found[e] = icon } }
        add(markdown, "md", "markdown", "mdx")
        add(text, "txt", "log", "rtf")
        add(image, "png", "jpg", "jpeg", "gif", "webp", "svg", "bmp", "ico", "icns")
        add(pdf, "pdf")
        add(json, "json", "jsonc")
        add(yaml, "yml", "yaml")
        add(config, "toml", "ini", "cfg", "conf", "editorconfig")
        add(xml, "xml", "xaml", "csproj", "plist")
        add(table, "csv", "tsv", "xlsx", "xls")
        add(archive, "zip", "7z", "rar", "tar", "gz")
        add(font, "ttf", "otf", "woff", "woff2")
        add(csharp, "cs")
        add(swift, "swift")
        add(javaScript, "js", "mjs", "cjs", "jsx")
        add(typeScript, "ts", "tsx")
        add(html, "html", "htm")
        add(css, "css", "scss")
        add(python, "py")
        add(shell, "sh", "bash", "zsh")
        add(powerShell, "ps1", "psm1")
        return found
    }()

    // 확장자로 고르기 전에 이름 전체로 고르는 파일들. 이름도 소문자로 찾는다.
    static let byName: [String: FileIcon] = [
        ".gitignore": git, ".gitattributes": git, ".gitmodules": git,
        "license": license, "license.txt": license, "license.md": license, "ofl.txt": license,
    ]

    // 확인 프로그램이 모든 아이콘의 색이 모든 테마에 있는지 본다.
    public static var all: [FileIcon] { Array(byExtension.values) + Array(byName.values) + [folder, openFolder, file] }

    public static func icon(_ name: String, isDirectory: Bool, isExpanded: Bool) -> FileIcon {
        if isDirectory { return isExpanded ? openFolder : folder }
        if let named = byName[name.lowercased()] { return named }
        // Windows의 Path.GetExtension처럼 마지막 점 뒤가 확장자다. .editorconfig는 이름 전체가 확장자다.
        guard let dot = name.lastIndex(of: "."), name.index(after: dot) < name.endIndex else { return file }
        return byExtension[String(name[name.index(after: dot)...]).lowercased()] ?? file
    }
}

extension Theme {
    // 아이콘처럼 "파란색", "노란색"이 필요한 곳의 색 이름과 색상각. 테마의 색 이름은 뜻으로 붙어 있어서
    // heading1이 어떤 테마에서는 파랑이고 어떤 테마에서는 빨강이므로, 색상각이 가장 가까운 테마 색을 고른다.
    public static let hues: [String: Double] = [
        "red": 355, "orange": 25, "yellow": 45, "green": 105,
        "teal": 170, "blue": 220, "purple": 270, "pink": 320,
    ]

    // 색상각을 고를 때 볼 테마 색. 글자색과 회색 계열은 빼고, 채도가 낮은 색도 뺀다.
    static let accentKeys = [
        "heading1", "heading2", "heading3", "heading4", "heading5", "heading6",
        "strong", "emphasis", "code", "link", "url", "marker", "quote",
    ]

    // 색상각이 hue에 가장 가까운 테마 색의 이름. 어울리는 색이 없으면 글자색이다.
    public func accentKey(_ hue: Double) -> String {
        var best = "foreground"
        var bestDistance = Double.greatestFiniteMagnitude
        for key in Theme.accentKeys {
            guard let color = rgba(key) else { continue }
            let (h, s) = Theme.hueAndSaturation(color.red, color.green, color.blue)
            if s < 0.3 { continue }
            var distance = abs(h - hue).truncatingRemainder(dividingBy: 360)
            distance = min(distance, 360 - distance)
            if distance < bestDistance {
                best = key
                bestDistance = distance
            }
        }
        return best
    }

    // 아이콘 색 이름(blue 같은 색 이름이나 muted 같은 테마 색 이름)을 이 테마의 색 이름으로 바꾼다.
    public func colorKey(_ name: String) -> String {
        Theme.hues[name].map(accentKey) ?? name
    }

    static func hueAndSaturation(_ r: Double, _ g: Double, _ b: Double) -> (hue: Double, saturation: Double) {
        let maximum = max(r, g, b), minimum = min(r, g, b), delta = maximum - minimum
        if delta == 0 { return (0, 0) }
        var hue: Double
        if maximum == r { hue = 60 * ((g - b) / delta).truncatingRemainder(dividingBy: 6) }
        else if maximum == g { hue = 60 * ((b - r) / delta + 2) }
        else { hue = 60 * ((r - g) / delta + 4) }
        if hue < 0 { hue += 360 }
        let lightness = (maximum + minimum) / 2
        return (hue, delta / (1 - abs(2 * lightness - 1)))
    }
}
