import AppKit
import MdPadCore

// 쓴 글을 다시 읽을 때 쓰는 명령: 걸린 곳에 메모 붙이기(ReadingNotes), 단어를 설정 노트에서 찾기(SettingTerms).
// Windows의 MainWindow.Reading.cs와 같다.
extension AppDelegate {
    func refreshReadingMarks() {
        for pane in panes { pane.loadReadingMarks() }
        refreshCompare()
        refreshRules()
    }

    // 읽기 메모를 쓸 수 있는 문서의 경로. 쓸 수 없으면 까닭을 알리고 nil.
    func readingSource() -> String? {
        if current.isImage { return nil }
        guard let source = current.path?.path else {
            notice("문서를 저장해야 읽기 메모를 남길 수 있습니다.")
            return nil
        }
        if ReadingNotes.isNotesFile(source) {
            notice("읽기 메모 노트입니다. 읽는 글에서 쓰세요.")
            return nil
        }
        return source
    }

    // 고른 글이나 커서가 있는 문장에 메모를 붙인다.
    @objc func addReadingNote() {
        guard let source = readingSource() else { return }
        let quote = ReadingNotes.quoteAt(editor.text, start: editor.selectionStart, length: editor.selectionLength)
        let sourceText = current.text
        let title = quote.isEmpty ? "읽기 메모 · 글 전체" : "읽기 메모 · \(AppDelegate.shorten(quote))"
        picker.open(title) { [unowned self] _, typed in
            if !typed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                saveReadingNote(source: source, sourceText: sourceText, quote: quote, comment: typed)
            }
        }
        picker.isPrompt = true
    }

    func saveReadingNote(source: String, sourceText: String, quote: String, comment: String) {
        let notePath = ReadingNotes.pathFor(source)
        let noteURL = URL(fileURLWithPath: notePath)
        let open = findDocument(noteURL)
        if open?.isDirty == true {
            notice("\(open!.name)을 고치는 중이라 메모를 더하지 않았습니다. 먼저 저장하세요.")
            return
        }

        let existing: String
        if FileManager.default.fileExists(atPath: notePath) {
            guard let text = TextFile.read(noteURL) else {
                notice("\((notePath as NSString).lastPathComponent)이 UTF-8 글이 아니라 메모를 더하지 않았습니다.")
                return
            }
            existing = text
        } else {
            existing = ""
        }

        let updated = ReadingNotes.add(existing: existing, source: source, sourceText: sourceText as NSString, quote: quote, comment: comment)
        do {
            try updated.write(toFile: notePath, atomically: true, encoding: .utf8)
        } catch {
            show("읽기 메모를 저장할 수 없습니다.\n\(error.localizedDescription)")
            return
        }

        pushLater(notePath)
        if let open { _ = reloadChanged { $0 === open } }
        refreshReadingMarks()
        refreshSidebarFiles()
        notice("\((notePath as NSString).lastPathComponent)에 메모를 남겼습니다.")
    }

    // 남은 메모를 모아 보고, 고르면 메모가 붙은 자리로 간다. 자리가 없는 메모는 메모 노트를 연다.
    @objc func pickReadingNote() {
        guard let source = readingSource() else { return }
        let found = ReadingNotes.locate(ReadingNotes.read(for: source), in: current.text as NSString)
        if found.isEmpty {
            notice("이 글에 남은 읽기 메모가 없습니다.")
            return
        }
        let items = found.map { item -> PickerItem in
            let detail = item.start >= 0
                ? AppDelegate.shorten(item.note.quote)
                : (item.note.quote.isEmpty ? "글 전체" : "인용한 글이 바뀜")
            return PickerItem(AppDelegate.shorten(item.note.comment), detail, item.start)
        }
        picker.open("읽기 메모", items: items) { [unowned self] item, _ in
            guard let item else { return }
            guard let start = item.value as? Int, start >= 0 else {
                _ = goToFile(URL(fileURLWithPath: ReadingNotes.pathFor(source)))
                return
            }
            editor.widen()
            goTo(start)
        }
    }

    // 고른 글이나 커서의 단어를 설정 노트에서 찾는다. 목록에 설명까지 보이고, 고르면 그 항목으로 간다.
    @objc func pickSetting() {
        if current.isImage { return }
        guard let source = current.path?.path else {
            notice("저장한 문서에서 쓸 수 있습니다.")
            return
        }
        let selected = editor.selectedText.trimmingCharacters(in: .whitespacesAndNewlines)
        let word = !selected.isEmpty && !selected.contains("\n") ? selected : SettingTerms.wordAt(editor.text, editor.selectionStart)
        if word.isEmpty {
            notice("찾을 단어에 커서를 두세요.")
            return
        }

        let notes = NotesFolder.current.path
        picker.open("설정에서 찾기: \(word)") { [unowned self] item, _ in
            _ = goToHit(item)
        }
        picker.load { cancellation in
            let terms = try SettingTerms.find(source: source, notesRoot: notes, word: word, cancellation: cancellation)
            if terms.isEmpty {
                return [PickerItem("'\(word)'에 맞는 설정이 없습니다.", "이름에 설정·세계관·용어·인물이 든 노트에서 찾습니다", nil)]
            }
            return terms.map { term in
                let label = AppDelegate.shorten(term.body.isEmpty ? term.term : "\(term.term) — \(term.body)")
                let detail = term.hit.path.deletingPathExtension().lastPathComponent.precomposedStringWithCanonicalMapping
                return PickerItem(label, detail, term.hit, words: term.heading)
            }
        }
    }
}
