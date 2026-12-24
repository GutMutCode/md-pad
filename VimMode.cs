using System.Text;
using System.Windows.Input;

namespace MdPad;

enum VimState { Normal, Insert, Visual, VisualLine }

// Vim 모드가 앱에 부탁하는 일. 로직 테스트는 가짜로 바꿔 끼운다.
interface IVimHost
{
    bool IsDirty { get; }
    bool Save();
    void CloseWindow(bool discardChanges);
    void OpenCommandLine(char prompt);
    string? ReadClipboard();
    void WriteClipboard(string text);
    void ToggleSidebar();

    // 사이드바가 열려 있으면 포커스를 옮기고 true를 돌려준다.
    bool FocusSidebar();

    void Run(HostCommand command);

    // 링크를 따라간다. 따라가지 못한 이유가 있으면 돌려준다.
    string? FollowLink(string target);

    // 파일을 연다. 열지 못한 이유가 있으면 돌려준다.
    string? OpenPath(string path);
    void SwitchTo(DocumentState document);
    void Pick(string title, List<PickerItem> items, Action<PickerItem> accept);
    bool SaveAll();

    // 모든 문서를 닫고 창을 닫는다. 닫지 못한 이유가 있으면 돌려준다.
    string? CloseAll(bool discardChanges);

    // 줄 번호(:set number)와 상대 줄 번호(:set relativenumber)를 켜거나 끈다. null은 그대로 둔다.
    void SetLineNumbers(bool? number, bool? relative);

    // 편집 칸(Vim의 창). 칸이 둘 이상이면 :q는 문서 대신 지금 칸을 닫는다(CloseWindow).
    bool IsSplit { get; }

    // 지금 칸을 좌우(sideBySide)나 위아래로 나누고 새 칸으로 간다. path가 있으면 새 칸에 그 파일을 연다.
    // 열지 못한 이유가 있으면 돌려준다.
    string? SplitPane(bool sideBySide, string? path);

    // h j k l은 그쪽 칸으로, w W는 다음·이전 칸으로, p는 바로 전 칸으로 간다. 갈 칸이 없으면 false.
    bool FocusPane(char direction);

    // 지금 칸을 닫는다. 마지막 칸이면 닫지 않고 false.
    bool ClosePane();

    // 지금 칸만 남긴다. 이미 하나뿐이면 false.
    bool OnlyPane();

    // 칸들의 크기를 똑같이 맞춘다.
    void EqualizePanes();
}

// Vim 키와 메뉴가 함께 쓰는 앱 명령.
enum HostCommand
{
    FindFile,
    RecentFiles,
    SearchFolder,
    Headings,
    SearchLines,
    Documents,
    OtherDocument,
    NextDocument,
    PreviousDocument,
    CloseDocument,
    CloseOtherDocuments,
    CloseAllDocuments,
    OpenNotesFolder,
    OpenTodayNote,
    NewNote,
    DiscardDocument,
    NewDocument,
    InsertLink,
    InsertTemplate,
    ExtractNote,
    Backlinks,
    OpenCheckboxes,
    AddReadingNote,
    PickReadingNote,
    FindSetting,
    SaveVersion,
    CompareVersion,
    ToggleRules,
    FindReplace,
    ToggleZen,
    ToggleZenFullscreen,
    SaveAs,
    KeySearch,
    ToggleLineNumbers,
    ToggleRelativeLineNumbers,
    ToggleHeadingSize,
    ToggleHideMarkup,
    ToggleImages,
    PickTheme,
    Quit,
}

// 편집기 위에서 Vim의 Normal·Insert·Visual 모드를 흉내 낸다.
sealed partial class VimMode
{
    public const char EscapeKey = '\x1b';
    public const char CtrlR = '\x12';
    public const char CtrlW = '\x17';
    public const char CtrlO = '\x1d';
    public const char CtrlI = '\x1e';

    // Ctrl+h j k l은 Ctrl+W 없이 바로 그쪽 칸으로 간다. Ctrl+K의 제 글자(\x0b)는 Shift+Tab이 쓰고 있어 비어 있는 글자를 쓴다.
    public const char CtrlH = '\x08';
    public const char CtrlJ = '\x0a';
    public const char CtrlK = '\x07';
    public const char CtrlL = '\x0c';
    const char EnterKey = '\r';
    const char CtrlD = '\x04';
    const char CtrlU = '\x15';
    const char PageDownKey = '\x06';
    const char PageUpKey = '\x02';
    const char TabKey = '\t';
    const char BackTabKey = '\x0b';

    // 리더 키: 누른 뒤 다음 키로 명령을 고른다. 고를 수 있는 키는 KeyGuide가 안내한다.
    const char LeaderKey = ' ';
    const char SectionPrefix = '\x01';
    const char OpenPrefix = '\x14';
    const char FilePrefix = '\x16';
    const char DocumentPrefix = '\x18';
    const char LinkPrefix = '\x19';
    const char TogglePrefix = '\x1a';
    const char InterfacePrefix = '\x1f';
    const char QuitPrefix = '\x05';

    // Doom Emacs의 SPC w. Ctrl+W와 같은 칸 명령을 받는다.
    const char WindowPrefix = '\x1c';

    // Doom Emacs의 SPC n(노트). 글 폴더 명령을 받는다.
    const char NotesPrefix = '\x03';

    // 감싸기(vim-surround): ys는 연산자처럼 범위를 받고, cs와 ds는 바꾸거나 지울 글자를 받는다.
    const char SurroundOperator = '\x0e';
    const char SurroundCharKey = '\x0f';
    const char SurroundDeleteKey = '\x10';
    const char SurroundChangeFromKey = '\x11';
    const char SurroundChangeToKey = '\x13';

    enum MotionKind { Exclusive, Inclusive, Linewise }

    readonly record struct Motion(int Target, MotionKind Kind, bool KeepColumn = false, bool StickToEnd = false);

    readonly record struct SurroundTarget(int Start, int End, bool Linewise);

    // 지금 칸의 편집기. 칸을 옮기면 바뀐다(UseEditor). 레지스터와 찾기, 점프 기록, . 은 모든 칸이 함께 쓴다.
    EditorBuffer _editor;
    readonly IVimHost _host;

    // 커서와 Visual 선택의 시작점. 줄을 옮겨도 가로 위치를 지키도록 _column을 기억한다.
    int _cursor;
    int _anchor;
    int _column;
    bool _stickToEnd;

    // 입력 중인 명령: 3d2w의 숫자, d 같은 연산자, f나 g 뒤에 올 글자를 기다리는 상태.
    int _count;
    int _operatorCount;
    char _operator;
    char _pending;

    // . 으로 되풀이할 마지막 변경.
    readonly List<char> _keys = [];
    List<char>? _lastChange;
    string _lastInserted = "";
    // 되풀이한 뒤 커서를 둘 곳. 짝 글자가 붙여 둔 닫는 글자는 그 뒤에 있다.
    int _lastInsertedCaret;
    int _insertStart;
    bool _replaying;

    // y는 클립보드에도 쓰고, 지운 글은 내부에만 둔다. 다른 프로그램에서 복사한 글은 p가 알아서 가져온다.
    string _register = "";
    bool _registerLinewise;
    string? _seenClipboard;

    char _findKind;
    char _findTarget;
    string _search = "";
    bool _searchForward = true;
    bool _searchWholeWord;
    bool _searchShown;

    readonly JumpList _jumps = new();
    bool _leaderViaM;

    SurroundTarget? _surroundTarget;
    char _surroundFrom;

    public VimMode(EditorBuffer editor, IVimHost host)
    {
        _editor = editor;
        _host = host;
        MoveTo(editor.SelectionStart);
    }

    public event Action? Changed;

    public VimState State { get; private set; } = VimState.Normal;

    public int Cursor => _cursor;

    public string Message { get; private set; } = "";

    public string PendingKeys => IsFresh ? "" : string.Concat(_keys).Replace(" ", "SPC ").TrimEnd();

    // 다음 키를 기다리는 중이면 지금까지 누른 키를 단축키 표의 표기로 돌려준다. 다음 키 안내가 이것으로 표를 찾는다.
    public string? WaitingFor => State == VimState.Insert ? null : _pending switch
    {
        '\0' => _operator switch
        {
            '\0' => null,
            SurroundOperator => "ys",
            _ => _operator.ToString(),
        },
        LeaderKey => _leaderViaM ? "Space m" : "Space",
        SectionPrefix => "Space s",
        FilePrefix => "Space f",
        DocumentPrefix => "Space b",
        LinkPrefix => "Space l",
        TogglePrefix => "Space t",
        InterfacePrefix => "Space u",
        QuitPrefix => "Space q",
        OpenPrefix => "Space o",
        WindowPrefix => "Space w",
        NotesPrefix => "Space n",
        CtrlW => "Ctrl+W",
        SurroundCharKey => "ys 글자",
        SurroundDeleteKey => "ds",
        SurroundChangeFromKey => "cs",
        SurroundChangeToKey => "cs 새 글자",
        _ => _pending.ToString(),
    };

    // 단축키 표에 이름으로 적힌 키의 글자. 글자로 나타낼 수 없으면 '\0'.
    public static char NamedKey(string name) => name switch
    {
        "Space" => LeaderKey,
        "Enter" => EnterKey,
        "Esc" or "Ctrl+[" => EscapeKey,
        "Tab" => TabKey,
        "Shift+Tab" => BackTabKey,
        "Ctrl+R" => CtrlR,
        "Ctrl+W" => CtrlW,
        "Ctrl+O" => CtrlO,
        "Ctrl+I" => CtrlI,
        "Ctrl+D" => CtrlD,
        "Ctrl+U" => CtrlU,
        "Ctrl+H" => CtrlH,
        "Ctrl+J" => CtrlJ,
        "Ctrl+K" => CtrlK,
        "Ctrl+L" => CtrlL,
        _ => '\0',
    };

    public string ModeLabel => State switch
    {
        VimState.Insert => "INSERT",
        VimState.Visual => "VISUAL",
        VimState.VisualLine => "V-LINE",
        _ => "NORMAL",
    };

    bool IsFresh => _count == 0 && _operator == '\0' && _pending == '\0';

    bool IsVisual => State is VimState.Visual or VimState.VisualLine;

    string Text => _editor.Text;

    // 한글 입력 상태에서도 같은 명령이 되도록 입력기가 아니라 눌린 키로 판단한다. 처리했으면 true.
    public bool OnKeyDown(Key key, ModifierKeys modifiers)
    {
        var ctrl = modifiers.HasFlag(ModifierKeys.Control);
        if (State == VimState.Insert)
        {
            // 평소 Ctrl+W는 문서를 닫지만, Insert에서는 Vim에 익은 손이 눌러도 문서가 닫히지 않게 한다.
            if (ctrl && key == Key.W) return true;
            if (key != Key.Escape && !(ctrl && key == Key.OemOpenBrackets)) return false;
            Process(EscapeKey);
            return true;
        }

        if (modifiers.HasFlag(ModifierKeys.Alt)) return false;
        if (ctrl)
        {
            // Vim처럼 Ctrl+W 뒤의 키는 Ctrl을 누른 채여도 같다(Ctrl+W Ctrl+V, Ctrl+W Ctrl+W).
            if (_pending == CtrlW && key is >= Key.A and <= Key.Z)
            {
                Process(ToChar(key, modifiers.HasFlag(ModifierKeys.Shift)));
                return true;
            }

            var command = key switch
            {
                Key.R => CtrlR,
                Key.W => CtrlW,
                Key.O when !IsVisual && modifiers == ModifierKeys.Control => CtrlO,
                Key.I when !IsVisual && modifiers == ModifierKeys.Control => CtrlI,
                // 칸 옮기기. Ctrl+Shift+K(링크 넣기) 같은 키는 건드리지 않는다.
                Key.H when !IsVisual && modifiers == ModifierKeys.Control => CtrlH,
                Key.J when !IsVisual && modifiers == ModifierKeys.Control => CtrlJ,
                Key.K when !IsVisual && modifiers == ModifierKeys.Control => CtrlK,
                Key.L when !IsVisual && modifiers == ModifierKeys.Control => CtrlL,
                Key.D => CtrlD,
                Key.U => CtrlU,
                Key.OemOpenBrackets => EscapeKey,
                _ => '\0',
            };
            if (command == '\0') return false;
            Process(command);
            return true;
        }

        var c = key switch
        {
            Key.Escape => EscapeKey,
            Key.Return => EnterKey,
            Key.Back or Key.Left => 'h',
            Key.Down => 'j',
            Key.Up => 'k',
            Key.Right => 'l',
            Key.Delete => 'x',
            Key.Home => '0',
            Key.End => '$',
            Key.PageDown => PageDownKey,
            Key.PageUp => PageUpKey,
            Key.Tab => modifiers.HasFlag(ModifierKeys.Shift) ? BackTabKey : TabKey,
            _ => ToChar(key, modifiers.HasFlag(ModifierKeys.Shift)),
        };
        if (c == '\0') return false;

        Process(c);
        return true;
    }

    public static char ToChar(Key key, bool shift)
    {
        if (key is >= Key.A and <= Key.Z)
        {
            var letter = (char)('a' + (key - Key.A));
            return shift ^ Keyboard.IsKeyToggled(Key.CapsLock) ? char.ToUpperInvariant(letter) : letter;
        }
        if (key is >= Key.D0 and <= Key.D9) return shift ? ")!@#$%^&*("[key - Key.D0] : (char)('0' + (key - Key.D0));
        if (key is >= Key.NumPad0 and <= Key.NumPad9) return (char)('0' + (key - Key.NumPad0));

        return key switch
        {
            Key.Space => ' ',
            Key.OemSemicolon => shift ? ':' : ';',
            Key.OemPlus => shift ? '+' : '=',
            Key.OemComma => shift ? '<' : ',',
            Key.OemMinus => shift ? '_' : '-',
            Key.OemPeriod => shift ? '>' : '.',
            Key.OemQuestion => shift ? '?' : '/',
            Key.OemTilde => shift ? '~' : '`',
            Key.OemOpenBrackets => shift ? '{' : '[',
            Key.OemPipe => shift ? '|' : '\\',
            Key.OemCloseBrackets => shift ? '}' : ']',
            Key.OemQuotes => shift ? '"' : '\'',
            _ => '\0',
        };
    }

    public void Process(char c)
    {
        Message = "";
        if (State == VimState.Insert)
        {
            if (c == EscapeKey) LeaveInsert();
        }
        else
        {
            SyncFromEditor();
            if (!_replaying)
            {
                if (IsFresh) _keys.Clear();
                _keys.Add(c);
            }

            if (c == EscapeKey) Cancel();
            else if (_pending != '\0') HandlePending(c);
            else if (char.IsAsciiDigit(c) && (c != '0' || _count > 0)) _count = _count * 10 + (c - '0');
            else if (IsVisual) HandleVisual(c);
            else if (_operator != '\0') HandleOperatorTarget(c);
            else HandleNormal(c);
        }
        Changed?.Invoke();
    }

    // 마우스나 Ctrl+A처럼 Vim 밖에서 바뀐 커서와 선택을 따라간다.
    public void SyncFromEditor()
    {
        if (State == VimState.Insert) return;

        var start = _editor.SelectionStart;
        var length = _editor.SelectionLength;
        if (IsVisual)
        {
            var (visualStart, visualEnd) = VisualRange();
            if (start == visualStart && length == visualEnd - visualStart) return;
        }

        if (length > 0)
        {
            var end = Clamp(StepLeft(start + length));
            if (State == VimState.Visual && _anchor == start && _cursor == end) return;

            State = VimState.Visual;
            _anchor = start;
            _cursor = end;
            RememberColumn();
            Changed?.Invoke();
            return;
        }

        // 화면을 그릴 때마다 불리므로 바뀐 것이 없으면 알리지 않는다.
        var clamped = Clamp(Visible(start));
        if (State == VimState.Normal && clamped == _cursor && clamped == start) return;

        State = VimState.Normal;
        MoveTo(clamped);
        Changed?.Invoke();
    }

    // 새 문서를 열었을 때.
    public void Reset()
    {
        ResetCommand();
        _keys.Clear();
        State = VimState.Normal;
        MoveTo(0);
        Changed?.Invoke();
    }

    // 편집기에 다른 문서가 올라왔을 때. 커서는 그 문서가 있던 자리에 있다.
    public void AfterDocumentSwitch()
    {
        ResetCommand();
        _keys.Clear();
        State = VimState.Normal;
        MoveTo(_editor.SelectionStart);
        Changed?.Invoke();
    }

    // 다른 칸으로 옮겨 갔을 때. 입력 모드와 Visual은 떠난 칸에서 끝내고, 새 칸에서는 그 칸의 커서에서 Normal로 시작한다.
    // 찾은 글 표시는 새 칸으로 옮긴다.
    public void UseEditor(EditorBuffer editor)
    {
        if (editor == _editor) return;

        if (State == VimState.Insert) LeaveInsert();
        else if (IsVisual) LeaveVisual();
        if (_searchShown) _editor.Highlight(null);
        _editor = editor;
        if (_searchShown) ShowSearchHighlight();
        AfterDocumentSwitch();
    }

    // 찾기 창이나 링크로 멀리 가기 전에 부른다. Ctrl+O로 돌아올 수 있다.
    public void RecordJump() => _jumps.Push(_editor.Current, _editor.Base + Math.Min(_cursor, Text.Length));

    public void ShowMessage(string message)
    {
        Message = message;
        Changed?.Invoke();
    }

    // 찾기 창에서 고른 곳으로 간다.
    public void JumpTo(int index, bool record = true)
    {
        if (record) RecordJump();
        State = VimState.Normal;
        MoveTo(index);
        Changed?.Invoke();
    }

    // / 입력 중: 입력하는 대로 찾은 곳을 표시한다. 커서는 Enter를 눌러야 옮긴다.
    public void PreviewSearch(string query, bool forward)
    {
        if (query.Length == 0)
        {
            RestoreSearch();
            return;
        }

        var found = TextSearch.Next(Text, query, _cursor, forward, wholeWord: false, out _);
        _editor.Highlight(query, current: found);
        if (found >= 0) _editor.ScrollIntoView(found);
    }

    // / 입력을 취소했을 때 전의 표시로 돌아간다.
    public void RestoreSearch()
    {
        _editor.Highlight(_searchShown ? _search : null, _searchWholeWord);
        ScrollCursorIntoView();
    }

    // 찾기 창에서 찾은 글을 n과 N이 이어서 찾는다. show면 찾은 글을 표시한다.
    public void UseSearch(string query, bool show)
    {
        if (query.Length == 0) return;

        _search = query;
        _searchWholeWord = false;
        _searchForward = true;
        if (show) ShowSearchHighlight(_cursor);
        else _searchShown = false;
    }

    void ClearSearchHighlight()
    {
        _editor.Highlight(null);
        _searchShown = false;
    }

    void ShowSearchHighlight(int current = -1)
    {
        _editor.Highlight(_search, _searchWholeWord, current);
        _searchShown = true;
    }

    // 제목 추가처럼 Vim 밖의 명령이 글을 바꾼 뒤에 부른다.
    public void AfterExternalEdit(bool enterInsert)
    {
        ResetCommand();
        _keys.Clear();
        if (enterInsert) State = VimState.Insert;
        else SyncFromEditor();
        Changed?.Invoke();
    }

    public void ExecuteCommandLine(char prompt, string input)
    {
        Message = "";
        ResetCommand();
        if (prompt == ':')
        {
            ExecuteEx(input.Trim());
        }
        else
        {
            if (input.Length > 0)
            {
                _search = input;
                _searchWholeWord = false;
            }
            _searchForward = prompt == '/';
            var found = FindSearchMatch(_searchForward);
            if (found >= 0)
            {
                RecordJump();
                MoveTo(found);
            }
        }
        Changed?.Invoke();
    }

    void ExecuteEx(string command)
    {
        // :s는 Visual로 고른 줄에 적용하므로 Visual을 끝내기 전에 기억한다.
        (int First, int Last)? visualLines = null;
        if (IsVisual)
        {
            var text = Text;
            visualLines = (Outline.Locate(text, Math.Min(_anchor, _cursor)).Line, Outline.Locate(text, Math.Max(_anchor, _cursor)).Line);
            LeaveVisual();
        }

        switch (command)
        {
            case "":
                break;
            case "w":
                if (_host.Save()) Message = "저장했습니다.";
                break;
            case "wq":
                if (_host.Save()) _host.CloseWindow(discardChanges: false);
                break;
            case "x":
                if (!_host.IsDirty || _host.Save()) _host.CloseWindow(discardChanges: false);
                break;
            case "q" or "quit":
                // 칸을 나누었으면 칸만 닫고 문서는 그대로 남으므로 저장할지 묻지 않는다.
                if (_host.IsDirty && !_host.IsSplit) Message = "저장하지 않은 변경이 있습니다. 저장은 :w, 버리고 닫기는 :q!";
                else _host.CloseWindow(discardChanges: false);
                break;
            case "q!":
                _host.CloseWindow(discardChanges: true);
                break;
            case "wa":
                if (_host.SaveAll()) Message = "모두 저장했습니다.";
                break;
            case "qa":
                if (_host.CloseAll(discardChanges: false) is { } problem) Message = problem;
                break;
            case "qa!":
                _host.CloseAll(discardChanges: true);
                break;
            case "wqa":
                if (_host.SaveAll()) _host.CloseAll(discardChanges: false);
                break;
            case "noh" or "nohl" or "nohlsearch":
                ClearSearchHighlight();
                break;
            case "bn" or "bnext":
                _host.Run(HostCommand.NextDocument);
                break;
            case "bp" or "bprev" or "bprevious":
                _host.Run(HostCommand.PreviousDocument);
                break;
            case "bd" or "bdelete":
                _host.Run(HostCommand.CloseDocument);
                break;
            case "bd!" or "bdelete!":
                _host.Run(HostCommand.DiscardDocument);
                break;
            case "ls" or "buffers":
                _host.Run(HostCommand.Documents);
                break;
            case "enew":
                _host.Run(HostCommand.NewDocument);
                break;
            case "h" or "help":
                _host.Run(HostCommand.KeySearch);
                break;
            case "clo" or "close":
                RunWindowCommand('c', "");
                break;
            case "on" or "only":
                RunWindowCommand('o', "");
                break;
            case "new" or "vnew":
                if (_host.SplitPane(command == "vnew", null) is null) _host.Run(HostCommand.NewDocument);
                break;
            default:
                if (int.TryParse(command, out var line))
                {
                    RecordJump();
                    MoveTo(LineTarget(line));
                }
                else if (command.StartsWith("e ") || command.StartsWith("edit "))
                {
                    if (_host.OpenPath(command[(command.IndexOf(' ') + 1)..].Trim()) is { } openProblem) Message = openProblem;
                }
                else if (SplitPattern().Match(command) is { Success: true } split)
                {
                    var path = split.Groups["path"].Value.Trim();
                    var sideBySide = split.Groups["name"].Value.StartsWith('v');
                    if (_host.SplitPane(sideBySide, path.Length > 0 ? path : null) is { } splitProblem) Message = splitProblem;
                }
                else if (command.StartsWith("se ") || command.StartsWith("set "))
                {
                    SetOptions(command[(command.IndexOf(' ') + 1)..]);
                }
                else if (!TrySubstitute(command, visualLines))
                {
                    Message = $"지원하지 않는 명령입니다: {command}";
                }
                break;
        }
    }

    // :set은 줄 번호만 안다. nu는 켜고, nonu는 끄고, nu!와 invnu는 뒤집는다. :set nu rnu처럼 여럿을 한 번에 줄 수 있다.
    void SetOptions(string options)
    {
        foreach (var option in options.Split(' ', StringSplitOptions.RemoveEmptyEntries))
        {
            switch (option)
            {
                case "nu" or "number": _host.SetLineNumbers(true, null); break;
                case "nonu" or "nonumber": _host.SetLineNumbers(false, null); break;
                case "nu!" or "number!" or "invnu" or "invnumber": _host.Run(HostCommand.ToggleLineNumbers); break;
                case "rnu" or "relativenumber": _host.SetLineNumbers(null, true); break;
                case "nornu" or "norelativenumber": _host.SetLineNumbers(null, false); break;
                case "rnu!" or "relativenumber!" or "invrnu" or "invrelativenumber": _host.Run(HostCommand.ToggleRelativeLineNumbers); break;
                default:
                    Message = $"지원하지 않는 설정입니다: {option}";
                    return;
            }
        }
    }

    // Vim의 :s를 글자 그대로 찾아 바꾼다. [범위]s/옛/새/[g][i]. 범위는 % 또는 줄 번호이고, 없으면 지금 줄이나 Visual로 고른 줄이다.
    bool TrySubstitute(string command, (int First, int Last)? visualLines)
    {
        var match = SubstitutePattern().Match(command);
        if (!match.Success) return false;

        var parts = SplitSubstitute(match.Groups["rest"].Value, match.Groups["delimiter"].Value[0]);
        var query = parts[0].Length > 0 ? parts[0] : _search;
        if (query.Length == 0)
        {
            Message = "찾을 글을 입력하세요: :s/옛/새/";
            return true;
        }

        var replacement = parts.Length > 1 ? parts[1] : "";
        var flags = parts.Length > 2 ? parts[2] : "";
        if (flags.Contains('c'))
        {
            Message = "하나씩 확인하며 바꾸려면 찾아 바꾸기 창(Ctrl+Alt+F)을 쓰세요.";
            return true;
        }

        var text = Text;
        var spans = Outline.LineSpans(text);
        var (first, last) = SubstituteRange(match, visualLines, Outline.Locate(text, _cursor).Line, spans.Count);
        var comparison = flags.Contains('i') ? StringComparison.OrdinalIgnoreCase : flags.Contains('I') ? StringComparison.Ordinal : TextSearch.ComparisonFor(query);

        var places = new List<int>();
        var lastChangedLine = first;
        for (var line = first; line <= last; line++)
        {
            var inLine = TextSearch.FindAll(text[spans[line].Start..spans[line].End], query, comparison: comparison);
            if (inLine.Count == 0) continue;

            lastChangedLine = line;
            foreach (var index in flags.Contains('g') ? inLine : inLine.Take(1)) places.Add(spans[line].Start + index);
        }

        _search = query;
        _searchWholeWord = false;
        if (places.Count == 0)
        {
            Message = $"찾을 수 없습니다: {query}";
            return true;
        }

        _editor.BeginChange();
        for (var i = places.Count - 1; i >= 0; i--) _editor.Replace(places[i], query.Length, replacement);
        _editor.EndChange();

        // 커서는 마지막으로 바꾼 줄에 선다. 바꾼 글에 줄바꿈이 있으면 그만큼 아래다.
        var lastLine = lastChangedLine + places.Count * replacement.Count(c => c == '\n');
        var newSpans = Outline.LineSpans(Text);
        MoveTo(FirstNonBlank(newSpans[Math.Min(lastLine, newSpans.Count - 1)].Start));
        ClearSearchHighlight();
        Message = $"{places.Count}곳을 바꿨습니다.";
        return true;
    }

    [System.Text.RegularExpressions.GeneratedRegex(@"^(?<from>%|'<|\d+|\.|\$)?(?:,(?<to>'>|\d+|\.|\$))?s(?<delimiter>[^\sA-Za-z0-9\\])(?<rest>.*)$")]
    private static partial System.Text.RegularExpressions.Regex SubstitutePattern();

    // :vs [파일]과 :sp [파일]. :vsplit, :vsp, :split도 같다.
    [System.Text.RegularExpressions.GeneratedRegex(@"^(?<name>vs|vsp|vsplit|sp|split)(?:\s+(?<path>.*))?$")]
    private static partial System.Text.RegularExpressions.Regex SplitPattern();

    // 칸(Vim의 창) 명령. Ctrl+W와 Space w 뒤에 누르는 키다. prefix는 없는 키를 알릴 때 쓴다.
    void RunWindowCommand(char c, string prefix)
    {
        switch (c)
        {
            case 'v': _host.SplitPane(sideBySide: true, null); break;
            case 's': _host.SplitPane(sideBySide: false, null); break;
            case 'h':
                // 맨 왼쪽 칸에서는 사이드바로 간다.
                if (!_host.FocusPane('h') && !_host.FocusSidebar()) Message = "파일 사이드바가 닫혀 있습니다. Space e로 엽니다.";
                break;
            case 'j' or 'k' or 'l' or 'w' or 'W' or 'p':
                _host.FocusPane(c);
                break;
            case 'q': ExecuteEx("q"); break;
            // Doom Emacs는 SPC w d로도 닫는다. Vim의 Ctrl+W d는 다른 명령이라 받지 않는다.
            case 'c':
            case 'd' when prefix == "SPC w":
                if (!_host.ClosePane()) Message = "마지막 칸은 닫지 않습니다. 창을 닫으려면 :q";
                break;
            case 'o':
                if (!_host.OnlyPane()) Message = "칸이 하나뿐입니다.";
                break;
            case '=': _host.EqualizePanes(); break;
            default: Message = $"없는 명령입니다: {prefix} {c}"; break;
        }
    }

    static (int First, int Last) SubstituteRange(System.Text.RegularExpressions.Match match, (int First, int Last)? visualLines, int current, int lineCount)
    {
        var from = match.Groups["from"].Value;
        var to = match.Groups["to"].Value;
        if (from == "%") return (0, lineCount - 1);
        if (from.Length == 0 || from == "'<") return visualLines ?? (current, current);

        int Line(string text) => text switch
        {
            "." => current,
            "$" => lineCount - 1,
            _ => Math.Clamp(int.Parse(text) - 1, 0, lineCount - 1),
        };
        var first = Line(from);
        var last = to.Length > 0 ? Line(to) : first;
        return (Math.Min(first, last), Math.Max(first, last));
    }

    // 구분 문자로 나눈다. \/ 는 글자 그대로의 /, \n은 줄바꿈, \t는 탭이다.
    static string[] SplitSubstitute(string rest, char delimiter)
    {
        var parts = new List<string>();
        var current = new StringBuilder();
        for (var i = 0; i < rest.Length; i++)
        {
            var c = rest[i];
            if (c == '\\' && i + 1 < rest.Length)
            {
                var next = rest[++i];
                current.Append(next switch
                {
                    'n' => "\n",
                    't' => "\t",
                    _ when next == delimiter || next == '\\' => next.ToString(),
                    _ => "\\" + next,
                });
            }
            else if (c == delimiter && parts.Count < 2)
            {
                parts.Add(current.ToString());
                current.Clear();
            }
            else
            {
                current.Append(c);
            }
        }
        parts.Add(current.ToString());
        return [.. parts];
    }

    void ResetCommand()
    {
        _count = 0;
        _operatorCount = 0;
        _operator = '\0';

        // ys로 범위를 정했거나 cs로 바꿀 글자를 받았으면 다음 글자를 기다린다.
        _pending = _surroundTarget is not null ? SurroundCharKey : _surroundFrom != '\0' ? SurroundChangeToKey : '\0';
    }

    void Cancel()
    {
        var hadCommand = !IsFresh;
        _surroundTarget = null;
        _surroundFrom = '\0';
        _leaderViaM = false;
        ResetCommand();
        if (hadCommand) return;

        // LazyVim처럼 Esc로 찾은 글자 표시를 지운다. n을 누르면 다시 표시한다.
        if (IsVisual) LeaveVisual();
        else ClearSearchHighlight();
    }

    void HandleNormal(char c)
    {
        var count = Math.Max(_count, 1);
        switch (c)
        {
            case 'g' or 'f' or 'F' or 't' or 'T' or 'r' or 'Z' or ']' or '[' or CtrlW or 'm' or '\'' or '`' or 'z':
                _pending = c;
                return;
            case LeaderKey:
                _leaderViaM = false;
                _pending = c;
                return;
            case 'd' or 'c' or 'y' or '>' or '<':
                _operator = c;
                _operatorCount = _count;
                _count = 0;
                return;
            case 'i': StartInsert(_cursor); break;
            case 'a': StartInsert(_cursor < LineEnd(_cursor) ? StepRight(_cursor) : _cursor); break;
            case 'I':
                // org-mode처럼 제목·목록 기호를 건너뛰고 글 앞에서 시작한다.
                var lineStart = LineStart(_cursor);
                StartInsert(lineStart + Outline.TextStart(Text[lineStart..LineEnd(_cursor)]));
                break;
            case 'A': StartInsert(LineEnd(_cursor)); break;
            case 'o': OpenLine(below: true); break;
            case 'O': OpenLine(below: false); break;
            case 'x': ApplyCharwise('d', _cursor, StepRightInLine(_cursor, count)); break;
            case 'X': ApplyCharwise('d', StepLeftInLine(_cursor, count), _cursor); break;
            case 's': ApplyCharwise('c', _cursor, StepRightInLine(_cursor, count)); break;
            case 'S': ApplyLinewise('c', _cursor, LineBelow(_cursor, count - 1)); break;
            case 'D': ApplyCharwise('d', _cursor, LineEnd(LineBelow(_cursor, count - 1))); break;
            case 'C': ApplyCharwise('c', _cursor, LineEnd(LineBelow(_cursor, count - 1))); break;
            case 'Y': ApplyLinewise('y', _cursor, LineBelow(_cursor, count - 1)); break;
            case 'p': Paste(after: true, count); break;
            case 'P': Paste(after: false, count); break;
            case 'J': JoinLines(count); break;
            case '~': ToggleCase(count); break;
            case 'u': Undo(count); break;
            case CtrlR: Redo(count); break;
            case '.': RepeatLastChange(count); break;
            case 'v': StartVisual(VimState.Visual); break;
            case 'V': StartVisual(VimState.VisualLine); break;
            case ':' or '/' or '?': _host.OpenCommandLine(c); break;
            case TabKey: RunFoldCommand('a'); break;
            case BackTabKey: RunFoldCommand('A'); break;
            case '*' or '#': SearchWordAtCursor(c == '*'); break;
            case 'H': _host.Run(HostCommand.PreviousDocument); break;
            case 'L': _host.Run(HostCommand.NextDocument); break;
            case CtrlO: GoToJump(_jumps.Back(_editor.Current, _editor.Base + _cursor)); break;
            case CtrlI: GoToJump(_jumps.Forward()); break;
            case CtrlH: RunWindowCommand('h', "Ctrl+W"); break;
            case CtrlJ: RunWindowCommand('j', "Ctrl+W"); break;
            case CtrlK: RunWindowCommand('k', "Ctrl+W"); break;
            case CtrlL: RunWindowCommand('l', "Ctrl+W"); break;
            case EnterKey when ActOnCursorLine(): break;
            default:
                if (!TryDisplayMotion(c, count) && TryMotion(c, count, out var motion))
                {
                    if (c is 'G' or 'n' or 'N' or '{' or '}') RecordJump();
                    Move(motion);
                }
                break;
        }
        ResetCommand();
    }

    // Doom Emacs의 RET: 링크면 따라가고, 체크박스면 켜고 끈다. 그 밖에는 false를 돌려주어 Vim처럼 다음 줄로 간다.
    bool ActOnCursorLine()
    {
        if (LinkAtCursor() is { } target)
        {
            FollowLink(target);
            return true;
        }

        var lineStart = LineStart(_cursor);
        if (!Outline.IsCheckboxLine(Text, Outline.Locate(Text, lineStart).Line)) return false;

        ToggleLines(Outline.ToggleCheckbox);
        return true;
    }

    string? LinkAtCursor()
    {
        var lineStart = LineStart(_cursor);
        return MarkdownLinks.At(Text[lineStart..LineEnd(_cursor)], _cursor - lineStart);
    }

    void FollowLink(string target)
    {
        RecordJump();
        if (_host.FollowLink(target) is { } problem) Message = problem;
    }

    void GoToJump((DocumentState Document, int Offset)? target)
    {
        if (target is not { } jump)
        {
            Message = "더 갈 곳이 없습니다.";
            return;
        }

        if (jump.Document != _editor.Current) _host.SwitchTo(jump.Document);
        MoveTo(jump.Offset - _editor.Base);
    }

    // *, #: 커서의 단어를 통째로 찾는다.
    void SearchWordAtCursor(bool forward)
    {
        if (WordObject(around: false, big: false) is not { } word || IsSpaceAt(_cursor))
        {
            Message = "커서가 단어 위에 있어야 합니다.";
            return;
        }

        _search = Text[word.Start..word.End];
        _searchWholeWord = true;
        _searchForward = forward;

        // 커서가 단어 가운데에 있어도 같은 단어를 다시 찾지 않도록 단어의 시작에서 찾는다.
        _cursor = word.Start;
        var found = FindSearchMatch(forward);
        if (found < 0) return;

        RecordJump();
        MoveTo(found);
    }

    void SetMark(char name)
    {
        if (!char.IsAsciiLetterLower(name))
        {
            Message = "마크 이름은 a부터 z까지입니다.";
            return;
        }

        var anchor = _editor.Current.Document.CreateAnchor(_editor.Base + _cursor);
        anchor.SurviveDeletion = true;
        _editor.Current.Marks[name] = anchor;
        Message = $"마크 {name}";
    }

    // ` 는 그 글자로, ' 는 그 줄의 글 시작으로 간다.
    Motion? MarkMotion(char kind, char name)
    {
        if (!_editor.Current.Marks.TryGetValue(name, out var anchor))
        {
            Message = $"마크가 없습니다: {name}";
            return null;
        }

        var target = anchor.Offset - _editor.Base;
        if (target < 0 || target > Text.Length)
        {
            Message = "구역 밖의 마크입니다.";
            return null;
        }
        return kind == '`' ? new Motion(target, MotionKind.Exclusive) : new Motion(FirstNonBlank(target), MotionKind.Linewise);
    }

    void PickMark()
    {
        var items = _editor.Current.Marks
            .OrderBy(mark => mark.Key)
            .Select(mark => new PickerItem($"{mark.Key}  {LineLabel(_editor.Current, mark.Value.Offset)}", "", mark.Value.Offset))
            .ToList();
        if (items.Count == 0) Message = "마크가 없습니다. m과 글자로 만듭니다.";
        else _host.Pick("마크", items, item => JumpTo((int)item.Value! - _editor.Base));
    }

    void PickJump()
    {
        var items = _jumps.Entries
            .Select(jump => new PickerItem(LineLabel(jump.Document, jump.Offset), "", jump))
            .ToList();
        if (items.Count == 0)
        {
            Message = "점프 기록이 없습니다.";
            return;
        }

        _host.Pick("점프 기록", items, item =>
        {
            var (document, offset) = ((DocumentState Document, int Offset))item.Value!;
            RecordJump();
            if (document != _editor.Current) _host.SwitchTo(document);
            JumpTo(offset - _editor.Base, record: false);
        });
    }

    static string LineLabel(DocumentState document, int offset)
    {
        var line = document.Document.GetLineByOffset(offset);
        return $"{line.LineNumber}: {document.Document.GetText(line).Trim()}";
    }

    void HandleOperatorTarget(char c)
    {
        var count = Math.Max(_operatorCount, 1) * Math.Max(_count, 1);
        if (c is 'i' or 'a' or 'g' or 'f' or 'F' or 't' or 'T' or ']' or '[' or '\'' or '`')
        {
            _pending = c;
            return;
        }

        if (c == 's' && _operator is 'y' or 'd' or 'c')
        {
            StartSurround();
            return;
        }

        if (c == 's' && _operator == SurroundOperator)
        {
            // yss: 줄 전체. 제목·목록 기호와 끝 공백은 빼고 감싼다.
            var lineStart = LineStart(_cursor);
            var lineEnd = LineEnd(_cursor);
            var start = lineStart + Outline.TextStart(Text[lineStart..lineEnd]);
            SetSurroundTarget(Math.Min(start, lineEnd), lineEnd, linewise: false);
        }
        else if (c == _operator)
        {
            ApplyLinewise(_operator, _cursor, LineBelow(_cursor, count - 1));
        }
        else if (_operator == 'c' && c is 'w' or 'W' && !IsSpaceAt(_cursor))
        {
            // cw는 뒤 공백을 남긴다.
            var end = EndOfWord(_cursor, c == 'W');
            for (var n = 1; n < count; n++) end = WordEnd(end, c == 'W');
            ApplyCharwise('c', _cursor, StepRight(end));
        }
        else if (TryMotion(c, count, out var motion))
        {
            ApplyMotion(c, motion);
        }
        ResetCommand();
    }

    void HandlePending(char c)
    {
        var kind = _pending;
        _pending = '\0';
        var count = Math.Max(_operatorCount, 1) * Math.Max(_count, 1);
        switch (kind)
        {
            case 'g':
                if (c == 'g') Perform(c, GoToLine(_count > 0 ? _count : 1), jump: true);
                else if (c == 'h') Perform(c, HeadingMotion(HeadingJump.Parent, count), jump: true);
                else if (c == 'j' && _operator == '\0') MoveDisplayLines(count);
                else if (c == 'k' && _operator == '\0') MoveDisplayLines(-count);
                else if (c is 'x' or 'f' && _operator == '\0')
                {
                    if (LinkAtCursor() is { } target2) FollowLink(target2);
                    else Message = "커서가 링크 위에 있어야 합니다.";
                }
                else Message = $"없는 명령입니다: g {c}";
                break;
            case 'm':
                SetMark(c);
                break;
            case '\'' or '`':
                Perform(c, MarkMotion(kind, c), jump: true);
                break;
            case ']' or '[':
                HandleBracket(kind == ']', c, count);
                break;
            case 'f' or 'F' or 't' or 'T':
                _findKind = kind;
                _findTarget = c;
                Perform(c, FindMotion(kind, c, count, repeat: false));
                break;
            case 'r':
                ReplaceChars(c, count);
                break;
            case 'Z':
                if (c == 'Z') ExecuteEx("x");
                else if (c == 'Q') ExecuteEx("q!");
                else Message = $"없는 명령입니다: Z {c}";
                break;
            case 'i' or 'a':
                if (c is 'p' or 'R')
                {
                    if (LineObject(kind == 'a', c) is { } lines) ApplyLineObject(lines.First, lines.Last);
                }
                else if (TextObject(kind == 'a', c) is { } range)
                {
                    ApplyTextObject(range.Start, range.End);
                }
                break;
            case 'z':
                if (c is 't' or 'z' or 'b' or EnterKey or '.' or '-') ScrollCursorLine(c);
                else RunFoldCommand(c);
                break;
            case CtrlW:
                RunWindowCommand(c, "Ctrl+W");
                break;
            case WindowPrefix:
                RunWindowCommand(c, "SPC w");
                break;
            case NotesPrefix:
                if (c == 'o') _host.Run(HostCommand.OpenNotesFolder);
                // Doom Emacs의 SPC n d(날짜 노트).
                else if (c == 'd') _host.Run(HostCommand.OpenTodayNote);
                // 제목 한 줄로 새 노트(Doom의 SPC n f처럼 노트를 만든다).
                else if (c == 'n') _host.Run(HostCommand.NewNote);
                // 노트 루트 _templates/에서 마크다운 템플릿을 골라 넣는다.
                else if (c == 't') _host.Run(HostCommand.InsertTemplate);
                // 커서가 있는 구역을 새 노트로 뺀다(extract).
                else if (c == 'e') _host.Run(HostCommand.ExtractNote);
                // 이 노트를 가리키는 노트(backlinks).
                else if (c == 'b') _host.Run(HostCommand.Backlinks);
                // 여러 노트의 빈 체크박스(questions).
                else if (c == 'q') _host.Run(HostCommand.OpenCheckboxes);
                // 읽다가 걸린 곳에 메모를 붙이고(remark), 붙인 메모를 모아 본다.
                else if (c == 'r') _host.Run(HostCommand.AddReadingNote);
                else if (c == 'R') _host.Run(HostCommand.PickReadingNote);
                // 커서의 단어를 설정 노트에서 찾는다(setting).
                else if (c == 's') _host.Run(HostCommand.FindSetting);
                // 장면의 버전을 남기고(version), 남긴 버전과 견준다.
                else if (c == 'v') _host.Run(HostCommand.SaveVersion);
                else if (c == 'V') _host.Run(HostCommand.CompareVersion);
                // 글쓰기 규칙을 옆에 띄운다(guide).
                else if (c == 'g') _host.Run(HostCommand.ToggleRules);
                else Message = $"없는 명령입니다: SPC n {c}";
                break;
            case OpenPrefix:
                if (c == 'p') _host.ToggleSidebar();
                else Message = $"없는 명령입니다: SPC o {c}";
                break;
            case SurroundCharKey:
                if (_surroundTarget is { } target) Surround(target, c);
                _surroundTarget = null;
                break;
            case SurroundDeleteKey:
                ChangeSurrounding(c, "", "");
                break;
            case SurroundChangeFromKey:
                _surroundFrom = c;
                break;
            case SurroundChangeToKey:
                var from = _surroundFrom;
                _surroundFrom = '\0';
                if (!char.IsControl(c))
                {
                    var (open, close) = SurroundPair(c);
                    ChangeSurrounding(from, open, close);
                }
                break;
            case LeaderKey:
                // Doom Emacs의 org-mode 명령은 SPC m h처럼 m을 거치므로, 손에 익은 m은 건너뛴다.
                if (c == 'm')
                {
                    _leaderViaM = true;
                    _pending = LeaderKey;
                    return;
                }
                if (LeaderPrefix(c) is { } prefix)
                {
                    _pending = prefix;
                    return;
                }
                RunLeaderCommand(c);
                break;
            case SectionPrefix:
                RunSectionCommand(c);
                break;
            case FilePrefix:
                RunFileCommand(c);
                break;
            case DocumentPrefix:
                RunDocumentCommand(c);
                break;
            case LinkPrefix:
                if (c == 'l') _host.Run(HostCommand.InsertLink);
                else Message = $"없는 명령입니다: SPC l {c}";
                break;
            case TogglePrefix:
                if (c == 'z') _host.Run(HostCommand.ToggleZen);
                else if (c == 'Z') _host.Run(HostCommand.ToggleZenFullscreen);
                else if (c == 'c') _host.Run(HostCommand.PickTheme);
                else if (c == 'l') _host.Run(HostCommand.ToggleLineNumbers);
                else if (c == 'r') _host.Run(HostCommand.ToggleRelativeLineNumbers);
                else if (c == 'h') _host.Run(HostCommand.ToggleHeadingSize);
                else if (c == 'm') _host.Run(HostCommand.ToggleHideMarkup);
                else if (c == 'i') _host.Run(HostCommand.ToggleImages);
                else Message = $"없는 명령입니다: SPC t {c}";
                break;
            case InterfacePrefix:
                if (c == 'z') _host.Run(HostCommand.ToggleZen);
                else Message = $"없는 명령입니다: SPC u {c}";
                break;
            case QuitPrefix:
                // Doom의 SPC q q. 저장하지 않은 문서는 창을 닫을 때처럼 하나씩 묻는다.
                if (c == 'q') _host.Run(HostCommand.Quit);
                else Message = $"없는 명령입니다: SPC q {c}";
                break;
        }
        ResetCommand();
    }

    static char? LeaderPrefix(char c) => c switch
    {
        's' => SectionPrefix,
        'o' => OpenPrefix,
        'f' => FilePrefix,
        'b' => DocumentPrefix,
        'l' => LinkPrefix,
        't' => TogglePrefix,
        'u' => InterfacePrefix,
        'q' => QuitPrefix,
        'w' => WindowPrefix,
        'n' => NotesPrefix,
        _ => null,
    };

    void RunFileCommand(char c)
    {
        switch (c)
        {
            case 'f': _host.Run(HostCommand.FindFile); break;
            case 'r': _host.Run(HostCommand.RecentFiles); break;
            case 's':
                if (_host.Save()) Message = "저장했습니다.";
                break;
            case 'S': _host.Run(HostCommand.SaveAs); break;
            default: Message = $"없는 명령입니다: SPC f {c}"; break;
        }
    }

    void RunDocumentCommand(char c)
    {
        switch (c)
        {
            case 'b': _host.Run(HostCommand.Documents); break;
            case 'n' or ']': _host.Run(HostCommand.NextDocument); break;
            case 'p' or '[': _host.Run(HostCommand.PreviousDocument); break;
            case 'd' or 'k': _host.Run(HostCommand.CloseDocument); break;
            case 'O': _host.Run(HostCommand.CloseOtherDocuments); break;
            case 'K': _host.Run(HostCommand.CloseAllDocuments); break;
            case 'N': _host.Run(HostCommand.NewDocument); break;
            default: Message = $"없는 명령입니다: SPC b {c}"; break;
        }
    }

    void RunLeaderCommand(char c)
    {
        switch (c)
        {
            case 'h' or '*': ToggleLines(Outline.ToggleHeading); break;
            case 'i': ToggleLines(Outline.ToggleListItem); break;
            case 'x': ToggleLines(Outline.ToggleCheckbox); break;
            case 'e': _host.ToggleSidebar(); break;
            case LeaderKey: _host.Run(HostCommand.FindFile); break;

            // Doom Emacs에서 SPC .은 파일 찾기이고, SPC m .은 제목 찾기다.
            case '.': _host.Run(_leaderViaM ? HostCommand.Headings : HostCommand.FindFile); break;
            case ',': _host.Run(HostCommand.Documents); break;
            case '`': _host.Run(HostCommand.OtherDocument); break;
            case '/': _host.Run(HostCommand.SearchFolder); break;

            // Doom Emacs의 SPC h는 제목 키가 차지하므로, LazyVim의 SPC ?와 Doom의 M-x 자리인 SPC :로 연다.
            case '?' or ':': _host.Run(HostCommand.KeySearch); break;
            default: Message = $"없는 명령입니다: SPC {c}"; break;
        }
    }

    // Doom Emacs의 SPC m s: 커서가 구역 어디에 있든 그 구역 전체에 적용한다.
    void RunSectionCommand(char c)
    {
        if (c == 'N')
        {
            Widen();
            return;
        }

        switch (c)
        {
            case 'i':
                _host.Run(HostCommand.Headings);
                return;
            case 's' or 'b':
                _host.Run(HostCommand.SearchLines);
                return;
            case 'p':
                _host.Run(HostCommand.SearchFolder);
                return;
            case 'r':
                PickMark();
                return;
            case 'J':
                PickJump();
                return;
            case 'R':
                _host.Run(HostCommand.FindReplace);
                return;
        }

        var text = Text;
        var line = Outline.Locate(text, _cursor).Line;
        if (Outline.SectionLines(text, line, includeTrailingBlanks: c == 'd') is not { } section)
        {
            Message = "제목 아래에서 쓸 수 있습니다.";
            return;
        }

        var spans = Outline.LineSpans(text);
        var heading = spans[section.First].Start;
        if (IsVisual)
        {
            _keys.Clear();
            State = VimState.Normal;
        }

        switch (c)
        {
            case 'k' or 'j':
                _editor.Select(heading, 0);
                if (!Outline.Move(_editor, c == 'k' ? -1 : 1)) Message = "더 옮길 수 없습니다.";
                MoveTo(_editor.SelectionStart);
                CompleteChange();
                break;
            case 'h' or 'l':
                _editor.Select(heading, 0);
                if (!Outline.ChangeLevel(_editor, c == 'h' ? -1 : 1, withChildren: true)) Message = "더 옮길 수 없습니다.";
                MoveTo(FirstNonBlank(_editor.SelectionStart));
                CompleteChange();
                break;
            case 'd':
                ApplyLinewise('d', heading, spans[section.Last].Start);
                break;
            case 'y':
                ApplyLinewise('y', heading, spans[section.Last].Start);
                break;
            case 'n':
                NarrowTo(heading, spans[section.Last].End);
                break;
            default:
                Message = $"없는 명령입니다: SPC s {c}";
                break;
        }
    }

    // Doom Emacs의 접기 키. 접혀서 커서가 숨었으면 그 제목 줄로 옮긴다.
    // zt zz zb: 커서 줄을 화면의 맨 위·가운데·맨 아래로 굴린다. 커서는 그대로다. Visual 선택도 그대로 둔다.
    // 숫자를 붙이면 그 번호의 줄로 같은 열을 지켜 간다. z Enter, z., z-는 같은 곳으로 굴리고 줄의 첫 글자로 간다.
    void ScrollCursorLine(char c)
    {
        if (_count > 0)
        {
            var spans = Outline.LineSpans(Text);
            MoveTo(AtColumn(spans[Math.Min(_count, spans.Count) - 1].Start), keepColumn: true);
        }
        if (c is EnterKey or '.' or '-') MoveTo(FirstNonBlank(_cursor));
        _editor.ScrollLineTo(_cursor, c switch { 't' or EnterKey => 0, 'z' or '.' => 0.5, _ => 1 });
    }

    void RunFoldCommand(char c)
    {
        if (IsVisual) return;

        var folds = _editor.Folds;
        switch (c)
        {
            case 'a':
                if (!folds.Toggle(_cursor)) Message = "접을 내용이 없습니다.";
                break;
            case 'c' or 'C':
                if (!folds.Close(_cursor)) Message = "접을 내용이 없습니다.";
                break;
            case 'o': folds.Open(_cursor); break;
            case 'O': folds.OpenSubtree(_cursor); break;
            case 'M': folds.CloseAll(); break;
            case 'R': folds.OpenAll(); break;
            case 'm': folds.ShowFewerLevels(); break;
            case 'r': folds.ShowMoreLevels(); break;
            case 'A': folds.CycleAll(); break;
            case 'n': NarrowToSection(); return;
            case 'N': Widen(); return;
            default:
                Message = $"없는 명령입니다: z {c}";
                return;
        }

        if (folds.Around(_cursor) is { } fold) MoveTo(FirstNonBlank(LineStart(fold.Start)));
        else MoveTo(_cursor);
    }

    void NarrowToSection()
    {
        var text = Text;
        if (Outline.SectionLines(text, Outline.Locate(text, _cursor).Line, includeTrailingBlanks: false) is not { } section)
        {
            Message = "제목 아래에서 쓸 수 있습니다.";
            return;
        }

        var spans = Outline.LineSpans(text);
        NarrowTo(spans[section.First].Start, spans[section.Last].End);
    }

    void NarrowTo(int start, int end)
    {
        if (IsVisual) State = VimState.Normal;
        _editor.Narrow(start, end);
        MoveTo(_editor.SelectionStart);
    }

    void Widen()
    {
        if (!_editor.IsNarrowed)
        {
            Message = "구역만 보는 중이 아닙니다.";
            return;
        }

        _editor.Widen();
        MoveTo(_editor.SelectionStart);
    }

    // ys, ds, cs를 받은 뒤: ys는 이어서 범위를, ds와 cs는 글자를 받는다.
    void StartSurround()
    {
        var op = _operator;
        _count = 0;
        if (op == 'y')
        {
            _operator = SurroundOperator;
            return;
        }

        _operator = '\0';
        _pending = op == 'd' ? SurroundDeleteKey : SurroundChangeFromKey;
    }

    void SetSurroundTarget(int start, int end, bool linewise) => _surroundTarget = new SurroundTarget(start, end, linewise);

    // vim-surround와 같다: 여는 괄호는 안쪽에 공백을 넣고, 닫는 괄호는 붙인다. 그 밖의 글자는 양쪽에 그대로 쓴다.
    static (string Open, string Close) SurroundPair(char c) => c switch
    {
        '(' => ("( ", " )"),
        '[' => ("[ ", " ]"),
        '{' => ("{ ", " }"),
        ')' or 'b' => ("(", ")"),
        ']' or 'r' => ("[", "]"),
        '}' or 'B' => ("{", "}"),
        '<' or '>' or 'a' => ("<", ">"),
        _ => (c.ToString(), c.ToString()),
    };

    void Surround(SurroundTarget target, char c)
    {
        if (char.IsControl(c)) return;

        // Visual에서 한 변경은 . 으로 되풀이하지 않는다.
        if (IsVisual)
        {
            _keys.Clear();
            State = VimState.Normal;
        }

        var (open, close) = SurroundPair(c);
        if (target.Linewise)
        {
            open += _editor.Newline;
            close = _editor.Newline + close;
        }

        _editor.BeginChange();
        ReplaceRange(target.End, target.End, close);
        ReplaceRange(target.Start, target.Start, open);
        _editor.EndChange();
        MoveTo(target.Start);
        CompleteChange();
    }

    // ds, cs: 커서를 둘러싼 한 쌍을 지우거나 바꾼다. 여는 괄호로 고르면 안쪽 공백도 함께 없앤다.
    void ChangeSurrounding(char c, string open, string close)
    {
        if (char.IsControl(c)) return;

        if (SurroundingRange(c) is not { } pair)
        {
            Message = $"둘러싼 글자를 찾을 수 없습니다: {c}";
            return;
        }

        var text = Text;
        var innerStart = pair.Start + 1;
        var innerEnd = pair.End - 1;
        if (c is '(' or '[' or '{')
        {
            while (innerStart < innerEnd && text[innerStart] is ' ' or '\t') innerStart++;
            while (innerEnd > innerStart && text[innerEnd - 1] is ' ' or '\t') innerEnd--;
        }

        _editor.BeginChange();
        ReplaceRange(innerEnd, pair.End, close);
        ReplaceRange(pair.Start, innerStart, open);
        _editor.EndChange();
        MoveTo(pair.Start);
        CompleteChange();
    }

    (int Start, int End)? SurroundingRange(char c) => c switch
    {
        '(' or ')' or 'b' or '[' or ']' or '{' or '}' or 'B' or '<' or '>' or '"' or '\'' or '`' => TextObject(around: true, c),
        'r' => TextObject(around: true, ']'),
        'a' => TextObject(around: true, '>'),
        _ => NearestPair(c),
    };

    // 괄호가 아닌 글자는 줄 안에서 커서에 가장 가까운 앞뒤 한 쌍을 고른다. *굵게*의 별표 같은 것이다.
    (int Start, int End)? NearestPair(char c)
    {
        var text = Text;
        var lineStart = LineStart(_cursor);
        var lineEnd = LineEnd(_cursor);
        var before = -1;
        for (var i = _cursor - 1; i >= lineStart && before < 0; i--)
        {
            if (text[i] == c) before = i;
        }

        var after = -1;
        for (var i = _cursor + 1; i < lineEnd && after < 0; i++)
        {
            if (text[i] == c) after = i;
        }

        // 커서가 그 글자 위에 있으면 뒤에 짝이 있을 때 여는 쪽으로, 없으면 닫는 쪽으로 본다.
        if (_cursor < lineEnd && text[_cursor] == c)
        {
            if (after >= 0) before = _cursor;
            else after = _cursor;
        }
        return before >= 0 && after >= 0 ? (before, after + 1) : null;
    }

    void HandleBracket(bool forward, char c, int count)
    {
        if (c == 'h') Perform(c, HeadingMotion(forward ? HeadingJump.NextSameLevel : HeadingJump.PreviousSameLevel, count), jump: true);
        else if (c == (forward ? ']' : '[')) Perform(c, HeadingMotion(forward ? HeadingJump.Next : HeadingJump.Previous, count), jump: true);
        else if (c == 'b' && _operator == '\0' && !IsVisual) _host.Run(forward ? HostCommand.NextDocument : HostCommand.PreviousDocument);
        else if (c == LeaderKey && _operator == '\0' && !IsVisual) InsertBlankLines(forward, count);
        else Message = $"없는 명령입니다: {(forward ? ']' : '[')} {c}";
    }

    Motion? HeadingMotion(HeadingJump jump, int count)
    {
        var text = Text;
        var line = Outline.Locate(text, _cursor).Line;
        var spans = Outline.LineSpans(text);
        var moved = false;
        for (var n = 0; n < count; n++)
        {
            // Doom Emacs처럼 보이는 제목으로만 간다.
            var next = Outline.FindHeading(text, line, jump);
            while (next >= 0 && _editor.Folds.Around(spans[next].Start) is not null) next = Outline.FindHeading(text, next, jump);
            if (next < 0) break;
            line = next;
            moved = true;
        }
        return moved ? new Motion(FirstNonBlank(spans[line].Start), MotionKind.Exclusive) : null;
    }

    // Doom Emacs의 ] SPC, [ SPC: 커서는 그대로 두고 빈 줄만 넣는다.
    void InsertBlankLines(bool below, int count)
    {
        var lines = string.Concat(Enumerable.Repeat(_editor.Newline, count));
        if (below)
        {
            var end = LineEnd(_cursor);
            ReplaceRange(end, end, lines);
            MoveTo(_cursor);
        }
        else
        {
            var start = LineStart(_cursor);
            ReplaceRange(start, start, lines);
            MoveTo(_cursor + lines.Length);
        }
        CompleteChange();
    }

    // 줄 단위 텍스트 객체: p는 문단, R은 evil-org처럼 제목이 감싸는 구역이다. 줄 안의 위치 두 개를 돌려준다.
    (int First, int Last)? LineObject(bool around, char c)
    {
        var text = Text;
        var spans = Outline.LineSpans(text);
        var line = Outline.Locate(text, _cursor).Line;
        if (c == 'R')
        {
            if (Outline.SectionLines(text, line, includeTrailingBlanks: around) is not { } section) return null;

            // iR은 제목 줄을 뺀 본문이다.
            var first = around ? section.First : section.First + 1;
            return first > section.Last ? null : (spans[first].Start, spans[section.Last].Start);
        }

        bool IsBlank(int i) => string.IsNullOrWhiteSpace(text[spans[i].Start..spans[i].End]);
        var blank = IsBlank(line);
        var top = line;
        var bottom = line;
        while (top > 0 && IsBlank(top - 1) == blank) top--;
        while (bottom + 1 < spans.Count && IsBlank(bottom + 1) == blank) bottom++;
        if (around)
        {
            // ap는 뒤 빈 줄까지, 뒤에 빈 줄이 없으면 앞 빈 줄까지 포함한다.
            var after = bottom;
            while (after + 1 < spans.Count && IsBlank(after + 1) != blank) after++;
            if (after > bottom) bottom = after;
            else while (top > 0 && IsBlank(top - 1) != blank) top--;
        }
        return (spans[top].Start, spans[bottom].Start);
    }

    void ApplyLineObject(int first, int last)
    {
        if (IsVisual)
        {
            State = VimState.VisualLine;
            _anchor = first;
            _cursor = Clamp(last);
            ApplySelection();
        }
        else
        {
            ApplyLinewise(_operator, first, last);
        }
    }

    // 지금 줄이나 Visual로 고른 줄을 바꾼다. 빈 줄이 새 제목·항목이 되면 바로 입력할 수 있게 한다.
    void ToggleLines(Func<EditorBuffer, bool> toggle)
    {
        // Visual에서 한 변경은 . 으로 되풀이하지 않는다.
        if (IsVisual) _keys.Clear();

        var startsEmptyLine = toggle(_editor);
        State = VimState.Normal;
        if (startsEmptyLine)
        {
            StartInsert(_editor.SelectionStart);
        }
        else
        {
            MoveTo(_editor.SelectionStart);
            CompleteChange();
        }
    }

    void ApplyTextObject(int start, int end)
    {
        if (IsVisual)
        {
            State = VimState.Visual;
            _anchor = start;
            _cursor = Clamp(StepLeft(end));
            ApplySelection();
        }
        else
        {
            ApplyCharwise(_operator, start, end);
        }
    }

    void Perform(char key, Motion? motion, bool jump = false)
    {
        if (motion is not { } m) return;

        if (_operator != '\0')
        {
            ApplyMotion(key, m);
            return;
        }
        if (jump && !IsVisual) RecordJump();
        Move(m);
    }

    void Move(Motion motion)
    {
        var sticky = motion.StickToEnd || (motion.KeepColumn && _stickToEnd);
        MoveTo(motion.Target, motion.KeepColumn);
        _stickToEnd = sticky;
    }

    void MoveTo(int index, bool keepColumn = false)
    {
        _cursor = Clamp(index);

        // 찾기처럼 접힌 곳으로 바로 가면 그곳을 편다. 움직임은 접힌 곳을 건너뛰므로 여기에 오지 않는다.
        _editor.Folds.Reveal(_cursor);
        if (!keepColumn) RememberColumn();
        ApplySelection();
        ScrollCursorIntoView();
    }

    void RememberColumn()
    {
        _column = _cursor - LineStart(_cursor);
        _stickToEnd = false;
    }

    void ApplySelection()
    {
        if (IsVisual)
        {
            var (start, end) = VisualRange();
            _editor.Select(start, end - start);
        }
        else
        {
            _editor.Select(_cursor, 0);
        }
    }

    void ScrollCursorIntoView() => _editor.ScrollIntoView(_cursor);

    (int Start, int End) VisualRange()
    {
        var low = Math.Min(_anchor, _cursor);
        var high = Math.Max(_anchor, _cursor);
        if (State == VimState.VisualLine)
        {
            var next = NextVisibleLine(high);
            return (LineStart(low), next < 0 ? Text.Length : next);
        }
        return (low, high < LineEnd(high) ? StepRight(high) : high);
    }

    void StartVisual(VimState state)
    {
        _anchor = _cursor;
        State = state;
        ApplySelection();
    }

    void LeaveVisual()
    {
        State = VimState.Normal;
        MoveTo(_cursor);
    }

    void HandleVisual(char c)
    {
        var count = Math.Max(_count, 1);
        switch (c)
        {
            case 'g' or 'f' or 'F' or 't' or 'T' or 'i' or 'a' or ']' or '[' or '\'' or '`':
                _pending = c;
                return;
            case LeaderKey:
                _leaderViaM = false;
                _pending = c;
                return;
            case 'v' or 'V':
                var target = c == 'v' ? VimState.Visual : VimState.VisualLine;
                if (State == target)
                {
                    LeaveVisual();
                }
                else
                {
                    State = target;
                    ApplySelection();
                }
                break;
            case 'o':
                (_anchor, _cursor) = (_cursor, _anchor);
                ApplySelection();
                break;
            case 'd' or 'x': RunVisualOperator('d'); break;
            case 'y': RunVisualOperator('y'); break;
            case 'c' or 's': RunVisualOperator('c'); break;
            case 'S':
                var (selectedStart, selectedEnd) = VisualRange();
                var linewise = State == VimState.VisualLine;
                if (linewise) selectedEnd = LineEnd(selectedEnd > selectedStart ? selectedEnd - 1 : selectedStart);
                SetSurroundTarget(selectedStart, selectedEnd, linewise);
                break;
            case '>' or '<': RunVisualOperator(c); break;
            case 'p': ReplaceSelectionWithRegister(); break;
            case ':' or '/' or '?': _host.OpenCommandLine(c); break;
            default:
                if (!TryDisplayMotion(c, count) && TryMotion(c, count, out var motion)) Move(motion);
                break;
        }
        ResetCommand();
    }

    void RunVisualOperator(char op)
    {
        var low = Math.Min(_anchor, _cursor);
        var high = Math.Max(_anchor, _cursor);
        var wholeLines = State == VimState.VisualLine;
        var (start, end) = VisualRange();

        // Visual에서 한 변경은 . 으로 되풀이하지 않는다.
        _keys.Clear();
        State = VimState.Normal;
        if (wholeLines) ApplyLinewise(op, low, high);
        else ApplyCharwise(op, start, end);
    }

    void ReplaceSelectionWithRegister()
    {
        PickUpClipboard();
        var (start, end) = VisualRange();
        var replaced = Text[start..end];
        var pasted = _register;

        _keys.Clear();
        State = VimState.Normal;
        ReplaceRange(start, end, pasted);
        SetRegister(replaced, linewise: false);
        MoveTo(start);
    }

    bool TryMotion(char c, int count, out Motion motion)
    {
        Motion? result = c switch
        {
            'h' => new Motion(StepLeftInLine(_cursor, count), MotionKind.Exclusive),
            'l' => new Motion(StepRightInLine(_cursor, count), MotionKind.Exclusive),
            'j' => Vertical(count),
            'k' => Vertical(-count),
            '0' => new Motion(LineStart(_cursor), MotionKind.Exclusive),
            '^' => new Motion(FirstNonBlank(_cursor), MotionKind.Exclusive),
            '$' => EndOfLine(count),
            'w' => new Motion(Repeat(count, i => WordForward(i, false)), MotionKind.Exclusive),
            'W' => new Motion(Repeat(count, i => WordForward(i, true)), MotionKind.Exclusive),
            'b' => new Motion(Repeat(count, i => WordBack(i, false)), MotionKind.Exclusive),
            'B' => new Motion(Repeat(count, i => WordBack(i, true)), MotionKind.Exclusive),
            'e' => new Motion(Repeat(count, i => WordEnd(i, false)), MotionKind.Inclusive),
            'E' => new Motion(Repeat(count, i => WordEnd(i, true)), MotionKind.Inclusive),
            'G' => GoToLine(_count > 0 ? _count : int.MaxValue),
            '}' => new Motion(Repeat(count, ParagraphForward), MotionKind.Exclusive),
            '%' => MatchPairMotion(),
            '{' => new Motion(Repeat(count, ParagraphBack), MotionKind.Exclusive),
            ';' => _findKind == '\0' ? null : FindMotion(_findKind, _findTarget, count, repeat: true),
            ',' => _findKind == '\0' ? null : FindMotion(Reversed(_findKind), _findTarget, count, repeat: true),
            'n' => SearchMotion(_searchForward),
            'N' => SearchMotion(!_searchForward),
            EnterKey or '+' => NextLineMotion(count),
            '-' => NextLineMotion(-count),
            _ => null,
        };
        motion = result ?? default;
        return result is not null;
    }

    bool TryDisplayMotion(char c, int count)
    {
        var lines = c switch
        {
            CtrlD => count * ViewLines() / 2,
            CtrlU => -count * ViewLines() / 2,
            PageDownKey => count * ViewLines(),
            PageUpKey => -count * ViewLines(),
            _ => 0,
        };
        if (lines == 0) return false;

        MoveDisplayLines(lines);
        return true;
    }

    int ViewLines() => _editor.ViewLines();

    void MoveDisplayLines(int delta)
    {
        if (!_editor.IsLoaded) return;

        MoveTo(Visible(_editor.MoveDisplayLines(_cursor, delta)));
    }

    int Repeat(int count, Func<int, int> step)
    {
        var i = _cursor;
        for (var n = 0; n < count; n++)
        {
            var next = step(i);

            // 접힌 곳은 없는 것처럼 건너뛴다.
            while (_editor.Folds.Around(next) is { } fold) next = next > i ? AfterFold(fold) : step(fold.Start);
            i = next;
        }
        return i;
    }

    int AfterFold((int Start, int End) fold)
    {
        var after = NextLineStart(fold.End);
        return after >= 0 ? after : fold.Start;
    }

    // 접혀서 보이지 않는 위치면 접힌 줄의 끝, 아니면 그대로다.
    int Visible(int index) => _editor.Folds.Around(index) is { } fold ? fold.Start : index;

    // 접힌 줄을 건너뛴 다음 줄의 시작. 없으면 -1.
    int NextVisibleLine(int i) => NextLineStart(_editor.Folds.EndOwnedBy(LineEnd(i)) ?? i);

    int PreviousVisibleLine(int i)
    {
        var previous = PreviousLineStart(i);
        return previous >= 0 && _editor.Folds.Around(previous) is { } fold ? LineStart(fold.Start) : previous;
    }

    Motion? Vertical(int delta)
    {
        var start = LineStart(_cursor);
        var moved = false;
        for (var n = 0; n < Math.Abs(delta); n++)
        {
            var next = delta > 0 ? NextVisibleLine(start) : PreviousVisibleLine(start);
            if (next < 0) break;
            start = next;
            moved = true;
        }
        return moved ? new Motion(AtColumn(start), MotionKind.Linewise, KeepColumn: true) : null;
    }

    Motion? NextLineMotion(int delta)
    {
        var moved = Vertical(delta);
        return moved is { } m ? new Motion(FirstNonBlank(m.Target), MotionKind.Linewise) : null;
    }

    Motion EndOfLine(int count)
    {
        var line = LineBelow(_cursor, count - 1);
        var end = LineEnd(line);
        return new Motion(end > LineStart(line) ? StepLeft(end) : end, MotionKind.Inclusive, StickToEnd: true);
    }

    Motion GoToLine(int number)
    {
        var target = LineTarget(number);
        return new Motion(FirstNonBlank(_editor.Folds.Around(target) is { } fold ? LineStart(fold.Start) : target), MotionKind.Linewise);
    }

    int LineTarget(int number)
    {
        var spans = Outline.LineSpans(Text);
        var line = Math.Clamp(number - 1, 0, spans.Count - 1);
        return FirstNonBlank(spans[line].Start);
    }

    int AtColumn(int lineStart)
    {
        var end = LineEnd(lineStart);
        return Clamp(_stickToEnd ? end : Math.Min(lineStart + _column, end));
    }

    int WordForward(int i, bool big)
    {
        var text = Text;
        if (i < text.Length && !char.IsWhiteSpace(text[i]))
        {
            var kind = CharClass(text[i], big);
            while (i < text.Length && CharClass(text[i], big) == kind) i++;
        }

        // 빈 줄도 단어로 친다.
        while (i < text.Length && char.IsWhiteSpace(text[i]))
        {
            if (text[i] == '\n' && i + 1 < text.Length && text[i + 1] is '\r' or '\n') return i + 1;
            i++;
        }
        return i;
    }

    int WordEnd(int i, bool big)
    {
        var text = Text;
        i++;
        while (i < text.Length && char.IsWhiteSpace(text[i])) i++;
        if (i >= text.Length) return Math.Max(text.Length - 1, 0);
        return EndOfWord(i, big);
    }

    int EndOfWord(int i, bool big)
    {
        var text = Text;
        var kind = CharClass(text[i], big);
        while (i + 1 < text.Length && CharClass(text[i + 1], big) == kind) i++;
        return i;
    }

    int WordBack(int i, bool big)
    {
        var text = Text;
        if (i == 0) return 0;

        i--;
        while (i > 0 && char.IsWhiteSpace(text[i]))
        {
            // 빈 줄도 단어로 친다.
            if (text[i] == '\n' && LineStart(i) == LineEnd(LineStart(i))) return LineStart(i);
            i--;
        }

        var kind = CharClass(text[i], big);
        while (i > 0 && CharClass(text[i - 1], big) == kind) i--;
        return i;
    }

    static int CharClass(char c, bool big)
    {
        if (char.IsWhiteSpace(c)) return 0;
        if (big) return 1;
        return char.IsLetterOrDigit(c) || c == '_' ? 2 : 1;
    }

    bool IsSpaceAt(int i) => i >= Text.Length || char.IsWhiteSpace(Text[i]);

    bool IsBlankLine(int lineStart) => string.IsNullOrWhiteSpace(Text[lineStart..LineEnd(lineStart)]);

    int ParagraphForward(int i)
    {
        var line = LineStart(i);
        while (line >= 0 && IsBlankLine(line)) line = NextLineStart(line);
        while (line >= 0 && !IsBlankLine(line)) line = NextLineStart(line);
        return line < 0 ? Text.Length : line;
    }

    int ParagraphBack(int i)
    {
        var line = LineStart(i);
        while (line >= 0 && IsBlankLine(line)) line = PreviousLineStart(line);
        while (line >= 0 && !IsBlankLine(line)) line = PreviousLineStart(line);
        return line < 0 ? 0 : line;
    }

    static char Reversed(char kind) => kind switch
    {
        'f' => 'F',
        'F' => 'f',
        't' => 'T',
        _ => 't',
    };

    Motion? FindMotion(char kind, char target, int count, bool repeat)
    {
        var text = Text;
        var start = LineStart(_cursor);
        var end = LineEnd(_cursor);
        var forward = kind is 'f' or 't';
        var step = forward ? 1 : -1;
        var till = kind is 't' or 'T';

        // ; 로 되풀이할 때 t는 바로 앞 글자에 멈춰 있으므로 한 칸 건너뛰고 찾는다.
        var i = repeat && till ? _cursor + step : _cursor;
        for (var n = 0; n < count; n++)
        {
            i += step;
            while (i >= start && i < end && text[i] != target) i += step;
            if (i < start || i >= end) return null;
        }
        return new Motion(till ? i - step : i, forward ? MotionKind.Inclusive : MotionKind.Exclusive);
    }

    // %: 커서의 괄호, 괄호 위가 아니면 이 줄에서 커서 뒤의 첫 괄호와 짝인 괄호로 간다. 따옴표는 Vim처럼 다루지 않는다.
    Motion? MatchPairMotion()
    {
        const string opens = "([{";
        const string closes = ")]}";
        var text = Text;
        var end = LineEnd(_cursor);
        var i = _cursor;
        while (i < end && opens.IndexOf(text[i]) < 0 && closes.IndexOf(text[i]) < 0) i++;
        if (i >= end) return null;

        var forward = opens.IndexOf(text[i]) >= 0;
        var open = forward ? text[i] : opens[closes.IndexOf(text[i])];
        var close = forward ? closes[opens.IndexOf(text[i])] : text[i];
        var depth = 0;
        for (var j = i; j >= 0 && j < text.Length; j += forward ? 1 : -1)
        {
            if (text[j] == open) depth += forward ? 1 : -1;
            else if (text[j] == close) depth += forward ? -1 : 1;
            if (depth == 0) return new Motion(j, MotionKind.Inclusive);
        }
        return null;
    }

    Motion? SearchMotion(bool forward)
    {
        var found = FindSearchMatch(forward);
        return found < 0 ? null : new Motion(found, MotionKind.Exclusive);
    }

    int FindSearchMatch(bool forward)
    {
        if (_search.Length == 0)
        {
            Message = "찾을 글을 먼저 입력하세요: /글자";
            return -1;
        }

        var text = Text;
        var found = TextSearch.Next(text, _search, _cursor, forward, _searchWholeWord, out var wrapped);
        if (found < 0)
        {
            ClearSearchHighlight();
            Message = $"찾을 수 없습니다: {_search}";
            return -1;
        }

        ShowSearchHighlight(found);
        var matches = TextSearch.FindAll(text, _search, _searchWholeWord);
        var count = $"[{matches.IndexOf(found) + 1}/{matches.Count}]";
        Message = wrapped ? $"{count} {(forward ? "끝까지 찾아서 처음으로 돌아왔습니다." : "처음까지 찾아서 끝으로 돌아왔습니다.")}" : count;
        return found;
    }

    (int Start, int End)? TextObject(bool around, char c) => c switch
    {
        'w' => WordObject(around, big: false),
        'W' => WordObject(around, big: true),
        '"' or '\'' or '`' => QuoteObject(around, c),
        '(' or ')' or 'b' => PairObject(around, '(', ')'),
        '[' or ']' => PairObject(around, '[', ']'),
        '{' or '}' or 'B' => PairObject(around, '{', '}'),
        '<' or '>' => PairObject(around, '<', '>'),
        _ => null,
    };

    (int Start, int End)? WordObject(bool around, bool big)
    {
        var text = Text;
        var lineStart = LineStart(_cursor);
        var lineEnd = LineEnd(_cursor);
        if (lineStart == lineEnd) return null;

        var kind = CharClass(text[_cursor], big);
        var start = _cursor;
        var end = _cursor;
        while (start > lineStart && CharClass(text[start - 1], big) == kind) start--;
        while (end < lineEnd && CharClass(text[end], big) == kind) end++;
        if (!around) return (start, end);

        // aw는 뒤 공백까지, 뒤에 공백이 없으면 앞 공백까지 포함한다.
        var afterSpaces = end;
        while (afterSpaces < lineEnd && char.IsWhiteSpace(text[afterSpaces])) afterSpaces++;
        if (afterSpaces > end) return (start, afterSpaces);

        while (start > lineStart && char.IsWhiteSpace(text[start - 1])) start--;
        return (start, end);
    }

    (int Start, int End)? QuoteObject(bool around, char quote)
    {
        var text = Text;
        var lineEnd = LineEnd(_cursor);
        var open = -1;
        for (var i = LineStart(_cursor); i < lineEnd; i++)
        {
            if (text[i] != quote) continue;
            if (open < 0)
            {
                open = i;
            }
            else
            {
                if (i >= _cursor) return around ? (open, i + 1) : (open + 1, i);
                open = -1;
            }
        }
        return null;
    }

    (int Start, int End)? PairObject(bool around, char open, char close)
    {
        var text = Text;
        var start = -1;
        var depth = 0;
        for (var i = Math.Min(_cursor, text.Length - 1); i >= 0; i--)
        {
            if (text[i] == close && i != _cursor)
            {
                depth++;
            }
            else if (text[i] == open)
            {
                if (depth == 0)
                {
                    start = i;
                    break;
                }
                depth--;
            }
        }
        if (start < 0) return null;

        depth = 0;
        for (var i = start + 1; i < text.Length; i++)
        {
            if (text[i] == open)
            {
                depth++;
            }
            else if (text[i] == close)
            {
                if (depth == 0) return around ? (start, i + 1) : (start + 1, i);
                depth--;
            }
        }
        return null;
    }

    void ApplyMotion(char key, Motion motion)
    {
        var op = _operator;
        var from = _cursor;
        var to = motion.Target;
        if (motion.Kind == MotionKind.Linewise)
        {
            ApplyLinewise(op, Math.Min(from, to), Math.Max(from, to));
            return;
        }

        var start = Math.Min(from, to);
        var end = Math.Max(from, to);
        if (motion.Kind == MotionKind.Inclusive && end < LineEnd(end)) end = StepRight(end);

        if (key is 'w' or 'W' && LineStart(to) > LineStart(from))
        {
            // dw는 줄 끝 단어에서 다음 줄로 넘어가지 않고, 접힌 줄도 건드리지 않는다.
            var lineEnd = Visible(LineEnd(LineStart(to) - 1));
            if (lineEnd > start) end = lineEnd;
        }
        else if (motion.Kind == MotionKind.Exclusive && end > start && end == LineStart(end))
        {
            // 줄 맨 앞에서 끝나는 이동은 앞줄 끝까지로 본다. 시작도 줄 맨 앞이면 줄 단위로 처리한다.
            var previousEnd = LineEnd(end - 1);
            if (start <= FirstNonBlank(start))
            {
                ApplyLinewise(op, start, previousEnd);
                return;
            }
            end = previousEnd;
        }

        ApplyCharwise(op, start, end);
    }

    void ApplyCharwise(char op, int start, int end)
    {
        var selected = Text[start..end];
        switch (op)
        {
            case SurroundOperator:
                // 뒤 공백은 감싸지 않는다.
                while (end > start && char.IsWhiteSpace(Text[end - 1])) end--;
                SetSurroundTarget(start, end, linewise: false);
                break;
            case 'y':
                if (selected.Length > 0) Yank(selected, linewise: false);
                MoveTo(start);
                break;
            case 'd':
                if (selected.Length == 0) return;
                SetRegister(selected, linewise: false);
                ReplaceRange(start, end, "");
                MoveTo(start);
                CompleteChange();
                break;
            case 'c':
                if (selected.Length > 0) SetRegister(selected, linewise: false);
                ReplaceRange(start, end, "");
                StartInsert(start);
                break;
            default:
                ApplyLinewise(op, start, end > start ? end - 1 : start);
                break;
        }
    }

    void ApplyLinewise(char op, int a, int b)
    {
        if (op == SurroundOperator)
        {
            SetSurroundTarget(LineStart(a), LineEnd(b), linewise: true);
            return;
        }

        // Vim처럼 접힌 줄은 한 줄로 친다. cc는 보이는 제목만 바꾸고 숨은 글은 남긴다.
        var withFold = op == 'c' ? null : _editor.Folds.EndOwnedBy(LineEnd(b));
        if (withFold is { } foldEnd)
        {
            b = foldEnd;
            Message = op switch
            {
                'd' => "접힌 줄까지 잘라냈습니다. u로 되돌립니다.",
                'y' => "접힌 줄까지 복사했습니다.",
                _ => "",
            };
        }

        var text = Text;
        var first = LineStart(a);
        var lastEnd = LineEnd(b);
        var next = NextLineStart(b);
        var body = text[first..lastEnd];
        switch (op)
        {
            case 'y':
                Yank(body, linewise: true);
                MoveTo(LineStart(_cursor) != first ? AtColumn(first) : _cursor);
                break;
            case 'd':
                SetRegister(body, linewise: true);
                if (next >= 0)
                {
                    ReplaceRange(first, next, "");
                    MoveTo(FirstNonBlank(first));
                }
                else if (first > 0)
                {
                    var previousEnd = LineEnd(first - 1);
                    ReplaceRange(previousEnd, lastEnd, "");
                    MoveTo(FirstNonBlank(Visible(previousEnd)));
                }
                else
                {
                    ReplaceRange(first, lastEnd, "");
                    MoveTo(0);
                }
                CompleteChange();
                break;
            case 'c':
                SetRegister(body, linewise: true);
                var indent = text[first..IndentEnd(first)];
                ReplaceRange(first, lastEnd, indent);
                StartInsert(first + indent.Length);
                break;
            case '>' or '<':
                var firstLine = Outline.Locate(text, first).Line;
                var lastLine = Outline.Locate(text, lastEnd).Line;
                if (!Outline.ShiftLines(_editor, firstLine, lastLine, op == '>' ? 1 : -1)) Message = "더 옮길 수 없습니다.";
                MoveTo(FirstNonBlank(first));
                CompleteChange();
                break;
        }
    }

    void SetRegister(string text, bool linewise)
    {
        _register = text;
        _registerLinewise = linewise;
        _seenClipboard = _host.ReadClipboard();
    }

    void Yank(string text, bool linewise)
    {
        _register = text;
        _registerLinewise = linewise;
        var copied = linewise ? text + Environment.NewLine : text;
        _host.WriteClipboard(copied);
        _seenClipboard = copied;
    }

    void PickUpClipboard()
    {
        var clipboard = _host.ReadClipboard();
        if (clipboard is null || clipboard == _seenClipboard) return;

        _seenClipboard = clipboard;
        _registerLinewise = clipboard.EndsWith('\n');
        _register = _registerLinewise ? clipboard.TrimEnd('\r', '\n') : clipboard;
    }

    void Paste(bool after, int count)
    {
        PickUpClipboard();
        // 다른 프로그램이나 다른 문서에서 온 글은 줄바꿈이 다를 수 있으므로 이 문서의 줄바꿈으로 맞춘다.
        var newline = _editor.Newline;
        var register = _register.Replace("\r\n", "\n").Replace("\n", newline);
        if (_registerLinewise)
        {
            var lines = string.Join(newline, Enumerable.Repeat(register, count));
            if (after)
            {
                var end = _editor.Folds.EndOwnedBy(LineEnd(_cursor)) ?? LineEnd(_cursor);
                ReplaceRange(end, end, newline + lines);
                MoveTo(FirstNonBlank(end + newline.Length));
            }
            else
            {
                var start = LineStart(_cursor);
                ReplaceRange(start, start, lines + newline);
                MoveTo(FirstNonBlank(start));
            }
        }
        else
        {
            if (register.Length == 0) return;

            var at = after && _cursor < LineEnd(_cursor) ? StepRight(_cursor) : _cursor;
            var pasted = string.Concat(Enumerable.Repeat(register, count));
            ReplaceRange(at, at, pasted);
            MoveTo(pasted.Contains('\n') ? at : at + pasted.Length - 1);
        }
        CompleteChange();
    }

    void OpenLine(bool below)
    {
        var start = LineStart(_cursor);
        var indent = Text[start..IndentEnd(start)];
        var newline = _editor.Newline;
        if (below)
        {
            var end = _editor.Folds.EndOwnedBy(LineEnd(_cursor)) ?? LineEnd(_cursor);
            ReplaceRange(end, end, newline + indent);
            StartInsert(end + newline.Length + indent.Length);
        }
        else
        {
            ReplaceRange(start, start, indent + newline);
            StartInsert(start + indent.Length);
        }
    }

    void JoinLines(int count)
    {
        var text = Text;
        var lineEnd = LineEnd(_cursor);
        var joined = new StringBuilder();
        var position = lineEnd;
        var joinPoint = -1;
        for (var n = 0; n < Math.Max(count - 1, 1); n++)
        {
            var next = NextLineStart(position);
            if (next < 0) break;

            var nextEnd = LineEnd(next);
            var content = text[next..nextEnd].TrimStart();
            var left = joined.Length > 0 ? joined[^1] : lineEnd > LineStart(_cursor) ? text[lineEnd - 1] : ' ';
            var separator = content.Length == 0 || char.IsWhiteSpace(left) ? "" : " ";
            joinPoint = lineEnd + joined.Length;
            joined.Append(separator).Append(content);
            position = nextEnd;
        }
        if (joinPoint < 0) return;

        ReplaceRange(lineEnd, position, joined.ToString());
        MoveTo(joinPoint);
        CompleteChange();
    }

    void ReplaceChars(char c, int count)
    {
        if (char.IsControl(c)) return;

        var end = _cursor;
        var lineEnd = LineEnd(_cursor);
        for (var n = 0; n < count; n++)
        {
            if (end >= lineEnd) return;
            end = StepRight(end);
        }
        ReplaceRange(_cursor, end, new string(c, count));
        MoveTo(_cursor + count - 1);
        CompleteChange();
    }

    void ToggleCase(int count)
    {
        var end = StepRightInLine(_cursor, count);
        if (end == _cursor) return;

        var toggled = new StringBuilder();
        foreach (var c in Text[_cursor..end]) toggled.Append(char.IsUpper(c) ? char.ToLowerInvariant(c) : char.ToUpperInvariant(c));
        ReplaceRange(_cursor, end, toggled.ToString());
        MoveTo(end);
        CompleteChange();
    }

    void Undo(int count)
    {
        for (var n = 0; n < count && _editor.CanUndo; n++)
        {
            if (_editor.Undo()) continue;

            Message = "구역 밖의 변경은 전체 보기에서 되돌릴 수 있습니다.";
            break;
        }
        MoveTo(_editor.SelectionStart);
    }

    void Redo(int count)
    {
        for (var n = 0; n < count && _editor.CanRedo; n++)
        {
            if (_editor.Redo()) continue;

            Message = "구역 밖의 변경은 전체 보기에서 다시 할 수 있습니다.";
            break;
        }
        MoveTo(_editor.SelectionStart);
    }

    void RepeatLastChange(int count)
    {
        if (_lastChange is null) return;

        var keys = _lastChange;
        var inserted = _lastInserted;
        var caretAt = _lastInsertedCaret;
        ResetCommand();
        _replaying = true;
        for (var n = 0; n < count; n++)
        {
            foreach (var key in keys) Process(key);
            if (State != VimState.Insert) continue;

            var at = _editor.SelectionStart;
            ReplaceRange(at, at, inserted);
            _editor.Select(at + caretAt, 0);
            Process(EscapeKey);
        }
        _replaying = false;
    }

    void CompleteChange()
    {
        if (_replaying || _keys.Count == 0) return;

        _lastChange = [.. _keys];
        _lastInserted = "";
        _lastInsertedCaret = 0;
    }

    void StartInsert(int index)
    {
        State = VimState.Insert;
        _insertStart = index;
        _editor.Select(index, 0);
        _editor.SealUndo();
    }

    void LeaveInsert()
    {
        var caret = _editor.SelectionStart + _editor.SelectionLength;
        if (!_replaying && _keys.Count > 0)
        {
            _lastChange = [.. _keys];
            var typed = caret >= _insertStart ? Text[_insertStart..caret] : "";
            _lastInserted = typed + AutoPairs.PendingClosers(typed, Text[caret..]);
            _lastInsertedCaret = typed.Length;
        }

        State = VimState.Normal;
        MoveTo(caret > LineStart(caret) ? StepLeft(caret) : caret);
    }

    void ReplaceRange(int start, int end, string value)
    {
        // 선택을 옮기기 전에 변경 묶음을 열어야 실행 취소가 원래 커서 위치로 돌아간다.
        _editor.BeginChange();
        _editor.Select(start, end - start);
        _editor.SelectedText = value;
        _editor.EndChange();
    }

    int LineStart(int i)
    {
        var text = Text;
        return i <= 0 || text.Length == 0 ? 0 : text.LastIndexOf('\n', Math.Min(i, text.Length) - 1) + 1;
    }

    int LineEnd(int i)
    {
        var text = Text;
        var newline = i >= text.Length ? -1 : text.IndexOf('\n', i);
        if (newline < 0) return text.Length;
        return newline > 0 && text[newline - 1] == '\r' ? newline - 1 : newline;
    }

    int NextLineStart(int i)
    {
        var text = Text;
        var newline = i >= text.Length ? -1 : text.IndexOf('\n', i);
        return newline < 0 ? -1 : newline + 1;
    }

    int PreviousLineStart(int i)
    {
        var start = LineStart(i);
        return start == 0 ? -1 : LineStart(start - 1);
    }

    int LineBelow(int i, int lines)
    {
        var line = LineStart(i);
        for (var n = 0; n < lines; n++)
        {
            var next = NextVisibleLine(line);
            if (next < 0) break;
            line = next;
        }
        return line;
    }

    int IndentEnd(int lineStart)
    {
        var text = Text;
        var end = LineEnd(lineStart);
        var i = lineStart;
        while (i < end && text[i] is ' ' or '\t') i++;
        return i;
    }

    int FirstNonBlank(int i) => Clamp(IndentEnd(LineStart(i)));

    // Normal 모드의 커서는 글자 위에만 있으므로 줄 끝을 넘어가지 않는다.
    int Clamp(int i)
    {
        i = Math.Clamp(i, 0, Text.Length);
        var end = LineEnd(i);
        return i >= end && end > LineStart(i) ? StepLeft(end) : i;
    }

    int StepRight(int i) => i < Text.Length && char.IsHighSurrogate(Text[i]) ? i + 2 : i + 1;

    int StepLeft(int i) => i >= 2 && char.IsLowSurrogate(Text[i - 1]) ? i - 2 : i - 1;

    int StepRightInLine(int i, int count)
    {
        var end = LineEnd(i);
        for (var n = 0; n < count && i < end; n++) i = StepRight(i);
        return i;
    }

    int StepLeftInLine(int i, int count)
    {
        var start = LineStart(i);
        for (var n = 0; n < count && i > start; n++) i = StepLeft(i);
        return i;
    }
}
