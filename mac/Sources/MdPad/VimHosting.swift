import AppKit
import Carbon.HIToolbox
import MdPadCore

// Vim 모드가 앱에 부탁하는 일과, Vim의 : / ? 명령 줄.
extension AppDelegate: VimHost, DisplayLines, NSTextFieldDelegate {
    var isDirty: Bool { current.isDirty }

    // :q는 지금 문서를 닫고, 마지막 문서면 창을 닫는다.
    // 칸을 나누었으면 지금 칸만 닫는다. 문서는 문서 목록에 남는다.
    var isSplit: Bool { panes.count > 1 }

    func closeWindow(discardChanges: Bool) {
        if closePane() { return }
        if documents.items.count > 1 {
            removeDocument(current)
            return
        }
        if discardChanges { current.savedText = current.text }
        window.performClose(nil)
    }

    func readClipboard() -> String? {
        NSPasteboard.general.string(forType: .string)
    }

    func writeClipboard(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    func toggleSidebar() {
        toggleSidebarPane()
    }

    func focusSidebar() -> Bool {
        if !isSidebarOpen { return false }
        window.makeFirstResponder(sidebarPane.table)
        return true
    }

    func run(_ command: HostCommand) {
        switch command {
        case .findReplace: findBar.open(replace: true)
        case .newDocument: newDocument()
        case .saveAs: saveDocumentAs()
        case .findFile: pickFile()
        case .recentFiles: pickRecentFile()
        case .searchFolder: pickFolderSearch()
        case .headings: pickHeading()
        case .searchLines: pickLine()
        case .insertLink: insertLink()
        case .insertTemplate: insertTemplate()
        case .extractNote: extractNote()
        case .backlinks: pickBacklink()
        case .openCheckboxes: pickOpenCheckbox()
        case .addReadingNote: addReadingNote()
        case .pickReadingNote: pickReadingNote()
        case .findSetting: pickSetting()
        case .saveVersion: saveVersion()
        case .compareVersion: compareVersion()
        case .toggleRules: toggleRules()
        case .documents: pickDocument()
        case .otherDocument: goToOtherDocument()
        case .nextDocument: cycleDocument(1)
        case .previousDocument: cycleDocument(-1)
        case .closeDocument: closeDocument(current)
        case .discardDocument: removeDocument(current)
        case .closeOtherDocuments: closeOtherDocuments()
        case .closeAllDocuments: closeAllDocuments()
        case .openNotesFolder: openNotesFolder()
        case .openTodayNote: openTodayNote()
        case .newNote: newNote()
        case .keySearch: openKeySearch()
        case .toggleZen: toggleZen(fullscreen: false)
        case .toggleZenFullscreen: toggleZen(fullscreen: true)
        case .toggleLineNumbers: toggleLineNumbers()
        case .toggleRelativeLineNumbers: toggleRelativeLineNumbers()
        case .toggleHeadingSize: toggleHeadingSize()
        case .toggleHideMarkup: toggleHideMarkup()
        case .toggleImages: toggleImages()
        case .pickTheme: pickTheme()
        case .quit: window.performClose(nil)
        }
    }

    func followLink(_ target: String) -> String? {
        linkProblem(target)
    }

    // :e 경로와 링크. 상대 경로는 지금 문서 기준이고, 없는 파일이면 그 이름의 새 문서를 연다.
    func openPath(_ path: String) -> String? {
        view.vim?.recordJump()
        let expanded = (path as NSString).expandingTildeInPath
        // 제목 없는 글에서 연 상대 경로는 글 폴더 기준이다.
        let base = self.path?.deletingLastPathComponent() ?? NotesFolder.ensure()
        return openOrCreate(expanded.hasPrefix("/") ? URL(fileURLWithPath: expanded) : base.appendingPathComponent(expanded))
    }

    func switchTo(_ document: DocumentState) {
        if let found = documents.items.first(where: { $0.state === document }) { showDocument(found) }
    }

    func pick(_ title: String, _ items: [PickerItem], _ accept: @escaping (PickerItem) -> Void) {
        picker.open(title, items: items) { item, _ in
            if let item { accept(item) }
        }
    }

    func saveAll() -> Bool {
        let shown = current!
        for document in documents.items where document.isDirty {
            if !save(document) { return false }
        }
        showDocument(shown)
        return true
    }

    func closeAll(discardChanges: Bool) -> String? {
        let dirty = documents.items.filter(\.isDirty)
        if !dirty.isEmpty && !discardChanges {
            return "저장하지 않은 문서가 있습니다: \(dirty.map(\.name).joined(separator: ", ")). 저장은 :wa, 버리고 닫기는 :qa!"
        }
        for document in dirty { document.savedText = document.text }
        window.performClose(nil)
        return nil
    }

    // MARK: 화면 줄

    func viewLines() -> Int {
        let lineHeight = layout.defaultLineHeight(for: view.font ?? AppDelegate.writingFont(fontSize)) * 1.2
        return Int((view.enclosingScrollView?.contentView.bounds.height ?? 0) / max(lineHeight, 1))
    }

    // 줄바꿈된 긴 문장도 화면에 보이는 줄 단위로 움직인다.
    func moveDisplayLines(_ index: Int, _ delta: Int) -> Int {
        guard let container = view.textContainer, layout.numberOfGlyphs > 0 else { return index }
        let glyph = layout.glyphIndexForCharacter(at: min(index, max(layout.numberOfGlyphs - 1, 0)))
        var rect = layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        let x = layout.location(forGlyphAt: glyph).x + rect.minX
        for _ in 0..<abs(delta) {
            let point = NSPoint(x: rect.midX, y: delta > 0 ? rect.maxY + 1 : rect.minY - 1)
            if point.y < 0 || point.y > layout.usedRect(for: container).maxY { break }
            let next = layout.glyphIndex(for: point, in: container)
            let nextRect = layout.lineFragmentRect(forGlyphAt: next, effectiveRange: nil)
            if nextRect == rect { break }
            rect = nextRect
        }
        let target = layout.glyphIndex(for: NSPoint(x: x, y: rect.midY), in: container)
        return layout.characterIndexForGlyph(at: target)
    }

    func scrollIntoView(_ index: Int) {
        view.scrollRangeToVisible(NSRange(location: min(index, view.string.utf16.count), length: 0))
    }

    // 줄바꿈된 줄은 그 줄 전체를 맞춘다. NSTextView는 마지막 줄 아래로 굴리지 않으므로 문서 끝에서는 거기까지만 간다.
    // 커서는 그대로이므로 미리보기를 따로 따라가게 한다.
    func scrollLine(_ index: Int, to place: Double) {
        guard let scroll = view.enclosingScrollView, let container = view.textContainer else { return }
        layout.ensureLayout(for: container)
        let text = view.string as NSString
        let line = text.lineRange(for: NSRange(location: min(index, text.length), length: 0))
        let glyphs = layout.glyphRange(forCharacterRange: line, actualCharacterRange: nil)
        let first = glyphs.length > 0 ? layout.lineFragmentRect(forGlyphAt: glyphs.location, effectiveRange: nil) : layout.extraLineFragmentRect
        let last = glyphs.length > 0 ? layout.lineFragmentRect(forGlyphAt: NSMaxRange(glyphs) - 1, effectiveRange: nil) : first

        let visible = scroll.contentView.bounds.height
        let top = first.minY + view.textContainerOrigin.y
        let y = top - place * (visible - (last.maxY - first.minY))
        let limit = max(0, view.scrollableHeight - visible)
        scroll.contentView.scroll(to: NSPoint(x: scroll.contentView.bounds.minX, y: min(max(0, y), limit)))
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    // MARK: 명령 줄

    func openCommandLine(_ prompt: Character) {
        commandPrompt = prompt
        commandField.placeholderString = nil
        commandLabel.stringValue = String(prompt)
        commandField.stringValue = ""
        commandRow.isHidden = false
        status.isHidden = true
        fileLabel.isHidden = true
        window.makeFirstResponder(commandField)
    }

    // : 명령은 한글 입력 상태여도 영문으로 받는다. 입력기에 넘기지 않고 눌린 키의 영문 글자를 넣으므로 :ㅈ이 아니라 :w가 된다.
    // / 와 ? 찾기는 한글을 찾을 수 있게 입력기를 그대로 쓴다.
    func handleCommandLineKey(_ event: NSEvent) -> Bool {
        guard !commandRow.isHidden, commandPrompt == ":",
              let editor = commandField.currentEditor() as? NSTextView, window.firstResponder === editor,
              event.modifierFlags.intersection([.command, .control, .option]).isEmpty,
              !PhysicalKeys.isControlKey(event.keyCode),
              let c = PhysicalKeys.translate(event.keyCode, shift: event.modifierFlags.contains(.shift))
        else { return false }

        // 바꾸기 글(:s/옛/새/)처럼 한글이 섞여 조합 중인 글자가 있으면 먼저 확정한다.
        if editor.hasMarkedText() { editor.unmarkText() }
        editor.insertText(String(c), replacementRange: editor.selectedRange())
        return true
    }

    func closeCommandLine() {
        commandRow.isHidden = true
        status.isHidden = false
        fileLabel.isHidden = false
        window.makeFirstResponder(view)
    }

    func cancelCommandLine() {
        closeCommandLine()
        if commandPrompt != ":" { view.vim?.restoreSearch() }
    }

    // / 입력 중에는 입력하는 대로 찾은 곳을 표시한다.
    func controlTextDidChange(_ notification: Notification) {
        guard (notification.object as? NSTextField) === commandField, commandPrompt != ":" else { return }
        view.vim?.previewSearch(commandField.stringValue, forward: commandPrompt == "/")
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard control === commandField else { return false }
        switch selector {
        case #selector(NSResponder.insertNewline(_:)):
            let input = commandField.stringValue
            closeCommandLine()
            view.vim?.executeCommandLine(commandPrompt, input)
        case #selector(NSResponder.cancelOperation(_:)):
            cancelCommandLine()
        case #selector(NSResponder.deleteBackward(_:)) where commandField.stringValue.isEmpty:
            cancelCommandLine()
        default:
            return false
        }
        return true
    }
}
