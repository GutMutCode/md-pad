import AppKit
import MdPadCore

extension NSColor {
    convenience init?(_ theme: Theme, _ key: String) {
        guard let c = theme.rgba(key) else { return nil }
        self.init(srgbRed: c.red, green: c.green, blue: c.blue, alpha: c.alpha)
    }
}

// 색 테마와 편집기의 마크다운 색 칠하기. 테마는 spec/themes에서 읽고, 고른 테마는 다음 실행에도 기억한다.
extension AppDelegate {
    static let themeKey = "Theme"

    // 설치한 앱은 Resources/themes, 빌드 폴더에서 바로 띄운 앱은 저장소의 spec/themes를 읽는다.
    static var themeFolder: URL {
        Bundle.main.url(forResource: "themes", withExtension: nil)
            ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../spec/themes").standardized
    }

    func color(_ key: String, _ fallback: NSColor) -> NSColor {
        theme.flatMap { NSColor($0, key) } ?? fallback
    }

    // 시스템 따라가기는 지금 macOS가 밝은지 어두운지로 고른다.
    func resolveTheme() -> Theme? {
        var id = themeID
        if id == Theme.systemID {
            let dark = NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            id = dark ? Theme.systemDark : Theme.systemLight
        }
        return themes.first { $0.id == id } ?? themes.first { $0.id == Theme.defaultID }
    }

    func applyTheme() {
        if themeID == Theme.systemID { NSApp.appearance = nil }
        theme = resolveTheme()
        if themeID != Theme.systemID, let theme { NSApp.appearance = NSAppearance(named: theme.isDark ? .darkAqua : .aqua) }

        for pane in panes { applyTheme(to: pane) }
        updatePaneLabels()
        let panel = color("panel", .windowBackgroundColor)
        window.backgroundColor = panel
        mainSplit.lineColor = color("border", .separatorColor)
        mainSplit.panelColor = panel
        sidebarPane.scroll.backgroundColor = panel
        sidebarPane.table.backgroundColor = panel
        applyDashboardTheme()
        applyRulesTheme()
        sidebarPane.iconColor = { [unowned self] name in color(theme?.colorKey(name) ?? name, .secondaryLabelColor) }
        sidebarPane.table.reloadData()
        applyFontSize()
        for pane in panes {
            applyHighlights(pane)
            applySyntax(pane)
            pane.view.needsDisplay = true
        }
        for item in themeMenu.items { item.state = (item.representedObject as? String) == themeID ? .on : .off }
    }

    // 칸 하나의 편집기 색.
    func applyTheme(to pane: EditorPane) {
        let background = color("background", .textBackgroundColor)
        pane.view.backgroundColor = background
        pane.scroll.backgroundColor = background
        pane.scroll.documentView?.needsDisplay = true
        pane.view.insertionPointColor = color("cursor", .textColor)
        pane.view.selectedTextAttributes = [.backgroundColor: color("selection", .selectedTextBackgroundColor)]
        pane.layout.placeholderColor = color("muted", .secondaryLabelColor)
        pane.layout.readingMarkColor = color("searchCurrent", .systemOrange)
        pane.lineNumbers.lineColor = color("muted", .secondaryLabelColor)
        pane.lineNumbers.caretLineColor = color("foreground", .textColor)
        pane.lineNumbers.needsDisplay = true
        pane.cover.background = background
        pane.cover.note.textColor = color("muted", .secondaryLabelColor)
    }

    // 보기 메뉴의 테마. 고른 테마에 체크 표시가 붙는다.
    func buildThemeMenu() {
        themeMenu.removeAllItems()
        for (title, id) in [("시스템 따라가기", Theme.systemID)] + themes.map({ ($0.name, $0.id) }) {
            let item = NSMenuItem(title: title, action: #selector(themeMenuChosen(_:)), keyEquivalent: "")
            item.representedObject = id
            themeMenu.addItem(item)
            if id == Theme.systemID { themeMenu.addItem(.separator()) }
        }
    }

    func setTheme(_ id: String) {
        themeID = id
        UserDefaults.standard.set(id, forKey: AppDelegate.themeKey)
        applyTheme()
    }

    @objc func themeMenuChosen(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? String { setTheme(id) }
    }

    // 목록에서 옮겨 다니면 바로 바꿔 보여 준다. 고르지 않고 닫으면 처음 테마로 돌아간다.
    @objc func pickTheme() {
        let before = themeID
        var chosen = false
        let items = [PickerItem("시스템 따라가기", "밝으면 Catppuccin Latte, 어두우면 Catppuccin Mocha", Theme.systemID)]
            + themes.map { PickerItem($0.name, $0.isDark ? "어두운 테마" : "밝은 테마", $0.id) }
        picker.open("테마", items: items) { [unowned self] item, _ in
            chosen = true
            setTheme(item?.value as? String ?? before)
        }
        picker.select(items.firstIndex { $0.value as? String == before } ?? 0)
        picker.onSelect = { [unowned self] item in
            guard let id = item?.value as? String, id != themeID else { return }
            themeID = id
            applyTheme()
        }
        // 고르면 닫힌 뒤에 바로 accept가 불린다. 그다음에도 고르지 않았으면 되돌린다.
        picker.onClose = { [unowned self] in
            DispatchQueue.main.async { [self] in if !chosen { setTheme(before) } }
        }
    }

    // 편집기의 마크다운 색 칠하기. 글에 넣지 않고 화면에만 칠하므로 저장과 실행 취소에 들어가지 않는다.
    func applySyntax(_ pane: EditorPane? = nil) {
        let pane = pane ?? focused!
        guard let storage = pane.view.textStorage, let theme else { return }
        let all = NSRange(location: 0, length: storage.length)
        pane.layout.removeTemporaryAttribute(.foregroundColor, forCharacterRange: all)
        // AI의 말을 먼저 칠해, 그 안의 링크와 코드는 제 색을 지킨다.
        let aiColor = NSColor(theme, "marker") ?? .secondaryLabelColor
        for span in AiMarks.spans(storage.string as NSString) where NSMaxRange(span) <= storage.length {
            pane.layout.addTemporaryAttribute(.foregroundColor, value: aiColor, forCharacterRange: span)
        }
        var colors: [MarkdownHighlight.Kind: NSColor] = [:]
        let spans = MarkdownHighlight.spans(storage.string as NSString)
        applyLook(spans, pane)
        for span in spans where NSMaxRange(span.range) <= storage.length {
            let color = colors[span.kind] ?? NSColor(theme, AppDelegate.themeKey(span.kind)) ?? .textColor
            colors[span.kind] = color
            pane.layout.addTemporaryAttribute(.foregroundColor, value: color, forCharacterRange: span.range)
        }
    }

    static func themeKey(_ kind: MarkdownHighlight.Kind) -> String {
        switch kind {
        case .codeBlock, .code: "code"
        default: kind.rawValue
        }
    }
}
