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

    var parts = DateComponents()
    (parts.year, parts.month, parts.day, parts.hour, parts.minute) = (2026, 11, 8, 23, 59)
    check("notes: today's note is in the 노트 folder by date", NotesFolder.dailyNote("/Users/a/Documents/MdPad", Calendar.current.date(from: parts)!), "/Users/a/Documents/MdPad/노트/20261108.md")

    func note(_ typed: String) -> String? { NotesFolder.newNote("/n/림버스", typed).map { "\($0.path)|\($0.title)" } }
    check("new note: spaces become _ in the name, not the title", note("  카론의 노래 ") ?? "nil", "/n/림버스/카론의_노래.md|카론의 노래")
    check("new note: characters a file name can't have are left out", note("왜 잘될까?") ?? "nil", "/n/림버스/왜_잘될까.md|왜 잘될까?")
    check("new note: .md is not doubled", note("음악.md") ?? "nil", "/n/림버스/음악.md|음악")
    check("new note: a folder in front goes below", note("사건/AI 안경") ?? "nil", "/n/림버스/사건/AI_안경.md|AI 안경")
    check("new note: .. stays inside", note("..\\..\\밖") ?? "nil", "/n/림버스/밖.md|밖")
    check("new note: nothing typed is nothing", note("  ") == nil && note("??") == nil)
}
