import AppKit
import Carbon.HIToolbox
import MdPadCore

// 입력하는 대로 후보를 줄이는 찾기 창. 편집기 칸 위에 열린다.
// ↓ ↑, Ctrl+J Ctrl+K, Ctrl+N Ctrl+P는 다음·이전 후보, PageDown PageUp은 10칸, Return은 고르기, Esc는 닫기다.
final class PickerPanel: NSVisualEffectView, NSTextFieldDelegate, NSTableViewDataSource, NSTableViewDelegate {
    let title = NSTextField(labelWithString: "")
    let input = NSTextField()
    let count = NSTextField(labelWithString: "")
    let table = NSTableView()
    let model = PickerModel()
    var accept: ((PickerItem?, String) -> Void)?
    var search: ((String, Cancellation) throws -> [PickerItem])?
    var work: Cancellation?
    var searchTimer: Timer?
    var returnTo: NSResponder?
    var onClose: (() -> Void)?
    // 고른 줄이 바뀔 때. 테마처럼 고르는 동안 바로 보여 주는 목록이 쓴다. 닫으면 둘 다 지운다.
    var onSelect: ((PickerItem?) -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        material = .popover
        blendingMode = .withinWindow
        state = .active
        wantsLayer = true
        layer?.cornerRadius = 10
        translatesAutoresizingMaskIntoConstraints = false
        isHidden = true

        title.font = .systemFont(ofSize: 11, weight: .semibold)
        title.textColor = .secondaryLabelColor
        title.lineBreakMode = .byTruncatingMiddle
        // 찾기 창의 폭은 글 칸을 따른다. 제목이 버티면 숨긴 뒤에도 글 칸을 마지막 제목의 폭보다 좁힐 수 없으므로 제목을 줄인다.
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        count.font = .systemFont(ofSize: 11)
        count.textColor = .secondaryLabelColor
        input.font = .systemFont(ofSize: 15)
        input.delegate = self
        input.focusRingType = .none

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("item"))
        table.addTableColumn(column)
        table.headerView = nil
        table.rowHeight = 22
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(clicked)
        table.style = .plain
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        table.backgroundColor = .clear

        let header = NSStackView(views: [title, count])
        let stack = NSStackView(views: [header, input, scroll])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            header.widthAnchor.constraint(equalTo: stack.widthAnchor),
            input.widthAnchor.constraint(equalTo: stack.widthAnchor),
            scroll.widthAnchor.constraint(equalTo: stack.widthAnchor),
            scroll.heightAnchor.constraint(equalToConstant: 320),
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("코드에서만 만든다")
    }

    var isOpen: Bool { !isHidden }

    // 찾기 창을 연다. 입력마다 후보를 새로 만들어야 하면 search를 준다. accept는 고른 후보와 입력한 글을 받는다.
    func open(_ title: String, items: [PickerItem] = [], search: ((String, Cancellation) throws -> [PickerItem])? = nil, accept: @escaping (PickerItem?, String) -> Void) {
        cancelWork()
        isPrompt = false
        returnTo = window?.firstResponder
        self.title.stringValue = title
        self.accept = accept
        self.search = search
        input.stringValue = ""
        model.setQuery("")
        model.setItems(items)
        showResults()
        isHidden = false
        window?.makeFirstResponder(input)
    }

    // 파일 목록처럼 오래 걸리는 후보는 창을 먼저 띄우고 뒤에서 읽는다. 그 사이 입력한 글은 목록이 오면 바로 적용된다.
    func load(_ make: @escaping (Cancellation) throws -> [PickerItem]) {
        let cancellation = Cancellation()
        work = cancellation
        count.stringValue = "읽는 중…"
        DispatchQueue.global(qos: .userInitiated).async {
            let items = try? make(cancellation)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.work === cancellation, let items else { return }
                self.model.setItems(items)
                self.showResults()
            }
        }
    }

    // 포커스가 찾기 창 안(입력칸이나 후보 목록)에 있는가. 입력칸의 글은 창이 함께 쓰는 field editor가 받는다.
    func holds(_ responder: NSResponder?) -> Bool {
        if let view = responder as? NSView, view.isDescendant(of: self) { return true }
        if let editor = responder as? NSTextView, editor.isFieldEditor, (editor.delegate as? NSTextField) === input { return true }
        return false
    }

    func hide() {
        cancelWork()
        searchTimer?.invalidate()
        accept = nil
        search = nil
        isHidden = true
        let closed = onClose
        onClose = nil
        onSelect = nil
        closed?()
    }

    func close() {
        let back = returnTo
        hide()
        if let back, window?.makeFirstResponder(back) == true { return }
    }

    // 마지막으로 고를 때 Shift를 누르고 있었는가. 템플릿 넣기가 넣을 자리를 가르는 데 쓴다.
    private(set) var acceptedWithShift = false

    // shift를 주지 않으면 지금 누른 키나 클릭에서 읽는다.
    func acceptSelected(shift: Bool? = nil) {
        let accept = self.accept
        let item = model.selectedItem
        let typed = input.stringValue
        acceptedWithShift = shift ?? (NSApp.currentEvent?.modifierFlags.contains(.shift) ?? false)
        close()
        accept?(item, typed)
    }

    func cancelWork() {
        work?.cancel()
        work = nil
    }

    // 입력만 받는 창(제목으로 새 노트). 후보가 없으므로 개수를 쓰지 않는다.
    var isPrompt = false {
        didSet { if isPrompt { count.stringValue = "" } }
    }

    func showResults() {
        table.reloadData()
        syncSelection()
        count.stringValue = isPrompt ? "" : model.matchCount > model.results.count ? "\(model.results.count)/\(model.matchCount)개"
            : model.matchCount > 0 ? "\(model.matchCount)개" : "없음"
    }

    func syncSelection() {
        guard !model.results.isEmpty else { return }
        table.selectRowIndexes(IndexSet(integer: model.selected), byExtendingSelection: false)
        table.scrollRowToVisible(model.selected)
        onSelect?(model.selectedItem)
    }

    func select(_ index: Int) {
        model.select(index)
        syncSelection()
    }

    func controlTextDidChange(_ notification: Notification) {
        guard let search else {
            model.setQuery(input.stringValue)
            showResults()
            return
        }

        // 폴더 검색은 파일을 읽으므로 입력이 멈춘 뒤에 찾는다.
        searchTimer?.invalidate()
        searchTimer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: false) { [weak self] _ in
            guard let self else { return }
            self.cancelWork()
            let cancellation = Cancellation()
            self.work = cancellation
            let query = self.input.stringValue
            self.count.stringValue = "찾는 중…"
            DispatchQueue.global(qos: .userInitiated).async {
                let items = try? search(query, cancellation)
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.work === cancellation, let items else { return }
                    self.model.setFilteredItems(items)
                    self.showResults()
                }
            }
        }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.moveDown(_:)): move(1)
        case #selector(NSResponder.moveUp(_:)): move(-1)
        case #selector(NSResponder.pageDown(_:)), #selector(NSResponder.scrollPageDown(_:)): move(10)
        case #selector(NSResponder.pageUp(_:)), #selector(NSResponder.scrollPageUp(_:)): move(-10)
        case #selector(NSResponder.insertNewline(_:)): acceptSelected()
        case #selector(NSResponder.cancelOperation(_:)): close()
        default: return false
        }
        return true
    }

    // Ctrl+J Ctrl+K Ctrl+N Ctrl+P. 입력칸의 Ctrl 조합은 문서 편집 명령이 되므로 먼저 받는다.
    func handleControlKey(_ event: NSEvent) -> Bool {
        guard isOpen, event.modifierFlags.intersection([.control, .command, .option, .shift]) == .control else { return false }
        switch Int(event.keyCode) {
        case kVK_ANSI_J, kVK_ANSI_N: move(1)
        case kVK_ANSI_K, kVK_ANSI_P: move(-1)
        default: return false
        }
        return true
    }

    func move(_ delta: Int) {
        model.move(delta)
        syncSelection()
    }

    @objc func clicked() {
        guard table.clickedRow >= 0 else { return }
        model.select(table.clickedRow)
        acceptSelected()
    }

    func numberOfRows(in tableView: NSTableView) -> Int {
        model.results.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let item = model.results[row]
        let label = NSTextField(labelWithString: item.label)
        label.font = AppDelegate.writingFont(13)
        label.lineBreakMode = .byTruncatingTail
        let detail = NSTextField(labelWithString: item.detail)
        detail.font = .systemFont(ofSize: 11)
        detail.textColor = .secondaryLabelColor
        detail.lineBreakMode = .byTruncatingHead
        detail.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let row = NSStackView(views: [label, detail])
        row.spacing = 8
        return row
    }
}
