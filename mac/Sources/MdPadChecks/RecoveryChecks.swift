import Foundation
import MdPadCore

// tests/logic/Program.cs의 Recovery를 옮겼다.

func files(_ folder: URL, _ ext: String? = nil) -> [URL] {
    ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []).filter { ext == nil || $0.pathExtension == ext }
}

func recovery() {
    withFolder { root in
        let folder = root.appendingPathComponent("recovery")
        let original = root.appendingPathComponent("a.md")
        let info = RecoveryInfo(original.path, "\n", RecoveryStore.hash("first"))
        func write(_ text: String) { try! text.write(to: original, atomically: true, encoding: .utf8) }

        // 찾을 것이 없을 때.
        check("no folder means no orphans", RecoveryStore.findOrphans(folder).isEmpty)

        // 살아 있는 창의 복사본은 복구 대상이 아니다.
        var store = RecoveryStore(folder)
        store.save("first\nunsaved", info)
        store.flush()
        check("a copy is written", files(folder, "md").count == 1)
        check("the original is untouched", read(original.path), "first")
        check("a running window keeps its copy", RecoveryStore.findOrphans(folder).isEmpty)

        // 고쳐 쓰면 복사본이 바뀌고, 임시 파일은 남지 않는다.
        store.save("first\nmore", info)
        store.flush()
        check("a newer copy replaces the old one", read(files(folder, "md")[0].path), "first\nmore")
        check("no temporary file is left", files(folder, "tmp").isEmpty)

        // 저장하면 복사본이 사라진다.
        store.clear()
        store.flush()
        check("a clear removes the copy", files(folder, "md").isEmpty)
        check("a clear removes the information", files(folder, "json").isEmpty)
        check("a clear with nothing to clear is fine", store.lastError == nil)
        store.dispose()
        check("closing normally leaves nothing", files(folder).isEmpty, "\(files(folder).map(\.lastPathComponent))")

        // 꺼진 창의 복사본: 잠금이 풀려 있으면 찾아서 복구할 수 있다.
        store = RecoveryStore(folder)
        store.save("first\nunsaved", info)
        store.dispose()
        var orphans = RecoveryStore.findOrphans(folder)
        check("a closed window leaves an orphan", orphans.count == 1)
        var orphan = orphans[0]
        check("the orphan keeps the text", orphan.text, "first\nunsaved")
        check("the orphan keeps the path", orphan.info.path ?? "", original.path)
        check("the orphan keeps the line ending", orphan.info.newline, "\n")
        check("the orphan has something new", !orphan.hasNothingNew())
        check("the original did not change", !orphan.originalChanged())

        // 복구를 묻는 동안 다른 창이 같은 글을 가져가지 못한다.
        check("a claimed orphan is not found twice", RecoveryStore.findOrphans(folder).isEmpty)
        orphan.release()
        orphans = RecoveryStore.findOrphans(folder)
        check("a released orphan is found again", orphans.count == 1)
        orphan = orphans[0]

        // 원본이 그 뒤로 바뀌었는지.
        write("changed elsewhere")
        check("a changed original is noticed", orphan.originalChanged())
        write("first")
        try! Data("first".utf8).write(to: original)
        check("the same original is not a change", !orphan.originalChanged())
        try! Data([0xC7, 0xD1]).write(to: original)
        check("an original that cannot be read counts as changed", orphan.originalChanged())
        try! FileManager.default.removeItem(at: original)
        check("a deleted original has nothing to overwrite", !orphan.originalChanged())
        check("a deleted original leaves something new", !orphan.hasNothingNew())
        write("first\r\nunsaved")
        check("the same text as the file is nothing new", orphan.hasNothingNew())
        write("first")

        // 버리기.
        var trashed: [URL] = []
        check("a failing trash keeps the copy", !orphan.discard { _ in false })
        check("the kept copy is still there", files(folder, "md").count == 1)
        orphan = RecoveryStore.findOrphans(folder)[0]
        check("trash gets the text file", orphan.discard { url in
            trashed.append(url)
            try? FileManager.default.removeItem(at: url)
            return true
        })
        check("the trash saw one file", trashed.count == 1)
        check("discarding leaves nothing", files(folder).isEmpty, "\(files(folder).map(\.lastPathComponent))")

        // 제목 없는 글.
        store = RecoveryStore(folder)
        store.save("untitled text", RecoveryInfo(nil, "\r\n", nil))
        store.dispose()
        orphan = RecoveryStore.findOrphans(folder)[0]
        check("an untitled orphan has no path", orphan.info.path == nil)
        check("an untitled orphan keeps CRLF", orphan.info.newline == "\r\n")
        check("an untitled orphan has something new", !orphan.hasNothingNew())
        check("an untitled original cannot change", !orphan.originalChanged())
        orphan.discard()
        store = RecoveryStore(folder)
        store.save("", RecoveryInfo(nil, "\n", nil))
        store.dispose()
        orphan = RecoveryStore.findOrphans(folder)[0]
        check("an empty untitled orphan is nothing new", orphan.hasNothingNew())
        orphan.discard()

        // 정보 파일을 잃어도 글은 살린다.
        store = RecoveryStore(folder)
        store.save("text without information", info)
        store.dispose()
        try! FileManager.default.removeItem(at: files(folder, "json")[0])
        orphan = RecoveryStore.findOrphans(folder)[0]
        check("a lost information file keeps the text", orphan.text, "text without information")
        check("a lost information file means untitled", orphan.info.path == nil)
        orphan.discard()
        store = RecoveryStore(folder)
        store.save("text with bad information", info)
        store.dispose()
        try! "{ not json".write(to: files(folder, "json")[0], atomically: true, encoding: .utf8)
        orphan = RecoveryStore.findOrphans(folder)[0]
        check("bad information keeps the text", orphan.text, "text with bad information")
        orphan.discard()

        // 쓰다 꺼져 남은 파일들은 정리된다.
        for (name, body) in [("abc.md.tmp", "half"), ("abc.lock", ""), ("def.json", "{}")] {
            try! body.write(to: folder.appendingPathComponent(name), atomically: true, encoding: .utf8)
        }
        check("leftovers are not orphans", RecoveryStore.findOrphans(folder).isEmpty)
        check("leftovers are removed", files(folder).isEmpty, "\(files(folder).map(\.lastPathComponent))")

        // 쓸 수 없으면 알린다.
        let blocked = root.appendingPathComponent("blocked")
        try! "a file where the folder should be".write(to: blocked, atomically: true, encoding: .utf8)
        let failing = RecoveryStore(blocked.appendingPathComponent("recovery"))
        var errors = 0
        failing.onErrorChanged = { errors += 1 }
        failing.save("text", info)
        failing.flush()
        check("a failed copy is reported", failing.lastError != nil)
        check("the failure raises the event once", errors == 1)
        failing.dispose()

        check("the hash ignores line endings", RecoveryStore.hash("a\r\nb"), RecoveryStore.hash("a\nb"))
    }
}
