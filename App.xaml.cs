using System.Runtime.InteropServices;
using System.Windows;

namespace MdPad;

public partial class App : Application
{
    bool _showingError;

    public App()
    {
        // 실행기가 만드는 시작 메뉴 바로가기와 같은 ID. 작업 표시줄에서 고정 아이콘과 실행 중인 창이 한 아이콘으로 묶인다.
        SetCurrentProcessExplicitAppUserModelID("GutMutCode.MdPad");

        // 글 쓰는 프로그램이 오류 하나로 꺼지면 쓰던 글을 잃는다. 알리기만 하고 계속 쓸 수 있게 둔다.
        DispatcherUnhandledException += (_, e) =>
        {
            e.Handled = true;
            if (_showingError) return;

            // 숨긴 줄 때문에 화면을 그리지 못하면 오류가 되풀이되므로 먼저 모두 보여 준다. 문서는 그대로다.
            (MainWindow as MainWindow)?.ShowEverything();

            _showingError = true;
            MessageBox.Show($"오류가 생겼지만 쓰던 글은 그대로입니다. 먼저 저장해 주세요.\n\n{e.Exception.Message}", "MdPad",
                MessageBoxButton.OK, MessageBoxImage.Warning);
            _showingError = false;
        };
    }

    [DllImport("shell32.dll", CharSet = CharSet.Unicode)]
    static extern int SetCurrentProcessExplicitAppUserModelID(string appId);
}
