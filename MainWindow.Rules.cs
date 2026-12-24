using System.IO;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;

namespace MdPad;

// 글쓰기 규칙(WritingRules)을 오른쪽에 띄워 두고, 글마다 지켰는지 체크하며 본다.
// 체크는 창을 닫을 때까지만 기억하고 규칙 노트는 고치지 않는다.
public partial class MainWindow
{
    static readonly string RulesFile = Path.Combine(DataFolder, "rules-panel.txt");

    readonly Dictionary<OpenDocument, HashSet<string>> _checkedRules = [];
    List<(string File, WritingRule Rule)> _rules = [];
    OpenDocument? _rulesDocument;
    int _rulesRequest;

    bool IsRulesOpen => RulesPanel.Visibility == Visibility.Visible;

    void ToggleRules_Executed(object sender, ExecutedRoutedEventArgs e) => ToggleRules();

    void InitRules()
    {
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
        List<(string, WritingRule)> rules;
        try
        {
            rules = await Task.Run(() => WritingRules.FilesFor(source, root, CancellationToken.None)
                .SelectMany(file => TextFile.Read(file) is { } text ? WritingRules.Read(text).Select(rule => (file, rule)) : [])
                .ToList());
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
        {
            rules = [];
        }
        if (request != _rulesRequest || !IsRulesOpen) return;

        // 바뀐 것이 없으면 스크롤한 자리를 그대로 둔다.
        string Key(List<(string File, WritingRule Rule)> list) => string.Join("\n", list.Select(item => $"{item.File}|{item.Rule.Line}|{item.Rule.Title}|{string.Join("|", item.Rule.Details)}"));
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

    void BuildRules()
    {
        var done = CheckedRules();
        RulesList.Children.Clear();
        foreach (var (file, rule) in _rules)
        {
            var title = new TextBlock { Text = rule.Title, TextWrapping = TextWrapping.Wrap, FontWeight = FontWeights.SemiBold };
            var details = new TextBlock { Text = string.Join("\n", rule.Details), TextWrapping = TextWrapping.Wrap, Margin = new Thickness(20, 3, 0, 0), FontSize = 12, Opacity = 0.8 };
            details.SetResourceReference(TextBlock.ForegroundProperty, "ForegroundBrush");

            // 누르면 체크되고 설명이 접힌다. 글을 쓰던 편집기의 포커스는 그대로 둔다.
            var box = new CheckBox { Content = title, IsChecked = done.Contains(rule.Title), Focusable = false };
            box.SetResourceReference(ForegroundProperty, "ForegroundBrush");
            void Sync()
            {
                var on = box.IsChecked == true;
                details.Visibility = on || rule.Details.Count == 0 ? Visibility.Collapsed : Visibility.Visible;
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

            var row = new StackPanel { Margin = new Thickness(0, 0, 0, 12), Tag = file };
            row.Children.Add(box);
            row.Children.Add(details);
            RulesList.Children.Add(row);
        }
        if (_rules.Count == 0)
            RulesList.Children.Add(new TextBlock { Text = "이름에 '규칙'이 든 노트를 찾지 못했습니다. 글과 같은 폴더나 그 위 폴더에 두면 여기에 나옵니다.", TextWrapping = TextWrapping.Wrap });
        CountRules(done);
    }

    void CountRules(HashSet<string> done) =>
        RulesTitle.Text = _rules.Count == 0 ? "글쓰기 규칙" : $"글쓰기 규칙 {_rules.Count(item => done.Contains(item.Rule.Title))}/{_rules.Count}";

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
