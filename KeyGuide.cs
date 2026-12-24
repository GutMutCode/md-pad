using System.Text;
using System.Windows.Documents;
using System.Windows.Input;

namespace MdPad;

// 키를 쓰는 곳. 단축키 찾기 창은 지금 있는 곳의 키를 먼저 보여 준다.
enum KeyPlace { Editor, FindBar, Picker, Sidebar }

// 단축키 표의 한 줄. 여러 키는 |로 나누고, 모두 같은 일을 한다.
// Keys는 언제나 쓰는 키, Vim은 Vim 모드의 키, Arg는 Vim 키 뒤에 이어서 누르는 것, Words는 찾을 때만 보는 다른 이름이다.
// Command가 있으면 찾기 창의 Enter가 그 명령을 실행하고, 없으면 첫 Vim 키를 누른 것과 같다.
// KeysInVim은 Vim 모드에서 Keys의 뜻이 다를 때 대신 보여 줄 글이다. Range는 d 같은 연산자 뒤의 안내에도 보여 줄 움직임이다.
// Runs가 false면 그 자리에서 눌러도 뜻이 달라 실행하지 않는다.
sealed record KeyEntry(
    string Action,
    string Keys = "",
    string Vim = "",
    string Words = "",
    RoutedCommand? Command = null,
    KeyPlace Place = KeyPlace.Editor,
    string Arg = "",
    string? KeysInVim = null,
    bool Range = false,
    bool Runs = true)
{
    const string NoKey = "키 없음";

    public string[] VimKeys => Vim.Split('|', StringSplitOptions.RemoveEmptyEntries);

    public string[] AlwaysKeys => Keys.Split('|', StringSplitOptions.RemoveEmptyEntries);

    // Vim을 쓰지 않으면 누를 키도 실행할 명령도 없는 줄은 보여 주지 않는다.
    public bool ShownIn(bool vim) => vim || Keys.Length > 0 || Command is not null;

    public string KeysText(bool vim)
    {
        var keys = new List<string>();
        if (vim)
        {
            keys.AddRange(VimKeys.Select(key => Arg.Length > 0 ? $"{key} + {Arg}" : key));
            keys.AddRange((KeysInVim ?? Keys).Split('|', StringSplitOptions.RemoveEmptyEntries));
        }
        else
        {
            keys.AddRange(AlwaysKeys);
        }
        return keys.Count > 0 ? string.Join(" · ", keys) : NoKey;
    }
}

// 다음 키 안내의 한 칸.
sealed record KeyHint(string Keys, string Label);

// 단축키 표. 단축키 찾기 창과 다음 키 안내가 모두 이 표를 본다.
// 키를 더하거나 바꾸면 여기에도 적는다. 빠뜨리면 로직 테스트가 알려 준다.
static class KeyGuide
{
    public const string SearchTitle = "단축키 찾기 · 하고 싶은 일을 입력하세요 · Enter로 바로 실행";

    static readonly string[] Operators = ["d", "c", "y", ">", "<", "ys"];

    // 다음 키를 고르는 묶음의 이름.
    static readonly Dictionary<string, string> GroupNames = new()
    {
        ["Space"] = "명령",
        ["Space m"] = "Space와 같은 명령",
        ["Space s"] = "구역·찾기",
        ["Space f"] = "파일",
        ["Space b"] = "문서",
        ["Space l"] = "링크",
        ["Space t"] = "켜고 끄기",
        ["Space u"] = "집중 모드",
        ["Space q"] = "끝내기",
        ["Space o"] = "사이드바",
        ["g"] = "이동·링크",
        ["z"] = "접기·화면",
        ["["] = "이전으로",
        ["]"] = "다음으로",
        ["Z"] = "닫기",
        ["Ctrl+W"] = "칸 나누기·옮기기",
        ["Space w"] = "칸",
        ["Space n"] = "글 폴더",
        ["d"] = "지울 범위",
        ["c"] = "바꿀 범위",
        ["y"] = "복사할 범위",
        [">"] = "들여쓸 범위",
        ["<"] = "내어쓸 범위",
        ["ys"] = "감쌀 범위",
        ["i"] = "안쪽 범위",
        ["a"] = "바깥쪽 범위",
    };

    // 목록 없이 글자 하나를 기다릴 때 하는 말.
    static readonly Dictionary<string, string> Prompts = new()
    {
        ["f"] = "찾아갈 글자를 누르세요",
        ["F"] = "뒤로 찾아갈 글자를 누르세요",
        ["t"] = "찾을 글자를 누르세요. 그 바로 앞에 멈춥니다",
        ["T"] = "뒤로 찾을 글자를 누르세요. 그 바로 뒤에 멈춥니다",
        ["r"] = "새 글자를 누르세요",
        ["m"] = "마크 이름을 누르세요 (a~z)",
        ["'"] = "갈 마크 이름을 누르세요. 그 줄로 갑니다",
        ["`"] = "갈 마크 이름을 누르세요. 그 자리로 갑니다",
        ["ds"] = "지울 둘레 글자를 누르세요",
        ["cs"] = "바꿀 둘레 글자를 누르세요",
        ["cs 새 글자"] = "새 둘레 글자를 누르세요",
        ["ys 글자"] = "감쌀 글자를 누르세요",
    };

    static readonly List<KeyHint> SurroundHints =
    [
        new("( [ {", "안쪽에 공백을 넣어 감싸기"),
        new(") ] } < >", "붙여서 감싸기"),
        new("b B r a", ") } ] > 와 같음"),
        new("* _ `", "그 글자로 양쪽 감싸기"),
    ];

    public static readonly KeyEntry[] Entries =
    [
        // 파일
        new("새 문서", "Ctrl+N", "Space b N|:enew", "새로 만들기 새 파일 new", ApplicationCommands.New),
        new("파일 열기", "Ctrl+O", ":e 경로", "불러오기 open", ApplicationCommands.Open, KeysInVim: "입력·선택 모드의 Ctrl+O"),
        new("저장", "Ctrl+S", "Space f s|:w", "save", ApplicationCommands.Save),
        new("다른 이름으로 저장", "Ctrl+Shift+S", "Space f S", "새 이름 save as", ApplicationCommands.SaveAs),
        new("모두 저장", Vim: ":wa", Words: "save all"),
        new("파일 찾기", "Ctrl+P", "Space Space|Space .|Space f f", "파일 열기 find file", OutlineCommands.FindFile),
        new("최근 파일", Vim: "Space f r", Words: "recent", Command: OutlineCommands.RecentFiles),
        new("끝내기", "Alt+F4", "Space q q", "창 닫기 종료 exit quit", ApplicationCommands.Close),
        new("저장하고 닫기", Vim: ":wq|:x|ZZ", Words: "끝내기 quit"),
        new("칸 닫기, 칸이 하나면 문서 닫기 (저장 안 했으면 알려 줌)", Vim: ":q", Words: "끝내기 quit 창"),
        new("저장하지 않고 닫기", Vim: ":q!|ZQ", Words: "버리기 끝내기 quit"),
        new("모두 저장하고 창 닫기", Vim: ":wqa", Words: "끝내기 quit"),
        new("창 닫기 (저장 안 했으면 알려 줌)", Vim: ":qa", Words: "끝내기 quit"),
        new("저장하지 않고 창 닫기", Vim: ":qa!", Words: "버리기 끝내기 quit"),

        // 서식
        new("굵게", "Ctrl+B", Words: "볼드 진하게 강조 bold", Command: EditingCommands.ToggleBold),
        new("기울임", "Ctrl+I", Words: "이탤릭 강조 italic", Command: EditingCommands.ToggleItalic, KeysInVim: "입력·선택 모드의 Ctrl+I"),
        new("링크 넣기", "Ctrl+Shift+K", "Space l l", "하이퍼링크 주소 url link", OutlineCommands.InsertLink),
        new("템플릿 넣기", "Ctrl+Shift+T", "Space n t", "스니펫 블록 삽입 snippet template", OutlineCommands.InsertTemplate),
        new("구역을 새 노트로 빼기", "Ctrl+Alt+E", "Space n e", "섹션 분리 떼어 내기 나누기 질문 extract refile split", OutlineCommands.ExtractNote),

        // 구조 편집
        new("아래에 같은 종류 추가", "Ctrl+Enter|Alt+Enter", Words: "헤딩 추가 제목 추가 목록 추가 항목 추가 표 행 추가 heading", Command: OutlineCommands.AddSibling),
        new("위에 같은 종류 추가", "Ctrl+Shift+Enter", Words: "헤딩 추가 제목 추가 목록 추가 항목 추가 표 행 추가 heading", Command: OutlineCommands.AddAbove),
        new("하위 제목·항목 추가", "Ctrl+Alt+Enter", Words: "헤딩 추가 목록 추가 서브 자식 heading", Command: OutlineCommands.AddSubheading),
        new("구역 끝에 제목 추가", Words: "헤딩 추가 섹션 heading", Command: OutlineCommands.AddHeading),
        new("체크박스 항목 추가", "Alt+Shift+Enter", Words: "할 일 체크리스트 todo", Command: OutlineCommands.AddCheckboxItem),
        new("제목으로 바꾸기", "Ctrl+Shift+H", "Space h|Space *", "헤딩으로 바꾸기 heading 되돌리기", OutlineCommands.ToggleHeading),
        new("목록으로 바꾸기", "Ctrl+Shift+L", "Space i", "리스트로 바꾸기 항목 불릿 list 되돌리기", OutlineCommands.ToggleListItem),
        new("체크박스 켜고 끄기", "Ctrl+Shift+X", "Space x|Enter", "할 일 완료 todo", OutlineCommands.ToggleCheckbox),
        new("단계 올리기", "Alt+←|Alt+H", Words: "위계 레벨 헤딩 목록 승격 promote", Command: OutlineCommands.Promote),
        new("단계 내리기", "Alt+→|Alt+L", Words: "위계 레벨 헤딩 목록 강등 demote", Command: OutlineCommands.Demote),
        new("하위까지 단계 올리기", "Alt+Shift+←|Alt+Shift+H", Words: "위계 레벨 헤딩 목록 섹션 promote", Command: OutlineCommands.PromoteWithChildren),
        new("하위까지 단계 내리기", "Alt+Shift+→|Alt+Shift+L", Words: "위계 레벨 헤딩 목록 섹션 demote", Command: OutlineCommands.DemoteWithChildren),
        new("구역·항목 위로 옮기기", "Alt+↑|Alt+K", Words: "섹션 이동 헤딩 목록 문단 표 행 순서 move", Command: OutlineCommands.MoveUp),
        new("구역·항목 아래로 옮기기", "Alt+↓|Alt+J", Words: "섹션 이동 헤딩 목록 문단 표 행 순서 move", Command: OutlineCommands.MoveDown),
        new("줄만 위로 옮기기", "Alt+Shift+↑|Alt+Shift+K", Words: "라인 이동 move", Command: OutlineCommands.MoveLineUp),
        new("줄만 아래로 옮기기", "Alt+Shift+↓|Alt+Shift+J", Words: "라인 이동 move", Command: OutlineCommands.MoveLineDown),
        new("구역 위로 옮기기", Vim: "Space s k", Words: "섹션 이동 헤딩 move"),
        new("구역 아래로 옮기기", Vim: "Space s j", Words: "섹션 이동 헤딩 move"),
        new("구역 단계 올리기", Vim: "Space s h", Words: "섹션 위계 레벨 promote"),
        new("구역 단계 내리기", Vim: "Space s l", Words: "섹션 위계 레벨 demote"),
        new("구역 잘라내기", Vim: "Space s d", Words: "섹션 지우기 cut"),
        new("구역 복사", Vim: "Space s y", Words: "섹션 copy"),

        // 접기와 구역만 보기
        new("이 구역 접기·펴기", "Tab", "za", "폴드 섹션 fold", OutlineCommands.ToggleFold),
        new("문서 전체 접기·펴기", "Shift+Tab", "zA", "폴드 순환 fold cycle", OutlineCommands.CycleFolds),
        new("구역 접기", Vim: "zc|zC", Words: "폴드 fold close"),
        new("한 단계 펴기", Vim: "zo", Words: "폴드 fold open"),
        new("하위까지 펴기", Vim: "zO", Words: "폴드 fold open"),
        new("맨 위 제목만 보기", Vim: "zM", Words: "모두 접기 폴드 fold"),
        new("모두 펴기", Vim: "zR", Words: "폴드 fold"),
        new("커서 줄을 화면 맨 위로", Vim: "zt|z Enter", Words: "스크롤 화면 굴리기 첫 줄 위 scroll top"),
        new("커서 줄을 화면 가운데로", Vim: "zz|z.", Words: "스크롤 화면 굴리기 중앙 center scroll"),
        new("커서 줄을 화면 맨 아래로", Vim: "zb|z-", Words: "스크롤 화면 굴리기 아래 bottom scroll"),
        new("제목을 한 단계 덜 보기", Vim: "zm", Words: "접기 폴드 fold"),
        new("제목을 한 단계 더 보기", Vim: "zr", Words: "펴기 폴드 fold"),
        new("구역만 보기·전체 보기", "Ctrl+Shift+N", Words: "좁혀 보기 섹션 narrow widen", Command: OutlineCommands.ToggleNarrow),
        new("구역만 보기", Vim: "zn|Space s n", Words: "좁혀 보기 섹션 narrow"),
        new("전체 보기", Vim: "zN|Space s N", Words: "구역만 보기 끝내기 widen"),

        // 찾기
        new("문서에서 찾기", "Ctrl+F", Words: "검색 찾기 막대 search find", Command: OutlineCommands.Find),
        new("찾아 바꾸기", "Ctrl+Alt+F", "Space s R", "치환 replace", OutlineCommands.FindReplace),
        new("제목으로 이동", "Ctrl+Shift+O", "Space m .|Space s i", "헤딩 목차 개요 heading outline", OutlineCommands.Headings),
        new("폴더에서 찾기", "Ctrl+Shift+F", "Space /|Space s p", "전체 검색 작업 폴더 프로젝트 grep search", OutlineCommands.SearchFolder),
        new("이 노트를 가리키는 노트", "Ctrl+Alt+B", "Space n b", "백링크 역링크 거꾸로 링크 backlinks references", OutlineCommands.Backlinks),
        new("빈 체크박스 모아 보기", "Ctrl+Alt+Q", "Space n q", "답하지 않은 질문 할 일 체크리스트 todo open questions agenda", OutlineCommands.OpenCheckboxes),
        new("읽기 메모 남기기", "Ctrl+Alt+R", "Space n r", "읽다가 걸린 곳 퇴고 주석 코멘트 review comment remark", OutlineCommands.AddReadingNote),
        new("읽기 메모 모아 보기", "Ctrl+Alt+Shift+R", "Space n R", "읽다가 걸린 곳 퇴고 주석 코멘트 review comments", OutlineCommands.PickReadingNote),
        new("설정에서 찾기", "Ctrl+Alt+S", "Space n s", "세계관 용어 인물 단어 뜻 정의 setting glossary definition", OutlineCommands.FindSetting),
        new("장면의 버전 남기기", "Ctrl+Alt+V", "Space n v", "초안 고쳐 쓰기 전 백업 저장 version draft snapshot", OutlineCommands.SaveVersion),
        new("장면의 버전과 견주기", "Ctrl+Alt+Shift+V", "Space n V", "초안 비교 나란히 다른 곳 version compare diff", OutlineCommands.CompareVersion),
        new("글쓰기 규칙 띄우기·닫기", "Ctrl+Alt+G", "Space n g", "문장 기준 원칙 체크리스트 옆에 rules guide checklist", OutlineCommands.ToggleRules),
        new("줄 찾기", Vim: "Space s s|Space s b", Words: "검색 line search"),
        new("아래로 찾기", Vim: "/", Words: "검색 search"),
        new("위로 찾기", Vim: "?", Words: "검색 search"),
        new("다음 찾은 곳으로", Vim: "n", Words: "검색 next", Range: true),
        new("이전 찾은 곳으로", Vim: "N", Words: "검색 previous", Range: true),
        new("커서의 단어 아래로 찾기", Vim: "*", Words: "검색 word"),
        new("커서의 단어 위로 찾기", Vim: "#", Words: "검색 word"),
        new("찾은 곳 표시 지우기", Vim: "Esc|:noh", Words: "하이라이트 검색 highlight"),
        new("지금 줄이나 고른 줄에서 바꾸기", Vim: ":s/옛/새/", Words: "치환 찾아 바꾸기 replace substitute"),
        new("문서 전체에서 바꾸기", Vim: ":%s/옛/새/g", Words: "치환 찾아 바꾸기 replace substitute"),
        new("줄 범위에서 바꾸기", Vim: ":2,5s/옛/새/", Words: "치환 찾아 바꾸기 replace substitute"),

        // 문서
        new("문서 목록", Vim: "Space ,|Space b b|:ls", Words: "탭 버퍼 buffer", Command: OutlineCommands.Documents),
        new("다음 문서", "Ctrl+Tab", "L|]b|Space b n|Space b ]|:bn", "탭 버퍼 next", OutlineCommands.NextDocument),
        new("이전 문서", "Ctrl+Shift+Tab", "H|[b|Space b p|Space b [|:bp", "탭 버퍼 previous", OutlineCommands.PreviousDocument),
        new("바로 전 문서", Vim: "Space `", Words: "탭 버퍼 전환"),
        new("문서 닫기", "Ctrl+W", "Space b d|Space b k|:bd", "탭 닫기 버퍼 close", OutlineCommands.CloseDocument, KeysInVim: ""),
        new("다른 문서 모두 닫기", Vim: "Space b O", Words: "탭 정리 나머지 버퍼 close other kill", Command: OutlineCommands.CloseOtherDocuments),
        new("모든 문서 닫기", Vim: "Space b K", Words: "탭 정리 전부 버퍼 close all kill", Command: OutlineCommands.CloseAllDocuments),
        new("저장하지 않고 문서 닫기", Vim: ":bd!", Words: "버리기 탭 닫기"),

        // 칸: 한 창 안에서 편집기를 나눈다(Vim의 창). 칸마다 다른 문서를 띄우거나 같은 문서를 함께 띄운다.
        new("칸을 좌우로 나누기", Vim: "Ctrl+W v|Space w v|:vs", Words: "창 분할 세로 나란히 옆 split vsplit window", Command: OutlineCommands.SplitPaneRight),
        new("칸을 위아래로 나누기", Vim: "Ctrl+W s|Space w s|:sp", Words: "창 분할 가로 split window", Command: OutlineCommands.SplitPaneDown),
        new("새 칸에 파일 열기", Vim: ":vs 경로|:sp 경로", Words: "창 분할 열기 split open"),
        new("새 칸에 새 문서", Vim: ":vnew|:new", Words: "창 분할 새로 만들기 split new"),
        new("왼쪽 칸으로, 맨 왼쪽이면 사이드바로", Vim: "Ctrl+H|Ctrl+W h|Space w h", Words: "창 이동 포커스 파일 탐색기 window left"),
        new("아래 칸으로", Vim: "Ctrl+J|Ctrl+W j|Space w j", Words: "창 이동 포커스 window down"),
        new("위 칸으로", Vim: "Ctrl+K|Ctrl+W k|Space w k", Words: "창 이동 포커스 window up"),
        new("오른쪽 칸으로", Vim: "Ctrl+L|Ctrl+W l|Space w l", Words: "창 이동 포커스 window right"),
        new("다음 칸으로", Vim: "Ctrl+W w|Space w w", Words: "창 이동 차례 window next"),
        new("이전 칸으로", Vim: "Ctrl+W W|Space w W", Words: "창 이동 차례 window previous"),
        new("바로 전 칸으로", Vim: "Ctrl+W p|Space w p", Words: "창 이동 window previous"),
        new("칸 닫기, 마지막 칸이면 :q", Vim: "Ctrl+W q|Space w q", Words: "창 끝내기 window quit"),
        new("칸 닫기", Vim: "Ctrl+W c|Space w c|Space w d|:close", Words: "창 window close delete", Command: OutlineCommands.ClosePane),
        new("이 칸만 남기기", Vim: "Ctrl+W o|Space w o|:only", Words: "창 다른 칸 모두 닫기 window only", Command: OutlineCommands.OnlyPane),
        new("칸 크기 똑같이 맞추기", Vim: "Ctrl+W =|Space w =", Words: "창 크기 균등 window equal balance", Command: OutlineCommands.EqualizePanes),

        // 보기
        new("글자 크게", "Ctrl++", Words: "글자 크기 확대 폰트 zoom font", Command: NavigationCommands.IncreaseZoom),
        new("글자 작게", "Ctrl+-", Words: "글자 크기 축소 폰트 zoom font", Command: NavigationCommands.DecreaseZoom),
        new("기본 글자 크기", "Ctrl+0", Words: "글자 크기 되돌리기 폰트 zoom font", Command: NavigationCommands.Zoom),
        new("설정 (글 폴더, Git 동기화)", "Ctrl+,", Words: "설정 환경설정 preferences settings 글 폴더 git 동기화 원격 저장소 sync", Command: OutlineCommands.OpenSettings),
        new("글 폴더 열기", "Ctrl+Alt+N", "Space n o", "노트 기본 폴더 홈 사이드바 notes home", OutlineCommands.OpenNotesFolder),
        new("오늘 노트 열기", "Ctrl+Alt+D", "Space n d", "날짜 노트 하루 일기 데일리 저널 daily journal today", OutlineCommands.OpenTodayNote),
        new("제목으로 새 노트", "Ctrl+Alt+M", "Space n n", "새 파일 새 글 메모 씨앗 만들기 캡처 capture new note", OutlineCommands.NewNote),
        new("시작 대시보드", Words: "홈 시작 화면 대시보드 dashboard home", Command: OutlineCommands.ShowDashboard),
        new("지난 세션 이어하기", Words: "마지막 기록 세션 복원 restore session", Command: OutlineCommands.RestoreSavedSession),
        new("파일 사이드바", "Ctrl+Shift+E", "Space e|Space o p", "파일 탐색기 트리 폴더 explorer treemacs neotree", OutlineCommands.ToggleSidebar),
        new("전체 화면 집중 모드", "F11", "Space t Z", "젠 글쓰기 zen fullscreen", OutlineCommands.ToggleZen),
        new("집중 모드", Vim: "Space t z|Space u z", Words: "젠 글쓰기 zen"),
        new("테마 고르기", Vim: "Space t c", Words: "색 컬러 colorscheme theme tokyonight catppuccin 다크 어두운 밝은 dark light", Command: OutlineCommands.PickTheme),
        new("줄 번호 켜고 끄기", Vim: "Space t l|:set nu!", Words: "줄번호 행 번호 line number nu", Command: OutlineCommands.ToggleLineNumbers),
        new("상대 줄 번호 켜고 끄기", Vim: "Space t r|:set rnu!", Words: "줄번호 상대 거리 relative number rnu", Command: OutlineCommands.ToggleRelativeLineNumbers),
        new("편집기에서 제목 크게 보기 켜고 끄기", Vim: "Space t h", Words: "제목 헤딩 크기 글꼴 doom 라이브 미리보기 heading size scale", Command: OutlineCommands.ToggleHeadingSize),
        new("꾸밈 기호 숨기기 켜고 끄기", Vim: "Space t m", Words: "별표 백틱 링크 주소 마크업 숨김 doom org-appear 라이브 미리보기 hide markup", Command: OutlineCommands.ToggleHideMarkup),
        new("글 속 이미지 보기 켜고 끄기", Vim: "Space t i", Words: "그림 사진 이미지 인라인 라이브 미리보기 image picture inline", Command: OutlineCommands.ToggleImages),
        new("줄 번호 켜기·끄기", Vim: ":set nu|:set nonu", Words: "줄번호 number nonumber"),
        new("상대 줄 번호 켜기·끄기", Vim: ":set rnu|:set nornu", Words: "줄번호 상대 relativenumber norelativenumber"),
        new("Vim 모드 켜고 끄기",Words: "빔 vi vim", Command: OutlineCommands.ToggleVim),
        new("단축키 찾기", "F1|Ctrl+Shift+P", "Space ?|Space :|:help|:h", "도움말 명령 키 목록 help command palette", OutlineCommands.KeySearch),

        // 기본 편집
        new("실행 취소", "Ctrl+Z", "u", "되돌리기 undo", ApplicationCommands.Undo),
        new("다시 실행", "Ctrl+Y", "Ctrl+R", "되돌린 것 다시 redo", ApplicationCommands.Redo),
        new("잘라내기", "Ctrl+X", Words: "cut", Command: ApplicationCommands.Cut),
        new("복사", "Ctrl+C", Words: "copy", Command: ApplicationCommands.Copy),
        new("붙여넣기", "Ctrl+V", Words: "paste", Command: ApplicationCommands.Paste),
        new("모두 선택", "Ctrl+A", Words: "전체 선택 select all", Command: ApplicationCommands.SelectAll),

        // Vim: 움직이기
        new("왼쪽으로", Vim: "h", Words: "이동 커서"),
        new("아래로", Vim: "j", Words: "이동 커서"),
        new("위로", Vim: "k", Words: "이동 커서"),
        new("오른쪽으로", Vim: "l", Words: "이동 커서"),
        new("다음 단어로", Vim: "w", Words: "이동 word", Range: true),
        new("이전 단어로", Vim: "b", Words: "이동 word", Range: true),
        new("단어 끝으로", Vim: "e", Words: "이동 word", Range: true),
        new("공백까지 건너뛰어 다음 단어로", Vim: "W", Words: "이동 word"),
        new("공백까지 건너뛰어 이전 단어로", Vim: "B", Words: "이동 word"),
        new("공백까지 건너뛰어 단어 끝으로", Vim: "E", Words: "이동 word"),
        new("줄 맨 앞으로", Vim: "0", Words: "이동 home", Range: true),
        new("줄의 글 시작으로", Vim: "^", Words: "이동", Range: true),
        new("줄 끝으로", Vim: "$", Words: "이동 end", Range: true),
        new("문서 맨 위로", Vim: "gg", Words: "이동 처음", Range: true),
        new("문서 맨 아래로", Vim: "G", Words: "이동 끝", Range: true),
        new("줄 번호로 이동", Vim: ":숫자", Words: "line goto"),
        new("짝 괄호로", Vim: "%", Words: "이동 괄호 짝 match bracket paren", Range: true),
        new("다음 문단으로", Vim: "}", Words: "이동 paragraph", Range: true),
        new("이전 문단으로", Vim: "{", Words: "이동 paragraph", Range: true),
        new("이 줄에서 글자 찾아가기", Vim: "f", Words: "이동", Arg: "글자", Range: true),
        new("이 줄에서 글자 뒤로 찾아가기", Vim: "F", Words: "이동", Arg: "글자"),
        new("글자 바로 앞까지", Vim: "t", Words: "이동", Arg: "글자", Range: true),
        new("뒤로 글자 바로 뒤까지", Vim: "T", Words: "이동", Arg: "글자"),
        new("글자 찾기 되풀이", Vim: ";", Words: "이동 repeat"),
        new("글자 찾기 거꾸로 되풀이", Vim: ",", Words: "이동 repeat"),
        new("긴 줄 안에서 화면 줄 아래로", Vim: "gj", Words: "이동 줄바꿈"),
        new("긴 줄 안에서 화면 줄 위로", Vim: "gk", Words: "이동 줄바꿈"),
        new("반 화면 아래로", Vim: "Ctrl+D", Words: "이동 스크롤 scroll"),
        new("반 화면 위로", Vim: "Ctrl+U", Words: "이동 스크롤 scroll"),
        new("다음 제목으로", Vim: "]]", Words: "이동 헤딩 heading"),
        new("이전 제목으로", Vim: "[[", Words: "이동 헤딩 heading"),
        new("같은 단계의 다음 제목으로", Vim: "]h", Words: "이동 헤딩 heading"),
        new("같은 단계의 이전 제목으로", Vim: "[h", Words: "이동 헤딩 heading"),
        new("상위 제목으로", Vim: "gh", Words: "이동 부모 헤딩 heading"),
        new("점프 뒤로", Vim: "Ctrl+O", Words: "돌아가기 이전 위치 jump"),
        new("점프 앞으로", Vim: "Ctrl+I", Words: "다음 위치 jump"),
        new("점프 목록", Vim: "Space s J", Words: "jump"),
        new("마크 표시", Vim: "m", Words: "책갈피 위치 기억 mark", Arg: "글자"),
        new("마크 자리로", Vim: "`", Words: "책갈피 mark", Arg: "글자"),
        new("마크 줄로", Vim: "'", Words: "책갈피 mark", Arg: "글자"),
        new("마크 목록", Vim: "Space s r", Words: "책갈피 mark"),
        new("커서 위의 링크 따라가기", Vim: "gx|gf|Enter", Words: "링크 열기 브라우저 파일 link url"),

        // Vim: 입력과 편집
        new("커서 앞에서 입력", Vim: "i", Words: "입력 모드 insert"),
        new("커서 뒤에서 입력", Vim: "a", Words: "입력 모드 insert append"),
        new("줄의 글 앞에서 입력", Vim: "I", Words: "입력 모드 insert"),
        new("줄 끝에서 입력", Vim: "A", Words: "입력 모드 insert append"),
        new("아래에 새 줄을 열어 입력", Vim: "o", Words: "입력 모드 insert"),
        new("위에 새 줄을 열어 입력", Vim: "O", Words: "입력 모드 insert"),
        new("입력 끝내기", Vim: "Esc|Ctrl+[", Words: "입력 모드 normal"),
        new("글자 지우기", Vim: "x", Words: "삭제 delete"),
        new("앞 글자 지우기", Vim: "X", Words: "삭제 delete"),
        new("글자 지우고 입력", Vim: "s", Words: "바꾸기"),
        new("줄 지우고 입력", Vim: "cc|S", Words: "바꾸기"),
        new("글자 하나 바꾸기", Vim: "r", Words: "교체 replace", Arg: "글자"),
        new("줄 합치기", Vim: "J", Words: "join"),
        new("대소문자 바꾸기", Vim: "~", Words: "case"),
        new("줄 끝까지 지우기", Vim: "D", Words: "삭제 delete"),
        new("줄 끝까지 지우고 입력", Vim: "C", Words: "바꾸기 change"),
        new("줄 지우기", Vim: "dd", Words: "삭제 delete"),
        new("줄 복사", Vim: "yy|Y", Words: "copy yank"),
        new("커서 뒤에 붙여넣기", Vim: "p", Words: "paste"),
        new("커서 앞에 붙여넣기", Vim: "P", Words: "paste"),
        new("마지막 변경 되풀이", Vim: ".", Words: "repeat"),
        new("아래에 빈 줄 넣기", Vim: "] Space", Words: "새 줄 blank"),
        new("위에 빈 줄 넣기", Vim: "[ Space", Words: "새 줄 blank"),
        new("단계 내리기·들여쓰기", Vim: ">>", Words: "위계 레벨 indent demote"),
        new("단계 올리기·내어쓰기", Vim: "<<", Words: "위계 레벨 outdent promote"),
        new("범위 지우기", Vim: "d", Words: "삭제 연산자 delete", Arg: "범위"),
        new("범위 지우고 입력", Vim: "c", Words: "바꾸기 연산자 change", Arg: "범위"),
        new("범위 복사", Vim: "y", Words: "연산자 copy yank", Arg: "범위"),
        new("범위 들여쓰기", Vim: ">", Words: "연산자 indent", Arg: "범위"),
        new("범위 내어쓰기", Vim: "<", Words: "연산자 outdent", Arg: "범위"),

        // Vim: 범위. d나 v 뒤에 이어서 누른다.
        new("범위: 단어", Vim: "iw|aw", Words: "텍스트 객체 word", Runs: false),
        new("범위: 공백까지의 단어", Vim: "iW|aW", Words: "텍스트 객체 word", Runs: false),
        new("범위: 문단", Vim: "ip|ap", Words: "텍스트 객체 paragraph", Runs: false),
        new("범위: 제목이 감싼 구역", Vim: "iR|aR", Words: "텍스트 객체 헤딩 섹션 section", Runs: false),
        new("범위: 큰따옴표", Vim: "i\"|a\"", Words: "텍스트 객체 quote", Runs: false),
        new("범위: 작은따옴표", Vim: "i'|a'", Words: "텍스트 객체 quote", Runs: false),
        new("범위: 백틱", Vim: "i`|a`", Words: "텍스트 객체 코드 backtick", Runs: false),
        new("범위: 괄호", Vim: "i(|a(|i)|a)|ib|ab", Words: "텍스트 객체 paren", Runs: false),
        new("범위: 대괄호", Vim: "i[|a[|i]|a]", Words: "텍스트 객체 bracket", Runs: false),
        new("범위: 중괄호", Vim: "i{|a{|i}|a}|iB|aB", Words: "텍스트 객체 brace", Runs: false),
        new("범위: 꺾쇠", Vim: "i<|a<|i>|a>", Words: "텍스트 객체 angle", Runs: false),

        // Vim: 감싸기
        new("감싸기", Vim: "ys", Words: "따옴표 괄호 surround", Arg: "범위 + 글자"),
        new("줄 전체 감싸기", Vim: "yss", Words: "따옴표 괄호 surround", Arg: "글자"),
        new("둘레 글자 바꾸기", Vim: "cs", Words: "감싸기 따옴표 괄호 surround", Arg: "옛 글자 + 새 글자"),
        new("둘레 글자 지우기", Vim: "ds", Words: "감싸기 따옴표 괄호 surround", Arg: "글자"),

        // Vim: 고르기
        new("글자 단위로 고르기", Vim: "v", Words: "선택 비주얼 visual"),
        new("줄 단위로 고르기", Vim: "V", Words: "선택 비주얼 visual"),
        new("고르는 중: 반대쪽 끝으로", Vim: "o", Words: "선택 비주얼 visual", Runs: false),
        new("고르는 중: 고른 글 감싸기", Vim: "S", Words: "선택 비주얼 surround", Arg: "글자", Runs: false),
        new("고르는 중: 붙여넣은 글로 바꾸기", Vim: "p", Words: "선택 비주얼 paste", Runs: false),

        // 사이드바
        new("사이드바: 아래로", "j|↓", Place: KeyPlace.Sidebar),
        new("사이드바: 위로", "k|↑", Place: KeyPlace.Sidebar),
        new("사이드바: 맨 위로", "gg|Home", Place: KeyPlace.Sidebar),
        new("사이드바: 맨 아래로", "G|End", Place: KeyPlace.Sidebar),
        new("사이드바: 폴더 펴기·파일 열기", "l|Enter|→", Place: KeyPlace.Sidebar),
        new("사이드바: 폴더 접기·위 폴더로", "h|←", Place: KeyPlace.Sidebar),
        new("사이드바: 폴더 펴고 접기", "Tab", Place: KeyPlace.Sidebar),
        new("사이드바: 위 폴더로 이동", "u", Place: KeyPlace.Sidebar),
        new("사이드바: 위 폴더로 이동하며 접기", "H", Place: KeyPlace.Sidebar),
        new("사이드바: 맨 위 폴더를 한 단계 위로", "Alt+Shift+H", Place: KeyPlace.Sidebar),
        new("사이드바: 고른 폴더를 맨 위로", "Alt+Shift+L", Place: KeyPlace.Sidebar),
        new("사이드바: 새로 고침", "gr", Words: "refresh", Place: KeyPlace.Sidebar),
        new("사이드바: 숨김 파일 보이기·숨기기", "th", Words: "hidden", Place: KeyPlace.Sidebar),
        new("사이드바: 새 파일", "cf", Words: "만들기 create", Place: KeyPlace.Sidebar),
        new("사이드바: 새 폴더", "cd", Words: "만들기 create", Place: KeyPlace.Sidebar),
        new("사이드바: 이름 바꾸기", "R|F2", Words: "rename", Place: KeyPlace.Sidebar),
        new("사이드바: 옮기기", "m", Words: "이동 move", Place: KeyPlace.Sidebar),
        new("사이드바: 복사", "yf", Words: "copy", Place: KeyPlace.Sidebar),
        new("사이드바: 휴지통으로 보내기", "d|Delete", Words: "지우기 삭제 delete", Place: KeyPlace.Sidebar),
        new("사이드바: 전체 경로 복사", "ya", Words: "copy path", Place: KeyPlace.Sidebar),
        new("사이드바: 상대 경로 복사", "yr", Words: "copy path", Place: KeyPlace.Sidebar),
        new("사이드바: 이름 복사", "yn", Words: "copy name", Place: KeyPlace.Sidebar),
        new("사이드바: 편집기로 돌아가기", "Esc|Ctrl+L|Ctrl+W l", Place: KeyPlace.Sidebar),
        new("사이드바: 닫기", "q|Space e", Place: KeyPlace.Sidebar),
        new("사이드바: 단축키 찾기", "?|Space ?", Words: "도움말 help", Place: KeyPlace.Sidebar),

        // 찾기 막대와 찾기 창
        new("찾기 막대: 다음으로", "Enter", Place: KeyPlace.FindBar),
        new("찾기 막대: 이전으로", "Shift+Enter", Place: KeyPlace.FindBar),
        new("찾기 막대: 바꿀 글 칸에서 바꾸고 다음으로", "Enter", Words: "replace", Place: KeyPlace.FindBar),
        new("찾기 막대: 모두 바꾸기", "Alt+A", Words: "replace all", Place: KeyPlace.FindBar),
        new("찾기 막대: 찾을 글과 바꿀 글 사이 오가기", "Tab", Place: KeyPlace.FindBar),
        new("찾기 막대: 닫기", "Esc", Place: KeyPlace.FindBar),
        new("찾기 창: 다음 후보", "↓|Ctrl+J|Ctrl+N", Place: KeyPlace.Picker),
        new("찾기 창: 이전 후보", "↑|Ctrl+K|Ctrl+P", Place: KeyPlace.Picker),
        new("찾기 창: 10칸 이동", "PageDown|PageUp", Place: KeyPlace.Picker),
        new("찾기 창: 고르기", "Enter", Place: KeyPlace.Picker),
        new("찾기 창: 닫기", "Esc", Place: KeyPlace.Picker),
    ];

    // 단축키 찾기 창의 후보. 지금 쓸 수 있는 키만 보여 주고, 지금 있는 곳의 키를 먼저 둔다.
    public static List<PickerItem> Items(bool vim, KeyPlace here) =>
        Entries
            .Where(entry => entry.ShownIn(vim))
            .OrderBy(entry => entry.Place == here ? 0 : 1)
            .Select(entry =>
            {
                var keys = entry.KeysText(vim);
                return new PickerItem(entry.Action, keys, entry, $"{entry.Words} {ArrowNames(keys)}");
            })
            .ToList();

    // Alt+Up처럼 화살표를 글로 입력해도 찾는다. 화살표가 없으면 더할 것이 없다.
    static string ArrowNames(string keys)
    {
        var named = keys.Replace("←", "Left").Replace("→", "Right").Replace("↑", "Up").Replace("↓", "Down");
        return named == keys ? "" : named;
    }

    // 다음 키 안내의 제목.
    public static string Title(string group)
    {
        if (Prompts.TryGetValue(group, out var prompt)) return prompt;
        return GroupNames.TryGetValue(group, out var name) ? $"{group}  {name}" : group;
    }

    // group까지 눌렀을 때 이어서 누를 수 있는 키. 바로 실행되는 키가 먼저이고, 묶음은 뒤에 … 를 붙인다.
    public static List<KeyHint> Next(string group)
    {
        if (group is "ys 글자" or "cs 새 글자") return SurroundHints;

        var commands = new List<(string Key, string Label)>();
        var groups = new List<(string Key, string Label)>();
        bool IsListed(string key) => commands.Any(item => item.Key == key) || groups.Any(item => item.Key == key);

        void Collect(List<string> prefix)
        {
            foreach (var entry in Entries.Where(entry => entry.Place == KeyPlace.Editor))
            {
                foreach (var keys in entry.VimKeys.Where(keys => !keys.StartsWith(':')))
                {
                    var tokens = Tokens(keys);
                    if (tokens.Count <= prefix.Count || !tokens.Take(prefix.Count).SequenceEqual(prefix)) continue;

                    var next = tokens[prefix.Count];
                    if (IsListed(next)) continue;

                    if (tokens.Count == prefix.Count + 1) commands.Add((next, entry.Action));
                    else groups.Add((next, GroupNames.GetValueOrDefault(string.Join(' ', prefix.Append(next)), next) + "…"));
                }
            }
        }

        Collect(Tokens(group));

        // Space m은 Space와 같고, 표에 Space m으로 따로 적힌 키만 다르다.
        if (group == "Space m") Collect(["Space"]);

        if (Operators.Contains(group))
        {
            commands.AddRange(Entries.Where(entry => entry.Range).Select(entry => (entry.VimKeys[0], entry.Action)));
            groups.Add(("i", GroupNames["i"] + "…"));
            groups.Add(("a", GroupNames["a"] + "…"));
        }

        // 같은 일을 하는 키는 한 칸에 모은다. 범위 앞에 붙은 글은 안내의 제목이 말해 주므로 뺀다.
        return commands.Concat(groups.Where(item => group != "Space m" || item.Key != "m"))
            .GroupBy(item => item.Label)
            .Select(same => new KeyHint(string.Join(' ', same.Select(item => item.Key)), same.Key.Replace("범위: ", "")))
            .ToList();
    }

    // 표에 적힌 키를 하나씩 나눈다. 이름이 있는 키는 공백으로 나누어 적고, 나머지는 글자마다 하나다.
    static List<string> Tokens(string keys)
    {
        var tokens = new List<string>();
        foreach (var part in keys.Split(' ', StringSplitOptions.RemoveEmptyEntries))
        {
            if (part is "Space" or "Enter" or "Esc" or "Tab" || (part.Length > 1 && part.Contains('+'))) tokens.Add(part);
            else tokens.AddRange(part.Select(c => c.ToString()));
        }
        return tokens;
    }

    // 표에 적힌 키를 Vim과 사이드바가 받는 글자들로 바꾼다. 글자로 나타낼 수 없는 키가 있으면 null.
    public static string? Chars(string keys)
    {
        var chars = new StringBuilder();
        foreach (var token in Tokens(keys))
        {
            var c = token.Length == 1 ? token[0] : VimMode.NamedKey(token);
            if (c == '\0') return null;

            chars.Append(c);
        }
        return chars.ToString();
    }

    // : 명령은 곧바로 실행하지 않고 입력 줄에 넣어 준다. 고쳐 쓸 말은 빼고 명령 부분만 넣는다.
    public static string CommandLineText(string keys) => new(keys.Skip(1).TakeWhile(char.IsAscii).ToArray());
}
