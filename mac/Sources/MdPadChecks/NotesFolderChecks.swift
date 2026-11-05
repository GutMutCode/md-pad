import Foundation
import MdPadCore

// tests/logic/Program.cs의 NotesFolderAvoidsOneDrive를 Mac의 경로로 옮겼다.
func runNotesFolderChecks() {
    let home = "/Users/a"
    check("notes: 문서 폴더가 OneDrive 밖", NotesFolder.choose(documents: "/Users/a/Documents", home: home), "/Users/a/Documents/MdPad")
    check("notes: 문서 폴더를 OneDrive로 옮김",
          NotesFolder.choose(documents: "/Users/a/Library/CloudStorage/OneDrive-개인/Documents", home: home), "/Users/a/MdPad")
    check("notes: 회사 OneDrive",
          NotesFolder.choose(documents: "/Users/a/Library/CloudStorage/OneDrive-회사/Documents", home: home), "/Users/a/MdPad")
    check("notes: 문서 폴더가 없음", NotesFolder.choose(documents: "", home: home), "/Users/a/MdPad")
}
