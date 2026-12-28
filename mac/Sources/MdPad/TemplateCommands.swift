import AppKit
import MdPadCore

// 글 폴더의 _templates/에서 템플릿을 골라 넣는다. Windows의 PickTemplate과 같다.
extension AppDelegate {
    // Return은 커서 자리에, Shift+Return은 문서 맨 아래에 구분선과 함께 넣는다.
    @objc func insertTemplate() {
        if editor.readOnly {
            notice("이미지에는 템플릿을 넣을 수 없습니다.")
            return
        }

        let notes = NotesFolder.current.path
        let templates = Templates.list(notes)
        if templates.isEmpty {
            // 템플릿이 없으면 샘플이나 작품 분석 틀을 만들어 바로 써 보거나 고쳐 쓰게 한다.
            let items = [
                PickerItem("샘플 템플릿 만들고 바로 넣기 (\(Templates.sampleFileName))", "\(Templates.folderName)/\(Templates.sampleFileName)을 만들어 지금 문서에 넣음", "insert", words: "샘플 생성 게임 메모"),
                PickerItem("샘플 템플릿 만들고 편집하기 (\(Templates.sampleFileName))", "\(Templates.folderName)/\(Templates.sampleFileName)을 만들어 편집기로 엶", "open", words: "샘플 생성 편집 게임 메모"),
                PickerItem("작품 분석 틀 만들고 바로 넣기 (\(Templates.analysisName).md)", "\(Templates.folderName)/\(Templates.analysisName).md를 만들어 지금 문서에 넣음", "analysis", words: "작품 분석 생성"),
            ]
            picker.open("템플릿 없음 (\(Templates.folder(notes))에 .md 파일을 두세요)", items: items) { [unowned self] item, _ in
                guard let action = item?.value as? String else { return }
                let name = action == "analysis" ? Templates.analysisName : Templates.sampleName
                guard let sample = createSampleTemplate(name) else { return }
                if action == "open" {
                    _ = goToFile(URL(fileURLWithPath: sample))
                    return
                }
                insertTemplateFile(sample, name + ".md", appendAtBottom: picker.acceptedWithShift)
            }
            return
        }

        var items = templates.map { PickerItem($0.name, $0.preview, $0, words: $0.relativePath) }
        // 아직 없는 기본 템플릿은 고르면 _templates/에 만들고 넣는다. 만든 뒤에는 마음대로 고쳐 쓴다.
        for name in Templates.builtIn where !templates.contains(where: { $0.name.compare(name, options: .caseInsensitive) == .orderedSame }) {
            items.append(PickerItem(name, "기본 템플릿 · 고르면 만들어 넣습니다", name))
        }
        picker.open("템플릿 넣기 · Return 커서 자리 · Shift+Return 문서 아래에 추가", items: items) { [unowned self] item, _ in
            if let name = item?.value as? String, let created = createSampleTemplate(name) {
                insertTemplateFile(created, name + ".md", appendAtBottom: picker.acceptedWithShift)
                return
            }
            guard let entry = item?.value as? TemplateEntry else { return }
            insertTemplateFile(entry.fullPath, entry.relativePath, appendAtBottom: picker.acceptedWithShift)
        }
    }

    func insertTemplateFile(_ path: String, _ shown: String, appendAtBottom: Bool) {
        guard let raw = Templates.read(path) else {
            notice("템플릿을 읽을 수 없습니다: \(shown)")
            return
        }
        insertRendered(Templates.render(raw, Date(), newline: editor.newline), appendAtBottom: appendAtBottom)
    }

    // 넣은 뒤 바로 이어 쓰도록 입력 모드로 둔다. 실행 취소 한 번으로 되돌아간다.
    @discardableResult
    func insertRendered(_ rendered: String, appendAtBottom: Bool) -> Bool {
        if view.hasMarkedText() { view.unmarkText() }
        guard externalEdit({ Templates.insert(editor, rendered, appendAtBottom: appendAtBottom) }) else {
            notice("읽기 전용 문서에는 넣을 수 없습니다.")
            return false
        }
        afterFormat(enterInsert: true)
        return true
    }

    func createSampleTemplate(_ name: String = Templates.sampleName) -> String? {
        do {
            let path = try Templates.createSample(NotesFolder.ensure().path, name: name)
            pushLater(path)
            refreshSidebarFiles()
            return path
        } catch {
            notice("샘플 템플릿을 만들 수 없습니다. \(error.localizedDescription)")
            return nil
        }
    }

    // 앱 밖에서 파일이 생기거나 바뀌었을 때 사이드바를 새로 고친다.
    func refreshSidebarFiles() {
        guard isSidebarOpen else { return }
        sidebarPane.sidebar.tree.refresh()
        sidebarPane.sync()
    }
}
