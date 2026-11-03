import AppKit
import Carbon.HIToolbox
import MdPadCore

// Vim 모드가 앱에 부탁하는 일과, Vim의 : / ? 명령 줄.
extension AppDelegate: VimHost, DisplayLines, NSTextFieldDelegate {
    var isDirty: Bool { window.isDocumentEdited }

    func closeWindow(discardChanges: Bool) {
        if discardChanges { window.isDocumentEdited = false }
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
        notice("파일 사이드바는 아직 Mac 앱에 없습니다.")
    }

    func focusSidebar() -> Bool {
        false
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
        default: notice("아직 Mac 앱에 없는 기능입니다.")
        }
    }

    func followLink(_ target: String) -> String? {
        linkProblem(target)
    }

    // :e 경로. 상대 경로는 지금 문서 기준이고, 없는 파일이면 그 이름의 새 문서를 연다.
    func openPath(_ path: String) -> String? {
        let expanded = (path as NSString).expandingTildeInPath
        let base = self.path?.deletingLastPathComponent() ?? FileManager.default.homeDirectoryForCurrentUser
        let url = expanded.hasPrefix("/") ? URL(fileURLWithPath: expanded) : base.appendingPathComponent(expanded)
        if url.standardizedFileURL == self.path?.standardizedFileURL { return nil }
        guard confirmDiscard() else { return "열지 않았습니다." }

        if FileManager.default.fileExists(atPath: url.path) {
            open(url)
        } else {
            self.path = url
            load("")
            updateTitle()
        }
        return nil
    }

    func switchTo(_ document: DocumentState) {
        editor.switchTo(document)
        view.vim?.afterDocumentSwitch()
    }

    func pick(_ title: String, _ items: [PickerItem], _ accept: @escaping (PickerItem) -> Void) {
        picker.open(title, items: items) { item, _ in
            if let item { accept(item) }
        }
    }

    func saveAll() -> Bool {
        save()
    }

    func closeAll(discardChanges: Bool) -> String? {
        if !discardChanges && window.isDocumentEdited { return "저장하지 않은 변경이 있습니다. 저장은 :wa, 버리고 닫기는 :qa!" }
        closeWindow(discardChanges: discardChanges)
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

    // MARK: 명령 줄

    func openCommandLine(_ prompt: Character) {
        commandPrompt = prompt
        commandField.placeholderString = nil
        commandLabel.stringValue = String(prompt)
        commandField.stringValue = ""
        commandRow.isHidden = false
        status.isHidden = true
        window.makeFirstResponder(commandField)
    }

    func closeCommandLine() {
        commandRow.isHidden = true
        status.isHidden = false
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
