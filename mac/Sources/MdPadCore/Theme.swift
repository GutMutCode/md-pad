import Foundation

// 색 테마. spec/themes/*.json을 두 앱이 함께 읽는다. 색은 #RRGGBB이거나 투명도를 붙인 #RRGGBBAA다.
public struct Theme: Decodable, Equatable {
    public let id: String
    public let name: String
    public let appearance: String
    public let colors: [String: String]

    public var isDark: Bool { appearance == "dark" }

    // 모든 테마가 갖는 색의 이름.
    public static let keys = [
        "background", "foreground", "muted", "border", "panel", "selection", "cursor", "search", "searchCurrent",
        "heading1", "heading2", "heading3", "heading4", "heading5", "heading6",
        "strong", "emphasis", "code", "codeBackground", "link", "url", "marker", "quote",
    ]

    // 고르는 목록의 차례. 없는 테마는 뒤에 이름 차례로 둔다.
    public static let order = [
        "default", "tokyonight-night", "tokyonight-storm", "tokyonight-moon", "tokyonight-day",
        "catppuccin-latte", "catppuccin-frappe", "catppuccin-macchiato", "catppuccin-mocha",
    ]

    public static let defaultID = "default"
    // 시스템 따라가기: 밝으면 Latte, 어두우면 Mocha를 쓴다.
    public static let systemID = "system"
    public static let systemLight = "catppuccin-latte"
    public static let systemDark = "catppuccin-mocha"

    // 0~1의 빨강·초록·파랑·투명도. 없거나 잘못된 색은 nil이다.
    public func rgba(_ key: String) -> (red: Double, green: Double, blue: Double, alpha: Double)? {
        colors[key].flatMap(Theme.parse)
    }

    public static func parse(_ hex: String) -> (red: Double, green: Double, blue: Double, alpha: Double)? {
        guard hex.hasPrefix("#"), hex.count == 7 || hex.count == 9, let value = UInt32(hex.dropFirst(), radix: 16) else { return nil }
        let rgba = hex.count == 9 ? value : value << 8 | 0xff
        func part(_ shift: UInt32) -> Double { Double(rgba >> shift & 0xff) / 255 }
        return (part(24), part(16), part(8), part(0))
    }

    // 폴더의 테마를 모두 읽는다. 읽지 못한 파일은 건너뛴다.
    public static func loadAll(_ folder: URL) -> [Theme] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        let themes = files.filter { $0.pathExtension == "json" }.compactMap { try? JSONDecoder().decode(Theme.self, from: Data(contentsOf: $0)) }
        func rank(_ theme: Theme) -> Int { order.firstIndex(of: theme.id) ?? order.count }
        return themes.sorted { (rank($0), $0.name) < (rank($1), $1.name) }
    }
}
