import AppKit

// 미리보기를 글 작성 창 옆 칸에 두거나 따로 띄운 창에 둔다. 같은 미리보기(WKWebView)를 옮겨 붙이므로
// 커서 따라가기, 두 번 눌러 옮기기, 링크 따라가기가 어느 쪽에서나 그대로이고 스크롤 자리도 남는다.
extension AppDelegate {
    static let previewDetachedKey = "PreviewDetached"
    static let previewWindowFrameName = "MdPadPreview"

    @objc func togglePreviewWindow() {
        setPreviewDetached(!previewDetached)
        UserDefaults.standard.set(previewDetached, forKey: AppDelegate.previewDetachedKey)
        notice(previewDetached ? "미리보기를 따로 띄웠습니다." : "미리보기를 글 옆에 붙였습니다.")
    }

    func setPreviewDetached(_ detached: Bool) {
        previewDetached = detached
        previewWindowMenuItem.state = detached ? .on : .off
        placePreview()
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(view)
    }

    // 미리보기는 켜져 있고 집중 모드가 아닐 때 보인다. 따로 띄웠으면 그 창을 보이고 숨긴다.
    func placePreview() {
        let visible = previewShown && !isZen
        if previewDetached {
            let holder = previewWindow ?? makePreviewWindow()
            if preview.window !== holder {
                if preview.superview === mainSplit {
                    if !preview.isHidden { previewWidthBeforeHiding = preview.frame.width }
                    mainSplit.removeArrangedSubview(preview)
                }
                preview.removeFromSuperview()
                preview.isHidden = false
                holder.contentView = preview
            }
            if visible {
                holder.orderFront(nil)
                renderPreview()
            } else {
                holder.orderOut(nil)
            }
            return
        }

        if let holder = previewWindow, preview.window === holder {
            holder.orderOut(nil)
            holder.contentView = NSView()
            // 숨긴 채로 붙인다. 떼어 둔 동안 창 크기가 바뀌었을 수 있으므로 앞서 쓰던 폭이 아니라 글과 반씩 나눈다.
            preview.isHidden = true
            previewWidthBeforeHiding = 0
            mainSplit.addArrangedSubview(preview)
        }
        showPreviewPane(visible)
    }

    func makePreviewWindow() -> NSWindow {
        let holder = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 640, height: 600),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        holder.isReleasedWhenClosed = false
        holder.delegate = self
        holder.minSize = NSSize(width: 240, height: 200)

        // 처음에는 글 작성 창 오른쪽에 둔다. 그다음부터는 옮겨 둔 자리와 크기를 기억한다.
        let beside = NSRect(x: window.frame.maxX + 8, y: window.frame.minY, width: 640, height: window.frame.height)
        holder.setFrame(holder.constrainFrameRect(beside, to: window.screen), display: false)
        holder.setFrameAutosaveName(AppDelegate.previewWindowFrameName)
        previewWindow = holder
        updateTitle()
        return holder
    }

    // 글 작성 창을 닫으면 미리보기 창도 닫는다. 그래야 마지막 창이 닫혀 앱이 끝난다.
    func windowWillClose(_ notification: Notification) {
        if (notification.object as? NSWindow) === window { previewWindow?.close() }
    }
}
