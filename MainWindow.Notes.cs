using System.IO;
using System.Text;
using System.Windows.Input;

namespace MdPad;

// 노트 사이를 잇는 명령: 구역을 새 노트로 빼기, 이 노트를 가리키는 노트, 빈 체크박스 모아 보기.
public partial class MainWindow
{
    void ExtractNote_Executed(object sender, ExecutedRoutedEventArgs e) => ExtractNote();

    void Backlinks_Executed(object sender, ExecutedRoutedEventArgs e) => PickBacklink();

    void OpenCheckboxes_Executed(object sender, ExecutedRoutedEventArgs e) => PickOpenCheckbox();

    // 커서가 있는 구역을 새 노트로 옮기고 원래 자리에 링크를 남긴다. 제목은 구역의 제목에서 시작해 고칠 수 있다.
    void ExtractNote()
    {
        if (CurrentDocument.IsImage) return;
        if (CurrentDocument.Path is not { } source)
        {
            ShowNotice("문서를 저장해야 구역을 새 노트로 뺄 수 있습니다.");
            return;
        }
        if (NoteLinks.SectionAt(Buffer.Text, Buffer.SelectionStart) is not { } section)
        {
            ShowNotice("제목 아래에서 쓸 수 있습니다.");
            return;
        }

        var document = CurrentDocument;
        var before = Buffer.Text;
        OpenPicker("구역을 새 노트로 빼기 · 새 노트 제목(하위 폴더는 폴더/제목)", (_, typed) =>
        {
            // 묻는 동안 파일이 밖에서 바뀌어 다시 읽었으면 엉뚱한 곳을 옮길 수 있다.
            if (CurrentDocument != document || Buffer.Text != before)
            {
                ShowNotice("그 사이 글이 바뀌어 옮기지 않았습니다. 다시 해 보세요.");
                return;
            }
            if (NotesFolder.NewNote(Path.GetDirectoryName(source)!, typed) is not { } note)
            {
                if (typed.Trim().Length > 0) ShowNotice("파일 이름으로 쓸 수 있는 글자가 없습니다.");
                return;
            }
            MoveSection(document, source, section, note.Path, note.Title);
        });
        _pickerIsPrompt = true;
        PickerCount.Text = "";

        // /는 하위 폴더를 뜻하므로 제목에 있던 것은 뺀다.
        PickerInput.Text = section.Title.Replace('/', ' ').Replace('\\', ' ');
        PickerInput.SelectAll();
    }

    // 새 노트를 먼저 파일로 쓴 뒤에 원래 글에서 지운다. 쓰지 못하면 원래 글은 그대로다.
    void MoveSection(OpenDocument document, string source, NoteSection section, string path, string title)
    {
        if (File.Exists(path) || Directory.Exists(path) || FindDocument(path) is not null)
        {
            ShowNotice($"같은 이름의 노트가 있어 옮기지 않았습니다: {Path.GetFileName(path)}");
            return;
        }

        var note = NoteLinks.Extract(Buffer.Text, section, source, path, title, Buffer.Newline);
        try
        {
            Directory.CreateDirectory(Path.GetDirectoryName(path)!);
            using var stream = new FileStream(path, FileMode.CreateNew, FileAccess.Write);
            stream.Write(new UTF8Encoding(false).GetBytes(note.NoteText));
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or ArgumentException or NotSupportedException)
        {
            ShowError("새 노트를 만들 수 없어 옮기지 않았습니다.", ex);
            return;
        }
        PushLater(path);

        // 저장하지 않은 다른 변경이 있었으면 저장은 사용자에게 맡긴다.
        var wasSaved = !document.IsDirty;
        Buffer.Replace(note.Start, note.Length, note.Replacement);
        Buffer.Select(note.Start + note.Replacement.IndexOf('['), 0);
        _vim?.AfterExternalEdit(enterInsert: false);
        var saved = wasSaved && Save(document);

        if (IsSidebarOpen)
        {
            _sidebar.Tree.Refresh();
            SyncSidebar();
        }
        if (GoToFile(path)) _vim?.ShowMessage(saved ? "구역을 새 노트로 옮겼습니다." : $"구역을 새 노트로 옮겼습니다. {document.Name}은 아직 저장하지 않았습니다.");
    }

    void PickBacklink()
    {
        if (CurrentDocument.Path is not { } target)
        {
            ShowNotice("저장한 문서에서 쓸 수 있습니다.");
            return;
        }

        var root = SearchRoot();
        OpenLoadedPicker($"이 노트를 가리키는 노트: {Path.GetFileName(target)}",
            token => NoteLinks.Backlinks(root, target, token)
                .Select(hit => new PickerItem($"{Path.GetRelativePath(root, hit.Path)}:{hit.Line + 1}  {Shorten(hit.Text)}", "", hit))
                .ToList(),
            (item, _) => GoToHit(item));
    }

    void PickOpenCheckbox()
    {
        var root = SearchRoot();
        var notes = NotesFolder.Current;
        OpenLoadedPicker($"빈 체크박스(답하지 않은 질문, 할 일): {root}",
            token => NoteLinks.OpenCheckboxes(root, notes, token)
                .Select(found => new PickerItem(Shorten(found.Hit.Text), Path.GetRelativePath(root, found.Hit.Path), found.Hit, found.Heading))
                .ToList(),
            (item, _) => GoToHit(item));
    }

    // 찾은 곳의 파일을 열고 그 자리로 간다.
    bool GoToHit(PickerItem? item)
    {
        if (item?.Value is not SearchHit hit || !GoToFile(hit.Path)) return false;

        Buffer.Widen();
        var spans = Outline.LineSpans(Buffer.Text);
        var span = spans[Math.Min(hit.Line, spans.Count - 1)];
        GoTo(Math.Min(span.Start + hit.Column, span.End), record: false);
        return true;
    }
}
