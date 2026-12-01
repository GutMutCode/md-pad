import Foundation

// 글 속의 이미지(![대체 글](주소))와 이미지 파일 읽기에 쓰는 규칙. 화면에 그리는 일은 앱의 InlineImages와 EditorPane이 한다.
// Windows의 MarkdownImages.cs와 같다.
public enum MarkdownImages {
    // 이미지 하나. start~end는 !부터 닫는 괄호까지이고(UTF-16 단위), target은 괄호 안의 주소다.
    public struct Image: Equatable {
        public let start: Int
        public let end: Int
        public let target: String
    }

    // 색 칠하기의 주소 칸 "(주소 "제목")"에서 주소만 뗀다.
    static let address = try! NSRegularExpression(pattern: "^\\(\\s*<?([^)\\s>]+)>?(?:\\s+\"[^\"\\n]*\")?\\s*\\)$")

    // 글에 있는 이미지를 차례대로 돌려준다. 색 칠하기(MarkdownHighlight.spans)의 결과에서 찾으므로 코드 안의 것은 빠진다.
    public static func find(_ text: NSString, _ spans: [MarkdownHighlight.Span]) -> [Image] {
        var images: [Image] = []
        var i = 0
        while i + 1 < spans.count {
            defer { i += 1 }
            let link = spans[i], url = spans[i + 1]
            guard link.kind == .link, link.range.length > 0, NSMaxRange(url.range) <= text.length,
                  text.character(at: link.range.location) == 33, url.kind == .url, url.range.location == NSMaxRange(link.range),
                  let match = address.firstMatch(in: text as String, range: url.range), match.range(at: 1).location != NSNotFound
            else { continue }
            images.append(Image(start: link.range.location, end: NSMaxRange(url.range), target: text.substring(with: match.range(at: 1))))
        }
        return images.sorted { $0.start < $1.start }
    }

    // 따로 설치한 것 없이 그리는 그림 형식. Windows와 같게 둔다. SVG는 그리지 못하고 글로 열린다.
    static let extensions: Set<String> = ["png", "jpg", "jpeg", "gif", "bmp", "ico", "tif", "tiff", "webp"]

    public static func isImageFile(_ path: String) -> Bool {
        extensions.contains((path as NSString).pathExtension.lowercased())
    }

    // 이미지 주소가 가리키는 파일의 경로. 파일이 있는지는 보지 않는다.
    // 웹 주소와 그림이 아닌 파일은 nil이다. 링크처럼 /로 시작하면 projectRoot 기준이고, 저장하지 않은 문서(documentFolder가 nil)에서는 그릴 수 없다.
    public static func filePath(_ target: String, documentFolder: String?, projectRoot: String?) -> String? {
        if target.contains("://") || target.lowercased().hasPrefix("data:") { return nil }

        let path = Links.splitTarget(target).path
        guard !path.isEmpty, isImageFile(path) else { return nil }

        if path.hasPrefix("/") {
            guard let projectRoot else { return nil }
            return URL(fileURLWithPath: projectRoot).appendingPathComponent(String(path.drop { $0 == "/" })).standardized.path
        }
        guard let documentFolder else { return nil }
        return URL(fileURLWithPath: documentFolder).appendingPathComponent(path).standardized.path
    }

    // 그림을 maxWidth×maxHeight 안에 들어가게 줄인 크기. 비율은 지키고, 작은 그림을 키우지는 않는다.
    // 반올림은 Windows(Math.Round)처럼 가운데 값을 짝수 쪽으로 보낸다.
    public static func fit(_ width: Double, _ height: Double, _ maxWidth: Double, _ maxHeight: Double) -> (width: Double, height: Double) {
        guard width > 0, height > 0 else { return (0, 0) }

        let scale = min(1, min(maxWidth / width, maxHeight / height))
        guard scale > 0 else { return (0, 0) }
        return (max(1, (width * scale).rounded(.toNearestOrEven)), max(1, (height * scale).rounded(.toNearestOrEven)))
    }
}
