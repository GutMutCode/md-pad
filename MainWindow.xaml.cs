using System.Collections.ObjectModel;
using System.ComponentModel;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Text.Json;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Threading;
using ICSharpCode.AvalonEdit.Document;
using Microsoft.Web.WebView2.Core;
using Microsoft.Win32;

namespace MdPad;

public partial class MainWindow : Window, IVimHost, IFileSidebarHost
{
    const string AppName = "MdPad";
    const string FileFilter = "Markdown (*.md;*.markdown)|*.md;*.markdown|모든 파일 (*.*)|*.*";
    const int DefaultFontSize = 15;
    const int MinFontSize = 8;
    const int MaxFontSize = 48;

    // 문서와 같은 폴더의 상대 경로 이미지를 미리보기에서 이 가상 호스트로 불러온다.
    const string DocHost = "mdpad.local";

    // 앱과 함께 배포하는 글꼴(Maple Mono NF KR)이 있는 폴더. 설치하지 않고 여기서 바로 읽는다.
    static readonly string FontFolder = Path.Combine(AppContext.BaseDirectory, "fonts");

    // 미리보기가 FontFolder의 글꼴을 이 가상 호스트로 불러온다.
    const string FontHost = "mdpad-fonts.local";

    // 글 쓰는 곳의 글꼴. 글자마다 앞에서부터 그 글자가 있는 글꼴을 쓰고, 없는 글꼴은 건너뛴다.
    // "./#"은 FontFolder 안의 글꼴이다. 영문, 한글, 아이콘은 Maple Mono NF KR로 나온다.
    // 한자는 KR에 없으므로 설치된 Maple Mono NF CN이 있으면 그것으로, 없으면 맑은 고딕으로 나온다.
    public static readonly FontFamily WritingFont = new(
        new Uri(FontFolder + Path.DirectorySeparatorChar),
        "./#Maple Mono NF KR, Maple Mono NF CN, Paperlogy 4, Cascadia Mono, Consolas, Malgun Gothic");

    // 마크다운 속 HTML이 스크립트를 실행하지 못하게 CSP로 막고, 본문은 앱이 보내는 메시지로만 바꾼다.
    // 페이지를 다시 불러오지 않으므로 입력할 때마다 미리보기 스크롤이 맨 위로 튀지 않는다.
    // 미리보기의 글꼴은 WritingFont와 같다. Maple Mono NF KR은 앱의 fonts 폴더에서 네 모양을 불러오고,
    // 굵은 글자가 진짜 굵은 Paperlogy를 쓰도록 Paperlogy의 두 굵기도 한 이름으로 묶는다.
    // 커서가 있는 줄을 그린 자리를, 편집기에서 커서가 있는 높이에 맞춘다. 이미지를 늦게 불러오면 자리가 바뀌므로 다시 맞춘다.
    // 커서가 편집기 맨 위에 있어도 지금 쓰는 블록이 화면 위로 밀려나지 않게, 화면에 들어가는 블록은 그 위쪽까지 보이게 둔다.
    const string PreviewShell = """
        <!doctype html>
        <html>
        <head>
        <meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src http: https: data:; font-src https://mdpad-fonts.local; style-src 'unsafe-inline'; script-src 'nonce-mdpad'">
        <base href="https://mdpad.local/">
        <style>
          @font-face { font-family: "Maple Mono NF KR"; font-weight: 400; font-style: normal; src: url("https://mdpad-fonts.local/MapleMono-NF-KR-Regular.ttf"); }
          @font-face { font-family: "Maple Mono NF KR"; font-weight: 700; font-style: normal; src: url("https://mdpad-fonts.local/MapleMono-NF-KR-Bold.ttf"); }
          @font-face { font-family: "Maple Mono NF KR"; font-weight: 400; font-style: italic; src: url("https://mdpad-fonts.local/MapleMono-NF-KR-Italic.ttf"); }
          @font-face { font-family: "Maple Mono NF KR"; font-weight: 700; font-style: italic; src: url("https://mdpad-fonts.local/MapleMono-NF-KR-BoldItalic.ttf"); }
          @font-face { font-family: Paperlogy; font-weight: 400; src: local("Paperlogy 4 Regular"); }
          @font-face { font-family: Paperlogy; font-weight: 700; src: local("Paperlogy 7 Bold"); }
          :root { color-scheme: light; --bg: #ffffff; --fg: #1f2328; --muted: #59636e; --border: #d1d9e0; --code-bg: #f6f8fa; --link: #0969da; background: var(--bg); scrollbar-color: var(--border) transparent; }
          body { margin: 0; padding: 20px 32px; font: 16px/1.7 "Maple Mono NF KR", "Maple Mono NF CN", Paperlogy, "Segoe UI", "Malgun Gothic", sans-serif; color: var(--fg); overflow-wrap: break-word; }
          /* 편집기처럼 글 끝 아래에 거의 한 화면만큼 빈 공간을 둔다. 짧은 글이나 글 끝에서도 zt를 누른 줄이 맨 위로 올라간다. */
          body::after { content: ""; display: block; height: calc(100vh - 32px); }
          h1, h2 { padding-bottom: .3em; border-bottom: 1px solid var(--border); }
          a { color: var(--link); }
          code, pre { font-family: "Maple Mono NF KR", "Maple Mono NF CN", Paperlogy, "Cascadia Mono", Consolas, "Malgun Gothic", monospace; background: var(--code-bg); border-radius: 6px; }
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
        <script nonce="mdpad">
          let caret = null;
          function followCaret() {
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
          chrome.webview.addEventListener('message', e => {
            if (typeof e.data === 'string') { document.body.innerHTML = e.data; return; }
            // 테마의 색. scheme은 light나 dark이고 나머지는 CSS 변수(--bg 등)다.
            if (e.data && e.data.theme) {
              const root = document.documentElement.style;
              for (const [name, value] of Object.entries(e.data.theme)) {
                if (name === 'scheme') root.colorScheme = value;
                else root.setProperty('--' + name, value);
              }
              return;
            }
            caret = e.data;
            followCaret();
          });
          document.addEventListener('load', followCaret, true);
          document.addEventListener('click', e => {
            const link = e.target.closest('a[href]');
            if (!link) return;
            e.preventDefault();
            const href = link.getAttribute('href');
            // 각주처럼 미리보기 안의 자리는 미리보기에서 옮겨 간다.
            const inside = href.startsWith('#') && document.getElementById(decodeURIComponent(href.slice(1)));
            if (inside) inside.scrollIntoView();
            else chrome.webview.postMessage(href);
          });
          // 두 번 누른 자리의 블록과 앞뒤 글을 알려 주면 앱이 편집기 커서를 그곳으로 옮긴다(PreviewJump). 링크는 한 번 누르면 따라간다.
          document.addEventListener('dblclick', e => {
            if (e.target.closest('a[href]')) return;
            const point = document.caretRangeFromPoint(e.clientX, e.clientY);
            const node = point ? point.startContainer : e.target;
            const mark = (node.nodeType === Node.ELEMENT_NODE ? node : node.parentElement).closest('[data-line]');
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
            chrome.webview.postMessage({ line, end, before, after });
          });
        </script>
        </head>
        <body></body>
        </html>
        """;

    // 미리보기의 줄은 편집기보다 높으므로, 커서가 편집기 맨 아래에 있어도 그 줄이 화면 밖으로 밀리지 않게 이 높이까지만 맞춘다.
    const double MaxFollowHeight = 0.85;

    // 테스트가 사용자의 설정을 건드리지 않도록 MDPAD_DATA_DIR로 폴더를 바꿀 수 있다.
    // 다른 partial 파일의 static 필드도 이 폴더로 경로를 만든다. 파일마다의 초기화 순서는 컴파일 순서를 따르므로,
    // 필드로 두면 먼저 초기화되는 파일에서 null이 된다. 부를 때마다 계산해 순서와 상관없게 한다.
    static string DataFolder => Environment.GetEnvironmentVariable("MDPAD_DATA_DIR")
        ?? Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), AppName);

    static readonly string FontSizeFile = Path.Combine(DataFolder, "font-size.txt");

    static readonly string VimModeFile = Path.Combine(DataFolder, "vim-mode.txt");

    static readonly string PreviewFile = Path.Combine(DataFolder, "preview.txt");

    static readonly string PreviewFollowFile = Path.Combine(DataFolder, "preview-follow.txt");

    static readonly string PreviewFollowTopFile = Path.Combine(DataFolder, "preview-follow-top.txt");

    static readonly string LineNumbersFile = Path.Combine(DataFolder, "line-numbers.txt");

    static readonly string RelativeLineNumbersFile = Path.Combine(DataFolder, "relative-line-numbers.txt");

    static readonly string SidebarRootFile = Path.Combine(DataFolder, "sidebar-root.txt");

    static readonly string HeadingSizeFile = Path.Combine(DataFolder, "editor-heading-size.txt");

    static readonly string HideMarkupFile = Path.Combine(DataFolder, "editor-hide-markup.txt");

    // 테스트가 사용자의 휴지통을 건드리지 않도록 MDPAD_TRASH_DIR로 지운 파일을 보낼 폴더를 바꿀 수 있다.
    static readonly string? TestTrashFolder = Environment.GetEnvironmentVariable("MDPAD_TRASH_DIR");

    static readonly string RecoveryFolder = Path.Combine(DataFolder, "recovery");

    static readonly string RecentFilesFile = Path.Combine(DataFolder, "recent-files.txt");

    // 집중 모드에서 글이 차지하는 폭. 글자 크기의 배수다.
    const double ZenTextWidth = 48;

    readonly DispatcherTimer _renderTimer = new() { Interval = TimeSpan.FromMilliseconds(200) };
    readonly DocumentList<OpenDocument> _documents = new();
    List<DocumentTab> _tabs = [];
    readonly RecentFiles _recentFiles = new(RecentFilesFile);
    int _followedCaret = -1;
    bool _previewFollows = true;
    bool _previewFollowsAtTop;
    int _fontSize;

    // 글을 고치는 동안에도 2초마다 복사본을 남긴다. 마지막으로 쓴 내용은 2초 안에 복사본에 들어간다.
    readonly DispatcherTimer _recoveryTimer = new() { Interval = TimeSpan.FromSeconds(2) };
    bool _closeConfirmed;
    readonly FileSidebar _sidebar;
    readonly ObservableCollection<FileTreeItem> _sidebarItems = [];
    double _sidebarWidth = 240;
    bool _syncingSidebar;
    Action<string>? _sidebarAccept;
    VimMode? _vim;
    char _commandPrompt;
    bool _vimCursorQueued;
    bool _isZen;
    bool _isZenFullscreen;
    bool _sidebarBeforeZen;
    GridLength _editorWidthBeforeZen;
    GridLength _previewWidthBeforeZen;
    bool _previewShown = true;
    GridLength _previewWidthBeforeHiding = new(1, GridUnitType.Star);
    WindowState _windowStateBeforeZen;
    WindowStyle _windowStyleBeforeZen;

    public MainWindow()
    {
        InitializeComponent();
        _focused = CreatePane();
        PaneHost.Child = _focused.View;
        CurrentDocument = AddDocument(Buffer.Current);
        _documents.Use(CurrentDocument);
        _recoveryTimer.Tick += (_, _) =>
        {
            _recoveryTimer.Stop();
            SaveRecoveryCopy();
        };
        _pickerSearchTimer.Tick += async (_, _) =>
        {
            _pickerSearchTimer.Stop();
            await RunPickerSearch();
        };
        _keyHintTimer.Tick += (_, _) =>
        {
            _keyHintTimer.Stop();
            ShowKeyHint();
        };
        _sidebar = new FileSidebar(this);
        _sidebar.Changed += SyncSidebar;
        SidebarList.ItemsSource = _sidebarItems;
        Activated += (_, _) =>
        {
            // 다른 프로그램에서 파일을 바꿨을 수 있다.
            if (!IsSidebarOpen) return;

            _sidebar.Tree.Refresh();
            SyncSidebar();
        };
        SourceInitialized += (_, _) =>
        {
            _windowHandle = new WindowInteropHelper(this).Handle;
            foreach (var pane in _editorPanes) pane.Composition.Attach(_windowHandle);
        };
        _fontSize = LoadFontSize();
        ApplyFontSize();
        _renderTimer.Tick += (_, _) =>
        {
            _renderTimer.Stop();
            RenderPreview();
        };
        ShowLineNumbers(LoadOnOff(LineNumbersFile, missing: false), LoadOnOff(RelativeLineNumbersFile, missing: false));

        // Doom처럼 편집기에서도 글 모양을 본다: 제목은 크게, 커서가 없는 줄의 꾸밈 기호는 숨긴다. 처음에는 둘 다 켜져 있다.
        ShowEditorLook(LoadOnOff(HeadingSizeFile), LoadOnOff(HideMarkupFile));
        _sessionTimer.Tick += (_, _) => SaveSession();
        LocationChanged += (_, _) => ScheduleSessionSave();
        SizeChanged += (_, _) => ScheduleSessionSave();
        StateChanged += (_, _) => ScheduleSessionSave();
        InitTheme();
        Loaded += async (_, _) =>
        {
            Editor.Focus();
            _ = Dispatcher.BeginInvoke(CheckRecovery, DispatcherPriority.ApplicationIdle);
            RestoreSessionLayout();
            if (_previewDetached) PlacePreview();
            await InitPreviewAsync(DockedPane);
        };

        // 지난번 상태를 연 다음, 파일을 두 번 눌러 켰으면 그 파일을 열어 앞에 둔다.
        RestoreSession();
        foreach (var file in Environment.GetCommandLineArgs().Skip(1)) OpenFile(file);
        UpdateTitle();
        if (LoadVimMode()) SetVimMode(true);
        if (!LoadOnOff(PreviewFile)) SetPreviewShown(false);
        _previewFollows = LoadOnOff(PreviewFollowFile);
        _previewFollowsAtTop = LoadOnOff(PreviewFollowTopFile, missing: false);
        UpdatePreviewFollowMenu();

        // 따로 띄운 미리보기 창은 이 창이 뜬 뒤에(Loaded) 띄운다.
        if (LoadOnOff(PreviewWindowFile, missing: false))
        {
            _previewDetached = true;
            PreviewWindowMenuItem.IsChecked = true;
            ShowPreviewColumn(false);
        }
    }

    bool IsDirty => CurrentDocument.IsDirty;

    void UpdateTitle()
    {
        var recoveryFailed = _documents.Items.Any(document => document.Recovery.LastError is not null);
        Title = $"{(IsDirty ? "*" : "")}{CurrentDocument.Name}{(Buffer.IsNarrowed ? " [구역만 보기]" : "")}{(recoveryFailed ? " [자동 복구 저장 실패]" : "")} - {AppName}";
        if (_previewWindow is not null) _previewWindow.Title = $"미리보기 — {CurrentDocument.Name} - {AppName}";
        UpdateTabs();
        UpdatePaneLabels();
    }

    // 문서가 둘 이상일 때만 탭을 보여 준다. 글을 칠 때마다 불리므로 내용이 같으면 다시 만들지 않는다.
    void UpdateTabs()
    {
        var tabs = _documents.Items.Select(document => new DocumentTab(document, (document.IsDirty ? "*" : "") + document.Name, document == CurrentDocument)).ToList();
        if (!tabs.SequenceEqual(_tabs))
        {
            _tabs = tabs;
            DocTabs.ItemsSource = tabs;
        }
        DocTabs.Visibility = tabs.Count >= 2 && !_isZen ? Visibility.Visible : Visibility.Collapsed;
    }

    void DocTab_Click(object sender, RoutedEventArgs e)
    {
        if (((FrameworkElement)sender).DataContext is DocumentTab tab) GoToDocument(tab.Document);
        Editor.Focus();
    }

    void DocTabClose_Click(object sender, RoutedEventArgs e)
    {
        if (((FrameworkElement)sender).DataContext is DocumentTab tab) CloseDocument(tab.Document);
        Editor.Focus();
    }

    // 탭의 오른쪽 클릭 메뉴. "다른 문서 닫기"는 누른 탭을 남긴다.
    void DocTabMenu_Click(object sender, RoutedEventArgs e)
    {
        if (sender is not MenuItem { DataContext: DocumentTab tab, Tag: string action }) return;
        switch (action)
        {
            case "close": CloseDocument(tab.Document); break;
            case "others":
                ShowDocument(tab.Document);
                CloseOtherDocuments();
                break;
            case "all": CloseAllDocuments(); break;
        }
        Editor.Focus();
    }

    void CloseOtherDocuments_Executed(object sender, ExecutedRoutedEventArgs e) => CloseOtherDocuments();

    void CloseAllDocuments_Executed(object sender, ExecutedRoutedEventArgs e) => CloseAllDocuments();

    void ScheduleRecoveryCopy()
    {
        if (!_recoveryTimer.IsEnabled) _recoveryTimer.Start();
    }

    void SaveRecoveryCopy() => SaveRecoveryCopy(CurrentDocument);

    static void SaveRecoveryCopy(OpenDocument document)
    {
        if (document.IsDirty) document.Recovery.Save(document.State.Document.Text, new RecoveryInfo(document.Path, document.Newline, document.BaseHash));
        else document.Recovery.Clear();
    }

    // 지난번에 저장하지 못하고 꺼진 글이 있으면 복구할지 묻는다. 복구한 글은 모두 이 창의 문서가 된다.
    void CheckRecovery()
    {
        foreach (var orphan in RecoveryStore.FindOrphans(RecoveryFolder))
        {
            if (orphan.HasNothingNew())
            {
                orphan.Discard();
                continue;
            }

            var answer = MessageBox.Show(this, RecoveryQuestion(orphan), AppName,
                MessageBoxButton.YesNoCancel, MessageBoxImage.Warning, MessageBoxResult.Yes);
            if (answer == MessageBoxResult.Yes) RestoreDocument(orphan);
            else if (answer == MessageBoxResult.No) orphan.Discard(((IFileSidebarHost)this).SendToTrash);
            else orphan.Release();
        }
    }

    static string RecoveryQuestion(RecoveredDocument orphan)
    {
        var name = orphan.Info.Path is { } path ? Path.GetFileName(path) : "제목 없음";
        var firstLine = orphan.Text.Split('\n').FirstOrDefault(line => line.Trim().Length > 0)?.Trim() ?? "";
        if (firstLine.Length > 60) firstLine = firstLine[..60] + "…";

        var warning = orphan.OriginalChanged()
            ? "\n원본 파일이 그 뒤로 바뀌었습니다. 그 내용을 덮어쓰지 않도록 제목 없는 글로 복구합니다.\n"
            : "";
        return $"저장하지 않은 글을 찾았습니다.\n\n문서: {name}\n마지막 기록: {orphan.SavedAt:yyyy-MM-dd HH:mm:ss}\n길이: {orphan.Text.Length:N0}자\n시작: {firstLine}\n{warning}\n"
            + "예: 복구합니다.\n아니요: 휴지통으로 버립니다.\n취소: 다음 실행 때 다시 묻습니다.";
    }

    void RestoreDocument(RecoveredDocument orphan)
    {
        // 원본이 바뀌었으면 저장이 그 변경을 덮어쓰지 않도록 제목 없는 글로 연다.
        var path = orphan.OriginalChanged() ? null : orphan.Info.Path;
        var original = path is null ? null : orphan.ReadOriginal();

        // 같은 파일을 벌써 열어서 고치고 있으면 그 글을 덮어쓰지 않도록 따로 연다.
        var open = path is null ? null : FindDocument(path);
        if (open is { IsDirty: true })
        {
            (open, path, original) = (null, null, null);
        }

        ShowDocument(open ?? BlankOrNewDocument());
        SetDocument(path, orphan.Text);
        CurrentDocument.Newline = orphan.Info.Newline;
        CurrentDocument.SavedText = original ?? "";
        CurrentDocument.BaseHash = original is null ? null : RecoveryStore.Hash(original);
        UpdateTitle();

        // 새 복사본을 다 쓴 뒤에 옛 복사본을 지운다. 글이 어느 쪽에도 없는 순간을 만들지 않는다.
        SaveRecoveryCopy();
        CurrentDocument.Recovery.Flush();
        if (CurrentDocument.Recovery.LastError is null) orphan.Discard();
        else orphan.Release();
    }

    // 화면을 그리다 오류가 나면 숨긴 줄부터 없앤다. 문서는 그대로다.
    public void ShowEverything()
    {
        foreach (var pane in _editorPanes) pane.Buffer.ShowEverything();
    }

    OpenDocument AddDocument(DocumentState state)
    {
        var document = new OpenDocument(state, new RecoveryStore(RecoveryFolder));
        document.Recovery.ErrorChanged += () => Dispatcher.BeginInvoke(UpdateTitle);
        _documents.Add(document);
        return document;
    }

    // 파일이 들어갈 자리. 지금 문서가 손대지 않은 빈 문서면 그 자리를 쓴다.
    // 다른 칸에도 띄운 빈 문서는 그 칸에 남겨 둔다(Vim에서 :vs 파일이 빈 창을 그대로 두듯이).
    OpenDocument BlankOrNewDocument() =>
        CurrentDocument.IsBlank && _editorPanes.Count(pane => pane.Document == CurrentDocument) == 1
            ? CurrentDocument
            : AddDocument(new DocumentState(new TextDocument()));

    OpenDocument? FindDocument(string path) =>
        _documents.Items.FirstOrDefault(document => document.Path is { } open && FileTree.SamePath(open, path));

    // 편집기에 문서를 올린다. 내린 문서의 커서, 접힘, 구역만 보기, 실행 취소 기록은 그대로 남는다.
    void ShowDocument(OpenDocument document)
    {
        if (document == CurrentDocument) return;

        // 찾기 창의 후보는 지금 문서의 것이므로 다른 문서로 가면 닫는다.
        if (IsPickerOpen) ClosePicker();

        // 조합 중인 글자가 다른 문서로 들어가지 않게 지금 문서에 넣는다.
        _focused.Composition.Commit();
        SaveRecoveryCopy();
        _recoveryTimer.Stop();
        CurrentDocument = document;
        _documents.Use(document);
        Buffer.Switch(document.State);
        _vim?.AfterDocumentSwitch();
        AfterDocumentShown();
    }

    // 사용자가 다른 문서로 갈 때. Ctrl+O로 돌아올 수 있다.
    void GoToDocument(OpenDocument document)
    {
        if (document == CurrentDocument) return;

        _vim?.RecordJump();
        ShowDocument(document);
    }

    void AfterDocumentShown()
    {
        ScheduleSessionSave();
        UpdateTitle();
        MapDocFolder();
        ScheduleRender();
        RefreshSidebarDocument();
        if (!IsFindOpen) return;

        _findCurrent = -1;
        UpdateFindResults(jumpFromOrigin: false);
    }

    void SetDocument(string? path, string text)
    {
        CurrentDocument.Path = path;
        CurrentDocument.Newline = text.Contains("\r\n") ? "\r\n" : "\n";
        Buffer.Load(text);

        CurrentDocument.SavedText = Editor.Text;
        CurrentDocument.BaseHash = path is null ? null : RecoveryStore.Hash(text);
        ScheduleRecoveryCopy();
        _vim?.Reset();
        AfterDocumentShown();
    }

    void OpenNewDocument()
    {
        if (CurrentDocument.IsBlank) return;

        _vim?.RecordJump();
        ShowDocument(AddDocument(new DocumentState(new TextDocument())));
    }

    void OpenFile(string path)
    {
        _vim?.RecordJump();
        if (OpenPath(path) is { } problem) MessageBox.Show(this, problem, AppName, MessageBoxButton.OK, MessageBoxImage.Warning);
    }

    // 파일을 연다. 이미 열려 있으면 그 문서로 간다. 열지 못한 이유가 있으면 돌려준다.
    string? OpenPath(string path)
    {
        string? text;
        try
        {
            path = Path.GetFullPath(path);
            if (FindDocument(path) is { } open)
            {
                ShowDocument(open);
                return null;
            }
            text = TextFile.Read(path);
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or ArgumentException or NotSupportedException)
        {
            return $"파일을 열 수 없습니다. {ex.Message}";
        }

        // 다른 인코딩을 열어 저장하면 원본이 망가질 수 있다.
        if (text is null) return "UTF-8 텍스트 파일이 아니라 열지 않았습니다.";

        ShowDocument(BlankOrNewDocument());
        SetDocument(path, text);
        _recentFiles.Add(path);
        return null;
    }

    // Vim의 :e처럼, 없는 파일이면 그 이름의 빈 문서를 연다. 파일은 저장할 때 생긴다.
    string? OpenOrCreate(string path)
    {
        string full;
        try
        {
            full = Path.GetFullPath(path);
        }
        catch (Exception ex) when (ex is ArgumentException or NotSupportedException or PathTooLongException)
        {
            return $"파일을 열 수 없습니다. {ex.Message}";
        }
        if (File.Exists(full) || Directory.Exists(full) || FindDocument(full) is not null) return OpenPath(full);

        ShowDocument(BlankOrNewDocument());
        SetDocument(full, "");
        return null;
    }

    bool Save() => Save(CurrentDocument);

    bool Save(OpenDocument document) => document.Path is null ? SaveAs(document) : WriteFile(document, document.Path);

    bool SaveAs() => SaveAs(CurrentDocument);

    bool SaveAs(OpenDocument document)
    {
        // 어느 글을 저장하는지 보이도록 그 문서를 올린다.
        ShowDocument(document);
        var dialog = new SaveFileDialog
        {
            Filter = FileFilter,
            DefaultExt = ".md",
            FileName = document.Path is null ? "제목 없음.md" : Path.GetFileName(document.Path),
            // 처음 저장하는 글은 글 폴더에 둔다.
            InitialDirectory = document.Path is null ? NotesFolder.Ensure() : Path.GetDirectoryName(document.Path) ?? "",
        };
        if (dialog.ShowDialog(this) != true) return false;

        // 다른 문서에 열려 있는 파일을 덮어쓰면 그 문서의 글과 파일이 어긋난다.
        if (FindDocument(dialog.FileName) is { } taken && taken != document)
        {
            MessageBox.Show(this, $"'{taken.Name}'은 다른 문서로 열려 있어 덮어쓰지 않았습니다. 그 문서를 먼저 닫으세요.", AppName,
                MessageBoxButton.OK, MessageBoxImage.Warning);
            return false;
        }
        return WriteFile(document, dialog.FileName);
    }

    bool WriteFile(OpenDocument document, string path)
    {
        var text = document.State.Document.Text;

        // 편집 중 섞인 줄바꿈을 원래 파일의 방식(LF 또는 CRLF)으로 맞춘다.
        var content = text.Replace("\r\n", "\n");
        if (document.Newline == "\r\n") content = content.Replace("\n", "\r\n");

        try
        {
            if (Path.GetDirectoryName(path) is { } folder) Directory.CreateDirectory(folder);
            File.WriteAllText(path, content);
        }
        catch (Exception ex)
        {
            ShowError("파일을 저장할 수 없습니다.", ex);
            return false;
        }

        if (path != document.Path)
        {
            document.Path = path;
            _recentFiles.Add(path);
            if (document == CurrentDocument)
            {
                MapDocFolder();
                ScheduleRender();
                RefreshSidebarDocument();
            }
        }
        document.SavedText = text;
        document.BaseHash = RecoveryStore.Hash(text);
        document.Recovery.Clear();
        if (document == CurrentDocument) MapDocFolder();
        UpdateTitle();
        return true;
    }

    // 저장하지 않은 변경이 있으면 저장 여부를 묻는다. 하던 동작을 계속해도 되면 true.
    bool ConfirmDiscard(OpenDocument document)
    {
        if (!document.IsDirty) return true;

        // 어느 글을 묻는지 보이도록 그 문서를 올린다.
        ShowDocument(document);
        var answer = MessageBox.Show(this, $"변경 내용을 '{document.Name}'에 저장할까요?", AppName,
            MessageBoxButton.YesNoCancel, MessageBoxImage.Warning);
        return answer switch
        {
            MessageBoxResult.Yes => Save(document),
            MessageBoxResult.No => true,
            _ => false,
        };
    }

    void CloseDocument(OpenDocument document)
    {
        if (ConfirmDiscard(document)) RemoveDocument(document);
    }

    // 지금 문서 말고 모두 닫는다(Doom의 SPC b O). 저장하지 않은 문서는 하나씩 묻고, 취소하면 거기서 멈춘다.
    void CloseOtherDocuments()
    {
        var keep = CurrentDocument;
        var closed = CloseDocuments(_documents.Items.Where(document => document != keep).ToList());
        if (!keep.State.IsClosed && CurrentDocument != keep) ShowDocument(keep);
        _vim?.ShowMessage(closed.Count == 0 ? "닫을 다른 문서가 없습니다." : $"다른 문서 {closed.Count}개를 닫았습니다.");
    }

    // 모든 문서를 닫는다(Doom의 SPC b K). 다 닫으면 빈 문서가 남는다.
    void CloseAllDocuments()
    {
        var closed = CloseDocuments(_documents.Items.ToList());
        _vim?.ShowMessage($"문서 {closed.Count}개를 닫았습니다.");
    }

    // 차례대로 닫고 닫은 문서를 돌려준다. 저장할지 물었을 때 취소하면 남은 문서는 그대로 둔다.
    List<OpenDocument> CloseDocuments(List<OpenDocument> documents)
    {
        var closed = new List<OpenDocument>();
        foreach (var document in documents)
        {
            if (!ConfirmDiscard(document)) break;
            RemoveDocument(document);
            closed.Add(document);
        }
        return closed;
    }

    // 묻지 않고 문서를 닫는다. 마지막 문서면 빈 문서가 그 자리에 온다.
    void RemoveDocument(OpenDocument document)
    {
        if (document == CurrentDocument) ShowDocument(_documents.Other ?? AddDocument(new DocumentState(new TextDocument())));

        // 다른 칸에 띄운 문서도 내리고 바로 전에 보던 문서를 띄운다. 칸은 닫지 않는다.
        foreach (var pane in _editorPanes.Where(pane => pane.Document == document))
        {
            ShowInPane(pane, _documents.ByRecentUse().First(other => other != document));
        }

        document.State.IsClosed = true;
        document.Recovery.Clear();
        document.Recovery.Dispose();
        _documents.Remove(document);
        UpdateTabs();
        ScheduleSessionSave();
    }

    void CycleDocument(int direction)
    {
        if (_documents.Next(direction) is { } next) GoToDocument(next);
        else _vim?.ShowMessage("열린 문서가 하나뿐입니다.");
    }

    void GoToOtherDocument()
    {
        if (_documents.Other is { } other) GoToDocument(other);
        else _vim?.ShowMessage("열린 문서가 하나뿐입니다.");
    }

    // 막지 않고 알린다. Vim 상태 표시줄이 없으면 작은 창으로 알린다.
    void ShowNotice(string message)
    {
        if (_vim is not null) _vim.ShowMessage(message);
        else MessageBox.Show(this, message, AppName, MessageBoxButton.OK, MessageBoxImage.Information);
    }

    void ShowError(string message, Exception ex) =>
        MessageBox.Show(this, $"{message}\n{ex.Message}", AppName, MessageBoxButton.OK, MessageBoxImage.Error);

    static int LoadFontSize()
    {
        try
        {
            if (int.TryParse(File.ReadAllText(FontSizeFile), out var size)) return Math.Clamp(size, MinFontSize, MaxFontSize);
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
        {
            // 저장된 크기를 못 읽으면 기본 크기로 시작한다.
        }
        return DefaultFontSize;
    }

    void SetFontSize(int size)
    {
        _fontSize = Math.Clamp(size, MinFontSize, MaxFontSize);
        ApplyFontSize();
        ApplyZenLayout();
        RenderPreview();
        QueueVimCursorUpdate();
        SaveSetting(FontSizeFile, _fontSize.ToString());
    }

    void ApplyFontSize()
    {
        foreach (var pane in _editorPanes) pane.SetFontSize(_fontSize);
    }

    static void SaveSetting(string file, string value)
    {
        try
        {
            Directory.CreateDirectory(DataFolder);
            File.WriteAllText(file, value);
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
        {
            // 설정을 기억하지 못해도 편집에는 지장이 없다.
        }
    }

    // 켜고 끄는 설정. 파일이 없으면 missing이다.
    static bool LoadOnOff(string file, bool missing = true)
    {
        try
        {
            return File.ReadAllText(file).Trim() switch
            {
                "on" => true,
                "off" => false,
                _ => missing,
            };
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
        {
            return missing;
        }
    }

    void TogglePreview_Executed(object sender, ExecutedRoutedEventArgs e) => TogglePreview();

    void ToggleLineNumbers_Executed(object sender, ExecutedRoutedEventArgs e) => SetLineNumbers(!_showLineNumbers, _showRelativeLineNumbers);

    void ToggleRelativeLineNumbers_Executed(object sender, ExecutedRoutedEventArgs e) => SetLineNumbers(_showLineNumbers, !_showRelativeLineNumbers);

    // 줄 번호(Vim의 number)와 상대 줄 번호(relativenumber). 둘은 따로 켜고 끄며, 다음 실행에도 기억한다.
    void SetLineNumbers(bool number, bool relative)
    {
        ShowLineNumbers(number, relative);
        SaveSetting(LineNumbersFile, number ? "on" : "off");
        SaveSetting(RelativeLineNumbersFile, relative ? "on" : "off");
        _vim?.ShowMessage((number, relative) switch
        {
            (true, true) => "줄 번호와 상대 줄 번호를 보여 줍니다.",
            (true, false) => "줄 번호를 보여 줍니다.",
            (false, true) => "상대 줄 번호를 보여 줍니다.",
            _ => "줄 번호를 감춥니다.",
        });
    }

    void ShowLineNumbers(bool number, bool relative)
    {
        (_showLineNumbers, _showRelativeLineNumbers) = (number, relative);
        foreach (var pane in _editorPanes) pane.LineNumbers.Set(number, relative);
        LineNumbersMenuItem.IsChecked = number;
        RelativeLineNumbersMenuItem.IsChecked = relative;
    }

    void ToggleHeadingSize_Executed(object sender, ExecutedRoutedEventArgs e) => ToggleHeadingSize();

    void ToggleHideMarkup_Executed(object sender, ExecutedRoutedEventArgs e) => ToggleHideMarkup();

    void ToggleHeadingSize()
    {
        var on = !_scaleHeadings;
        ShowEditorLook(on, _hideMarkup);
        SaveSetting(HeadingSizeFile, on ? "on" : "off");
        _vim?.ShowMessage(on ? "제목을 크게 보여 줍니다." : "제목을 본문 크기로 보여 줍니다.");
    }

    void ToggleHideMarkup()
    {
        var on = !_hideMarkup;
        ShowEditorLook(_scaleHeadings, on);
        SaveSetting(HideMarkupFile, on ? "on" : "off");
        _vim?.ShowMessage(on ? "커서가 없는 줄의 꾸밈 기호를 숨깁니다." : "꾸밈 기호를 모두 보여 줍니다.");
    }

    // 제목 크기와 꾸밈 기호 숨기기. 화면에만 그리므로 파일은 그대로다.
    void ShowEditorLook(bool scaleHeadings, bool hideMarkup)
    {
        (_scaleHeadings, _hideMarkup) = (scaleHeadings, hideMarkup);
        foreach (var pane in _editorPanes) pane.SetLook(scaleHeadings, hideMarkup);
        HeadingSizeMenuItem.IsChecked = scaleHeadings;
        HideMarkupMenuItem.IsChecked = hideMarkup;
    }

    void TogglePreviewFollow_Executed(object sender, ExecutedRoutedEventArgs e) => TogglePreviewFollow();

    void TogglePreviewFollowPlace_Executed(object sender, ExecutedRoutedEventArgs e) => TogglePreviewFollowPlace();

    void SetPreviewFollow_Executed(object sender, ExecutedRoutedEventArgs e)
    {
        switch (e.Parameter as string)
        {
            case "off": SetPreviewFollow(false, _previewFollowsAtTop); break;
            case "same": SetPreviewFollow(true, false); break;
            case "top": SetPreviewFollow(true, true); break;
        }
    }

    // Space t s는 따라가기를 켜고 끈다. 다시 켜면 마지막으로 쓰던 방식으로 따라간다.
    void TogglePreviewFollow() => SetPreviewFollow(!_previewFollows, _previewFollowsAtTop);

    // Space t S는 커서 줄을 편집기와 같은 높이에 둘지 맨 위에 둘지 바꾼다. 꺼져 있었으면 켠다.
    void TogglePreviewFollowPlace() => SetPreviewFollow(true, !_previewFollowsAtTop);

    // 미리보기가 커서를 따라가는 방식. 끄면 미리보기를 굴려 둔 자리에 그대로 두고, 켜면 바로 커서로 간다.
    // 켰을 때 커서 줄은 편집기에서와 같은 높이나 미리보기 맨 위에 둔다. 다음 실행에도 기억한다.
    void SetPreviewFollow(bool follows, bool atTop)
    {
        var wasFollowing = _previewFollows;
        _previewFollows = follows;
        _previewFollowsAtTop = atTop;
        UpdatePreviewFollowMenu();
        SaveSetting(PreviewFollowFile, follows ? "on" : "off");
        SaveSetting(PreviewFollowTopFile, atTop ? "on" : "off");
        if (follows) PostCaret();

        // 페이지가 기억한 커서를 지운다. 그러지 않으면 그림을 불러올 때 그 자리로 굴러간다.
        else if (wasFollowing && ShownPane.Ready) ShownPane.Core!.PostWebMessageAsJson("null");
        _vim?.ShowMessage(!follows ? "미리보기가 커서를 따라가지 않습니다."
            : atTop ? "미리보기가 커서 줄을 맨 위에 두고 따라갑니다."
            : "미리보기가 커서를 편집기와 같은 높이에서 따라갑니다.");
        Editor.Focus();
    }

    void UpdatePreviewFollowMenu()
    {
        PreviewFollowOffMenuItem.IsChecked = !_previewFollows;
        PreviewFollowSameMenuItem.IsChecked = _previewFollows && !_previewFollowsAtTop;
        PreviewFollowTopMenuItem.IsChecked = _previewFollows && _previewFollowsAtTop;
    }

    // 좁은 화면에서 글 쓰는 칸을 넓힌다. 다음 실행에도 기억한다. 집중 모드 중에는 나갈 때 적용한다.
    void TogglePreview()
    {
        SetPreviewShown(!_previewShown);
        SaveSetting(PreviewFile, _previewShown ? "on" : "off");
        _vim?.ShowMessage(_previewShown ? "미리보기를 켰습니다." : "미리보기를 껐습니다.");
        Editor.Focus();
    }

    void SetPreviewShown(bool shown)
    {
        _previewShown = shown;
        PreviewMenuItem.IsChecked = shown;
        if (_isZen) return;

        PlacePreview();
    }

    void ShowPreviewColumn(bool shown)
    {
        if (shown)
        {
            PreviewColumn.MinWidth = 200;
            PreviewColumn.Width = _previewWidthBeforeHiding;
        }
        else
        {
            if (PreviewColumn.Width.Value > 0) _previewWidthBeforeHiding = PreviewColumn.Width;
            PreviewColumn.MinWidth = 0;
            PreviewColumn.Width = new GridLength(0);
        }
        PreviewSplitter.Visibility = shown ? Visibility.Visible : Visibility.Collapsed;
        Preview.Visibility = shown ? Visibility.Visible : Visibility.Collapsed;
    }

    static bool LoadVimMode()
    {
        try
        {
            return File.ReadAllText(VimModeFile).Trim() == "on";
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
        {
            return false;
        }
    }

    void SetVimMode(bool enabled)
    {
        VimMenuItem.IsChecked = enabled;
        VimBar.Visibility = enabled ? Visibility.Visible : Visibility.Collapsed;
        if (enabled)
        {
            _vim = new VimMode(Buffer, this);
            _vim.Changed += UpdateVimStatus;
        }
        else
        {
            _vim = null;
            CloseCommandLine();
            foreach (var pane in _editorPanes)
            {
                pane.Buffer.Highlight(null);
                pane.Editor.TextArea.Caret.CaretBrush = null;
            }
        }
        UpdateVimStatus();
    }

    void VimMenuItem_Click(object sender, RoutedEventArgs e)
    {
        SetVimMode(VimMenuItem.IsChecked);
        SaveSetting(VimModeFile, VimMenuItem.IsChecked ? "on" : "off");
        Editor.Focus();
    }

    void UpdateVimStatus()
    {
        if (_vim is not null)
        {
            // Insert에서는 평소 커서를, 그 밖에서는 글자를 덮는 네모 커서를 보여 준다.
            Editor.TextArea.Caret.CaretBrush = _vim.State == VimState.Insert ? null : Brushes.Transparent;
            VimStatus.Text = string.Join("   ", new[] { _vim.ModeLabel, _vim.PendingKeys, _vim.Message }.Where(part => part.Length > 0));
        }
        UpdateKeyHint();
        QueueVimCursorUpdate();
    }

    void QueueVimCursorUpdate()
    {
        if (_vimCursorQueued) return;

        _vimCursorQueued = true;
        Dispatcher.BeginInvoke(UpdateVimCursor, DispatcherPriority.Loaded);
    }

    void UpdateVimCursor()
    {
        _vimCursorQueued = false;

        // Ctrl+Z처럼 Vim 밖에서 글이 바뀌었으면 커서부터 맞춘다. 마우스로 고르는 중에는 건드리지 않는다.
        if (Mouse.LeftButton != MouseButtonState.Pressed) _vim?.SyncFromEditor();

        if (CaretIndex() != _followedCaret) PostCaret();
        foreach (var pane in _editorPanes) pane.LineNumbers.CaretMoved();

        // Vim 입력 모드에서는 커서 줄의 제목도 본문 크기로 보여 준다. 일반 모드로 돌아오면 다시 키운다.
        _focused.ShowRawLine(_vim is { State: VimState.Insert } ? Editor.TextArea.Caret.Line : 0);

        // 네모 커서는 지금 칸에만 그린다.
        var cursor = _focused.VimCursor;
        var text = Buffer.Text;
        var index = _vim is { State: not VimState.Insert } ? Math.Min(_vim.Cursor, text.Length) : -1;
        var rect = index >= 0 ? Buffer.CharacterRect(index) : Rect.Empty;
        if (rect.IsEmpty || rect.Bottom <= 0 || rect.Top >= Editor.ActualHeight)
        {
            cursor.Visibility = Visibility.Collapsed;
            return;
        }

        var width = Editor.FontSize * 0.6;
        if (index < text.Length && text[index] is not ('\r' or '\n'))
        {
            var next = Buffer.CharacterRect(index + 1);
            if (Math.Abs(next.Top - rect.Top) < 1 && next.Left > rect.Left) width = next.Left - rect.Left;
        }

        cursor.Margin = new Thickness(rect.Left, rect.Top, 0, 0);
        cursor.Width = width;
        cursor.Height = rect.Height;
        cursor.Visibility = Visibility.Visible;
    }

    bool IsSidebarOpen => SidebarPanel.Visibility == Visibility.Visible;

    void ToggleSidebar()
    {
        if (IsSidebarOpen) CloseSidebar();
        else OpenSidebar();
    }

    void OpenSidebar()
    {
        var tree = _sidebar.Tree;
        var path = CurrentDocument.Path;
        tree.Current = path;

        // 켠 뒤 처음 열 때는 작업 폴더(마지막으로 보던 맨 위 폴더)에서 시작한다. 보는 파일이 작업 폴더 밖에
        // 있어 사이드바에 보이지 않으면, 그 파일을 기준으로 다시 고른다(ScopeFor).
        if (path is null)
        {
            if (tree.Root.Length == 0) tree.SetRoot(LastSidebarRoot());
            else tree.Refresh();
        }
        else if (tree.Root.Length == 0 || !tree.Reveal(path))
        {
            tree.SetRoot(ScopeFor(Path.GetDirectoryName(path)!));
            tree.Reveal(path);
        }

        SidebarColumn.MinWidth = 120;
        SidebarColumn.Width = new GridLength(_sidebarWidth);
        SidebarSplitterColumn.Width = GridLength.Auto;
        SidebarPanel.Visibility = Visibility.Visible;
        SyncSidebar();
        SidebarList.UpdateLayout();
        if (SidebarList.SelectedItem is { } selected) SidebarList.ScrollIntoView(selected);
        SidebarList.Focus();
        ScheduleSessionSave();
    }

    void CloseSidebar()
    {
        _sidebarWidth = SidebarColumn.ActualWidth;
        CloseSidebarPrompt();
        SidebarPanel.Visibility = Visibility.Collapsed;
        SidebarColumn.MinWidth = 0;
        SidebarColumn.Width = new GridLength(0);
        SidebarSplitterColumn.Width = new GridLength(0);
        Editor.Focus();
        ScheduleSessionSave();
    }

    // 기억한 곳을 못 읽거나 그 폴더가 없어졌으면 글 폴더에서 시작한다.
    static string LastSidebarRoot() => SavedSidebarRoot() ?? NotesFolder.Ensure();

    // 작업 폴더: 사이드바의 맨 위 폴더. 사이드바를 아직 열지 않았으면 마지막으로 보던 곳, 처음이면 글 폴더다.
    // 사이드바, 파일 찾기, 폴더 검색, /로 시작하는 링크가 모두 이 폴더를 기준으로 한다.
    string WorkFolder() => _sidebar.Tree.Root.Length > 0 ? _sidebar.Tree.Root : LastSidebarRoot();

    // folder에 있는 파일의 기준 폴더. 작업 폴더 안이면 작업 폴더이고, 밖이면 대신할 곳을 고른다:
    // Git 저장소 안이면 그 맨 위(.git이 있는 곳), 아니면 그 파일의 폴더다. 화면에는 작업 폴더라는 말만 쓴다.
    string ScopeFor(string folder)
    {
        var work = WorkFolder();
        return FileTree.IsInside(FileTree.Normalize(folder), work) ? work : FileTree.ProjectRoot(folder);
    }

    // 마지막으로 보던 사이드바의 맨 위 폴더. 없거나 지워졌으면 null.
    static string? SavedSidebarRoot()
    {
        try
        {
            var saved = File.ReadAllText(SidebarRootFile).Trim();
            if (saved.Length > 0 && Directory.Exists(saved)) return FileTree.Normalize(saved);
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
        {
        }
        return null;
    }

    void RefreshSidebarDocument()
    {
        _sidebar.Tree.Current = CurrentDocument.Path;
        if (!IsSidebarOpen) return;

        _sidebar.Tree.Refresh();
        SyncSidebar();
    }

    // 폴더를 펴고 접어도 스크롤이 튀지 않도록 달라진 줄만 바꾼다.
    void SyncSidebar()
    {
        var tree = _sidebar.Tree;
        var hadFocus = SidebarList.IsKeyboardFocusWithin;
        var items = tree.Items;
        var first = 0;
        while (first < items.Count && first < _sidebarItems.Count && items[first] == _sidebarItems[first]) first++;

        var oldEnd = _sidebarItems.Count;
        var newEnd = items.Count;
        while (oldEnd > first && newEnd > first && items[newEnd - 1] == _sidebarItems[oldEnd - 1])
        {
            oldEnd--;
            newEnd--;
        }

        _syncingSidebar = true;
        for (var i = oldEnd - 1; i >= first; i--) _sidebarItems.RemoveAt(i);
        for (var i = first; i < newEnd; i++) _sidebarItems.Insert(i, items[i]);
        SidebarList.SelectedIndex = tree.Selected;
        _syncingSidebar = false;

        if (SidebarList.SelectedItem is { } selected) SidebarList.ScrollIntoView(selected);
        if (hadFocus && !SidebarList.IsKeyboardFocusWithin && IsSidebarOpen) SidebarList.Focus();

        SidebarStatus.Text = _sidebar.Message;
        SidebarStatus.Visibility = _sidebar.Message.Length > 0 ? Visibility.Visible : Visibility.Collapsed;
        if (tree.Root.Length > 0) SaveSetting(SidebarRootFile, tree.Root);
    }

    void CloseSidebarPrompt()
    {
        _sidebarAccept = null;
        SidebarPrompt.Visibility = Visibility.Collapsed;
        SidebarInput.Visibility = Visibility.Collapsed;
    }

    void SidebarList_PreviewKeyDown(object sender, KeyEventArgs e) =>
        e.Handled = _sidebar.OnKeyDown(RealKey(e), Keyboard.Modifiers);

    void SidebarList_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (!_syncingSidebar && SidebarList.SelectedIndex >= 0) _sidebar.Tree.Select(SidebarList.SelectedIndex);
    }

    // 폴더는 펴고 접고, 파일은 연다. ▸ ▾를 두 번 누른 것은 한 번씩 따로 받았으므로 넘긴다.
    void SidebarList_MouseDoubleClick(object sender, MouseButtonEventArgs e)
    {
        if (e.OriginalSource is TextBlock { Tag: "arrow" }) return;
        if (e.OriginalSource is DependencyObject source && ItemsControl.ContainerFromElement(SidebarList, source) is ListBoxItem item)
        {
            _sidebar.DoubleClick(SidebarList.ItemContainerGenerator.IndexFromContainer(item));
        }
    }

    // 폴더 이름 앞의 ▸ ▾를 누르면 펴고 접는다.
    void SidebarArrow_MouseLeftButtonDown(object sender, MouseButtonEventArgs e)
    {
        if (sender is not FrameworkElement { DataContext: FileTreeItem { IsDirectory: true, Depth: > 0 } item }) return;
        var index = _sidebar.Tree.Items.IndexOf(item);
        if (index < 0) return;
        _sidebar.ClickArrow(index);
        SidebarList.Focus();
        e.Handled = true;
    }

    // 메뉴의 Tag는 사이드바에서 누를 키다. 맨 위 폴더를 바꾸는 두 명령은 Alt+Shift 키라 따로 넘긴다.
    void SidebarMenu_Click(object sender, RoutedEventArgs e)
    {
        var keys = (string)((MenuItem)sender).Tag;
        if (keys is "Alt+Shift+H" or "Alt+Shift+L") _sidebar.OnKeyDown(keys[^1] == 'H' ? Key.H : Key.L, ModifierKeys.Alt | ModifierKeys.Shift);
        else foreach (var c in keys) _sidebar.Process(c);
    }

    void SidebarInput_PreviewKeyDown(object sender, KeyEventArgs e)
    {
        var key = RealKey(e);
        if (key != Key.Return && key != Key.Escape) return;

        var accept = _sidebarAccept;
        var input = SidebarInput.Text;
        CloseSidebarPrompt();
        SidebarList.Focus();
        if (key == Key.Return) accept?.Invoke(input);
        e.Handled = true;
    }

    void ToggleSidebar_Executed(object sender, ExecutedRoutedEventArgs e) => ToggleSidebar();

    string? IFileSidebarHost.OpenDocument(string path)
    {
        _vim?.RecordJump();
        var problem = OpenPath(path);
        if (problem is null) Editor.Focus();
        return problem;
    }

    void IFileSidebarHost.CloseSidebar() => CloseSidebar();

    void IFileSidebarHost.FocusEditor() => Editor.Focus();

    void IFileSidebarHost.AskForText(string label, string initial, int selectionLength, Action<string> accept)
    {
        _sidebarAccept = accept;
        SidebarPrompt.Text = label;
        SidebarPrompt.Visibility = Visibility.Visible;
        SidebarInput.Text = initial;
        SidebarInput.Visibility = Visibility.Visible;
        SidebarInput.Select(0, selectionLength);
        SidebarInput.Focus();
    }

    // 지우는 파일이나 폴더에 든 문서를 모두 묻는다.
    bool IFileSidebarHost.BeforeDeleting(string path) =>
        _documents.Items.Where(document => document.IsInside(path)).ToList().All(ConfirmDiscard);

    void IFileSidebarHost.AfterDeleted(string path)
    {
        foreach (var document in _documents.Items.Where(document => document.IsInside(path)).ToList()) RemoveDocument(document);
    }

    void IFileSidebarHost.DocumentMoved(string from, string to)
    {
        foreach (var document in _documents.Items.Where(document => document.IsInside(from)))
        {
            document.Path = to + document.Path![from.Length..];

            // 복구 정보에 경로가 들어 있다.
            SaveRecoveryCopy(document);
        }
        _sidebar.Tree.Current = CurrentDocument.Path;
        UpdateTitle();
        MapDocFolder();
        ScheduleRender();
    }

    bool IFileSidebarHost.SendToTrash(string path)
    {
        if (TestTrashFolder is null) return RecycleBin.Send(path);

        Directory.CreateDirectory(TestTrashFolder);
        var target = Path.Combine(TestTrashFolder, Path.GetFileName(path));
        if (Directory.Exists(path)) Directory.Move(path, target);
        else File.Move(path, target);
        return true;
    }

    void IFileSidebarHost.CopyText(string text) => ((IVimHost)this).WriteClipboard(text);

    void IFileSidebarHost.ShowKeys() => OpenKeySearch();

    void IVimHost.ToggleSidebar() => ToggleSidebar();

    void IVimHost.SetLineNumbers(bool? number, bool? relative) => SetLineNumbers(number ?? _showLineNumbers, relative ?? _showRelativeLineNumbers);

    bool IVimHost.FocusSidebar()
    {
        if (!IsSidebarOpen) return false;

        SidebarList.Focus();
        return true;
    }

    bool IVimHost.IsDirty => IsDirty;

    bool IVimHost.Save() => Save();

    // :q는 지금 문서를 닫고, 마지막 문서면 창을 닫는다.
    void IVimHost.CloseWindow(bool discardChanges)
    {
        // 칸을 나누었으면 지금 칸만 닫는다. 문서는 문서 목록에 남는다.
        if (ClosePane()) return;

        if (_documents.Items.Count > 1)
        {
            RemoveDocument(CurrentDocument);
            return;
        }

        if (discardChanges) CurrentDocument.SavedText = Editor.Text;
        Close();
    }

    void IVimHost.Run(HostCommand command)
    {
        switch (command)
        {
            case HostCommand.FindFile: PickFile(); break;
            case HostCommand.RecentFiles: PickRecentFile(); break;
            case HostCommand.SearchFolder: PickFolderSearch(); break;
            case HostCommand.Headings: PickHeading(); break;
            case HostCommand.SearchLines: PickLine(); break;
            case HostCommand.Documents: PickDocument(); break;
            case HostCommand.OtherDocument: GoToOtherDocument(); break;
            case HostCommand.NextDocument: CycleDocument(1); break;
            case HostCommand.PreviousDocument: CycleDocument(-1); break;
            case HostCommand.CloseDocument: CloseDocument(CurrentDocument); break;
            case HostCommand.CloseOtherDocuments: CloseOtherDocuments(); break;
            case HostCommand.CloseAllDocuments: CloseAllDocuments(); break;
            case HostCommand.DiscardDocument: RemoveDocument(CurrentDocument); break;
            case HostCommand.NewDocument: OpenNewDocument(); break;
            case HostCommand.InsertLink: InsertLink(); break;
            case HostCommand.FindReplace: OpenFind(replace: true); break;
            case HostCommand.ToggleZen: ToggleZen(fullscreen: false); break;
            case HostCommand.ToggleZenFullscreen: ToggleZen(fullscreen: true); break;
            case HostCommand.SaveAs: SaveAs(); break;
            case HostCommand.KeySearch: OpenKeySearch(); break;
            case HostCommand.TogglePreview: TogglePreview(); break;
            case HostCommand.TogglePreviewFollow: TogglePreviewFollow(); break;
            case HostCommand.TogglePreviewFollowPlace: TogglePreviewFollowPlace(); break;
            case HostCommand.ToggleLineNumbers: SetLineNumbers(!_showLineNumbers, _showRelativeLineNumbers); break;
            case HostCommand.ToggleRelativeLineNumbers: SetLineNumbers(_showLineNumbers, !_showRelativeLineNumbers); break;
            case HostCommand.ToggleHeadingSize: ToggleHeadingSize(); break;
            case HostCommand.ToggleHideMarkup: ToggleHideMarkup(); break;
            case HostCommand.TogglePreviewWindow: TogglePreviewWindow(); break;
            case HostCommand.PickTheme: PickTheme(); break;
            case HostCommand.Quit: Close(); break;
        }
    }

    string? IVimHost.FollowLink(string target) => FollowLink(target);

    string? IVimHost.OpenPath(string path)
    {
        _vim?.RecordJump();
        // 제목 없는 글에서 :e로 연 상대 경로는 글 폴더 기준이다.
        var folder = CurrentDocument.Path is { } current ? Path.GetDirectoryName(current)! : NotesFolder.Ensure();
        return OpenOrCreate(Path.Combine(folder, path));
    }

    void IVimHost.SwitchTo(DocumentState document)
    {
        if (_documents.Items.FirstOrDefault(open => open.State == document) is { } found) ShowDocument(found);
    }

    void IVimHost.Pick(string title, List<PickerItem> items, Action<PickerItem> accept) => Pick(title, items, accept);

    bool IVimHost.SaveAll()
    {
        var shown = CurrentDocument;
        foreach (var document in _documents.Items.Where(document => document.IsDirty).ToList())
        {
            if (!Save(document)) return false;
        }
        ShowDocument(shown);
        return true;
    }

    string? IVimHost.CloseAll(bool discardChanges)
    {
        var dirty = _documents.Items.Where(document => document.IsDirty).ToList();
        if (dirty.Count > 0 && !discardChanges)
        {
            return $"저장하지 않은 문서가 있습니다: {string.Join(", ", dirty.Select(document => document.Name))}. 저장은 :wa, 버리고 닫기는 :qa!";
        }

        foreach (var document in dirty) document.SavedText = document.State.Document.Text;
        Close();
        return null;
    }

    string? IVimHost.ReadClipboard()
    {
        try
        {
            return Clipboard.ContainsText() ? Clipboard.GetText() : null;
        }
        catch (ExternalException)
        {
            return null;
        }
    }

    void IVimHost.WriteClipboard(string text)
    {
        try
        {
            Clipboard.SetText(text);
        }
        catch (ExternalException)
        {
            // 다른 프로그램이 클립보드를 잡고 있으면 MdPad 안에서만 붙여 넣을 수 있다.
        }
    }

    void IVimHost.OpenCommandLine(char prompt)
    {
        _commandPrompt = prompt;
        VimPrompt.Text = prompt.ToString();
        VimPrompt.Visibility = Visibility.Visible;
        VimStatus.Visibility = Visibility.Collapsed;
        VimCommand.Text = "";
        VimCommand.Visibility = Visibility.Visible;

        // : 명령은 한글 입력 상태여도 영문으로 받고, 찾기는 한글을 쓸 수 있게 둔다.
        InputMethod.SetIsInputMethodEnabled(VimCommand, prompt != ':');
        VimCommand.Focus();
    }

    void CloseCommandLine()
    {
        VimPrompt.Visibility = Visibility.Collapsed;
        VimCommand.Visibility = Visibility.Collapsed;
        VimStatus.Visibility = Visibility.Visible;
        Editor.Focus();
    }

    void CancelCommandLine()
    {
        CloseCommandLine();
        if (_commandPrompt != ':') _vim?.RestoreSearch();
    }

    void VimCommand_PreviewKeyDown(object sender, KeyEventArgs e)
    {
        var key = RealKey(e);
        if (key == Key.Return)
        {
            var input = VimCommand.Text;
            CloseCommandLine();
            _vim?.ExecuteCommandLine(_commandPrompt, input);
            e.Handled = true;
        }
        else if (key == Key.Escape || (key == Key.Back && VimCommand.Text.Length == 0))
        {
            CancelCommandLine();
            e.Handled = true;
        }
        else if (_commandPrompt == ':' && e.Key == Key.ImeProcessed && Keyboard.Modifiers is ModifierKeys.None or ModifierKeys.Shift)
        {
            // 한글 입력 상태에서도 : 명령은 영문으로 받는다. 입력기가 조합하기 전에 눌린 키의 글자를 넣는다.
            var c = VimMode.ToChar(key, Keyboard.Modifiers == ModifierKeys.Shift);
            if (c == '\0') return;

            VimCommand.SelectedText = c.ToString();
            VimCommand.Select(VimCommand.SelectionStart + 1, 0);
            e.Handled = true;
        }
    }

    // / 입력 중에는 입력하는 대로 찾은 곳을 표시한다.
    void VimCommand_TextChanged(object sender, TextChangedEventArgs e)
    {
        if (VimCommand.Visibility == Visibility.Visible && _commandPrompt != ':') _vim?.PreviewSearch(VimCommand.Text, _commandPrompt == '/');
    }

    Key RealKey(KeyEventArgs e) => e.Key switch
    {
        Key.ImeProcessed => e.ImeProcessedKey != Key.ImeProcessed ? e.ImeProcessedKey : _focused.Composition.PhysicalKey(),
        Key.System => e.SystemKey,
        Key.DeadCharProcessed => e.DeadCharProcessedKey,
        _ => e.Key,
    };

    void Editor_PreviewKeyDown(object sender, KeyEventArgs e)
    {
        var key = RealKey(e);
        if (key == Key.Escape && IsFindOpen)
        {
            CloseFind();
            e.Handled = true;
            return;
        }

        if (_vim is not null)
        {
            e.Handled = _vim.OnKeyDown(key, Keyboard.Modifiers);
        }
        else if (key == Key.Tab && Keyboard.Modifiers == ModifierKeys.None)
        {
            // org-mode처럼 제목에서 Tab은 접기다. 다른 곳에서는 탭 문자를 넣는다.
            e.Handled = ToggleFoldOnHeading();
        }
        else if (key == Key.Tab && Keyboard.Modifiers == ModifierKeys.Shift)
        {
            CycleFolds();
            e.Handled = true;
        }
        else if (key == Key.W && Keyboard.Modifiers == ModifierKeys.Control)
        {
            CloseDocument(CurrentDocument);
            e.Handled = true;
        }
        else if (key == Key.Escape && _isZen)
        {
            ToggleZen(fullscreen: false);
            e.Handled = true;
        }
    }

    void Editor_PreviewTextInput(object sender, TextCompositionEventArgs e)
    {
        if (_vim is { State: not VimState.Insert }) e.Handled = true;
    }

    bool ToggleFoldOnHeading()
    {
        var text = Buffer.Text;
        var line = Outline.Locate(text, Buffer.SelectionStart).Line;
        var isHeading = Outline.Headings(text).Any(heading => heading.Line == line);
        if (!isHeading || !Buffer.Folds.Toggle(Buffer.SelectionStart)) return false;

        Buffer.Folds.MoveCaretOutOfFold();
        return true;
    }

    void ToggleFold_Executed(object sender, ExecutedRoutedEventArgs e)
    {
        Buffer.Folds.Toggle(Buffer.SelectionStart);
        AfterFolding();
    }

    void CycleFolds_Executed(object sender, ExecutedRoutedEventArgs e) => CycleFolds();

    void CycleFolds()
    {
        Buffer.Folds.CycleAll();
        AfterFolding();
    }

    void AfterFolding()
    {
        Buffer.Folds.MoveCaretOutOfFold();
        _vim?.AfterExternalEdit(enterInsert: false);
        Editor.Focus();
    }

    void ToggleNarrow_Executed(object sender, ExecutedRoutedEventArgs e)
    {
        if (Buffer.IsNarrowed)
        {
            Buffer.Widen();
        }
        else
        {
            var text = Buffer.Text;
            var line = Outline.Locate(text, Buffer.SelectionStart).Line;
            if (Outline.SectionLines(text, line, includeTrailingBlanks: false) is { } section)
            {
                var spans = Outline.LineSpans(text);
                Buffer.Narrow(spans[section.First].Start, spans[section.Last].End);
            }
        }
        Buffer.ScrollIntoView(Buffer.SelectionStart);
        _vim?.AfterExternalEdit(enterInsert: false);
        Editor.Focus();
    }

    void Editor_PreviewMouseLeftButtonUp(object sender, MouseButtonEventArgs e) =>
        Dispatcher.BeginInvoke(() => _vim?.SyncFromEditor(), DispatcherPriority.Background);

    void New_Executed(object sender, ExecutedRoutedEventArgs e) => OpenNewDocument();

    void Open_Executed(object sender, ExecutedRoutedEventArgs e)
    {
        var dialog = new OpenFileDialog { Filter = FileFilter };
        if (dialog.ShowDialog(this) == true) OpenFile(dialog.FileName);
    }

    void Save_Executed(object sender, ExecutedRoutedEventArgs e) => Save();

    void SaveAs_Executed(object sender, ExecutedRoutedEventArgs e) => SaveAs();

    void Close_Executed(object sender, ExecutedRoutedEventArgs e) => Close();

    void IncreaseFontSize_Executed(object sender, ExecutedRoutedEventArgs e) => SetFontSize(_fontSize + 1);

    void DecreaseFontSize_Executed(object sender, ExecutedRoutedEventArgs e) => SetFontSize(_fontSize - 1);

    void ResetFontSize_Executed(object sender, ExecutedRoutedEventArgs e) => SetFontSize(DefaultFontSize);

    void ToggleBold_Executed(object sender, ExecutedRoutedEventArgs e) => ToggleEmphasis(EmphasisToggle.Bold);

    void ToggleItalic_Executed(object sender, ExecutedRoutedEventArgs e) => ToggleEmphasis(EmphasisToggle.Italic);

    void ToggleEmphasis(int stars)
    {
        var hadSelection = Buffer.SelectionLength > 0;
        EmphasisToggle.Apply(Buffer, stars);
        _vim?.AfterExternalEdit(enterInsert: !hadSelection);
        Editor.Focus();
    }

    void AddHeading_Executed(object sender, ExecutedRoutedEventArgs e)
    {
        Outline.AddHeading(Buffer);
        _vim?.AfterExternalEdit(enterInsert: true);
        Editor.Focus();
    }

    void AddSibling_Executed(object sender, ExecutedRoutedEventArgs e)
    {
        Outline.AddSibling(Buffer);
        _vim?.AfterExternalEdit(enterInsert: true);
        Editor.Focus();
    }

    void AddAbove_Executed(object sender, ExecutedRoutedEventArgs e)
    {
        Outline.AddAbove(Buffer);
        _vim?.AfterExternalEdit(enterInsert: true);
        Editor.Focus();
    }

    void AddSubheading_Executed(object sender, ExecutedRoutedEventArgs e)
    {
        Outline.AddSubheading(Buffer);
        _vim?.AfterExternalEdit(enterInsert: true);
        Editor.Focus();
    }

    void AddCheckboxItem_Executed(object sender, ExecutedRoutedEventArgs e)
    {
        Outline.AddCheckboxItem(Buffer);
        _vim?.AfterExternalEdit(enterInsert: true);
        Editor.Focus();
    }

    void ToggleCheckbox_Executed(object sender, ExecutedRoutedEventArgs e)
    {
        var newEmptyItem = Outline.ToggleCheckbox(Buffer);
        _vim?.AfterExternalEdit(enterInsert: newEmptyItem);
        Editor.Focus();
    }

    void MoveUp_Executed(object sender, ExecutedRoutedEventArgs e) => MoveBlock(() => Outline.Move(Buffer, -1));

    void MoveDown_Executed(object sender, ExecutedRoutedEventArgs e) => MoveBlock(() => Outline.Move(Buffer, 1));

    void MoveLineUp_Executed(object sender, ExecutedRoutedEventArgs e) => MoveBlock(() => Outline.MoveLines(Buffer, -1));

    void MoveLineDown_Executed(object sender, ExecutedRoutedEventArgs e) => MoveBlock(() => Outline.MoveLines(Buffer, 1));

    void MoveBlock(Func<bool> move)
    {
        move();
        _vim?.AfterExternalEdit(enterInsert: false);
        Editor.Focus();
    }

    void ToggleListItem_Executed(object sender, ExecutedRoutedEventArgs e)
    {
        var newEmptyItem = Outline.ToggleListItem(Buffer);
        _vim?.AfterExternalEdit(enterInsert: newEmptyItem);
        Editor.Focus();
    }

    void ToggleHeading_Executed(object sender, ExecutedRoutedEventArgs e)
    {
        var newEmptyHeading = Outline.ToggleHeading(Buffer);
        _vim?.AfterExternalEdit(enterInsert: newEmptyHeading);
        Editor.Focus();
    }

    void Promote_Executed(object sender, ExecutedRoutedEventArgs e) => ChangeLevel(-1, withChildren: false);

    void Demote_Executed(object sender, ExecutedRoutedEventArgs e) => ChangeLevel(1, withChildren: false);

    void PromoteWithChildren_Executed(object sender, ExecutedRoutedEventArgs e) => ChangeLevel(-1, withChildren: true);

    void DemoteWithChildren_Executed(object sender, ExecutedRoutedEventArgs e) => ChangeLevel(1, withChildren: true);

    void ChangeLevel(int delta, bool withChildren)
    {
        Outline.ChangeLevel(Buffer, delta, withChildren);
        _vim?.AfterExternalEdit(enterInsert: false);
        Editor.Focus();
    }

    void Find_Executed(object sender, ExecutedRoutedEventArgs e) => OpenFind(replace: false);

    void FindReplace_Executed(object sender, ExecutedRoutedEventArgs e) => OpenFind(replace: true);

    void FindFile_Executed(object sender, ExecutedRoutedEventArgs e) => PickFile();

    void RecentFiles_Executed(object sender, ExecutedRoutedEventArgs e) => PickRecentFile();

    void SearchFolder_Executed(object sender, ExecutedRoutedEventArgs e) => PickFolderSearch();

    void Headings_Executed(object sender, ExecutedRoutedEventArgs e) => PickHeading();

    void InsertLink_Executed(object sender, ExecutedRoutedEventArgs e) => InsertLink();

    void ToggleZen_Executed(object sender, ExecutedRoutedEventArgs e) => ToggleZen(fullscreen: true);

    void Documents_Executed(object sender, ExecutedRoutedEventArgs e) => PickDocument();

    void NextDocument_Executed(object sender, ExecutedRoutedEventArgs e) => CycleDocument(1);

    void PreviousDocument_Executed(object sender, ExecutedRoutedEventArgs e) => CycleDocument(-1);

    void CloseDocument_Executed(object sender, ExecutedRoutedEventArgs e)
    {
        CloseDocument(CurrentDocument);
        Editor.Focus();
    }

    // Doom Emacs의 집중 모드: 메뉴와 탭, 사이드바, 미리보기를 치우고 글만 가운데에 남긴다.
    void ToggleZen(bool fullscreen)
    {
        if (_isZen) ExitZen();
        else EnterZen(fullscreen);
        Editor.Focus();
    }

    void EnterZen(bool fullscreen)
    {
        _isZen = true;
        _isZenFullscreen = fullscreen;
        _sidebarBeforeZen = IsSidebarOpen;
        if (IsSidebarOpen) CloseSidebar();

        _editorWidthBeforeZen = EditorColumn.Width;
        _previewWidthBeforeZen = PreviewColumn.Width;
        EditorColumn.Width = new GridLength(1, GridUnitType.Star);
        PreviewColumn.MinWidth = 0;
        PreviewColumn.Width = new GridLength(0);
        PreviewSplitter.Visibility = Visibility.Collapsed;
        Preview.Visibility = Visibility.Collapsed;
        _previewWindow?.Hide();
        MainMenu.Visibility = Visibility.Collapsed;
        UpdateTabs();

        if (fullscreen)
        {
            _windowStateBeforeZen = WindowState;
            _windowStyleBeforeZen = WindowStyle;
            WindowStyle = WindowStyle.None;

            // 이미 최대화된 창은 다시 최대화해야 작업 표시줄까지 덮는다.
            if (WindowState == WindowState.Maximized) WindowState = WindowState.Normal;
            WindowState = WindowState.Maximized;
        }
        ApplyZenLayout();
        ScheduleSessionSave();
        _vim?.ShowMessage("집중 모드입니다. Space t z로 나갑니다.");
    }

    void ExitZen()
    {
        _isZen = false;
        if (_isZenFullscreen)
        {
            WindowStyle = _windowStyleBeforeZen;
            WindowState = _windowStateBeforeZen;
        }

        EditorColumn.Width = _editorWidthBeforeZen;
        PreviewColumn.MinWidth = 200;
        PreviewColumn.Width = _previewWidthBeforeZen;
        PreviewSplitter.Visibility = Visibility.Visible;
        Preview.Visibility = Visibility.Visible;
        MainMenu.Visibility = Visibility.Visible;

        // 집중 모드 전에 미리보기를 꺼 두었거나 집중 모드 중에 껐으면 꺼진 채로 돌아온다. 집중 모드 중에 켰으면 켜고 돌아온다.
        // 따로 띄워 두었으면 글 옆 칸은 닫고 미리보기 창을 다시 보인다.
        if (!_previewDetached && (!_previewShown || PreviewColumn.Width.Value == 0)) ShowPreviewColumn(_previewShown);
        PlacePreview();
        UpdateTabs();
        ApplyZenLayout();
        if (_sidebarBeforeZen) OpenSidebar();
        ScheduleSessionSave();
    }

    // 집중 모드에서는 칸마다 글을 그 칸의 가운데에 둔다.
    void ApplyZenLayout()
    {
        foreach (var pane in _editorPanes)
        {
            var editor = pane.Editor;
            var side = _isZen ? Math.Max(12, (editor.ActualWidth - editor.FontSize * ZenTextWidth) / 2) : 12;
            var ends = _isZen ? 32 : 12;
            editor.Padding = new Thickness(side, ends, side, ends);
        }
    }

    protected override void OnClosing(CancelEventArgs e)
    {
        // 지금 문서부터 묻는다. 하나라도 취소하면 창을 닫지 않고, 그때까지 고친 글도 모두 남는다.
        var documents = _documents.Items.Where(document => document != CurrentDocument).Prepend(CurrentDocument).ToList();
        if (documents.All(ConfirmDiscard)) _closeConfirmed = true;
        else e.Cancel = true;
        base.OnClosing(e);
    }

    protected override void OnClosed(EventArgs e)
    {
        SaveSession();
        ClosePreviewWindow();
        _recoveryTimer.Stop();
        foreach (var document in _documents.Items)
        {
            // 사용자가 닫기를 확인했을 때만 복사본을 지운다. Windows 종료처럼 묻지 않고 닫히면 다음 실행 때 복구할 수 있게 남긴다.
            if (_closeConfirmed) document.Recovery.Clear();
            else if (document.IsDirty) SaveRecoveryCopy(document);
            document.Recovery.Dispose();
        }
        base.OnClosed(e);
    }

    // 지금 칸의 글이 바뀌었을 때. 색 칠하기는 칸마다 스스로 한다(EditorPane).
    void Editor_TextChanged()
    {
        UpdateTitle();
        ScheduleRender();
        ScheduleRecoveryCopy();
        if (IsFindOpen) UpdateFindResults(jumpFromOrigin: false);
    }

    // 글 옆 칸과 따로 띄운 창의 미리보기는 같은 준비를 거친다. 두 미리보기는 같은 WebView2 환경을 함께 쓴다.
    async Task InitPreviewAsync(PreviewPane pane)
    {
        try
        {
            _webEnvironment ??= CoreWebView2Environment.CreateAsync(userDataFolder: DataFolder);
            await pane.View.EnsureCoreWebView2Async(await _webEnvironment);
        }
        catch (Exception ex)
        {
            ShowError("미리보기를 시작할 수 없습니다.", ex);
            return;
        }

        var core = pane.Core!;
        core.Settings.AreDevToolsEnabled = false;
        core.Settings.AreBrowserAcceleratorKeysEnabled = false;
        core.NavigationStarting += (_, e) => Preview_NavigationStarting(pane, e);
        core.WebMessageReceived += (_, e) =>
        {
            // 링크는 글로, 두 번 누른 자리는 객체로 온다.
            if (e.WebMessageAsJson.StartsWith('{')) JumpFromPreview(e.WebMessageAsJson);
            else FollowPreviewLink(e.TryGetWebMessageAsString());
        };
        core.NewWindowRequested += (_, e) =>
        {
            e.Handled = true;
            OpenInBrowser(e.Uri);
        };
        core.NavigationCompleted += (_, e) =>
        {
            if (!e.IsSuccess) return;
            pane.Ready = true;
            if (pane == ShownPane) RenderPreview();
        };

        // 글꼴은 다른 출처(mdpad.local 문서)에서 불러가므로 CORS를 허용한다. 이 호스트에는 글꼴만 있다.
        if (Directory.Exists(FontFolder)) core.SetVirtualHostNameToFolderMapping(FontHost, FontFolder, CoreWebView2HostResourceAccessKind.Allow);
        MapDocFolder(pane);
        pane.ShellLoading = true;
        core.NavigateToString(PreviewShell);
    }

    // 미리보기 셸 말고 다른 페이지로 이동하는 것은 막고, 사용자가 누른 웹 링크는 기본 브라우저로 연다.
    static void Preview_NavigationStarting(PreviewPane pane, CoreWebView2NavigationStartingEventArgs e)
    {
        if (pane.ShellLoading)
        {
            pane.ShellLoading = false;
            return;
        }
        e.Cancel = true;
        if (e.IsUserInitiated) OpenInBrowser(e.Uri);
    }

    static void OpenInBrowser(string uri)
    {
        if (Uri.TryCreate(uri, UriKind.Absolute, out var target)
            && target.Host != DocHost
            && (target.Scheme == Uri.UriSchemeHttp || target.Scheme == Uri.UriSchemeHttps))
        {
            Process.Start(new ProcessStartInfo(target.AbsoluteUri) { UseShellExecute = true });
        }
    }

    void MapDocFolder()
    {
        foreach (var pane in Panes) MapDocFolder(pane);
    }

    void MapDocFolder(PreviewPane pane)
    {
        var core = pane.Core;
        var folder = CurrentDocument.Path is null ? null : Path.GetDirectoryName(CurrentDocument.Path);

        // 새 폴더의 새 문서는 저장하기 전까지 폴더가 없고, 다른 프로그램이 폴더를 지웠을 수도 있다.
        if (folder is not null && !Directory.Exists(folder)) folder = null;
        if (core is null || folder == pane.MappedFolder) return;

        if (pane.MappedFolder is not null) core.ClearVirtualHostNameToFolderMapping(DocHost);
        if (folder is not null) core.SetVirtualHostNameToFolderMapping(DocHost, folder, CoreWebView2HostResourceAccessKind.DenyCors);
        pane.MappedFolder = folder;
    }

    void ScheduleRender()
    {
        _renderTimer.Stop();
        _renderTimer.Start();
    }

    void RenderPreview()
    {
        // 꺼 둔 미리보기는 그리지 않는다. 켤 때 다시 그린다.
        var pane = ShownPane;
        if (!pane.Ready || !_previewShown) return;

        PostPreviewTheme(pane);

        // 미리보기 글자는 편집기보다 1 크게 둔다.
        var fontSizeStyle = $"<style>body {{ font-size: {_fontSize + 1}px; }}</style>";
        pane.Core!.PostWebMessageAsString(fontSizeStyle + PreviewHtml.Render(Buffer.Text));
        PostCaret();
    }

    int CaretIndex() => _vim is { State: not VimState.Insert } ? Math.Min(_vim.Cursor, Buffer.Text.Length) : Buffer.CaretIndex;

    // 미리보기를 커서가 있는 자리로 스크롤한다. 커서가 움직이거나 글이 다시 그려질 때만 보내므로, 미리보기나 편집기를 굴려서 읽는 동안에는 끌어오지 않는다.
    void PostCaret()
    {
        var pane = ShownPane;
        if (!pane.Ready || !_previewFollows) return;

        _followedCaret = CaretIndex();
        // 맨 위에 두는 방식이면 0, 아니면 편집기에서 커서가 있는 높이다.
        var height = !_previewFollowsAtTop && Editor.ActualHeight > 0 ? Math.Clamp(Buffer.CharacterRect(_followedCaret).Top / Editor.ActualHeight, 0, MaxFollowHeight) : 0;
        pane.Core!.PostWebMessageAsJson(JsonSerializer.Serialize(new
        {
            line = Buffer.LinePosition(_followedCaret),
            lines = Buffer.LinePosition(Buffer.Text.Length),
            height,
        }));
    }
}
