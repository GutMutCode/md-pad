import Foundation
import MdPadCore

// 글 속의 이미지 찾기, 이미지 주소가 가리키는 파일, 화면에 맞춘 크기, 이미지 파일을 연 문서.
// tests/logic/Program.cs의 Images를 옮겼다. 주소는 macOS 경로로 바꿨고, Mac의 링크처럼 /로 시작하면 작업 폴더 기준이라
// Windows의 C:/ 같은 전체 경로 사례는 없다.
func runImageChecks() {
    func found(_ text: String) -> String {
        let ns = text as NSString
        return MarkdownImages.find(ns, MarkdownHighlight.spans(ns))
            .map { "\(ns.substring(with: NSRange(location: $0.start, length: $0.end - $0.start)))→\($0.target)" }
            .joined(separator: "|")
    }

    check("an image is found with its address", found("앞 ![사진](p.png) 뒤"), "![사진](p.png)→p.png")
    check("an image without alt text", found("![](a/b.jpg)"), "![](a/b.jpg)→a/b.jpg")
    check("a title is not part of the address", found("![사진](p.png \"제목\")"), "![사진](p.png \"제목\")→p.png")
    check("angle brackets around the address are dropped", found("![사진](<p.png>)"), "![사진](<p.png>)→p.png")
    check("two images on a line come in order", found("![a](1.png) 글 ![b](2.png)"), "![a](1.png)→1.png|![b](2.png)→2.png")
    check("images on several lines", found("![a](1.png)\r\n글\n- ![b](2.png)"), "![a](1.png)→1.png|![b](2.png)→2.png")
    check("a link is not an image", found("[글](p.png)"), "")
    check("an image in inline code is not found", found("`![사진](p.png)`"), "")
    check("an image in a code block is not found", found("```\n![사진](p.png)\n```"), "")
    check("an image without an address is not found", found("![사진]()"), "")
    check("an address with a space is not found", found("![사진](my photo.png)"), "")
    check("an encoded space is kept for the path", found("![사진](my%20photo.png)"), "![사진](my%20photo.png)→my%20photo.png")

    check("png is an image file", MarkdownImages.isImageFile("/n/사진.PNG"))
    check("jpeg is an image file", MarkdownImages.isImageFile("a.jpeg"))
    check("svg is text, not an image file", !MarkdownImages.isImageFile("a.svg"))
    check("markdown is not an image file", !MarkdownImages.isImageFile("a.md"))
    check("no extension is not an image file", !MarkdownImages.isImageFile("png"))

    func resolved(_ target: String, folder: String? = "/notes/sub", root: String? = "/notes") -> String {
        MarkdownImages.filePath(target, documentFolder: folder, projectRoot: root) ?? "(없음)"
    }
    check("a relative address is beside the document", resolved("p.png"), "/notes/sub/p.png")
    check("a folder in the address", resolved("img/p.png"), "/notes/sub/img/p.png")
    check("a parent folder in the address", resolved("../p.png"), "/notes/p.png")
    check("an address from the root", resolved("/img/p.png"), "/notes/img/p.png")
    check("an address from the root without a root", resolved("/img/p.png", root: nil), "(없음)")
    check("an encoded space is decoded", resolved("my%20photo.png"), "/notes/sub/my photo.png")
    check("a relative address needs a saved document", resolved("p.png", folder: nil, root: nil), "(없음)")
    check("a web address is not a file", resolved("https://a.example/p.png"), "(없음)")
    check("a file address is not drawn", resolved("file:///notes/p.png"), "(없음)")
    check("a data address is not a file", resolved("data:image/png;base64,AAAA"), "(없음)")
    check("a file that is not an image is not drawn", resolved("a.md"), "(없음)")
    check("svg is not drawn", resolved("a.svg"), "(없음)")
    check("a heading part is dropped", resolved("p.png#x"), "/notes/sub/p.png")

    func fit(_ width: Double, _ height: Double, _ maxWidth: Double, _ maxHeight: Double) -> String {
        let size = MarkdownImages.fit(width, height, maxWidth, maxHeight)
        return "(\(Int(size.width)), \(Int(size.height)))"
    }
    check("a small picture keeps its size", fit(40, 30, 800, 600), "(40, 30)")
    check("a wide picture shrinks to the width", fit(1600, 500, 800, 600), "(800, 250)")
    check("a tall picture shrinks to the height", fit(400, 1600, 800, 600), "(150, 600)")
    check("the tighter side wins", fit(2000, 2000, 800, 600), "(600, 600)")
    check("a sliver keeps at least one unit", fit(4000, 2, 400, 600), "(400, 1)")
    check("no room draws nothing", fit(100, 100, 0, 600), "(0, 0)")
    check("an empty picture draws nothing", fit(0, 100, 800, 600), "(0, 0)")
    check("a half rounds to even like Windows", fit(5, 3, 2.5, 100), "(2, 2)")

    // 이미지 파일을 연 문서는 그 아래의 글이 어떻게 되든 고친 것으로 치지 않는다. 저장이 그림을 빈 글로 덮어쓰지 않게 한다.
    let store = MemoryStore("")
    let document = OpenDocument(DocumentState(store: store))
    document.path = URL(fileURLWithPath: "/notes/p.png")
    document.isImage = true
    store.load("x")
    check("an image document is never dirty", !document.isDirty)
    document.isImage = false
    check("the same text in a text document is dirty", document.isDirty)

    let editor = EditorBuffer(store: MemoryStore("그대로"))
    editor.readOnly = true
    editor.replace(0, 1, "바")
    check("a read-only buffer ignores commands that edit", editor.text as String, "그대로")
    editor.readOnly = false
    editor.replace(0, 1, "바")
    check("the buffer edits again afterwards", editor.text as String, "바대로")
}
