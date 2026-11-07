import AppKit
import UniformTypeIdentifiers
import WebKit

// 미리보기. 마크다운 변환은 페이지 안의 preview.js(markdown-it)가 하고, 앱은 글과 커서 위치만 보낸다.
// 페이지를 다시 불러오지 않으므로 입력할 때마다 미리보기 스크롤이 맨 위로 튀지 않는다.
final class PreviewView: NSView, WKNavigationDelegate, WKScriptMessageHandler {
    static let scheme = "mdpad-doc"

    let web: WKWebView
    let files = DocumentFiles()
    var onLink: ((String) -> Void)?
    // 두 번 누른 블록의 줄, 다음 블록의 줄, 누른 자리 앞뒤의 보이는 글(PreviewJump).
    var onJump: ((Int, Int, String, String) -> Void)?
    var ready = false
    var pending: (() -> Void)?

    override init(frame: NSRect) {
        let configuration = WKWebViewConfiguration()
        configuration.setURLSchemeHandler(files, forURLScheme: PreviewView.scheme)
        web = WKWebView(frame: .zero, configuration: configuration)
        super.init(frame: frame)

        configuration.userContentController.add(WeakMessageHandler(self), name: "link")
        configuration.userContentController.add(WeakMessageHandler(self), name: "jump")
        web.navigationDelegate = self
        web.autoresizingMask = [.width, .height]
        web.frame = bounds
        addSubview(web)
        web.loadHTMLString(PreviewView.shell(), baseURL: URL(string: "\(PreviewView.scheme)://doc/"))
    }

    required init?(coder: NSCoder) {
        fatalError("코드에서만 만든다")
    }

    // 문서 폴더의 그림을 상대 경로로 보여 준다.
    var folder: URL? {
        get { files.folder }
        set { files.folder = newValue }
    }

    func applyTheme(_ colors: [String: String]) {
        let data = try! JSONSerialization.data(withJSONObject: colors, options: [.sortedKeys])
        run("mdpad.theme(\(String(data: data, encoding: .utf8)!))")
    }

    func render(_ markdown: String, fontSize: Int) {
        run("mdpad.render(\(PreviewView.json(markdown)), \(fontSize))")
    }

    // 커서가 있는 줄을 그린 자리를, 편집기에서 커서가 있는 높이(0~1)에 맞춘다.
    func follow(line: Double, lines: Double, height: Double) {
        run("mdpad.follow({ line: \(line), lines: \(lines), height: \(height) })")
    }

    // 페이지가 기억한 커서를 지운다. 그러지 않으면 다시 그리거나 그림을 불러올 때 그 자리로 굴러간다.
    func stopFollowing() {
        run("mdpad.follow(null)")
    }

    func run(_ script: String) {
        guard ready else {
            // 페이지가 준비되기 전에는 마지막 요청만 기억한다.
            let previous = pending
            pending = { previous?(); self.run(script) }
            return
        }
        web.evaluateJavaScript(script)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        ready = true
        let queued = pending
        pending = nil
        queued?()
    }

    // 미리보기 셸 말고 다른 페이지로 가는 것은 막는다. 링크는 페이지가 메시지로 알려 준다.
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        decisionHandler(ready ? .cancel : .allow)
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        if message.name == "jump", let jump = message.body as? [String: Any] {
            onJump?(jump["line"] as? Int ?? 0, jump["end"] as? Int ?? -1, jump["before"] as? String ?? "", jump["after"] as? String ?? "")
        } else if let target = message.body as? String {
            onLink?(target)
        }
    }

    static func json(_ text: String) -> String {
        let data = try! JSONSerialization.data(withJSONObject: [text])
        let array = String(data: data, encoding: .utf8)!
        return String(array.dropFirst().dropLast())
    }

    static func converter() -> String {
        let bundled = Bundle.main.url(forResource: "preview", withExtension: "js")
        let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Resources/preview.js")
        guard let url = bundled ?? (FileManager.default.fileExists(atPath: source.path) ? source : nil),
              let script = try? String(contentsOf: url, encoding: .utf8)
        else { return "globalThis.mdpadMarkdown = t => '<p>preview.js를 찾지 못했습니다.</p>';" }
        return script
    }

    // 마크다운 속 HTML이 스크립트를 실행하지 못하게 CSP로 막는다. 글꼴과 색은 Windows 앱과 같다.
    // 커서가 편집기 맨 위에 있어도 지금 쓰는 블록이 화면 위로 밀려나지 않게, 화면에 들어가는 블록은 그 위쪽까지 보이게 둔다.
    static func shell() -> String {
        """
        <!doctype html>
        <html>
        <head>
        <meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src \(scheme): http: https: data:; style-src 'unsafe-inline'; script-src 'nonce-mdpad'">
        <style>
          @font-face { font-family: Paperlogy; font-weight: 400; src: local("Paperlogy 4 Regular"), local("Paperlogy-4Regular"); }
          @font-face { font-family: Paperlogy; font-weight: 700; src: local("Paperlogy 7 Bold"), local("Paperlogy-7Bold"); }
          :root { color-scheme: light; --bg: #ffffff; --fg: #1f2328; --muted: #59636e; --border: #d1d9e0; --code-bg: #f6f8fa; --link: #0969da; background: var(--bg); }
          body { margin: 0; padding: 20px 32px; font: 16px/1.7 "Maple Mono NF CN", Paperlogy, -apple-system, "Apple SD Gothic Neo", sans-serif; color: var(--fg); overflow-wrap: break-word; }
          /* 편집기처럼 글 끝 아래에 거의 한 화면만큼 빈 공간을 둔다. 짧은 글이나 글 끝에서도 zt를 누른 줄이 맨 위로 올라간다. */
          body::after { content: ""; display: block; height: calc(100vh - 32px); }
          h1, h2 { padding-bottom: .3em; border-bottom: 1px solid var(--border); }
          a { color: var(--link); }
          code, pre { font-family: "Maple Mono NF CN", Paperlogy, Menlo, "Apple SD Gothic Neo", monospace; background: var(--code-bg); border-radius: 6px; }
          code { padding: .2em .4em; font-size: 85%; }
          pre { padding: 16px; overflow: auto; }
          pre code { padding: 0; font-size: 100%; }
          blockquote { margin: 0; padding: 0 1em; color: var(--muted); border-left: .25em solid var(--border); }
          table { border-collapse: collapse; }
          th, td { padding: 6px 13px; border: 1px solid var(--border); }
          img { max-width: 100%; }
          hr { border: 0; border-top: 1px solid var(--border); }
          .task-list-item { list-style: none; }
          .footnotes { font-size: 90%; color: var(--muted); }
          .markdown-alert { margin: 0 0 16px; padding: 8px 16px; border-left: .25em solid var(--border); }
          .markdown-alert > :first-child { margin-top: 0; }
          .markdown-alert > :last-child { margin-bottom: 0; }
          .markdown-alert-title { display: flex; align-items: center; font-weight: 500; line-height: 1; }
          .markdown-alert-title svg { margin-right: 8px; fill: currentColor; }
          .markdown-alert-note { border-color: #0969da; } .markdown-alert-note .markdown-alert-title { color: #0969da; }
          .markdown-alert-tip { border-color: #1a7f37; } .markdown-alert-tip .markdown-alert-title { color: #1a7f37; }
          .markdown-alert-important { border-color: #8250df; } .markdown-alert-important .markdown-alert-title { color: #8250df; }
          .markdown-alert-warning { border-color: #9a6700; } .markdown-alert-warning .markdown-alert-title { color: #9a6700; }
          .markdown-alert-caution { border-color: #d1242f; } .markdown-alert-caution .markdown-alert-title { color: #d1242f; }
        </style>
        <script nonce="mdpad">\(converter())</script>
        <script nonce="mdpad">
          const mdpad = (() => {
            let caret = null;
            function follow() {
              if (!caret) return;
              let before = null, after = null;
              for (const mark of document.querySelectorAll('[data-line]')) {
                if (+mark.dataset.line > caret.line) { after = mark; break; }
                before = mark;
              }
              const top = mark => mark.getBoundingClientRect().top + scrollY;
              const from = before ? top(before) : 0;
              // 마지막 표시 뒤는 글 끝 아래의 빈 공간을 빼고 글이 끝나는 곳까지로 나눈다.
              const end = document.body.lastElementChild;
              const to = after ? top(after) : end ? end.getBoundingClientRect().bottom + scrollY : 0;
              const first = before ? +before.dataset.line : 0;
              const last = after ? +after.dataset.line : caret.lines;
              const along = last > first ? (caret.line - first) / (last - first) : 0;
              const aim = from + (to - from) * along - caret.height * innerHeight;
              const fits = before && before.getBoundingClientRect().height < innerHeight;
              scrollTo(0, fits ? Math.min(aim, from - 16) : aim);
            }
            document.addEventListener('load', follow, true);
            document.addEventListener('click', e => {
              const link = e.target.closest('a[href]');
              if (!link) return;
              e.preventDefault();
              const href = link.getAttribute('href');
              // 각주처럼 미리보기 안의 자리는 미리보기에서 옮겨 간다.
              const inside = href.startsWith('#') && document.getElementById(decodeURIComponent(href.slice(1)));
              if (inside) inside.scrollIntoView();
              else webkit.messageHandlers.link.postMessage(href);
            });
            // 두 번 누른 자리의 블록과 앞뒤 글을 알려 주면 앱이 편집기 커서를 그곳으로 옮긴다. 링크는 한 번 누르면 따라간다.
            function jumpAt(x, y) {
              const point = document.caretRangeFromPoint(x, y);
              const node = point ? point.startContainer : document.elementFromPoint(x, y);
              const mark = node && (node.nodeType === Node.ELEMENT_NODE ? node : node.parentElement).closest('[data-line]');
              if (!mark) return;
              const line = +mark.dataset.line;
              let end = -1;
              for (const next of document.querySelectorAll('[data-line]')) {
                if (+next.dataset.line > line) { end = +next.dataset.line; break; }
              }
              let before = '', after = '';
              if (point && mark.contains(point.startContainer)) {
                const head = document.createRange();
                head.selectNodeContents(mark);
                head.setEnd(point.startContainer, point.startOffset);
                const tail = document.createRange();
                tail.selectNodeContents(mark);
                tail.setStart(point.startContainer, point.startOffset);
                before = head.toString().slice(-40);
                after = tail.toString().slice(0, 40);
              }
              getSelection().removeAllRanges();
              webkit.messageHandlers.jump.postMessage({ line, end, before, after });
            }
            document.addEventListener('dblclick', e => {
              if (!e.target.closest('a[href]')) jumpAt(e.clientX, e.clientY);
            });
            return {
              jumpAt,
              // 테마의 색. scheme은 light나 dark이고 나머지는 CSS 변수(--bg 등)다.
              theme(colors) {
                const root = document.documentElement.style;
                for (const [name, value] of Object.entries(colors)) {
                  if (name === 'scheme') root.colorScheme = value;
                  else root.setProperty('--' + name, value);
                }
              },
              render(text, size) {
                document.body.style.fontSize = size + 'px';
                document.body.innerHTML = mdpadMarkdown(text);
                follow();
              },
              follow(next) {
                caret = next;
                follow();
              },
            };
          })();
        </script>
        </head>
        <body></body>
        </html>
        """
    }
}

// WKUserContentController는 핸들러를 강하게 붙잡으므로 사이에 둔다.
final class WeakMessageHandler: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?

    init(_ target: WKScriptMessageHandler) {
        self.target = target
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(controller, didReceive: message)
    }
}

// mdpad-doc://doc/그림.png를 지금 문서 폴더의 파일로 돌려준다. 폴더 밖의 파일은 주지 않는다.
final class DocumentFiles: NSObject, WKURLSchemeHandler {
    var folder: URL?

    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        guard
            let folder, let url = task.request.url,
            let relative = url.path.removingPercentEncoding?.drop(while: { $0 == "/" }),
            case let file = folder.appendingPathComponent(String(relative)).standardizedFileURL,
            file.path.hasPrefix(folder.standardizedFileURL.path + "/"),
            let data = try? Data(contentsOf: file)
        else {
            task.didFailWithError(URLError(.fileDoesNotExist))
            return
        }
        let type = UTType(filenameExtension: file.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
        task.didReceive(URLResponse(url: url, mimeType: type, expectedContentLength: data.count, textEncodingName: nil))
        task.didReceive(data)
        task.didFinish()
    }

    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}
}
