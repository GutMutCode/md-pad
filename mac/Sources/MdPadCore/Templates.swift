import Foundation

// 템플릿 파일 하나. name은 _templates/ 기준 확장자 없는 이름이고, preview는 본문의 첫 의미 있는 줄이다.
public struct TemplateEntry: Equatable {
    public let name: String
    public let relativePath: String
    public let fullPath: String
    public let preview: String
}

// 글 폴더의 _templates/ 폴더에서 마크다운 템플릿을 읽고, 날짜·시간 변수를 채워 편집기에 넣는다. Windows의 Templates.cs와 같다.
public enum Templates {
    public static let folderName = "_templates"
    public static let sampleName = "게임_메모"
    public static let analysisName = "작품_분석"
    public static let sampleFileName = sampleName + ".md"
    public static let builtIn = [sampleName, analysisName]
    static let maxPreviewLength = 80

    public static let sampleContent = """
        ## 게임 메모 ({{date}} {{time}})

        - 상황: 
        - 메모: 
        - 다음 할 일: 
        """

    // 마음에 남은 장면에서 출발해, 내 글에 쓸 규칙까지 뽑는 순서다.
    public static let analysisContent = """
        ### {{date}} {{time}} | 작품 분석 — 장면 이름
        - **기억에 남는 장면**: 
        - **내 느낌**: 
        - **인물들의 이유 (각자 무엇을 위해 움직였나)**:
          - 
        - **앞에서 깔아 둔 것 (이 장면을 위해 미리 보여 준 것)**:
          - 
        - **왜 먹혔나 (느낌을 원리로)**:
          - 
        - **이 장면이 하고 싶은 말**: 
        - **뽑아낸 규칙 ("무엇을 위해 무엇을 한다")**:
          - 
        - **규칙을 넣은 곳**: 
        """

    public static func folder(_ notesRoot: String) -> String {
        (notesRoot as NSString).appendingPathComponent(folderName)
    }

    // _templates/ 아래의 UTF-8 .md 파일을 이름순으로 모은다. 폴더가 없거나 읽지 못하면 빈 목록.
    public static func list(_ notesRoot: String) -> [TemplateEntry] {
        let root = FileTreeModel.normalize(folder(notesRoot))
        guard let files = try? ProjectFiles.list(URL(fileURLWithPath: root, isDirectory: true)) else { return [] }

        var entries: [TemplateEntry] = []
        for file in files where file.pathExtension.lowercased() == "md" {
            guard let text = TextFile.read(file) else { continue }
            let full = file.standardizedFileURL.path
            // Mac에서 만든 파일의 한글 이름은 자모가 풀려 있어서(NFD) 그대로는 찾기 창의 글자와 맞지 않는다. 합쳐서 쓴다.
            let relative = (full.hasPrefix(root + "/") ? String(full.dropFirst(root.count + 1)) : file.lastPathComponent).precomposedStringWithCanonicalMapping
            entries.append(TemplateEntry(name: String(relative.dropLast(3)), relativePath: relative, fullPath: full, preview: firstPreviewLine(text)))
        }
        return entries.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    public static func read(_ path: String) -> String? {
        TextFile.read(URL(fileURLWithPath: path))
    }

    // _templates/ 폴더와 기본 템플릿을 만든다. 이미 파일이 있으면 덮어쓰지 않는다.
    public static func createSample(_ notesRoot: String, name: String = sampleName) throws -> String {
        let folder = folder(notesRoot)
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        let path = (folder as NSString).appendingPathComponent(name + ".md")
        if !FileManager.default.fileExists(atPath: path) {
            let content = name == analysisName ? analysisContent : sampleContent
            try content.write(toFile: path, atomically: true, encoding: .utf8)
        }
        return path
    }

    // 템플릿의 {{date}}, {{time}}, {{datetime}}을 채우고, 문서의 줄바꿈 방식(LF/CRLF)으로 맞춘다.
    public static func render(_ content: String, _ now: Date, newline: String = "\n") -> String {
        func stamp(_ format: String) -> String {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = format
            return formatter.string(from: now)
        }
        let rendered = unifyNewlines(content)
            .replacingOccurrences(of: "{{date}}", with: stamp("yyyy-MM-dd"))
            .replacingOccurrences(of: "{{time}}", with: stamp("HH:mm"))
            .replacingOccurrences(of: "{{datetime}}", with: stamp("yyyy-MM-dd HH:mm"))
        return newline == "\n" ? rendered : rendered.replacingOccurrences(of: "\n", with: newline)
    }

    // 줄바꿈을 \n 하나로 맞춘다. Swift는 \r\n을 한 글자로 보므로 글자 단위로 바꾼다.
    public static func unifyNewlines(_ text: String) -> String {
        text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
    }

    // 넣을 자리와 넣을 글. 커서 자리면 고른 글을 바꾸고, 맨 아래면 끝의 빈 줄을 정리하고 구분선(---)과 함께 붙인다.
    // 빈 문서의 맨 아래는 구분선 없이 넣는다.
    public static func placement(_ text: NSString, selectionStart: Int, selectionLength: Int, newline: String, rendered: String, appendAtBottom: Bool)
        -> (start: Int, length: Int, insertion: String) {
        guard appendAtBottom else { return (selectionStart, selectionLength, rendered) }

        var end = text.length
        while end > 0, [10, 13].contains(text.character(at: end - 1)) { end -= 1 }
        if text.substring(to: end).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return (0, text.length, rendered)
        }
        return (end, text.length - end, "\(newline)\(newline)---\(newline)\(newline)\(rendered)")
    }

    // 채운 템플릿을 편집기에 넣는다. 한 번의 실행 취소로 되돌아가도록 한 묶음으로 바꾼다. 읽기 전용이면 false.
    @discardableResult
    public static func insert(_ buffer: EditorBuffer, _ rendered: String, appendAtBottom: Bool = false) -> Bool {
        if buffer.readOnly { return false }

        let place = placement(buffer.text, selectionStart: buffer.selectionStart, selectionLength: buffer.selectionLength,
                              newline: buffer.newline, rendered: rendered, appendAtBottom: appendAtBottom)
        buffer.folds.reveal(place.start)
        buffer.sealUndo()
        buffer.beginChange()
        buffer.replace(place.start, place.length, place.insertion)
        let caret = place.start + (place.insertion as NSString).length
        buffer.select(caret)
        buffer.endChange()
        buffer.sealUndo()
        buffer.scrollIntoView(caret)
        return true
    }

    static func firstPreviewLine(_ text: String) -> String {
        let line = unifyNewlines(text).split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty } ?? ""
        return line.count > maxPreviewLength ? String(line.prefix(maxPreviewLength)) + "…" : line
    }
}
