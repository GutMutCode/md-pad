import AppKit
import MdPadCore

// 노트 사이를 잇는 명령: 구역을 새 노트로 빼기, 이 노트를 가리키는 노트, 빈 체크박스 모아 보기.
// Windows의 MainWindow.Notes.cs와 같다.
extension AppDelegate {
    // 커서가 있는 구역을 새 노트로 옮기고 원래 자리에 링크를 남긴다. 제목은 구역의 제목에서 시작해 고칠 수 있다.
    @objc func extractNote() {
        if current.isImage { return }
        guard let source = current.path else {
            notice("문서를 저장해야 구역을 새 노트로 뺄 수 있습니다.")
            return
        }
        guard let section = NoteLinks.sectionAt(editor.text, editor.selectionStart) else {
            notice("제목 아래에서 쓸 수 있습니다.")
            return
        }

        let document = current!
        let before = editor.text as String
        picker.open("구역을 새 노트로 빼기 · 새 노트 제목(하위 폴더는 폴더/제목)") { [unowned self] _, typed in
            // 묻는 동안 파일이 밖에서 바뀌어 다시 읽었으면 엉뚱한 곳을 옮길 수 있다.
            guard current === document, (editor.text as String) == before else {
                notice("그 사이 글이 바뀌어 옮기지 않았습니다. 다시 해 보세요.")
                return
            }
            guard let note = NotesFolder.newNote(source.deletingLastPathComponent().path, typed) else {
                if !typed.trimmingCharacters(in: .whitespaces).isEmpty { notice("파일 이름으로 쓸 수 있는 글자가 없습니다.") }
                return
            }
            moveSection(document: document, source: source.path, section: section, notePath: note.path, title: note.title)
        }
        picker.isPrompt = true
        // /는 하위 폴더를 뜻하므로 제목에 있던 것은 뺀다.
        picker.input.stringValue = section.title.replacingOccurrences(of: "/", with: " ").replacingOccurrences(of: "\\", with: " ")
        picker.input.currentEditor()?.selectAll(nil)
    }

    // 새 노트를 먼저 파일로 쓴 뒤에 원래 글에서 지운다. 쓰지 못하면 원래 글은 그대로다.
    func moveSection(document: OpenDocument, source: String, section: NoteSection, notePath: String, title: String) {
        let noteURL = URL(fileURLWithPath: notePath)
        if FileManager.default.fileExists(atPath: notePath) || findDocument(noteURL) != nil {
            notice("같은 이름의 노트가 있어 옮기지 않았습니다: \((notePath as NSString).lastPathComponent)")
            return
        }

        let note = NoteLinks.extract(editor.text, section: section, sourcePath: source, notePath: notePath, title: title, newline: editor.newline)
        do {
            try FileManager.default.createDirectory(atPath: (notePath as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            try Data(note.noteText.utf8).write(to: noteURL, options: .withoutOverwriting)
        } catch {
            show("새 노트를 만들 수 없어 옮기지 않았습니다.\n\(error.localizedDescription)")
            return
        }
        pushLater(notePath)

        // 저장하지 않은 다른 변경이 있었으면 저장은 사용자에게 맡긴다.
        let wasSaved = !document.isDirty
        externalEdit {
            editor.replace(note.start, note.length, note.replacement)
            let bracket = (note.replacement as NSString).range(of: "[").location
            editor.select(note.start + (bracket == NSNotFound ? 0 : bracket))
        }
        view.vim?.afterExternalEdit(enterInsert: false)
        let saved = wasSaved && save(document)

        refreshSidebarFiles()
        if goToFile(noteURL) {
            notice(saved ? "구역을 새 노트로 옮겼습니다." : "구역을 새 노트로 옮겼습니다. \(document.name)은 아직 저장하지 않았습니다.")
        }
    }

    @objc func pickBacklink() {
        guard let target = current.path?.path else {
            notice("저장한 문서에서 쓸 수 있습니다.")
            return
        }
        let root = searchRoot()
        picker.open("이 노트를 가리키는 노트: \((target as NSString).lastPathComponent)") { [unowned self] item, _ in
            _ = goToHit(item)
        }
        picker.load { cancellation in
            try NoteLinks.backlinks(root: root.path, target: target, cancellation: cancellation).map { hit in
                PickerItem("\(AppDelegate.relative(hit.path, to: root)):\(hit.line + 1)  \(AppDelegate.shorten(hit.text))", "", hit)
            }
        }
    }

    @objc func pickOpenCheckbox() {
        let root = searchRoot()
        let notes = NotesFolder.current.path
        picker.open("빈 체크박스(답하지 않은 질문, 할 일): \(root.path)") { [unowned self] item, _ in
            _ = goToHit(item)
        }
        picker.load { cancellation in
            try NoteLinks.openCheckboxes(root: root.path, notesRoot: notes, cancellation: cancellation).map { found in
                PickerItem(AppDelegate.shorten(found.hit.text), AppDelegate.relative(found.hit.path, to: root), found.hit, words: found.heading)
            }
        }
    }

    // 찾은 곳의 파일을 열고 그 자리로 간다.
    @discardableResult
    func goToHit(_ item: PickerItem?) -> Bool {
        guard let hit = item?.value as? SearchHit, goToFile(hit.path) else { return false }
        editor.widen()
        let spans = Outline.lineSpans(editor.text)
        let span = spans[min(hit.line, spans.count - 1)]
        goTo(min(span.start + hit.column, span.end), record: false)
        return true
    }
}
