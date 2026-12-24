using System.IO;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Threading;

namespace MdPad;

// 글쓰기 규칙(WritingRules)을 오른쪽에 띄워 두고, 글마다 지켰는지 체크하며 본다.
// 체크는 창을 닫을 때까지만 기억하고 규칙 노트는 고치지 않는다.
public partial class MainWindow
{
    static readonly string RulesFile = Path.Combine(DataFolder, "rules-panel.txt");

    readonly Dictionary<OpenDocument, HashSet<string>> _checkedRules = [];
    static readonly string FoldedRulesFile = Path.Combine(DataFolder, "rules-folded.txt");

    List<(string File, RuleSection Section)> _rules = [];

    // 접어 둔 구역(RuleKey). 다음에 열 때도 접혀 있다.
    HashSet<string> _foldedRules = [];
    OpenDocument? _rulesDocument;
    int _rulesRequest;

    bool IsRulesOpen => RulesPanel.Visibility == Visibility.Visible;

    void ToggleRules_Executed(object sender, ExecutedRoutedEventArgs e) => ToggleRules();

    void InitRules()
    {
        try
        {
            if (File.Exists(FoldedRulesFile)) _foldedRules = [.. File.ReadAllLines(FoldedRulesFile)];
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
        {
            // 읽지 못하면 모두 펼친다.
        }
        if (LoadOnOff(RulesFile, missing: false)) ShowRules(true);
    }

    void ToggleRules()
    {
        ShowRules(!IsRulesOpen);
        SaveSetting(RulesFile, IsRulesOpen ? "on" : "off");
    }

    void ShowRules(bool shown)
    {
        RulesPanel.Visibility = shown ? Visibility.Visible : Visibility.Collapsed;
        RulesMenuItem.IsChecked = shown;
        _rulesDocument = null;
        if (shown) RefreshRules();
    }

    // 지금 문서에서 가장 가까운 규칙 노트를 다시 읽는다. 파일은 뒤에서 찾고, 그 사이 다른 문서로 갔으면 버린다.
    async void RefreshRules()
    {
        if (!IsRulesOpen) return;

        var document = CurrentDocument;
        var request = ++_rulesRequest;
        var root = NotesFolder.Current;
        var source = document.Path ?? Path.Combine(root, "x.md");
        List<(string, RuleSection)> rules;
        try
        {
            rules = await Task.Run(() => WritingRules.FilesFor(source, root, CancellationToken.None)
                .SelectMany(file => TextFile.Read(file) is { } text ? WritingRules.ReadSections(text).Select(section => (file, section)) : [])
                .ToList());
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
        {
            rules = [];
        }
        if (request != _rulesRequest || !IsRulesOpen) return;

        // 바뀐 것이 없으면 스크롤한 자리를 그대로 둔다.
        static string Links(List<(string Text, string Target)> links) => string.Join("|", links);
        static string Key(List<(string File, RuleSection Section)> list) => string.Join("\n", list.Select(item =>
            $"{RuleKey(item.File, item.Section)}|{Links(item.Section.Sources)}|"
            + string.Join("|", item.Section.Rules.Select(rule => $"{rule.Title}|{string.Join("|", rule.Details)}|{Links(rule.Links)}"))));
        if (_rulesDocument == document && Key(rules) == Key(_rules)) return;
        _rulesDocument = document;
        _rules = rules;
        BuildRules();
    }

    HashSet<string> CheckedRules()
    {
        foreach (var closed in _checkedRules.Keys.Where(document => !_documents.Items.Contains(document)).ToList()) _checkedRules.Remove(closed);
        if (!_checkedRules.TryGetValue(CurrentDocument, out var done)) _checkedRules[CurrentDocument] = done = [];
        return done;
    }

    static string RuleKey(string file, RuleSection section) => $"{file}|{section.Title}";

    bool IsFolded((string File, RuleSection Section) item) => _foldedRules.Contains(RuleKey(item.File, item.Section));

    void BuildRules()
    {
        var done = CheckedRules();
        RulesList.Children.Clear();
        foreach (var item in _rules)
        {
            RulesList.Children.Add(RuleHeader(item, done));
            if (IsFolded(item)) continue;

            foreach (var source in item.Section.Sources) RulesList.Children.Add(RuleLink("나온 곳: ", source, item.File, new Thickness(0, 0, 0, 6)));
            foreach (var rule in item.Section.Rules) RulesList.Children.Add(RuleRow(item.File, rule, done));
        }
        if (_rules.Count == 0)
            RulesList.Children.Add(new TextBlock { Text = "이름에 '규칙'이 든 노트를 찾지 못했습니다. 글과 같은 폴더나 그 위 폴더에 두면 여기에 나옵니다.", TextWrapping = TextWrapping.Wrap });
        CountRules(done);
    }

    // 구역의 이름. 누르면 접히고, "이것만"을 누르면 다른 구역이 모두 접힌다.
    FrameworkElement RuleHeader((string File, RuleSection Section) item, HashSet<string> done)
    {
        var key = RuleKey(item.File, item.Section);
        var row = new DockPanel { Margin = new Thickness(-6, 4, 0, 6) };
        if (_rules.Count > 1)
        {
            var others = _rules.Where(other => RuleKey(other.File, other.Section) != key).ToList();
            var alone = !IsFolded(item) && others.All(IsFolded);
            var only = RuleButton(alone ? "모두 펴기" : "이것만", new Thickness(6, 2, 6, 2), () =>
            {
                foreach (var other in others)
                {
                    if (alone) _foldedRules.Remove(RuleKey(other.File, other.Section));
                    else _foldedRules.Add(RuleKey(other.File, other.Section));
                }
                _foldedRules.Remove(key);
                FoldChanged();
            });
            DockPanel.SetDock(only, Dock.Right);
            row.Children.Add(only);
        }
        var name = item.Section.Title.Length > 0 ? item.Section.Title : Path.GetFileNameWithoutExtension(item.File).Replace('_', ' ');
        var title = new TextBlock { FontWeight = FontWeights.SemiBold, TextWrapping = TextWrapping.Wrap, Tag = (name, item) };
        title.SetResourceReference(TextBlock.ForegroundProperty, "ForegroundBrush");
        row.Children.Add(RuleButton(title, new Thickness(6, 2, 6, 2), () =>
        {
            if (!_foldedRules.Remove(key)) _foldedRules.Add(key);
            FoldChanged();
        }));
        return row;

        void FoldChanged()
        {
            SaveSetting(FoldedRulesFile, string.Join("\n", _foldedRules));
            BuildRules();
        }
    }

    FrameworkElement RuleRow(string file, WritingRule rule, HashSet<string> done)
    {
        var title = new TextBlock { Text = rule.Title, TextWrapping = TextWrapping.Wrap, FontWeight = FontWeights.SemiBold };
        var more = new StackPanel { Margin = new Thickness(20, 3, 0, 0) };
        if (rule.Details.Count > 0)
        {
            var details = new TextBlock { Text = string.Join("\n", rule.Details), TextWrapping = TextWrapping.Wrap, FontSize = 12, Opacity = 0.8 };
            details.SetResourceReference(TextBlock.ForegroundProperty, "ForegroundBrush");
            more.Children.Add(details);
        }
        foreach (var link in rule.Links) more.Children.Add(RuleLink("", link, file, new Thickness(0, 3, 0, 0)));

        // 누르면 체크되고 설명이 접힌다. 글을 쓰던 편집기의 포커스는 그대로 둔다.
        var box = new CheckBox { Content = title, IsChecked = done.Contains(rule.Title), Focusable = false };
        box.SetResourceReference(ForegroundProperty, "ForegroundBrush");
        void Sync()
        {
            var on = box.IsChecked == true;
            more.Visibility = on ? Visibility.Collapsed : Visibility.Visible;
            title.Opacity = on ? 0.6 : 1;
        }
        box.Click += (_, _) =>
        {
            if (box.IsChecked == true) done.Add(rule.Title);
            else done.Remove(rule.Title);
            Sync();
            CountRules(done);
        };
        Sync();

        var row = new StackPanel { Margin = new Thickness(0, 0, 0, 12) };
        row.Children.Add(box);
        row.Children.Add(more);
        return row;
    }

    // 누르면 규칙 노트의 링크를 따라간다.
    Button RuleLink(string label, (string Text, string Target) link, string file, Thickness margin)
    {
        var text = new TextBlock { Text = $"{label}{(link.Text.Length > 0 ? link.Text : link.Target)}", TextWrapping = TextWrapping.Wrap, FontSize = 12, TextDecorations = TextDecorations.Underline };
        if (_theme is { } theme) text.Foreground = theme.Brush("link");
        var button = RuleButton(text, new Thickness(0), () =>
        {
            _vim?.RecordJump();
            if (FollowLink(link.Target, file) is { } problem) ShowNotice(problem);
            // 제목이 화면 맨 아래에 걸리면 그 위의 글이 먼저 보인다. 문서를 연 뒤 자리를 되찾는 일(Loaded)이 끝나면 맨 위로 올린다.
            else if (link.Target.Contains('#') && !MarkdownLinks.IsWebAddress(link.Target))
                Dispatcher.BeginInvoke(() => Buffer.ScrollLineTo(Buffer.SelectionStart, 0), DispatcherPriority.Background);
        });
        button.Margin = margin;
        button.Cursor = Cursors.Hand;
        button.HorizontalAlignment = HorizontalAlignment.Left;
        return button;
    }

    Button RuleButton(object content, Thickness padding, Action click)
    {
        var button = new Button { Content = content, Padding = padding, Style = (Style)FindResource("TabButton") };
        button.Click += (_, _) => click();
        return button;
    }

    void CountRules(HashSet<string> done)
    {
        foreach (var title in RulesList.Children.OfType<DockPanel>().SelectMany(row => row.Children.OfType<Button>()).Select(button => button.Content).OfType<TextBlock>())
        {
            if (title.Tag is not (string name, ValueTuple<string, RuleSection> item)) continue;
            var rules = item.Item2.Rules;
            title.Text = $"{(IsFolded(item) ? "▸" : "▾")} {name} {rules.Count(rule => done.Contains(rule.Title))}/{rules.Count}";
        }
        var open = _rules.Where(item => !IsFolded(item)).SelectMany(item => item.Section.Rules).ToList();
        RulesTitle.Text = open.Count == 0 ? "글쓰기 규칙" : $"글쓰기 규칙 {open.Count(rule => done.Contains(rule.Title))}/{open.Count}";
    }

    void RulesReset_Click(object sender, RoutedEventArgs e)
    {
        CheckedRules().Clear();
        BuildRules();
    }

    void RulesOpen_Click(object sender, RoutedEventArgs e)
    {
        if (_rules.Count > 0) GoToFile(_rules[0].File);
    }

    void RulesClose_Click(object sender, RoutedEventArgs e) => ToggleRules();
}
