import AppKit
import MdPadCore

// 찾기 창으로 고르는 명령: 파일, 최근 파일, 폴더에서 찾기, 제목, 줄, 링크 넣기.
extension AppDelegate {
    static let maxFolderSearchHits = 500
    static let maxHitTextLength = 200

    static var dataFolder: URL {
        // 확인 프로그램과 자체 검사가 사용자의 설정을 건드리지 않도록 MDPAD_DATA_DIR로 폴더를 바꿀 수 있다.
        if let custom = ProcessInfo.processInfo.environment["MDPAD_DATA_DIR"] { return URL(fileURLWithPath: custom) }
        if CommandLine.arguments.contains("--self-test") { return FileManager.default.temporaryDirectory.appendingPathComponent("mdpad-self-test") }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("MdPad")
    }

    static let recentFiles = RecentFiles(dataFolder.appendingPathComponent("recent-files.txt"))

    func finderMenuItems(_ item: (String, Selector, String, NSEvent.ModifierFlags) -> NSMenuItem) -> [NSMenuItem] {
        [
            item("파일 찾기…", #selector(pickFile), "p", .command),
            item("최근 파일…", #selector(pickRecentFile), "e", .command),
            item("폴더에서 찾기…", #selector(pickFolderSearch), "f", [.command, .shift]),
            item("제목으로 이동…", #selector(pickHeading), "o", [.command, .shift]),
            item("줄 찾기…", #selector(pickLine), "l", [.command, .option]),
        ]
    }

    // 파일을 찾을 폴더: 지금 문서의 프로젝트, 없으면 마지막으로 연 문서의 폴더, 그것도 없으면 문서 폴더.
    func searchRoot() -> URL {
        if let path { return Links.projectRoot(path.deletingLastPathComponent()) }
        if let last = AppDelegate.recentFiles.existing().first { return Links.projectRoot(URL(fileURLWithPath: last).deletingLastPathComponent()) }
        return FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    func openFilePicker(_ title: String, _ root: URL, accept: @escaping (PickerItem?, String) -> Void) {
        picker.open("\(title): \(root.path)", accept: accept)
        picker.load { cancellation in
            try ProjectFiles.list(root, cancellation).map { PickerItem(AppDelegate.relative($0, to: root), "", $0) }
        }
    }

    static func relative(_ file: URL, to root: URL) -> String {
        let path = file.standardizedFileURL.path
        let base = root.standardizedFileURL.path
        return path.hasPrefix(base + "/") ? String(path.dropFirst(base.count + 1)) : path
    }

    func goToFile(_ url: URL) -> Bool {
        view.vim?.recordJump()
        if let problem = openOrCreate(url) {
            notice(problem)
            return false
        }
        return true
    }

    @objc func pickFile() {
        let root = searchRoot()
        openFilePicker("파일 찾기", root) { [unowned self] item, typed in
            if let file = item?.value as? URL {
                _ = goToFile(file)
            } else if !typed.trimmingCharacters(in: .whitespaces).isEmpty {
                // Doom Emacs처럼 없는 이름을 입력하면 새 문서를 연다. 파일은 저장할 때 생긴다.
                _ = goToFile(root.appendingPathComponent(typed.trimmingCharacters(in: .whitespaces)))
            }
        }
    }

    @objc func pickRecentFile() {
        let items = AppDelegate.recentFiles.existing()
            .filter { path == nil || !FileTree.samePath($0, path!.path) }
            .map { PickerItem(($0 as NSString).lastPathComponent, ($0 as NSString).deletingLastPathComponent, URL(fileURLWithPath: $0)) }
        picker.open("최근 파일", items: items) { [unowned self] item, _ in
            if let file = item?.value as? URL { _ = goToFile(file) }
        }
    }

    @objc func pickFolderSearch() {
        let root = searchRoot()
        picker.open("폴더에서 찾기: \(root.path)", search: { query, cancellation in
            try ProjectFiles.search(root, query, limit: AppDelegate.maxFolderSearchHits, cancellation).map {
                PickerItem("\(AppDelegate.relative($0.path, to: root)):\($0.line + 1)  \(AppDelegate.shorten($0.text))", "", $0)
            }
        }) { [unowned self] item, typed in
            guard let hit = item?.value as? SearchHit, goToFile(hit.path) else { return }
            editor.widen()
            let spans = Outline.lineSpans(editor.text)
            goTo(spans[min(hit.line, spans.count - 1)].start + hit.column, record: false)
            view.vim?.useSearch(typed, show: true)
        }
    }

    static func shorten(_ text: String) -> String {
        text.count > maxHitTextLength ? String(text.prefix(maxHitTextLength)) + "…" : text
    }

    @objc func pickHeading() {
        let text = editor.text
        let spans = Outline.lineSpans(text)
        let caretLine = Outline.locate(text, editor.selectionStart).line
        var items: [PickerItem] = []
        var nearest = 0
        for (line, level) in Outline.headings(text) {
            if line <= caretLine { nearest = items.count }
            let heading = Links.headingText(text.substring(with: NSRange(location: spans[line].start, length: spans[line].end - spans[line].start)))
            items.append(PickerItem(String(repeating: " ", count: (level - 1) * 2) + heading, "", spans[line].start))
        }

        picker.open("제목으로 이동", items: items) { [unowned self] item, _ in
            if let index = item?.value as? Int { goTo(index) }
        }

        // 지금 있는 구역의 제목에서 시작한다.
        picker.select(nearest)
    }

    @objc func pickLine() {
        let text = editor.text
        let spans = Outline.lineSpans(text)
        var items: [PickerItem] = []
        for (line, span) in spans.enumerated() {
            let content = text.substring(with: NSRange(location: span.start, length: span.end - span.start)).trimmingCharacters(in: .whitespaces)
            if !content.isEmpty { items.append(PickerItem("\(line + 1): \(AppDelegate.shorten(content))", "", line)) }
        }

        picker.open("줄 찾기", items: items) { [unowned self] item, typed in
            guard let line = item?.value as? Int else { return }

            // 입력한 글이 그 줄에 그대로 있으면 그 글자로 간다.
            let content = text.substring(with: NSRange(location: spans[line].start, length: spans[line].end - spans[line].start)) as NSString
            let options: NSString.CompareOptions = TextSearch.ignoresCase(typed) ? [.caseInsensitive, .literal] : [.literal]
            let at = typed.isEmpty ? NSNotFound : content.range(of: typed, options: options).location
            let indent = content.length - (content as String).drop { $0 == " " || $0 == "\t" }.utf16.count
            goTo(spans[line].start + (at != NSNotFound ? at : indent))
            view.vim?.useSearch(typed, show: true)
        }
    }

    // 링크를 넣는다. 고른 글이 링크의 글이 되고, 주소는 웹 주소를 입력하거나 파일을 고른다.
    @objc func insertLink() {
        let label = editor.selectedText
        let (start, length) = (editor.selectionStart, editor.selectionLength)
        let root = searchRoot()
        let folder = path?.deletingLastPathComponent() ?? root
        openFilePicker("링크 넣기(웹 주소를 입력하거나 파일을 고르세요)", root) { [unowned self] item, typed in
            let address = AppDelegate.linkAddress(item, typed.trimmingCharacters(in: .whitespaces), folder)
            if address.isEmpty { return }

            let link = "[\(label)](\(address))"

            // 링크의 글이 비어 있으면 바로 쓸 수 있게 대괄호 안에 커서를 둔다.
            externalEdit {
                editor.replace(start, length, link)
                editor.select(label.isEmpty ? start + 1 : start + (link as NSString).length)
            }
            view.vim?.afterExternalEdit(enterInsert: label.isEmpty)
        }
    }

    // 입력한 웹 주소가 먼저이고, 그다음 고른 파일, 없으면 입력한 글 그대로다.
    static func linkAddress(_ item: PickerItem?, _ typed: String, _ folder: URL) -> String {
        if Links.looksLikeWebAddress(typed) { return typed.lowercased().hasPrefix("www.") ? "https://" + typed : typed }
        if let file = item?.value as? URL { return Links.address(for: file, documentFolder: folder) }
        return typed.replacingOccurrences(of: " ", with: "%20")
    }
}
