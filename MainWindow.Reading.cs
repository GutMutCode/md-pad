using System.IO;
using System.Text;
using System.Windows.Input;

namespace MdPad;

// 쓴 글을 다시 읽을 때 쓰는 명령: 걸린 곳에 메모 붙이기(ReadingNotes), 단어를 설정 노트에서 찾기(SettingTerms).
public partial class MainWindow
{
    void AddReadingNote_Executed(object sender, ExecutedRoutedEventArgs e) => AddReadingNote();

    void PickReadingNote_Executed(object sender, ExecutedRoutedEventArgs e) => PickReadingNote();

    void FindSetting_Executed(object sender, ExecutedRoutedEventArgs e) => PickSetting();

    void RefreshReadingMarks()
    {
        foreach (var pane in _editorPanes) pane.Marks.Load(pane.Document.Path);
        RefreshCompare();
        RefreshRules();
    }

    // 읽기 메모를 쓸 수 있는 문서의 경로. 쓸 수 없으면 까닭을 알리고 null.
    string? ReadingSource()
    {
        if (CurrentDocument.IsImage) return null;
        if (CurrentDocument.Path is not { } source) ShowNotice("문서를 저장해야 읽기 메모를 남길 수 있습니다.");
        else if (ReadingNotes.IsNotesFile(source)) ShowNotice("읽기 메모 노트입니다. 읽는 글에서 쓰세요.");
        else return source;
        return null;
    }

    // 고른 글이나 커서가 있는 문장에 메모를 붙인다.
    void AddReadingNote()
    {
        if (ReadingSource() is not { } source) return;

        var quote = ReadingNotes.QuoteAt(Buffer.Text, Buffer.SelectionStart, Buffer.SelectionLength);
        var text = CurrentDocument.State.Document.Text;
        OpenPicker(quote.Length > 0 ? $"읽기 메모 · {Shorten(quote)}" : "읽기 메모 · 글 전체", (_, typed) =>
        {
            if (typed.Trim().Length > 0) SaveReadingNote(source, text, quote, typed);
        });
        _pickerIsPrompt = true;
        PickerCount.Text = "";
    }

    void SaveReadingNote(string source, string sourceText, string quote, string comment)
    {
        var path = ReadingNotes.PathFor(source);
        var open = FindDocument(path);
        if (open?.IsDirty == true)
        {
            ShowNotice($"{open.Name}을 고치는 중이라 메모를 더하지 않았습니다. 먼저 저장하세요.");
            return;
        }
        try
        {
            var existing = File.Exists(path) ? TextFile.Read(path) : "";
            if (existing is null)
            {
                ShowNotice($"{Path.GetFileName(path)}이 UTF-8 글이 아니라 메모를 더하지 않았습니다.");
                return;
            }
            File.WriteAllText(path, ReadingNotes.Add(existing, source, sourceText, quote, comment), new UTF8Encoding(false));
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
        {
            ShowError("읽기 메모를 저장할 수 없습니다.", ex);
            return;
        }

        PushLater(path);
        if (open is not null) ReloadChanged(document => document == open);
        RefreshReadingMarks();
        RefreshSidebarFiles();
        ShowDone($"{Path.GetFileName(path)}에 메모를 남겼습니다.");
    }

    // 남은 메모를 모아 보고, 고르면 메모가 붙은 자리로 간다. 자리가 없는 메모는 메모 노트를 연다.
    void PickReadingNote()
    {
        if (ReadingSource() is not { } source) return;

        var found = ReadingNotes.Locate(ReadingMarks.Read(source), CurrentDocument.State.Document.Text);
        if (found.Count == 0)
        {
            ShowNotice("이 글에 남은 읽기 메모가 없습니다.");
            return;
        }
        var items = found
            .Select(item => new PickerItem(Shorten(item.Note.Comment), item.Start >= 0 ? Shorten(item.Note.Quote) : item.Note.Quote.Length > 0 ? "인용한 글이 바뀜" : "글 전체", item.Start))
            .ToList();
        Pick("읽기 메모", items, item =>
        {
            if (item.Value is not int start || start < 0)
            {
                GoToFile(ReadingNotes.PathFor(source));
                return;
            }
            Buffer.Widen();
            GoTo(start);
        });
    }

    // 고른 글이나 커서의 단어를 설정 노트에서 찾는다. 목록에 설명까지 보이고, 고르면 그 항목으로 간다.
    void PickSetting()
    {
        if (CurrentDocument.IsImage) return;
        if (CurrentDocument.Path is not { } source)
        {
            ShowNotice("저장한 문서에서 쓸 수 있습니다.");
            return;
        }
        var selected = Buffer.SelectedText.Trim();
        var word = selected.Length > 0 && !selected.Contains('\n') ? selected : SettingTerms.WordAt(Buffer.Text, Buffer.SelectionStart);
        if (word.Length == 0)
        {
            ShowNotice("찾을 단어에 커서를 두세요.");
            return;
        }

        var notes = NotesFolder.Current;
        OpenLoadedPicker($"설정에서 찾기: {word}",
            token =>
            {
                var terms = SettingTerms.Find(source, notes, word, token);
                return terms.Count == 0
                    ? [new PickerItem($"'{word}'에 맞는 설정이 없습니다.", "이름에 설정·세계관·용어·인물이 든 노트에서 찾습니다", null)]
                    : terms.Select(term => new PickerItem(Shorten(term.Body.Length > 0 ? $"{term.Term} — {term.Body}" : term.Term), Path.GetFileNameWithoutExtension(term.Hit.Path), term.Hit, term.Heading)).ToList();
            },
            (item, _) => GoToHit(item));
    }
}
