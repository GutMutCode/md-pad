import AppKit
import MdPadCore

// 단축키를 찾는 두 길: 하고 싶은 일로 찾는 찾기 창과, 키를 누르다 멈추면 다음 키를 알려 주는 안내.
extension AppDelegate {
    // 손에 익은 키를 이어 누르는 동안에는 안내가 깜박이지 않을 만큼 기다린다.
    static let keyHintDelay = 0.3

    @objc func keySearch() { openKeySearch() }

    func openKeySearch() {
        let responder = window.firstResponder
        let here: KeyPlace
        if responder === sidebarPane.table || responder === sidebarPane.promptField.currentEditor() { here = .sidebar }
        else if responder === findBar.findField.currentEditor() || responder === findBar.replaceField.currentEditor() { here = .findBar }
        else if picker.isOpen { here = .picker }
        else { here = .editor }

        // 눌러 가던 키는 그만둔다. 그대로 두면 고른 명령의 첫 키로 이어진다.
        if view.vim?.waitingFor != nil { view.vim?.process(VimMode.escape) }

        // 닫으면 있던 곳으로 돌아간다. 덮어쓸 찾기 창으로는 돌아가지 않는다.
        let back = here == .picker ? nil : responder
        picker.open(KeyGuide.searchTitle, items: KeyGuide.items(vim: view.vim != nil, here: here)) { [unowned self] item, _ in
            if let entry = item?.value as? KeyEntry { runKey(entry, here) }
        }
        picker.returnTo = back
    }

    // 고른 키를 실행한다. 다른 곳에서 쓰는 키는 그곳에서 연 경우에만 실행한다.
    func runKey(_ entry: KeyEntry, _ here: KeyPlace) {
        if entry.place == .sidebar {
            if here == .sidebar, let keys = entry.alwaysKeys.first.flatMap(KeyGuide.chars) {
                for c in keys { sidebarPane.sidebar.process(c) }
            }
            return
        }
        if entry.place != .editor { return }

        if !commandRow.isHidden { cancelCommandLine() }
        window.makeFirstResponder(view)
        if let command = entry.command {
            NSApp.sendAction(Selector(command), to: nil, from: self)
            return
        }
        guard let vim = view.vim, entry.runs, let first = entry.vimKeys.first else { return }

        // 입력 모드에서 골랐어도 명령은 Normal에서 실행한다.
        if vim.state == .insert { view.stopInsert() }

        if first.hasPrefix(":") {
            // 문서를 버리는 명령도 있으므로 Return을 한 번 더 누르게 한다.
            openCommandLine(":")
            commandField.stringValue = KeyGuide.commandLineText(first)
            commandField.currentEditor()?.selectedRange = NSRange(location: (commandField.stringValue as NSString).length, length: 0)
        } else if let keys = KeyGuide.chars(first) {
            for c in keys { vim.process(c) }
        }
        updateKeyHint()
    }

    // 다음 키를 기다리기 시작하면 잠시 뒤에 안내를 띄운다. 이미 띄워 두었으면 다음 단계도 바로 보여 준다.
    func updateKeyHint() {
        let group = view.vim?.waitingFor
        if group == keyHintGroup { return }

        keyHintGroup = group
        keyHintTimer?.invalidate()
        if group == nil {
            keyHint.isHidden = true
        } else if !keyHint.isHidden {
            showKeyHint()
        } else {
            keyHintTimer = Timer.scheduledTimer(withTimeInterval: AppDelegate.keyHintDelay, repeats: false) { [weak self] _ in self?.showKeyHint() }
        }
    }

    func showKeyHint() {
        guard let group = keyHintGroup, view.vim != nil else { return }
        keyHint.show(KeyGuide.title(group) + "   (Esc 취소)", KeyGuide.next(group))

        // 커서가 아래쪽에 있으면 위에 띄워서 고치려는 줄을 가리지 않는다.
        let caretTop = view.firstRect(forCharacterRange: NSRange(location: editor.selectionStart + editor.base, length: 0), actualRange: nil)
        let frameInWindow = window.convertFromScreen(caretTop)
        let editorFrame = view.enclosingScrollView!.convert(view.enclosingScrollView!.bounds, to: nil)
        keyHintAtTop = frameInWindow.minY < editorFrame.midY
        keyHintTop.isActive = keyHintAtTop
        keyHintBottom.isActive = !keyHintAtTop
        keyHint.isHidden = false
    }

    // 메뉴의 접기 명령. 단축키 찾기에서도 부른다.
    @objc func toggleFoldCommand() {
        if let vim = view.vim { vim.process(VimMode.tab) } else if !editor.folds.toggle(editor.selectionStart) { notice("접을 내용이 없습니다.") }
        view.moveCaretOutOfFold()
    }

    @objc func cycleFoldsCommand() {
        if let vim = view.vim { vim.process(VimMode.backTab) } else { editor.folds.cycleAll() }
        view.moveCaretOutOfFold()
    }
}

// 다음 키 안내. 키와 할 일을 여러 칸으로 보여 준다.
final class KeyHintPanel: NSVisualEffectView {
    let title = NSTextField(labelWithString: "")
    let grid = NSGridView()

    override init(frame: NSRect) {
        super.init(frame: frame)
        material = .popover
        blendingMode = .withinWindow
        state = .active
        wantsLayer = true
        layer?.cornerRadius = 8
        translatesAutoresizingMaskIntoConstraints = false
        isHidden = true

        title.font = .systemFont(ofSize: 11, weight: .semibold)
        title.textColor = .secondaryLabelColor
        grid.rowSpacing = 2
        grid.columnSpacing = 8
        let stack = NSStackView(views: [title, grid])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -10),
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("코드에서만 만든다")
    }

    var shownHints: [KeyHint] = []

    func show(_ text: String, _ hints: [KeyHint]) {
        title.stringValue = text
        shownHints = hints
        // removeRow는 줄만 빼고 칸의 글자는 화면에 남기므로, 글자를 먼저 떼어 낸다. 그러지 않으면 앞 안내의 글자가 겹쳐 보인다.
        grid.subviews.forEach { $0.removeFromSuperview() }
        while grid.numberOfRows > 0 { grid.removeRow(at: 0) }

        // 세 칸씩 나란히 둔다.
        let columns = 3
        for start in stride(from: 0, to: hints.count, by: columns) {
            var cells: [NSView] = []
            for hint in hints[start..<min(start + columns, hints.count)] {
                let keys = NSTextField(labelWithString: hint.keys)
                keys.font = .monospacedSystemFont(ofSize: 12, weight: .semibold)
                let label = NSTextField(labelWithString: hint.label)
                label.font = .systemFont(ofSize: 12)
                label.textColor = .secondaryLabelColor
                cells += [keys, label]
            }
            grid.addRow(with: cells)
        }
    }
}
