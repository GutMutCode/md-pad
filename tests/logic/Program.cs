using System.IO;
using System.Text.Json;
using System.Text.RegularExpressions;
using System.Windows.Interop;
using System.Windows.Threading;
using ICSharpCode.AvalonEdit;
using ICSharpCode.AvalonEdit.Document;
using MdPad;

namespace MdPad.LogicTests;

// 문자열의 | 는 커서, « » 는 선택 범위를 뜻한다.
static class Program
{
    const string E = "\u001b";
    static readonly string CtrlR = VimMode.CtrlR.ToString();

    static int _passed;
    static int _failed;

    sealed class FakeHost : IVimHost
    {
        public bool Dirty;
        public bool SaveResult = true;
        public int Saves;
        public bool Closed;
        public bool Discarded;
        public char Prompt;
        public string? Clipboard;
        public int ClipboardWrites;

        public bool IsDirty => Dirty;

        public bool Save()
        {
            Saves++;
            return SaveResult;
        }

        public void CloseWindow(bool discardChanges)
        {
            Closed = true;
            Discarded = discardChanges;
        }

        public void OpenCommandLine(char prompt) => Prompt = prompt;

        public string? ReadClipboard() => Clipboard;

        public void WriteClipboard(string text)
        {
            Clipboard = text;
            ClipboardWrites++;
        }

        public int SidebarToggles;
        public bool SidebarOpen;
        public int SidebarFocuses;

        public void ToggleSidebar() => SidebarToggles++;

        public bool FocusSidebar()
        {
            SidebarFocuses++;
            return SidebarOpen;
        }

        public List<HostCommand> Commands = [];
        public List<string> FollowedLinks = [];
        public string? LinkProblem;
        public List<string> OpenedPaths = [];
        public List<DocumentState> SwitchedTo = [];
        public string? PickTitle;
        public List<PickerItem> PickItems = [];
        public Action<PickerItem>? PickAccept;
        public bool SaveAllResult = true;
        public int SaveAlls;
        public string? CloseAllProblem;
        public List<bool> CloseAlls = [];

        public void Run(HostCommand command) => Commands.Add(command);

        public string? FollowLink(string target)
        {
            FollowedLinks.Add(target);
            return LinkProblem;
        }

        public string? OpenPath(string path)
        {
            OpenedPaths.Add(path);
            return null;
        }

        public void SwitchTo(DocumentState document)
        {
            SwitchedTo.Add(document);
            Editor.Switch(document);
        }

        public void Pick(string title, List<PickerItem> items, Action<PickerItem> accept)
        {
            PickTitle = title;
            PickItems = items;
            PickAccept = accept;
        }

        public bool SaveAll()
        {
            SaveAlls++;
            return SaveAllResult;
        }

        public string? CloseAll(bool discardChanges)
        {
            CloseAlls.Add(discardChanges);
            return CloseAllProblem;
        }

        public List<(bool? Number, bool? Relative)> LineNumberSets = [];

        public void SetLineNumbers(bool? number, bool? relative) => LineNumberSets.Add((number, relative));

        // 칸 명령은 차례대로 적어 둔다. Panes는 지금 칸의 수다.
        public int Panes = 1;
        public List<string> PaneCalls = [];

        public bool IsSplit => Panes > 1;

        public string? SplitPane(bool sideBySide, string? path)
        {
            PaneCalls.Add((sideBySide ? "vsplit" : "split") + (path is null ? "" : " " + path));
            Panes++;
            return null;
        }

        public bool FocusPane(char direction)
        {
            PaneCalls.Add("focus " + direction);
            return Panes > 1;
        }

        public bool ClosePane()
        {
            PaneCalls.Add("close");
            if (Panes < 2) return false;
            Panes--;
            return true;
        }

        public bool OnlyPane()
        {
            PaneCalls.Add("only");
            var closed = Panes > 1;
            Panes = 1;
            return closed;
        }

        public void EqualizePanes() => PaneCalls.Add("equalize");
    }

    sealed class FakeSidebarHost : IFileSidebarHost
    {
        public string? Opened;
        public string? OpenProblem;
        public bool Closed;
        public int EditorFocuses;
        public string? PromptLabel;
        public string? PromptInitial;
        public int PromptSelection;
        public Action<string>? Accept;
        public bool AllowDelete = true;
        public bool TrashWorks = true;
        public List<string> Trashed = [];
        public List<string> Deleted = [];
        public List<(string From, string To)> Moved = [];
        public string? Copied;

        public string? OpenDocument(string path)
        {
            if (OpenProblem is not null) return OpenProblem;
            Opened = path;
            return null;
        }

        public void CloseSidebar() => Closed = true;

        public void FocusEditor() => EditorFocuses++;

        public void AskForText(string label, string initial, int selectionLength, Action<string> accept)
        {
            PromptLabel = label;
            PromptInitial = initial;
            PromptSelection = selectionLength;
            Accept = accept;
        }

        public bool BeforeDeleting(string path) => AllowDelete;

        public void AfterDeleted(string path) => Deleted.Add(path);

        public void DocumentMoved(string from, string to) => Moved.Add((from, to));

        public bool SendToTrash(string path)
        {
            if (!TrashWorks) return false;
            Trashed.Add(path);
            if (Directory.Exists(path)) Directory.Delete(path, true);
            else File.Delete(path);
            return true;
        }

        public List<string> Changed = [];

        public void FilesChanged(string path) => Changed.Add(path);

        public void CopyText(string text) => Copied = text;

        public int KeySearches;

        public void ShowKeys() => KeySearches++;
    }

    [STAThread]
    static int Main()
    {
        OutlineAddSibling();
        OutlineAddHeading();
        OutlineAddAbove();
        OutlineAddSubheading();
        OutlineCheckbox();
        OutlineMove();
        OutlineToggleListItem();
        OutlineToggleHeading();
        OutlineChangeLevel();
        VimMotions();
        VimInsert();
        VimDelete();
        VimChange();
        VimYankAndPaste();
        VimOtherEdits();
        VimRepeat();
        VimVisual();
        VimShift();
        VimLeader();
        VimHeadingMotions();
        VimLineObjects();
        VimSearch();
        VimCommandLine();
        VimRobustness();
        VimSurround();
        VimFolding();
        VimNarrow();
        SidebarTree();
        SidebarFileManagement();
        SidebarVimKeys();
        PaneVimKeys();
        SidebarIcons();
        MarkupMarks();
        Images();
        RememberedFolds();
        GitSyncing();
        GitSetupPreparing();
        TextFileReading();
        Recovery();
        SearchText();
        FuzzyMatching();
        PickerState();
        ProjectFileSearch();
        RecentFileList();
        MarkdownLinkReading();
        DocumentModel();
        JumpHistory();
        DocumentSwitching();
        VimSearchWord();
        VimSubstitute();
        VimMarksAndJumps();
        VimLinks();
        VimHostCommands();
        KeySearchList();
        KeyGuideMatchesTheWindow();
        KeyGuideMatchesVim();
        KeyHints();
        PreviewHtmlLines();
        PreviewMatchesSpec();
        AutoPairsMatchSpec();
        SessionSavesAndRestores();
        ThemesAndHighlightMatchSpec();
        SharedFunctionsMatchSpec();
        LargeDocumentFoldsQuickly();
        AutoPairsUndoAndRepeat();
        VimScrollLine();
        VimLongJumpKeepsCaretInView();
        NotesFolderAvoidsOneDrive();
        LineNumbersCountWhatJMoves();
        TemplateQuickInsert();
        ExtractingNotes();
        BacklinksAndCheckboxes();
        ReadingBack();
        Rewriting();
        McpServerAndBridge();
        BackgroundPushing();
        DashboardAndFileWatch();

        Console.WriteLine($"{_passed} passed, {_failed} failed");
        return _failed == 0 ? 0 : 1;
    }

    // 새 글의 기본 폴더는 문서 폴더의 MdPad이고, 문서 폴더가 OneDrive 안이면 사용자 폴더의 MdPad다.
    static void NotesFolderAvoidsOneDrive()
    {
        const string Home = @"C:\Users\a";
        string?[] oneDrive = [@"C:\Users\a\OneDrive", null, ""];
        Check("notes: Documents outside OneDrive", NotesFolder.Choose(@"C:\Users\a\Documents", Home, oneDrive), @"C:\Users\a\Documents\MdPad");
        Check("notes: Documents moved into OneDrive", NotesFolder.Choose(@"C:\Users\a\OneDrive\Documents", Home, oneDrive), @"C:\Users\a\MdPad");
        Check("notes: OneDrive's own name for Documents", NotesFolder.Choose(@"C:\Users\a\OneDrive\문서", Home, oneDrive), @"C:\Users\a\MdPad");
        Check("notes: a work OneDrive not in the variables", NotesFolder.Choose(@"C:\Users\a\OneDrive - 회사\Documents", Home, [null]), @"C:\Users\a\MdPad");
        Check("notes: OneDrive on another drive", NotesFolder.Choose(@"D:\Docs", Home, [@"D:\OneDrive"]), @"D:\Docs\MdPad");
        Check("notes: no Documents folder", NotesFolder.Choose("", Home, oneDrive), @"C:\Users\a\MdPad");
        string? Note(string typed) => NotesFolder.NewNote(@"C:\n\림버스", typed) is { } note ? $"{note.Path}|{note.Title}" : null;
        Check("new note: spaces become _ in the name, not the title", Note("  카론의 노래 "), @"C:\n\림버스\카론의_노래.md|카론의 노래");
        Check("new note: characters a file name can't have are left out", Note("왜 잘될까?"), @"C:\n\림버스\왜_잘될까.md|왜 잘될까?");
        Check("new note: .md is not doubled", Note("음악.md"), @"C:\n\림버스\음악.md|음악");
        Check("new note: a folder in front goes below", Note("사건/AI 안경"), @"C:\n\림버스\사건\AI_안경.md|AI 안경");
        Check("new note: .. stays inside", Note(@"..\..\밖"), @"C:\n\림버스\밖.md|밖");
        Check("new note: nothing typed is nothing", Note("  ") is null && Note("??") is null);
        Check("notes: today's note is in the 노트 folder by date", NotesFolder.DailyNote(@"C:\Users\a\Documents\MdPad", new DateTime(2026, 11, 8, 23, 59, 0)), @"C:\Users\a\Documents\MdPad\노트\20261108.md");

        var custom = Path.Combine(Path.GetTempPath(), "MdPad.LogicTests.notes-" + Guid.NewGuid().ToString("N"));
        Environment.SetEnvironmentVariable("MDPAD_NOTES_DIR", custom);
        try
        {
            Check("notes: MDPAD_NOTES_DIR wins", NotesFolder.Current, custom);
            Check("notes: Ensure makes the folder", NotesFolder.Ensure() == custom && Directory.Exists(custom), custom);
        }
        finally
        {
            Environment.SetEnvironmentVariable("MDPAD_NOTES_DIR", null);
            if (Directory.Exists(custom)) Directory.Delete(custom);
        }
    }

    // 줄 번호와 상대 줄 번호. 상대 줄 번호는 접혀서 숨은 줄을 세지 않으므로, '5'라고 적힌 줄로 5j가 간다.
    static void LineNumbersCountWhatJMoves()
    {
        Check("number: a line shows its number", LineNumbering.Label(7, 3, 4, number: true, relative: false), "7");
        Check("number: the caret line too", LineNumbering.Label(3, 3, 0, number: true, relative: false), "3");
        Check("relative: other lines show the distance", LineNumbering.Label(7, 3, 4, number: false, relative: true), "4");
        Check("relative: the caret line is 0", LineNumbering.Label(3, 3, 0, number: false, relative: true), "0");
        Check("both: the caret line shows its number", LineNumbering.Label(3, 3, 0, number: true, relative: true), "3");
        Check("both: other lines show the distance", LineNumbering.Label(1, 3, 2, number: true, relative: true), "2");
        Check("neither shows nothing", LineNumbering.Label(7, 3, 4, number: false, relative: false), "");

        var hidden = new RangeSet([(3, 6), (9, 10)]);
        Check("distance without folds", LineNumbering.Distance(new RangeSet([]), 2, 8), 6);
        Check("distance skips hidden lines", LineNumbering.Distance(hidden, 2, 8), 3);
        Check("distance upward is the same", LineNumbering.Distance(hidden, 8, 2), 3);
        Check("distance past two folds", LineNumbering.Distance(hidden, 1, 11), 6);
        Check("a caret in hidden lines counts from the fold line", LineNumbering.VisibleLine(hidden, 4), 2);
        Check("a visible caret stays", LineNumbering.VisibleLine(hidden, 7), 7);
        Check("at least two digits", LineNumbering.Digits(5), 2);
        Check("digits grow with the lines", LineNumbering.Digits(1234), 4);

        // 실제로 접은 문서에서 nj가 거리 n인 줄로 가는지 본다.
        var editor = MakeEditor("|# A\na\nb\n# B\nc\n## C\nd\ne\n# D\nf");
        editor.Folds.Close(0);
        editor.Folds.Close(editor.Text.IndexOf("## C"));
        Dispatcher.CurrentDispatcher.Invoke(() => { }, DispatcherPriority.ApplicationIdle);
        var lines = LineNumberMargin.HiddenLines(Hosted!.TextArea.TextView, Hosted.Document);
        Check("folds hide the lines under their headings", string.Join(" ", lines.Ranges.Select(range => $"{range.Start}-{range.End}")), "2-4 7-9");
        for (var n = 1; n <= 5; n++)
        {
            var vim = new VimMode(editor, new FakeHost());
            foreach (var c in $"gg{n}j") vim.Process(c);
            var line = Hosted.Document.GetLineByOffset(vim.Cursor).LineNumber;
            Check($"{n}j lands on the line labeled {n}", LineNumbering.Distance(lines, 1, line), n);
        }

        string Set(string command)
        {
            var (_, vim, host) = Run("|a", "");
            vim.ExecuteCommandLine(':', command);
            return string.Join(",", host.LineNumberSets.Select(set => $"{set.Number?.ToString() ?? "-"}/{set.Relative?.ToString() ?? "-"}"))
                + string.Join(",", host.Commands) + vim.Message;
        }
        Check(":set nu", Set("set nu"), "True/-");
        Check(":set number", Set("set number"), "True/-");
        Check(":se nonu", Set("se nonu"), "False/-");
        Check(":set rnu", Set("set rnu"), "-/True");
        Check(":set norelativenumber", Set("set norelativenumber"), "-/False");
        Check(":set nu rnu", Set("set nu rnu"), "True/-,-/True");
        Check(":set nu! flips", Set("set nu!"), "ToggleLineNumbers");
        Check(":set invrnu flips", Set("set invrnu"), "ToggleRelativeLineNumbers");
        Check(":set of something else", Set("set list"), "지원하지 않는 설정입니다: list");
    }

    // 실행 취소 같은 기능은 편집기가 창에 올라가야 동작한다. 숨은 창이라 화면에 나타나지 않고 포커스도 가져가지 않는다.
    static readonly EditorBuffer Editor = CreateHostedEditor();

    static EditorBuffer CreateHostedEditor()
    {
        var editor = new TextEditor { WordWrap = true };
        Hosted = editor;
        var source = new HwndSource(new HwndSourceParameters("MdPad.LogicTests") { Width = 800, Height = 600, WindowStyle = 0 });
        source.RootVisual = editor;
        Dispatcher.CurrentDispatcher.Invoke(() => { }, DispatcherPriority.ApplicationIdle);
        return new EditorBuffer(editor);
    }

    // 제목이 1,220개인 큰 문서. 제목마다 글 전체를 다시 나누면 접는 데 몇 초씩 걸린다(macOS 앱의 largeFolds와 같은 문서).
    static void LargeDocumentFoldsQuickly()
    {
        var text = new System.Text.StringBuilder();
        for (var a = 0; a < 20; a++)
        {
            text.Append($"# Part {a}\n\nintro\n\n");
            for (var b = 0; b < 10; b++)
            {
                text.Append($"## Chapter {a}.{b}\n\nsome text here\n\n");
                for (var c = 0; c < 5; c++)
                {
                    text.Append($"### Section {a}.{b}.{c}\n\n- item\n  - sub\n- item\n\n```\ncode\n```\n\nparagraph line one\nline two\n\n");
                }
            }
        }
        var editor = MakeEditor("|" + text);
        var slowest = 0L;
        void Timed(Action action)
        {
            var watch = System.Diagnostics.Stopwatch.StartNew();
            action();
            slowest = Math.Max(slowest, watch.ElapsedMilliseconds);
        }
        Timed(editor.Folds.CloseAll);
        Check("large document: zM leaves the top headings", editor.Folds.Closed.Count(), 20);
        Timed(editor.Folds.ShowMoreLevels);
        Timed(editor.Folds.ShowMoreLevels);
        Check("large document: zr twice folds every heading", editor.Folds.Closed.Count(), 1220);
        Timed(editor.Folds.ShowFewerLevels);
        Timed(() => editor.Folds.Toggle(0));
        Timed(editor.Folds.OpenAll);
        Check("large document: folding takes under a second", slowest < 1000, $"{slowest} ms");
    }

    static EditorBuffer MakeEditor(string marked)
    {
        var editor = Editor;
        // 표처럼 글에 | 가 있으면 빈 « » 로 커서를 표시한다.
        var start = marked.IndexOf('«');
        var text = start >= 0 ? marked.Replace("«", "").Replace("»", "") : marked.Replace("|", "");

        // 앞선 테스트의 실행 취소 기록과 접힘이 섞이지 않게 한다.
        editor.Load(text);

        if (start >= 0) editor.Select(start, marked.IndexOf('»') - 1 - start);
        else editor.Select(marked.IndexOf('|'), 0);
        return editor;
    }

    static string Marked(EditorBuffer editor, int caret) => editor.Text.Insert(caret, "|").Replace("\r\n", "\n");

    static void Check(string name, string actual, string expected)
    {
        if (actual == expected)
        {
            _passed++;
            return;
        }
        _failed++;
        Console.WriteLine($"FAIL {name}\n  expected: {Show(expected)}\n  actual:   {Show(actual)}");
    }

    static void Check(string name, bool condition, string detail = "") =>
        Check(name, condition ? "true" : $"false {detail}", "true");

    static string Show(string text) => text.Replace("\n", "\\n").Replace("\r", "\\r").Replace(E, "<Esc>");

    // 구조 편집을 실행해 결과를 확인하고, 실행 취소 한 번으로 원래대로 돌아가는지도 본다.
    static void O(string input, Action<EditorBuffer> action, string expected)
    {
        var editor = MakeEditor(input);
        var original = editor.Text;
        var (start, length) = (editor.SelectionStart, editor.SelectionLength);
        action(editor);
        Check($"outline {Show(input)}", Marked(editor, editor.SelectionStart), expected);
        if (editor.Text != original)
        {
            editor.Undo();
            Check($"outline undo {Show(input)}", editor.Text, original);
            Check($"outline undo restores the caret {Show(input)}", $"{editor.SelectionStart},{editor.SelectionLength}", $"{start},{length}");
        }
    }

    static void OutlineAddSibling()
    {
        void S(string input, string expected) => O(input, Outline.AddSibling, expected);

        // Doom Emacs처럼 줄을 나누지 않고, 하위 항목과 본문 뒤에 만든다.
        S("- a|", "- a\n- |");
        S("- a|b", "- ab\n- |");
        S("- |ab", "- ab\n- |");
        S("- |", "- \n- |");
        S("  - a|\n  - b", "  - a\n  - |\n  - b");
        S("* a|", "* a\n* |");
        S("1. a|\n2. b", "1. a\n2. |\n3. b");
        S("1) a|", "1) a\n2) |");
        S("- a|\n  - b\n- c", "- a\n  - b\n- |\n- c");
        S("- [ ] a|", "- [ ] a\n- [ ] |");
        S("- [x] a|", "- [x] a\n- [ ] |");
        S("# A|\nbody", "# A\nbody\n\n# |");
        S("## A|", "## A\n\n## |");
        S("## Ti|tle", "## Title\n\n## |");
        S("## |Title", "## Title\n\n## |");
        S("# A|\n## B\n# C", "# A\n## B\n\n# |\n\n# C");
        S("text|", "text\n\n# |");
        S("|", "# |");
        S("## S\n\nte|xt", "## S\n\ntext\n\n## |");
        S("가나|다", "가나다\n\n# |");

        // 항목 안의 들여쓴 글에서도 그 항목 아래에 새 항목을 만든다.
        S("- a\n  te|xt\n- c", "- a\n  text\n- |\n- c");
        S("1. a\n   te|xt\n2. c", "1. a\n   text\n2. |\n3. c");
        S("- [x] a\n  te|xt", "- [x] a\n  text\n- [ ] |");
        S("- a\n  - b\n    te|xt\n- c", "- a\n  - b\n    text\n  - |\n- c");
        S("- a\n  - b\n  te|xt\n- c", "- a\n  - b\n  text\n- |\n- c");
        S("# S\n- a\n\n  te|xt", "# S\n- a\n\n  text\n\n- |");

        // 목록이 아닌 글은 들여썼어도 제목을 만든다.
        S("para\n  te|xt", "para\n  text\n\n# |");
        S("- a\nte|xt", "- a\ntext\n\n# |");
        S("  in|dented", "  indented\n\n# |");
        S("# H\n  te|xt", "# H\n  text\n\n# |");
        S("- a\n\nte|xt", "- a\n\ntext\n\n# |");
        S("- a\n```\n  co|de\n```", "- a\n```\n  code\n```\n\n# |");

        // 항목 사이를 띄운 목록이면 새 항목도 같은 줄 수만큼 띄운다.
        S("- a|\n\n- b", "- a\n\n- |\n\n- b");
        S("- a\n\n- b|", "- a\n\n- b\n\n- |");
        S("- a|\n\n\n- b", "- a\n\n\n- |\n\n\n- b");
        S("1. a|\n\n2. b", "1. a\n\n2. |\n\n3. b");
        S("- a|\n  - b\n\n- c", "- a\n  - b\n\n- |\n\n- c");
        S("- a|\n\n  text", "- a\n\n  text\n\n- |");
        S("- a|\n  - b\n- c\n\n- d", "- a\n  - b\n- |\n- c\n\n- d");

        // 항목 사이의 빈 줄은 앞 항목에 속한다. 목록이 끝난 뒤의 빈 줄은 목록이 아니다.
        S("- a\n|\n- b", "- a\n\n- |\n\n- b");
        S("- a\n  - b\n|\n- c", "- a\n  - b\n  - |\n\n- c");
        S("- a\n|", "- a\n\n# |\n");
        S("- a\n|\ntext", "- a\n\ntext\n\n# |");
        S("|\n- a", "\n- a\n\n# |");

        // 커서가 어디에 있든 줄을 나누지 않는다.
        S("# S\n- ab|cd", "# S\n- abcd\n- |");
        S("# S\n|- ab", "# S\n- ab\n- |");

        // 표에서는 새 행. 머리글 아래의 구분선은 건너뛴다.
        S("| a | b |\n| - | - |\n«»| 1 | 2 |", "| a | b |\n| - | - |\n| 1 | 2 |\n| | |  |");
        S("«»| a | b |\n| - | - |", "| a | b |\n| - | - |\n| | |  |");
    }

    static void OutlineAddAbove()
    {
        void A(string input, string expected) => O(input, Outline.AddAbove, expected);

        A("- a|", "- |\n- a");
        A("1. a|", "1. |\n2. a");
        A("  - a\n  - b|", "  - a\n  - |\n  - b");
        A("- [ ] a|", "- [ ] |\n- [ ] a");
        A("# A\n\nbo|dy", "# |\n\n# A\n\nbody");
        A("x\n\n## A|", "x\n\n## |\n\n## A");
        A("x\n## A|", "x\n\n## |\n\n## A");
        A("pre|", "# |\n\npre");
        A("|", "# |");
        A("| a |\n| - |\n«»| 1 |", "| a |\n| - |\n| | |\n| 1 |");
        A("- a\n  te|xt", "- |\n- a\n  text");
        A("- a\n\n- b|", "- a\n\n- |\n\n- b");
        A("- a|\n\n- b", "- |\n\n- a\n\n- b");
        A("1. a\n\n2. b|", "1. a\n\n2. |\n\n3. b");
    }

    static void OutlineAddSubheading()
    {
        void N(string input, string expected) => O(input, Outline.AddSubheading, expected);

        N("# A|\nbody\n\n# B", "# A\nbody\n\n## |\n\n# B");
        N("# A|\n## C", "# A\n## C\n\n## |");
        N("# A\nbo|dy", "# A\nbody\n\n## |");
        N("###### A|", "###### A\n\n###### |");
        N("pre|", "pre\n\n# |");
        N("- a|\n- b", "- a\n  - |\n- b");
        N("1. a|", "1. a\n   1. |");
        N("- a|\n  - b", "- a\n  - |\n  - b");
    }

    static void OutlineCheckbox()
    {
        void C(string input, string expected) => O(input, Outline.AddCheckboxItem, expected);

        C("- a|", "- a\n- [ ] |");
        C("1. a|", "1. a\n2. [ ] |");
        C("text|", "text\n- [ ] |");
        C("|", "- [ ] |");
        C("- a|\n  - b", "- a\n  - b\n- [ ] |");
        C("- a\n  te|xt", "- a\n  text\n- [ ] |");
        C("- a|\n\n- b", "- a\n\n- [ ] |\n\n- b");

        void X(string input, string expected) => O(input, editor => Outline.ToggleCheckbox(editor), expected);

        X("- [ ] a|", "- [x] a|");
        X("- [x] a|", "- [ ] a|");
        X("- [X] a|", "- [ ] a|");
        X("- [ ] |", "- [x] |");
        X("- a|", "- [ ] a|");
        X("a|", "- [ ] a|");
        X("|", "- [ ] |");
        X("  1. a|", "  1. [ ] a|");
        X("# a|", "# a|");
        X("```\n- [ ] a|\n```", "```\n- [ ] a|\n```");
        X("«- [ ] a\n- [x] b»", "|- [x] a\n- [x] b");
        X("«- [x] a\n- [ ] b»", "|- [ ] a\n- [ ] b");
        X("«- [ ] a\n\nb»", "|- [x] a\n\n- [ ] b");
        Check("new empty checkbox item is reported", Outline.ToggleCheckbox(MakeEditor("|")));
        Check("existing line is not a new empty checkbox item", !Outline.ToggleCheckbox(MakeEditor("a|")));
    }

    static void OutlineMove()
    {
        void M(string input, int direction, string expected) =>
            O(input, editor => Check($"moved {Show(input)}", Outline.Move(editor, direction)), expected);

        void Refused(string input, int direction)
        {
            var editor = MakeEditor(input);
            var original = editor.Text;
            Check($"refused move {Show(input)}", !Outline.Move(editor, direction));
            Check($"refused move keeps text {Show(input)}", editor.Text, original);
        }

        // 제목: 구역 전체를 같은 단계의 앞뒤 구역과 맞바꾼다.
        M("# A|\na\n\n# B\nb", 1, "# B\nb\n\n# A|\na");
        M("# A\na\n\n# B|\nb", -1, "# B|\nb\n\n# A\na");
        M("# A|\n## S\n\n# B\n", 1, "# B\n\n# A|\n## S\n");
        M("# A\n## x\n# B|", -1, "# B|\n# A\n## x");
        M("# P\n## A|\n## B\n# Q", 1, "# P\n## B\n## A|\n# Q");
        M("# A|\n```\n# code\n```\n# B", 1, "# B\n# A|\n```\n# code\n```");
        M("## |A\n\n## B", 1, "## B\n\n## |A");
        Refused("# P\n## A|\n# Q", 1);
        Refused("# P\n## A|", -1);
        Refused("# A|", 1);
        Refused("# A|", -1);
        Refused("pre\n\n# A|\n\n# B\n\n# C\n\n## D", -1);

        // 목록: 하위 항목까지 함께 옮기고 번호를 다시 매긴다.
        M("- a|\n- b", 1, "- b\n- a|");
        M("- a\n- b|", -1, "- b|\n- a");
        M("- a|\n  - x\n- b", 1, "- b\n- a|\n  - x");
        M("- a\n  - x\n- b|", -1, "- b|\n- a\n  - x");
        M("- a\n  - x|\n  - y\n- b", 1, "- a\n  - y\n  - x|\n- b");
        M("1. a|\n2. b", 1, "1. b\n2. a|");
        M("3. a\n4. b|", -1, "3. b|\n4. a");
        M("- a|\n\n- b", 1, "- b\n\n- a|");
        Refused("- a\n  - x|\n- b", 1);
        Refused("- a\n  - x|\n- b", -1);
        Refused("- a|", 1);

        // 일반 글: 빈 줄로 나뉜 문단끼리 맞바꾸고, 제목은 넘어가지 않는다.
        M("a\n\nb|", -1, "b|\n\na");
        M("a|\n\nb", 1, "b\n\na|");
        M("a\nb|\n\nc", 1, "c\n\na\nb|");
        M("- x\n- y\n\nb|", -1, "b|\n\n- x\n- y");
        M("# H\n\na|\n\nb", 1, "# H\n\nb\n\na|");
        Refused("# H\n\na|", -1);
        Refused("a|\n\n# H", 1);
        Refused("a\n|\nb", 1);

        // 표는 행을, 코드 블록은 줄을 옮긴다. 머리글과 구분선은 넘어가지 않는다.
        M("| h |\n| - |\n| 1 |\n«»| 2 |", -1, "| h |\n| - |\n|| 2 |\n| 1 |");
        Refused("| h |\n| - |\n«»| 1 |", -1);
        Refused("«»| h |\n| - |", 1);
        M("```\na|\nb\n```", 1, "```\nb\na|\n```");
        Refused("```\na|\n```", 1);
        M("a\n\n```|\nx\n```", -1, "```|\nx\n```\n\na");

        // 여러 줄을 고르면 그 줄들을 옮긴다.
        M("«a\nb»\nc", 1, "c\n|a\nb");

        void L(string input, int direction, string expected) =>
            O(input, editor => Check($"line moved {Show(input)}", Outline.MoveLines(editor, direction)), expected);

        L("a|\nb", 1, "b\na|");
        L("a\nb|", -1, "b|\na");
        L("# A|\nb\n# C", 1, "b\n# A|\n# C");
        L("a\n«b\n»c", 1, "a\nc\n|b");
        L("a\n«b\n»c", -1, "|b\na\nc");
        Check("first line cannot go up", !Outline.MoveLines(MakeEditor("a|\nb"), -1));
        Check("last line cannot go down", !Outline.MoveLines(MakeEditor("a\nb|"), 1));
    }

    static void OutlineAddHeading()
    {
        void H(string input, string expected) => O(input, Outline.AddHeading, expected);

        H("# A|\nbody\n\n# B", "# A\nbody\n\n# |\n\n# B");
        H("# A\n## B|\ntext\n## C\n# D", "# A\n## B\ntext\n\n## |\n\n## C\n# D");
        H("# A|\n## sub\ntext", "# A\n## sub\ntext\n\n# |");
        H("preamble|", "preamble\n\n# |");
        H("|", "# |");
        H("pre|\n\n# A", "pre\n\n# |\n\n# A");
        H("# A|\n```\n# not heading\n```\ntext", "# A\n```\n# not heading\n```\ntext\n\n# |");
        H("# A\n- x|\n- y", "# A\n- x\n- y\n\n# |");
        H("# A|\n\n", "# A\n\n# |\n\n");
    }

    static void OutlineToggleListItem()
    {
        void L(string input, string expected) => O(input, editor => Outline.ToggleListItem(editor), expected);

        L("abc|", "- abc|");
        L("- abc|", "abc|");
        L("|", "- |");
        L("  abc|", "  - abc|");
        L("## Head|", "- Head|");
        L("1. abc|", "abc|");
        L("«a\nb\n\nc»", "|- a\n- b\n\n- c");
        L("«- a\n- b»", "|a\nb");
        L("«a\nb\n»c", "|- a\n- b\nc");
        L("```\n«x\n```»", "```\n|x\n```");
        Check("new empty item is reported", Outline.ToggleListItem(MakeEditor("|")));
        Check("existing line is not a new empty item", !Outline.ToggleListItem(MakeEditor("a|")));
    }

    static void OutlineToggleHeading()
    {
        void T(string input, string expected) => O(input, editor => Outline.ToggleHeading(editor), expected);

        T("abc|", "# abc|");
        T("a|bc", "# a|bc");
        T("# abc|", "abc|");
        T("### a|bc", "a|bc");
        T("# |", "|");
        T("|", "# |");
        T("  abc|", "# abc|");
        T("- abc|", "# abc|");
        T("  - abc|", "# abc|");
        T("1. abc|", "# abc|");
        T("# A\n\nb|c", "# A\n\n## b|c");
        T("## A\n\nb|c", "## A\n\n### b|c");
        T("###### A\nb|", "###### A\n###### b|");
        T("# A\n## B\n# C\nd|", "# A\n## B\n# C\n## d|");
        T("«a\nb\n\nc»", "|# a\n# b\n\n# c");
        T("«a\nb\n»c", "|# a\n# b\nc");
        T("«# a\nb\n## c»", "|a\nb\nc");
        T("«- a\nb\n- c»", "|# a\nb\n# c");
        T("«a\n- b\n# c»", "|# a\n- b\n# c");
        T("```\n# x|\n```", "```\n# x|\n```");
        T("```\nx|\n```", "```\nx|\n```");
        T("```\n# code\n```\nx|", "```\n# code\n```\n# x|");
        Check("new empty heading is reported", Outline.ToggleHeading(MakeEditor("|")));
        Check("existing line is not a new empty heading", !Outline.ToggleHeading(MakeEditor("a|")));
    }

    static void OutlineChangeLevel()
    {
        void Change(string input, int delta, bool children, string expected) =>
            O(input, editor => Outline.ChangeLevel(editor, delta, children), expected);

        void Refused(string input, int delta, bool children)
        {
            var editor = MakeEditor(input);
            var original = editor.Text;
            Check($"refused {Show(input)}", !Outline.ChangeLevel(editor, delta, children));
            Check($"refused keeps text {Show(input)}", editor.Text, original);
        }

        Change("## A|", 1, false, "### A|");
        Change("## A|", -1, false, "# A|");
        Refused("# A|", -1, false);
        Refused("###### A|", 1, false);
        Change("# A|\n## B\ntext\n# C", 1, true, "## A|\n### B\ntext\n# C");
        Change("# A|\n## B", 1, false, "## A|\n## B");
        Refused("# A|\n###### B", 1, true);
        Change("# A|\n```\n# x\n```\n## B", 1, true, "## A|\n```\n# x\n```\n### B");
        Change("## A|\n- x\n  - y", 1, true, "### A|\n- x\n  - y");

        Change("- a\n- b|", 1, false, "- a\n  - b|");
        Refused("- a|", 1, false);
        Change("- a\n  - b|", -1, false, "- a\n- b|");
        Refused("- a|", -1, false);
        Change("- a\n- b|\n  - c", 1, false, "- a\n  - b|\n  - c");
        Change("- a\n- b|\n  - c", 1, true, "- a\n  - b|\n    - c");
        Change("- a\n  - b|\n    - c", -1, true, "- a\n- b|\n  - c");
        Change("- a\n\n- b|", 1, false, "- a\n\n  - b|");
        Change("1. a\n2. b|\n3. c", 1, false, "1. a\n   1. b|\n2. c");
        Change("1. a\n   1. b|\n2. c", -1, false, "1. a\n2. b|\n3. c");
        Change("1. a\n   1. b|\n   2. c", -1, false, "1. a\n2. b|\n   1. c");
        Refused("abc|", 1, false);
        Change("«# A\n# B»", 1, false, "|## A\n## B");
        Change("- a\n«- b\n- c»", 1, false, "- a\n|  - b\n  - c");

        O("abc|", editor => Outline.ShiftLines(editor, 0, 0, 1), "  abc|");
        O("  abc|", editor => Outline.ShiftLines(editor, 0, 0, -1), "abc|");
    }

    // 키를 넣고 글과 커서를 확인한다. Insert 모드의 글자는 실제처럼 편집기에 바로 들어간다.
    static (EditorBuffer Editor, VimMode Vim, FakeHost Host) Run(string input, string keys, FakeHost? host = null)
    {
        var editor = MakeEditor(input);
        var fake = host ?? new FakeHost();
        var vim = new VimMode(editor, fake);
        Feed(editor, vim, keys);
        return (editor, vim, fake);
    }

    static void Feed(EditorBuffer editor, VimMode vim, string keys)
    {
        foreach (var c in keys)
        {
            if (vim.State == VimState.Insert && c != VimMode.EscapeKey)
            {
                var typed = c == '\n' ? Environment.NewLine : c.ToString();
                var at = editor.SelectionStart;
                editor.SelectedText = typed;
                editor.Select(at + typed.Length, 0);
            }
            else
            {
                vim.Process(c);
            }
        }
    }

    static string Result(EditorBuffer editor, VimMode vim) =>
        Marked(editor, vim.State == VimState.Insert ? editor.SelectionStart : vim.Cursor);

    static void V(string input, string keys, string expected)
    {
        var (editor, vim, _) = Run(input, keys);
        Check($"vim {Show(input)} + {Show(keys)}", Result(editor, vim), expected);
    }

    static void VimMotions()
    {
        // %: 짝 괄호로. 괄호 위가 아니면 이 줄에서 커서 뒤의 첫 괄호의 짝으로 간다.
        V("|f(a, b) x", "%", "f(a, b|) x");
        V("f(a, b|) x", "%", "f|(a, b) x");
        V("a |[b (c) d]", "%", "a [b (c) d|]");
        V("a [b (c) d|]", "%", "a |[b (c) d]");
        V("|{\n  x\n}", "%", "{\n  x\n|}");
        V("|no brackets", "%", "|no brackets");
        V("|f(a", "%", "|f(a");
        V("a|bc", "h", "|abc");
        V("a|bc", "l", "ab|c");
        V("ab|c", "l", "ab|c");
        V("|abc", "h", "|abc");
        V("|abcd", "2l", "ab|cd");
        V("ab|cd\nx\nefgh", "j", "abcd\n|x\nefgh");
        V("ab|cd\nx\nefgh", "jj", "abcd\nx\nef|gh");
        V("a\nb|c", "k", "|a\nbc");
        V("|a", "k", "|a");
        V("|a\nb\nc", "5j", "a\nb\n|c");
        V("|abc\nlonger", "$j", "abc\nlonge|r");
        V("|abc", "$", "ab|c");
        V("  a|b", "0", "|  ab");
        V("  a|b", "^", "  |ab");
        V("|one two", "w", "one |two");
        V("one |two", "w", "one tw|o");
        V("|a b c d", "3w", "a b c |d");
        V("one tw|o", "b", "one |two");
        V("one |two", "b", "|one two");
        V("|one two", "e", "on|e two");
        V("|one two", "ee", "one tw|o");
        V("|foo.bar", "w", "foo|.bar");
        V("|foo.bar baz", "W", "foo.bar |baz");
        V("foo.bar |baz", "B", "|foo.bar baz");
        V("|foo.bar baz", "E", "foo.ba|r baz");
        V("|가나 다라", "w", "가나 |다라");
        V("|가나 다라", "e", "가|나 다라");
        V("가나 다|라", "b", "가나 |다라");
        V("|a\n\nb", "w", "a\n|\nb");
        V("|a\n\nb", "ww", "a\n\n|b");
        V("a\n\n|b", "b", "a\n|\nb");
        V("a\nb\n|c", "gg", "|a\nb\nc");
        V("|a\nb\nc", "G", "a\nb\n|c");
        V("|a\nb\nc", "2G", "a\n|b\nc");
        V("|a\nb\nc", "3gg", "a\nb\n|c");
        V("|a\nb\n\nc", "}", "a\nb\n|\nc");
        V("a\n\n|c", "{", "a\n|\nc");
        V("|a,b,c", "f,", "a|,b,c");
        V("|a,b,c", "f,;", "a,b|,c");
        V("|a,b,c", "f,;,", "a|,b,c");
        V("|a,b,c", "2f,", "a,b|,c");
        V("|xa,b", "t,", "x|a,b");
        V("|xa,b,c", "t,;", "xa,|b,c");
        V("a,b|,c", "F,", "a|,b,c");
        V("a,b|,c", "T,", "a,|b,c");
        V("|abc", "fz", "|abc");
        V("|a\n  b", "\r", "a\n  |b");
        V("a\n  |b", "-", "|a\n  b");
        V("|a\r\nb\r\nc", "j", "a\n|b\nc");
        V("a\r\n|b\r\nc", "$", "a\n|b\nc");
        V("ab\r\n|cd", "k", "|ab\ncd");
    }

    static void VimInsert()
    {
        V("a|b", $"iX{E}", "a|Xb");
        V("a|b", $"aX{E}", "ab|X");
        V("  a|b", $"AX{E}", "  ab|X");
        V("  a|b", $"IX{E}", "  |Xab");
        V("## a|b", $"IX{E}", "## |Xab");
        V("  - a|b", $"IX{E}", "  - |Xab");
        V("- [ ] a|b", $"IX{E}", "- [ ] |Xab");
        V("1. a|b", $"IX{E}", "1. |Xab");
        V("  a|b\nc", $"oX{E}", "  ab\n  |X\nc");
        V("  a|b", $"OX{E}", "  |X\n  ab");
        V("|ab", $"i{E}", "|ab");
        V("a|b", $"i{E}", "|ab");
        V("|", $"ihi{E}", "h|i");
        V("|", "i", "|");

        var (_, vim, _) = Run("|a", "i");
        Check("i enters insert", vim.ModeLabel, "INSERT");
        vim.Process(VimMode.EscapeKey);
        Check("esc leaves insert", vim.ModeLabel, "NORMAL");
    }

    static void VimDelete()
    {
        V("f|(a, (b)) x", "d%", "f| x");
        V("|f(a) x", "d%", "| x");
        V("(a|) b", "d%", "| b");
        V("|f(a) x", "c%X" + E, "|X x");
        V("|f(a) x", "v%d", "| x");
        V("a|bc", "x", "a|c");
        V("ab|c", "x", "a|b");
        V("|abcd", "3x", "|d");
        V("ab|c", "X", "a|c");
        V("|", "x", "|");
        V("one |two three", "dw", "one |three");
        V("|a b c d", "2dw", "|c d");
        V("|a b c d", "d2w", "|c d");
        V("|a b c d e", "2d2w", "|e");
        V("one |two\nthree", "dw", "one| \nthree");
        V("one tw|o", "db", "one |o");
        V("|one two", "de", "| two");
        V("one |two", "D", "one| ");
        V("one |two", "d$", "one| ");
        V("one |two", "d0", "|two");
        V("a\n|b\nc", "dd", "a\n|c");
        V("a\n|b", "dd", "|a");
        V("|a", "dd", "|");
        V("|a\nb\nc", "2dd", "|c");
        V("|a\nb\nc", "dj", "|c");
        V("a\n|b\nc", "dk", "|c");
        V("a\n|b\nc", "dG", "|a");
        V("a\n|b\nc", "dgg", "|c");
        V("|a\nb\n\nc", "d}", "|\nc");
        V("a|b\nc\n\nd", "d}", "|a\n\nd");
        V("|a,b", "df,", "|b");
        V("|a,b", "dt,", "|,b");
        V("one t|wo three", "diw", "one | three");
        V("one t|wo three", "daw", "one |three");
        V("one t|wo", "daw", "on|e");
        V("say \"he|llo\" now", "di\"", "say \"|\" now");
        V("say \"he|llo\" now", "da\"", "say | now");
        V("f(a|,b)x", "di(", "f(|)x");
        V("f(a|,b)x", "da(", "f|x");
        V("f(a,(b|)c)", "dib", "f(a,(|)c)");
        V("a\r\n|b\r\nc", "dd", "a\n|c");
        V("a\r\n|b", "dd", "|a");
        V("|ab", $"d{E}x", "|b");
        V("|ab", "dzx", "|b");
    }

    static void VimChange()
    {
        V("|one two", $"cwX{E}", "|X two");
        V("|one two", $"cWX{E}", "|X two");
        V("|a b c", $"c2wX{E}", "|X c");
        V("one| two", $"cwX{E}", "one|Xtwo");
        V("one t|wo three", $"ciwX{E}", "one |X three");
        V("  a|b\nc", $"ccX{E}", "  |X\nc");
        V("a|bc", $"CX{E}", "a|X");
        V("a|bc", $"sX{E}", "a|Xc");
        V("  a|b", $"SX{E}", "  |X");
        V("say \"he|llo\"", $"ci\"X{E}", "say \"|X\"");
        V("say \"|\" x", $"ci\"X{E}", "say \"|X\" x");
        V("|abc", "cw", "|");
    }

    static void VimYankAndPaste()
    {
        V("|a\nb", "yyp", "a\n|a\nb");
        V("|a", "yyP", "|a\na");
        V("|one two", "ywP", "one| one two");
        V("|a\nb", "ddp", "b\n|a");
        V("|ab", "xp", "b|a");
        V("|a", "yl3p", "aaa|a");
        V("|a", "yy2p", "a\n|a\na");
        V("a\nb|c", "yyk", "|a\nbc");
        V("a\n|b", "ykk", "|a\nb");
        V("|ab\ncd", "yjG", "ab\n|cd");

        // y는 클립보드에도 쓰고, 지운 글은 클립보드를 덮어쓰지 않는다.
        var host = new FakeHost { Clipboard = "before" };
        var (editor, vim, _) = Run("|one\ntwo", "dd", host);
        Check("delete leaves clipboard", host.Clipboard ?? "", "before");
        Feed(editor, vim, "p");
        Check("delete then paste uses the deleted line", Result(editor, vim), "two\n|one");
        Feed(editor, vim, "yy");
        Check("yank writes clipboard", (host.Clipboard ?? "").Replace("\r\n", "\n"), "one\n");

        // 다른 프로그램에서 복사한 글은 p가 가져온다.
        host = new FakeHost();
        (editor, vim, _) = Run("|ab", "yl", host);
        host.Clipboard = "XYZ";
        Feed(editor, vim, "p");
        Check("paste picks up outside copy", Result(editor, vim), "aXY|Zb");
        host.Clipboard = "L1\r\n";
        Feed(editor, vim, "p");
        Check("outside copy ending in a newline pastes as a line", Result(editor, vim), "aXYZb\n|L1");

        // 명령이 넣는 줄바꿈은 문서를 따른다. Windows의 CRLF가 LF 글에 섞이면 저장한 파일과 글이 달라진다.
        host = new FakeHost();
        (editor, vim, _) = Run("|a\nb", "yyp", host);
        host.Clipboard = "c1\r\nc2\r\n";
        Feed(editor, vim, "P");
        Feed(editor, vim, "ox");
        Feed(editor, vim, VimMode.EscapeKey.ToString());
        Feed(editor, vim, "Ox");
        Check("an LF document gets no CRLF from p, P, o, O", !editor.Text.Contains('\r'));
        (editor, vim, _) = Run("|a\r\nb", "yypox", new FakeHost());
        Check("a CRLF document keeps CRLF", !editor.Text.Replace("\r\n", "").Contains('\n'));
    }

    static void VimOtherEdits()
    {
        V("a|b\n  c\nd", "J", "ab| c\nd");
        V("|a\nb\nc", "3J", "a b| c");
        V("|a", "J", "|a");
        V("|a \nb", "J", "a |b");
        V("|a\n\nb", "J", "|a\nb");
        V("a|bc", "rX", "a|Xc");
        V("|abc", "2rX", "X|Xc");
        V("|ab", "3rX", "|ab");
        V("|ab", "~", "A|b");
        V("|abc", "x", "|bc");
        V("|abc", "xu", "|abc");
        V("|abc", $"xu{CtrlR}", "|bc");
        V("|abc", "xxu", "|bc");
        V("|abc", "xx2u", "|abc");
        V("|abc", "u", "|abc");
        V("|a\nb", "ddu", "|a\nb");
    }

    static void VimRepeat()
    {
        V("|abcd", "x.", "|cd");
        V("|abcdef", "2x.", "|ef");
        V("|one two three", "dw.", "|three");
        V("|a\nb\nc", "dd.", "|c");
        V("|foo bar", $"ciwX{E}w.", "X |X");
        V("|a", $"AX{E}.", "aX|X");
        V("|a b", $"iX{E}ww.", "Xa |Xb");
        V("|a\nb", $"oX{E}.", "a\nX\n|X\nb");
        V("|abcd", "x2.", "|d");
        V("|abc", ".", "|abc");
        V("|ab cd", $"wylb.", "|ab cd");
        V("|a\nb", ">>j.", "  a\n  |b");
    }

    static void VimVisual()
    {
        V("|abc", "vld", "|c");
        V("|abc", "v$d", "|");
        V("a\n|b\nc", "Vd", "a\n|c");
        V("|a\nb\nc", "Vjd", "|c");
        V("a|b\ncd", "vjd", "|a");
        V("one t|wo x", "viwd", "one | x");
        V("|abc", $"vlcX{E}", "|Xc");
        V("|abc", $"Vc{E}", "|");
        V("|abc", $"vl{E}", "a|bc");
        V("a|b", "vv", "a|b");
        V("## a|", "V>", "|### a");
        V("|a\nb", "Vj>", "  |a\n  b");
        V("|ab cd", "ywwviwp", "ab |ab ");
        V("ab|cd", "vloh", "a|bcd");

        var (editor, vim, _) = Run("|abc\nd", "vl");
        Check("visual selects under the cursor", editor.SelectedText, "ab");
        Check("visual mode label", vim.ModeLabel, "VISUAL");
        Feed(editor, vim, "V");
        Check("line visual selects the line break too", editor.SelectedText.Replace("\r\n", "\n"), "abc\n");
        Check("line visual mode label", vim.ModeLabel, "V-LINE");
        Feed(editor, vim, "y");
        Check("visual yank returns to normal", vim.ModeLabel, "NORMAL");
        Feed(editor, vim, "P");
        Check("line visual yank pastes as a line", Result(editor, vim), "|abc\nabc\nd");

        (editor, vim, _) = Run("|abc", "vl");
        Feed(editor, vim, "o");
        Check("o swaps the selection ends", vim.Cursor.ToString(), "0");
        Feed(editor, vim, $"{E}");
        Check("esc collapses the selection", editor.SelectionLength.ToString(), "0");
    }

    static void VimShift()
    {
        V("## a|", ">>", "|### a");
        V("## a|", "<<", "|# a");
        V("# a|", "<<", "|# a");
        V("- a\n- |b", ">>", "- a\n  |- b");
        V("- a\n  - |b", "<<", "- a\n|- b");
        V("a|b", ">>", "  |ab");
        V("  a|b", "<<", "|ab");
        V("|a\nb", "2>>", "  |a\n  b");
        V("|a\nb", ">j", "  |a\n  b");
        V("  a|b", "<<u", "  a|b");
    }

    static void VimLeader()
    {
        V("ab|c", " h", "# ab|c");
        V("# ab|c", " h", "ab|c");
        V("ab|c", " mh", "# ab|c");
        V("ab|c", " h h", "ab|c");
        V("ab|c", " i", "- ab|c");
        V("- ab|c", " i", "ab|c");
        V("- ab|c", " h", "# ab|c");
        V("# A\n\nb|c", " h", "# A\n\n## b|c");
        V("|", " h", "# |");
        V("|", $" hX{E}", "# |X");
        V("|", $" iX{E}", "- |X");
        V("|a\nb", "Vj h", "|# a\n# b");
        V("|a\nb", "Vj i", "|- a\n- b");
        V("a|b", "v h", "# a|b");
        V("|a\nb", " hj.", "# a\n## |b");
        V("|a\nb", $"Vj h{E}", "|# a\n# b");
        V("ab|c", " hu", "ab|c");

        // 다른 키나 Esc를 누르면 아무 일 없이 끝나고, 다음 키는 평소처럼 동작한다.
        V("|ab", " zx", "|b");
        V("|ab", $" {E}x", "|b");
        V("|ab", "d x", "|b");

        // Space를 글자로 받는 명령은 그대로 동작한다.
        V("|ab", "r ", "| b");
        V("|a b", "f ", "a| b");

        // Doom Emacs의 SPC m 키: 체크박스와 구역 명령.
        V("- a|b", " x", "- [ ] a|b");
        V("- [ ] a|b", " x", "- [x] a|b");
        V("- [ ] a|b", " mx", "- [x] a|b");
        V("|", $" xhi{E}", "- [ ] h|i");
        V("ab|c", " *", "# ab|c");
        V("|a\nb", "Vj x", "|- [ ] a\n- [ ] b");
        V("# A\nx|\n\n# B\ny", " sj", "# B\ny\n\n|# A\nx");
        V("# A\nx\n\n# B\ny|", " sk", "|# B\ny\n\n# A\nx");
        V("# A\nx\n\n# B\ny|", " msk", "|# B\ny\n\n# A\nx");
        V("# A\nx|", " sl", "|## A\nx");
        V("## A\n### B\nx|", " sh", "## A\n|## B\nx");
        V("# A\nx|\n\n# B", " sd", "|# B");
        V("# A\nx|\n\n# B", " sdp", "# B\n|# A\nx\n");
        V("# A\nx|\n\n# B", " syG", "# A\nx\n\n|# B");
        V("# A\nx|\n\n# B", " syGp", "# A\nx\n\n# B\n|# A\nx");
        V("# A\nx|\n\n# B\n\n# C", " sj", "# B\n\n|# A\nx\n\n# C");
        V("# A|\n# B\n# C", " sj.", "# B\n# C\n|# A");
        V("a|b", " sd", "a|b");
        V("# A|", " sz", "# |A");

        var (sectionEditor, sectionVim, _) = Run("a|b", " sd");
        Check("section commands need a heading", sectionVim.Message.Length > 0);
        (sectionEditor, sectionVim, _) = Run("# A|", " s");
        Check("space s shows the section choices", sectionVim.PendingKeys, "SPC s");
        Check("space s waits for a section key", sectionVim.WaitingFor ?? "", "Space s");
        (sectionEditor, sectionVim, _) = Run("# A|", " sj");
        Check("a section that cannot move says so", sectionVim.Message.Length > 0);

        var (editor, vim, _) = Run("|a", " ");
        Check("space waits for the next key", vim.PendingKeys, "SPC");
        Check("space waits for a leader key", vim.WaitingFor ?? "", "Space");
        Feed(editor, vim, "m");
        Check("m keeps waiting", vim.PendingKeys, "SPC m");
        Feed(editor, vim, "z");
        Check("unknown key clears the wait", vim.PendingKeys, "");
        Check("unknown key says so", vim.Message.Contains("SPC z"));
        Check("unknown key changes nothing", Result(editor, vim), "|a");
    }

    static void VimHeadingMotions()
    {
        // Doom Emacs의 ]h, [h: 같은 단계의 다음·이전 제목.
        V("|# A\nx\n# B", "]h", "# A\nx\n|# B");
        V("# A\nx\n|# B", "[h", "|# A\nx\n# B");
        V("# A\nx|\n## S\n# B", "]h", "# A\nx\n## S\n|# B");
        V("# A\nx|\n## S\n# B", "[h", "|# A\nx\n## S\n# B");
        V("# P\n|## A\n# Q", "]h", "# P\n|## A\n# Q");
        V("# P\n## A\n|## B", "[h", "# P\n|## A\n## B");
        V("|# A\n# B\n# C", "2]h", "# A\n# B\n|# C");

        // ]], [[: 단계와 상관없이 다음·이전 제목.
        V("|# A\n## S", "]]", "# A\n|## S");
        V("# A\n## S\nx|", "[[", "# A\n|## S\nx");
        V("|x\n# A", "]]", "x\n|# A");
        V("|# A\n```\n# code\n```\n# B", "]]", "# A\n```\n# code\n```\n|# B");

        // gh: 커서가 속한 제목, 제목 위면 상위 제목.
        V("# A\n## S\nx|", "gh", "# A\n|## S\nx");
        V("# A\n|## S", "gh", "|# A\n## S");
        V("|# A", "gh", "|# A");
        V("a|b", "gh", "a|b");

        // 연산자와 함께.
        V("|# A\nx\n# B", "d]h", "|# B");
        V("|# A\n## S\nx", "d]]", "|## S\nx");
        V("|a\nb\n# H", "v]]d", "| H");

        // Doom Emacs의 ] SPC, [ SPC: 커서는 그대로 두고 빈 줄만 넣는다.
        V("a|b", "] ", "a|b\n");
        V("a|b", "[ ", "\na|b");
        V("a|b\nc", "2] ", "a|b\n\n\nc");
        V("a|b", "[ u", "a|b");
    }

    static void VimLineObjects()
    {
        // ip, ap: 문단.
        V("a\nb|\n\nc", "dip", "|\nc");
        V("a\nb|\n\nc", "dap", "|c");
        V("c\n\na|", "dap", "|c");
        V("a\n|\n\nb", "dip", "a\n|b");
        V("a|\nb\n\nc", "yipGp", "a\nb\n\nc\n|a\nb");
        V("a|\nb\n\nc", $"cipX{E}", "|X\n\nc");
        V("a|\nb\n\nc", "vipd", "|\nc");

        // aR, iR: evil-org의 구역. aR은 제목까지, iR은 본문만.
        V("# A\nx|\n\n# B", "daR", "|# B");
        V("# A\nx|\ny\n\n# B", "diR", "# A\n|\n# B");
        V("# A\n## S\nx|\n\n# B", "daR", "# A\n|# B");
        V("# A\n## S\n\n# B|", "daR", "# A\n## S\n|");
        V("# A|", "diR", "# |A");
        V("x|", "daR", "|x");
        V("# A\nx|\n\n# B", "yaRG", "# A\nx\n\n|# B");
        V("# A\nx|", "vaRd", "|");

        var (editor, vim, _) = Run("# A\nx|\n\n# B", "vaR");
        Check("vaR selects whole lines", vim.ModeLabel, "V-LINE");
        Check("vaR selects the section", editor.SelectedText.Replace("\r\n", "\n"), "# A\nx\n\n");
    }

    static void VimSearch()
    {
        void Search(string input, char prompt, string pattern, string keys, string expected)
        {
            var editor = MakeEditor(input);
            var vim = new VimMode(editor, new FakeHost());
            vim.ExecuteCommandLine(prompt, pattern);
            Feed(editor, vim, keys);
            Check($"search {Show(input)} {prompt}{pattern} {Show(keys)}", Result(editor, vim), expected);
        }

        Search("|one two one two", '/', "two", "", "one |two one two");
        Search("|one two one two", '/', "two", "n", "one two one |two");
        Search("|one two one two", '/', "two", "nn", "one |two one two");
        Search("|one two one two", '/', "two", "nN", "one |two one two");
        Search("one two |x", '?', "one", "", "|one two x");
        Search("|one two", '?', "two", "", "one |two");
        Search("|가나 다라", '/', "다라", "", "가나 |다라");
        Search("|ab AB", '/', "AB", "", "ab |AB");
        Search("|xx ab", '/', "AB", "", "|xx ab");
        Search("|AB ab", '/', "ab", "", "AB |ab");
        Search("|a x b x", '/', "x", "dn", "a |x");
        Search("|abc", '/', "zzz", "", "|abc");

        var editorForMessage = MakeEditor("|abc");
        var vimForMessage = new VimMode(editorForMessage, new FakeHost());
        vimForMessage.ExecuteCommandLine('/', "zzz");
        Check("not found message", vimForMessage.Message.Contains("zzz"));
        vimForMessage.Process('n');
        Check("n keeps the cursor when nothing matches", vimForMessage.Cursor.ToString(), "0");
    }

    static void VimCommandLine()
    {
        FakeHost Ex(string command, bool dirty = false, bool saveResult = true)
        {
            var host = new FakeHost { Dirty = dirty, SaveResult = saveResult };
            var vim = new VimMode(MakeEditor("|a"), host);
            vim.ExecuteCommandLine(':', command);
            return host;
        }

        Check(":w saves", Ex("w").Saves == 1);
        Check(":w does not close", !Ex("w").Closed);
        Check(":wq saves and closes", Ex("wq") is { Saves: 1, Closed: true, Discarded: false });
        Check(":wq stays open if the save was cancelled", Ex("wq", saveResult: false) is { Closed: false });
        Check(":x on a clean document only closes", Ex("x") is { Saves: 0, Closed: true });
        Check(":x on a changed document saves", Ex("x", dirty: true) is { Saves: 1, Closed: true });
        Check(":q on a clean document closes", Ex("q") is { Closed: true });
        Check(":q on a changed document stays", Ex("q", dirty: true) is { Closed: false });
        Check(":q! discards", Ex("q!", dirty: true) is { Closed: true, Discarded: true });

        var (_, _, host) = Run("|a", ":");
        Check(": opens the command line", host.Prompt == ':');
        (_, _, host) = Run("|a", "/");
        Check("/ opens the search line", host.Prompt == '/');
        (_, _, host) = Run("|a", "ZZ");
        Check("ZZ closes", host.Closed);
        (_, _, host) = Run("|a", "ZQ", new FakeHost { Dirty = true });
        Check("ZQ discards", host.Discarded);

        var editor = MakeEditor("|a\nb\nc");
        var vim = new VimMode(editor, new FakeHost());
        vim.ExecuteCommandLine(':', "3");
        Check(":3 goes to the line", Result(editor, vim), "a\nb\n|c");
        vim.ExecuteCommandLine(':', "nope");
        Check("unknown command message", vim.Message.Contains("nope"));
    }

    // 테스트마다 새 폴더를 만들어 쓰고, 끝나면 지운다.
    static void WithFolder(Action<string> test)
    {
        var folder = Path.Combine(Path.GetTempPath(), "mdpad-logic-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(folder);
        try
        {
            File.WriteAllText(Path.Combine(folder, "a.md"), "first");
            File.WriteAllText(Path.Combine(folder, "b.txt"), "second");
            File.WriteAllText(Path.Combine(folder, "backup~"), "hidden");
            Directory.CreateDirectory(Path.Combine(folder, ".git"));
            Directory.CreateDirectory(Path.Combine(folder, "node_modules"));
            Directory.CreateDirectory(Path.Combine(folder, "docs", "sub"));
            File.WriteAllText(Path.Combine(folder, "docs", "one.md"), "one");
            File.WriteAllText(Path.Combine(folder, "docs", "sub", "two.md"), "two");
            test(folder);
        }
        finally
        {
            Directory.Delete(folder, true);
        }
    }

    static string Rows(FileTree tree) => string.Join(" ", tree.Items.Skip(1).Select(item => new string('-', item.Depth - 1) + item.Name));

    static void Keys(FileSidebar sidebar, string keys)
    {
        foreach (var c in keys) sidebar.Process(c);
    }

    static void SidebarTree()
    {
        WithFolder(root =>
        {
            var host = new FakeSidebarHost();
            var sidebar = new FileSidebar(host);
            var tree = sidebar.Tree;
            tree.SetRoot(root);

            // 폴더가 먼저 오고, Doom Emacs가 숨기는 것은 보이지 않는다.
            Check("rows", Rows(tree), "docs a.md b.txt");
            Check("the first row is the root", tree.Items[0].FullPath, FileTree.Normalize(root));

            Keys(sidebar, "j");
            Check("j moves down", tree.SelectedItem?.Name ?? "", "docs");
            Keys(sidebar, "2j");
            Check("a count moves further", tree.SelectedItem?.Name ?? "", "b.txt");
            Keys(sidebar, "9j");
            Check("j stops at the last row", tree.SelectedItem?.Name ?? "", "b.txt");
            Keys(sidebar, "k");
            Check("k moves up", tree.SelectedItem?.Name ?? "", "a.md");
            Keys(sidebar, "gg");
            Check("gg goes to the top", tree.Selected, 0);
            Keys(sidebar, "G");
            Check("G goes to the bottom", tree.SelectedItem?.Name ?? "", "b.txt");

            // 펴기와 접기.
            Keys(sidebar, "ggjl");
            Check("l expands a folder", Rows(tree), "docs -sub -one.md a.md b.txt");
            Check("l stays on the folder", tree.SelectedItem?.Name ?? "", "docs");
            Keys(sidebar, "l");
            Check("l again changes nothing", Rows(tree), "docs -sub -one.md a.md b.txt");
            Keys(sidebar, "h");
            Check("h collapses an open folder", Rows(tree), "docs a.md b.txt");
            Keys(sidebar, "h");
            Check("h on a closed folder goes to the parent", tree.Selected, 0);
            Keys(sidebar, "h");
            Check("h at the root stays", tree.Selected, 0);
            Keys(sidebar, "l");
            Check("the root stays open", Rows(tree), "docs a.md b.txt");
            Keys(sidebar, "j\t");
            Check("Tab opens a folder", Rows(tree), "docs -sub -one.md a.md b.txt");
            Keys(sidebar, "\t");
            Check("Tab closes it", Rows(tree), "docs a.md b.txt");
            Keys(sidebar, "ljj");
            Check("selection inside the folder", tree.SelectedItem?.Name ?? "", "one.md");
            Keys(sidebar, "h");
            Check("h on a file goes to its folder", tree.SelectedItem?.Name ?? "", "docs");
            Keys(sidebar, "jj");
            Keys(sidebar, "u");
            Check("u goes to the parent", tree.SelectedItem?.Name ?? "", "docs");
            Keys(sidebar, "jjH");
            Check("H closes the parent", Rows(tree), "docs a.md b.txt");
            Check("H selects the parent", tree.SelectedItem?.Name ?? "", "docs");

            // 마우스. 폴더를 두 번 누르거나 ▸ ▾를 누르면 펴고 접는다. 맨 위 폴더는 접히지 않는다.
            sidebar.ClickArrow(0);
            Check("the root arrow does nothing", Rows(tree), "docs a.md b.txt");
            sidebar.DoubleClick(1);
            Check("double-click opens a folder", Rows(tree), "docs -sub -one.md a.md b.txt");
            sidebar.DoubleClick(1);
            Check("double-click closes it", Rows(tree), "docs a.md b.txt");
            sidebar.ClickArrow(1);
            Check("the arrow opens a folder", Rows(tree), "docs -sub -one.md a.md b.txt");
            sidebar.ClickArrow(1);
            Check("the arrow closes it", Rows(tree), "docs a.md b.txt");
            Check("the clicked folder is selected", tree.SelectedItem?.Name ?? "", "docs");

            // 파일 열기.
            Keys(sidebar, "jl");
            Check("l opens a file", host.Opened ?? "", Path.Combine(FileTree.Normalize(root), "a.md"));
            host.OpenProblem = "cannot open";
            Keys(sidebar, "l");
            Check("the reason a file did not open is shown", sidebar.Message, "cannot open");
            host.OpenProblem = null;
            host.Opened = null;
            sidebar.DoubleClick(2);
            Check("double-click opens a file", host.Opened ?? "", Path.Combine(FileTree.Normalize(root), "a.md"));

            // 닫기와 포커스.
            Keys(sidebar, "q");
            Check("q closes", host.Closed);
            host.Closed = false;
            Keys(sidebar, " e");
            Check("Space e closes", host.Closed);
            host.Closed = false;
            Keys(sidebar, " op");
            Check("Space o p closes", host.Closed);
            sidebar.Process(FileSidebar.EscapeKey);
            Check("Esc returns to the editor", host.EditorFocuses, 1);
            sidebar.Process(FileSidebar.CtrlW);
            Keys(sidebar, "l");
            Check("Ctrl+W l returns to the editor", host.EditorFocuses, 2);
            Check("Ctrl+L is taken in the sidebar", sidebar.OnKeyDown(System.Windows.Input.Key.L, System.Windows.Input.ModifierKeys.Control));
            Check("Ctrl+L returns to the editor", host.EditorFocuses, 3);
            Check("Ctrl+H is left alone in the sidebar", !sidebar.OnKeyDown(System.Windows.Input.Key.H, System.Windows.Input.ModifierKeys.Control));

            // 숨긴 것 보기.
            Keys(sidebar, "th");
            Check("th shows hidden entries", Rows(tree).Contains(".git") && Rows(tree).Contains("node_modules") && Rows(tree).Contains("backup~"), Rows(tree));
            Keys(sidebar, "th");
            Check("th hides them again", Rows(tree), "docs a.md b.txt");

            // 다른 프로그램이 만든 파일은 새로 고치면 보인다.
            File.WriteAllText(Path.Combine(root, "c.md"), "");
            Check("no watching", Rows(tree), "docs a.md b.txt");
            Keys(sidebar, "gr");
            Check("gr refreshes", Rows(tree), "docs a.md b.txt c.md");
            File.Delete(Path.Combine(root, "c.md"));
            tree.Refresh();

            // 지금 문서를 찾아 펼친다.
            var two = Path.Combine(root, "docs", "sub", "two.md");
            tree.Current = two;
            Check("reveal finds a nested file", tree.Reveal(two));
            Check("reveal opens the folders", Rows(tree), "docs --sub ---two.md -one.md a.md b.txt".Replace("--sub", "-sub").Replace("---two.md", "--two.md"));
            Check("reveal selects the file", tree.SelectedItem?.Name ?? "", "two.md");
            Check("the current document is marked", tree.SelectedItem?.IsCurrent ?? false);
            Check("a file outside the tree is not found", !tree.Reveal(Path.GetTempPath() + "elsewhere.md"));

            // 맨 위 폴더 바꾸기.
            var parent = Path.GetDirectoryName(FileTree.Normalize(root))!;
            sidebar.OnKeyDown(System.Windows.Input.Key.H, System.Windows.Input.ModifierKeys.Alt | System.Windows.Input.ModifierKeys.Shift);
            Check("Alt+Shift+H goes above the root", tree.Root, parent);
            Check("the old root stays selected", tree.SelectedItem?.FullPath ?? "", FileTree.Normalize(root));
            sidebar.OnKeyDown(System.Windows.Input.Key.L, System.Windows.Input.ModifierKeys.Alt | System.Windows.Input.ModifierKeys.Shift);
            Check("Alt+Shift+L makes a folder the root", tree.Root, FileTree.Normalize(root));

            // 프로젝트 폴더 찾기.
            Check("the project root is where .git is", FileTree.ProjectRoot(Path.Combine(root, "docs", "sub")), FileTree.Normalize(root));
            Directory.Delete(Path.Combine(root, ".git"));
            Check("without .git the folder itself is the root", FileTree.ProjectRoot(Path.Combine(root, "docs")).StartsWith(FileTree.Normalize(Path.Combine(root, "docs")), StringComparison.OrdinalIgnoreCase) || Directory.Exists(Path.Combine(FileTree.ProjectRoot(Path.Combine(root, "docs")), ".git")));
        });
    }

    static void SidebarFileManagement()
    {
        WithFolder(root =>
        {
            var host = new FakeSidebarHost();
            var sidebar = new FileSidebar(host);
            var tree = sidebar.Tree;
            tree.SetRoot(root);
            string In(params string[] parts) => Path.Combine([FileTree.Normalize(root), .. parts]);
            void Select(string name) => tree.Reveal(In(name));

            // 새 파일: 고른 줄의 폴더에 만들고, 확장자가 없으면 .md를 붙인다. Doom Emacs처럼 바로 열지는 않는다.
            Select("a.md");
            Keys(sidebar, "cf");
            Check("cf asks for a name", host.PromptInitial ?? "x", "");
            host.Accept!("new");
            Check("cf creates an empty file", File.Exists(In("new.md")) && File.ReadAllText(In("new.md")) == "");
            Check("cf selects the new file", tree.SelectedItem?.Name ?? "", "new.md");
            Check("cf does not open it", host.Opened is null);
            Check("cf tells the host to sync", host.Changed.Last(), In("new.md"));

            tree.Reveal(In("docs"));
            Keys(sidebar, "cf");
            host.Accept!("inside.txt");
            Check("cf on a folder creates inside it", File.Exists(In("docs", "inside.txt")));
            Keys(sidebar, "ggcf");
            host.Accept!("deep/er/file.md");
            Check("cf can create folders on the way", File.Exists(In("deep", "er", "file.md")));
            Check("the new file is visible", tree.SelectedItem?.Name ?? "", "file.md");

            // 있는 파일은 절대 덮어쓰지 않는다.
            Keys(sidebar, "ggcf");
            host.Accept!("a.md");
            Check("cf never overwrites", File.ReadAllText(In("a.md")), "first");
            Check("cf says it exists", sidebar.Message.Contains("a.md"), sidebar.Message);
            Keys(sidebar, "ggcf");
            host.Accept!("a");
            Check("cf with the extension added never overwrites either", File.ReadAllText(In("a.md")), "first");
            Keys(sidebar, "ggcf");
            host.Accept!("bad:name.md");
            Check("cf refuses a bad name", !File.Exists(In("bad")) && sidebar.Message.Length > 0, sidebar.Message);
            Keys(sidebar, "ggcf");
            host.Accept!("   ");
            Check("cf with nothing does nothing", sidebar.Message, "");

            // 새 폴더.
            Keys(sidebar, "ggcd");
            host.Accept!("folder");
            Check("cd creates a folder", Directory.Exists(In("folder")));
            Check("an empty folder is nothing to sync", host.Changed.Last() != In("folder"));
            Keys(sidebar, "ggcd");
            host.Accept!("a.md");
            Check("cd does not replace a file", File.Exists(In("a.md")) && sidebar.Message.Contains("a.md"), sidebar.Message);

            // 이름 바꾸기.
            Select("new.md");
            Keys(sidebar, "R");
            Check("R starts with the name", host.PromptInitial ?? "", "new.md");
            Check("R selects the name without the extension", host.PromptSelection, 3);
            host.Accept!("renamed.md");
            Check("R renames", File.Exists(In("renamed.md")) && !File.Exists(In("new.md")));
            Check("R follows the file", tree.SelectedItem?.Name ?? "", "renamed.md");
            Check("R tells the host", host.Moved.Last() == (In("new.md"), In("renamed.md")));
            Check("R tells the host to sync both names", string.Join("|", host.Changed.TakeLast(2)), In("new.md") + "|" + In("renamed.md"));

            Keys(sidebar, "R");
            host.Accept!("a.md");
            Check("R never overwrites", File.ReadAllText(In("a.md")), "first");
            Check("R keeps the file when refused", File.Exists(In("renamed.md")));
            Keys(sidebar, "R");
            host.Accept!("Renamed.md");
            Check("R can change only the case", Directory.GetFiles(FileTree.Normalize(root)).Any(file => Path.GetFileName(file) == "Renamed.md"));
            Keys(sidebar, "R");
            host.Accept!("sub/dir.md");
            Check("R refuses a path", sidebar.Message.Length > 0 && File.Exists(In("Renamed.md")), sidebar.Message);

            // 펼쳐 둔 폴더는 이름을 바꿔도 펼쳐져 있다.
            tree.Reveal(In("docs", "one.md"));
            Check("the folder is open", tree.Items.Any(item => item.Name == "one.md"));
            tree.Reveal(In("docs"));
            Keys(sidebar, "R");
            Check("a folder name is selected whole", host.PromptSelection, 4);
            host.Accept!("papers");
            Check("a renamed folder stays open", tree.Items.Any(item => item.Name == "one.md" && item.FullPath == In("papers", "one.md")));

            // 옮기기와 복사: 있는 폴더면 그 안으로, 없으면 새 이름으로.
            Select("Renamed.md");
            Keys(sidebar, "m");
            Check("m starts with the relative path", host.PromptInitial ?? "", "Renamed.md");
            host.Accept!("papers");
            Check("m moves into a folder", File.Exists(In("papers", "Renamed.md")) && !File.Exists(In("Renamed.md")));
            Check("m tells the host", host.Moved.Last() == (In("Renamed.md"), In("papers", "Renamed.md")));
            Keys(sidebar, "m");
            host.Accept!("papers/moved.md");
            Check("m can rename too", File.Exists(In("papers", "moved.md")));
            Keys(sidebar, "m");
            host.Accept!("brand/new/place.md");
            Check("m creates the folders on the way", File.Exists(In("brand", "new", "place.md")));
            Keys(sidebar, "m");
            host.Accept!("a.md");
            Check("m never overwrites", File.ReadAllText(In("a.md")), "first");
            Check("m keeps the file when refused", File.Exists(In("brand", "new", "place.md")));

            tree.Reveal(In("papers"));
            Keys(sidebar, "m");
            host.Accept!("papers/sub/inside");
            Check("a folder cannot move into itself", Directory.Exists(In("papers")) && sidebar.Message.Length > 0, sidebar.Message);

            Select("a.md");
            Keys(sidebar, "yf");
            host.Accept!("copy.md");
            Check("yf copies", File.ReadAllText(In("copy.md")), "first");
            Check("yf keeps the original", File.Exists(In("a.md")));
            Check("yf tells the host to sync", host.Changed.Last(), In("copy.md"));
            Keys(sidebar, "yf");
            host.Accept!("b.txt");
            Check("yf never overwrites", File.ReadAllText(In("b.txt")), "second");
            tree.Reveal(In("papers"));
            Keys(sidebar, "yf");
            host.Accept!("papers2");
            Check("yf copies a folder with its contents", File.Exists(In("papers2", "sub", "two.md")) && File.Exists(In("papers", "sub", "two.md")));

            // 지우기: 항상 확인을 받고 휴지통으로 보낸다.
            Select("copy.md");
            Keys(sidebar, "d");
            Check("d asks first", sidebar.Message.Contains("(y/n)") && File.Exists(In("copy.md")), sidebar.Message);
            Keys(sidebar, "n");
            Check("n keeps the file", File.Exists(In("copy.md")));
            Check("n says it was cancelled", sidebar.Message.Length > 0);
            Keys(sidebar, "d");
            sidebar.Process(FileSidebar.EscapeKey);
            Check("Esc keeps the file", File.Exists(In("copy.md")));
            Keys(sidebar, "dy");
            Check("y sends it to the trash", host.Trashed.Last(), In("copy.md"));
            Check("y tells the host", host.Deleted.Last(), In("copy.md"));
            Check("y tells the host to sync", host.Changed.Last(), In("copy.md"));
            Check("the file is gone", !File.Exists(In("copy.md")));

            Select("b.txt");
            host.TrashWorks = false;
            Keys(sidebar, "dy");
            Check("a failed trash keeps the file", File.Exists(In("b.txt")) && sidebar.Message.Length > 0, sidebar.Message);
            host.TrashWorks = true;
            host.AllowDelete = false;
            Keys(sidebar, "dy");
            Check("cancelling the save question keeps the file", File.Exists(In("b.txt")));
            host.AllowDelete = true;

            tree.Reveal(In("papers2"));
            Keys(sidebar, "d");
            Check("a folder says its contents go too", sidebar.Message.Contains("폴더"), sidebar.Message);
            Keys(sidebar, "y");
            Check("a folder goes to the trash", !Directory.Exists(In("papers2")));

            // 맨 위 폴더는 건드리지 못한다.
            Keys(sidebar, "ggd");
            Check("the root cannot be deleted", Directory.Exists(root) && !sidebar.Message.Contains("(y/n)"), sidebar.Message);
            Keys(sidebar, "ggR");
            Check("the root cannot be renamed", sidebar.Message.Length > 0, sidebar.Message);
            Keys(sidebar, "ggm");
            Check("the root cannot be moved", sidebar.Message.Length > 0, sidebar.Message);

            // 경로 복사.
            Select("a.md");
            Keys(sidebar, "ya");
            Check("ya copies the full path", host.Copied ?? "", In("a.md"));
            Keys(sidebar, "yn");
            Check("yn copies the name", host.Copied ?? "", "a.md");
            tree.Reveal(In("papers", "one.md"));
            Keys(sidebar, "yr");
            Check("yr copies the relative path", host.Copied ?? "", Path.Combine("papers", "one.md"));
        });
    }

    static void SidebarVimKeys()
    {
        var (_, _, host) = Run("|a", " e");
        Check("Space e toggles the sidebar", host.SidebarToggles, 1);
        (_, _, host) = Run("|a", " op");
        Check("Space o p toggles the sidebar", host.SidebarToggles, 1);
        var (editor, vim, closedHost) = Run("|a", VimMode.CtrlW + "h");
        Check("Ctrl+W h tries the sidebar", closedHost.SidebarFocuses, 1);
        Check("Ctrl+W h says it is closed", vim.Message.Length > 0, vim.Message);
        Check("the keys leave the text alone", Result(editor, vim), "|a");
        var openHost = new FakeHost { SidebarOpen = true };
        (_, vim, _) = Run("|a", VimMode.CtrlW + "h", openHost);
        Check("Ctrl+W h with an open sidebar says nothing", vim.Message, "");
    }

    static void PaneVimKeys()
    {
        string Calls(string keys, FakeHost? given = null)
        {
            var (_, _, host) = Run("|a", keys, given);
            return string.Join(",", host.PaneCalls);
        }

        Check("Ctrl+W v splits side by side", Calls(VimMode.CtrlW + "v"), "vsplit");
        Check("Ctrl+W s splits top and bottom", Calls(VimMode.CtrlW + "s"), "split");
        Check("Space w v is Doom's split", Calls(" wv"), "vsplit");
        Check("Ctrl+W l moves to the pane on the right", Calls(VimMode.CtrlW + "l"), "focus l");
        Check("Ctrl+W w moves to the next pane", Calls(VimMode.CtrlW + "w"), "focus w");
        Check("Ctrl+W = evens the panes", Calls(VimMode.CtrlW + "="), "equalize");

        // Ctrl+h j k l은 Ctrl+W 없이 바로 옮긴다.
        Check("Ctrl+H moves to the pane on the left", Calls(VimMode.CtrlH.ToString(), new FakeHost { Panes = 2 }), "focus h");
        Check("Ctrl+J moves to the pane below", Calls(VimMode.CtrlJ.ToString()), "focus j");
        Check("Ctrl+K moves to the pane above", Calls(VimMode.CtrlK.ToString()), "focus k");
        Check("Ctrl+L moves to the pane on the right", Calls(VimMode.CtrlL.ToString()), "focus l");
        Check("a count before Ctrl+L is dropped", Calls("3" + VimMode.CtrlL + "x"), "focus l");

        // 맨 왼쪽 칸에서 Ctrl+W h는 사이드바로 간다.
        var (_, _, host) = Run("|a", VimMode.CtrlW + "h", new FakeHost { Panes = 2 });
        Check("Ctrl+W h tries a pane first", string.Join(",", host.PaneCalls), "focus h");
        Check("Ctrl+W h with a pane on the left stays out of the sidebar", host.SidebarFocuses, 0);
        (_, _, host) = Run("|a", VimMode.CtrlW + "h");
        Check("Ctrl+W h from the leftmost pane tries the sidebar", host.SidebarFocuses, 1);
        (_, _, host) = Run("|a", VimMode.CtrlH.ToString());
        Check("Ctrl+H from the leftmost pane tries the sidebar", host.SidebarFocuses, 1);

        // 칸을 나누었으면 :q와 Ctrl+W q는 저장하지 않은 문서가 있어도 칸만 닫는다(CloseWindow가 칸을 닫는다).
        var split = new FakeHost { Panes = 2, Dirty = true };
        Run("|a", VimMode.CtrlW + "q", split);
        Check("Ctrl+W q in a split closes it", split.Closed);
        var single = new FakeHost { Dirty = true };
        var (_, vim, _) = Run("|a", VimMode.CtrlW + "q", single);
        Check("Ctrl+W q on the last pane keeps unsaved text", !single.Closed);
        Check("Ctrl+W q on the last pane says why", vim.Message.Contains(":q!"), vim.Message);

        (_, vim, _) = Run("|a", VimMode.CtrlW + "c");
        Check("Ctrl+W c keeps the last pane", vim.Message.Length > 0, vim.Message);
        (_, vim, host) = Run("|a", VimMode.CtrlW + "o", new FakeHost { Panes = 3 });
        Check("Ctrl+W o keeps only this pane", host.Panes, 1);
        Check("Ctrl+W o says nothing when it worked", vim.Message, "");

        foreach (var (command, expected) in new[] { ("vs", "vsplit"), ("vsplit notes.md", "vsplit notes.md"), ("sp", "split"), ("split  a b.md ", "split a b.md"), ("close", "close"), ("only", "only") })
        {
            var commandHost = new FakeHost();
            new VimMode(MakeEditor("|a"), commandHost).ExecuteCommandLine(':', command);
            Check($":{command} runs the pane command", string.Join(",", commandHost.PaneCalls), expected);
        }
        var newHost = new FakeHost();
        new VimMode(MakeEditor("|a"), newHost).ExecuteCommandLine(':', "vnew");
        Check(":vnew splits and opens a new document", string.Join(",", newHost.PaneCalls) + "|" + string.Join(",", newHost.Commands), "vsplit|NewDocument");
    }

    static void TextFileReading()
    {
        WithFolder(root =>
        {
            string Write(string name, byte[] bytes)
            {
                var path = Path.Combine(root, name);
                File.WriteAllBytes(path, bytes);
                return path;
            }

            Check("utf-8 text is read", TextFile.Read(Write("u.md", System.Text.Encoding.UTF8.GetBytes("한글"))) ?? "", "한글");
            Check("utf-8 with a BOM is read", TextFile.Read(Write("b.md", [0xEF, 0xBB, 0xBF, 0x61])) ?? "", "a");
            Check("utf-16 with a BOM is read", TextFile.Read(Write("w.md", [0xFF, 0xFE, 0x61, 0x00])) ?? "", "a");
            Check("an empty file is read", TextFile.Read(Write("e.md", [])) ?? "x", "");
            Check("EUC-KR is refused", TextFile.Read(Write("k.md", [0xC7, 0xD1, 0xB1, 0xDB])) is null);
            Check("binary with NUL is refused", TextFile.Read(Write("n.png", [0x89, 0x50, 0x00, 0x0A])) is null);
        });
    }

    static void Recovery()
    {
        WithFolder(root =>
        {
            var folder = Path.Combine(root, "recovery");
            var original = Path.Combine(root, "a.md");
            var info = new RecoveryInfo(original, "\n", RecoveryStore.Hash("first"));

            // 찾을 것이 없을 때.
            Check("no folder means no orphans", RecoveryStore.FindOrphans(folder).Count, 0);

            // 살아 있는 창의 복사본은 복구 대상이 아니다.
            var store = new RecoveryStore(folder);
            store.Save("first\nunsaved", info);
            store.Flush();
            Check("a copy is written", Directory.GetFiles(folder, "*.md").Length, 1);
            Check("the original is untouched", File.ReadAllText(original), "first");
            Check("a running window keeps its copy", RecoveryStore.FindOrphans(folder).Count, 0);

            // 고쳐 쓰면 복사본이 바뀌고, 임시 파일은 남지 않는다.
            store.Save("first\nmore", info);
            store.Flush();
            Check("a newer copy replaces the old one", File.ReadAllText(Directory.GetFiles(folder, "*.md").Single()), "first\nmore");
            Check("no temporary file is left", Directory.GetFiles(folder, "*.tmp").Length, 0);

            // 저장하면 복사본이 사라진다.
            store.Clear();
            store.Flush();
            Check("a clear removes the copy", Directory.GetFiles(folder, "*.md").Length, 0);
            Check("a clear removes the information", Directory.GetFiles(folder, "*.json").Length, 0);
            Check("a clear with nothing to clear is fine", store.LastError is null);
            store.Dispose();
            Check("closing normally leaves nothing", Directory.GetFiles(folder).Length, 0);

            // 꺼진 창의 복사본: 잠금이 풀려 있으면 찾아서 복구할 수 있다.
            store = new RecoveryStore(folder);
            store.Save("first\nunsaved", info);
            store.Dispose();
            var orphans = RecoveryStore.FindOrphans(folder);
            Check("a closed window leaves an orphan", orphans.Count, 1);
            var orphan = orphans[0];
            Check("the orphan keeps the text", orphan.Text, "first\nunsaved");
            Check("the orphan keeps the path", orphan.Info.Path ?? "", original);
            Check("the orphan keeps the line ending", orphan.Info.Newline, "\n");
            Check("the orphan has something new", !orphan.HasNothingNew());
            Check("the original did not change", !orphan.OriginalChanged());

            // 복구를 묻는 동안 다른 창이 같은 글을 가져가지 못한다.
            Check("a claimed orphan is not found twice", RecoveryStore.FindOrphans(folder).Count, 0);
            orphan.Release();
            orphans = RecoveryStore.FindOrphans(folder);
            Check("a released orphan is found again", orphans.Count, 1);
            orphan = orphans[0];

            // 원본이 그 뒤로 바뀌었는지.
            File.WriteAllText(original, "changed elsewhere");
            Check("a changed original is noticed", orphan.OriginalChanged());
            File.WriteAllText(original, "first\n".Replace("\n", "\r\n").TrimEnd());
            Check("different line endings are not a change", !orphan.OriginalChanged());
            File.WriteAllBytes(original, [0xC7, 0xD1]);
            Check("an original that cannot be read counts as changed", orphan.OriginalChanged());
            File.Delete(original);
            Check("a deleted original has nothing to overwrite", !orphan.OriginalChanged());
            Check("a deleted original leaves something new", !orphan.HasNothingNew());
            File.WriteAllText(original, "first\r\nunsaved");
            Check("the same text as the file is nothing new", orphan.HasNothingNew());
            File.WriteAllText(original, "first");

            // 버리기.
            var trashed = new List<string>();
            Check("a failing trash keeps the copy", !orphan.Discard(path => false));
            Check("the kept copy is still there", Directory.GetFiles(folder, "*.md").Length, 1);
            orphan = RecoveryStore.FindOrphans(folder).Single();
            Check("trash gets the text file", orphan.Discard(path =>
            {
                trashed.Add(path);
                File.Delete(path);
                return true;
            }));
            Check("the trash saw one file", trashed.Count, 1);
            Check("discarding leaves nothing", Directory.GetFiles(folder).Length, 0);

            // 제목 없는 글.
            store = new RecoveryStore(folder);
            store.Save("untitled text", new RecoveryInfo(null, "\r\n", null));
            store.Dispose();
            orphan = RecoveryStore.FindOrphans(folder).Single();
            Check("an untitled orphan has no path", orphan.Info.Path is null);
            Check("an untitled orphan keeps CRLF", orphan.Info.Newline, "\r\n");
            Check("an untitled orphan has something new", !orphan.HasNothingNew());
            Check("an untitled original cannot change", !orphan.OriginalChanged());
            orphan.Discard();
            store = new RecoveryStore(folder);
            store.Save("", new RecoveryInfo(null, "\n", null));
            store.Dispose();
            orphan = RecoveryStore.FindOrphans(folder).Single();
            Check("an empty untitled orphan is nothing new", orphan.HasNothingNew());
            orphan.Discard();

            // 정보 파일을 잃어도 글은 살린다.
            store = new RecoveryStore(folder);
            store.Save("text without information", info);
            store.Dispose();
            File.Delete(Directory.GetFiles(folder, "*.json").Single());
            orphan = RecoveryStore.FindOrphans(folder).Single();
            Check("a lost information file keeps the text", orphan.Text, "text without information");
            Check("a lost information file means untitled", orphan.Info.Path is null);
            orphan.Discard();
            store = new RecoveryStore(folder);
            store.Save("text with bad information", info);
            store.Dispose();
            File.WriteAllText(Directory.GetFiles(folder, "*.json").Single(), "{ not json");
            orphan = RecoveryStore.FindOrphans(folder).Single();
            Check("bad information keeps the text", orphan.Text, "text with bad information");
            orphan.Discard();

            // 쓰다 꺼져 남은 파일들은 정리된다. 온전한 복사본은 임시 파일이 있어도 그대로다.
            File.WriteAllText(Path.Combine(folder, "abc.md.tmp"), "half");
            File.WriteAllText(Path.Combine(folder, "abc.lock"), "");
            File.WriteAllText(Path.Combine(folder, "def.json"), "{}");
            Check("leftovers are not orphans", RecoveryStore.FindOrphans(folder).Count, 0);
            Check("leftovers are removed", Directory.GetFiles(folder).Length, 0);

            // 쓸 수 없으면 알린다.
            var blocked = Path.Combine(root, "blocked");
            File.WriteAllText(blocked, "a file where the folder should be");
            var failing = new RecoveryStore(Path.Combine(blocked, "recovery"));
            var errors = 0;
            failing.ErrorChanged += () => errors++;
            failing.Save("text", info);
            failing.Flush();
            Check("a failed copy is reported", failing.LastError is not null);
            Check("the failure raises the event once", errors, 1);
            failing.Dispose();

            Check("the hash ignores line endings", RecoveryStore.Hash("a\r\nb"), RecoveryStore.Hash("a\nb"));
        });
    }

    // 저장에 쓰는 문서 전체. 구역만 보기나 접기와 상관없이 항상 전부여야 한다.
    static TextEditor? Hosted;

    static string WholeDocument() => Hosted!.Text.Replace("\r\n", "\n");

    // 접힌 곳을 ... 으로 바꾼, 화면에 보이는 글.
    static string Shown(EditorBuffer editor)
    {
        var closed = editor.Folds.Closed.ToList();
        var text = editor.Text;
        foreach (var fold in closed.Where(f => !closed.Any(o => o != f && o.Start <= f.Start && f.End <= o.End)).OrderByDescending(f => f.Start))
        {
            text = text[..fold.Start] + "..." + text[fold.End..];
        }
        return text.Replace("\r\n", "\n");
    }

    static void VimSurround()
    {
        V("a |word b", "ysiw\"", "a |\"word\" b");
        V("a |word b", "ysiw(", "a |( word ) b");
        V("a |word b", "ysiw)", "a |(word) b");
        V("a |word b", "ysiwb", "a |(word) b");
        V("a |word b", "ysiw*", "a |*word* b");
        V("|word next", "ysw'", "|'word' next");
        V("- |item", "yss*", "- |*item*");
        V("a |word", "ysiw\"u", "a |word");
        V("a |bc d", "vlS\"", "a |\"bc\" d");
        V("a \"w|ord\" b", "ds\"", "a |word b");
        V("a ( w|ord ) b", "ds(", "a |word b");
        V("a (w|ord) b", "ds)", "a |word b");
        V("a **w|ord** b", "ds*", "a *|word* b");
        V("a \"w|ord\" b", "dsXx", "a \"w|rd\" b");
        V("a \"w|ord\" b", "cs\"'", "a |'word' b");
        V("a (w|ord) b", "cs)]", "a |[word] b");
        V("a ( w|ord ) b", "cs(*", "a |*word* b");
        V("a \"w|ord\" b", "ds\"u", "a \"w|ord\" b");

        var (cancelled, cancelledVim, _) = Run("a |word", "ysiw" + E);
        Check("esc cancels surround", Marked(cancelled, cancelledVim.Cursor), "a |word");
        Check("esc clears the surround keys", cancelledVim.PendingKeys, "");
    }

    static void VimFolding()
    {
        void F(string input, string keys, string shown, string? whole = null)
        {
            var (editor, _, _) = Run(input, keys);
            Check($"shown {Show(input)} + {Show(keys)}", Shown(editor), shown);
            Check($"whole document {Show(input)} + {Show(keys)}", WholeDocument(), whole ?? input.Replace("|", ""));
        }

        const string Two = "|# A\na\n\n# B\nb";
        const string Nested = "|# A\na\n## B\nb\n# C\nc";

        // 접어도 문서는 그대로다.
        F(Two, "\t", "# A...\n# B\nb");
        F(Two, "za", "# A...\n# B\nb");
        F(Two, "zc", "# A...\n# B\nb");
        F(Two, "\t\t", Two.Replace("|", ""));
        F("# A\n|a\n\n# B", "\t", "# A...\n# B");
        F(Nested, "\t\t", "# A\na\n## B...\n# C\nc");
        F(Nested, "zc" + "zO", Nested.Replace("|", ""));
        F(Nested, "zM", "# A...\n# C...");
        F(Nested, "zMzR", Nested.Replace("|", ""));
        F(Nested, "zA", "# A...\n# C...");
        F(Nested, "zAzA", "# A...\n## B...\n# C...");
        F(Nested, "zAzAzA", Nested.Replace("|", ""));
        F(Nested, "zm", "# A...\n## B...\n# C...");
        F(Nested, "zmzm", "# A...\n# C...");
        F(Nested, "zmzmzr", "# A...\n## B...\n# C...");
        F("|- a\n  - b\n- c", "\t", "- a...\n- c");
        F("|```\ncode\n```\nx", "\t", "```...\nx");

        // 접을 것이 없는 곳.
        F("|plain\ntext", "\t", "plain\ntext");
        F("- a\n- |b", "\t", "- a\n- b");

        // 움직임은 접힌 곳을 건너뛴다.
        F(Two, "\tjx", "# A...\n B\nb", "# A\na\n\n B\nb");
        F("# A\na\n\n|# B\nb", "k" + "\tk" + "x", " A...\n# B\nb", " A\na\n\n# B\nb");
        F(Two, "\tGkx", "# A...\n B\nb", "# A\na\n\n B\nb");
        F("|# A\n## B\nb\n# C", "zc]]x", "# A...\n C", "# A\n## B\nb\n C");

        // 접힌 줄은 한 줄로 친다. dd는 함께 지우고 u로 돌아오며, cc와 dw는 숨은 글을 건드리지 않는다.
        F(Two, "\tdd", "# B\nb", "# B\nb");
        F(Two, "\tddu", Two.Replace("|", ""));
        F(Two, "\tyyGp", "# A...\n# B\nb\n# A\na\n", "# A\na\n\n# B\nb\n# A\na\n");
        F(Two, "\tccX" + E, "X...\n# B\nb", "X\na\n\n# B\nb");
        F("# |A\na\n\n# B", "\tdw", "# ...\n# B", "# \na\n\n# B");
        F(Two, "\toN" + E, "# A...\nN\n# B\nb", "# A\na\n\nN\n# B\nb");
        F(Two, "\tAx" + E, "# Ax...\n# B\nb", "# Ax\na\n\n# B\nb");

        // 찾기로 접힌 곳에 가면 편다.
        var (found, foundVim, _) = Run("|# A\nneedle\n\n# B", "\t");
        foundVim.ExecuteCommandLine('/', "needle");
        Check("search opens the fold", Shown(found), "# A\nneedle\n\n# B");

        // 구역을 옮겨도 접힌 채로 있다.
        var (moved, _, _) = Run(Two, "\t");
        Check("a folded section can move", Outline.Move(moved, 1));
        Check("a moved section stays folded", Shown(moved), "# B\nb\n\n# A...");
        Check("moving keeps the hidden text", WholeDocument(), "# B\nb\n\n# A\na");

        // 접힌 줄에서 새 항목이나 제목을 만들어도 접힌 채로 있고, 숨은 글 뒤에 생긴다.
        var (foldedItem, _, _) = Run("|- a\n  - b\n- c", "\t");
        Outline.AddSibling(foldedItem);
        Check("a new item goes below the folded children", Shown(foldedItem), "- a...\n- \n- c");
        var (foldedHeading, _, _) = Run(Two, "\t");
        Outline.AddSibling(foldedHeading);
        Check("a new heading goes below the folded section", Shown(foldedHeading), "# A...\n# \n\n# B\nb");

        // 새 문서를 열면 접힘이 남지 않는다.
        moved.Load("x");
        Check("loading clears the folds", moved.Folds.Closed.Count(), 0);
    }

    static void Check(string name, int actual, int expected) => Check(name, actual.ToString(), expected.ToString());

    static void VimNarrow()
    {
        const string Doc = "# A\na\n\n# |B\nb\n\n# C\nc";
        var whole = Doc.Replace("|", "");

        var (editor, vim, _) = Run(Doc, " sn");
        Check("narrowed", editor.IsNarrowed);
        Check("narrowed text", editor.Text.Replace("\r\n", "\n"), "# B\nb");
        Check("the document stays whole while narrowed", WholeDocument(), whole);
        Check("the cursor stays put", Result(editor, vim), "# |B\nb");

        // 움직임과 지우기는 구역을 벗어나지 못한다.
        Feed(editor, vim, "gg");
        Check("gg stops at the section", vim.Cursor, 0);
        Feed(editor, vim, "G");
        Check("G stops at the section", Result(editor, vim), "# B\n|b");
        Feed(editor, vim, "x");
        Check("edits stay in the section", WholeDocument(), "# A\na\n\n# B\n\n\n# C\nc");
        Feed(editor, vim, "u");
        Check("undo inside the section works", WholeDocument(), whole);
        Check("a section cannot move past its limits", !Outline.Move(editor, 1));
        Feed(editor, vim, "ggdG");
        Check("dG removes only the section", WholeDocument(), "# A\na\n\n\n\n# C\nc");
        Feed(editor, vim, "u");
        Check("dG comes back", WholeDocument(), whole);

        // 구역 끝에 쓴 글은 구역에 들어가고, 넓히면 제자리에 있다.
        Feed(editor, vim, "GoN" + E);
        Check("a new last line stays in the section", editor.Text.Replace("\r\n", "\n"), "# B\nb\nN");
        Feed(editor, vim, " sN");
        Check("widened", !editor.IsNarrowed);
        Check("text written while narrowed is in place", WholeDocument(), "# A\na\n\n# B\nb\nN\n\n# C\nc");
        Check("widening shows the whole document", editor.Text.Replace("\r\n", "\n"), WholeDocument());

        // 구역 밖의 변경은 되돌리지 않는다. 보이지 않는 글이 바뀌기 때문이다.
        var (outside, outsideVim, _) = Run("|# A\na\n\n# B\nb", "xG sn");
        Check("narrowed after an edit elsewhere", outside.Text.Replace("\r\n", "\n"), "# B\nb");
        Feed(outside, outsideVim, "u");
        Check("undo outside the section is refused", WholeDocument(), " A\na\n\n# B\nb");
        Check("the refusal is explained", outsideVim.Message.Length > 0);
        Check("the refusal keeps the section", outside.Text.Replace("\r\n", "\n"), "# B\nb");

        // 제목 앞에서는 좁힐 수 없다.
        var (plain, plainVim, _) = Run("|text", " sn");
        Check("narrowing needs a heading", !plain.IsNarrowed);
        Check("the reason is shown", plainVim.Message.Length > 0);
        plain.Load("");
    }

    static void VimRobustness()
    {
        foreach (var keys in new[] { "x", "X", "dd", "dw", "D", "p", "P", "j", "k", "h", "l", "w", "b", "e", "G", "gg", "$", "^", "0", "}", "{", "J", "~", "u", "yy", "vd", "Vd", "cc", ">>", "<<", "diw", "ci\"", "di(", "rX" })
        {
            var (editor, vim, _) = Run("|", keys);
            Check($"empty document + {keys}", editor.Text.Replace("\r\n", "\n").Length <= 3 && vim.Cursor <= editor.Text.Length);
        }

        // 끝에 빈 줄이 있는 문서.
        V("a\n|", "k", "|a\n");
        V("|a\n", "j", "a\n|");
        V("a\n|", "dd", "|a");
        V("|a\n", "G", "a\n|");
        V("|a\n", "$", "|a\n");

        // 이모지처럼 두 칸을 차지하는 글자를 쪼개지 않는다.
        V("|😀a", "l", "😀|a");
        V("😀|a", "h", "|😀a");
        V("|😀a", "x", "|a");

        // 마우스나 Ctrl+A로 바뀐 선택을 따라간다.
        var editor2 = MakeEditor("|abc\ndef");
        var vim2 = new VimMode(editor2, new FakeHost());
        editor2.Select(1, 2);
        vim2.SyncFromEditor();
        Check("outside selection becomes visual", vim2.ModeLabel, "VISUAL");
        Feed(editor2, vim2, "d");
        Check("delete the outside selection", Result(editor2, vim2), "|a\ndef");
        editor2.Select(1, 0);
        vim2.SyncFromEditor();
        Check("a click past the last letter stays on it", Result(editor2, vim2), "|a\ndef");

        // Ctrl+Z처럼 Vim 밖에서 글이 짧아져도 커서가 글 안으로 돌아온다.
        var editor5 = MakeEditor("abcde|f");
        var vim5 = new VimMode(editor5, new FakeHost());
        editor5.Load("ab");
        editor5.Select(1, 0);
        vim5.SyncFromEditor();
        Check("cursor follows a shorter text", Result(editor5, vim5), "a|b");
        editor5.Load("");
        vim5.SyncFromEditor();
        Check("cursor follows an emptied text", Result(editor5, vim5), "|");

        // 화면을 그릴 때마다 맞춰 보므로, 바뀐 것이 없으면 알리지 않아야 화면 갱신이 되풀이되지 않는다.
        foreach (var (marked, label) in new[] { ("a|b\ncd", "caret"), ("«ab\ncd»", "selection"), ("«ab\n»cd", "selection with a line break"), ("«ab\r\n»cd", "selection with CRLF") })
        {
            var editor6 = MakeEditor(marked);
            var vim6 = new VimMode(editor6, new FakeHost());
            if (marked.Contains('«')) editor6.Select(0, marked.IndexOf('»') - 1);
            vim6.SyncFromEditor();
            var changes = 0;
            vim6.Changed += () => changes++;
            vim6.SyncFromEditor();
            vim6.SyncFromEditor();
            Check($"nothing to report after syncing a {label}", changes == 0, $"{changes} changes");
        }

        // 명령을 입력하는 동안 입력한 키를 보여 준다.
        var (_, vim3, _) = Run("|a", "2d");
        Check("pending keys", vim3.PendingKeys, "2d");
        vim3.Process(VimMode.EscapeKey);
        Check("esc clears pending keys", vim3.PendingKeys, "");

        // 제목 추가처럼 밖에서 실행한 명령 뒤 상태.
        var editor4 = MakeEditor("|- a");
        var vim4 = new VimMode(editor4, new FakeHost());
        Outline.AddSibling(editor4);
        vim4.AfterExternalEdit(enterInsert: true);
        Check("adding an item from normal mode goes below and starts typing", vim4.ModeLabel, "INSERT");
        Check("adding an item from normal mode keeps the line", Marked(editor4, editor4.SelectionStart), "- a\n- |");
    }

    static void SearchText()
    {
        string Found(string text, string query, bool wholeWord = false) => string.Join(",", TextSearch.FindAll(text, query, wholeWord));

        Check("finds every match", Found("one two one", "one"), "0,8");
        Check("no match", Found("one", "x"), "");
        Check("an empty query finds nothing", Found("one", ""), "");
        Check("lowercase ignores case", Found("One one ONE", "one"), "0,4,8");
        Check("uppercase is exact", Found("One one ONE", "One"), "0");
        Check("matches do not overlap", Found("aaaa", "aa"), "0,2");
        Check("markdown symbols are literal", Found("a **b** c", "**"), "2,5");
        Check("a dot is not a wildcard", Found("abc a.c", "a.c"), "4");
        Check("whole word skips parts of words", Found("cat concat cat_x cat", "cat", wholeWord: true), "0,17");
        Check("whole word works for Hangul", Found("글 글자 글", "글", wholeWord: true), "0,5");
        Check("whole word allows punctuation next to it", Found("(cat) cat.", "cat", wholeWord: true), "1,6");
        Check("a match at the very end", Found("abc", "c"), "2");

        string Next(string text, string query, int from, bool forward)
        {
            var found = TextSearch.Next(text, query, from, forward, wholeWord: false, out var wrapped);
            return $"{found}{(wrapped ? " wrapped" : "")}";
        }

        Check("next goes forward", Next("a b a b", "b", 0, true), "2");
        Check("next skips the current match", Next("a b a b", "b", 2, true), "6");
        Check("next wraps to the start", Next("a b a b", "b", 6, true), "2 wrapped");
        Check("back goes backward", Next("a b a b", "b", 6, false), "2");
        Check("back wraps to the end", Next("a b a b", "b", 2, false), "6 wrapped");
        Check("nothing to find", Next("a", "b", 0, true), "-1");
    }

    static void FuzzyMatching()
    {
        bool Hit(string text, string query) => FuzzyMatch.Score(text, query) >= 0;

        Check("a substring matches", Hit("readme.md", "read"));
        Check("letters in order match", Hit("readme.md", "rmd"));
        Check("letters out of order do not match", !Hit("readme.md", "dmr"));
        Check("case does not matter", Hit("README.md", "readme"));
        Check("parts match in any order", Hit("docs/notes/today.md", "today docs"));
        Check("every part must match", !Hit("docs/today.md", "today zzz"));
        Check("an empty query matches everything", Hit("anything", ""));
        Check("a substring beats scattered letters", FuzzyMatch.Score("abc", "abc") > FuzzyMatch.Score("axbxc", "abc"));
        Check("a word start beats the middle of a word", FuzzyMatch.Score("x note", "note") > FuzzyMatch.Score("xnote", "note"));
        Check("an earlier match beats a later one", FuzzyMatch.Score("note xxxxxx", "note") > FuzzyMatch.Score("xxxxxx note", "note"));

        // 한글: 초성만, 조합 중인 글자.
        Check("Hangul initial consonants", Hit("한글 문서", "ㅎㄱ"));
        Check("a wrong initial consonant", !Hit("한글 문서", "ㅍ"));
        Check("a syllable still being composed", Hit("한글", "하"));
        Check("a composed syllable matches itself", Hit("한글", "글"));
        Check("a different syllable does not match", !Hit("한글", "달"));
    }

    static void PickerState()
    {
        List<PickerItem> Items(params string[] labels) => labels.Select(label => new PickerItem(label, "", label)).ToList();
        string Labels(PickerModel picker) => string.Join(",", picker.Results.Select(item => item.Label));

        // 제목으로 이동: 단계 아이콘, 가까운 상위 제목, 상위 제목까지 넣어 찾기.
        var outline = "# 세계\n## 멤버\n### 단테\n#### 떡밥\n### 파우스트\n#### 떡밥\n```\n# 코드\n```\n# 끝";
        var headings = Outline.HeadingItems(outline);
        Check("every heading outside code is a candidate", headings.Count, 7);
        Check("a heading shows its icon and depth", headings[3].Label, "      ✿ 떡밥");
        Check("a top heading has no parents", headings[0].Detail, "");
        Check("a heading shows its near parents", headings[2].Detail, "세계 › 멤버");
        Check("far parents are shortened", headings[3].Detail, "… › 멤버 › 단테");
        Check("a sibling section starts a new path", headings[5].Detail, "… › 멤버 › 파우스트");
        Check("a later top heading has no parents", headings[6].Detail, "");
        Check("the value is the heading's start", (int)headings[4].Value!, outline.IndexOf("### 파우스트"));
        var headingPicker = new PickerModel();
        headingPicker.SetItems(headings);
        headingPicker.SetQuery("파우스트 떡밥");
        Check("a parent narrows same-named headings", headingPicker.Results.Count == 1 && (int)headingPicker.Results[0].Value! == outline.LastIndexOf("#### 떡밥"));
        headingPicker.SetQuery("세계 떡밥");
        Check("a far parent is found too", headingPicker.Results.Count, 2);

        var picker = new PickerModel();
        Check("an empty picker has no selection", picker.SelectedItem is null);
        picker.Move(1);
        Check("moving in an empty picker does nothing", picker.Selected == 0);

        picker.SetItems(Items("alpha", "beta", "gamma"));
        Check("all items at first", Labels(picker), "alpha,beta,gamma");
        Check("the first item is selected", picker.SelectedItem?.Label, "alpha");

        picker.Move(1);
        Check("moving down", picker.SelectedItem?.Label, "beta");
        picker.Move(-2);
        Check("moving past the top wraps", picker.SelectedItem?.Label, "gamma");
        picker.Move(1);
        Check("moving past the bottom wraps", picker.SelectedItem?.Label, "alpha");
        picker.Move(10);
        Check("a long move wraps", picker.SelectedItem?.Label, "beta");
        picker.Select(2);
        Check("selecting an index", picker.SelectedItem?.Label, "gamma");
        picker.Select(9);
        Check("selecting outside keeps the selection", picker.SelectedItem?.Label, "gamma");

        picker.SetQuery("a");
        Check("typing filters and sorts by the best match", Labels(picker), "alpha,gamma,beta");
        Check("typing goes back to the first result", picker.Selected == 0);
        picker.SetQuery("gam");
        Check("typing more narrows", Labels(picker), "gamma");
        picker.SetQuery("zzz");
        Check("no result", Labels(picker), "");
        Check("no result means no selection", picker.SelectedItem is null);
        Check("no result counts zero", picker.MatchCount == 0);
        picker.SetQuery("  ");
        Check("a blank query shows everything", Labels(picker), "alpha,beta,gamma");

        // 파일 목록이 뒤늦게 와도 입력한 글이 적용된다.
        var late = new PickerModel();
        late.SetQuery("be");
        late.SetItems(Items("alpha", "beta"));
        Check("items that arrive later use the typed query", Labels(late), "beta");

        // 부가 정보(폴더)로도 찾는다.
        var details = new PickerModel();
        details.SetItems([new PickerItem("a.md", @"C:\notes", 1), new PickerItem("b.md", @"C:\work", 2)]);
        details.SetQuery("work");
        Check("the detail text is searched too", Labels(details), "b.md");

        // 많아도 표시는 제한하고 전체 수는 알려 준다.
        var many = new PickerModel();
        many.SetItems(Enumerable.Range(0, 500).Select(n => new PickerItem($"file{n}", "", n)).ToList());
        Check("the list is capped", many.Results.Count == 300);
        Check("the total is still known", many.MatchCount == 500);

        // 폴더 검색은 이미 걸러진 결과를 그대로 보여 준다.
        var filtered = new PickerModel();
        filtered.SetQuery("unrelated");
        filtered.SetFilteredItems(Items("x", "y"));
        Check("filtered items are shown as they are", Labels(filtered), "x,y");
    }

    static void ProjectFileSearch()
    {
        WithFolder(root =>
        {
            string Listed() => string.Join(" ", ProjectFiles.List(root, default).Select(file => Path.GetRelativePath(root, file).Replace('\\', '/')));

            Check("files are listed, hidden ones are not", Listed(), "a.md b.txt docs/one.md docs/sub/two.md");

            File.WriteAllText(Path.Combine(root, ".git", "config"), "secret");
            File.WriteAllText(Path.Combine(root, "node_modules", "x.js"), "second");
            Check("hidden folders stay hidden", Listed(), "a.md b.txt docs/one.md docs/sub/two.md");

            string Hits(string query, int limit = 100) =>
                string.Join(" ", ProjectFiles.Search(root, query, limit, default).Select(hit => $"{Path.GetFileName(hit.Path)}:{hit.Line}:{hit.Column}"));

            Check("search finds text in files", Hits("second"), "b.txt:0:0");
            Check("an empty query finds nothing", Hits(""), "");
            Check("no hit", Hits("nothing like this"), "");

            File.WriteAllText(Path.Combine(root, "c.md"), "alpha\n  find me\nfind me too\n");
            Check("every place is found with its line and column", Hits("find"), "c.md:1:2 c.md:2:0");
            Check("the limit is respected", Hits("find", 1), "c.md:1:2");
            var first = ProjectFiles.Search(root, "find", 1, default)[0];
            Check("a hit carries its line text", first.Text, "find me");

            File.WriteAllBytes(Path.Combine(root, "legacy.md"), [0xC7, 0xD1, 0xB1, 0xDB, 0x66, 0x69, 0x6E, 0x64]);
            File.WriteAllBytes(Path.Combine(root, "binary.dat"), [0x66, 0x69, 0x6E, 0x64, 0x00]);
            Check("files that are not UTF-8 text are skipped", Hits("find"), "c.md:1:2 c.md:2:0");

            var cancelled = new CancellationToken(canceled: true);
            var threw = false;
            try
            {
                ProjectFiles.List(root, cancelled);
            }
            catch (OperationCanceledException)
            {
                threw = true;
            }
            Check("listing stops when cancelled", threw);
        });
    }

    static void RecentFileList()
    {
        WithFolder(root =>
        {
            var recent = new RecentFiles(Path.Combine(root, "data", "recent.txt"));
            var a = Path.Combine(root, "a.md");
            var b = Path.Combine(root, "b.txt");
            string Names() => string.Join(" ", recent.Load().Select(Path.GetFileName));

            Check("empty at first", Names(), "");
            recent.Add(a);
            recent.Add(b);
            Check("the newest comes first", Names(), "b.txt a.md");
            recent.Add(a);
            Check("opening again moves it to the front", Names(), "a.md b.txt");
            recent.Add(a.ToUpperInvariant());
            Check("the same file in another case stays one entry", recent.Load().Count == 2);

            recent.Add(Path.Combine(root, "gone.md"));
            Check("files that are gone are left out", !recent.Existing().Any(file => file.EndsWith("gone.md")));
            for (var n = 0; n < 60; n++) recent.Add(Path.Combine(root, $"{n}.md"));
            Check("the list has a limit", recent.Load().Count == 50);
        });
    }

    static void MarkdownLinkReading()
    {
        string? At(string line, int column) => MarkdownLinks.At(line, column);

        Check("a link under the cursor", At("see [x](a.md) end", 5), "a.md");
        Check("the whole link counts", At("see [x](a.md) end", 12), "a.md");
        Check("right before the link", At("see [x](a.md) end", 3) ?? "none", "none");
        Check("right after the link", At("see [x](a.md) end", 13) ?? "none", "none");
        Check("the second of two links", At("[a](1.md) [b](2.md)", 11), "2.md");
        Check("an image link", At("![pic](p.png)", 3), "p.png");
        Check("a link with a title", At("[x](a.md \"title\")", 1), "a.md");
        Check("a link in angle brackets", At("[x](<a.md>)", 1), "a.md");
        Check("a Hangul link", At("[글](노트.md)", 1), "노트.md");
        Check("a bare address", At("go https://a.example/b now", 5), "https://a.example/b");
        Check("a bare address without the final period", At("https://a.example.", 3), "https://a.example");
        Check("www gets https", At("www.a.example", 2), "https://www.a.example");
        Check("an autolink", At("<https://a.example>", 3), "https://a.example");
        Check("no link", At("plain text", 2) ?? "none", "none");

        Check("web address", MarkdownLinks.IsWebAddress("https://a"));
        Check("a mail address is not opened", !MarkdownLinks.IsWebAddress("mailto:a@b"));
        Check("a mail address does not count as typed web address", !MarkdownLinks.LooksLikeWebAddress("mailto:a@b"));
        Check("a mail address in angle brackets is not picked up", (At("<mailto:a@b.example>", 3) ?? "none") == "none");
        Check("a file is not a web address", !MarkdownLinks.IsWebAddress("a.md"));
        Check("a script address is not a web address", !MarkdownLinks.IsWebAddress("javascript:alert(1)"));
        Check("www looks like a web address", MarkdownLinks.LooksLikeWebAddress("www.a.example"));
        Check("a name does not look like a web address", !MarkdownLinks.LooksLikeWebAddress("notes"));

        Check("path only", MarkdownLinks.SplitTarget("a.md").ToString(), "(a.md, )");
        Check("path and heading", MarkdownLinks.SplitTarget("a.md#b").ToString(), "(a.md, b)");
        Check("heading only", MarkdownLinks.SplitTarget("#b").ToString(), "(, b)");
        Check("spaces are decoded", MarkdownLinks.SplitTarget("my%20note.md").ToString(), "(my note.md, )");

        Check("slug", MarkdownLinks.Slug("Hello, World!"), "hello-world");
        Check("Hangul slug", MarkdownLinks.Slug("첫 번째 제목"), "첫-번째-제목");
        Check("slug keeps dashes", MarkdownLinks.Slug("a-b_c"), "a-b_c");

        Check("heading text", Outline.HeadingText("## 제목 ##"), "제목");
        Check("indented heading text", Outline.HeadingText("  # a"), "a");

        WithFolder(root =>
        {
            var docs = Path.Combine(root, "docs");
            string? Resolve(string path) => MarkdownLinks.ResolveFile(path, docs, root) is { } file ? Path.GetRelativePath(root, file).Replace('\\', '/') : null;

            Check("next to the document", Resolve("one.md"), "docs/one.md");
            Check("into a subfolder", Resolve("sub/two.md"), "docs/sub/two.md");
            Check("up a folder", Resolve("../a.md"), "a.md");
            Check("from the project root", Resolve("/a.md"), "a.md");
            Check("the extension can be left out", Resolve("one"), "docs/one.md");
            Check("a missing file", Resolve("missing.md") ?? "none", "none");

            Check("an address next to the document", MarkdownLinks.AddressFor(Path.Combine(docs, "one.md"), docs), "one.md");
            Check("an address up a folder", MarkdownLinks.AddressFor(Path.Combine(root, "a.md"), docs), "../a.md");
            Check("an address with a space", MarkdownLinks.AddressFor(Path.Combine(docs, "my note.md"), docs), "my%20note.md");
        });
    }

    static void DocumentModel()
    {
        var list = new DocumentList<string>();
        Check("no current document at first", list.Current is null);
        Check("nothing to go to at first", list.Next(1) is null && list.Other is null);

        list.Add("a");
        list.Use("a");
        Check("one document has no next", list.Next(1) is null);
        Check("one document has no other", list.Other is null);

        list.Add("b");
        Check("a new document goes after the current one", string.Join(",", list.Items), "a,b");
        list.Add("c");
        Check("another one too", string.Join(",", list.Items), "a,c,b");
        Check("next", list.Next(1), "c");
        Check("previous wraps", list.Next(-1), "b");
        Check("an unseen document is still another document", list.Other, "c");

        list.Use("b");
        Check("next wraps", list.Next(1), "a");
        Check("other is the one seen just before", list.Other, "a");
        list.Use("c");
        Check("recent order ends with the current one", string.Join(",", list.ByRecentUse()), "b,a,c");
        list.Use("a");
        Check("recent order follows use", string.Join(",", list.ByRecentUse()), "c,b,a");

        list.Remove("a");
        Check("removing the current one leaves no current", list.Current is null);
        Check("removing takes it off the list", string.Join(",", list.Items), "c,b");

        var state = new DocumentState(new TextDocument());
        using var store = new RecoveryStore(Path.Combine(Path.GetTempPath(), "mdpad-logic-unused"));
        var document = new OpenDocument(state, store);
        Check("a new document is blank", document.IsBlank);
        Check("a new document is clean", !document.IsDirty);
        Check("a new document has the untitled name", document.Name, "제목 없음");
        state.Document.Text = "x";
        Check("text makes it dirty", document.IsDirty);
        Check("text makes it not blank", !document.IsBlank);
        document.SavedText = "x";
        Check("matching the saved text makes it clean", !document.IsDirty);

        // 저장한 파일은 줄바꿈을 맞춰 쓰므로, 편집기의 글에 줄바꿈이 섞였어도 같은 글로 본다(Git 동기화가 다시 읽지 않는다).
        document.SavedText = "a\r\nb\nc";
        Check("the file gets LF", document.FileContent(document.SavedText), "a\nb\nc");
        Check("a saved file with mixed newlines in the editor is the same", document.IsSavedAs("a\nb\nc"));
        Check("a changed file is not", !document.IsSavedAs("a\nb\nd"));
        document.Newline = "\r\n";
        Check("a CRLF file gets CRLF", document.FileContent(document.SavedText), "a\r\nb\r\nc");
        Check("a CRLF file read back is the same", document.IsSavedAs("a\r\nb\r\nc"));
        document.Newline = "\n";
        document.SavedText = "x";
        document.Path = @"C:\notes\today.md";
        Check("the name comes from the path", document.Name, "today.md");
        Check("a document with a path is not blank", !new OpenDocument(new DocumentState(new TextDocument()), store) { Path = @"C:\a.md" }.IsBlank);
        Check("inside its folder", document.IsInside(@"C:\notes"));
        Check("inside itself", document.IsInside(@"C:\notes\today.md"));
        Check("a similar folder name is not its folder", !document.IsInside(@"C:\note"));
    }

    static void JumpHistory()
    {
        var first = new DocumentState(new TextDocument("a\nb\nc\nd"));
        var second = new DocumentState(new TextDocument("x\ny"));
        string Show((DocumentState Document, int Offset)? jump) =>
            jump is { } j ? $"{(j.Document == first ? "first" : "second")}:{j.Offset}" : "none";

        var jumps = new JumpList();
        Check("nothing to go back to", Show(jumps.Back(first, 0)), "none");

        jumps = new JumpList();
        jumps.Push(first, 0);
        Check("back to the recorded place", Show(jumps.Back(first, 6)), "first:0");
        Check("no further back", Show(jumps.Back(first, 0)), "none");
        Check("forward to where it came from", Show(jumps.Forward()), "first:6");
        Check("no further forward", Show(jumps.Forward()), "none");

        jumps = new JumpList();
        jumps.Push(first, 0);
        jumps.Push(second, 2);
        Check("across documents", Show(jumps.Back(second, 0)), "second:2");
        jumps.Push(first, 2);
        Check("a new jump starts again from the end", Show(jumps.Back(first, 4)), "first:2");

        // 같은 줄의 기록은 하나만 남는다.
        jumps = new JumpList();
        jumps.Push(first, 0);
        jumps.Push(first, 1);
        jumps.Push(first, 2);
        Check("one entry per line", jumps.Entries.Count() == 2);

        // 닫은 문서는 건너뛴다.
        var closing = new DocumentState(new TextDocument("z"));
        jumps = new JumpList();
        jumps.Push(first, 0);
        jumps.Push(closing, 0);
        closing.IsClosed = true;
        Check("a closed document is skipped", Show(jumps.Back(first, 4)), "first:0");
        Check("a closed document is not listed", jumps.Entries.All(entry => entry.Document != closing));

        // 글이 바뀌어도 같은 자리를 따라간다.
        var moving = new DocumentState(new TextDocument("a\nb"));
        jumps = new JumpList();
        jumps.Push(moving, 2);
        moving.Document.Insert(0, "new\n");
        Check("the place follows edits", jumps.Back(moving, 0)?.Offset == 6);

        jumps = new JumpList();
        var longDocument = new DocumentState(new TextDocument(string.Join("\n", Enumerable.Repeat("x", 300))));
        for (var n = 0; n < 300; n++) jumps.Push(longDocument, n * 2);
        Check("the history has a limit", jumps.Entries.Count() == 100);
    }

    // 앱은 미리보기를 쓰지 않지만, macOS 앱의 미리보기가 따르는 spec/preview의 기준이라 HTML을 확인한다.
    static void PreviewHtmlLines()
    {
        const string Doc = "# Title\n\npara one\ncontinues\n\n- item a\n- item b\n  - nested c\n\n| a | b |\n| - | - |\n| 1 | 2 |\n\n> quote\n\n```\ncode\n```\n\n---\n\n<div>raw</div>\n\nlast\n";
        var html = PreviewHtml.Render(Doc);
        var marks = Regex.Matches(html, "<([a-z0-9]+)[^>]*? data-line=\"(\\d+)\"")
            .Select(m => (Tag: m.Groups[1].Value, Line: int.Parse(m.Groups[2].Value)))
            .ToList();
        Check("each block knows its line", string.Join(" ", marks.Select(m => $"{m.Tag}:{m.Line}")),
            "h1:0 p:2 ul:5 li:5 li:6 ul:7 li:7 table:9 tr:9 tr:11 blockquote:13 p:13 code:15 hr:19 p:23");
        Check("the lines only go forward, or the preview would stop at the wrong block",
            marks.Zip(marks.Skip(1)).All(pair => pair.First.Line <= pair.Second.Line));
        Check("raw HTML stays as written", html.Contains("<div>raw</div>"));
        Check("a closing mark after punctuation still makes bold", PreviewHtml.Render("**\"인용\"**을").Contains("<strong"));

        var editor = MakeEditor("aa\nb|bbb\n\ncc");
        Check("the caret index", editor.CaretIndex, 4);

        editor = MakeEditor("# A\na\n\n# B\nb|\nc");
        editor.Narrow(7, editor.Text.Length);
        Check("the caret index counts from the top of the narrowed text", editor.CaretIndex, 5);
        editor.Widen();
        Check("the caret index counts from the top again", editor.CaretIndex, 12);
    }

    // macOS 앱의 변환기도 같은 사례로 확인한다(mac/Preview에서 npm test). 둘 다 통과하면 두 앱의 미리보기 HTML이 같다.
    static void PreviewMatchesSpec()
    {
        using var cases = JsonDocument.Parse(File.ReadAllText(SourceFile("spec/preview/render.json")));
        foreach (var item in cases.RootElement.EnumerateArray())
        {
            var actual = PreviewHtml.Render(item.GetProperty("markdown").GetString()!).Replace("\r", "").Trim();
            Check($"preview: {item.GetProperty("name").GetString()}", actual, item.GetProperty("html").GetString()!);
        }
    }

    // 미리보기에서 두 번 누른 자리(spec/functions/preview-jump.json)와, 사이드바의 커서 줄은 들여쓰기를 줄여서라도
    // 이름을 다 보여 준다는 것(spec/functions/sidebar.json)을 macOS 앱과 같은 사례로 확인한다.
    static void SharedFunctionsMatchSpec()
    {
        using var jumps = JsonDocument.Parse(File.ReadAllText(SourceFile("spec/functions/preview-jump.json")));
        foreach (var item in jumps.RootElement.EnumerateArray())
        {
            var args = item.GetProperty("args");
            var text = args[0].GetString()!;
            var at = PreviewJump.Caret(text, args[1].GetInt32(), args[2].GetInt32(), args[3].GetString()!, args[4].GetString()!);
            Check(item.GetProperty("name").GetString()!, text.Insert(at, "|"), item.GetProperty("expect").GetString()!);
        }

        using var sidebar = JsonDocument.Parse(File.ReadAllText(SourceFile("spec/functions/sidebar.json")));
        foreach (var item in sidebar.RootElement.EnumerateArray())
        {
            var args = item.GetProperty("args");
            var (indent, elided) = SidebarRow.Indent(args[0].GetInt32(), args[1].GetDouble(), args[2].GetDouble(), args[3].GetDouble(), args[4].GetBoolean(), args[5].GetDouble());
            var expect = item.GetProperty("expect");
            Check(item.GetProperty("name").GetString()!, $"{Math.Round(indent)} {elided}", $"{expect[0].GetDouble()} {expect[1].GetBoolean()}");
        }

        // 접힌 곳을 빨리 찾으려고 합쳐 둔 범위(spec/functions/ranges.json).
        using var ranges = JsonDocument.Parse(File.ReadAllText(SourceFile("spec/functions/ranges.json")));
        foreach (var item in ranges.RootElement.EnumerateArray())
        {
            var args = item.GetProperty("args");
            var set = new RangeSet(args[0].EnumerateArray().Select(span => (span[0].GetInt32(), span[1].GetInt32())));
            var function = item.GetProperty("function").GetString();
            var actual = function switch
            {
                "rangeMerge" => string.Join(" ", set.Ranges.Select(range => $"{range.Start}-{range.End}")),
                "rangeContains" => set.Contains(args[1].GetInt32()).ToString(),
                _ => set.Covers(args[1].GetInt32(), args[2].GetInt32()).ToString(),
            };
            var expect = item.GetProperty("expect");
            var expected = function == "rangeMerge"
                ? string.Join(" ", expect.EnumerateArray().Select(range => $"{range[0].GetInt32()}-{range[1].GetInt32()}"))
                : expect.GetBoolean().ToString();
            Check(item.GetProperty("name").GetString()!, actual, expected);
        }

        // 화면의 패널도 같은 들여쓰기로 놓는다.
        System.Windows.Controls.TextBlock Block(string text, double width = double.NaN) => new() { Text = text, FontSize = 14, Width = width };
        var panel = new SidebarRowPanel { Depth = 12, Selected = true };
        var marker = Block("…");
        var name = Block("메모.md");
        panel.Children.Add(marker);
        panel.Children.Add(Block("", 14));
        panel.Children.Add(name);
        panel.Measure(new System.Windows.Size(150, 20));
        panel.Arrange(new System.Windows.Rect(0, 0, 150, 20));
        var origin = new System.Windows.Point(0, 0);
        var nameLeft = name.TranslatePoint(origin, panel).X;
        Check("sidebar: a deep selected row shows its whole name", nameLeft + name.DesiredSize.Width <= 150.5 && nameLeft < 12 * SidebarRowPanel.Step, $"{nameLeft} + {name.DesiredSize.Width}");
        // 폭 0으로 놓은 자식도 RenderSize는 제 크기 그대로다. WPF는 자리가 모자라면 제 크기로 놓고 자리만큼만 잘라 그리므로,
        // 화면에 보이는 폭은 잘라 그리는 자리(LayoutClip)로 본다. 자르지 않으면 제 크기가 다 보인다.
        double Visible(System.Windows.FrameworkElement element) =>
            System.Windows.Controls.Primitives.LayoutInformation.GetLayoutClip(element) is { } clip ? clip.Bounds.Width : element.RenderSize.Width;
        Check("sidebar: the marker shows where the indent was cut", Visible(marker) > 0, $"{Visible(marker)}");
        panel.Selected = false;
        panel.Arrange(new System.Windows.Rect(0, 0, 150, 20));
        Check("sidebar: other rows keep the tree's indent", name.TranslatePoint(origin, panel).X.ToString(), (12 * SidebarRowPanel.Step + 14).ToString());
        Check("sidebar: and hide the marker", Visible(marker).ToString(), "0");
    }

    // 글 폴더의 Git 동기화. 임시 폴더에 원격(bare) 저장소와 두 컴퓨터 몫의 복제본을 만들어 진짜 git으로 확인한다.
    // Git 동기화 설정: 터미널 없이 글 폴더를 원격 저장소와 잇는다. 진짜 git으로 경우마다 본다(macOS 앱의 gitSetupChecks와 같다).
    static void GitSetupPreparing()
    {
        var root = Path.Combine(Path.GetTempPath(), "mdpad-setup-" + Guid.NewGuid().ToString("N"));
        string Run(string folder, params string[] args)
        {
            var start = new System.Diagnostics.ProcessStartInfo("git") { WorkingDirectory = folder, UseShellExecute = false, CreateNoWindow = true, RedirectStandardOutput = true, RedirectStandardError = true };
            foreach (var arg in args) start.ArgumentList.Add(arg);
            using var process = System.Diagnostics.Process.Start(start)!;
            var output = process.StandardOutput.ReadToEnd() + process.StandardError.ReadToEnd();
            process.WaitForExit();
            return output;
        }
        string Bare(string name)
        {
            Run(root, "init", "-q", "--bare", "-b", "main", name);
            return Path.Combine(root, name);
        }
        void Write(string folder, string name, string text)
        {
            Directory.CreateDirectory(folder);
            File.WriteAllText(Path.Combine(folder, name), text);
        }
        string Outcome(string folder, string remote, string name = "test", string email = "test@example.com")
        {
            try
            {
                return GitSetup.Prepare(folder, remote, name, email).ToString();
            }
            catch (GitSyncException ex)
            {
                return ex.Message;
            }
        }

        // 이 컴퓨터의 git 전체 설정을 보지 않도록 빈 설정 파일을 쓴다.
        Directory.CreateDirectory(root);
        var globalConfig = Path.Combine(root, "gitconfig");
        File.WriteAllText(globalConfig, "");
        var before = Environment.GetEnvironmentVariable("GIT_CONFIG_GLOBAL");
        Environment.SetEnvironmentVariable("GIT_CONFIG_GLOBAL", globalConfig);
        try
        {
            // 글이 있는 폴더 + 빈 원격 → 저장소로 만들고 첫 커밋을 올린다.
            var first = Bare("first.git");
            var notes = Path.Combine(root, "notes");
            Write(notes, "할일.md", "- [ ] 장보기\n");
            Check("notes and an empty remote: created", Outcome(notes, first), "Created");
            Check("the first commit reached the remote", Run(root, "--git-dir", first, "log", "--format=%s", "main").Contains("MdPad 글 첫 커밋"));
            Check("the folder now syncs", GitSync.For(notes) is not null);
            Check("the author is kept in the repo", GitSetup.Identity(notes) == ("test", "test@example.com"));

            // 빈 폴더 + 글이 있는 원격 → 받아 온다. 탐색기의 desktop.ini는 빈 폴더로 본다.
            var other = Path.Combine(root, "other");
            Write(other, "desktop.ini", "x");
            Check("an empty folder: cloned", Outcome(other, first), "Cloned");
            Check("the notes arrived", File.ReadAllText(Path.Combine(other, "할일.md")).Replace("\r\n", "\n"), "- [ ] 장보기\n");
            Check("the clone syncs", GitSync.For(other) is not null);

            // 글이 있는 폴더 + 글이 있는 원격 → 섞지 않고 멈춘다.
            var mixed = Path.Combine(root, "mixed");
            Write(mixed, "다른.md", "다른 글\n");
            Check("notes on both sides are not mixed", Outcome(mixed, first), "원격 저장소에 이미 글이 있습니다. 비어 있는 폴더를 글 폴더로 고르면 그 글을 받아 옵니다.");
            Check("the folder is left alone", !Directory.Exists(Path.Combine(mixed, ".git")));

            // 이미 Git 저장소인데 origin이 없으면 잇고 올린다.
            var second = Bare("second.git");
            var local = Path.Combine(root, "local");
            Write(local, "a.md", "a\n");
            Run(local, "init", "-q", "-b", "main");
            Check("a repo without origin: connected", Outcome(local, second), "Connected");
            Check("its notes reached the remote", Run(root, "--git-dir", second, "log", "--format=%s", "main").Contains("MdPad 글 첫 커밋"));
            Check("it syncs", GitSync.For(local) is not null);

            // 작성자가 없으면 묻는다.
            var third = Bare("third.git");
            var nobody = Path.Combine(root, "nobody");
            Write(nobody, "a.md", "a\n");
            var asked = false;
            try
            {
                GitSetup.Prepare(nobody, third);
            }
            catch (GitSyncException ex)
            {
                asked = ex.NeedsIdentity;
            }
            Check("without an author it asks for one", asked);
            Check("asking changes nothing", !Directory.Exists(Path.Combine(nobody, ".git")));

            // 잘못된 주소와 빈 주소.
            Check("a wrong address is explained", Outcome(Path.Combine(root, "x"), Path.Combine(root, "없는.git")), "원격 저장소를 찾을 수 없습니다. 주소를 확인하세요. 비공개 저장소면 로그인도 되어 있어야 합니다.");
            Check("an empty address is refused", Outcome(Path.Combine(root, "x"), "  "), "원격 저장소 주소를 입력하세요.");
            Check("a login failure says what to do", GitSetup.Explain("fatal: Authentication failed for 'https://github.com/a/b.git/'", "https://github.com/a/b.git").StartsWith("원격 저장소에 로그인하지 못했습니다."));
        }
        finally
        {
            Environment.SetEnvironmentVariable("GIT_CONFIG_GLOBAL", before);
            try
            {
                foreach (var file in Directory.GetFiles(root, "*", SearchOption.AllDirectories)) File.SetAttributes(file, FileAttributes.Normal);
                Directory.Delete(root, recursive: true);
            }
            catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
            {
            }
        }
    }

    static void GitSyncing()
    {
        var root = Path.Combine(Path.GetTempPath(), "mdpad-sync-" + Guid.NewGuid().ToString("N"));
        string Run(string folder, params string[] args)
        {
            var start = new System.Diagnostics.ProcessStartInfo("git") { WorkingDirectory = folder, UseShellExecute = false, CreateNoWindow = true, RedirectStandardOutput = true, RedirectStandardError = true };
            foreach (var arg in args) start.ArgumentList.Add(arg);
            using var process = System.Diagnostics.Process.Start(start)!;
            var output = process.StandardOutput.ReadToEnd() + process.StandardError.ReadToEnd();
            process.WaitForExit();
            return output;
        }
        string Clone(string name)
        {
            Run(root, "clone", "-q", Path.Combine(root, "remote.git"), name);
            var folder = Path.Combine(root, name);
            Run(folder, "config", "user.name", "test");
            Run(folder, "config", "user.email", "test@example.com");
            return folder;
        }

        try
        {
            Directory.CreateDirectory(root);
            Run(root, "init", "-q", "--bare", "-b", "main", "remote.git");
            var a = Clone("a");
            File.WriteAllText(Path.Combine(a, "처음.md"), "# 처음\n");
            Run(a, "add", "-A");
            Run(a, "commit", "-q", "-m", "first");
            Run(a, "push", "-q", "-u", "origin", "main");
            var b = Clone("b");

            Check("a notes repo with origin syncs", GitSync.For(a) is not null);
            Check("a folder inside the repo is not the repo itself", GitSync.For(Path.Combine(a, "sub")) is null);
            Directory.CreateDirectory(Path.Combine(root, "plain"));
            Check("a folder without git does not sync", GitSync.For(Path.Combine(root, "plain")) is null);
            Run(root, "init", "-q", "-b", "main", "local-only");
            Check("a repo without origin does not sync", GitSync.For(Path.Combine(root, "local-only")) is null);

            var syncA = GitSync.For(a)!;
            var syncB = GitSync.For(b)!;
            Check("a file inside counts", syncA.Contains(Path.Combine(a, "글", "x.md")));
            Check("a file outside does not count", !syncA.Contains(Path.Combine(root, "plain", "x.md")));

            File.WriteAllText(Path.Combine(a, "할일.md"), "- [ ] 장보기\n");
            Check("a saved note is committed and pushed", string.Join(",", syncA.CommitAndPush()), "할일.md");
            Check("nothing changed commits nothing", syncA.CommitAndPush().Count, 0);
            // 이 컴퓨터의 git이 CRLF로 꺼낼 수 있으므로 줄바꿈은 맞춰 비교한다.
            string Read(string folder, string name) => File.ReadAllText(Path.Combine(folder, name)).Replace("\r\n", "\n");
            Check("the other computer pulls it", syncB.Pull() && Read(b, "할일.md") == "- [ ] 장보기\n");
            Check("pulling again changes nothing", !syncB.Pull());

            // 다른 줄을 고치면 합쳐진다.
            File.WriteAllText(Path.Combine(a, "처음.md"), "# 처음\n\nA가 쓴 줄\n");
            syncA.CommitAndPush();
            File.WriteAllText(Path.Combine(b, "할일.md"), "- [x] 장보기\n");
            syncB.CommitAndPush();
            syncA.Pull();
            Check("edits to different files merge", Read(a, "할일.md") == "- [x] 장보기\n" && Read(b, "처음.md").Contains("A가 쓴 줄"));

            // 같은 줄을 두 곳에서 고치면 합치지 못하고, 고친 글을 잃지 않은 채 알린다.
            File.WriteAllText(Path.Combine(a, "할일.md"), "- [x] 장보기 (A)\n");
            syncA.CommitAndPush();
            File.WriteAllText(Path.Combine(b, "할일.md"), "- [x] 장보기 (B)\n");
            var conflict = false;
            try
            {
                syncB.CommitAndPush();
            }
            catch (GitSyncException ex)
            {
                conflict = ex.IsConflict;
            }
            Check("the same line edited on both sides is reported as a conflict", conflict);
            Check("the local edit is kept after a conflict", Read(b, "할일.md"), "- [x] 장보기 (B)\n");
            Check("no half-done rebase is left", !Directory.Exists(Path.Combine(b, ".git", "rebase-merge")) && !Directory.Exists(Path.Combine(b, ".git", "rebase-apply")));

            Check("a commit message names the notes", GitSync.CommitMessage(["양심/욕심.md", "할일.md"]).StartsWith("MdPad 자동 저장: 욕심, 할일 ("));
            Check("a long list is shortened", GitSync.CommitMessage(["a.md", "b.md", "c.md", "d.md", "e.md"]).StartsWith("MdPad 자동 저장: a, b, c 외 2개 ("));
        }
        finally
        {
            try
            {
                foreach (var file in Directory.GetFiles(root, "*", SearchOption.AllDirectories)) File.SetAttributes(file, FileAttributes.Normal);
                Directory.Delete(root, recursive: true);
            }
            catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
            {
            }
        }
    }

    // 편집기에서 커서가 없는 줄의 꾸밈 기호 숨기기. 숨긴 뒤 화면에 남는 글로 확인한다(제목의 #은 단계 아이콘이 된다).
    // 닫을 때의 접힘을 줄로 적어 두었다가, 다시 열 때 같은 제목을 찾아 접는다.
    static void RememberedFolds()
    {
        const string text = "# A\na\n## B\nb\nb2\n# C\nc";
        var spans = Outline.LineSpans(text);
        var folds = new[] { (spans[0].End, spans[4].End), (spans[2].End, spans[4].End) };
        var saved = FoldMemory.Describe(text, folds);
        Check("folds: written as lines", string.Join(";", saved.Select(fold => $"{fold.Line},{fold.Lines},{fold.Owner}")), "0,4,# A;2,2,## B");
        Check("folds: the same text folds the same", FoldMemory.Locate(text, saved).SequenceEqual(folds));

        // 위에 줄이 생겨도 같은 제목을 찾는다. 사라진 제목의 접힘은 버린다.
        var moved = "새 줄\n\n" + text;
        var movedSpans = Outline.LineSpans(moved);
        Check("folds: a heading pushed down is found", FoldMemory.Locate(moved, saved).SequenceEqual(new[] { (movedSpans[2].End, movedSpans[6].End), (movedSpans[4].End, movedSpans[6].End) }));
        Check("folds: a removed heading is dropped", FoldMemory.Locate(text.Replace("## B", "## X"), saved).Count, 1);
        Check("folds: a shorter file folds to its end", FoldMemory.Locate("# A\na", saved).SequenceEqual(new[] { (3, 5) }));
        Check("folds: CRLF lines match", FoldMemory.Locate(text.Replace("\n", "\r\n"), saved).Count, 2);

        var file = Path.Combine(Path.GetTempPath(), "MdPad.LogicTests.folds-" + Guid.NewGuid().ToString("N") + ".json");
        try
        {
            var memory = new FoldMemory(file);
            Check("folds: nothing remembered at first", memory.For(@"C:\a.md").Count, 0);
            memory.Remember(@"C:\a.md", saved);
            Check("folds: remembered across runs", new FoldMemory(file).For(@"c:\A.md").Count, 2);
            memory.Remember(@"C:\a.md", []);
            Check("folds: unfolding forgets", new FoldMemory(file).For(@"C:\a.md").Count, 0);
            File.WriteAllText(file, "{ broken");
            Check("folds: a broken file is no memory", new FoldMemory(file).For(@"C:\a.md").Count, 0);
        }
        finally
        {
            File.Delete(file);
        }
    }

    static void MarkupMarks()
    {
        string Shown(string text)
        {
            var marks = MarkdownHighlight.Marks(text, MarkdownHighlight.Spans(text));
            var shown = new System.Text.StringBuilder(text);
            foreach (var mark in Enumerable.Reverse(marks))
            {
                shown.Remove(mark.Start, mark.End - mark.Start);
                if (mark.Symbol is { } symbol) shown.Insert(mark.Start, symbol);
            }
            return shown.ToString();
        }

        Check("a heading shows its level icon instead of hashes", Shown("## 제목"), "○ 제목");
        Check("every level has its own icon", string.Join("|", Enumerable.Range(1, 6).Select(level => Shown(new string('#', level) + " 제목"))), "◉ 제목|○ 제목|✸ 제목|✿ 제목|✤ 제목|◆ 제목");
        Check("the icons are all different", MarkdownHighlight.HeadingIcons.Distinct().Count(), 6);
        Check("a heading keeps leading spaces out of the text", Shown("   # 제목"), "◉ 제목");
        Check("a bare hash stays", Shown("#"), "#");
        Check("a hash without text stays", Shown("## "), "## ");
        Check("not a heading without a space", Shown("#태그"), "#태그");
        Check("strong", Shown("앞 **굵게** 뒤"), "앞 굵게 뒤");
        Check("strong with underscores", Shown("__굵게__"), "굵게");
        Check("emphasis", Shown("*기울임*과 _밑줄_"), "기울임과 밑줄");
        Check("inline code", Shown("`코드`와 ``두 개 ` 안``"), "코드와 두 개 ` 안");
        Check("marks inside code stay", Shown("`**그대로**`"), "**그대로**");
        Check("a link shows only its text", Shown("[링크](a.md) 뒤"), "링크 뒤");
        Check("strong inside a link", Shown("[**굵은 링크**](a.md)"), "굵은 링크");
        Check("an image stays", Shown("![사진](p.png)"), "![사진](p.png)");
        Check("list and quote markers stay, the checkbox becomes a symbol", Shown("> - [ ] **할 일**"), "> - ☐ 할 일");
        Check("a done checkbox", Shown("- [x] 끝"), "- ☑ 끝");
        Check("an upper-case done checkbox", Shown("1. [X] 끝"), "1. ☑ 끝");
        Check("brackets that are not a checkbox stay", Shown("[ ] 목록이 아님"), "[ ] 목록이 아님");
        Check("a checkbox needs a space after it", Shown("- [x]끝"), "- [x]끝");
        Check("a code block stays", Shown("```\n**굵게**\n```"), "```\n**굵게**\n```");
        Check("each line on its own", Shown("# 하나\n**둘**\r\n`셋`"), "◉ 하나\n둘\r\n셋");
        Check("marks come sorted and merged", MarkdownHighlight.Marks("**`x`**", MarkdownHighlight.Spans("**`x`**")).Count, 2);
    }

    // 글 속의 이미지 찾기, 이미지 주소가 가리키는 파일, 화면에 맞춘 크기, 이미지 파일을 연 문서.
    static void Images()
    {
        string Found(string text) =>
            string.Join("|", MarkdownImages.Find(text, MarkdownHighlight.Spans(text)).Select(image => $"{text[image.Start..image.End]}→{image.Target}"));

        Check("an image is found with its address", Found("앞 ![사진](p.png) 뒤"), "![사진](p.png)→p.png");
        Check("an image without alt text", Found("![](a/b.jpg)"), "![](a/b.jpg)→a/b.jpg");
        Check("a title is not part of the address", Found("![사진](p.png \"제목\")"), "![사진](p.png \"제목\")→p.png");
        Check("angle brackets around the address are dropped", Found("![사진](<p.png>)"), "![사진](<p.png>)→p.png");
        Check("two images on a line come in order", Found("![a](1.png) 글 ![b](2.png)"), "![a](1.png)→1.png|![b](2.png)→2.png");
        Check("images on several lines", Found("![a](1.png)\r\n글\n- ![b](2.png)"), "![a](1.png)→1.png|![b](2.png)→2.png");
        Check("a link is not an image", Found("[글](p.png)"), "");
        Check("an image in inline code is not found", Found("`![사진](p.png)`"), "");
        Check("an image in a code block is not found", Found("```\n![사진](p.png)\n```"), "");
        Check("an image without an address is not found", Found("![사진]()"), "");
        Check("an address with a space is not found", Found("![사진](my photo.png)"), "");
        Check("an encoded space is kept for the path", Found("![사진](my%20photo.png)"), "![사진](my%20photo.png)→my%20photo.png");

        Check("png is an image file", MarkdownImages.IsImageFile(@"C:\n\사진.PNG"));
        Check("jpeg is an image file", MarkdownImages.IsImageFile("a.jpeg"));
        Check("svg is text, not an image file", !MarkdownImages.IsImageFile("a.svg"));
        Check("markdown is not an image file", !MarkdownImages.IsImageFile("a.md"));
        Check("no extension is not an image file", !MarkdownImages.IsImageFile("png"));

        string Resolved(string target, string? folder = @"C:\notes\sub", string? root = @"C:\notes") => MarkdownImages.FilePath(target, folder, root) ?? "(없음)";
        Check("a relative address is beside the document", Resolved("p.png"), @"C:\notes\sub\p.png");
        Check("a folder in the address", Resolved("img/p.png"), @"C:\notes\sub\img\p.png");
        Check("a parent folder in the address", Resolved("../p.png"), @"C:\notes\p.png");
        Check("an address from the root", Resolved("/img/p.png"), @"C:\notes\img\p.png");
        Check("an address from the root without a root", Resolved("/img/p.png", root: null), "(없음)");
        Check("an encoded space is decoded", Resolved("my%20photo.png"), @"C:\notes\sub\my photo.png");
        Check("a full path", Resolved("C:/pics/p.png"), @"C:\pics\p.png");
        Check("a full path works without a saved document", Resolved(@"C:\pics\p.png", folder: null, root: null), @"C:\pics\p.png");
        Check("a relative address needs a saved document", Resolved("p.png", folder: null, root: null), "(없음)");
        Check("a web address is not a file", Resolved("https://a.example/p.png"), "(없음)");
        Check("a data address is not a file", Resolved("data:image/png;base64,AAAA"), "(없음)");
        Check("a file that is not an image is not drawn", Resolved("a.md"), "(없음)");
        Check("svg is not drawn", Resolved("a.svg"), "(없음)");
        Check("a heading part is dropped", Resolved("p.png#x"), @"C:\notes\sub\p.png");

        Check("a small picture keeps its size", MarkdownImages.Fit(40, 30, 800, 600).ToString(), "(40, 30)");
        Check("a wide picture shrinks to the width", MarkdownImages.Fit(1600, 500, 800, 600).ToString(), "(800, 250)");
        Check("a tall picture shrinks to the height", MarkdownImages.Fit(400, 1600, 800, 600).ToString(), "(150, 600)");
        Check("the tighter side wins", MarkdownImages.Fit(2000, 2000, 800, 600).ToString(), "(600, 600)");
        Check("a sliver keeps at least one unit", MarkdownImages.Fit(4000, 2, 400, 600).ToString(), "(400, 1)");
        Check("no room draws nothing", MarkdownImages.Fit(100, 100, 0, 600).ToString(), "(0, 0)");
        Check("an empty picture draws nothing", MarkdownImages.Fit(0, 100, 800, 600).ToString(), "(0, 0)");

        // 이미지 파일을 연 문서는 그 아래의 글이 어떻게 되든 고친 것으로 치지 않는다. 저장이 그림을 빈 글로 덮어쓰지 않게 한다.
        var state = new DocumentState(new TextDocument());
        var document = new OpenDocument(state, new RecoveryStore(System.IO.Path.GetTempPath())) { Path = @"C:\notes\p.png", IsImage = true };
        state.Document.Text = "x";
        Check("an image document is never dirty", !document.IsDirty);
        document.IsImage = false;
        Check("the same text in a text document is dirty", document.IsDirty);

        Editor.Load("그대로");
        Editor.ReadOnly = true;
        Editor.Replace(0, 1, "바");
        Editor.SelectedText = "뀜";
        Check("a read-only buffer ignores commands that edit", Editor.Text, "그대로");
        Editor.ReadOnly = false;
        Editor.Replace(0, 1, "바");
        Check("the buffer edits again afterwards", Editor.Text, "바대로");
    }

    // 사이드바 아이콘: 폴더는 펼침에 따라, 파일은 이름이나 확장자로 고르고, 색은 모든 테마에 있는 색 이름이다.
    static void SidebarIcons()
    {
        string Glyph(string name, bool isDirectory = false, bool isExpanded = false) => FileIcons.For(name, isDirectory, isExpanded).Glyph;

        Check("a closed folder", Glyph("notes", isDirectory: true), FileIcons.Folder.Glyph);
        Check("an open folder", Glyph("notes", isDirectory: true, isExpanded: true), FileIcons.OpenFolder.Glyph);
        Check("a folder named like a file is still a folder", Glyph("a.md", isDirectory: true), FileIcons.Folder.Glyph);
        Check("markdown", Glyph("할일.md"), "\uF48A");
        Check("the extension ignores case", Glyph("README.MD"), "\uF48A");
        Check("an image", Glyph("사진.PNG"), "\uF1C5");
        Check("a name wins over the extension", Glyph("LICENSE.md"), "\uE60A");
        Check("a dot file by name", Glyph(".gitignore"), "\uE702");
        Check("an unknown extension", Glyph("data.xyz"), FileIcons.File.Glyph);
        Check("no extension", Glyph("Makefile"), FileIcons.File.Glyph);
        Check("a row carries its icon", new FileTreeItem(@"C:\n\a.md", "a.md", 1, false, false, false).Icon.Glyph, "\uF48A");
        Check("every icon color is a hue or a theme color", string.Join(",", FileIcons.All.Select(icon => icon.Color).Distinct().Where(color => !Theme.Hues.ContainsKey(color) && !Theme.Keys.Contains(color))), "");

        // 색 이름이 뜻으로 붙어 있어 테마마다 다르므로, 색상각으로 고른 색이 그 이름에 맞는지 본다.
        var themes = Theme.LoadFolder(SourceFile("spec/themes"));
        string Accent(string id, string hue) => themes.First(theme => theme.Id == id).Accent(Theme.Hues[hue]).ToString();
        string Hex(string id, string key) => themes.First(theme => theme.Id == id).Color(key).ToString();
        Check("Latte blue is its link, not its red heading1", Accent("catppuccin-latte", "blue"), Hex("catppuccin-latte", "link"));
        Check("Moon blue is its heading1", Accent("tokyonight-moon", "blue"), Hex("tokyonight-moon", "heading1"));
        Check("Moon yellow is its heading2", Accent("tokyonight-moon", "yellow"), Hex("tokyonight-moon", "heading2"));
        Check("Mocha green is its code color", Accent("catppuccin-mocha", "green"), Hex("catppuccin-mocha", "code"));
        Check("every theme finds a color for every hue", themes.All(theme => Theme.Hues.Values.All(hue => theme.Accent(hue) != System.Windows.Media.Colors.Magenta)));
    }

    // 색 테마(spec/themes)와 편집기의 마크다운 색 칠하기(spec/highlight)를 macOS 앱과 같은 파일로 확인한다.
    static void ThemesAndHighlightMatchSpec()
    {
        var themes = Theme.LoadFolder(SourceFile("spec/themes"));
        Check("every theme reads", themes.Count, Directory.GetFiles(SourceFile("spec/themes"), "*.json").Length);
        Check("the list starts with the default theme", themes[0].Id, Theme.DefaultId);
        Check("the system theme's pair exists", themes.Any(theme => theme.Id == Theme.SystemLight) && themes.Any(theme => theme.Id == Theme.SystemDark));
        foreach (var theme in themes)
        {
            Check($"{theme.Id}: has every color", theme.Palette.Keys.ToHashSet().SetEquals(Theme.Keys));
            Check($"{theme.Id}: every color reads", Theme.Keys.All(key => Theme.Parse(theme.Palette[key]) is not null));
        }

        using var cases = JsonDocument.Parse(File.ReadAllText(SourceFile("spec/highlight/markdown.json")));
        foreach (var item in cases.RootElement.EnumerateArray())
        {
            var text = item.GetProperty("text").GetString()!;
            var actual = MarkdownHighlight.Spans(text).Select(span => $"{char.ToLowerInvariant(span.Kind.ToString()[0])}{span.Kind.ToString()[1..]}:{text.Substring(span.Start, span.Length)}");
            Check($"highlight: {item.GetProperty("name").GetString()}", string.Join(" | ", actual), string.Join(" | ", item.GetProperty("expected").EnumerateArray().Select(expected => expected.GetString())));
        }
    }

    // 끝낼 때의 작업 상태를 저장하고 다시 읽는다. macOS 앱이 쓴 모양도 읽는다.
    static void SessionSavesAndRestores()
    {
        var folder = Path.Combine(Path.GetTempPath(), "mdpad-session-" + Guid.NewGuid());
        Directory.CreateDirectory(folder);
        var file = Path.Combine(folder, "session.json");
        Check("no session before the first quit", Session.Load(file) is null);

        var session = new Session
        {
            Documents = [new("/a.md", 3), new("/b.md", 0)],
            Current = 1,
            SidebarOpen = true,
            Zen = true,
            ZenFullscreen = true,
            Window = new(10, 20, 800, 600, false),
        };
        File.WriteAllText(file, session.ToJson());
        Check("a saved session reads back the same", Session.Load(file)!.ToJson(), session.ToJson());

        File.WriteAllText(file, "{\n  \"current\" : 0,\n  \"documents\" : [\n    {\n      \"caret\" : 6,\n      \"path\" : \"/가.md\"\n    }\n  ],\n  \"zen\" : false\n}");
        var mac = Session.Load(file)!;
        Check("the macOS app's session reads too", $"{mac.Documents[0].Path} {mac.Documents[0].Caret} {mac.Current} {mac.Window is null}", "/가.md 6 0 True");
        File.WriteAllText(file, "not json");
        Check("a broken file is no session", Session.Load(file) is null);
        Directory.Delete(folder, true);

        string Kept(string[] paths, int? current, string[] gone)
        {
            var (left, missing) = new Session { Documents = paths.Select(path => new SessionDocument(path, 0)).ToList(), Current = current }.Existing(path => !gone.Contains(path));
            return $"{string.Join(",", left.Documents.Select(document => document.Path))} current {left.Current?.ToString() ?? "none"} missing {missing}";
        }
        Check("files still there are all kept", Kept(["a", "b", "c"], 1, []), "a,b,c current 1 missing 0");
        Check("a removed file is skipped and the current one follows", Kept(["a", "b", "c"], 2, ["a"]), "b,c current 1 missing 1");
        Check("if the current one is gone the one before it is shown", Kept(["a", "b", "c"], 1, ["b"]), "a,c current 0 missing 1");
        Check("nothing left means no current", Kept(["a"], 0, ["a"]), " current none missing 1");
    }

    // 짝 글자는 macOS 앱과 같은 사례로 확인한다. 숨은 편집기에 글자를 실제로 넣고 Backspace를 누른다. \b는 Backspace다.
    static void AutoPairsMatchSpec()
    {
        var area = Hosted!.TextArea;
        using var cases = JsonDocument.Parse(File.ReadAllText(SourceFile("spec/typing/pairs.json")));
        foreach (var item in cases.RootElement.EnumerateArray())
        {
            var editor = MakeEditor(item.GetProperty("input").GetString()!);
            foreach (var c in item.GetProperty("typed").GetString()!)
            {
                if (c == '\b') System.Windows.Documents.EditingCommands.Backspace.Execute(null, area);
                else area.PerformTextInput(c.ToString());
            }
            Check($"pairs: {item.GetProperty("name").GetString()}", MarkedSelection(editor), item.GetProperty("expected").GetString()!);
        }

        using var functions = JsonDocument.Parse(File.ReadAllText(SourceFile("spec/functions/pairs.json")));
        foreach (var item in functions.RootElement.EnumerateArray())
        {
            var args = item.GetProperty("args");
            Check($"pairs: {item.GetProperty("name").GetString()}", AutoPairs.PendingClosers(args[0].GetString()!, args[1].GetString()!), item.GetProperty("expect").GetString()!);
        }
    }

    // 고른 글은 «»로, 커서는 |로 표시한 글.
    static string MarkedSelection(EditorBuffer editor) => editor.SelectionLength == 0
        ? Marked(editor, editor.CaretIndex)
        : editor.Text.Insert(editor.SelectionStart + editor.SelectionLength, "»").Insert(editor.SelectionStart, "«").Replace("\r\n", "\n");

    static void AutoPairsUndoAndRepeat()
    {
        var area = Hosted!.TextArea;

        var typed = MakeEditor("x |");
        foreach (var c in "(a") area.PerformTextInput(c.ToString());
        typed.Undo();
        Check("a pair undoes together with the text typed in it", typed.Text, "x ");

        var deleted = MakeEditor("x (|)");
        System.Windows.Documents.EditingCommands.Backspace.Execute(null, area);
        deleted.Undo();
        Check("deleting a pair undoes in one step", deleted.Text, "x ()");

        // 입력기는 조합을 마친 글자와 다음 글자를 한 번에 보내기도 한다.
        var composed = MakeEditor("(|)");
        area.PerformTextInput("한)");
        Check("a syllable sent with the closing bracket steps over it", Marked(composed, composed.CaretIndex), "(한)|");
        var opened = MakeEditor("|");
        area.PerformTextInput("가(");
        Check("a syllable sent with an opening bracket closes it", Marked(opened, opened.CaretIndex), "가(|)");
        var plain = MakeEditor("|");
        area.PerformTextInput("가a");
        Check("other text sent at once goes in as it is", Marked(plain, plain.CaretIndex), "가a|");

        var windows = MakeEditor("a\r\n(|)");
        area.PerformTextInput("\n");
        Check("Enter in a pair keeps the file's line endings", windows.Text, "a\r\n(\r\n\r\n)");

        // Vim의 .은 짝 글자가 붙인 닫는 글자까지 되풀이한다.
        var editor = MakeEditor("|\n");
        var vim = new VimMode(editor, new FakeHost());
        vim.Process('i');
        foreach (var c in "(a") area.PerformTextInput(c.ToString());
        vim.Process(VimMode.EscapeKey);
        Check("the closing bracket stays after leaving insert", Marked(editor, vim.Cursor), "(|a)\n");
        vim.Process('j');
        vim.Process('.');
        Check(". repeats the closing bracket too", Marked(editor, vim.Cursor), "(a)\n(|a)");
    }

    // zt zz zb는 커서 줄을 화면의 맨 위·가운데·맨 아래로 굴린다. 숨은 편집기의 실제 화면 위치로 확인한다.
    // 줄바꿈된 긴 문단을 여럿 건너뛰어도 커서가 화면 안에 남는다. 그려 보지 않은 줄은 한 줄 높이로 어림하므로,
    // 한 번 굴리고 끝내면 그 사이 문단이 그려지며 커서가 화면 아래로 밀린다.
    static void VimLongJumpKeepsCaretInView()
    {
        var paragraph = string.Join(" ", Enumerable.Repeat("긴 문단이 화면 폭을 넘어 여러 줄로 접힌다", 12));
        var editor = MakeEditor("|" + string.Join("\n", Enumerable.Range(1, 120).Select(n => n % 2 == 0 ? "" : $"{n} {paragraph}")));
        var vim = new VimMode(editor, new FakeHost());
        var view = Hosted!.TextArea.TextView;
        void Keys(string keys)
        {
            foreach (var c in keys) vim.Process(c);
            Dispatcher.CurrentDispatcher.Invoke(() => { }, DispatcherPriority.ApplicationIdle);
        }
        string InView()
        {
            var line = Hosted.Document.GetLineByOffset(vim.Cursor);
            var top = view.GetVisualPosition(new TextViewPosition(line.LineNumber, 1), ICSharpCode.AvalonEdit.Rendering.VisualYPosition.LineTop).Y - Hosted.VerticalOffset;
            var bottom = view.GetVisualPosition(new TextViewPosition(line.LineNumber, 1), ICSharpCode.AvalonEdit.Rendering.VisualYPosition.TextBottom).Y - Hosted.VerticalOffset;
            return top >= -1 && bottom <= Hosted.ViewportHeight + 1 ? "in view" : $"line {line.LineNumber} at {top:0}..{bottom:0} of {Hosted.ViewportHeight:0}";
        }

        Keys("40j");
        Check("a long j jump keeps the caret in view", InView(), "in view");
        Keys("40j");
        Check("another long jump too", InView(), "in view");
        Keys("40k");
        Check("a long jump up too", InView(), "in view");
        Keys("G");
        Check("G too", InView(), "in view");
        Keys("gg");
        Check("gg too", InView(), "in view");
    }

    static void VimScrollLine()
    {
        var editor = MakeEditor("|" + string.Join("\n", Enumerable.Range(1, 200).Select(n => $"  line {n}")));
        var vim = new VimMode(editor, new FakeHost());
        var view = Hosted!.TextArea.TextView;
        double Top(int line) => view.GetOrConstructVisualLine(Hosted.Document.GetLineByNumber(line)).VisualTop;
        double Bottom(int line) => Top(line) + view.GetOrConstructVisualLine(Hosted.Document.GetLineByNumber(line)).Height;
        bool Near(double a, double b) => Math.Abs(a - b) < 1;
        void Keys(string keys)
        {
            foreach (var c in keys) vim.Process(c);
            Dispatcher.CurrentDispatcher.Invoke(() => { }, DispatcherPriority.ApplicationIdle);
        }

        Keys("99G4l");
        var cursor = vim.Cursor;
        Keys("zt");
        Check("zt puts the cursor line at the top", Near(Hosted.VerticalOffset, Top(99)), $"{Hosted.VerticalOffset} {Top(99)}");
        Check("zt leaves the cursor where it is", vim.Cursor, cursor);
        Keys("zb");
        Check("zb puts the cursor line at the bottom", Near(Hosted.VerticalOffset + Hosted.ViewportHeight, Bottom(99)), $"{Hosted.VerticalOffset}");
        Keys("zz");
        Check("zz puts the cursor line in the middle", Near(Hosted.VerticalOffset + Hosted.ViewportHeight / 2, (Top(99) + Bottom(99)) / 2), $"{Hosted.VerticalOffset}");
        Check("zb and zz leave the cursor too", vim.Cursor, cursor);

        Keys("10zt");
        Check("a count goes to that line and keeps the column", Marked(editor, vim.Cursor).Split('\n')[9], "  line| 10");
        Check("a count puts that line at the top", Near(Hosted.VerticalOffset, Top(10)), $"{Hosted.VerticalOffset} {Top(10)}");
        Keys("z\r");
        Check("z Enter goes to the first letter of the line", Marked(editor, vim.Cursor).Split('\n')[9], "  |line 10");
        Keys("50G4lz.");
        Check("z. goes to the first letter in the middle", Marked(editor, vim.Cursor).Split('\n')[49], "  |line 50");
        Keys("4lz-");
        Check("z- goes to the first letter at the bottom", Marked(editor, vim.Cursor).Split('\n')[49], "  |line 50");
        Check("z- puts the line at the bottom", Near(Hosted.VerticalOffset + Hosted.ViewportHeight, Bottom(50)), $"{Hosted.VerticalOffset}");

        // AvalonEdit은 마지막 줄 아래로 굴려도 문서를 30px은 남기므로, 마지막 줄은 맨 위에서 그만큼 안쪽에 선다.
        Keys("Gzt");
        var fromTop = Top(200) - Hosted.VerticalOffset;
        Check("zt brings the last line up to the top too", fromTop >= 0 && fromTop <= 30, $"{fromTop}");
        Keys("ggzb");
        Check("zb on the first line stays at the top of the document", Hosted.VerticalOffset == 0, $"{Hosted.VerticalOffset}");
    }

    static void DocumentSwitching()
    {
        var editor = MakeEditor("# A\na\n\n# |B\nb\n");
        var first = editor.Current;
        var firstText = editor.Text;
        var second = new DocumentState(new TextDocument("second text"));
        var narrowEvents = 0;
        void CountNarrow() => narrowEvents++;
        editor.NarrowChanged += CountNarrow;

        // 실행 취소는 문서마다 따로다.
        editor.Replace(0, 0, "x");
        editor.Select(6, 0);
        editor.Switch(second);
        Check("the other document is shown", editor.Text, "second text");
        Check("the other document has its own undo", !editor.CanUndo);
        Check("the other document starts at its own caret", editor.SelectionStart == 0);
        Check("switching tells the title to update", narrowEvents == 1);
        editor.Replace(0, 0, "y");
        Check("editing the other document", editor.Text, "ysecond text");
        editor.Switch(first);
        Check("the first text is back", editor.Text, "x" + firstText);
        Check("the caret is back", editor.SelectionStart == 6);
        Check("undo is still there", editor.CanUndo);
        editor.Undo();
        Check("undo works on the right document", editor.Text, firstText);
        Check("the other document did not change", second.Document.Text, "ysecond text");
        editor.Switch(second);
        editor.Undo();
        Check("the other document keeps its own undo", editor.Text, "second text");

        // 접힘.
        editor.Switch(first);
        editor.Folds.Close(0);
        Check("folded before switching", Shown(editor), "# A...\n# B\nb\n".Replace("...\n", "...\n"));
        var shown = Shown(editor);
        editor.Switch(second);
        Check("folds do not leak into the other document", !editor.Folds.Closed.Any());
        editor.Switch(first);
        Check("folds come back", Shown(editor), shown);
        editor.Folds.OpenAll();

        // 구역만 보기.
        var spans = Outline.LineSpans(editor.Text);
        editor.Narrow(spans[3].Start, spans[4].End);
        var narrowed = editor.Text;
        Check("narrowed before switching", editor.IsNarrowed);
        editor.Select(2, 0);
        editor.Switch(second);
        Check("narrowing does not leak", !editor.IsNarrowed);
        Check("the other document is whole", editor.Text, "second text");
        Check("the base is back to the start", editor.Base == 0);
        editor.Switch(first);
        Check("narrowing comes back", editor.IsNarrowed);
        Check("the narrowed text comes back", editor.Text, narrowed);
        Check("the narrowed caret comes back", editor.SelectionStart == 2);
        editor.Widen();
        Check("widening still works", editor.Text, firstText);

        // 마크는 문서마다 따로다.
        var host = new FakeHost();
        var vim = new VimMode(editor, host);
        editor.Select(0, 0);
        vim.AfterDocumentSwitch();
        Feed(editor, vim, "ma");
        editor.Switch(second);
        vim.AfterDocumentSwitch();
        Feed(editor, vim, "`a");
        Check("marks belong to one document", vim.Message, "마크가 없습니다: a");

        // 문서를 넘나드는 Ctrl+O.
        editor.Switch(first);
        vim.AfterDocumentSwitch();
        vim.RecordJump();
        editor.Switch(second);
        vim.AfterDocumentSwitch();
        Feed(editor, vim, VimMode.CtrlO.ToString());
        Check("Ctrl+O goes back to the other document", host.SwitchedTo.LastOrDefault() == first);
        Check("Ctrl+O shows that document", editor.Current == first);
        Feed(editor, vim, VimMode.CtrlI.ToString());
        Check("Ctrl+I comes forward again", editor.Current == second);

        // 찾은 글자 표시는 문서를 넘어가도 남는다.
        editor.Highlight("text");
        editor.Switch(first);
        Check("the search stays highlighted in the next document", editor.Highlighted, "text");
        editor.Highlight(null);

        editor.NarrowChanged -= CountNarrow;
    }

    static void VimSearchWord()
    {
        V("|cat concat cat", "*", "cat concat |cat");
        V("c|at concat cat", "*", "cat concat |cat");
        V("cat concat |cat", "#", "|cat concat cat");
        V("cat concat c|at", "#", "|cat concat cat");
        V("|cat concat cat", "#", "cat concat |cat");
        V("|cat concat cat", "*n", "|cat concat cat");
        V("|cat concat cat", "*N", "|cat concat cat");
        V("|cat concat cat", "#n", "|cat concat cat");
        V("|글 글자 글", "*", "글 글자 |글");
        V("a| b", "*", "a| b");
        V("|only", "*", "|only");

        var (_, vim, _) = Run("|cat concat cat", "*");
        Check("the count is shown", vim.Message, "[2/2]");
        Feed(MakeEditor("|x"), vim, "");
        var (_, wrapped, _) = Run("|cat concat cat", "*n");
        Check("wrapping is told with the count", wrapped.Message, "[1/2] 끝까지 찾아서 처음으로 돌아왔습니다.");

        // 찾은 글자 표시: Esc와 :noh로 지우고, n으로 다시 켠다.
        var editor = MakeEditor("|one two one");
        var highlighted = new VimMode(editor, new FakeHost());
        highlighted.ExecuteCommandLine('/', "one");
        Check("a search highlights", editor.Highlighted, "one");
        Feed(editor, highlighted, E);
        Check("Esc clears the highlight", editor.Highlighted ?? "none", "none");
        Feed(editor, highlighted, "n");
        Check("n shows it again", editor.Highlighted, "one");
        highlighted.ExecuteCommandLine(':', "noh");
        Check(":noh clears the highlight", editor.Highlighted ?? "none", "none");
        Feed(editor, highlighted, "n");
        Check("n after :noh shows it again", editor.Highlighted, "one");
        Feed(editor, highlighted, "d");
        Feed(editor, highlighted, E);
        Check("Esc that only cancels a command keeps the highlight", editor.Highlighted, "one");
        Feed(editor, highlighted, "v");
        Feed(editor, highlighted, E);
        Check("Esc that only leaves Visual keeps the highlight", editor.Highlighted, "one");

        // / 를 입력하는 동안.
        var previewEditor = MakeEditor("|one two");
        var preview = new VimMode(previewEditor, new FakeHost());
        preview.PreviewSearch("two", forward: true);
        Check("typing a search highlights", previewEditor.Highlighted, "two");
        Check("typing a search does not move the cursor", preview.Cursor == 0);
        preview.RestoreSearch();
        Check("cancelling a search removes the preview", previewEditor.Highlighted ?? "none", "none");
        preview.ExecuteCommandLine('/', "one");
        preview.PreviewSearch("two", forward: true);
        preview.RestoreSearch();
        Check("cancelling a search restores the last one", previewEditor.Highlighted, "one");
        preview.PreviewSearch("", forward: true);
        Check("an empty preview shows the last search", previewEditor.Highlighted, "one");

        // 찾기 창에서 찾은 글을 n이 이어받는다.
        var usedEditor = MakeEditor("|a b a b");
        var used = new VimMode(usedEditor, new FakeHost());
        usedEditor.Highlight(null);
        used.UseSearch("b", show: false);
        Check("taking a search does not highlight by itself", usedEditor.Highlighted ?? "none", "none");
        Feed(usedEditor, used, "n");
        Check("n continues a search from the find box", Result(usedEditor, used), "a |b a b");
        used.UseSearch("a", show: true);
        Check("the search can be shown right away", usedEditor.Highlighted, "a");
        used.UseSearch("", show: false);
        Feed(usedEditor, used, "n");
        Check("an empty search is ignored", usedEditor.Highlighted, "a");
    }

    static void VimSubstitute()
    {
        string S(string input, string command, string keys = "")
        {
            var editor = MakeEditor(input);
            var vim = new VimMode(editor, new FakeHost());
            Feed(editor, vim, keys);
            vim.ExecuteCommandLine(':', command);
            return Result(editor, vim);
        }

        Check(":s changes the first on the line", S("a a\n|a a\na a", "s/a/b/"), "a a\n|b a\na a");
        Check(":s///g changes the whole line", S("a a\n|a a\na a", "s/a/b/g"), "a a\n|b b\na a");
        Check(":%s changes the first on each line", S("|a a\na a", "%s/a/b/"), "b a\n|b a");
        Check(":%s///g changes everything", S("|a a\na a", "%s/a/b/g"), "b b\n|b b");
        Check(":N,Ms changes those lines", S("|a\na\na\na", "2,3s/a/b/"), "a\nb\n|b\na");
        Check(":Ns changes that line", S("|a\na", "2s/a/b/"), "a\n|b");
        Check(":.,$s goes to the end", S("a\n|a\na", ".,$s/a/b/"), "a\nb\n|b");
        Check("reversed line numbers still work", S("|a\na\na", "3,2s/a/b/"), "a\nb\n|b");
        Check("the cursor goes to the last changed line", S("|a\nx\na\nx", "%s/a/b/"), "b\nx\n|b\nx");
        Check("only lines with a match count", S("|a\nx", "%s/a/b/"), "|b\nx");
        Check("another delimiter", S("|a/b", "s#a/b#c#"), "|c");
        Check("an escaped slash", S("|a/b", @"s/a\/b/c/"), "|c");
        Check("markdown symbols are literal", S("|**bold**", "s/**/__/g"), "|__bold__");
        Check("a dot is literal", S("|abc a.c", "s/a.c/x/"), "|abc x");
        Check("a line break in the replacement", S("|a b", @"s/ /\n/"), "a\n|b");
        Check("a tab in the replacement", S("|a b", @"s/ /\t/"), "|a\tb");
        Check("replacing with nothing", S("|a b", "s/ //"), "|ab");
        Check("the last delimiter can be left out", S("|a b", "s/a/x"), "|x b");
        Check("Visual lines", S("|a\na\na", "s/a/b/", "Vj"), "b\n|b\na");
        Check("Visual lines with the range typed", S("|a\na\na", "'<,'>s/a/b/", "Vj"), "b\n|b\na");
        Check("lowercase ignores case", S("|A a", "s/a/b/g"), "|b b");
        Check("uppercase is exact", S("|A a", "s/A/b/g"), "|b a");
        Check("the i flag ignores case", S("|A a", "s/A/b/gi"), "|b b");
        Check("the I flag is exact", S("|A a", "s/a/b/gI"), "|A b");
        Check("Hangul", S("|가나 가나", "s/가/다/g"), "|다나 다나");

        var editor = MakeEditor("|a a\na");
        var vim = new VimMode(editor, new FakeHost());
        vim.ExecuteCommandLine(':', "%s/a/b/g");
        Check("the count is reported", vim.Message, "3곳을 바꿨습니다.");
        Check("the highlight is gone after replacing", editor.Highlighted ?? "none", "none");
        Feed(editor, vim, "u");
        Check(":s is one undo", editor.Text, "a a\na");

        var missing = MakeEditor("|a");
        var notFound = new VimMode(missing, new FakeHost());
        notFound.ExecuteCommandLine(':', "s/x/y/");
        Check("nothing found is told", notFound.Message, "찾을 수 없습니다: x");
        Check("nothing found changes nothing", missing.Text, "a");
        Check("nothing found adds no undo step", !missing.CanUndo);

        var asking = MakeEditor("|a");
        var confirm = new VimMode(asking, new FakeHost());
        confirm.ExecuteCommandLine(':', "s/a/b/c");
        Check("the c flag points to the find box", confirm.Message.Contains("Ctrl+Alt+F"));
        Check("the c flag changes nothing", asking.Text, "a");

        var last = MakeEditor("|one two");
        var lastSearch = new VimMode(last, new FakeHost());
        lastSearch.ExecuteCommandLine('/', "two");
        lastSearch.ExecuteCommandLine(':', "s//2/");
        Check("an empty pattern uses the last search", last.Text, "one 2");

        var empty = MakeEditor("|a");
        var nothing = new VimMode(empty, new FakeHost());
        nothing.ExecuteCommandLine(':', "s//x/");
        Check("an empty pattern without a search is told", nothing.Message.Length > 0 && empty.Text == "a");

        var unknown = MakeEditor("|a");
        var other = new VimMode(unknown, new FakeHost());
        other.ExecuteCommandLine(':', "foo");
        Check("other commands are still unknown", other.Message, "지원하지 않는 명령입니다: foo");

        // 구역만 보기 중에는 보이는 곳만 바꾼다.
        var narrowed = MakeEditor("# A\nsame\n\n# |B\nsame\n\n# C\nsame");
        var spans = Outline.LineSpans(narrowed.Text);
        narrowed.Narrow(spans[3].Start, spans[4].End);
        var inRegion = new VimMode(narrowed, new FakeHost());
        inRegion.ExecuteCommandLine(':', "%s/same/new/");
        narrowed.Widen();
        Check("a narrowed :%s only changes the region", narrowed.Text, "# A\nsame\n\n# B\nnew\n\n# C\nsame");
    }

    static void VimMarksAndJumps()
    {
        var back = VimMode.CtrlO.ToString();
        var forward = VimMode.CtrlI.ToString();

        // 마크.
        V("a |b\nc d", "majl`a", "a |b\nc d");
        V("a |b\nc d", "maj'a", "|a b\nc d");
        V("  a |b\nc", "maj'a", "  |a b\nc");
        V("|a b c", "mb$d`b", "|c");
        V("|a\nb\nc\nd", "majjd'a", "|d");
        V("|a b c", "mb$y`bP", "a b| a b c");
        V("|ab\ncd", "jmaggOnew" + E + "`a", "new\nab\n|cd");
        V("|a b", "ma" + "dd`a", "|");

        var (_, missing, _) = Run("|a", "`z");
        Check("a missing mark is told", missing.Message, "마크가 없습니다: z");
        var (_, wrongName, _) = Run("|a", "m1");
        Check("marks are letters", wrongName.Message, "마크 이름은 a부터 z까지입니다.");
        var (_, set, _) = Run("|a", "mq");
        Check("setting a mark is told", set.Message, "마크 q");

        var visualEditor = MakeEditor("|a b c");
        var visual = new VimMode(visualEditor, new FakeHost());
        Feed(visualEditor, visual, "mbv$`b");
        Check("a mark works in Visual", visual.Cursor == 0 && visual.State == VimState.Visual);

        var reopened = MakeEditor("|a");
        var marks = new VimMode(reopened, new FakeHost());
        Feed(reopened, marks, "ma");
        reopened.Load("new text");
        marks.Reset();
        Feed(reopened, marks, "`a");
        Check("a new text has no old marks", marks.Message, "마크가 없습니다: a");

        // 마크 목록.
        var (markEditor, markVim, markHost) = Run("first\n|second", "mb" + "k" + "ma" + " sr");
        Check("the marks list opens", markHost.PickTitle, "마크");
        Check("the marks list has the lines", string.Join("/", markHost.PickItems.Select(item => item.Label)), "a  1: first/b  2: second");
        Feed(markEditor, markVim, "");
        markHost.PickAccept!(markHost.PickItems[1]);
        Check("picking a mark goes there", Result(markEditor, markVim), "first\n|second");
        var (_, noMarks, noMarksHost) = Run("|a", " sr");
        Check("an empty marks list is told", noMarks.Message.Length > 0 && noMarksHost.PickTitle is null);

        // 점프.
        V("|a\nb\nc\nd", "G" + back, "|a\nb\nc\nd");
        V("|a\nb\nc\nd", "G" + back + forward, "a\nb\nc\n|d");
        V("|a\nb\nc\nd", "Ggg" + back, "a\nb\nc\n|d");
        V("|a\nb\nc\nd", "Ggg" + back + forward, "|a\nb\nc\nd");
        V("|a\nb\nc\nd", "jj" + back, "a\nb\n|c\nd");
        V("|a b\n\nc", "}" + back, "|a b\n\nc");
        V("|a\nb", back, "|a\nb");
        V("|a\nb", forward, "|a\nb");
        V("|x a x", "*" + back, "|x a x");
        V("|a\nb\nc", "mcG`c" + back, "a\nb\n|c");

        var (_, noJump, _) = Run("|a", back);
        Check("nothing to go back to is told", noJump.Message, "더 갈 곳이 없습니다.");

        var searchEditor = MakeEditor("|a\nb\nc");
        var search = new VimMode(searchEditor, new FakeHost());
        search.ExecuteCommandLine('/', "c");
        Feed(searchEditor, search, back);
        Check("a search can be undone with Ctrl+O", Result(searchEditor, search), "|a\nb\nc");

        var lineEditor = MakeEditor("|a\nb\nc");
        var line = new VimMode(lineEditor, new FakeHost());
        line.ExecuteCommandLine(':', "3");
        Feed(lineEditor, line, back);
        Check("a line number can be undone with Ctrl+O", Result(lineEditor, line), "|a\nb\nc");

        var pickedEditor = MakeEditor("|a\nb\nc");
        var picked = new VimMode(pickedEditor, new FakeHost());
        picked.JumpTo(4);
        Check("jumping from a list moves the cursor", Result(pickedEditor, picked), "a\nb\n|c");
        Feed(pickedEditor, picked, back);
        Check("jumping from a list can be undone", Result(pickedEditor, picked), "|a\nb\nc");

        // 점프 목록.
        var (jumpEditor, jumpVim, jumpHost) = Run("|first\nsecond\nthird", "G" + " sJ");
        Check("the jumps list opens", jumpHost.PickTitle, "점프 기록");
        Check("the jumps list has the lines", jumpHost.PickItems.Count == 1 && jumpHost.PickItems[0].Label == "1: first");
        jumpHost.PickAccept!(jumpHost.PickItems[0]);
        Check("picking a jump goes there", Result(jumpEditor, jumpVim), "|first\nsecond\nthird");

        // Ctrl+O와 Ctrl+I는 Normal에서만 잡는다. Insert와 Visual에서는 파일 열기와 기울임이다.
        var keyEditor = MakeEditor("|a");
        var keys = new VimMode(keyEditor, new FakeHost());
        Check("Normal takes Ctrl+O", keys.OnKeyDown(System.Windows.Input.Key.O, System.Windows.Input.ModifierKeys.Control));
        Check("Normal takes Ctrl+I", keys.OnKeyDown(System.Windows.Input.Key.I, System.Windows.Input.ModifierKeys.Control));
        Check("Normal leaves Ctrl+Shift+O", !keys.OnKeyDown(System.Windows.Input.Key.O, System.Windows.Input.ModifierKeys.Control | System.Windows.Input.ModifierKeys.Shift));
        Check("Normal leaves Ctrl+F", !keys.OnKeyDown(System.Windows.Input.Key.F, System.Windows.Input.ModifierKeys.Control));
        // Ctrl+h j k l은 Normal에서 칸을 옮긴다. Ctrl+Shift+K는 링크 넣기라서 창에 넘긴다.
        foreach (var pane in new[] { System.Windows.Input.Key.H, System.Windows.Input.Key.J, System.Windows.Input.Key.K, System.Windows.Input.Key.L })
        {
            Check($"Normal takes Ctrl+{pane}", keys.OnKeyDown(pane, System.Windows.Input.ModifierKeys.Control));
        }
        Check("Normal leaves Ctrl+Shift+K", !keys.OnKeyDown(System.Windows.Input.Key.K, System.Windows.Input.ModifierKeys.Control | System.Windows.Input.ModifierKeys.Shift));
        Check("Normal leaves Ctrl+Alt+F", !keys.OnKeyDown(System.Windows.Input.Key.F, System.Windows.Input.ModifierKeys.Control | System.Windows.Input.ModifierKeys.Alt));
        Check("Normal leaves Ctrl+P", !keys.OnKeyDown(System.Windows.Input.Key.P, System.Windows.Input.ModifierKeys.Control));
        Feed(keyEditor, keys, "v");
        Check("Visual leaves Ctrl+O", !keys.OnKeyDown(System.Windows.Input.Key.O, System.Windows.Input.ModifierKeys.Control));
        Check("Visual leaves Ctrl+I", !keys.OnKeyDown(System.Windows.Input.Key.I, System.Windows.Input.ModifierKeys.Control));
        Check("Visual leaves Ctrl+L", !keys.OnKeyDown(System.Windows.Input.Key.L, System.Windows.Input.ModifierKeys.Control));
        Feed(keyEditor, keys, E + "i");
        Check("Insert leaves Ctrl+O", !keys.OnKeyDown(System.Windows.Input.Key.O, System.Windows.Input.ModifierKeys.Control));
        Check("Insert leaves Ctrl+I", !keys.OnKeyDown(System.Windows.Input.Key.I, System.Windows.Input.ModifierKeys.Control));
        Check("Insert leaves Ctrl+L", !keys.OnKeyDown(System.Windows.Input.Key.L, System.Windows.Input.ModifierKeys.Control));
        Check("Ctrl+W in Insert never reaches the window", keys.OnKeyDown(System.Windows.Input.Key.W, System.Windows.Input.ModifierKeys.Control));
    }

    static void VimLinks()
    {
        FakeHost Followed(string input, string keys, string? problem = null)
        {
            var host = new FakeHost { LinkProblem = problem };
            Run(input, keys, host);
            return host;
        }

        Check("Enter follows a link", string.Join(",", Followed("see [|x](a.md) end", "\r").FollowedLinks), "a.md");
        Check("Enter on the address follows too", string.Join(",", Followed("see [x](a|.md) end", "\r").FollowedLinks), "a.md");
        Check("gx follows a link", string.Join(",", Followed("[|x](a.md)", "gx").FollowedLinks), "a.md");
        Check("gf follows a link", string.Join(",", Followed("[|x](a.md)", "gf").FollowedLinks), "a.md");
        Check("Enter follows a bare address", string.Join(",", Followed("|https://a.example", "\r").FollowedLinks), "https://a.example");
        Check("Enter off a link does not follow", Followed("|see [x](a.md)", "\r").FollowedLinks.Count == 0);

        V("|a\nb", "\r", "a\n|b");
        V("|- a\n  b", "\r", "- a\n  |b");
        V("- [ ] a|", "\r", "- [x] |a");
        V("- [x] |a", "\r", "- [ ] |a");
        V("```\n- [ ] |a\n```\nb", "\r", "```\n- [ ] a\n|```\nb");

        var (_, off, _) = Run("|plain", "gx");
        Check("gx off a link is told", off.Message, "커서가 링크 위에 있어야 합니다.");

        var (_, problem, _) = Run("[|x](a.md)", "\r", new FakeHost { LinkProblem = "없습니다" });
        Check("a link that cannot be followed is told", problem.Message, "없습니다");

        // 따라간 곳에서 Ctrl+O로 돌아온다.
        var editor = MakeEditor("[|x](a.md)\nb");
        var vim = new VimMode(editor, new FakeHost());
        Feed(editor, vim, "\r");
        vim.JumpTo(11, record: false);
        Feed(editor, vim, VimMode.CtrlO.ToString());
        Check("Ctrl+O comes back from a link", Result(editor, vim), "[|x](a.md)\nb");
    }

    static List<string> KeySearchResults(string query, bool vim = false)
    {
        var picker = new PickerModel();
        picker.SetItems(KeyGuide.Items(vim, KeyPlace.Editor));
        picker.SetQuery(query);
        return picker.Results.Select(item => item.Label).ToList();
    }

    static void KeySearchList()
    {
        // 사용자가 자기 말로 입력해도 찾는다. 앱의 말은 "제목", "구역", "단계"이고 사용자의 말은 "헤딩", "섹션", "위계"다.
        void Finds(string query, params string[] expected)
        {
            var top = KeySearchResults(query).Take(expected.Length).ToList();
            Check($"searching {query}", string.Join(",", top.Order()), string.Join(",", expected.Order()));
        }

        Finds("헤딩 추가", "아래에 같은 종류 추가", "위에 같은 종류 추가", "하위 제목·항목 추가", "구역 끝에 제목 추가");
        Finds("목록 추가", "아래에 같은 종류 추가", "위에 같은 종류 추가", "하위 제목·항목 추가");
        Finds("섹션 이동", "구역·항목 위로 옮기기", "구역·항목 아래로 옮기기");
        Finds("위계", "단계 올리기", "단계 내리기", "하위까지 단계 올리기", "하위까지 단계 내리기");
        Finds("헤딩으로", "제목으로 바꾸기");
        Finds("파일 탐색기", "파일 사이드바");
        Finds("글자 크기", "글자 크게", "글자 작게", "기본 글자 크기");
        Finds("폴드", "이 구역 접기·펴기", "문서 전체 접기·펴기");
        Finds("저장", "저장");
        Finds("ㅈㅈ", "저장");
        Finds("찾아 바꾸기", "찾아 바꾸기");
        Finds("도움말", "단축키 찾기");

        // 영어 이름과 키 자체로도 찾는다.
        Finds("bold", "굵게");
        Finds("ctrl+shift+k", "링크 넣기");
        Finds("ctrl+alt+f", "찾아 바꾸기");
        Finds("ctrl+shift+h", "제목으로 바꾸기");
        Finds("alt+up", "구역·항목 위로 옮기기");
        Finds("alt+shift+left", "하위까지 단계 올리기");
        Finds("f11", "전체 화면 집중 모드");
        Check("vim keys are found in vim mode", KeySearchResults("gx", vim: true).FirstOrDefault() ?? "", "커서 위의 링크 따라가기");
        Check("a leader key is found in vim mode", KeySearchResults("space s k", vim: true).Contains("구역 위로 옮기기"));
        Check("vim keys are not found without vim mode", !KeySearchResults("zM").Contains("맨 위 제목만 보기"));

        // Vim을 쓰지 않으면 지금 누를 수 없는 키를 보여 주지 않는다.
        var plain = KeyGuide.Items(false, KeyPlace.Editor);
        var withVim = KeyGuide.Items(true, KeyPlace.Editor);
        string KeysOf(List<PickerItem> items, string label) => items.First(item => item.Label == label).Detail;

        Check("vim-only rows are hidden without vim mode", plain.All(item => item.Label != "왼쪽으로"));
        Check("vim-only rows are shown in vim mode", withVim.Any(item => item.Label == "왼쪽으로"));
        Check("no editor row offers a vim key without vim mode", plain.Where(item => ((KeyEntry)item.Value!).Place == KeyPlace.Editor).All(item => !item.Detail.Contains("Space") && !item.Detail.Contains(':')));
        Check("plain keys", KeysOf(plain, "제목으로 바꾸기"), "Ctrl+Shift+H");
        Check("vim keys come first", KeysOf(withVim, "제목으로 바꾸기"), "Space h · Space * · Ctrl+Shift+H");
        Check("a keyless command says so", KeysOf(plain, "최근 파일"), "키 없음");
        Check("a keyless command shows its vim key", KeysOf(withVim, "최근 파일"), "Space f r");
        Check("a following key is told", KeysOf(withVim, "감싸기"), "ys + 범위 + 글자");

        // Vim 모드에서 뜻이 달라지는 키는 그대로 적지 않는다.
        Check("Ctrl+W closes a document without vim mode", KeysOf(plain, "문서 닫기"), "Ctrl+W");
        Check("Ctrl+W is not offered in vim mode", !KeysOf(withVim, "문서 닫기").Contains("Ctrl+W"));
        Check("Ctrl+I is italic without vim mode", KeysOf(plain, "기울임"), "Ctrl+I");
        Check("Ctrl+I in vim mode says where", KeysOf(withVim, "기울임"), "입력·선택 모드의 Ctrl+I");
        Check("Ctrl+O opens a file without vim mode", KeysOf(plain, "파일 열기"), "Ctrl+O");
        Check("Ctrl+O in vim mode says where", KeysOf(withVim, "파일 열기"), ":e 경로 · 입력·선택 모드의 Ctrl+O");
        Check("Ctrl+O in vim mode is also the jump", KeysOf(withVim, "점프 뒤로"), "Ctrl+O");

        // 지금 있는 곳의 키가 먼저 나온다.
        Check("in the sidebar its keys come first", KeyGuide.Items(false, KeyPlace.Sidebar)[0].Label.StartsWith("사이드바:"));
        Check("in the find bar its keys come first", KeyGuide.Items(false, KeyPlace.FindBar)[0].Label.StartsWith("찾기 막대:"));
        Check("in a picker its keys come first", KeyGuide.Items(false, KeyPlace.Picker)[0].Label.StartsWith("찾기 창:"));
        Check("in the editor the file keys come first", plain[0].Label, "새 문서");

        // 표 전체가 잘리지 않고 보인다.
        var everything = new PickerModel();
        everything.SetItems(withVim);
        Check("the whole table fits in the list", everything.Results.Count == everything.MatchCount, $"{everything.Results.Count}/{everything.MatchCount}");

        // 찾을 때만 보는 말은 화면에 나오지 않는다.
        var heading = plain.First(item => item.Label == "제목으로 바꾸기");
        Check("search words stay out of the row", !heading.Label.Contains("헤딩") && !heading.Detail.Contains("헤딩"));
        Check("a picker item without search words reads as before", new PickerItem("a", "b", null).SearchText, "a b");
        Check("a picker item without detail reads as before", new PickerItem("a", "", null).SearchText, "a");

        var labels = KeyGuide.Entries.Select(entry => entry.Action).ToList();
        Check("no row is listed twice", string.Join(",", labels.GroupBy(label => label).Where(same => same.Count() > 1).Select(same => same.Key)), "");
        Check("every editor row can be pressed or run", KeyGuide.Entries.Where(entry => entry.Place == KeyPlace.Editor).All(entry => entry.Command is not null || entry.VimKeys.Length > 0));
        Check("every other row has a key", KeyGuide.Entries.Where(entry => entry.Place != KeyPlace.Editor).All(entry => entry.AlwaysKeys.Length > 0));
    }

    // 창에 묶은 키를 표에 빠뜨리지 않았는지, 표에 적은 키가 정말 창에 묶여 있는지 본다.
    static void KeyGuideMatchesTheWindow()
    {
        var xaml = File.ReadAllText(SourceFile("MainWindow.xaml"));
        var bound = System.Text.RegularExpressions.Regex.Matches(xaml, "Gesture=\"([^\"]+)\"")
            .Select(match => match.Groups[1].Value
                .Replace("OemPlus", "+").Replace("Add", "+").Replace("OemMinus", "-").Replace("Subtract", "-").Replace("OemComma", ",")
                .Replace("NumPad0", "0").Replace("D0", "0")
                .Replace("Left", "←").Replace("Right", "→").Replace("Up", "↑").Replace("Down", "↓")
                .Replace("Ctrl+Shift++", "Ctrl++"))
            .ToHashSet();
        Check("the window binds keys", bound.Count > 30, bound.Count.ToString());

        var listed = KeyGuide.Entries.Where(entry => entry.Place != KeyPlace.FindBar && entry.Place != KeyPlace.Picker).SelectMany(entry => entry.AlwaysKeys).ToHashSet();
        Check("every key bound in the window is in the table", string.Join(" ", bound.Except(listed)), "");

        // 창에 묶지 않아도 편집기나 WPF가 처리하는 키, Editor_PreviewKeyDown이 처리하는 키는 뺀다.
        string[] builtIn = ["Ctrl+N", "Ctrl+O", "Ctrl+S", "Alt+F4", "Ctrl+W", "Ctrl+Z", "Ctrl+Y", "Ctrl+X", "Ctrl+C", "Ctrl+V", "Ctrl+A", "Tab", "Shift+Tab"];
        var editorKeys = KeyGuide.Entries.Where(entry => entry.Place == KeyPlace.Editor).SelectMany(entry => entry.AlwaysKeys);
        Check("every key in the table is bound in the window", string.Join(" ", editorKeys.Except(bound).Except(builtIn)), "");
    }

    static string SourceFile(string name, [System.Runtime.CompilerServices.CallerFilePath] string thisFile = "") =>
        Path.GetFullPath(Path.Combine(Path.GetDirectoryName(thisFile)!, "..", "..", name));

    // 표에 없는 키는 안내에 나오지 않으므로, 동작하는 키와 표의 키가 같은지 양쪽으로 본다.
    static void KeyGuideMatchesVim()
    {
        const string doc = "# 제목\n본|문 \"따옴표\" (괄호)\n\n## 아래\n끝\n";
        foreach (var group in new[] { "Space", "Space m", "Space s", "Space f", "Space b", "Space l", "Space t", "Space u", "Space q", "Space o", "Space n", "g", "z", "[", "]", "Z", "Ctrl+W" })
        {
            var prefix = KeyGuide.Chars(group)!;
            var listed = KeyGuide.Next(group)
                .SelectMany(hint => hint.Keys.Split(' '))
                .Select(key => KeyGuide.Chars(key) ?? key)
                .ToHashSet();

            // 글자 키에 더해 Enter도 본다(z Enter).
            var works = new HashSet<string>();
            foreach (var c in Enumerable.Range(' ', '~' - ' ' + 1).Select(i => (char)i).Append('\r'))
            {
                var (_, vim, _) = Run(doc, prefix + c);
                if (!vim.Message.StartsWith("없는 명령입니다")) works.Add(c.ToString());
            }

            // Space m 뒤의 m은 같은 자리에 머물 뿐이므로 안내하지 않는다.
            if (group == "Space m") works.Remove("m");
            Check($"{group} lists every key that works", string.Join(" ", works.Except(listed)), "");
            Check($"{group} lists only keys that work", string.Join(" ", listed.Except(works)), "");
        }

        // 표에 적은 키는 모두 동작한다.
        foreach (var entry in KeyGuide.Entries)
        {
            foreach (var keys in entry.VimKeys)
            {
                if (keys.StartsWith(':'))
                {
                    var command = new VimMode(MakeEditor(doc), new FakeHost());
                    command.ExecuteCommandLine(':', keys[1..].Replace("숫자", "1"));
                    Check($"the table's {keys} works", !command.Message.StartsWith("지원하지 않는 명령입니다"), command.Message);
                    continue;
                }

                var chars = KeyGuide.Chars(keys);
                Check($"the table's {keys} can be pressed", chars is not null);
                if (chars is null) continue;

                // 그 자리에서 실행하지 않는 키는 쓰는 자리에서 눌러 본다.
                var before = entry.Runs ? "" : entry.Action.StartsWith("범위:") ? "d" : "v";
                var (_, vim, _) = Run(doc, before + chars);
                Check($"the table's {keys} works", !vim.Message.StartsWith("없는 명령입니다"), vim.Message);
            }
        }

        foreach (var (keys, unknown) in new[] { ("gq", "g q"), ("zq", "z q"), ("]q", "] q"), ("[q", "[ q"), ("Zq", "Z q"), (VimMode.CtrlW + "x", "Ctrl+W x"), (" qx", "SPC q x"), (" sq", "SPC s q"), (" oq", "SPC o q"), (" nx", "SPC n x") })
        {
            var (_, vim, _) = Run(doc, keys);
            Check($"an unknown {unknown} is told", vim.Message, $"없는 명령입니다: {unknown}");
        }

        // 단축키 찾기를 여는 키.
        foreach (var keys in new[] { " ?", " :", " m?", "v ?" })
        {
            var (_, _, host) = Run(doc, keys);
            Check($"{Show(keys)} opens the key search", string.Join(",", host.Commands), "KeySearch");
        }
        foreach (var command in new[] { "h", "help" })
        {
            var host = new FakeHost();
            new VimMode(MakeEditor(doc), host).ExecuteCommandLine(':', command);
            Check($":{command} opens the key search", string.Join(",", host.Commands), "KeySearch");
        }

        var sidebarHost = new FakeSidebarHost();
        var sidebar = new FileSidebar(sidebarHost);
        sidebar.Process('?');
        Check("? opens the key search in the sidebar", sidebarHost.KeySearches == 1);
        sidebar.Process(' ');
        sidebar.Process('?');
        Check("Space ? opens the key search in the sidebar", sidebarHost.KeySearches == 2);

        Check("keys become what vim takes", KeyGuide.Chars("Space s k"), " sk");
        Check("a run of keys", KeyGuide.Chars("gg"), "gg");
        Check("a named key after a prefix", KeyGuide.Chars("] Space"), "] ");
        Check("a control key after which a key follows", KeyGuide.Chars("Ctrl+W h"), VimMode.CtrlW + "h");
        Check("a key vim cannot take", KeyGuide.Chars("Alt+Shift+H") is null);
        Check(":w goes to the command line whole", KeyGuide.CommandLineText(":q!"), "q!");
        Check(":e leaves the path to write", KeyGuide.CommandLineText(":e 경로"), "e ");
        Check(":s leaves the words to write", KeyGuide.CommandLineText(":s/옛/새/"), "s/");
        Check(":%s leaves the words to write", KeyGuide.CommandLineText(":%s/옛/새/g"), "%s/");
        Check(":숫자 leaves the number to write", KeyGuide.CommandLineText(":숫자"), "");
    }

    static void KeyHints()
    {
        void Waiting(string keys, string? expected)
        {
            var (_, vim, _) = Run("# a\n|b \"c\"\n", keys);
            Check($"after {Show(keys)} it waits for", vim.WaitingFor ?? "(nothing)", expected ?? "(nothing)");
            if (expected is null) return;

            // 기다리는 동안 하는 말이 있다.
            Check($"after {Show(keys)} it says something", KeyGuide.Title(expected) != expected, KeyGuide.Title(expected));
        }

        Waiting("", null);
        Waiting(" ", "Space");
        Waiting(" m", "Space m");
        Waiting(" s", "Space s");
        Waiting(" ms", "Space s");
        Waiting(" f", "Space f");
        Waiting(" b", "Space b");
        Waiting(" l", "Space l");
        Waiting(" t", "Space t");
        Waiting(" u", "Space u");
        Waiting(" q", "Space q");
        Waiting(" o", "Space o");
        Waiting("g", "g");
        Waiting("z", "z");
        Waiting("Z", "Z");
        Waiting("[", "[");
        Waiting("]", "]");
        Waiting(VimMode.CtrlW.ToString(), "Ctrl+W");
        Waiting("d", "d");
        Waiting("c", "c");
        Waiting("y", "y");
        Waiting(">", ">");
        Waiting("<", "<");
        Waiting("ys", "ys");
        Waiting("di", "i");
        Waiting("da", "a");
        Waiting("vi", "i");
        Waiting("ysi", "i");
        Waiting("f", "f");
        Waiting("F", "F");
        Waiting("t", "t");
        Waiting("T", "T");
        Waiting("r", "r");
        Waiting("m", "m");
        Waiting("'", "'");
        Waiting("`", "`");
        Waiting("ds", "ds");
        Waiting("cs", "cs");
        Waiting("cs\"", "cs 새 글자");
        Waiting("ysiw", "ys 글자");
        Waiting("vS", "ys 글자");
        Waiting("v ", "Space");

        // 끝난 명령과 취소한 명령은 기다리지 않는다.
        Waiting(" ff", null);
        Waiting(" " + E, null);
        Waiting(" s" + E, null);
        Waiting("dd", null);
        Waiting("d" + E, null);
        Waiting("3", null);
        Waiting("i", null);
        Waiting(" x", null);

        string Label(List<KeyHint> hints, string keys) => hints.FirstOrDefault(hint => hint.Keys == keys)?.Label ?? "(없음)";

        var leader = KeyGuide.Next("Space");
        Check("Space lists a command", Label(leader, "e"), "파일 사이드바");
        Check("Space puts keys for the same command together", Label(leader, "Space ."), "파일 찾기");
        Check("Space lists the heading key", Label(leader, "h *"), "제목으로 바꾸기");
        Check("Space tells how to find keys", Label(leader, "? :"), "단축키 찾기");
        Check("Space marks a group", Label(leader, "s"), "구역·찾기…");
        var firstGroup = leader.FindIndex(hint => hint.Label.EndsWith('…'));
        Check("Space lists commands before groups", firstGroup > 0 && leader.Skip(firstGroup).All(hint => hint.Label.EndsWith('…')));

        var viaM = KeyGuide.Next("Space m");
        Check("Space m . is the headings", Label(viaM, "."), "제목으로 이동");
        Check("Space does not list p", Label(leader, "p"), "(없음)");
        Check("Space m keeps the other keys", Label(viaM, "h *"), "제목으로 바꾸기");
        Check("Space m does not list m again", Label(viaM, "m"), "(없음)");
        Check("Space . is the file search", leader.Any(hint => hint.Keys.Split(' ').Contains(".") && hint.Label == "파일 찾기"));

        var section = KeyGuide.Next("Space s");
        Check("Space s lists moving up", Label(section, "k"), "구역 위로 옮기기");
        Check("Space s lists the marks", Label(section, "r"), "마크 목록");

        var folds = KeyGuide.Next("z");
        Check("z lists folding", Label(folds, "a"), "이 구역 접기·펴기");
        Check("z puts zc and zC together", Label(folds, "c C"), "구역 접기");

        var delete = KeyGuide.Next("d");
        Check("d lists the whole line", Label(delete, "d"), "줄 지우기");
        Check("d lists the surround", Label(delete, "s"), "둘레 글자 지우기");
        Check("d lists a motion", Label(delete, "w"), "다음 단어로");
        Check("d lists gg whole", Label(delete, "gg"), "문서 맨 위로");
        Check("d leads to the text objects", Label(delete, "i"), "안쪽 범위…");
        Check("y lists the whole line", Label(KeyGuide.Next("y"), "y"), "줄 복사");
        Check("y leads to the surround", Label(KeyGuide.Next("y"), "s"), "감싸기");
        Check("ys lists the whole line", Label(KeyGuide.Next("ys"), "s"), "줄 전체 감싸기");
        Check("ys lists a motion", Label(KeyGuide.Next("ys"), "w"), "다음 단어로");

        var inner = KeyGuide.Next("i");
        Check("i lists a word", Label(inner, "w"), "단어");
        Check("i lists a section", Label(inner, "R"), "제목이 감싼 구역");
        Check("i puts the parentheses together", Label(inner, "( ) b"), "괄호");

        Check("a letter to press has no list", KeyGuide.Next("f").Count == 0);
        Check("a letter to press says so", KeyGuide.Title("f"), "찾아갈 글자를 누르세요");
        Check("the surround letters are listed", KeyGuide.Next("ys 글자").Count > 0);
        Check("a group title names the keys", KeyGuide.Title("Space s"), "Space s  구역·찾기");
    }

    static void VimHostCommands()
    {
        void Command(string keys, HostCommand expected)
        {
            var (_, _, host) = Run("|a", keys);
            Check($"{Show(keys)} runs {expected}", string.Join(",", host.Commands), expected.ToString());
        }

        Command("  ", HostCommand.FindFile);
        Command(" .", HostCommand.FindFile);
        Command(" ff", HostCommand.FindFile);
        Command(" fr", HostCommand.RecentFiles);
        Command(" fS", HostCommand.SaveAs);
        Command(" m.", HostCommand.Headings);
        Command(" si", HostCommand.Headings);
        Command(" msi", HostCommand.Headings);
        Command(" ss", HostCommand.SearchLines);
        Command(" sb", HostCommand.SearchLines);
        Command(" /", HostCommand.SearchFolder);
        Command(" sp", HostCommand.SearchFolder);
        Command(" sR", HostCommand.FindReplace);
        Command(" ,", HostCommand.Documents);
        Command(" bb", HostCommand.Documents);
        Command(" `", HostCommand.OtherDocument);
        Command(" bn", HostCommand.NextDocument);
        Command(" b]", HostCommand.NextDocument);
        Command(" bp", HostCommand.PreviousDocument);
        Command(" b[", HostCommand.PreviousDocument);
        Command("]b", HostCommand.NextDocument);
        Command("[b", HostCommand.PreviousDocument);
        Command("L", HostCommand.NextDocument);
        Command("H", HostCommand.PreviousDocument);
        Command(" bd", HostCommand.CloseDocument);
        Command(" bk", HostCommand.CloseDocument);
        Command(" bO", HostCommand.CloseOtherDocuments);
        Command(" bK", HostCommand.CloseAllDocuments);
        Command(" no", HostCommand.OpenNotesFolder);
        Command(" nd", HostCommand.OpenTodayNote);
        Command(" nn", HostCommand.NewNote);
        Command(" nt", HostCommand.InsertTemplate);
        Command(" mnt", HostCommand.InsertTemplate);
        Command(" ne", HostCommand.ExtractNote);
        Command(" nb", HostCommand.Backlinks);
        Command(" nq", HostCommand.OpenCheckboxes);
        Command(" nr", HostCommand.AddReadingNote);
        Command(" nR", HostCommand.PickReadingNote);
        Command(" ns", HostCommand.FindSetting);
        Command(" nv", HostCommand.SaveVersion);
        Command(" nV", HostCommand.CompareVersion);
        Command(" ng", HostCommand.ToggleRules);
        Command(" bN", HostCommand.NewDocument);
        Command(" ll", HostCommand.InsertLink);
        Command(" mll", HostCommand.InsertLink);
        Command(" tz", HostCommand.ToggleZen);
        Command(" uz", HostCommand.ToggleZen);
        Command(" tZ", HostCommand.ToggleZenFullscreen);
        Command(" tl", HostCommand.ToggleLineNumbers);
        Command(" tr", HostCommand.ToggleRelativeLineNumbers);
        Command(" th", HostCommand.ToggleHeadingSize);
        Command(" tm", HostCommand.ToggleHideMarkup);
        Command(" ti", HostCommand.ToggleImages);
        Command(" qq", HostCommand.Quit);

        // SPC p는 Doom Emacs의 프로젝트 명령 자리라 비워 둔다.
        var (_, noPreview, notToggled) = Run("|a", " p");
        Check("SPC p is left empty", noPreview.Message, "없는 명령입니다: SPC p");
        Check("SPC p runs nothing", notToggled.Commands.Count, 0);

        // Doom Emacs에서 SPC .과 SPC m .은 다른 명령이다. 앞선 키가 남지 않는다.
        var (_, _, sequence) = Run("|a", " m. .");
        Check("SPC m . does not change SPC .", string.Join(",", sequence.Commands), "Headings,FindFile");
        var (_, _, afterPrefix) = Run("|a", " mff .");
        Check("SPC m f f does not change SPC .", string.Join(",", afterPrefix.Commands), "FindFile,FindFile");

        var (_, _, saved) = Run("|a", " fs");
        Check("SPC f s saves", saved.Saves == 1);
        var (_, wrong, _) = Run("|a", " fq");
        Check("an unknown key is told", wrong.Message, "없는 명령입니다: SPC f q");
        var (_, wrongDocument, _) = Run("|a", " bq");
        Check("an unknown document key is told", wrongDocument.Message, "없는 명령입니다: SPC b q");

        FakeHost Ex(string command, FakeHost? host = null)
        {
            var fake = host ?? new FakeHost();
            new VimMode(MakeEditor("|a"), fake).ExecuteCommandLine(':', command);
            return fake;
        }

        Check(":wa saves all", Ex("wa").SaveAlls == 1);
        Check(":qa closes all without discarding", string.Join(",", Ex("qa").CloseAlls), "False");
        Check(":qa! closes all discarding", string.Join(",", Ex("qa!").CloseAlls), "True");
        Check(":wqa saves and closes", Ex("wqa") is { SaveAlls: 1, CloseAlls.Count: 1 });
        Check(":wqa stays open if a save was cancelled", Ex("wqa", new FakeHost { SaveAllResult = false }).CloseAlls.Count == 0);
        Check(":bn", string.Join(",", Ex("bn").Commands), "NextDocument");
        Check(":bp", string.Join(",", Ex("bp").Commands), "PreviousDocument");
        Check(":bd", string.Join(",", Ex("bd").Commands), "CloseDocument");
        Check(":bd!", string.Join(",", Ex("bd!").Commands), "DiscardDocument");
        Check(":ls", string.Join(",", Ex("ls").Commands), "Documents");
        Check(":enew", string.Join(",", Ex("enew").Commands), "NewDocument");
        Check(":e opens a path", string.Join(",", Ex("e notes/a b.md").OpenedPaths), "notes/a b.md");
        Check(":edit opens a path", string.Join(",", Ex("edit a.md").OpenedPaths), "a.md");

        var refusing = new VimMode(MakeEditor("|a"), new FakeHost { CloseAllProblem = "저장하세요" });
        refusing.ExecuteCommandLine(':', "qa");
        Check(":qa says why it stayed", refusing.Message, "저장하세요");

        // 문서를 바꾸면 하던 명령과 Visual이 끝나고, 그 문서의 커서로 간다.
        var editor = MakeEditor("|abc");
        var vim = new VimMode(editor, new FakeHost());
        Feed(editor, vim, "v");
        var other = new DocumentState(new TextDocument("xyz")) { Caret = 2 };
        var first = editor.Current;
        editor.Switch(other);
        vim.AfterDocumentSwitch();
        Check("a document switch ends Visual", vim.State == VimState.Normal);
        Check("a document switch uses that document's caret", vim.Cursor == 2);
        editor.Switch(first);
        vim.AfterDocumentSwitch();

        var checkbox = "- [ ] a\n- b";
        Check("a checkbox line is seen", Outline.IsCheckboxLine(checkbox, 0));
        Check("a plain item is not a checkbox", !Outline.IsCheckboxLine(checkbox, 1));
        Check("a checkbox in a code block is not one", !Outline.IsCheckboxLine("```\n- [ ] a\n```", 1));
    }

    static void ExtractingNotes()
    {
        // 글의 |가 있는 구역을 뺀다. 결과는 "남은 글 / 새 노트"다.
        void X(string name, string input, string note, string left, string made, string? title = null)
        {
            var at = input.IndexOf('|');
            var text = input.Remove(at, 1);
            var section = NoteLinks.SectionAt(text, at)!;
            var newline = text.Contains("\r\n") ? "\r\n" : "\n";
            var result = NoteLinks.Extract(text, section, @"C:\n\a\src.md", @"C:\n\" + note, title ?? section.Title, newline);
            Check($"extract: {name}: what is left", text.Remove(result.Start, result.Length).Insert(result.Start, result.Replacement), left);
            Check($"extract: {name}: the new note", result.NoteText, made);
        }

        X("a section with its subsections moves up to level 1",
            "# A\n\n## B\n\nb|ody\n\n### C\nc\n\n## D\nd\n", "a\\B.md",
            "# A\n\n[B](B.md)\n\n## D\nd\n",
            "# B\n\n> 나온 곳: [src](src.md)\n\nbody\n\n## C\nc\n");
        X("the link is kept apart from the text around it",
            "intro\n## B|\nbody\n## C\n", "a\\B.md",
            "intro\n\n[B](B.md)\n\n## C\n",
            "# B\n\n> 나온 곳: [src](src.md)\n\nbody\n");
        X("a heading alone, and the end of a file without a newline",
            "x\n\n## B|", "a\\B.md", "x\n\n[B](B.md)", "# B\n\n> 나온 곳: [src](src.md)\n");
        X("CRLF stays CRLF",
            "# A\r\n\r\n## B|\r\nb\r\n", "a\\B.md",
            "# A\r\n\r\n[B](B.md)\r\n",
            "# B\r\n\r\n> 나온 곳: [src](src.md)\r\n\r\nb\r\n");
        X("relative links still lead to the same files from another folder",
            "## B|\n[x](x.md#t) ![i](../img/p%20q.png) [w](https://e.com/a) [m](mailto:a@b.c) [r](/r.md) `[c](c.md)`\n", "a\\q\\B.md",
            "[B](q/B.md)\n",
            "# B\n\n> 나온 곳: [src](../src.md)\n\n[x](../x.md#t) ![i](../../img/p%20q.png) [w](https://e.com/a) [m](mailto:a@b.c) [r](/r.md) `[c](c.md)`\n");
        X("links in the same folder are left as written",
            "## B|\n[x](./x.md)\n", "a\\B.md", "[B](B.md)\n", "# B\n\n> 나온 곳: [src](src.md)\n\n[x](./x.md)\n");
        X("a #heading left behind is found in the old note, one that moved stays",
            "# A\n\n## B|\n[a](#a) [c](#c)\n### C\n", "a\\B.md",
            "# A\n\n[B](B.md)\n",
            "# B\n\n> 나온 곳: [src](src.md)\n\n[a](src.md#a) [c](#c)\n## C\n");
        X("code is not touched",
            "## B|\n```\n### no\n[x](x.md)\n```\n", "a\\q\\B.md", "[B](q/B.md)\n",
            "# B\n\n> 나온 곳: [src](../src.md)\n\n```\n### no\n[x](x.md)\n```\n");
        X("a link in the heading gives its words", "## [B](b.md) [z]|\n", "a\\B.md", "[B z](B.md)\n", "# B z\n\n> 나온 곳: [src](src.md)\n");
        X("a name with parentheses makes a whole link", "## B|\n", "a\\B(1).md", "[B(1)](B%281%29.md)\n", "# B(1)\n\n> 나온 곳: [src](src.md)\n", "B(1)");

        Check("extract: nothing above the first heading", NoteLinks.SectionAt("text\n\n# A\n", 1) is null);
        Check("extract: a # in code is not a heading", NoteLinks.SectionAt("```\n# a\n```\n", 5) is null);
    }

    static void BacklinksAndCheckboxes()
    {
        WithFolder(root =>
        {
            void Write(string name, string text)
            {
                var path = Path.Combine(root, name);
                Directory.CreateDirectory(Path.GetDirectoryName(path)!);
                File.WriteAllText(path, text);
            }
            string Links(string target) => string.Join(" ", NoteLinks.Backlinks(root, Path.Combine(root, target), default)
                .Select(hit => $"{Path.GetRelativePath(root, hit.Path).Replace('\\', '/')}:{hit.Line}"));

            Write("질문/흔들리는 사람.md", "# 나\n[나](흔들리는%20사람.md)\n");
            Write("질문/세상.md", "# 세상\n\n> 나온 곳: [x](흔들리는%20사람.md)\n[a](흔들리는%20사람.md#끝) [b](흔들리는%20사람)\n");
            Write("root.md", "[a](질문/흔들리는%20사람.md)\n[b](/질문/흔들리는%20사람.md)\n[다른](질문/세상.md)\n");
            Write("no.md", "```\n[a](질문/흔들리는%20사람.md)\n```\n`[a](질문/흔들리는%20사람.md)`\n[w](https://e.com/질문/흔들리는%20사람.md)\n[bad](a:b|c.md) []()\n");
            Check("backlinks: found from other folders, once a line, not from itself or code",
                Links("질문/흔들리는 사람.md"), "root.md:0 root.md:1 질문/세상.md:2 질문/세상.md:3");
            Check("backlinks: another note", Links("질문/세상.md"), "root.md:2");
            Check("backlinks: none", Links("root.md"), "");

            Write("_templates/질문.md", "- [ ] 틀\n");
            Write("할일.md", "- [ ] 위\n# 나눈 질문\n- [ ] 하나?\n- [x] 둘\n  1. [ ] 셋\n- [ ] \n```\n- [ ] 코드\n```\n글 [ ] 아님\n");
            var open = NoteLinks.OpenCheckboxes(root, root, default);
            Check("checkboxes: only empty ones with words, outside code and templates",
                string.Join(" ", open.Select(found => $"{found.Hit.Text}/{found.Heading}/{found.Hit.Line}:{found.Hit.Column}")),
                "위//0:0 하나?/나눈 질문/2:0 셋/나눈 질문/4:2");
        });
    }

    static void TemplateQuickInsert()
    {
        var root = Path.Combine(Path.GetTempPath(), "mdpad-templates-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(root);
        try
        {
            // 1. 폴더 없음 -> 빈 목록, 샘플 생성 및 재호출 시 기존 내용 보호
            Check("templates: missing folder returns empty", Templates.List(root).Count, 0);
            var sample = Templates.CreateSample(root);
            Check("templates: sample file created", File.Exists(sample));
            Check("templates: sample file name", Path.GetFileName(sample), Templates.SampleFileName);

            var initial = Templates.List(root);
            Check("templates: sample listed", initial.Count, 1);
            Check("templates: sample entry name", initial[0].Name, "게임_메모");
            Check("templates: sample preview", initial[0].Preview, "## 게임 메모 ({{date}} {{time}})");

            File.WriteAllText(sample, "# 커스텀\n{{date}}");
            Templates.CreateSample(root);
            Check("templates: CreateSample does not overwrite existing file", File.ReadAllText(sample), "# 커스텀\n{{date}}");

            // 하위 폴더 .md 포함, 비-md/숨김 파일 제외, 일반 편집 즉시 반영
            Directory.CreateDirectory(Path.Combine(root, Templates.FolderName, "집필"));
            File.WriteAllText(Path.Combine(root, Templates.FolderName, "집필", "장면_기록.md"), "\n### 장면 ({{datetime}})\n내용");
            File.WriteAllText(Path.Combine(root, Templates.FolderName, "ignore.txt"), "not markdown");
            File.WriteAllText(Path.Combine(root, Templates.FolderName, "temp.md~"), "hidden backup");
            var listed = Templates.List(root);
            Check("templates: lists nested md only", string.Join(",", listed.Select(t => t.Name)), "게임_메모,집필/장면_기록");
            Check("templates: preview skips leading blank lines", listed[1].Preview, "### 장면 ({{datetime}})");

            // 초성 검색 호환
            var picker = new PickerModel();
            picker.SetItems(listed.Select(t => new PickerItem(t.Name, t.Preview, t, t.RelativePath)).ToList());
            picker.SetQuery("ㄱㅁ");
            Check("templates: fuzzy chosung matches sample", picker.SelectedItem?.Label ?? "", "게임_메모");

            // 2. 변수 치환 + LF/CRLF 줄바꿈 유지
            var now = new DateTime(2026, 12, 14, 9, 5, 0);
            var renderedLf = Templates.Render("D={{date}}\r\nT={{time}}\rDT={{datetime}}", now, "\n");
            Check("templates: render LF", renderedLf, "D=2026-12-14\nT=09:05\nDT=2026-12-14 09:05");
            var renderedCrlf = Templates.Render("A={{date}}\nB={{time}}", now, "\r\n");
            Check("templates: render CRLF", renderedCrlf, "A=2026-12-14\r\nB=09:05");

            // 3. 커서 위치 삽입, 선택 영역 대체, 단일 Undo/Redo 복구
            var buffer = MakeEditor("앞|뒤");
            var block = Templates.Render("## 메모 {{date}} {{time}}\n- 내용", now, buffer.Newline);
            Check("templates: insert at caret succeeds", Templates.Insert(buffer, block));
            Check("templates: inserted at caret", buffer.Text, "앞## 메모 2026-12-14 09:05\n- 내용뒤");
            Check("templates: caret moves to end of inserted block", buffer.SelectionStart, "앞## 메모 2026-12-14 09:05\n- 내용".Length);
            Check("templates: single Undo restores original text", buffer.Undo() && buffer.Text == "앞뒤");
            Check("templates: single Redo reapplies inserted block", buffer.Redo() && buffer.Text == "앞## 메모 2026-12-14 09:05\n- 내용뒤");

            var selectedBuffer = MakeEditor("가«나»다");
            Check("templates: replace selection", Templates.Insert(selectedBuffer, "템플릿") && selectedBuffer.Text == "가템플릿다");
            Check("templates: Undo restores selection replacement", selectedBuffer.Undo() && selectedBuffer.Text == "가나다");

            // 4. 문서 맨 아래 --- 구분선과 함께 추가 + 단일 Undo
            var bottomBuffer = MakeEditor("# 일지\n기존| 글\n\n");
            Check("templates: append at bottom succeeds", Templates.Insert(bottomBuffer, "## 보스전\n승리", appendAtBottom: true));
            Check("templates: appended with divider", bottomBuffer.Text, "# 일지\n기존 글\n\n---\n\n## 보스전\n승리");
            Check("templates: bottom caret at end", bottomBuffer.SelectionStart, bottomBuffer.Text.Length);
            Check("templates: Undo restores bottom append in one step", bottomBuffer.Undo() && bottomBuffer.Text == "# 일지\n기존 글\n\n");

            // 구역만 보기(Narrow) 중에도 구역 안에서만 안전하게 삽입 및 Undo
            var narrowed = MakeEditor("# 앞\n본문\n# 대상\n|내용\n# 뒤");
            narrowed.Narrow("# 앞\n본문\n".Length, "# 앞\n본문\n# 대상\n내용".Length);
            narrowed.Select("# 대상\n".Length, 0);
            Check("templates: insert inside narrowed region", Templates.Insert(narrowed, "삽입-"));
            Check("templates: narrowed text updated", narrowed.Text, "# 대상\n삽입-내용");
            Check("templates: narrowed Undo restores cleanly", narrowed.Undo() && narrowed.Text == "# 대상\n내용");
            narrowed.Widen();
            Check("templates: surrounding document untouched after narrow", narrowed.Text, "# 앞\n본문\n# 대상\n내용\n# 뒤");

            var emptyBuffer = MakeEditor("|");
            Check("templates: append on empty doc omits divider", Templates.Insert(emptyBuffer, "첫 메모", appendAtBottom: true) && emptyBuffer.Text == "첫 메모");

            // 읽기 전용(이미지 문서) 보호
            var readOnlyBuffer = MakeEditor("|");
            readOnlyBuffer.ReadOnly = true;
            try
            {
                Check("templates: read-only buffer rejects insert", !Templates.Insert(readOnlyBuffer, "금지") && readOnlyBuffer.Text == "");
            }
            finally
            {
                readOnlyBuffer.ReadOnly = false;
            }

            // 5. 자동 복구(Dirty) 및 저장/CRLF 유지 흐름 호환성
            var recoveryDir = Path.Combine(root, ".recovery");
            var crlfEditor = MakeEditor("# 제목\r\n본문|");
            var openDoc = new OpenDocument(crlfEditor.Current, new RecoveryStore(recoveryDir))
            {
                Path = Path.Combine(root, "note.md"),
                Newline = "\r\n",
                SavedText = crlfEditor.Text,
            };
            Check("templates: clean before insert", !openDoc.IsDirty);
            Templates.Insert(crlfEditor, Templates.Render("추가 {{time}}", now, crlfEditor.Newline));
            Check("templates: dirty after insert", openDoc.IsDirty);
            Check("templates: FileContent keeps CRLF", openDoc.FileContent(openDoc.State.Document.Text), "# 제목\r\n본문추가 09:05");
            openDoc.Recovery.Save(openDoc.State.Document.Text, new RecoveryInfo(openDoc.Path, openDoc.Newline, null));
            openDoc.Recovery.Flush();
            Check("templates: recovery copy written without error", openDoc.Recovery.LastError is null);
            openDoc.Recovery.Clear();
            openDoc.Recovery.Dispose();
        }
        finally
        {
            if (Directory.Exists(root)) Directory.Delete(root, true);
        }
    }

    static void ReadingBack()
    {
        const string draft = "# 1장\n\n## 장면 0 — 맨손\n직원이 3.5를 봤다. “팔찌를 빼세요.” 도현은 뺐다\n\n끝.\n";
        string Quote(string marked)
        {
            var at = marked.IndexOf('|');
            return ReadingNotes.QuoteAt(marked.Remove(at, 1), at, 0);
        }
        Check("reading: the sentence at the caret, not cut at 3.5", Quote("직원이 |3.5를 봤다. 다음."), "직원이 3.5를 봤다.");
        Check("reading: closing quotes stay with the sentence", Quote("앞. “팔찌를 |빼세요.” 뒤"), "“팔찌를 빼세요.”");
        Check("reading: the last sentence without a period", Quote("앞.\n가. 도현은 뺐다|\n뒤"), "도현은 뺐다");
        Check("reading: after the last period", Quote("가. 나.|"), "가. 나.");
        Check("reading: a blank line has no quote", Quote("가\n|\n나"), "");
        Check("reading: a selection gives its first line", ReadingNotes.QuoteAt("가나\n다라", 1, 3), "나");

        var source = Path.Combine(Path.GetTempPath(), "1장_초고.md");
        var first = ReadingNotes.Add("", source, draft, "도현은 뺐다", "왜\n빼지?");
        Check("reading: a new notes file", first,
            "# 1장 초고 읽기 메모\n\n> 읽은 글: [1장_초고](1장_초고.md)\n\n- [ ] 왜 빼지?\n  자리: [장면 0 — 맨손](1장_초고.md#" + MarkdownLinks.Slug("장면 0 — 맨손") + ")\n  > 도현은 뺐다\n");
        var both = ReadingNotes.Add(first.Replace("\n", "\r\n"), source, draft, "", "전체가 느리다");
        Check("reading: added below, keeping CRLF", both.EndsWith("\r\n\r\n- [ ] 전체가 느리다\r\n") && !both.Replace("\r\n", "").Contains('\n'));
        var parsed = ReadingNotes.Parse(both.Replace("- [ ] 전체", "- [x] 전체"));
        Check("reading: read back", string.Join("; ", parsed), "ReadingNote { Comment = 왜 빼지?, Quote = 도현은 뺐다, Done = False }; ReadingNote { Comment = 전체가 느리다, Quote = , Done = True }");
        Check("reading: the place follows an edited draft", ReadingNotes.Locate(parsed, "새 줄\n" + draft)[0].Start, draft.IndexOf("도현은") + 4);
        Check("reading: a rewritten sentence has no place", ReadingNotes.Locate(parsed, "다른 글")[0].Start, -1);

        const string settings = "# 용어\n\n## 기운이란\n몸의 신호.\n\n- **빌린 출력**: 염주는 걸러 낸다.\n- 그냥 목록 염주\n1. **증폭기** — 신호를 키운다\n\n| 이름 | 뜻 |\n|---|---|\n| **성물 — 백옥 염주** | 기념품 |\n| **도현** | 옛 동문 |\n```\n- **코드**: 염주\n```\n";
        var terms = SettingTerms.Read("s.md", settings);
        Check("settings: headings, bold items and table rows", string.Join("; ", terms.Select(term => $"{term.Term}={term.Body}@{term.Hit.Line}")),
            "용어=@0; 기운이란=몸의 신호.@2; 빌린 출력=염주는 걸러 낸다.@5; 증폭기=신호를 키운다@7; 성물 — 백옥 염주=기념품@11; 도현=옛 동문@12");
        string Terms(string word) => string.Join("; ", SettingTerms.Match(terms, word).Select(term => term.Term));
        Check("settings: a name first, then where it is told", Terms("염주를"), "성물 — 백옥 염주; 빌린 출력");
        Check("settings: a name with an ending", Terms("도현에게는"), "도현");
        Check("settings: nothing", Terms("커피"), "");
        Check("settings: the word at the caret", SettingTerms.WordAt("그 염주를 찼다", 5), "염주를");
        WithFolder(root =>
        {
            foreach (var name in new[] { "작품/설정.md", "작품/장면/1장.md", "다른/인물.md", "인물.md" })
            {
                Directory.CreateDirectory(Path.GetDirectoryName(Path.Combine(root, name))!);
                File.WriteAllText(Path.Combine(root, name), "# x\n");
            }
            string Files(string name) => string.Join(" ", SettingTerms.FilesFor(Path.Combine(root, name), root, default).Select(file => Path.GetRelativePath(root, file).Replace('\\', '/')).Order());
            Check("settings: only the nearest work's notes", Files("작품/장면/1장.md"), "작품/설정.md");
            Check("settings: a note does not look in itself", Files("다른/인물.md"), "인물.md 작품/설정.md");
        });

        var day = new DateTime(2026, 12, 24);
        var idea = IdeaNotes.Add("", IdeaNotes.Line("미래\n세계", "idea", fromAi: true), day)!;
        Check("ideas: a new note", idea, "# 아이디어 모음\n\n## 2026-12-24\n\n- (AI) 미래 세계\n");
        idea = IdeaNotes.Add(idea, IdeaNotes.Line("칼을 쓸까?", "question", fromAi: false), day)!;
        Check("ideas: the same day continues", idea.EndsWith("- (AI) 미래 세계\n- [ ] 칼을 쓸까?\n"));
        Check("ideas: an answered question is not asked again", IdeaNotes.Add(idea.Replace("[ ]", "[x]"), "- [ ] 칼을 쓸까?", day) is null);
        Check("ideas: the next day gets a heading", IdeaNotes.Add(idea, "- 새 생각", day.AddDays(1))!.EndsWith("- [ ] 칼을 쓸까?\n\n## 2026-12-25\n\n- 새 생각\n"));

        // 밑줄이 정말 그려지는지 화면 밖에서 그려 본다.
        WithFolder(root =>
        {
            var file = Path.Combine(root, "a.md");
            File.WriteAllText(file, draft);
            // 편집기의 모양은 Application이 있어야 읽히고, 배경은 창에 붙어야 그려진다. 창은 보이지 않는다.
            _ = System.Windows.Application.Current ?? new System.Windows.Application { ShutdownMode = System.Windows.ShutdownMode.OnExplicitShutdown };
            var editor = new ICSharpCode.AvalonEdit.TextEditor { Document = new ICSharpCode.AvalonEdit.Document.TextDocument(draft), Background = System.Windows.Media.Brushes.White };
            using var window = new System.Windows.Interop.HwndSource(new System.Windows.Interop.HwndSourceParameters("reading", 500, 300) { WindowStyle = 0 }) { RootVisual = editor };
            var marks = new ReadingMarks(editor.TextArea.TextView) { Brush = System.Windows.Media.Brushes.Red };
            int Red()
            {
                editor.Measure(new System.Windows.Size(500, 300));
                editor.Arrange(new System.Windows.Rect(0, 0, 500, 300));
                editor.UpdateLayout();

                // 편집기는 다시 그리기를 뒤로 미루므로 밀린 일을 마친다.
                System.Windows.Threading.Dispatcher.CurrentDispatcher.Invoke(() => { }, System.Windows.Threading.DispatcherPriority.ContextIdle);
                editor.UpdateLayout();
                var picture = new System.Windows.Media.Imaging.RenderTargetBitmap(500, 300, 96, 96, System.Windows.Media.PixelFormats.Pbgra32);
                picture.Render(editor);
                var pixels = new byte[500 * 300 * 4];
                picture.CopyPixels(pixels, 500 * 4, 0);
                return Enumerable.Range(0, 500 * 300).Count(i => pixels[i * 4 + 2] > 200 && pixels[i * 4 + 1] < 60 && pixels[i * 4] < 60);
            }
            marks.Load(file);
            Check("reading: no notes, no line", Red(), 0);
            File.WriteAllText(ReadingNotes.PathFor(file), ReadingNotes.Add("", file, draft, "도현은 뺐다", "왜?"));
            marks.Load(file);
            var red = Red();
            Check("reading: a note draws a line", red > 60, red.ToString());
        });
    }

    static void Rewriting()
    {
        string Ai(string text) => string.Join("|", AiMarks.Spans(text).Select(span => text[span.Start..span.End]));
        Check("ai: a line that starts with (AI)", Ai("- 내 말\n- (AI) 꺼낸 말\n  > - [ ] (AI) 물음?\r\n"), "(AI) 꺼낸 말|(AI) 물음?");
        Check("ai: an accepted line keeps its own color", Ai("- (AI) 꺼낸 말. (내가 맞다고 함)"), "(AI)|(내가 맞다고 함)");
        Check("ai: a decided line", Ai("- 정함: (AI가 꺼냄) 말"), "(AI가 꺼냄) 말");
        Check("ai: an accepted note at the end", Ai("- 스승의 시선 (AI가 꺼냈고 내가 좋다고 함)"), "(AI가 꺼냈고 내가 좋다고 함)");
        Check("ai: only a mention", Ai("(AI)라고 적힌 것은".Insert(0, "여기서 ") + "\n(AIDS) x\n```\n(AI) 코드\n```"), "");

        string Changed(string a, string b)
        {
            var (first, second) = TextDiff.Changes(a, b);
            return string.Join("|", first.Select(x => a.Substring(x.Start, x.Length))) + " => " + string.Join("|", second.Select(x => b.Substring(x.Start, x.Length)));
        }
        Check("diff: the same", Changed("가\n나", "가\r\n나 "), " => ");
        Check("diff: one word", Changed("앞\n제자는 문을 벌컥 열고 들어왔다.\n뒤", "앞\n제자는 문을 살며시 열고 들어왔다.\n뒤"), "벌컥 => 살며시");
        Check("diff: a new line", Changed("가나\n다라", "가나\n새 줄이다\n다라"), " => 새 줄이다");
        Check("diff: words in a row join", Changed("그는 아주 천천히 걸어서 집으로 돌아갔다", "그는 집으로 돌아갔다"), "아주 천천히 걸어서 => ");
        Check("diff: a rewritten line is marked whole", Changed("국은 식었다. 끝.", "비가 오는 밤이었고 그는 뛰었다."), "국은 식었다. 끝. => 비가 오는 밤이었고 그는 뛰었다.");
        Check("diff: from nothing", Changed("", "가"), " => 가");
        var random = new Random(7);
        for (var round = 0; round < 200; round++)
        {
            string Make() => string.Concat(Enumerable.Range(0, random.Next(30)).Select(_ => new[] { "가", "나", " ", "\n", ".", "다" }[random.Next(6)]));
            var (a, b) = (Make(), Make());
            var (first, second) = TextDiff.Changes(a, b);
            string Rest(string text, List<(int Start, int Length)> marks) => new(text.Where((c, i) => !char.IsWhiteSpace(c) && !marks.Any(mark => i >= mark.Start && i < mark.Start + mark.Length)).ToArray());
            if (Rest(a, first) != Rest(b, second)) Check($"diff: what is left is the same ({round})", Rest(a, first), Rest(b, second));
        }

        const string draft = "# 1장\n\n## 장면 0 — 맨손?\n하나.\n\n### 뒤\n둘.\n\n## 장면 1\n셋.\n";
        Check("versions: the scene at the caret", SceneVersions.SceneAt(draft, draft.IndexOf("하나")).Title, "장면 0 — 맨손?");
        Check("versions: no heading is the whole note", SceneVersions.SceneAt("그냥 글", 2) == (0, 4, "전체"));
        Check("versions: a file name", SceneVersions.SafeTitle(" 장면 0 — 맨손? a/b "), "장면_0_—_맨손_a_b");
        var place = SceneVersions.Counterpart(draft, "장면_1");
        Check("versions: finds the same scene", draft.Substring(place.Start, place.Length), "## 장면 1\n셋.");
        Check("versions: a renamed scene compares the whole", SceneVersions.Counterpart(draft, "없음") == (0, draft.Length));
        WithFolder(root =>
        {
            var source = Path.Combine(root, "작품", "1장.md");
            Directory.CreateDirectory(Path.GetDirectoryName(source)!);
            File.WriteAllText(source, draft);
            var now = new DateTime(2026, 12, 24, 15, 0, 0);
            var (one, added) = SceneVersions.Save(source, "장면 1", "## 장면 1\r\n셋.\r\n- [ ] 물음\r\n", now);
            Check("versions: saved beside the note", added && Path.GetRelativePath(root, one.Path).Replace('\\', '/') == "작품/_버전/1장/2026-12-24_150000_장면_1.md", one.Path);
            Check("versions: the same text is not saved again", SceneVersions.Save(source, "장면 1", "## 장면 1\n셋.\n- [ ] 물음", now.AddHours(1)).Added == false);
            var two = SceneVersions.Save(source, "장면 1", "## 장면 1\n넷.", now).Version;
            Check("versions: the same second keeps both", two.Path != one.Path && TextFile.Read(one.Path)!.Contains("셋"));
            Check("versions: newest first", SceneVersions.List(source).Select(version => version.Path).SequenceEqual([two.Path, one.Path]));
            Check("versions: knows its note", SceneVersions.SourceOf(one.Path) == source && SceneVersions.SourceOf(source) is null);
            Check("versions: checkboxes are not listed twice", NoteLinks.OpenCheckboxes(root, root, default).Count, 0);

            File.WriteAllText(Path.Combine(root, "작품", "문장_규칙.md"), "# x\n");
            Check("rules: a version uses its note's rules", WritingRules.FilesFor(one.Path, root, default).Select(Path.GetFileName).SequenceEqual(["문장_규칙.md"]));
        });

        var rules = WritingRules.Read("# 규칙\n\n- 머리말\n\n## 핵심 규칙\n\n1. **쉬운 말** (날짜)\n   - 하나\n     - 둘\n2. 짧게\n\n## 기록\n- **좋은 문장** — 예\n");
        Check("rules: only the rules section", string.Join("; ", rules.Select(rule => $"{rule.Title}[{string.Join("/", rule.Details)}]@{rule.Line}")), "쉬운 말 (날짜)[· 하나/  · 둘]@6; 짧게[]@9");
        var sections = WritingRules.ReadSections("# 규칙\n\n## 문장 규칙\n1. 하나\n   - 예: [장면](장면.md)\n\n## 이야기 규칙\n\n[림버스 7장](../분석.md#7장)에서 나왔다. ![그림](a.png) `[x](y.md)`\n\n1. 둘\n\n[뒤](뒤.md)\n\n### 싸움\n- 셋\n\n## 기록\n- 넷");
        Check("rules: sections and where they came from", string.Join("; ", sections.Select(section => $"{section.Title}<{string.Join(",", section.Sources.Select(source => $"{source.Text}>{source.Target}"))}>{string.Join(",", section.Rules.Select(rule => rule.Title + string.Concat(rule.Links.Select(link => "@" + link.Target))))}")),
            "문장 규칙<>하나@장면.md; 이야기 규칙<림버스 7장>../분석.md#7장>둘; 싸움<>셋");
        WithFolder(root =>
        {
            var made = Templates.CreateSample(root, Templates.AnalysisName);
            Check("templates: the analysis form", Path.GetFileName(made) == "작품_분석.md" && Templates.List(root).Single().Name == "작품_분석" && File.ReadAllText(made).Contains("뽑아낸 규칙"));
            File.WriteAllText(made, "내 틀");
            Templates.CreateSample(root, Templates.AnalysisName);
            Check("templates: a changed form is kept", File.ReadAllText(made), "내 틀");
        });
        Check("rules: bold items when there is no such section", string.Join("; ", WritingRules.Read("# 규칙\n- 그냥\n- **굵게** 쓰기").Select(rule => rule.Title)), "굵게 쓰기");
    }

    // 앱이 꺼져 있을 때 MCP 서버가 고친 글을 올린다.
    static void BackgroundPushing()
    {
        var root = Path.Combine(Path.GetTempPath(), "mdpad-background-" + Guid.NewGuid().ToString("N"));
        var prevPipe = Environment.GetEnvironmentVariable("MDPAD_BRIDGE_PIPE");
        var pipe = "MdPad.Test." + Guid.NewGuid().ToString("N");
        Environment.SetEnvironmentVariable("MDPAD_BRIDGE_PIPE", pipe);
        try
        {
            Directory.CreateDirectory(Path.Combine(root, "data"));
            string Git(string folder, params string[] args) => GitSync.Run(Path.Combine(root, folder), args).Output.Trim();
            Git("", "init", "-q", "--bare", "-b", "main", "remote.git");
            Git("", "init", "-q", "-b", "main", "notes");
            var notes = Path.Combine(root, "notes");
            Git("notes", "config", "user.name", "test");
            Git("notes", "config", "user.email", "test@example.com");
            Git("notes", "remote", "add", "origin", Path.Combine(root, "remote.git"));
            File.WriteAllText(Path.Combine(notes, "a.md"), "a\n");
            Git("notes", "add", "-A");
            Git("notes", "commit", "-q", "-m", "first");
            Git("notes", "push", "-q", "-u", "origin", "main");
            int Pushed() => int.Parse(Git("remote.git", "rev-list", "--count", "main"));

            // 저절로 돌지 않게 길게 잡고 직접 부른다.
            var sync = new MdPad.Mcp.BackgroundSync(Path.Combine(root, "data"), TimeSpan.FromHours(1));
            File.WriteAllText(Path.Combine(notes, "b.md"), "b\n");
            sync.Flush();
            Check("background: nothing asked, nothing pushed", Pushed(), 1);
            sync.Later(notes);
            Check("background: waits", sync.IsPending && Pushed() == 1);
            sync.Flush();
            Check("background: pushes a new note", Pushed() == 2 && sync is { IsPending: false, LastError: null }, sync.LastError ?? "");

            File.WriteAllText(Path.Combine(notes, "c.md"), "c\n");
            sync.Later(notes);
            using (var app = new AppBridgeServer(_ => Task.FromResult(new BridgeResponse { Ok = true }), pipe))
            {
                sync.Flush();
                Check("background: leaves it to a running app", Pushed(), 2);
            }

            File.WriteAllText(Path.Combine(root, "data", "git-sync.txt"), "off");
            sync.Later(notes);
            Check("background: follows the app's setting", !sync.IsPending);

            File.WriteAllText(Path.Combine(root, "data", "git-sync.txt"), "on");
            Git("notes", "remote", "set-url", "origin", Path.Combine(root, "gone.git"));
            sync.Later(notes);
            sync.Flush();
            Check("background: a failure is told", sync.LastError is { Length: > 0 });
        }
        finally
        {
            Environment.SetEnvironmentVariable("MDPAD_BRIDGE_PIPE", prevPipe);
            foreach (var file in Directory.EnumerateFiles(root, "*", SearchOption.AllDirectories)) File.SetAttributes(file, FileAttributes.Normal);
            Directory.Delete(root, true);
        }
    }

    static void McpServerAndBridge()
    {
        var root = Path.Combine(Path.GetTempPath(), "mdpad-mcp-test-" + Guid.NewGuid().ToString("N"));
        var notes = Path.Combine(root, "notes");
        var data = Path.Combine(root, "data");
        Directory.CreateDirectory(notes);
        Directory.CreateDirectory(data);

        var prevNotes = Environment.GetEnvironmentVariable("MDPAD_NOTES_DIR");
        var prevData = Environment.GetEnvironmentVariable("MDPAD_DATA_DIR");
        var prevPipe = Environment.GetEnvironmentVariable("MDPAD_BRIDGE_PIPE");
        var pipeName = "MdPad.Test." + Guid.NewGuid().ToString("N");
        Environment.SetEnvironmentVariable("MDPAD_NOTES_DIR", notes);
        Environment.SetEnvironmentVariable("MDPAD_DATA_DIR", data);
        Environment.SetEnvironmentVariable("MDPAD_BRIDGE_PIPE", pipeName);

        try
        {
            var service = new MdPad.Mcp.MdPadNotesService();
            var server = new MdPad.Mcp.McpServer(service);

            // 1. JSON-RPC initialize & tools/list
            var init = server.HandleMessage("""{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-03-26"}}""");
            Check("mcp: initialize echoes protocol", init?["result"]?["protocolVersion"]?.GetValue<string>() ?? "", "2025-03-26");
            var notif = server.HandleMessage("""{"jsonrpc":"2.0","method":"notifications/initialized"}""");
            Check("mcp: notification returns null", notif is null);
            var tools = server.HandleMessage("""{"jsonrpc":"2.0","id":2,"method":"tools/list"}""");
            Check("mcp: tools/list has 25 tools", tools?["result"]?["tools"]?.AsArray().Count ?? 0, 25);

            // 2. 노트 생성 · 템플릿 · 초성 검색 · 본문 검색 · 구역 수정
            Templates.CreateSample(notes);
            var created = service.CreateNote("스토리/첫 장면", "초기 내용", null, openInApp: false);
            Check("mcp: create_note succeeds", created.Error is null);
            var createdPath = Path.Combine(notes, "스토리", "첫_장면.md");
            Check("mcp: create_note writes expected path", File.Exists(createdPath));
            Check("mcp: create_note refuses duplicate", service.CreateNote("스토리/첫 장면", "덮기", null, openInApp: false).Error is not null);

            var listed = service.ListNotes(null, "ㅊㅈㅁ", 20);
            Check("mcp: list_notes matches Korean chosung", listed.Count == 1 && listed[0].Path == "스토리/첫_장면.md");

            var appended = service.AppendNote("today", "오늘 첫 기록", "게임_메모", withDivider: true);
            Check("mcp: append_note today with template succeeds", appended.Error is null);
            Check("mcp: today note created", File.Exists(service.TodayNotePath));

            var hits = service.SearchNotes("오늘 첫 기록", null, 10);
            Check("mcp: search_notes finds appended text", hits.Count, 1);

            // 구역 단위 수정 (다른 구역 보존 + CRLF 유지)
            var secPath = Path.Combine(notes, "guide.md");
            File.WriteAllText(secPath, "# 소개\r\n원본 소개\r\n\r\n## 목표\r\n옛 목표\r\n\r\n## 끝\r\n보존\r\n");
            var secRes = service.UpdateSection("guide.md", "목표", "새 목표", replaceHeading: false);
            Check("mcp: update_section succeeds", secRes.Error is null);
            Check("mcp: update_section preserves siblings and CRLF",
                File.ReadAllText(secPath),
                "# 소개\r\n원본 소개\r\n\r\n## 목표\r\n새 목표\r\n\r\n## 끝\r\n보존\r\n");

            // 노트 잇기: 도구를 JSON으로 불러 답의 JSON을 본다.
            System.Text.Json.Nodes.JsonNode? Call(string tool, object args, bool fails = false)
            {
                var request = System.Text.Json.JsonSerializer.Serialize(new { jsonrpc = "2.0", id = 9, method = "tools/call", @params = new { name = tool, arguments = args } });
                var result = server.HandleMessage(request)?["result"];
                Check($"mcp: {tool} {(fails ? "refuses" : "succeeds")}", result?["isError"]?.GetValue<bool>() == fails, result?["content"]?[0]?["text"]?.GetValue<string>() ?? "");
                return fails ? null : System.Text.Json.Nodes.JsonNode.Parse(result!["content"]![0]!["text"]!.GetValue<string>());
            }

            var asked = Path.Combine(notes, "질문.md");
            File.WriteAllText(asked, "# 질문\n\n## 양심\n[안내](guide.md)\n- [ ] 왜?\n- [ ] 왜 지금?\n\n## 욕심\n- [ ] 왜?\n- [x] 답함\n");
            var moved = Call("extract_section", new { path = "질문.md", heading = "양심", title = "나눔/양심이란" });
            Check("mcp: extract_section tells the new note", moved?["path"]?.GetValue<string>() ?? "", "나눔/양심이란.md");
            var askedPart = Path.Combine(notes, "나눔", "양심이란.md");
            Check("mcp: extract_section moves the section", File.ReadAllText(askedPart), "# 양심이란\n\n> 나온 곳: [질문](../질문.md)\n\n[안내](../guide.md)\n- [ ] 왜?\n- [ ] 왜 지금?\n");
            Check("mcp: extract_section leaves a link", File.ReadAllText(asked), "# 질문\n\n[양심이란](나눔/양심이란.md)\n\n## 욕심\n- [ ] 왜?\n- [x] 답함\n");

            var askedText = File.ReadAllText(asked);
            Call("extract_section", new { path = "질문.md", heading = "욕심", title = "나눔/양심이란" }, fails: true);
            Call("extract_section", new { path = "질문.md", heading = "없는 제목" }, fails: true);
            Check("mcp: a refused extract_section changes nothing", File.ReadAllText(asked), askedText);

            var links = Call("get_backlinks", new { path = "나눔/양심이란" });
            Check("mcp: get_backlinks", $"{links?["total"]} {links?["backlinks"]?[0]?["path"]}:{links?["backlinks"]?[0]?["line"]}", "1 질문.md:3");

            string Open(object args) => string.Join(" ", Call("list_open_checkboxes", args)!["items"]!.AsArray().Select(item => $"{item!["path"]}:{item["line"]}/{item["heading"]}/{item["text"]}"));
            Check("mcp: list_open_checkboxes in a folder", Open(new { subfolder = "나눔" }), "나눔/양심이란.md:6/양심이란/왜? 나눔/양심이란.md:7/양심이란/왜 지금?");
            Check("mcp: list_open_checkboxes by words", Open(new { query = "욕심 왜" }), "질문.md:6/욕심/왜?");
            Call("list_open_checkboxes", new { subfolder = "../밖" }, fails: true);

            Call("set_checkbox", new { path = "나눔/양심이란", text = "지금" });
            Check("mcp: set_checkbox marks one item", File.ReadAllText(askedPart).EndsWith("- [ ] 왜?\n- [x] 왜 지금?\n"));
            Call("set_checkbox", new { path = "나눔/양심이란", text = "왜 지금?", @checked = false });
            Check("mcp: set_checkbox clears it", File.ReadAllText(askedPart).EndsWith("- [ ] 왜?\n- [ ] 왜 지금?\n"));
            File.WriteAllText(asked, "- [ ] 같음\r\n- [ ] 같음\r\n");
            Call("set_checkbox", new { path = "질문.md", text = "같음" }, fails: true);
            Call("set_checkbox", new { path = "질문.md", text = "같음", line = 2 });
            Check("mcp: set_checkbox picks by line and keeps CRLF", File.ReadAllText(asked), "- [ ] 같음\r\n- [x] 같음\r\n");

            Check("heading: the same title wins over one that has it", NoteLinks.HeadingStart("# 양심이란\n## 양심\n", "양심") ?? -1, 7);
            Check("heading: part of a title, not in code", NoteLinks.HeadingStart("```\n# 양심\n```\n# 내 양심\n", "양심") ?? -1, 13);
            Check("heading: none", NoteLinks.HeadingStart("# a\n", "b") is null);

            // 읽기 메모, 설정 찾기, 아이디어 쌓기
            var draft = Path.Combine(notes, "작품", "장면", "1장.md");
            Directory.CreateDirectory(Path.GetDirectoryName(draft)!);
            File.WriteAllText(draft, "# 1장\n\n## 장면 0\n팔찌를 풀었다. 염주는 없었다.\n같은 말.\n같은 말.\n");
            var draftText = File.ReadAllText(draft);
            var remark = Call("add_reading_note", new { path = "작품/장면/1장.md", quote = "팔찌를 풀었다.", comment = "왜 푸는지\n모르겠다" });
            Check("mcp: add_reading_note tells the place", $"{remark?["path"]}:{remark?["line"]}", "작품/장면/1장_읽기메모.md:4");
            Check("mcp: add_reading_note leaves the draft alone", File.ReadAllText(draft), draftText);
            Call("add_reading_note", new { path = "작품/장면/1장.md", quote = "없는 글", comment = "x" }, fails: true);
            Call("add_reading_note", new { path = "작품/장면/1장.md", quote = "같은 말.", comment = "x" }, fails: true);
            Call("add_reading_note", new { quote = "팔찌", comment = "앱이 꺼져 있으면 경로가 있어야 한다" }, fails: true);
            File.WriteAllText(Path.Combine(notes, "작품", "세계관.md"), "- **빌린 출력은 쳐 주지 않는다**: 염주로 올린 출력은 뺀다.\n");
            var setting = Call("find_setting", new { path = "작품/장면/1장", word = "염주는" });
            Check("mcp: find_setting", $"{setting?["total"]} {setting?["items"]?[0]?["path"]}:{setting?["items"]?[0]?["line"]} {setting?["items"]?[0]?["term"]}", "1 작품/세계관.md:1 빌린 출력은 쳐 주지 않는다");
            Call("record_idea", new { text = "양심을 이용하는 사람", speaker = "user", kind = "decision", about = "작품/장면/1장.md" });
            var again = Call("record_idea", new { text = "양심을 이용하는 사람", speaker = "user", kind = "decision", about = "작품/장면" });
            Check("mcp: record_idea writes a line once", again?["added"]?.GetValue<bool>() == false);
            Check("mcp: record_idea keeps ideas next to the work", File.ReadAllText(Path.Combine(notes, "작품", "장면", IdeaNotes.FileName)).EndsWith("\n- 정함: 양심을 이용하는 사람\n"));
            Call("record_idea", new { text = "누구 말인지 모름" }, fails: true);
            Call("record_idea", new { text = "x", speaker = "user", about = "../밖" }, fails: true);

            // 버전과 규칙
            var kept = Call("save_version", new { path = "작품/장면/1장.md", heading = "장면 0" });
            Check("mcp: save_version keeps the scene", $"{kept?["title"]} {kept?["added"]}", "장면_0 true");
            Check("mcp: save_version leaves the draft alone", File.ReadAllText(draft), draftText);
            Check("mcp: the same version once", Call("save_version", new { path = "작품/장면/1장.md", heading = "장면 0" })?["added"]?.GetValue<bool>() == false);
            Call("save_version", new { path = "작품/장면/1장.md", text = "초안" }, fails: true);
            Call("save_version", new { path = "작품/장면/1장.md", text = "다시 쓴 글", title = "장면 0" });
            Check("mcp: list_versions", Call("list_versions", new { path = "작품/장면/1장.md" })?["total"]?.GetValue<int>() ?? -1, 2);
            Call("save_version", new { path = kept?["path"]?.GetValue<string>() }, fails: true);
            Call("compare_version", new { path = "작품/장면/1장.md" }, fails: true);
            File.WriteAllText(Path.Combine(notes, "작품", "문장_규칙.md"), "# 문장 규칙\n\n1. **쉬운 말로 쓰기**\n   - 보고서 말투를 피한다\n");
            var ruled = Call("get_writing_rules", new { path = "작품/장면/1장.md" });
            Check("mcp: get_writing_rules", $"{ruled?["rules"]?[0]?["title"]} {ruled?["rules"]?[0]?["path"]}", "쉬운 말로 쓰기 작품/문장_규칙.md");

            // 경로 탈출 차단
            Check("mcp: path traversal rejected", service.ReadNote("../outside.md", true).Error is not null);

            // 3. RecoveryStore 미저장 복구본 보호
            var rec = new RecoveryStore(Path.Combine(data, "recovery"));
            rec.Save("미저장 글", new RecoveryInfo(secPath, "\r\n", null));
            rec.Flush();
            Check("mcp: blocks write when recovery copy exists", service.AppendNote("guide.md", "추가", null, true).Error is not null);
            rec.Clear();
            rec.Dispose();

            // 4. Phase 2 Named Pipe 브리지 왕복 검증 (실시간 편집기 조회·삽입·초안 닫기·미저장 차단)
            string? lastInserted = null;
            string? lastMode = null;
            bool draftEdited = false;
            bool? lastCloseForce = null;
            string? lastHeading = null;
            using var bridge = new AppBridgeServer(req => Task.FromResult(req.Action switch
            {
                "get_active" => new BridgeResponse
                {
                    Ok = true,
                    Path = secPath,
                    Name = "guide.md",
                    IsDirty = false,
                    Newline = "\r\n",
                    CaretOffset = 4,
                    SelectedText = "소개",
                    Content = "# 소개\r\n",
                },
                "insert" => new BridgeResponse
                {
                    Ok = true,
                    Path = secPath,
                    Name = "guide.md",
                    Mode = lastMode = req.Mode,
                    CaretOffset = (lastInserted = req.Text)?.Length ?? 0,
                    TextLength = req.Text?.Length ?? 0,
                    Message = "삽입됨",
                },
                "close_draft" => (!req.Force && draftEdited)
                    ? new BridgeResponse { Ok = false, Error = "사용자가 초안을 고쳤습니다." }
                    : new BridgeResponse { Ok = true, Message = (lastCloseForce = req.Force) == true ? "강제 닫음" : "초안 1개와 그 칸을 닫았습니다." },
                "open" => new BridgeResponse { Ok = true, Message = lastHeading = req.Heading },
                "check_dirty" => new BridgeResponse { Ok = true, IsDirty = req.Path is not null && FileTree.SamePath(req.Path, secPath) },
                _ => new BridgeResponse { Ok = false, Error = "unknown" },
            }), pipeName);

            var activeResp = AppBridge.Send(new BridgeRequest("get_active"), timeoutMs: 2000, pipeName: pipeName);
            Check("bridge: get_active succeeds", activeResp is { Ok: true, Name: "guide.md", SelectedText: "소개" });

            var liveInsert = service.InsertInEditor("다듬은 초안", null, "split_draft");
            Check("bridge: insert_in_editor split_draft succeeds", liveInsert.Error is null && lastMode == "split_draft" && lastInserted == "다듬은 초안");

            var closed = service.CloseDraft(discardChanges: false);
            Check("bridge: close_draft succeeds when untouched", closed.Error is null && lastCloseForce == false);

            draftEdited = true;
            var refused = service.CloseDraft(discardChanges: false);
            Check("bridge: close_draft refuses when edited without force", refused.Error is not null);
            var forced = service.CloseDraft(discardChanges: true);
            Check("bridge: close_draft succeeds with discard_changes", forced.Error is null && lastCloseForce == true);

            Check("bridge: open_note_in_app passes the heading", service.OpenNoteInApp("guide.md", false, "목표").Error is null && lastHeading == "목표");

            // 실행 중인 앱이 dirty라고 답하면 디스크 덮어쓰기 차단
            Check("bridge: live dirty blocks disk append", service.AppendNote("guide.md", "충돌", null, true).Error is not null);
            Check("bridge: live dirty blocks extract_section", service.ExtractSection("guide.md", "목표", null).Error is not null && !File.Exists(Path.Combine(notes, "목표.md")));
        }
        finally
        {
            Environment.SetEnvironmentVariable("MDPAD_NOTES_DIR", prevNotes);
            Environment.SetEnvironmentVariable("MDPAD_DATA_DIR", prevData);
            Environment.SetEnvironmentVariable("MDPAD_BRIDGE_PIPE", prevPipe);
            if (Directory.Exists(root)) Directory.Delete(root, true);
        }
    }

    static void DashboardAndFileWatch()
    {
        // 1. 대시보드 표시 포맷
        var home = @"C:\Users\tester";
        Check("dashboard: shorten home exact", DashboardFormatting.ShortenHome(home, home), "~");
        Check("dashboard: shorten home child", DashboardFormatting.ShortenHome(@"C:\Users\tester\Documents\MdPad", home), @"~\Documents\MdPad");
        Check("dashboard: shorten home outside", DashboardFormatting.ShortenHome(@"D:\Notes", home), @"D:\Notes");

        var single = new Session { Documents = [new SessionDocument(@"C:\Notes\alpha.md", 0)], Current = 0 };
        var multi = new Session
        {
            Documents = [new SessionDocument(@"C:\Notes\alpha.md", 0), new SessionDocument(@"C:\Notes\beta.md", 3)],
            Current = 1,
        };
        Check("dashboard: single session summary", DashboardFormatting.SessionSummary(single), "alpha.md");
        Check("dashboard: multi session summary", DashboardFormatting.SessionSummary(multi), "beta.md 외 1개");
        Check("dashboard: empty session summary", DashboardFormatting.SessionSummary(new Session()), "");
        Check("dashboard: folder label inside notes root", DashboardFormatting.FolderLabel(@"C:\Users\tester\Documents\MdPad\note.md", @"C:\Users\tester\Documents\MdPad", home), "");
        Check("dashboard: folder label in notes subfolder", DashboardFormatting.FolderLabel(@"C:\Users\tester\Documents\MdPad\스토리\장면.md", @"C:\Users\tester\Documents\MdPad", home), "스토리");
        Check("dashboard: folder label outside notes", DashboardFormatting.FolderLabel(@"C:\Users\tester\Desktop\draft.md", @"C:\Users\tester\Documents\MdPad", home), @"~\Desktop");
        Check("dashboard: today label includes year and day", DashboardFormatting.TodayLabel(new DateTime(2026, 12, 19)), "2026년 12월 19일 (토)");

        // 2. FolderWatcher 상위 폴더 정리 · .git 필터 · 실제 이벤트 감지
        var root = Path.Combine(Path.GetTempPath(), "mdpad-watch-test-" + Guid.NewGuid().ToString("N"));
        var sub = Path.Combine(root, "sub");
        var sibling = Path.Combine(Path.GetTempPath(), "mdpad-watch-sib-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(sub);
        Directory.CreateDirectory(sibling);
        try
        {
            var minimal = FolderWatcher.MinimalRoots([sub, root, sibling, Path.Combine(root, "missing")]);
            var expected = new[] { FileTree.Normalize(root), FileTree.Normalize(sibling) };
            Array.Sort(expected, StringComparer.OrdinalIgnoreCase);
            Check("filewatch: minimal roots deduplicates subdirs", minimal.SequenceEqual(expected, StringComparer.OrdinalIgnoreCase));
            Check("filewatch: ignores .git internal", FolderWatcher.IsGitInternal(Path.Combine(root, ".git", "index.lock")));
            Check("filewatch: allows regular note", !FolderWatcher.IsGitInternal(Path.Combine(root, "글.md")));

            var seen = new List<string>();
            var gate = new ManualResetEventSlim(false);
            using var watcher = new FolderWatcher([root], paths =>
            {
                lock (seen)
                {
                    seen.AddRange(paths);
                    if (seen.Any(p => p.EndsWith("watched.md", StringComparison.OrdinalIgnoreCase))) gate.Set();
                }
            });

            var gitDir = Path.Combine(root, ".git");
            Directory.CreateDirectory(gitDir);
            File.WriteAllText(Path.Combine(gitDir, "index.lock"), "lock");

            var tmp = Path.Combine(sub, "watched.tmp");
            var target = Path.Combine(sub, "watched.md");
            File.WriteAllText(tmp, "# 변경\n");
            File.Move(tmp, target, overwrite: true);

            Check("filewatch: detects atomic rename", gate.Wait(TimeSpan.FromSeconds(3)));
            lock (seen)
            {
                Check("filewatch: never emits .git events", seen.All(p => !FolderWatcher.IsGitInternal(p)));
            }
        }
        finally
        {
            if (Directory.Exists(root)) Directory.Delete(root, true);
            if (Directory.Exists(sibling)) Directory.Delete(sibling, true);
        }
    }
}
