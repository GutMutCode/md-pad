import Foundation

// 키를 쓰는 곳. 단축키 찾기 창은 지금 있는 곳의 키를 먼저 보여 준다.
public enum KeyPlace {
    case editor
    case findBar
    case picker
    case sidebar
}

// 단축키 표의 한 줄. 여러 키는 |로 나누고, 모두 같은 일을 한다.
// keys는 언제나 쓰는 키(macOS 기호로 적는다), vim은 Vim 모드의 키, arg는 Vim 키 뒤에 이어서 누르는 것, words는 찾을 때만 보는 다른 이름이다.
// command가 있으면 찾기 창의 Return이 그 앱 명령(셀렉터 이름)을 실행하고, 없으면 첫 Vim 키를 누른 것과 같다.
// keysInVim은 Vim 모드에서 keys의 뜻이 다를 때 대신 보여 줄 글이다. range는 d 같은 연산자 뒤의 안내에도 보여 줄 움직임이다.
// runs가 false면 그 자리에서 눌러도 뜻이 달라 실행하지 않는다.
public struct KeyEntry {
    public let action: String
    public let keys: String
    public let vim: String
    public let words: String
    public let command: String?
    public let place: KeyPlace
    public let arg: String
    public let keysInVim: String?
    public let range: Bool
    public let runs: Bool

    init(_ action: String, _ keys: String = "", vim: String = "", words: String = "", command: String? = nil, place: KeyPlace = .editor, arg: String = "", keysInVim: String? = nil, range: Bool = false, runs: Bool = true) {
        self.action = action
        self.keys = keys
        self.vim = vim
        self.words = words
        self.command = command
        self.place = place
        self.arg = arg
        self.keysInVim = keysInVim
        self.range = range
        self.runs = runs
    }

    static let noKey = "키 없음"

    public var vimKeys: [String] { vim.split(separator: "|").map(String.init) }
    public var alwaysKeys: [String] { keys.split(separator: "|").map(String.init) }

    // Vim을 쓰지 않으면 누를 키도 실행할 명령도 없는 줄은 보여 주지 않는다.
    public func shown(in vimMode: Bool) -> Bool {
        vimMode || !keys.isEmpty || command != nil
    }

    public func keysText(_ vimMode: Bool) -> String {
        var list: [String] = []
        if vimMode {
            list += vimKeys.map { arg.isEmpty ? $0 : "\($0) + \(arg)" }
            list += (keysInVim ?? keys).split(separator: "|").map(String.init)
        } else {
            list += alwaysKeys
        }
        return list.isEmpty ? KeyEntry.noKey : list.joined(separator: " · ")
    }
}

// 다음 키 안내의 한 칸.
public struct KeyHint: Equatable {
    public let keys: String
    public let label: String
}

// 단축키 표. 단축키 찾기 창과 다음 키 안내가 모두 이 표를 본다. Windows의 KeyGuide.cs와 같은 표이고, 앱의 키만 macOS의 키다.
// 키를 더하거나 바꾸면 여기에도 적는다. 빠뜨리면 자체 검사가 알려 준다.
public enum KeyGuide {
    public static let searchTitle = "단축키 찾기 · 하고 싶은 일을 입력하세요 · Return으로 바로 실행"

    static let operators = ["d", "c", "y", ">", "<", "ys"]

    // 다음 키를 고르는 묶음의 이름.
    static let groupNames: [String: String] = [
        "Space": "명령", "Space m": "Space와 같은 명령", "Space s": "구역·찾기", "Space f": "파일", "Space b": "문서",
        "Space l": "링크", "Space t": "켜고 끄기", "Space u": "집중 모드", "Space q": "끝내기", "Space o": "사이드바", "g": "이동·링크", "z": "접기·화면",
        "[": "이전으로", "]": "다음으로", "Z": "닫기", "Ctrl+W": "칸 나누기·옮기기", "Space w": "칸", "Space n": "글 폴더", "d": "지울 범위", "c": "바꿀 범위", "y": "복사할 범위",
        ">": "들여쓸 범위", "<": "내어쓸 범위", "ys": "감쌀 범위", "i": "안쪽 범위", "a": "바깥쪽 범위",
    ]

    // 목록 없이 글자 하나를 기다릴 때 하는 말.
    static let prompts: [String: String] = [
        "f": "찾아갈 글자를 누르세요", "F": "뒤로 찾아갈 글자를 누르세요", "t": "찾을 글자를 누르세요. 그 바로 앞에 멈춥니다",
        "T": "뒤로 찾을 글자를 누르세요. 그 바로 뒤에 멈춥니다", "r": "새 글자를 누르세요", "m": "마크 이름을 누르세요 (a~z)",
        "'": "갈 마크 이름을 누르세요. 그 줄로 갑니다", "`": "갈 마크 이름을 누르세요. 그 자리로 갑니다", "ds": "지울 둘레 글자를 누르세요",
        "cs": "바꿀 둘레 글자를 누르세요", "cs 새 글자": "새 둘레 글자를 누르세요", "ys 글자": "감쌀 글자를 누르세요",
    ]

    static let surroundHints = [
        KeyHint(keys: "( [ {", label: "안쪽에 공백을 넣어 감싸기"),
        KeyHint(keys: ") ] } < >", label: "붙여서 감싸기"),
        KeyHint(keys: "b B r a", label: ") } ] > 와 같음"),
        KeyHint(keys: "* _ `", label: "그 글자로 양쪽 감싸기"),
    ]

    public static let entries: [KeyEntry] = [
        // 파일
        KeyEntry("새 문서", "⌘N", vim: "Space b N|:enew", words: "새로 만들기 새 파일 new", command: "newDocument"),
        KeyEntry("파일 열기", "⌘O", vim: ":e 경로", words: "불러오기 open", command: "showOpenPanel"),
        KeyEntry("저장", "⌘S", vim: "Space f s|:w", words: "save", command: "saveDocument"),
        KeyEntry("다른 이름으로 저장", "⇧⌘S", vim: "Space f S", words: "새 이름 save as", command: "saveDocumentAs"),
        KeyEntry("모두 저장", vim: ":wa", words: "save all"),
        KeyEntry("파일 찾기", "⌘P", vim: "Space Space|Space .|Space f f", words: "파일 열기 find file", command: "pickFile"),
        KeyEntry("최근 파일", "⌘E", vim: "Space f r", words: "recent", command: "pickRecentFile"),
        KeyEntry("끝내기", "⌘Q", vim: "Space q q", words: "창 닫기 종료 exit quit", command: "terminate:"),
        KeyEntry("저장하고 닫기", vim: ":wq|:x|ZZ", words: "끝내기 quit"),
        KeyEntry("칸 닫기, 칸이 하나면 문서 닫기 (저장 안 했으면 알려 줌)", vim: ":q", words: "끝내기 quit 창"),
        KeyEntry("저장하지 않고 닫기", vim: ":q!|ZQ", words: "버리기 끝내기 quit"),
        KeyEntry("모두 저장하고 창 닫기", vim: ":wqa", words: "끝내기 quit"),
        KeyEntry("창 닫기 (저장 안 했으면 알려 줌)", vim: ":qa", words: "끝내기 quit"),
        KeyEntry("저장하지 않고 창 닫기", vim: ":qa!", words: "버리기 끝내기 quit"),

        // 서식
        KeyEntry("굵게", "⌘B", words: "볼드 진하게 강조 bold", command: "bold"),
        KeyEntry("기울임", "⌘I", words: "이탤릭 강조 italic", command: "italic"),
        KeyEntry("링크 넣기", "⌘K", vim: "Space l l", words: "하이퍼링크 주소 url link", command: "insertLink"),

        // 구조 편집
        KeyEntry("아래에 같은 종류 추가", "⌘↩|⌥↩", words: "헤딩 추가 제목 추가 목록 추가 항목 추가 표 행 추가 heading", command: "addSibling"),
        KeyEntry("위에 같은 종류 추가", "⇧⌘↩", words: "헤딩 추가 제목 추가 목록 추가 항목 추가 표 행 추가 heading", command: "addAbove"),
        KeyEntry("하위 제목·항목 추가", "⌥⌘↩", words: "헤딩 추가 목록 추가 서브 자식 heading", command: "addSubheading"),
        KeyEntry("구역 끝에 제목 추가", words: "헤딩 추가 섹션 heading", command: "addHeading"),
        KeyEntry("체크박스 항목 추가", "⌥⇧↩", words: "할 일 체크리스트 todo", command: "addCheckboxItem"),
        KeyEntry("제목으로 바꾸기", "⇧⌘H", vim: "Space h|Space *", words: "헤딩으로 바꾸기 heading 되돌리기", command: "toggleHeading"),
        KeyEntry("목록으로 바꾸기", "⇧⌘L", vim: "Space i", words: "리스트로 바꾸기 항목 불릿 list 되돌리기", command: "toggleListItem"),
        KeyEntry("체크박스 켜고 끄기", "⇧⌘X", vim: "Space x|Enter", words: "할 일 완료 todo", command: "toggleCheckbox"),
        KeyEntry("단계 올리기", "⌥←|⌥H", words: "위계 레벨 헤딩 목록 승격 promote", command: "promote"),
        KeyEntry("단계 내리기", "⌥→|⌥L", words: "위계 레벨 헤딩 목록 강등 demote", command: "demote"),
        KeyEntry("하위까지 단계 올리기", "⌥⇧←|⌥⇧H", words: "위계 레벨 헤딩 목록 섹션 promote", command: "promoteWithChildren"),
        KeyEntry("하위까지 단계 내리기", "⌥⇧→|⌥⇧L", words: "위계 레벨 헤딩 목록 섹션 demote", command: "demoteWithChildren"),
        KeyEntry("구역·항목 위로 옮기기", "⌥↑|⌥K", words: "섹션 이동 헤딩 목록 문단 표 행 순서 move", command: "moveUp"),
        KeyEntry("구역·항목 아래로 옮기기", "⌥↓|⌥J", words: "섹션 이동 헤딩 목록 문단 표 행 순서 move", command: "moveDown"),
        KeyEntry("줄만 위로 옮기기", "⌥⇧↑|⌥⇧K", words: "라인 이동 move", command: "moveLineUp"),
        KeyEntry("줄만 아래로 옮기기", "⌥⇧↓|⌥⇧J", words: "라인 이동 move", command: "moveLineDown"),
        KeyEntry("구역 위로 옮기기", vim: "Space s k", words: "섹션 이동 헤딩 move"),
        KeyEntry("구역 아래로 옮기기", vim: "Space s j", words: "섹션 이동 헤딩 move"),
        KeyEntry("구역 단계 올리기", vim: "Space s h", words: "섹션 위계 레벨 promote"),
        KeyEntry("구역 단계 내리기", vim: "Space s l", words: "섹션 위계 레벨 demote"),
        KeyEntry("구역 잘라내기", vim: "Space s d", words: "섹션 지우기 cut"),
        KeyEntry("구역 복사", vim: "Space s y", words: "섹션 copy"),

        // 접기와 구역만 보기
        KeyEntry("이 구역 접기·펴기", "Tab", vim: "za", words: "폴드 섹션 fold", command: "toggleFoldCommand"),
        KeyEntry("문서 전체 접기·펴기", "⇧Tab", vim: "zA", words: "폴드 순환 fold cycle", command: "cycleFoldsCommand"),
        KeyEntry("구역 접기", vim: "zc|zC", words: "폴드 fold close"),
        KeyEntry("한 단계 펴기", vim: "zo", words: "폴드 fold open"),
        KeyEntry("하위까지 펴기", vim: "zO", words: "폴드 fold open"),
        KeyEntry("맨 위 제목만 보기", vim: "zM", words: "모두 접기 폴드 fold"),
        KeyEntry("모두 펴기", vim: "zR", words: "폴드 fold"),
        KeyEntry("커서 줄을 화면 맨 위로", vim: "zt|z Enter", words: "스크롤 화면 굴리기 첫 줄 위 scroll top"),
        KeyEntry("커서 줄을 화면 가운데로", vim: "zz|z.", words: "스크롤 화면 굴리기 중앙 center scroll"),
        KeyEntry("커서 줄을 화면 맨 아래로", vim: "zb|z-", words: "스크롤 화면 굴리기 아래 bottom scroll"),
        KeyEntry("제목을 한 단계 덜 보기", vim: "zm", words: "접기 폴드 fold"),
        KeyEntry("제목을 한 단계 더 보기", vim: "zr", words: "펴기 폴드 fold"),
        KeyEntry("구역만 보기·전체 보기", "⇧⌘N", words: "좁혀 보기 섹션 narrow widen", command: "toggleNarrow"),
        KeyEntry("구역만 보기", vim: "zn|Space s n", words: "좁혀 보기 섹션 narrow"),
        KeyEntry("전체 보기", vim: "zN|Space s N", words: "구역만 보기 끝내기 widen"),

        // 찾기
        KeyEntry("문서에서 찾기", "⌘F", words: "검색 찾기 막대 search find", command: "find"),
        KeyEntry("찾아 바꾸기", "⌥⌘F", vim: "Space s R", words: "치환 replace", command: "findReplace"),
        KeyEntry("다음 찾은 곳", "⌘G", words: "검색 next", command: "findNext"),
        KeyEntry("이전 찾은 곳", "⇧⌘G", words: "검색 previous", command: "findPrevious"),
        KeyEntry("제목으로 이동", "⇧⌘O", vim: "Space m .|Space s i", words: "헤딩 목차 개요 heading outline", command: "pickHeading"),
        KeyEntry("폴더에서 찾기", "⇧⌘F", vim: "Space /|Space s p", words: "전체 검색 작업 폴더 프로젝트 grep search", command: "pickFolderSearch"),
        KeyEntry("구역을 새 노트로 빼기", "⌥⌘E", vim: "Space n e", words: "섹션 분리 떼어 내기 나누기 질문 extract refile split", command: "extractNote"),
        KeyEntry("이 노트를 가리키는 노트", "⌥⌘B", vim: "Space n b", words: "백링크 역링크 거꾸로 링크 backlinks references", command: "pickBacklink"),
        KeyEntry("빈 체크박스 모아 보기", "⌥⌘Q", vim: "Space n q", words: "답하지 않은 질문 할 일 체크리스트 todo open questions agenda", command: "pickOpenCheckbox"),
        KeyEntry("읽기 메모 남기기", "⌥⌘R", vim: "Space n r", words: "읽다가 걸린 곳 퇴고 주석 코멘트 review comment remark", command: "addReadingNote"),
        KeyEntry("읽기 메모 모아 보기", "⌥⇧⌘R", vim: "Space n R", words: "읽다가 걸린 곳 퇴고 주석 코멘트 review comments", command: "pickReadingNote"),
        KeyEntry("설정에서 찾기", "⌥⌘S", vim: "Space n s", words: "세계관 용어 인물 단어 뜻 정의 setting glossary definition", command: "pickSetting"),
        KeyEntry("장면의 버전 남기기", "⌥⌘V", vim: "Space n v", words: "초안 고쳐 쓰기 전 백업 저장 version draft snapshot", command: "saveVersion"),
        KeyEntry("장면의 버전과 견주기", "⌥⇧⌘V", vim: "Space n V", words: "초안 비교 나란히 다른 곳 version compare diff", command: "compareVersion"),
        KeyEntry("글쓰기 규칙 띄우기·닫기", "⌥⌘G", vim: "Space n g", words: "문장 기준 원칙 체크리스트 옆에 rules guide checklist", command: "toggleRules"),
        KeyEntry("줄 찾기", "⌥⌘L", vim: "Space s s|Space s b", words: "검색 line search", command: "pickLine"),
        KeyEntry("아래로 찾기", vim: "/", words: "검색 search"),
        KeyEntry("위로 찾기", vim: "?", words: "검색 search"),
        KeyEntry("다음 찾은 곳으로", vim: "n", words: "검색 next", range: true),
        KeyEntry("이전 찾은 곳으로", vim: "N", words: "검색 previous", range: true),
        KeyEntry("커서의 단어 아래로 찾기", vim: "*", words: "검색 word"),
        KeyEntry("커서의 단어 위로 찾기", vim: "#", words: "검색 word"),
        KeyEntry("찾은 곳 표시 지우기", vim: "Esc|:noh", words: "하이라이트 검색 highlight"),
        KeyEntry("지금 줄이나 고른 줄에서 바꾸기", vim: ":s/옛/새/", words: "치환 찾아 바꾸기 replace substitute"),
        KeyEntry("문서 전체에서 바꾸기", vim: ":%s/옛/새/g", words: "치환 찾아 바꾸기 replace substitute"),
        KeyEntry("줄 범위에서 바꾸기", vim: ":2,5s/옛/새/", words: "치환 찾아 바꾸기 replace substitute"),

        // 문서
        KeyEntry("문서 목록", "⇧⌘B", vim: "Space ,|Space b b|:ls", words: "탭 버퍼 buffer", command: "pickDocument"),
        KeyEntry("다음 문서", "⌃Tab", vim: "L|]b|Space b n|Space b ]|:bn", words: "탭 버퍼 next", command: "nextDocument"),
        KeyEntry("이전 문서", "⌃⇧Tab", vim: "H|[b|Space b p|Space b [|:bp", words: "탭 버퍼 previous", command: "previousDocument"),
        KeyEntry("바로 전 문서", vim: "Space `", words: "탭 버퍼 전환"),
        KeyEntry("문서 닫기", "⌘W", vim: "Space b d|Space b k|:bd", words: "탭 닫기 버퍼 close", command: "closeCurrentDocument"),
        KeyEntry("저장하지 않고 문서 닫기", vim: ":bd!", words: "버리기 탭 닫기"),
        KeyEntry("다른 문서 모두 닫기", vim: "Space b O", words: "탭 정리 나머지 버퍼 close other kill", command: "closeOtherDocuments"),
        KeyEntry("모든 문서 닫기", vim: "Space b K", words: "탭 정리 전부 버퍼 close all kill", command: "closeAllDocuments"),

        // 보기
        KeyEntry("글자 크게", "⌘=", words: "글자 크기 확대 폰트 zoom font", command: "increaseFontSize"),
        KeyEntry("글자 작게", "⌘-", words: "글자 크기 축소 폰트 zoom font", command: "decreaseFontSize"),
        KeyEntry("기본 글자 크기", "⌘0", words: "글자 크기 되돌리기 폰트 zoom font", command: "resetFontSize"),
        KeyEntry("설정 (글 폴더, Git 동기화)", "⌘,", words: "설정 환경설정 preferences settings 글 폴더 git 동기화 원격 저장소 sync", command: "showSyncSetup"),
        KeyEntry("오늘 노트 열기", "⇧⌘D", vim: "Space n d", words: "날짜 노트 하루 일기 데일리 저널 daily journal today", command: "openTodayNote"),
        KeyEntry("제목으로 새 노트", "⇧⌘M", vim: "Space n n", words: "새 파일 새 글 메모 씨앗 만들기 캡처 capture new note", command: "newNote"),
        KeyEntry("글 폴더 열기", "⌥⌘N", vim: "Space n o", words: "노트 기본 폴더 홈 사이드바 notes home", command: "openNotesFolder"),
        KeyEntry("템플릿 넣기", "⇧⌘T", vim: "Space n t", words: "틀 스니펫 블록 삽입 양식 snippet template", command: "insertTemplate"),
        KeyEntry("시작 대시보드", words: "홈 시작 화면 대시보드 dashboard home", command: "showDashboard"),
        KeyEntry("지난 세션 이어하기", words: "마지막 기록 세션 복원 restore session", command: "restoreSavedSession"),
        KeyEntry("파일 사이드바", "⇧⌘E", vim: "Space e|Space o p", words: "파일 탐색기 트리 폴더 explorer treemacs neotree", command: "toggleSidebarPane"),
        // 칸: 한 창 안에서 편집기를 나눈다(Vim의 창). 칸마다 다른 문서를 띄우거나 같은 문서를 함께 띄운다.
        KeyEntry("칸을 좌우로 나누기", vim: "Ctrl+W v|Space w v|:vs", words: "창 분할 세로 나란히 옆 split vsplit window", command: "splitPaneRight"),
        KeyEntry("칸을 위아래로 나누기", vim: "Ctrl+W s|Space w s|:sp", words: "창 분할 가로 split window", command: "splitPaneDown"),
        KeyEntry("새 칸에 파일 열기", vim: ":vs 경로|:sp 경로", words: "창 분할 열기 split open"),
        KeyEntry("새 칸에 새 문서", vim: ":vnew|:new", words: "창 분할 새로 만들기 split new"),
        KeyEntry("왼쪽 칸으로, 맨 왼쪽이면 사이드바로", vim: "Ctrl+H|Ctrl+W h|Space w h", words: "창 이동 포커스 파일 탐색기 window left"),
        KeyEntry("아래 칸으로", vim: "Ctrl+J|Ctrl+W j|Space w j", words: "창 이동 포커스 window down"),
        KeyEntry("위 칸으로", vim: "Ctrl+K|Ctrl+W k|Space w k", words: "창 이동 포커스 window up"),
        KeyEntry("오른쪽 칸으로", vim: "Ctrl+L|Ctrl+W l|Space w l", words: "창 이동 포커스 window right"),
        KeyEntry("다음 칸으로", vim: "Ctrl+W w|Space w w", words: "창 이동 차례 window next"),
        KeyEntry("이전 칸으로", vim: "Ctrl+W W|Space w W", words: "창 이동 차례 window previous"),
        KeyEntry("바로 전 칸으로", vim: "Ctrl+W p|Space w p", words: "창 이동 window previous"),
        KeyEntry("칸 닫기, 마지막 칸이면 :q", vim: "Ctrl+W q|Space w q", words: "창 끝내기 window quit"),
        KeyEntry("칸 닫기", vim: "Ctrl+W c|Space w c|Space w d|:close", words: "창 window close delete", command: "closePaneCommand"),
        KeyEntry("이 칸만 남기기", vim: "Ctrl+W o|Space w o|:only", words: "창 다른 칸 모두 닫기 window only", command: "onlyPaneCommand"),
        KeyEntry("칸 크기 똑같이 맞추기", vim: "Ctrl+W =|Space w =", words: "창 크기 균등 window equal balance", command: "equalizePanesCommand"),
        KeyEntry("전체 화면 집중 모드", "⌃⌘F", vim: "Space t Z", words: "젠 글쓰기 zen fullscreen F11 fn F 지구본 globe", command: "zenFullscreenMenu"),
        KeyEntry("집중 모드", "⌃⌘↩", vim: "Space t z|Space u z", words: "젠 글쓰기 zen", command: "zenMenu"),
        KeyEntry("테마 고르기", vim: "Space t c", words: "색 컬러 colorscheme theme tokyonight catppuccin 다크 어두운 밝은 dark light", command: "pickTheme"),
        KeyEntry("줄 번호 켜고 끄기", vim: "Space t l|:set nu!", words: "줄번호 행 번호 line number nu", command: "toggleLineNumbers"),
        KeyEntry("상대 줄 번호 켜고 끄기", vim: "Space t r|:set rnu!", words: "줄번호 상대 거리 relative number rnu", command: "toggleRelativeLineNumbers"),
        KeyEntry("줄 번호 켜기·끄기", vim: ":set nu|:set nonu", words: "줄번호 number nonumber"),
        KeyEntry("상대 줄 번호 켜기·끄기", vim: ":set rnu|:set nornu", words: "줄번호 상대 relativenumber norelativenumber"),
        KeyEntry("편집기에서 제목 크게 보기 켜고 끄기", vim: "Space t h", words: "제목 헤딩 크기 글꼴 doom 라이브 미리보기 heading size scale", command: "toggleHeadingSize"),
        KeyEntry("꾸밈 기호 숨기기 켜고 끄기", vim: "Space t m", words: "별표 백틱 링크 주소 마크업 숨김 doom org-appear 라이브 미리보기 hide markup", command: "toggleHideMarkup"),
        KeyEntry("글 속 이미지 보기 켜고 끄기", vim: "Space t i", words: "그림 사진 이미지 인라인 라이브 미리보기 image picture inline", command: "toggleImages"),
        KeyEntry("Vim 모드 켜고 끄기", words: "빔 vi vim", command: "toggleVim"),
        KeyEntry("단축키 찾기", "F1|⇧⌘P", vim: "Space ?|Space :|:help|:h", words: "도움말 명령 키 목록 help command palette", command: "keySearch"),

        // 기본 편집
        KeyEntry("실행 취소", "⌘Z", vim: "u", words: "되돌리기 undo", command: "undo:"),
        KeyEntry("다시 실행", "⇧⌘Z", vim: "Ctrl+R", words: "되돌린 것 다시 redo", command: "redo:"),
        KeyEntry("잘라내기", "⌘X", words: "cut", command: "cut:"),
        KeyEntry("복사", "⌘C", words: "copy", command: "copy:"),
        KeyEntry("붙여넣기", "⌘V", words: "paste", command: "paste:"),
        KeyEntry("모두 선택", "⌘A", words: "전체 선택 select all", command: "selectAll:"),

        // Vim: 움직이기
        KeyEntry("왼쪽으로", vim: "h", words: "이동 커서"),
        KeyEntry("아래로", vim: "j", words: "이동 커서"),
        KeyEntry("위로", vim: "k", words: "이동 커서"),
        KeyEntry("오른쪽으로", vim: "l", words: "이동 커서"),
        KeyEntry("다음 단어로", vim: "w", words: "이동 word", range: true),
        KeyEntry("이전 단어로", vim: "b", words: "이동 word", range: true),
        KeyEntry("단어 끝으로", vim: "e", words: "이동 word", range: true),
        KeyEntry("공백까지 건너뛰어 다음 단어로", vim: "W", words: "이동 word"),
        KeyEntry("공백까지 건너뛰어 이전 단어로", vim: "B", words: "이동 word"),
        KeyEntry("공백까지 건너뛰어 단어 끝으로", vim: "E", words: "이동 word"),
        KeyEntry("줄 맨 앞으로", vim: "0", words: "이동 home", range: true),
        KeyEntry("줄의 글 시작으로", vim: "^", words: "이동", range: true),
        KeyEntry("줄 끝으로", vim: "$", words: "이동 end", range: true),
        KeyEntry("문서 맨 위로", vim: "gg", words: "이동 처음", range: true),
        KeyEntry("문서 맨 아래로", vim: "G", words: "이동 끝", range: true),
        KeyEntry("줄 번호로 이동", vim: ":숫자", words: "line goto"),
        KeyEntry("짝 괄호로", vim: "%", words: "이동 괄호 짝 match bracket paren", range: true),
        KeyEntry("다음 문단으로", vim: "}", words: "이동 paragraph", range: true),
        KeyEntry("이전 문단으로", vim: "{", words: "이동 paragraph", range: true),
        KeyEntry("이 줄에서 글자 찾아가기", vim: "f", words: "이동", arg: "글자", range: true),
        KeyEntry("이 줄에서 글자 뒤로 찾아가기", vim: "F", words: "이동", arg: "글자"),
        KeyEntry("글자 바로 앞까지", vim: "t", words: "이동", arg: "글자", range: true),
        KeyEntry("뒤로 글자 바로 뒤까지", vim: "T", words: "이동", arg: "글자"),
        KeyEntry("글자 찾기 되풀이", vim: ";", words: "이동 repeat"),
        KeyEntry("글자 찾기 거꾸로 되풀이", vim: ",", words: "이동 repeat"),
        KeyEntry("긴 줄 안에서 화면 줄 아래로", vim: "gj", words: "이동 줄바꿈"),
        KeyEntry("긴 줄 안에서 화면 줄 위로", vim: "gk", words: "이동 줄바꿈"),
        KeyEntry("반 화면 아래로", vim: "Ctrl+D", words: "이동 스크롤 scroll"),
        KeyEntry("반 화면 위로", vim: "Ctrl+U", words: "이동 스크롤 scroll"),
        KeyEntry("다음 제목으로", vim: "]]", words: "이동 헤딩 heading"),
        KeyEntry("이전 제목으로", vim: "[[", words: "이동 헤딩 heading"),
        KeyEntry("같은 단계의 다음 제목으로", vim: "]h", words: "이동 헤딩 heading"),
        KeyEntry("같은 단계의 이전 제목으로", vim: "[h", words: "이동 헤딩 heading"),
        KeyEntry("상위 제목으로", vim: "gh", words: "이동 부모 헤딩 heading"),
        KeyEntry("점프 뒤로", vim: "Ctrl+O", words: "돌아가기 이전 위치 jump"),
        KeyEntry("점프 앞으로", vim: "Ctrl+I", words: "다음 위치 jump"),
        KeyEntry("점프 목록", vim: "Space s J", words: "jump"),
        KeyEntry("마크 표시", vim: "m", words: "책갈피 위치 기억 mark", arg: "글자"),
        KeyEntry("마크 자리로", vim: "`", words: "책갈피 mark", arg: "글자"),
        KeyEntry("마크 줄로", vim: "'", words: "책갈피 mark", arg: "글자"),
        KeyEntry("마크 목록", vim: "Space s r", words: "책갈피 mark"),
        KeyEntry("커서 위의 링크 따라가기", vim: "gx|gf|Enter", words: "링크 열기 브라우저 파일 link url"),

        // Vim: 입력과 편집
        KeyEntry("커서 앞에서 입력", vim: "i", words: "입력 모드 insert"),
        KeyEntry("커서 뒤에서 입력", vim: "a", words: "입력 모드 insert append"),
        KeyEntry("줄의 글 앞에서 입력", vim: "I", words: "입력 모드 insert"),
        KeyEntry("줄 끝에서 입력", vim: "A", words: "입력 모드 insert append"),
        KeyEntry("아래에 새 줄을 열어 입력", vim: "o", words: "입력 모드 insert"),
        KeyEntry("위에 새 줄을 열어 입력", vim: "O", words: "입력 모드 insert"),
        KeyEntry("입력 끝내기", vim: "Esc|Ctrl+[", words: "입력 모드 normal"),
        KeyEntry("글자 지우기", vim: "x", words: "삭제 delete"),
        KeyEntry("앞 글자 지우기", vim: "X", words: "삭제 delete"),
        KeyEntry("글자 지우고 입력", vim: "s", words: "바꾸기"),
        KeyEntry("줄 지우고 입력", vim: "cc|S", words: "바꾸기"),
        KeyEntry("글자 하나 바꾸기", vim: "r", words: "교체 replace", arg: "글자"),
        KeyEntry("줄 합치기", vim: "J", words: "join"),
        KeyEntry("대소문자 바꾸기", vim: "~", words: "case"),
        KeyEntry("줄 끝까지 지우기", vim: "D", words: "삭제 delete"),
        KeyEntry("줄 끝까지 지우고 입력", vim: "C", words: "바꾸기 change"),
        KeyEntry("줄 지우기", vim: "dd", words: "삭제 delete"),
        KeyEntry("줄 복사", vim: "yy|Y", words: "copy yank"),
        KeyEntry("커서 뒤에 붙여넣기", vim: "p", words: "paste"),
        KeyEntry("커서 앞에 붙여넣기", vim: "P", words: "paste"),
        KeyEntry("마지막 변경 되풀이", vim: ".", words: "repeat"),
        KeyEntry("아래에 빈 줄 넣기", vim: "] Space", words: "새 줄 blank"),
        KeyEntry("위에 빈 줄 넣기", vim: "[ Space", words: "새 줄 blank"),
        KeyEntry("단계 내리기·들여쓰기", vim: ">>", words: "위계 레벨 indent demote"),
        KeyEntry("단계 올리기·내어쓰기", vim: "<<", words: "위계 레벨 outdent promote"),
        KeyEntry("범위 지우기", vim: "d", words: "삭제 연산자 delete", arg: "범위"),
        KeyEntry("범위 지우고 입력", vim: "c", words: "바꾸기 연산자 change", arg: "범위"),
        KeyEntry("범위 복사", vim: "y", words: "연산자 copy yank", arg: "범위"),
        KeyEntry("범위 들여쓰기", vim: ">", words: "연산자 indent", arg: "범위"),
        KeyEntry("범위 내어쓰기", vim: "<", words: "연산자 outdent", arg: "범위"),

        // Vim: 범위. d나 v 뒤에 이어서 누른다.
        KeyEntry("범위: 단어", vim: "iw|aw", words: "텍스트 객체 word", runs: false),
        KeyEntry("범위: 공백까지의 단어", vim: "iW|aW", words: "텍스트 객체 word", runs: false),
        KeyEntry("범위: 문단", vim: "ip|ap", words: "텍스트 객체 paragraph", runs: false),
        KeyEntry("범위: 제목이 감싼 구역", vim: "iR|aR", words: "텍스트 객체 헤딩 섹션 section", runs: false),
        KeyEntry("범위: 큰따옴표", vim: "i\"|a\"", words: "텍스트 객체 quote", runs: false),
        KeyEntry("범위: 작은따옴표", vim: "i'|a'", words: "텍스트 객체 quote", runs: false),
        KeyEntry("범위: 백틱", vim: "i`|a`", words: "텍스트 객체 코드 backtick", runs: false),
        KeyEntry("범위: 괄호", vim: "i(|a(|i)|a)|ib|ab", words: "텍스트 객체 paren", runs: false),
        KeyEntry("범위: 대괄호", vim: "i[|a[|i]|a]", words: "텍스트 객체 bracket", runs: false),
        KeyEntry("범위: 중괄호", vim: "i{|a{|i}|a}|iB|aB", words: "텍스트 객체 brace", runs: false),
        KeyEntry("범위: 꺾쇠", vim: "i<|a<|i>|a>", words: "텍스트 객체 angle", runs: false),

        // Vim: 감싸기
        KeyEntry("감싸기", vim: "ys", words: "따옴표 괄호 surround", arg: "범위 + 글자"),
        KeyEntry("줄 전체 감싸기", vim: "yss", words: "따옴표 괄호 surround", arg: "글자"),
        KeyEntry("둘레 글자 바꾸기", vim: "cs", words: "감싸기 따옴표 괄호 surround", arg: "옛 글자 + 새 글자"),
        KeyEntry("둘레 글자 지우기", vim: "ds", words: "감싸기 따옴표 괄호 surround", arg: "글자"),

        // Vim: 고르기
        KeyEntry("글자 단위로 고르기", vim: "v", words: "선택 비주얼 visual"),
        KeyEntry("줄 단위로 고르기", vim: "V", words: "선택 비주얼 visual"),
        KeyEntry("고르는 중: 반대쪽 끝으로", vim: "o", words: "선택 비주얼 visual", runs: false),
        KeyEntry("고르는 중: 고른 글 감싸기", vim: "S", words: "선택 비주얼 surround", arg: "글자", runs: false),
        KeyEntry("고르는 중: 붙여넣은 글로 바꾸기", vim: "p", words: "선택 비주얼 paste", runs: false),

        // 사이드바
        KeyEntry("사이드바: 아래로", "j|↓", place: .sidebar),
        KeyEntry("사이드바: 위로", "k|↑", place: .sidebar),
        KeyEntry("사이드바: 맨 위로", "gg|Home", place: .sidebar),
        KeyEntry("사이드바: 맨 아래로", "G|End", place: .sidebar),
        KeyEntry("사이드바: 폴더 펴기·파일 열기", "l|↩|→", place: .sidebar),
        KeyEntry("사이드바: 폴더 접기·위 폴더로", "h|←", place: .sidebar),
        KeyEntry("사이드바: 폴더 펴고 접기", "Tab", place: .sidebar),
        KeyEntry("사이드바: 위 폴더로 이동", "u", place: .sidebar),
        KeyEntry("사이드바: 위 폴더로 이동하며 접기", "H", place: .sidebar),
        KeyEntry("사이드바: 맨 위 폴더를 한 단계 위로", "⌥⇧H", place: .sidebar),
        KeyEntry("사이드바: 고른 폴더를 맨 위로", "⌥⇧L", place: .sidebar),
        KeyEntry("사이드바: 새로 고침", "gr", words: "refresh", place: .sidebar),
        KeyEntry("사이드바: 숨김 파일 보이기·숨기기", "th", words: "hidden", place: .sidebar),
        KeyEntry("사이드바: 새 파일", "cf", words: "만들기 create", place: .sidebar),
        KeyEntry("사이드바: 새 폴더", "cd", words: "만들기 create", place: .sidebar),
        KeyEntry("사이드바: 이름 바꾸기", "R|F2", words: "rename", place: .sidebar),
        KeyEntry("사이드바: 옮기기", "m", words: "이동 move", place: .sidebar),
        KeyEntry("사이드바: 복사", "yf", words: "copy", place: .sidebar),
        KeyEntry("사이드바: 휴지통으로 보내기", "d|⌦", words: "지우기 삭제 delete", place: .sidebar),
        KeyEntry("사이드바: 전체 경로 복사", "ya", words: "copy path", place: .sidebar),
        KeyEntry("사이드바: 상대 경로 복사", "yr", words: "copy path", place: .sidebar),
        KeyEntry("사이드바: 이름 복사", "yn", words: "copy name", place: .sidebar),
        KeyEntry("사이드바: 편집기로 돌아가기", "Esc|Ctrl+L|Ctrl+W l", place: .sidebar),
        KeyEntry("사이드바: 닫기", "q|Space e", place: .sidebar),
        KeyEntry("사이드바: 단축키 찾기", "?|Space ?", words: "도움말 help", place: .sidebar),

        // 찾기 막대와 찾기 창
        KeyEntry("찾기 막대: 다음으로", "↩", place: .findBar),
        KeyEntry("찾기 막대: 이전으로", "⇧↩", place: .findBar),
        KeyEntry("찾기 막대: 바꿀 글 칸에서 바꾸고 다음으로", "↩", words: "replace", place: .findBar),
        KeyEntry("찾기 막대: 모두 바꾸기", "⌥A", words: "replace all", place: .findBar),
        KeyEntry("찾기 막대: 찾을 글과 바꿀 글 사이 오가기", "Tab", place: .findBar),
        KeyEntry("찾기 막대: 닫기", "Esc", place: .findBar),
        KeyEntry("찾기 창: 다음 후보", "↓|⌃J|⌃N", place: .picker),
        KeyEntry("찾기 창: 이전 후보", "↑|⌃K|⌃P", place: .picker),
        KeyEntry("찾기 창: 10칸 이동", "PageDown|PageUp", place: .picker),
        KeyEntry("찾기 창: 고르기", "↩", place: .picker),
        KeyEntry("찾기 창: 닫기", "Esc", place: .picker),
    ]

    // 단축키 찾기 창의 후보. 지금 쓸 수 있는 키만 보여 주고, 지금 있는 곳의 키를 먼저 둔다.
    public static func items(vim: Bool, here: KeyPlace) -> [PickerItem] {
        let shown = entries.filter { $0.shown(in: vim) }
        return (shown.filter { $0.place == here } + shown.filter { $0.place != here }).map { entry in
            let keys = entry.keysText(vim)
            return PickerItem(entry.action, keys, entry, words: "\(entry.words) \(spelled(keys))")
        }
    }

    // ⌘K처럼 기호로 적은 키를 cmd+k, ctrl+k처럼 글로 입력해도 찾는다. Windows에 익은 손을 위해 ⌘은 Ctrl로, ⌥는 Alt로도 적는다.
    public static func spelled(_ keys: String) -> String {
        let arrows = ["←": "Left", "→": "Right", "↑": "Up", "↓": "Down", "↩": "Return Enter", "⌦": "Delete"]
        var mac: [String] = []
        var windows: [String] = []
        for key in keys.components(separatedBy: " · ") {
            var modifiers: [String] = []
            var windowsModifiers: [String] = []
            var rest = Substring(key)
            while let first = rest.first, "⌃⌥⇧⌘".contains(first) {
                switch first {
                case "⌃": modifiers.append("Ctrl"); windowsModifiers.append("Ctrl")
                case "⌥": modifiers.append("Option"); windowsModifiers.append("Alt")
                case "⇧": modifiers.append("Shift"); windowsModifiers.append("Shift")
                default: modifiers.insert("Cmd", at: 0); windowsModifiers.insert("Ctrl", at: 0)
                }
                rest = rest.dropFirst()
            }
            let named = arrows[String(rest)] ?? String(rest)
            if modifiers.isEmpty && named == String(rest) { continue }
            mac.append((modifiers + [named]).joined(separator: "+"))
            windows.append((windowsModifiers + [named]).joined(separator: "+"))
        }
        return (mac + windows).joined(separator: " ")
    }

    // 다음 키 안내의 제목.
    public static func title(_ group: String) -> String {
        if let prompt = prompts[group] { return prompt }
        return groupNames[group].map { "\(group)  \($0)" } ?? group
    }

    // group까지 눌렀을 때 이어서 누를 수 있는 키. 바로 실행되는 키가 먼저이고, 묶음은 뒤에 … 를 붙인다.
    public static func next(_ group: String) -> [KeyHint] {
        if group == "ys 글자" || group == "cs 새 글자" { return surroundHints }

        var commands: [(key: String, label: String)] = []
        var groups: [(key: String, label: String)] = []
        func isListed(_ key: String) -> Bool { commands.contains { $0.key == key } || groups.contains { $0.key == key } }

        func collect(_ prefix: [String]) {
            for entry in entries where entry.place == .editor {
                for keys in entry.vimKeys where !keys.hasPrefix(":") {
                    let tokens = self.tokens(keys)
                    if tokens.count <= prefix.count || Array(tokens.prefix(prefix.count)) != prefix { continue }

                    let next = tokens[prefix.count]
                    if isListed(next) { continue }

                    if tokens.count == prefix.count + 1 { commands.append((next, entry.action)) }
                    else { groups.append((next, (groupNames[(prefix + [next]).joined(separator: " ")] ?? next) + "…")) }
                }
            }
        }

        collect(tokens(group))

        // Space m은 Space와 같고, 표에 Space m으로 따로 적힌 키만 다르다.
        if group == "Space m" { collect(["Space"]) }

        if operators.contains(group) {
            commands += entries.filter(\.range).map { ($0.vimKeys[0], $0.action) }
            groups.append(("i", groupNames["i"]! + "…"))
            groups.append(("a", groupNames["a"]! + "…"))
        }

        // 같은 일을 하는 키는 한 칸에 모은다. 범위 앞에 붙은 글은 안내의 제목이 말해 주므로 뺀다.
        var order: [String] = []
        var keysByLabel: [String: [String]] = [:]
        for item in commands + groups.filter({ group != "Space m" || $0.key != "m" }) {
            if keysByLabel[item.label] == nil { order.append(item.label) }
            keysByLabel[item.label, default: []].append(item.key)
        }
        return order.map { KeyHint(keys: keysByLabel[$0]!.joined(separator: " "), label: $0.replacingOccurrences(of: "범위: ", with: "")) }
    }

    // 표에 적힌 키를 하나씩 나눈다. 이름이 있는 키는 공백으로 나누어 적고, 나머지는 글자마다 하나다.
    static func tokens(_ keys: String) -> [String] {
        var result: [String] = []
        for part in keys.split(separator: " ").map(String.init) {
            if ["Space", "Enter", "Esc", "Tab"].contains(part) || (part.count > 1 && part.contains("+")) { result.append(part) }
            else { result += part.map(String.init) }
        }
        return result
    }

    // 표에 적힌 키를 Vim과 사이드바가 받는 글자들로 바꾼다. 글자로 나타낼 수 없는 키가 있으면 nil.
    public static func chars(_ keys: String) -> [Character]? {
        var result: [Character] = []
        for token in tokens(keys) {
            guard let c = token.count == 1 ? token.first : VimMode.namedKey(token) else { return nil }
            result.append(c)
        }
        return result
    }

    // : 명령은 곧바로 실행하지 않고 입력 줄에 넣어 준다. 고쳐 쓸 말은 빼고 명령 부분만 넣는다.
    public static func commandLineText(_ keys: String) -> String {
        String(keys.dropFirst().prefix { $0.isASCII })
    }
}
