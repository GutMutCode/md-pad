import AppKit
import MdPadCore

// 포커스를 빼앗지 않는 단추. 체크하거나 접어도 편집기 포커스가 그대로 남는다.
final class NonFocusingButton: NSButton {
    override var acceptsFirstResponder: Bool { false }
    var onClick: (() -> Void)?

    func wire(_ action: @escaping () -> Void) {
        onClick = action
        target = self
        self.action = #selector(clicked)
    }

    @objc private func clicked() {
        onClick?()
    }
}

// 스크롤 뷰 안에서 위에서 아래로 쌓이는 뷰.
final class FlippedStackView: NSStackView {
    override var isFlipped: Bool { true }
}

// 글쓰기 규칙을 오른쪽에 띄우는 패널. Windows의 MainWindow.Rules.cs와 같다.
final class RulesPanelView: NSView {
    let titleLabel = NSTextField(labelWithString: "글쓰기 규칙")
    let resetButton = NonFocusingButton(title: "초기화", target: nil, action: nil)
    let openButton = NonFocusingButton(title: "열기", target: nil, action: nil)
    let closeButton = NonFocusingButton(title: "×", target: nil, action: nil)
    let scroll = NSScrollView()
    let listStack = FlippedStackView()
    let headerDivider = NSBox()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false

        titleLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        for button in [resetButton, openButton, closeButton] {
            button.isBordered = false
            button.font = .systemFont(ofSize: 11)
            button.setContentHuggingPriority(.required, for: .horizontal)
        }
        closeButton.font = .systemFont(ofSize: 14)

        let header = NSStackView(views: [titleLabel, resetButton, openButton, closeButton])
        header.orientation = .horizontal
        header.alignment = .centerY
        header.spacing = 6
        header.translatesAutoresizingMaskIntoConstraints = false

        headerDivider.boxType = .custom
        headerDivider.borderWidth = 0
        headerDivider.translatesAutoresizingMaskIntoConstraints = false

        listStack.orientation = .vertical
        listStack.alignment = .leading
        listStack.spacing = 6
        listStack.edgeInsets = NSEdgeInsets(top: 10, left: 10, bottom: 12, right: 10)
        listStack.translatesAutoresizingMaskIntoConstraints = false

        scroll.documentView = listStack
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.translatesAutoresizingMaskIntoConstraints = false

        addSubview(header)
        addSubview(headerDivider)
        addSubview(scroll)

        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 280),
            header.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            header.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            header.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            headerDivider.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 8),
            headerDivider.leadingAnchor.constraint(equalTo: leadingAnchor),
            headerDivider.trailingAnchor.constraint(equalTo: trailingAnchor),
            headerDivider.heightAnchor.constraint(equalToConstant: 1),
            scroll.topAnchor.constraint(equalTo: headerDivider.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
            listStack.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("코드에서만 만든다")
    }
}

// 글쓰기 규칙(WritingRules)을 오른쪽에 띄워 두고, 글마다 지켰는지 체크하며 본다.
// 체크는 창을 닫을 때까지만 기억하고 규칙 노트는 고치지 않는다.
extension AppDelegate {
    static var rulesPanelFile: URL { dataFolder.appendingPathComponent("rules-panel.txt") }
    static var foldedRulesFile: URL { dataFolder.appendingPathComponent("rules-folded.txt") }

    var isRulesOpen: Bool { !rulesPanel.isHidden }

    func initRules() {
        if let text = try? String(contentsOf: AppDelegate.foldedRulesFile, encoding: .utf8) {
            foldedRules = Set(text.split(separator: "\n").map(String.init).filter { !$0.isEmpty })
        }
        rulesPanel.resetButton.wire { [unowned self] in resetCheckedRules() }
        rulesPanel.openButton.wire { [unowned self] in openRulesNote() }
        rulesPanel.closeButton.wire { [unowned self] in toggleRules() }
        let on = (try? String(contentsOf: AppDelegate.rulesPanelFile, encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "on"
        if on { showRules(true) }
    }

    @objc func toggleRules() {
        showRules(!isRulesOpen)
        saveRulesSetting(AppDelegate.rulesPanelFile, isRulesOpen ? "on" : "off")
    }

    func showRules(_ shown: Bool) {
        rulesPanel.isHidden = !shown
        rulesDivider.isHidden = !shown
        rulesMenuItem.state = shown ? .on : .off
        rulesDocument = nil
        if shown { refreshRules() }
    }

    func saveRulesSetting(_ file: URL, _ text: String) {
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? text.write(to: file, atomically: true, encoding: .utf8)
    }

    func applyRulesTheme() {
        let panel = color("panel", .windowBackgroundColor)
        let border = color("border", .separatorColor)
        let fg = color("foreground", .labelColor)
        let muted = color("muted", .secondaryLabelColor)
        rulesPanel.layer?.backgroundColor = panel.cgColor
        rulesDivider.fillColor = border
        rulesPanel.headerDivider.fillColor = border
        rulesPanel.titleLabel.textColor = fg
        for button in [rulesPanel.resetButton, rulesPanel.openButton, rulesPanel.closeButton] {
            button.contentTintColor = muted
        }
        if isRulesOpen { buildRules() }
    }

    // 지금 문서에서 가장 가까운 규칙 노트를 다시 읽는다. 파일은 뒤에서 찾고, 그 사이 다른 문서로 갔으면 버린다.
    func refreshRules() {
        guard isRulesOpen, let document = current else { return }
        rulesRequest += 1
        let request = rulesRequest
        let root = NotesFolder.current.path
        let source = document.path?.path ?? (root as NSString).appendingPathComponent("x.md")

        DispatchQueue.global(qos: .userInitiated).async {
            let loaded: [(file: String, section: RuleSection)]
            if let files = try? WritingRules.filesFor(source, notesRoot: root) {
                loaded = files.flatMap { file -> [(String, RuleSection)] in
                    guard let text = TextFile.read(URL(fileURLWithPath: file)) else { return [] }
                    return WritingRules.readSections(text).map { (file, $0) }
                }
            } else {
                loaded = []
            }
            DispatchQueue.main.async { [weak self] in
                guard let self, request == self.rulesRequest, self.isRulesOpen else { return }
                if self.rulesDocument === document && AppDelegate.rulesSignature(loaded) == AppDelegate.rulesSignature(self.rulesData) { return }
                self.rulesDocument = document
                self.rulesData = loaded
                self.buildRules()
            }
        }
    }

    static func rulesSignature(_ list: [(file: String, section: RuleSection)]) -> String {
        func links(_ items: [RuleLink]) -> String { items.map { "\($0.text)>\($0.target)" }.joined(separator: "|") }
        return list.map { item in
            let rules = item.section.rules.map { "\($0.title)|\($0.details.joined(separator: "|"))|\(links($0.links))" }.joined(separator: "|")
            return "\(ruleKey(item.file, item.section))|\(links(item.section.sources))|\(rules)"
        }.joined(separator: "\n")
    }

    static func ruleKey(_ file: String, _ section: RuleSection) -> String {
        "\(file)|\(section.title)"
    }

    func isRuleFolded(_ item: (file: String, section: RuleSection)) -> Bool {
        foldedRules.contains(AppDelegate.ruleKey(item.file, item.section))
    }

    func currentCheckedRules() -> Set<String> {
        let liveIDs = Set(documents.items.map(ObjectIdentifier.init))
        checkedRules = checkedRules.filter { liveIDs.contains($0.key) }
        return checkedRules[ObjectIdentifier(current)] ?? []
    }

    func setRuleChecked(_ title: String, _ checked: Bool) {
        let key = ObjectIdentifier(current)
        var set = checkedRules[key] ?? []
        if checked { set.insert(title) } else { set.remove(title) }
        checkedRules[key] = set
    }

    func buildRules() {
        let done = currentCheckedRules()
        rulesSectionHeaders = []
        for subview in rulesPanel.listStack.arrangedSubviews {
            rulesPanel.listStack.removeArrangedSubview(subview)
            subview.removeFromSuperview()
        }

        let fg = color("foreground", .labelColor)
        let muted = color("muted", .secondaryLabelColor)

        if rulesData.isEmpty {
            let empty = NSTextField(wrappingLabelWithString: "이름에 '규칙'이 든 노트를 찾지 못했습니다. 글과 같은 폴더나 그 위 폴더에 두면 여기에 나옵니다.")
            empty.font = .systemFont(ofSize: 12)
            empty.textColor = muted
            empty.translatesAutoresizingMaskIntoConstraints = false
            rulesPanel.listStack.addArrangedSubview(empty)
            empty.widthAnchor.constraint(equalTo: rulesPanel.listStack.widthAnchor, constant: -20).isActive = true
        } else {
            for item in rulesData {
                let header = makeRuleHeader(item, done: done, foreground: fg, muted: muted)
                rulesPanel.listStack.addArrangedSubview(header)
                header.widthAnchor.constraint(equalTo: rulesPanel.listStack.widthAnchor, constant: -20).isActive = true
                if isRuleFolded(item) { continue }

                for source in item.section.sources {
                    let linkButton = makeRuleLink(label: "나온 곳: ", link: source, file: item.file)
                    rulesPanel.listStack.addArrangedSubview(linkButton)
                    linkButton.widthAnchor.constraint(lessThanOrEqualTo: rulesPanel.listStack.widthAnchor, constant: -20).isActive = true
                }
                for rule in item.section.rules {
                    let row = makeRuleRow(file: item.file, rule: rule, done: done, foreground: fg, muted: muted)
                    rulesPanel.listStack.addArrangedSubview(row)
                    row.widthAnchor.constraint(equalTo: rulesPanel.listStack.widthAnchor, constant: -20).isActive = true
                }
            }
        }
        countRules()
    }

    func makeRuleHeader(_ item: (file: String, section: RuleSection), done: Set<String>, foreground: NSColor, muted: NSColor) -> NSView {
        let key = AppDelegate.ruleKey(item.file, item.section)
        let name = item.section.title.isEmpty
            ? ((item.file as NSString).lastPathComponent as NSString).deletingPathExtension.precomposedStringWithCanonicalMapping.replacingOccurrences(of: "_", with: " ")
            : item.section.title

        let titleButton = NonFocusingButton(title: "", target: nil, action: nil)
        titleButton.isBordered = false
        titleButton.alignment = .left
        titleButton.font = .systemFont(ofSize: 12, weight: .semibold)
        titleButton.contentTintColor = foreground
        titleButton.lineBreakMode = .byTruncatingTail
        titleButton.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        titleButton.wire { [unowned self] in
            if foldedRules.contains(key) { foldedRules.remove(key) } else { foldedRules.insert(key) }
            rulesFoldChanged()
        }
        rulesSectionHeaders.append((titleButton, name, item))

        var views: [NSView] = [titleButton]
        if rulesData.count > 1 {
            let others = rulesData.filter { AppDelegate.ruleKey($0.file, $0.section) != key }
            let alone = !isRuleFolded(item) && others.allSatisfy(isRuleFolded)
            let onlyButton = NonFocusingButton(title: alone ? "모두 펴기" : "이것만", target: nil, action: nil)
            onlyButton.isBordered = false
            onlyButton.font = .systemFont(ofSize: 11)
            onlyButton.contentTintColor = muted
            onlyButton.setContentHuggingPriority(.required, for: .horizontal)
            onlyButton.wire { [unowned self] in
                for other in others {
                    let otherKey = AppDelegate.ruleKey(other.file, other.section)
                    if alone { foldedRules.remove(otherKey) } else { foldedRules.insert(otherKey) }
                }
                foldedRules.remove(key)
                rulesFoldChanged()
            }
            views.append(onlyButton)
        }

        let row = NSStackView(views: views)
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 6
        row.translatesAutoresizingMaskIntoConstraints = false
        return row
    }

    func rulesFoldChanged() {
        saveRulesSetting(AppDelegate.foldedRulesFile, foldedRules.sorted().joined(separator: "\n"))
        buildRules()
    }

    func makeRuleRow(file: String, rule: WritingRule, done: Set<String>, foreground: NSColor, muted: NSColor) -> NSView {
        let checked = done.contains(rule.title)
        let box = NonFocusingButton(checkboxWithTitle: "", target: nil, action: nil)
        box.state = checked ? .on : .off
        box.setContentHuggingPriority(.required, for: .horizontal)

        let title = NSTextField(wrappingLabelWithString: rule.title)
        title.font = .systemFont(ofSize: 12, weight: .semibold)
        title.textColor = foreground
        title.alphaValue = checked ? 0.6 : 1.0
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let topRow = NSStackView(views: [box, title])
        topRow.orientation = .horizontal
        topRow.alignment = .top
        topRow.spacing = 4
        topRow.translatesAutoresizingMaskIntoConstraints = false

        let more = NSStackView()
        more.orientation = .vertical
        more.alignment = .leading
        more.spacing = 3
        more.edgeInsets = NSEdgeInsets(top: 2, left: 20, bottom: 0, right: 0)
        more.translatesAutoresizingMaskIntoConstraints = false

        if !rule.details.isEmpty {
            let details = NSTextField(wrappingLabelWithString: rule.details.joined(separator: "\n"))
            details.font = .systemFont(ofSize: 11.5)
            details.textColor = foreground
            details.alphaValue = 0.8
            details.translatesAutoresizingMaskIntoConstraints = false
            more.addArrangedSubview(details)
        }
        for link in rule.links {
            more.addArrangedSubview(makeRuleLink(label: "", link: link, file: file))
        }
        more.isHidden = checked || more.arrangedSubviews.isEmpty

        let ruleTitle = rule.title
        let hasMore = !more.arrangedSubviews.isEmpty
        box.wire { [unowned self, unowned box, unowned more, unowned title] in
            let on = box.state == .on
            setRuleChecked(ruleTitle, on)
            more.isHidden = on || !hasMore
            title.alphaValue = on ? 0.6 : 1.0
            countRules()
        }

        let container = NSStackView(views: [topRow, more])
        container.orientation = .vertical
        container.alignment = .leading
        container.spacing = 2
        container.edgeInsets = NSEdgeInsets(top: 0, left: 0, bottom: 6, right: 0)
        container.translatesAutoresizingMaskIntoConstraints = false
        topRow.widthAnchor.constraint(equalTo: container.widthAnchor).isActive = true
        more.widthAnchor.constraint(equalTo: container.widthAnchor).isActive = true
        return container
    }

    // 누르면 규칙 노트의 링크를 따라간다.
    func makeRuleLink(label: String, link: RuleLink, file: String) -> NSButton {
        let shown = "\(label)\(link.text.isEmpty ? link.target : link.text)"
        let button = NonFocusingButton(title: "", target: nil, action: nil)
        button.isBordered = false
        button.alignment = .left
        let linkColor = color("link", .linkColor)
        button.attributedTitle = NSAttributedString(string: shown, attributes: [
            .font: NSFont.systemFont(ofSize: 11.5),
            .foregroundColor: linkColor,
            .underlineStyle: NSUnderlineStyle.single.rawValue,
        ])
        let target = link.target
        let fromURL = URL(fileURLWithPath: file)
        button.wire { [unowned self] in
            view.vim?.recordJump()
            if let problem = linkProblem(target, from: fromURL) {
                notice(problem)
            } else if target.contains("#") && !Links.isWebAddress(target) {
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    self.editor.scrollLine(self.editor.selectionStart, to: 0)
                }
            }
        }
        return button
    }

    func countRules() {
        let done = currentCheckedRules()
        for (button, name, item) in rulesSectionHeaders {
            let rules = item.section.rules
            let hit = rules.filter { done.contains($0.title) }.count
            let arrow = isRuleFolded(item) ? "▸" : "▾"
            button.title = "\(arrow) \(name) \(hit)/\(rules.count)"
        }
        let open = rulesData.filter { !isRuleFolded($0) }.flatMap(\.section.rules)
        if open.isEmpty {
            rulesPanel.titleLabel.stringValue = "글쓰기 규칙"
        } else {
            let hit = open.filter { done.contains($0.title) }.count
            rulesPanel.titleLabel.stringValue = "글쓰기 규칙 \(hit)/\(open.count)"
        }
    }

    func resetCheckedRules() {
        checkedRules[ObjectIdentifier(current)] = []
        buildRules()
    }

    func openRulesNote() {
        if let first = rulesData.first {
            _ = goToFile(URL(fileURLWithPath: first.file))
        }
    }
}
