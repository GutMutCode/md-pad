import AppKit
import MdPadCore

// 끝낼 때 올리지 않은 글이 있으면 화면을 멈추지 않고 뒤에서 Git에 올린 뒤 닫는다. Windows(6529254)와 같다.
// 창을 어둡게 덮고 "글을 Git에 올리는 중입니다…", 진행 막대, "기다리지 않고 닫기"를 보여 준다.
// 다 올리면 닫고, 20초가 넘으면 그냥 닫는다. 못 올린 커밋은 다음에 켤 때 올라간다.
// git이 실패를 알리면 그 까닭을 3초 보여 주고 닫는다.
extension AppDelegate {
    static let closingPushLimit: TimeInterval = 20

    // 올릴 글이 있으면 덮개를 띄우고 올린 뒤 finish를 부른다(true). 올릴 것이 없으면 아무것도 하지 않는다(false).
    // 올리는 중에 다시 부르면 기다리지 않고 바로 끝낸다.
    @discardableResult
    func pushThenClose(_ finish: @escaping () -> Void) -> Bool {
        if let overlay = closingOverlay {
            overlay.skip()
            return true
        }
        guard syncActive, pushPending, let sync else { return false }
        pushTimer?.invalidate()
        leaveTimer?.invalidate()
        pushPending = false

        let overlay = ClosingOverlay(frame: window.contentView!.bounds)
        overlay.autoresizingMask = [.width, .height]
        overlay.applyColors(panel: color("panel", .windowBackgroundColor), foreground: color("foreground", .labelColor), muted: color("muted", .secondaryLabelColor))
        window.contentView!.addSubview(overlay)
        closingOverlay = overlay

        var done = false
        func end() {
            if done { return }
            done = true
            overlay.removeFromSuperview()
            closingOverlay = nil
            finish()
        }
        overlay.onSkip = { end() }
        DispatchQueue.main.asyncAfter(deadline: .now() + AppDelegate.closingPushLimit) { end() }
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try sync.commitAndPush() }
            DispatchQueue.main.async {
                guard !done else { return }
                if case .failure(let error) = result {
                    // 못 올린 까닭을 잠깐 보여 주고 닫는다. 커밋은 남아 있으므로 다음에 켤 때 올라간다.
                    overlay.title.stringValue = "글을 올리지 못했습니다"
                    overlay.detail.stringValue = ((error as? GitSyncError)?.message ?? error.localizedDescription) + "\n다음에 켤 때 다시 올립니다."
                    DispatchQueue.main.asyncAfter(deadline: .now() + 3) { end() }
                } else {
                    end()
                }
            }
        }
        return true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if closingPushDone { return .terminateNow }
        let handled = pushThenClose { [weak self] in
            self?.closingPushDone = true
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        return handled ? .terminateLater : .terminateNow
    }
}

// 끝내며 올리는 동안 창을 덮는 판. 덮개 아래의 창은 누를 수 없다.
final class ClosingOverlay: NSView {
    let box = NSView()
    let title = NSTextField(labelWithString: "글을 Git에 올리는 중입니다…")
    let detail = NSTextField(wrappingLabelWithString: "다 올리면 창이 닫힙니다.")
    let progress = NSProgressIndicator()
    let skipButton = NSButton(title: "기다리지 않고 닫기", target: nil, action: nil)
    var onSkip: (() -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.withAlphaComponent(0.6).cgColor
        box.wantsLayer = true
        box.layer?.cornerRadius = 8
        box.layer?.borderWidth = 1
        box.layer?.borderColor = NSColor.separatorColor.cgColor
        title.font = .boldSystemFont(ofSize: 15)
        detail.preferredMaxLayoutWidth = 320
        progress.style = .bar
        progress.isIndeterminate = true
        progress.startAnimation(nil)
        skipButton.target = self
        skipButton.action = #selector(skipPressed)
        skipButton.keyEquivalent = "\u{1b}"
        let stack = NSStackView(views: [title, detail, progress, skipButton])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 18, left: 24, bottom: 18, right: 24)
        stack.translatesAutoresizingMaskIntoConstraints = false
        box.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(stack)
        addSubview(box)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: box.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: box.trailingAnchor),
            stack.topAnchor.constraint(equalTo: box.topAnchor),
            stack.bottomAnchor.constraint(equalTo: box.bottomAnchor),
            box.centerXAnchor.constraint(equalTo: centerXAnchor),
            box.centerYAnchor.constraint(equalTo: centerYAnchor),
            box.widthAnchor.constraint(greaterThanOrEqualToConstant: 320),
            progress.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -48),
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("코드에서만 만든다")
    }

    func applyColors(panel: NSColor, foreground: NSColor, muted: NSColor) {
        box.layer?.backgroundColor = panel.cgColor
        title.textColor = foreground
        detail.textColor = muted
    }

    func skip() { onSkip?() }

    @objc func skipPressed() { skip() }

    // 덮개 아래로 누르기가 지나가지 않게 한다.
    override func mouseDown(with event: NSEvent) {}
    override func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point) ?? (frame.contains(point) ? self : nil)
    }
}
