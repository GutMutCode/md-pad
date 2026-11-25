# UI Automation helpers for driving MdPad. Dot-sourced by ui-smoke.ps1 (Windows PowerShell 5.1).
# Keep this file ASCII: Windows PowerShell reads BOM-less scripts in the system code page.
Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes, System.Drawing
if (-not ('Ui' -as [type])) {
Add-Type -ReferencedAssemblies UIAutomationClient, UIAutomationTypes, System.Drawing -TypeDefinition @"
using System;
using System.Drawing;
using System.Drawing.Imaging;
using System.Runtime.InteropServices;
using System.Threading.Tasks;
using System.Windows.Automation;

public static class Ui
{
    [StructLayout(LayoutKind.Sequential)]
    struct RECT { public int L, T, R, B; }

    [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr h, out RECT r);
    [DllImport("user32.dll")] static extern bool PrintWindow(IntPtr h, IntPtr hdc, uint flags);
    [DllImport("user32.dll")] static extern void keybd_event(byte vk, byte scan, uint flags, UIntPtr extra);
    [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
    [DllImport("user32.dll")] public static extern int GetWindowThreadProcessId(IntPtr h, out int processId);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr SendMessage(IntPtr h, uint msg, IntPtr w, string l);
    [DllImport("user32.dll")] static extern bool PostMessage(IntPtr h, uint msg, IntPtr w, IntPtr l);
    [DllImport("user32.dll")] static extern bool GetCursorPos(out POINT p);
    [DllImport("user32.dll")] static extern bool SetCursorPos(int x, int y);
    [DllImport("user32.dll")] static extern void mouse_event(uint flags, int dx, int dy, uint data, UIntPtr extra);
    [DllImport("user32.dll")] static extern IntPtr WindowFromPoint(POINT p);
    [DllImport("user32.dll")] static extern IntPtr GetAncestor(IntPtr h, uint flags);

    [StructLayout(LayoutKind.Sequential)]
    struct POINT { public int X, Y; }

    // Left-clicks a screen position inside the window and puts the mouse back where it was.
    // Mouse input is queued, so the cursor stays until the click is taken. If it went back at once, the click could land where the user's mouse was.
    public static void ClickAt(IntPtr window, int x, int y)
    {
        POINT old, at;
        GetCursorPos(out old);
        SetCursorPos(x, y);
        System.Threading.Thread.Sleep(80);
        GetCursorPos(out at);
        if (GetAncestor(WindowFromPoint(at), 2) != window)
        {
            SetCursorPos(old.X, old.Y);
            throw new InvalidOperationException("That spot is not in the test window; refusing to click");
        }
        mouse_event(0x0002, 0, 0, 0, UIntPtr.Zero);
        System.Threading.Thread.Sleep(40);
        mouse_event(0x0004, 0, 0, 0, UIntPtr.Zero);
        System.Threading.Thread.Sleep(150);
        SetCursorPos(old.X, old.Y);
    }

    [DllImport("user32.dll", EntryPoint = "SendMessageW")] static extern IntPtr SendMessagePtr(IntPtr h, uint msg, IntPtr w, IntPtr l);

    // Replaces the text of an edit box the way typing does: select all (EM_SETSEL), then replace the selection (EM_REPLACESEL).
    // A plain WM_SETTEXT shows the new name in a file dialog, but newer Windows keeps saving under the name it had before.
    public static void SetText(IntPtr h, string text)
    {
        SendMessagePtr(h, 0x00B1, IntPtr.Zero, new IntPtr(-1));
        SendMessage(h, 0x00C2, new IntPtr(1), text);
    }

    [DllImport("user32.dll")] static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int w, int hh, uint flags);

    // Where the window is on the screen: left, top, right, bottom.
    public static int[] Bounds(IntPtr h)
    {
        RECT r;
        GetWindowRect(h, out r);
        return new[] { r.L, r.T, r.R, r.B };
    }

    // Moves the window without resizing it, raising it or giving it the focus.
    public static void MoveTo(IntPtr h, int x, int y) { SetWindowPos(h, IntPtr.Zero, x, y, 0, 0, 0x0001 | 0x0004 | 0x0010); }
    public static void Click(IntPtr h) { PostMessage(h, 0x00F5, IntPtr.Zero, IntPtr.Zero); }

    public static void Shot(IntPtr h, string path)
    {
        RECT r;
        GetWindowRect(h, out r);
        using (var bmp = new Bitmap(r.R - r.L, r.B - r.T))
        {
            using (var g = Graphics.FromImage(bmp))
            {
                IntPtr hdc = g.GetHdc();
                PrintWindow(h, hdc, 2);
                g.ReleaseHdc(hdc);
            }
            bmp.Save(path, ImageFormat.Png);
        }
    }

    public static void Keys(byte[] vks)
    {
        foreach (var vk in vks) keybd_event(vk, 0, ExtendedFlag(vk), UIntPtr.Zero);
        for (int i = vks.Length - 1; i >= 0; i--) keybd_event(vks[i], 0, ExtendedFlag(vks[i]) | 2, UIntPtr.Zero);
    }

    // Arrows, Home and End must not look like the numeric keypad, or Alt+arrow would type an Alt code.
    static uint ExtendedFlag(byte vk) { return vk >= 0x21 && vk <= 0x28 ? 1u : 0u; }

    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern short VkKeyScan(char c);

    // Presses the key that types an ASCII character, with Shift when it needs it.
    public static void Type(char c)
    {
        short scan = VkKeyScan(c);
        byte vk = (byte)(scan & 0xFF);
        Keys((scan & 0x100) != 0 ? new byte[] { 0x10, vk } : new byte[] { vk });
    }

    // Runs off-thread so a modal dialog opened by closing the window cannot block the test.
    public static Task Close(AutomationElement window)
    {
        var p = (WindowPattern)window.GetCurrentPattern(WindowPattern.Pattern);
        return Task.Run(() => p.Close());
    }
}
"@
}

$AE = [System.Windows.Automation.AutomationElement]
$TS = [System.Windows.Automation.TreeScope]
$VP = [System.Windows.Automation.ValuePattern]
$TP = [System.Windows.Automation.TextPattern]

function New-Cond($prop, $value) { New-Object System.Windows.Automation.PropertyCondition($prop, $value) }
function Find-ById($parent, $id) { $parent.FindFirst($TS::Descendants, (New-Cond $AE::AutomationIdProperty $id)) }
function Find-ByName($parent, $name) { $parent.FindFirst($TS::Descendants, (New-Cond $AE::NameProperty $name)) }

function Wait-Until([scriptblock]$probe, $timeoutSec = 10) {
  $deadline = (Get-Date).AddSeconds($timeoutSec)
  while ((Get-Date) -lt $deadline) {
    $r = & $probe
    if ($r) { return $r }
    Start-Sleep -Milliseconds 200
  }
  return $null
}

# ---- Which sections run ----
# A test script wraps each group of sections in "if (Test-Section 1 7) { ... }". Sections in a group share a window or files,
# so they only run together. -Only "3,9-11" picks sections by number, and asking for one section runs its whole group.
$script:onlySections = @()
$script:sectionGroups = New-Object System.Collections.Generic.List[string]
$script:sectionsRun = New-Object System.Collections.Generic.List[string]

function Select-Sections([string]$only) {
  $script:onlySections = @()
  foreach ($part in ($only -split '[,\s]+' | Where-Object { $_ })) {
    if ($part -match '^(\d+)-(\d+)$') { $script:onlySections += [int]$Matches[1]..[int]$Matches[2] }
    elseif ($part -match '^\d+$') { $script:onlySections += [int]$part }
    else { throw "-Only takes section numbers such as 3,9-11; '$part' is not one" }
  }
}

function Test-Section([int]$first, [int]$last = $first) {
  $name = if ($first -eq $last) { "$first" } else { "$first-$last" }
  $script:sectionGroups.Add($name)
  $wanted = $script:onlySections.Count -eq 0 -or @($script:onlySections | Where-Object { $_ -ge $first -and $_ -le $last }).Count -gt 0
  if ($wanted) { $script:sectionsRun.Add($name) }
  $wanted
}

# What ran, for the end of the report. A number that no group holds is an error, so a typo is not taken for a pass.
# $finished is false when the script stopped early: the groups after that point were never seen, so nothing is said about them.
function Get-SectionReport([bool]$finished) {
  if ($script:onlySections.Count -eq 0) { return 'Sections: all' }
  $known = @(foreach ($group in $script:sectionGroups) { $ends = $group -split '-'; [int]$ends[0]..[int]$ends[-1] })
  $unknown = @($script:onlySections | Where-Object { $known -notcontains $_ } | Sort-Object -Unique)
  if ($finished -and $unknown.Count -gt 0) { return "ERROR  no such section: $($unknown -join ', ') (sections: $($script:sectionGroups -join ', '))" }
  "Sections: $($script:sectionsRun -join ', ') (of $($script:sectionGroups -join ', '))"
}

# ---- Where the test windows open ----
# The windows must be in front to take keys, but they need not cover what is being read. With two monitors they open on the one
# that is not in use (the one without the foreground window when the test starts). -Screen 1, 2, ... names a monitor, and 0 leaves
# the windows where the app puts them, as it does with a single monitor.
$script:testArea = $null

function Select-TestScreen([int]$number = -1) {
  $script:testArea = $null
  if ($number -eq 0) { return }
  Add-Type -AssemblyName System.Windows.Forms
  $screens = [System.Windows.Forms.Screen]::AllScreens
  if ($number -gt 0) {
    if ($number -gt $screens.Count) { throw "there is no screen ${number}: this computer has $($screens.Count)" }
    $script:testArea = $screens[$number - 1].WorkingArea
    return
  }
  if ($screens.Count -lt 2) { return }
  $inUse = [System.Windows.Forms.Screen]::FromHandle([Ui]::GetForegroundWindow()).DeviceName
  $script:testArea = ($screens | Where-Object { $_.DeviceName -ne $inUse } | Select-Object -First 1).WorkingArea
}

# The app opens where its session file says, so the window never flashes on the monitor in use.
# The app counts in 96ths of an inch and this script in screen points, so the numbers are scaled.
function Write-TestWindowPlace {
  if (-not $script:testArea -or -not $env:MDPAD_DATA_DIR) { return }
  $graphics = [System.Drawing.Graphics]::FromHwnd([IntPtr]::Zero)
  $scale = 96 / $graphics.DpiX
  $graphics.Dispose()
  $area = $script:testArea
  $width = 1100
  $height = 720
  $left = [Math]::Round($area.Left * $scale + [Math]::Max(0, ($area.Width * $scale - $width) / 2))
  $top = [Math]::Round($area.Top * $scale + [Math]::Max(0, ($area.Height * $scale - $height) / 2))
  New-Item -ItemType Directory -Force $env:MDPAD_DATA_DIR | Out-Null
  $json = '{"documents":[],"window":{"left":' + $left + ',"top":' + $top + ',"width":' + $width + ',"height":' + $height + ',"maximized":false}}'
  [IO.File]::WriteAllText((Join-Path $env:MDPAD_DATA_DIR 'session.json'), $json)
}

# If the window still came up elsewhere (the session file was not read, or the scale differs between monitors), move it.
function Move-ToTestScreen($hwnd) {
  if (-not $script:testArea) { return }
  $area = $script:testArea
  $at = [Ui]::Bounds($hwnd)
  $middleX = ($at[0] + $at[2]) / 2
  $middleY = ($at[1] + $at[3]) / 2
  if ($middleX -ge $area.Left -and $middleX -lt $area.Right -and $middleY -ge $area.Top -and $middleY -lt $area.Bottom) { return }
  $x = $area.Left + [Math]::Max(0, ($area.Width - ($at[2] - $at[0])) / 2)
  $y = $area.Top + [Math]::Max(0, ($area.Height - ($at[3] - $at[1])) / 2)
  [Ui]::MoveTo($hwnd, [int]$x, [int]$y)
}

function Start-App($exe, [string[]]$appArgs) {
  # Each launch starts clean. Otherwise the app reopens the files and layout the previous launch left in session.json.
  if ($env:MDPAD_DATA_DIR) { Remove-Item (Join-Path $env:MDPAD_DATA_DIR 'session.json') -ErrorAction SilentlyContinue }
  Write-TestWindowPlace
  if ($appArgs) { $p = Start-Process $exe -ArgumentList $appArgs -PassThru } else { $p = Start-Process $exe -PassThru }
  $script:started += @($p)
  $hwnd = Wait-Until { $p.Refresh(); if ($p.MainWindowHandle.ToInt64() -ne 0) { $p.MainWindowHandle } } 20
  if (-not $hwnd) { throw 'MdPad window did not appear' }
  Move-ToTestScreen $hwnd
  [pscustomobject]@{ Proc = $p; Hwnd = $hwnd; Win = $AE::FromHandle($hwnd) }
}

# Turns vim mode on or off from the View menu, whatever the window before left it as.
function Set-Vim($app, [bool]$on) {
  if (((Find-ById $app.Win 'VimStatus') -ne $null) -ne $on) { Invoke-MenuItem $app 2 3 }
}

# A warning shown while the window is starting is the process's main window at first, so look again after closing it.
function Refresh-App($app) {
  $hwnd = Wait-Until { $app.Proc.Refresh(); $h = $app.Proc.MainWindowHandle; if ($h.ToInt64() -ne 0 -and $h -ne $app.Hwnd) { $h } } 10
  if (-not $hwnd) { throw 'MdPad window did not appear after the warning' }
  [pscustomobject]@{ Proc = $app.Proc; Hwnd = $hwnd; Win = $AE::FromHandle($hwnd) }
}

function Get-Title($app) { $app.Win.Current.Name }
function Get-Editor($app) { Find-ById $app.Win 'Editor' }
function Get-Text($app) { (Get-Editor $app).GetCurrentPattern($VP::Pattern).Current.Value }
function Set-Text($app, $text) { (Get-Editor $app).GetCurrentPattern($VP::Pattern).SetValue($text) }
function Shot($app, $path) { [Ui]::Shot($app.Hwnd, $path) }
function Get-EditorFontSize($app) { [double](Get-Editor $app).Current.ItemStatus }
function Select-Text($app, $needle) { (Get-Editor $app).GetCurrentPattern($TP::Pattern).DocumentRange.FindText($needle, $false, $false).Select() }
function Get-SelectedText($app) { (Get-Editor $app).GetCurrentPattern($TP::Pattern).GetSelection()[0].GetText(-1) }
# Waits until the editor holds the given text, so a freshly opened file is loaded before keys go out.
function Wait-EditorText($app, $needle, $timeoutSec = 15) {
  Wait-Until { $e = Get-Editor $app; if ($e) { $e.GetCurrentPattern($VP::Pattern).Current.Value.Contains($needle) } } $timeoutSec
}
function Get-Hwnd($e) { [IntPtr]$e.Current.NativeWindowHandle }
function Get-NText($app) { (Get-Text $app).Replace("`r`n", "`n") }
function Get-VimStatus($app) { $s = Find-ById $app.Win 'VimStatus'; if ($s) { $s.Current.Name } }
function Get-SidebarStatus($app) { $s = Find-ById $app.Win 'SidebarStatus'; if ($s) { $s.Current.Name } }
function Get-FocusedId { $AE::FocusedElement.Current.AutomationId }
function Test-SidebarFocused {
  $f = $AE::FocusedElement.Current
  ($f.AutomationId -eq 'SidebarList') -or ($f.ControlType -eq [System.Windows.Automation.ControlType]::ListItem)
}
function Get-SidebarSelection($app) {
  $list = Find-ById $app.Win 'SidebarList'
  if (-not $list) { return $null }
  $selected = $list.GetCurrentPattern([System.Windows.Automation.SelectionPattern]::Pattern).Current.GetSelection()
  if ($selected.Count -gt 0) { $selected[0].Current.Name }
}
function Get-ScrollPercent($app) { (Get-Editor $app).GetCurrentPattern([System.Windows.Automation.ScrollPattern]::Pattern).Current.VerticalScrollPercent }

function Get-FrontName {
  $owner = 0
  [void][Ui]::GetWindowThreadProcessId([Ui]::GetForegroundWindow(), [ref]$owner)
  (Get-Process -Id $owner -ErrorAction SilentlyContinue).ProcessName
}

# Keys go out only while the test window is in front, so they never land in another app.
function Assert-Foreground($app) {
  if ([Ui]::GetForegroundWindow() -eq $app.Hwnd) { return }
  throw "MdPad is not the foreground window ($(Get-FrontName) is); refusing to send keys"
}

# Types ASCII keys one by one, only while the test window is in front.
function Type-Keys($app, [string]$keys) {
  foreach ($c in $keys.ToCharArray()) {
    Assert-Foreground $app
    [Ui]::Type($c)
    Start-Sleep -Milliseconds 40
  }
  Start-Sleep -Milliseconds 300
}

function Find-Dialog($app, $timeoutSec = 5) {
  $d = Wait-Until {
    $c = New-Object System.Windows.Automation.AndCondition((New-Cond $AE::ProcessIdProperty $app.Proc.Id), (New-Cond $AE::ClassNameProperty '#32770'))
    $found = $AE::RootElement.FindFirst($TS::Children, $c)
    if (-not $found -and -not $app.Proc.HasExited) {
      # The window may be closing right now.
      try { $found = $app.Win.FindFirst($TS::Children, $c) } catch { $found = $null }
    }
    $found
  } $timeoutSec
  if ($d) { Start-Sleep -Milliseconds 400 }
  $d
}

# Injects keys only while the test window is in front, so keystrokes never land in another app.
function Send-KeysToFocus($app, [byte[]]$vks) {
  Assert-Foreground $app
  [Ui]::Keys($vks)
  Start-Sleep -Milliseconds 400
}

function Send-Keys($app, [byte[]]$vks) {
  [void][Ui]::SetForegroundWindow($app.Hwnd)
  (Find-ById $app.Win 'EditorText').SetFocus()
  Start-Sleep -Milliseconds 200
  Send-KeysToFocus $app $vks
}

# Puts the editor in Hangul input mode. A composing letter reaches the document only when it finishes, so a space ends the probe.
# Returns whether the mode had to be toggled, or $null when no Korean IME answers. The probe text stays in the document.
function Enter-Hangul($app) {
  $giyeok = [string][char]0x3131
  Send-Keys $app @(0x52)              # r, which composes a giyeok in Hangul mode
  Send-KeysToFocus $app @(0x20)
  if ((Get-Text $app).Contains($giyeok)) { return $false }
  Send-KeysToFocus $app @(0x15)       # the Hangul/English key
  Send-KeysToFocus $app @(0x52)
  Send-KeysToFocus $app @(0x20)
  if ((Get-Text $app).Contains($giyeok)) { return $true }
  $null
}

function Send-KeysRepeatedly($app, [byte[]]$vks, $count) {
  Send-Keys $app $vks
  for ($i = 1; $i -lt $count; $i++) {
    Assert-Foreground $app
    [Ui]::Keys($vks)
  }
  Start-Sleep -Milliseconds 800
}

# Menu items are found by position because this file stays ASCII.
function Invoke-MenuItem($app, $menuIndex, $itemIndex) {
  $isItem = New-Cond $AE::ControlTypeProperty ([System.Windows.Automation.ControlType]::MenuItem)
  $menu = $app.Win.FindAll($TS::Descendants, $isItem)[$menuIndex]
  $expand = $menu.GetCurrentPattern([System.Windows.Automation.ExpandCollapsePattern]::Pattern)
  $expand.Expand()
  Start-Sleep -Milliseconds 300

  # A menu closes by itself when another window comes to the front, so open it again while waiting.
  $item = Wait-Until { $expand.Expand(); $menu.FindAll($TS::Children, $isItem)[$itemIndex] } 3
  if (-not $item) { throw "menu $menuIndex did not show item $itemIndex ($(Get-FrontName) is in front)" }
  $item.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern).Invoke()
  Start-Sleep -Milliseconds 400
}

# Win32 dialogs show up to this UIA client as bare panes without patterns, so drive them with window messages.
function Set-DialogFileName($path) {
  $edit = Wait-Until { $f = $AE::FocusedElement; if ($f.Current.ClassName -eq 'Edit') { $f } } 5
  if (-not $edit) { throw 'file name box did not get focus' }
  [Ui]::SetText((Get-Hwnd $edit), $path)
}

function Click-DialogButton($dlg, $id) {
  $btn = $dlg.FindFirst($TS::Children, (New-Cond $AE::AutomationIdProperty $id))
  if (-not $btn) { throw "dialog button $id not found" }
  [Ui]::Click((Get-Hwnd $btn))
}
