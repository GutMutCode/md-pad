using System.Diagnostics;
using System.Runtime.InteropServices;

namespace MdPad.Launcher;

// 설치 폴더의 versions\ 아래에서 가장 최신 버전의 MdPad를 실행한다.
// install.ps1은 새 버전을 늘 새 폴더로 추가하므로, 열려 있는 창은 쓰던 버전 그대로 두고
// 다음에 여는 창부터 새 버전이 열린다.
static class Program
{
    // 앱(App.xaml.cs)과 같은 ID. 작업 표시줄에서 고정 아이콘과 실행 중인 창이 한 아이콘으로 묶인다.
    const string AppId = "GutMutCode.MdPad";

    [STAThread]
    static int Main(string[] args)
    {
        if (args is ["--register"])
        {
            StartMenuShortcut.Create(Environment.ProcessPath!, AppId);
            return 0;
        }

        var app = FindLatestApp();
        if (app is null)
        {
            MessageBox(IntPtr.Zero, "설치된 MdPad 버전이 없습니다. install.ps1을 실행해 주세요.", "MdPad", 0x10);
            return 1;
        }

        var start = new ProcessStartInfo(app) { UseShellExecute = false };
        foreach (var arg in args) start.ArgumentList.Add(arg);
        Process.Start(start);
        return 0;
    }

    // 이름이 점(.)으로 시작하는 폴더는 설치·정리 중인 폴더라 건너뛴다.
    static string? FindLatestApp()
    {
        var versions = new DirectoryInfo(Path.Combine(AppContext.BaseDirectory, "versions"));
        if (!versions.Exists) return null;

        return versions.EnumerateDirectories()
            .Where(d => !d.Name.StartsWith('.'))
            .OrderByDescending(d => d.Name, StringComparer.Ordinal)
            .Select(d => Path.Combine(d.FullName, "MdPad.exe"))
            .FirstOrDefault(File.Exists);
    }

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    static extern int MessageBox(IntPtr hWnd, string text, string caption, uint type);
}
