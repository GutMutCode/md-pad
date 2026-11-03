import AppKit
import Carbon.HIToolbox
import MdPadCore

// 찾아 바꾸기 막대. 편집기 오른쪽 위에 열린다. 글을 고른 채로 열면 그 글을 찾는다.
// Return은 다음, Shift+Return은 이전, 바꿀 글 칸의 Return은 바꾼 뒤 다음, Option+A는 모두 바꾸기, Esc는 닫기다.
final class FindBar: NSVisualEffectView, NSTextFieldDelegate {
    let findField = NSTextField()
    let replaceField = NSTextField()
    let count = NSTextField(labelWithString: "")
    let replaceRow = NSStackView()
    unowned let app: AppDelegate
    var current = -1
    var origin = 0
    var keyMonitor: Any?

    init(_ app: AppDelegate) {
        self.app = app
        super.init(frame: .zero)
        material = .popover
        blendingMode = .withinWindow
        state = .active
        wantsLayer = true
        layer?.cornerRadius = 8
        translatesAutoresizingMaskIntoConstraints = false
        isHidden = true

        for (field, placeholder) in [(findField, "찾을 글"), (replaceField, "바꿀 글")] {
            field.placeholderString = placeholder
            field.delegate = self
            field.lineBreakMode = .byClipping
            field.usesSingleLineMode = true
        }
        count.textColor = .secondaryLabelColor
        count.font = .systemFont(ofSize: 11)
        count.setContentCompressionResistancePriority(.required, for: .horizontal)

        let replaceOne = NSButton(title: "바꾸기", target: self, action: #selector(replaceOneClicked))
        let replaceAll = NSButton(title: "모두", target: self, action: #selector(replaceAllClicked))
        replaceAll.toolTip = "모두 바꾸기 (Option+A)"
        for button in [replaceOne, replaceAll] { button.controlSize = .small; button.bezelStyle = .rounded }

        let findRow = NSStackView(views: [findField, count])
        replaceRow.setViews([replaceField, replaceOne, replaceAll], in: .leading)
        let rows = NSStackView(views: [findRow, replaceRow])
        rows.orientation = .vertical
        rows.alignment = .leading
        rows.spacing = 6
        rows.translatesAutoresizingMaskIntoConstraints = false
        addSubview(rows)
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 320),
            rows.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            rows.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
            rows.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            rows.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            findField.widthAnchor.constraint(equalToConstant: 230),
            replaceField.widthAnchor.constraint(equalTo: findField.widthAnchor, constant: -84),
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("코드에서만 만든다")
    }

    var editor: EditorBuffer { app.editor }
    var isOpen: Bool { !isHidden }
    var query: String { findField.stringValue }

    func open(replace: Bool) {
        let selected = (editor.text as NSString).substring(with: NSRange(location: editor.selectionStart, length: editor.selectionLength))
        origin = editor.selectionStart
        current = -1
        replaceRow.isHidden = !replace
        isHidden = false
        if !selected.isEmpty && !selected.contains("\n") { findField.stringValue = selected }
        window?.makeFirstResponder(findField)
        findField.currentEditor()?.selectAll(nil)
        update(jumpFromOrigin: true)

        // Option+A는 특수 문자가 되므로 물리 키로 먼저 받는다.
        if keyMonitor == nil {
            keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, self.isOpen,
                      event.modifierFlags.intersection([.option, .command, .control, .shift]) == .option,
                      event.keyCode == UInt16(kVK_ANSI_A),
                      self.window?.firstResponder === self.findField.currentEditor() || self.window?.firstResponder === self.replaceField.currentEditor()
                else { return event }
                self.replaceAll()
                return nil
            }
        }
    }

    func close() {
        isHidden = true
        current = -1
        editor.highlight(nil)
        app.view.vim?.useSearch(query)
        window?.makeFirstResponder(app.view)
    }

    func goTo(_ index: Int) {
        current = index
        editor.folds.reveal(index)
        editor.select(index)
        app.view.vim?.afterExternalEdit(enterInsert: false)
    }

    func update(jumpFromOrigin: Bool) {
        let matches = TextSearch.findAll(editor.text, query)
        if jumpFromOrigin {
            if let target = matches.first(where: { $0 >= origin }) ?? matches.first { goTo(target) } else { current = -1 }
        }

        editor.highlight(query, current: current)
        let position = matches.firstIndex(of: current)
        count.stringValue = query.isEmpty ? ""
            : matches.isEmpty ? "없음"
            : position.map { "\($0 + 1)/\(matches.count)" } ?? "\(matches.count)개"
    }

    func step(forward: Bool) {
        let from = current >= 0 ? current : editor.selectionStart
        let found = TextSearch.next(editor.text, query, from: from, forward: forward).index
        if found >= 0 { goTo(found) }
        update(jumpFromOrigin: false)
    }

    func replaceOne() {
        if query.isEmpty { return }
        guard TextSearch.findAll(editor.text, query).contains(current) else {
            step(forward: true)
            return
        }

        let at = current
        let replacement = replaceField.stringValue
        editor.replace(at, (query as NSString).length, replacement)

        // 바꾼 글 뒤에서 다음 곳을 찾는다.
        let found = TextSearch.next(editor.text, query, from: at + (replacement as NSString).length - 1, forward: true).index
        current = found
        if found >= 0 { goTo(found) }
        update(jumpFromOrigin: false)
    }

    func replaceAll() {
        let matches = TextSearch.findAll(editor.text, query)
        if matches.isEmpty { return }

        // 실행 취소 한 번으로 되돌아오도록 한 묶음으로 바꾼다.
        let replacement = replaceField.stringValue
        let length = (query as NSString).length
        editor.beginChange()
        for at in matches.reversed() { editor.replace(at, length, replacement) }
        editor.endChange()

        current = -1
        app.view.vim?.afterExternalEdit(enterInsert: false)
        update(jumpFromOrigin: false)
        count.stringValue = "\(matches.count)곳 바꿈"
    }

    @objc func replaceOneClicked() {
        replaceOne()
        window?.makeFirstResponder(replaceField)
    }

    @objc func replaceAllClicked() {
        replaceAll()
        window?.makeFirstResponder(replaceField)
    }

    func controlTextDidChange(_ notification: Notification) {
        if (notification.object as? NSTextField) === findField { update(jumpFromOrigin: true) }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.cancelOperation(_:)):
            close()
        case #selector(NSResponder.insertNewline(_:)):
            // 찾을 글에서 Return은 다음으로 가고, 바꿀 글에서는 바꾼 뒤 다음으로 간다.
            if NSApp.currentEvent?.modifierFlags.contains(.shift) == true { step(forward: false) }
            else if control === replaceField { replaceOne() }
            else { step(forward: true) }
        default:
            return false
        }
        return true
    }
}
