import AppKit
import MdPadCore

// 노트를 빨리 시작하는 명령. Windows의 OpenTodayNote, NewNote와 같다.
extension AppDelegate {
    // 오늘 날짜 노트(글 폴더/노트/20261118.md)를 연다. 없으면 빈 문서로 열고 파일은 저장할 때 생기므로,
    // 열어 보기만 한 날은 빈 파일이 남지 않는다. 이어 쓰도록 커서는 글 끝에 둔다.
    @objc func openTodayNote() {
        let path = NotesFolder.dailyNote(NotesFolder.ensure().path, Date())
        view.vim?.recordJump()
        if let problem = openOrCreate(URL(fileURLWithPath: path)) {
            notice(problem)
            return
        }
        goTo(editor.text.length, record: false)
    }

    // 제목 한 줄로 새 노트를 연다. 지금 노트의 폴더(열린 노트가 없으면 글 폴더)에 "# 제목"으로 시작하고,
    // 바로 이어 쓰도록 커서를 그 아래에 둔다. 같은 이름이 있으면 그 노트를 연다.
    // 파일은 저장할 때 생기므로, 제목만 넣고 쓰지 않은 노트는 남지 않고 닫을 때 묻지도 않는다.
    @objc func newNote() {
        let folder = path?.deletingLastPathComponent().path ?? NotesFolder.ensure().path
        let notes = FileTreeModel.normalize(NotesFolder.current.path)
        let inside = FileTree.isInside(FileTreeModel.normalize(folder), notes)
        let relative = inside ? String(FileTreeModel.normalize(folder).dropFirst(notes.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/")) : folder
        let shown = relative.isEmpty ? "글 폴더" : relative
        picker.open("새 노트 제목 (\(shown)/, 하위 폴더는 폴더/제목)") { [unowned self] _, typed in
            guard let note = NotesFolder.newNote(folder, typed) else {
                if !typed.trimmingCharacters(in: .whitespaces).isEmpty { notice("파일 이름으로 쓸 수 있는 글자가 없습니다.") }
                return
            }
            view.vim?.recordJump()
            let url = URL(fileURLWithPath: note.path)
            if FileManager.default.fileExists(atPath: note.path) || findDocument(url) != nil {
                if let problem = openFile(url) { notice(problem) }
                return
            }
            showDocument(blankOrNewDocument())
            setDocument(url, "# \(note.title)\n\n")
            goTo(editor.text.length, record: false)
            view.vim?.afterExternalEdit(enterInsert: true)
        }
        // 입력만 받는 창에는 후보가 없으므로 개수를 쓰지 않는다.
        picker.isPrompt = true
    }
}
