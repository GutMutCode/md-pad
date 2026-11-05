# MdPad UI smoke test: drives a real window through open, edit, save, save-as, prompts and preview.
# It takes keyboard focus while it runs, so don't run it in the middle of writing.
# Usage: powershell -NoProfile -ExecutionPolicy Bypass -File tests\ui-smoke.ps1 [-Exe <path to MdPad.exe>]
# Keep this file ASCII: Windows PowerShell reads BOM-less scripts in the system code page.
param([string]$Exe = (Join-Path $PSScriptRoot '..\bin\Debug\net10.0-windows\MdPad.exe'))
$ErrorActionPreference = 'Stop'
$script:started = @()
. (Join-Path $PSScriptRoot 'ui-helpers.ps1')

if (-not (Test-Path $Exe)) { throw "MdPad.exe not found: $Exe (run dotnet build first)" }
$Exe = (Resolve-Path $Exe).Path

# Fresh working folder with copies of the fixtures. The sample gets CRLF to test line-ending preservation.
$work = Join-Path $env:TEMP 'mdpad-ui-smoke'
$docs = Join-Path $work 'docs'
$shots = Join-Path $work 'shots'
Remove-Item $work -Recurse -Force -ErrorAction SilentlyContinue
New-Item -ItemType Directory -Force $docs, $shots | Out-Null
Copy-Item (Join-Path $PSScriptRoot 'fixtures\*') $docs
$sample = Join-Path $docs 'sample.md'
$src = [IO.File]::ReadAllText($sample)
[IO.File]::WriteAllText($sample, $src.Replace("`r`n", "`n").Replace("`n", "`r`n"))
$copy = Join-Path $docs 'copy.md'

# Test windows keep their settings in the working folder, so the user's saved settings stay untouched.
$userFontSizeFile = Join-Path $env:LOCALAPPDATA 'MdPad\font-size.txt'
function Get-UserFontSize { if (Test-Path $userFontSizeFile) { [IO.File]::ReadAllText($userFontSizeFile) } }
$userFontSize = Get-UserFontSize
$env:MDPAD_DATA_DIR = Join-Path $work ('data-' + [guid]::NewGuid().ToString('N'))

# Files deleted from the sidebar go here, so the user's Recycle Bin stays untouched.
$trash = Join-Path $work 'trash'
$env:MDPAD_TRASH_DIR = $trash

# New documents start in this folder, so the user's notes folder stays untouched.
$env:MDPAD_NOTES_DIR = Join-Path $work 'notes'

$results = New-Object System.Collections.Generic.List[string]
function Check($name, [bool]$ok, $detail = '') {
  $results.Add(('{0}  {1}  {2}' -f $(if ($ok) { 'PASS' } else { 'FAIL' }), $name, ("$detail" -replace "`r?`n", '\n')))
}

try {
  # 1. Open a file given on the command line.
  $app = Start-App $Exe @("`"$sample`"")
  $marker = Wait-Until { Find-ByName $app.Win 'PREVIEW-OK' } 15
  Shot $app (Join-Path $shots '01-open.png')
  $title = Get-Title $app
  Check 'title after open' ($title -eq 'sample.md - MdPad') $title
  $text = Get-Text $app
  Check 'editor shows file text' ($text.Replace("`r`n", "`n") -eq $src.Replace("`r`n", "`n")) "len=$($text.Length)"
  Check 'preview rendered' ($marker -ne $null) ''
  Check 'raw HTML script blocked' ((Find-ByName $app.Win 'SCRIPT RAN') -eq $null) ''

  # 2. Undo right after opening must not wipe the document.
  Send-Keys $app @(0x11, 0x5A)
  Check 'undo after open keeps text' ((Get-Text $app) -eq $text) (Get-Title $app)

  # 3. Editing marks the document dirty and updates the preview.
  Set-Text $app ($text + "`nappended line")
  $live = Wait-Until { Find-ByName $app.Win 'appended line' } 5
  $title = Get-Title $app
  Check 'dirty mark after edit' ($title -eq '*sample.md - MdPad') $title
  Check 'preview follows edit' ($live -ne $null) ''
  Shot $app (Join-Path $shots '02-edited.png')

  # 4. Ctrl+S writes the file and keeps its CRLF line endings.
  Send-Keys $app @(0x11, 0x53)
  $title = Get-Title $app
  Check 'clean after Ctrl+S' ($title -eq 'sample.md - MdPad') $title
  $saved = [IO.File]::ReadAllText($sample)
  $loneLf = ([regex]::Matches($saved, "(?<!`r)`n")).Count
  Check 'saved with CRLF only' ($loneLf -eq 0 -and $saved.EndsWith("appended line")) "loneLF=$loneLf"

  # 5. Ctrl+Shift+S saves under a new name.
  Send-Keys $app @(0x11, 0x10, 0x53)
  $dlg = Find-Dialog $app 8
  Check 'save-as dialog' ($dlg -ne $null) ''
  if ($dlg) {
    Set-DialogFileName $copy
    Click-DialogButton $dlg '1'
    [void](Wait-Until { (Get-Title $app) -eq 'copy.md - MdPad' } 5)
  }
  $title = Get-Title $app
  Check 'title after save-as' ($title -eq 'copy.md - MdPad') $title
  Check 'copy.md written' ((Test-Path $copy) -and ([IO.File]::ReadAllText($copy) -eq $saved)) ''

  # 6. Ctrl+N opens a new document beside the unsaved one, without asking.
  Set-Text $app ((Get-Text $app) + "`nmore")
  Send-Keys $app @(0x11, 0x4E)
  Check 'no prompt on new' ((Find-Dialog $app 1) -eq $null) ''
  $title = Get-Title $app
  Check 'the new document is clean and untitled' ($title.EndsWith(' - MdPad') -and -not $title.StartsWith('*') -and -not $title.Contains('copy.md')) $title
  Check 'the new document is empty' ((Get-Text $app) -ceq '') (Get-Text $app)
  Send-KeysToFocus $app @(0x11, 0x10, 0x09)
  $title = Get-Title $app
  Check 'the unsaved document is still there' ($title -eq '*copy.md - MdPad') $title

  # 7. Closing with unsaved changes asks; No closes without saving.
  [void][Ui]::Close($app.Win)
  $dlg = Find-Dialog $app 5
  Check 'prompt on close' ($dlg -ne $null) ''
  if ($dlg) {
    [Ui]::Shot((Get-Hwnd $dlg), (Join-Path $shots '03-prompt.png'))
    Click-DialogButton $dlg '7'
  }
  Check 'exited after No' ($app.Proc.WaitForExit(5000)) ''
  Check 'copy.md untouched' ([IO.File]::ReadAllText($copy) -eq $saved) ''

  # 8. Start empty, open a file with Ctrl+O, close without a prompt.
  $app = Start-App $Exe @()
  Start-Sleep -Seconds 2
  $title = Get-Title $app
  Check 'untitled on start' ($title.EndsWith(' - MdPad') -and -not $title.StartsWith('*')) $title
  Send-Keys $app @(0x11, 0x4F)
  $dlg = Find-Dialog $app 8
  Check 'open dialog' ($dlg -ne $null) ''
  if ($dlg) {
    Set-DialogFileName $sample
    Click-DialogButton $dlg '1'
    [void](Wait-Until { (Get-Title $app) -eq 'sample.md - MdPad' } 5)
  }
  Check 'title after Ctrl+O' ((Get-Title $app) -eq 'sample.md - MdPad') (Get-Title $app)
  [void][Ui]::Close($app.Win)
  Check 'clean close needs no prompt' ($app.Proc.WaitForExit(5000)) ''

  # 9. Relative image and code block. Whether the image really loaded is visible in the screenshot.
  $app = Start-App $Exe @("`"$(Join-Path $docs 'media.md')`"")
  Check 'image element present' ((Wait-Until { Find-ByName $app.Win 'relative image' } 15) -ne $null) ''
  Start-Sleep -Milliseconds 800
  Shot $app (Join-Path $shots '04-media.png')
  [void][Ui]::Close($app.Win)
  Check 'media close' ($app.Proc.WaitForExit(5000)) ''

  # 10. Ctrl+plus, Ctrl+minus and Ctrl+0 change the text size in both panes without touching the document.
  $app = Start-App $Exe @("`"$sample`"")
  [void](Wait-Until { Find-ByName $app.Win 'PREVIEW-OK' } 15)
  $base = Get-EditorFontSize $app
  $baseHeight = Get-PreviewTextHeight $app
  Send-Keys $app @(0x11, 0xBB)        # Ctrl+=, the plus key without Shift
  $s1 = Get-EditorFontSize $app
  Check 'Ctrl+= grows text' ($s1 -gt $base) "$base -> $s1"
  Send-Keys $app @(0x11, 0x10, 0xBB)  # Ctrl+Shift+=, a literal plus
  $s2 = Get-EditorFontSize $app
  Check 'Ctrl+Shift+= grows text' ($s2 -gt $s1) "$s1 -> $s2"
  Send-Keys $app @(0x11, 0x6B)        # Ctrl+numpad plus
  $s3 = Get-EditorFontSize $app
  Check 'Ctrl+numpad plus grows text' ($s3 -gt $s2) "$s2 -> $s3"
  $grown = Wait-Until { (Get-PreviewTextHeight $app) -gt $baseHeight } 5
  Check 'preview text grows too' ($grown -ne $null) "$baseHeight -> $(Get-PreviewTextHeight $app)"
  Shot $app (Join-Path $shots '05-larger-text.png')
  Send-Keys $app @(0x11, 0xBD)        # Ctrl+-
  $s4 = Get-EditorFontSize $app
  Check 'Ctrl+- shrinks text' ($s4 -lt $s3) "$s3 -> $s4"
  Send-Keys $app @(0x11, 0x6D)        # Ctrl+numpad minus
  $s5 = Get-EditorFontSize $app
  Check 'Ctrl+numpad minus shrinks text' ($s5 -lt $s4) "$s4 -> $s5"
  Send-Keys $app @(0x11, 0x30)        # Ctrl+0
  Check 'Ctrl+0 resets text' ((Get-EditorFontSize $app) -eq $base) "$(Get-EditorFontSize $app)"
  Send-Keys $app @(0x11, 0xBB)
  Send-Keys $app @(0x11, 0x60)        # Ctrl+numpad 0
  Check 'Ctrl+numpad 0 resets text' ((Get-EditorFontSize $app) -eq $base) "$(Get-EditorFontSize $app)"
  Check 'size change keeps document clean' ((Get-Title $app) -eq 'sample.md - MdPad') (Get-Title $app)

  # 11. The shortcuts also work right after clicking in the preview, and the View menu runs the same commands.
  Click-Preview $app
  Check 'focus moved to preview' ($AE::FocusedElement.Current.AutomationId -ne 'EditorText') $AE::FocusedElement.Current.ControlType.ProgrammaticName
  Send-KeysToFocus $app @(0x11, 0xBB)
  $s6 = Get-EditorFontSize $app
  Check 'Ctrl+= works from preview' ($s6 -gt $base) "$base -> $s6"
  Invoke-MenuItem $app 2 0
  $s7 = Get-EditorFontSize $app
  Check 'menu grows text' ($s7 -gt $s6) "$s6 -> $s7"
  Invoke-MenuItem $app 2 1
  Check 'menu shrinks text' ((Get-EditorFontSize $app) -lt $s7) "$s7 -> $(Get-EditorFontSize $app)"
  Invoke-MenuItem $app 2 2
  Check 'menu resets text' ((Get-EditorFontSize $app) -eq $base) "$(Get-EditorFontSize $app)"

  # 12. The limits hold however long a key is held.
  Send-KeysRepeatedly $app @(0x11, 0xBD) 60
  $min = Get-EditorFontSize $app
  Check 'minimum size holds' ([math]::Abs($min - $base * 8 / 15) -lt 0.01) "$min"
  Send-KeysRepeatedly $app @(0x11, 0xBB) 60
  $max = Get-EditorFontSize $app
  Check 'maximum size holds' ([math]::Abs($max - $base * 48 / 15) -lt 0.01) "$max"

  # 13. The size survives a restart, in both panes.
  Send-Keys $app @(0x11, 0x30)
  Send-Keys $app @(0x11, 0xBB)
  Send-Keys $app @(0x11, 0xBB)
  $kept = Get-EditorFontSize $app
  Start-Sleep -Milliseconds 500
  $keptHeight = Get-PreviewTextHeight $app
  [void][Ui]::Close($app.Win)
  Check 'closes without prompt after size change' ($app.Proc.WaitForExit(5000)) ''
  $app = Start-App $Exe @("`"$sample`"")
  [void](Wait-Until { Find-ByName $app.Win 'PREVIEW-OK' } 15)
  Check 'editor size kept after restart' ((Get-EditorFontSize $app) -eq $kept) "$kept -> $(Get-EditorFontSize $app)"
  Check 'preview size kept after restart' ([math]::Abs((Get-PreviewTextHeight $app) - $keptHeight) -lt 1) "$keptHeight -> $(Get-PreviewTextHeight $app)"
  [void][Ui]::Close($app.Win)
  Check 'restart close' ($app.Proc.WaitForExit(5000)) ''
  Check 'user font size untouched' ((Get-UserFontSize) -eq $userFontSize) ''

  # 14. The shortcuts work in Hangul input mode, even in the middle of composing a syllable.
  # A composing letter is drawn in place and reaches the document only when it finishes.
  $app = Start-App $Exe @()
  Start-Sleep -Seconds 2
  $giyeok = [string][char]0x3131
  $toggled = Enter-Hangul $app
  if ($toggled -ne $null) {
    $h0 = Get-EditorFontSize $app
    Send-KeysToFocus $app @(0x11, 0xBB)
    $h1 = Get-EditorFontSize $app
    Check 'Ctrl+= works in Hangul mode' ($h1 -gt $h0) "$h0 -> $h1"
    $before = Get-Text $app
    Send-KeysToFocus $app @(0x52)
    Check 'a composing letter is not in the document yet' ((Get-Text $app) -ceq $before) "'$(Get-Text $app)'"
    Send-KeysToFocus $app @(0x11, 0xBB)
    $h2 = Get-EditorFontSize $app
    Check 'Ctrl+= works while composing' ($h2 -gt $h1) "$h1 -> $h2"
    Check 'Ctrl finishes the composing letter' ((Get-Text $app) -ceq ($before + $giyeok)) "'$(Get-Text $app)'"

    # Ctrl+B in the middle of a syllable finishes it first: typing goes between the stars, the next Ctrl+B leaves them.
    $composed = (Get-Text $app) + $giyeok
    Send-KeysToFocus $app @(0x52)
    Send-KeysToFocus $app @(0x11, 0x42)
    Check 'Ctrl+B while composing' ((Get-Text $app) -ceq ($composed + '****')) "'$(Get-Text $app)'"
    Send-KeysToFocus $app @(0x52)
    Send-KeysToFocus $app @(0x11, 0x42)
    Check 'Hangul goes between the stars' ((Get-Text $app) -ceq ($composed + '**' + $giyeok + '**')) "'$(Get-Text $app)'"
    Send-KeysToFocus $app @(0x52)
    Send-KeysToFocus $app @(0x20)
    Check 'Ctrl+B while composing leaves the stars' ((Get-Text $app) -ceq ($composed + '**' + $giyeok + '**' + $giyeok + ' ')) "'$(Get-Text $app)'"

    # A composing letter is drawn in the middle of a line without covering what follows; the screenshot shows it.
    Set-Text $app 'abcdef'
    Send-Keys $app @(0x11, 0x24)
    Send-KeysToFocus $app @(0x27)
    Send-KeysToFocus $app @(0x27)
    Send-KeysToFocus $app @(0x52)
    Start-Sleep -Milliseconds 300
    Shot $app (Join-Path $shots '06a-composing.png')
    Send-KeysToFocus $app @(0x20)
    Check 'a letter composed mid-line lands in place' ((Get-Text $app) -ceq ('ab' + $giyeok + ' cdef')) "'$(Get-Text $app)'"

    # Nothing that takes the focus away may lose the composing letter.
    Set-Text $app 'PREVIEW-OK'
    [void](Wait-Until { Find-ByName $app.Win 'PREVIEW-OK' } 5)
    Send-Keys $app @(0x11, 0x23)
    Send-KeysToFocus $app @(0x52)
    Click-Preview $app
    Check 'clicking the preview keeps the composing letter' ((Get-Text $app) -ceq ('PREVIEW-OK' + $giyeok)) "'$(Get-Text $app)'"
    Send-Keys $app @(0x11, 0x23)
    Send-KeysToFocus $app @(0x52)
    $other = Start-App $Exe @()
    [void][Ui]::SetForegroundWindow($other.Hwnd)
    Start-Sleep -Seconds 1
    Check 'another window keeps the composing letter' ((Get-Text $app) -ceq ('PREVIEW-OK' + $giyeok + $giyeok)) "'$(Get-Text $app)'"
    [void][Ui]::Close($other.Win)
    Check 'second window closed' ($other.Proc.WaitForExit(5000)) ''
    Set-Text $app 'abcdef'
    Send-Keys $app @(0x11, 0x23)
    Send-KeysToFocus $app @(0x52)
    $area = (Get-Editor $app).Current.BoundingRectangle
    [Ui]::ClickAt($app.Hwnd, [int]($area.Left + 200), [int]($area.Top + 200))
    Start-Sleep -Milliseconds 300
    Check 'clicking the text keeps the composing letter' ((Get-Text $app) -ceq ('abcdef' + $giyeok)) "'$(Get-Text $app)'"
    Send-KeysToFocus $app @(0x11, 0x5A)
    Check 'undoing the finished letter works' ((Get-Text $app) -ceq 'abcdef') "'$(Get-Text $app)'"

    # A run of typing is undone in one step, also in Hangul.
    Set-Text $app ''
    Send-Keys $app @(0x52)
    Send-KeysToFocus $app @(0x20)
    Send-KeysToFocus $app @(0x52)
    Send-KeysToFocus $app @(0x20)
    Check 'typed two letters' ((Get-Text $app) -ceq ($giyeok + ' ' + $giyeok + ' ')) "'$(Get-Text $app)'"
    Send-KeysToFocus $app @(0x11, 0x5A)
    Check 'Ctrl+Z undoes a run of typing in one step' ((Get-Text $app) -ceq '') "'$(Get-Text $app)'"
  }
  else { $results.Add("SKIP  Hangul input mode  editor shows '$(Get-Text $app)'; no Korean IME in this session?") }
  if ($toggled) { Send-KeysToFocus $app @(0x15) }
  [void][Ui]::Close($app.Win)
  $dlg = Find-Dialog $app 5
  if ($dlg) { Click-DialogButton $dlg '7' }
  Check 'Hangul test window closed' ($app.Proc.WaitForExit(5000)) ''

  # 15. Ctrl+B and Ctrl+I wrap a selection, stack and unwrap, and keep the selection on the words.
  $app = Start-App $Exe @("`"$sample`"")
  [void](Wait-Until { Find-ByName $app.Win 'PREVIEW-OK' } 15)
  Click-Preview $app
  Send-KeysToFocus $app @(0x11, 0x42)
  Check 'Ctrl+B from preview returns to editor' ($AE::FocusedElement.Current.AutomationId -eq 'EditorText') (Get-Title $app)
  Set-Text $app 'one two three'
  Select-Text $app 'two'
  Send-Keys $app @(0x11, 0x42)
  Check 'Ctrl+B wraps selection' ((Get-Text $app) -ceq 'one **two** three') (Get-Text $app)
  Check 'selection stays on the words' ((Get-SelectedText $app) -ceq 'two') (Get-SelectedText $app)
  Send-KeysToFocus $app @(0x11, 0x49)
  Check 'Ctrl+I stacks on bold' ((Get-Text $app) -ceq 'one ***two*** three') (Get-Text $app)
  Send-KeysToFocus $app @(0x11, 0x42)
  Check 'Ctrl+B removes only bold' ((Get-Text $app) -ceq 'one *two* three') (Get-Text $app)
  Send-KeysToFocus $app @(0x11, 0x49)
  Check 'Ctrl+I removes italic' ((Get-Text $app) -ceq 'one two three') (Get-Text $app)
  Send-KeysToFocus $app @(0x11, 0x42)
  Send-KeysToFocus $app @(0x11, 0x5A)
  Check 'Ctrl+Z undoes it in one step' ((Get-Text $app) -ceq 'one two three') (Get-Text $app)

  # Selecting the stars too unwraps; a trailing space from a double-click stays outside the stars.
  Set-Text $app 'a **b** c'
  Select-Text $app '**b**'
  Send-Keys $app @(0x11, 0x42)
  Check 'selecting the stars too unwraps' ((Get-Text $app) -ceq 'a b c') (Get-Text $app)
  Set-Text $app 'one two three'
  Select-Text $app 'two '
  Send-Keys $app @(0x11, 0x42)
  Check 'trailing space stays outside' ((Get-Text $app) -ceq 'one **two** three') (Get-Text $app)

  # Without a selection the stars appear around the caret, and the next press steps out of them.
  Set-Text $app 'x'
  Send-Keys $app @(0x11, 0x23)
  Send-KeysToFocus $app @(0x11, 0x42)
  Check 'no selection adds stars' ((Get-Text $app) -ceq 'x****') (Get-Text $app)
  Send-KeysToFocus $app @(0x41)
  Check 'typing goes between the stars' ((Get-Text $app) -ceq 'x**a**') (Get-Text $app)
  Send-KeysToFocus $app @(0x11, 0x42)
  Send-KeysToFocus $app @(0x42)
  Check 'next press steps out' ((Get-Text $app) -ceq 'x**a**b') (Get-Text $app)
  Set-Text $app 'x'
  Send-Keys $app @(0x11, 0x23)
  Send-KeysToFocus $app @(0x11, 0x49)
  Send-KeysToFocus $app @(0x11, 0x49)
  Check 'pressing twice leaves nothing' ((Get-Text $app) -ceq 'x') (Get-Text $app)
  Set-Text $app '* item '
  Send-Keys $app @(0x11, 0x23)
  Send-KeysToFocus $app @(0x11, 0x49)
  Send-KeysToFocus $app @(0x41)
  Send-KeysToFocus $app @(0x11, 0x49)
  Send-KeysToFocus $app @(0x42)
  Check 'list bullet is not emphasis' ((Get-Text $app) -ceq '* item *a*b') (Get-Text $app)

  # The Format menu runs the same commands.
  Set-Text $app 'one two three'
  Select-Text $app 'two'
  Invoke-MenuItem $app 1 0
  Check 'menu bold' ((Get-Text $app) -ceq 'one **two** three') (Get-Text $app)
  Invoke-MenuItem $app 1 1
  Check 'menu italic' ((Get-Text $app) -ceq 'one ***two*** three') (Get-Text $app)

  # The preview shows them, also when a Korean particle follows closing punctuation.
  Set-Text $app ('plain **bold** *italic* ***both***' + "`n`n" + '**"quoted"**' + [string][char]0xC744)
  Check 'bold before a Korean particle renders' ((Wait-Until { Find-ByName $app.Win '"quoted"' } 5) -ne $null) ''
  Check 'bold renders' ((Find-ByName $app.Win 'bold') -ne $null) ''
  Check 'italic renders' ((Find-ByName $app.Win 'italic') -ne $null) ''
  Start-Sleep -Milliseconds 300
  Shot $app (Join-Path $shots '06-emphasis.png')
  [void][Ui]::Close($app.Win)
  $dlg = Find-Dialog $app 5
  if ($dlg) { Click-DialogButton $dlg '7' }
  Check 'emphasis test window closed' ($app.Proc.WaitForExit(5000)) ''

  # 16. Org-mode keys add headings and list items and change their level, with real key presses.
  $app = Start-App $Exe @()
  Start-Sleep -Seconds 2
  Set-Text $app "# Title`nbody"
  Send-Keys $app @(0x11, 0x23)
  Send-KeysToFocus $app @(0x11, 0x0D)
  Check 'Ctrl+Enter adds a heading after the section' ((Get-NText $app) -ceq "# Title`nbody`n`n# ") (Get-NText $app)
  Type-Keys $app 'Next'
  Send-KeysToFocus $app @(0x12, 0x27)
  Check 'Alt+Right demotes a heading' ((Get-NText $app) -ceq "# Title`nbody`n`n## Next") (Get-NText $app)
  Send-KeysToFocus $app @(0x12, 0x25)
  Check 'Alt+Left promotes a heading' ((Get-NText $app) -ceq "# Title`nbody`n`n# Next") (Get-NText $app)
  Send-KeysToFocus $app @(0x12, 0x0D)
  Check 'Alt+Enter adds a heading of the same level' ((Get-NText $app) -ceq "# Title`nbody`n`n# Next`n`n# ") (Get-NText $app)
  Type-Keys $app 'x'
  Send-KeysToFocus $app @(0x11, 0x10, 0x4C)
  Check 'Ctrl+Shift+L makes a list item' ((Get-NText $app) -ceq "# Title`nbody`n`n# Next`n`n- x") (Get-NText $app)
  Send-KeysToFocus $app @(0x12, 0x0D)
  Type-Keys $app 'y'
  Send-KeysToFocus $app @(0x12, 0x27)
  Send-KeysToFocus $app @(0x12, 0x0D)
  Type-Keys $app 'z'
  Send-KeysToFocus $app @(0x12, 0x27)
  $list = "# Title`nbody`n`n# Next`n`n"
  Check 'Alt+Enter and Alt+Right build a nested list' ((Get-NText $app) -ceq ($list + "- x`n  - y`n    - z")) (Get-NText $app)
  Send-KeysToFocus $app @(0x26)
  Send-KeysToFocus $app @(0x12, 0x10, 0x25)
  Check 'Alt+Shift+Left moves the children too' ((Get-NText $app) -ceq ($list + "- x`n- y`n  - z")) (Get-NText $app)
  Send-KeysToFocus $app @(0x11, 0x5A)
  Check 'Ctrl+Z undoes a level change in one step' ((Get-NText $app) -ceq ($list + "- x`n  - y`n    - z")) (Get-NText $app)
  Invoke-MenuItem $app 1 10
  Check 'Format menu changes the level too' ((Get-NText $app) -ceq ($list + "- x`n- y`n    - z")) (Get-NText $app)
  Start-Sleep -Milliseconds 400
  Shot $app (Join-Path $shots '07-outline.png')

  # Ctrl+Enter adds the same kind of thing as the current line, like C-RET in Doom Emacs.
  Set-Text $app '- a'
  Send-Keys $app @(0x11, 0x23)
  Send-KeysToFocus $app @(0x11, 0x0D)
  Check 'Ctrl+Enter on a bullet adds an item' ((Get-NText $app) -ceq "- a`n- ") (Get-NText $app)
  Type-Keys $app 'b'
  Send-KeysToFocus $app @(0x11, 0x0D)
  Check 'Ctrl+Enter again continues the list' ((Get-NText $app) -ceq "- a`n- b`n- ") (Get-NText $app)
  Set-Text $app "1. a`n2. b"
  Send-Keys $app @(0x11, 0x24)
  Send-KeysToFocus $app @(0x11, 0x0D)
  Check 'Ctrl+Enter on a number adds and renumbers' ((Get-NText $app) -ceq "1. a`n2. `n3. b") (Get-NText $app)
  Set-Text $app '- [x] a'
  Send-Keys $app @(0x11, 0x23)
  Send-KeysToFocus $app @(0x11, 0x0D)
  Check 'Ctrl+Enter on a checkbox adds an empty checkbox' ((Get-NText $app) -ceq "- [x] a`n- [ ] ") (Get-NText $app)
  Set-Text $app "- a`n  text`n- c"
  Send-Keys $app @(0x11, 0x24)
  Send-KeysToFocus $app @(0x28)
  Send-KeysToFocus $app @(0x11, 0x0D)
  Check 'Ctrl+Enter in text inside an item adds an item' ((Get-NText $app) -ceq "- a`n  text`n- `n- c") (Get-NText $app)
  Set-Text $app "- a`n`n- b"
  Send-Keys $app @(0x11, 0x24)
  Send-KeysToFocus $app @(0x11, 0x0D)
  Check 'Ctrl+Enter keeps the spacing of a loose list' ((Get-NText $app) -ceq "- a`n`n- `n`n- b") (Get-NText $app)
  Set-Text $app "| a |`n| - |`n| 1 |"
  Send-Keys $app @(0x11, 0x23)
  Send-KeysToFocus $app @(0x11, 0x0D)
  Check 'Ctrl+Enter on a table adds a row' ((Get-NText $app) -ceq "| a |`n| - |`n| 1 |`n|  |") (Get-NText $app)
  Set-Text $app "# A`n- a"
  Send-Keys $app @(0x11, 0x23)
  Invoke-MenuItem $app 1 2
  Check 'the Format menu still adds a heading from a list' ((Get-NText $app) -ceq "# A`n- a`n`n# ") (Get-NText $app)
  [void][Ui]::Close($app.Win)
  $dlg = Find-Dialog $app 5
  if ($dlg) { Click-DialogButton $dlg '7' }
  Check 'outline test window closed' ($app.Proc.WaitForExit(5000)) ''

  # 17. Vim mode stays off until the View menu turns it on; then letters are commands.
  $vimDoc = Join-Path $docs 'vim.md'
  [IO.File]::WriteAllText($vimDoc, "one two three`nsecond line`nthird`n")
  $app = Start-App $Exe @("`"$vimDoc`"")
  Start-Sleep -Seconds 2
  Check 'vim bar hidden by default' ((Find-ById $app.Win 'VimStatus') -eq $null) ''
  Invoke-MenuItem $app 2 3
  Check 'View menu turns vim mode on' ((Get-VimStatus $app) -ceq 'NORMAL') (Get-VimStatus $app)
  Send-Keys $app @(0x1B)
  Type-Keys $app 'w'
  Type-Keys $app 'dw'
  Check 'dw deletes a word' ((Get-NText $app) -ceq "one three`nsecond line`nthird`n") (Get-NText $app)
  Type-Keys $app 'u'
  Check 'u undoes it' ((Get-NText $app) -ceq "one two three`nsecond line`nthird`n") (Get-NText $app)
  Type-Keys $app 'jdd'
  Check 'jdd deletes a line' ((Get-NText $app) -ceq "one two three`nthird`n") (Get-NText $app)
  Type-Keys $app 'P'
  Check 'P pastes it back' ((Get-NText $app) -ceq "one two three`nsecond line`nthird`n") (Get-NText $app)
  Type-Keys $app '2d'
  Check 'status shows the keys being typed' ((Get-VimStatus $app) -like 'NORMAL*2d*') (Get-VimStatus $app)
  Send-KeysToFocus $app @(0x1B)
  Type-Keys $app 'ihi '
  Check 'i goes to insert mode' ((Get-VimStatus $app) -ceq 'INSERT') (Get-VimStatus $app)
  Check 'insert mode types text' ((Get-NText $app) -ceq "one two three`nhi second line`nthird`n") (Get-NText $app)
  Send-KeysToFocus $app @(0x1B)
  Check 'Esc returns to normal mode' ((Get-VimStatus $app) -ceq 'NORMAL') (Get-VimStatus $app)
  Shot $app (Join-Path $shots '08-vim-normal.png')
  Type-Keys $app 'Vj'
  Check 'V selects lines' ((Get-VimStatus $app) -ceq 'V-LINE') (Get-VimStatus $app)
  Shot $app (Join-Path $shots '09-vim-visual.png')
  Send-KeysToFocus $app @(0x1B)

  # Command line: save, search, and app shortcuts still work in normal mode.
  Type-Keys $app ':w'
  Send-KeysToFocus $app @(0x0D)
  Check ':w saves the file' ([IO.File]::ReadAllText($vimDoc) -ceq "one two three`nhi second line`nthird`n") ''
  Check ':w leaves a clean title' ((Get-Title $app) -ceq 'vim.md - MdPad') (Get-Title $app)
  Type-Keys $app '/third'
  Send-KeysToFocus $app @(0x0D)
  Type-Keys $app 'x'
  Check '/ jumps to the match' ((Get-NText $app) -ceq "one two three`nhi second line`nhird`n") (Get-NText $app)
  Send-KeysToFocus $app @(0x11, 0x53)
  Check 'Ctrl+S still saves in normal mode' ([IO.File]::ReadAllText($vimDoc) -ceq "one two three`nhi second line`nhird`n") ''
  $sizeBefore = Get-EditorFontSize $app
  Send-KeysToFocus $app @(0x11, 0xBB)
  Check 'Ctrl+= still works in normal mode' ((Get-EditorFontSize $app) -gt $sizeBefore) ''
  Send-KeysToFocus $app @(0x11, 0x30)
  Send-KeysToFocus $app @(0x12, 0x0D)
  Check 'Alt+Enter from normal mode goes to insert mode' ((Get-VimStatus $app) -ceq 'INSERT') (Get-VimStatus $app)
  Send-KeysToFocus $app @(0x1B)

  # Leader key: Space, then a second key, one after the other.
  Set-Text $app 'plain line'
  Send-Keys $app @(0x1B)
  Type-Keys $app ' '
  Check 'Space waits for the next key' ((Get-VimStatus $app) -like 'NORMAL*SPC*') (Get-VimStatus $app)
  Shot $app (Join-Path $shots '10-leader.png')
  Type-Keys $app 'h'
  Check 'Space then h makes a heading' ((Get-NText $app) -ceq '# plain line') (Get-NText $app)
  Check 'Space then h leaves normal mode on' ((Get-VimStatus $app) -ceq 'NORMAL') (Get-VimStatus $app)
  Type-Keys $app ' h'
  Check 'Space then h again removes it' ((Get-NText $app) -ceq 'plain line') (Get-NText $app)
  Type-Keys $app ' i'
  Check 'Space then i makes a list item' ((Get-NText $app) -ceq '- plain line') (Get-NText $app)
  Send-KeysToFocus $app @(0x11, 0x10, 0x48)
  Check 'Ctrl+Shift+H makes a heading' ((Get-NText $app) -ceq '# plain line') (Get-NText $app)
  Send-KeysToFocus $app @(0x11, 0x10, 0x48)
  Check 'Ctrl+Shift+H again removes it' ((Get-NText $app) -ceq 'plain line') (Get-NText $app)

  # Text shrinking outside vim commands must not take the window down: the cursor would point past the end.
  Set-Text $app 'short'
  Send-Keys $app @(0x1B)
  Type-Keys $app 'Along typed text here'
  Send-KeysToFocus $app @(0x1B)
  $typedLong = Get-NText $app
  Send-KeysToFocus $app @(0x11, 0x5A)
  Start-Sleep -Milliseconds 500
  Check 'Ctrl+Z in normal mode keeps the window alive' (-not $app.Proc.HasExited) ''
  Check 'Ctrl+Z in normal mode shortens the text' ((Get-NText $app).Length -lt $typedLong.Length) "'$(Get-NText $app)'"
  Check 'Ctrl+Z in normal mode stays in normal mode' ((Get-VimStatus $app) -ceq 'NORMAL') (Get-VimStatus $app)
  Set-Text $app 'x'
  Start-Sleep -Milliseconds 500
  Check 'a much shorter text keeps the window alive' (-not $app.Proc.HasExited) ''

  # Motions keep the cursor in view and only scroll when they must.
  $long = (1..300 | ForEach-Object { "line $_" }) -join "`n"
  Set-Text $app $long
  Send-Keys $app @(0x1B)
  Type-Keys $app 'gg'
  Type-Keys $app 'jjj'
  Check 'small moves do not scroll' ((Get-ScrollPercent $app) -lt 1) "$(Get-ScrollPercent $app)"
  Type-Keys $app 'G'
  Check 'G scrolls to the end' ((Get-ScrollPercent $app) -gt 90) "$(Get-ScrollPercent $app)"
  Type-Keys $app 'gg'
  Check 'gg scrolls to the start' ((Get-ScrollPercent $app) -lt 1) "$(Get-ScrollPercent $app)"
  1..4 | ForEach-Object { Send-KeysToFocus $app @(0x11, 0x44) }
  Check 'Ctrl+D scrolls down' ((Get-ScrollPercent $app) -gt 1) "$(Get-ScrollPercent $app)"

  # :q! closes without asking.
  Type-Keys $app ':q!'
  Send-KeysToFocus $app @(0x0D)
  Check ':q! closes a changed document without asking' ($app.Proc.WaitForExit(5000)) ''

  # 18. Vim mode is remembered. In Hangul input mode the keys are still commands, and insert mode keeps Hangul.
  $app = Start-App $Exe @("`"$vimDoc`"")
  Start-Sleep -Seconds 2
  Check 'vim mode is remembered' ((Get-VimStatus $app) -ceq 'NORMAL') (Get-VimStatus $app)
  Set-Text $app ''
  Send-Keys $app @(0x1B)
  Type-Keys $app 'i'
  $toggled = Enter-Hangul $app
  if ($toggled -ne $null) {
    Set-Text $app ''
    Send-Keys $app @(0x1B)
    Type-Keys $app 'i'
    Send-KeysToFocus $app @(0x52)
    $typed = $giyeok
    Send-KeysToFocus $app @(0x1B)
    Check 'Esc while composing keeps the letter' ((Get-Text $app) -ceq $typed) "'$typed' -> '$(Get-Text $app)'"
    Check 'Esc while composing returns to normal mode' ((Get-VimStatus $app) -ceq 'NORMAL') (Get-VimStatus $app)
    Type-Keys $app 'jkhl'
    Check 'Hangul mode: motion keys type nothing' ((Get-Text $app) -ceq $typed) "'$(Get-Text $app)'"
    Type-Keys $app 'x'
    Check 'Hangul mode: x deletes' ((Get-Text $app).Length -eq ($typed.Length - 1)) "'$(Get-Text $app)'"
    Type-Keys $app 'u'
    Check 'Hangul mode: u undoes' ((Get-Text $app) -ceq $typed) "'$(Get-Text $app)'"
    Type-Keys $app 'A'
    Send-KeysToFocus $app @(0x52)
    Send-KeysToFocus $app @(0x1B)
    Check 'insert mode keeps Hangul input' ((Get-Text $app) -ceq ($typed + $giyeok)) "'$(Get-Text $app)'"
    $typed = Get-Text $app
    Type-Keys $app ':w'
    Send-KeysToFocus $app @(0x0D)
    Check 'Hangul mode: :w still saves' ([IO.File]::ReadAllText($vimDoc) -ceq $typed) "'$([IO.File]::ReadAllText($vimDoc))'"
    $ga = [string][char]0xAC00
    $na = [string][char]0xB098
    Set-Text $app ($ga + ' ' + $na)
    Send-Keys $app @(0x1B)
    Type-Keys $app '/'
    Send-KeysToFocus $app @(0x53)     # s and k compose the second syllable
    Send-KeysToFocus $app @(0x4B)
    Send-KeysToFocus $app @(0x0D)
    Type-Keys $app 'x'
    Check 'Hangul mode: / takes Hangul' ((Get-Text $app) -ceq ($ga + ' ')) "'$(Get-Text $app)'"
    Set-Text $app '- '
    Send-Keys $app @(0x1B)
    Type-Keys $app 'A'
    Send-KeysToFocus $app @(0x52)
    Send-KeysToFocus $app @(0x12, 0x0D)
    Check 'Alt+Enter while composing finishes the letter first' ((Get-NText $app) -ceq ("- " + $giyeok + "`n- ")) "'$(Get-NText $app)'"
    Send-KeysToFocus $app @(0x52)
    Send-KeysToFocus $app @(0x11, 0x0D)
    Check 'Ctrl+Enter while composing finishes the letter first' ((Get-NText $app) -ceq ("- " + $giyeok + "`n- " + $giyeok + "`n- ")) "'$(Get-NText $app)'"
    Send-KeysToFocus $app @(0x1B)
    Set-Text $app 'abc'
    Send-Keys $app @(0x1B)
    Type-Keys $app ' h'
    Check 'Hangul mode: Space then h makes a heading' ((Get-NText $app) -ceq '# abc') "'$(Get-NText $app)'"
    Set-Text $app 'abc'
    Send-Keys $app @(0x1B)
    Type-Keys $app 'ysiw*'
    Check 'Hangul mode: ysiw* wraps a word' ((Get-NText $app) -ceq '*abc*') "'$(Get-NText $app)'"
    Set-Text $app "# A`nalpha`n`n# B"
    Send-Keys $app @(0x1B)
    Type-Keys $app 'gg'
    Send-KeysToFocus $app @(0x09)
    Type-Keys $app 'jx'
    Check 'Hangul mode: Tab folds and j skips it' ((Get-NText $app) -ceq "# A`nalpha`n`n B") "'$(Get-NText $app)'"
    Type-Keys $app 'zR'
    Check 'Hangul mode: z commands type nothing' ((Get-NText $app) -ceq "# A`nalpha`n`n B") "'$(Get-NText $app)'"
  }
  else { $results.Add("SKIP  Vim in Hangul input mode  editor shows '$(Get-Text $app)'; no Korean IME in this session?") }
  if ($toggled) { Send-KeysToFocus $app @(0x15) }

  # Turning vim mode off gives the keys back to typing.
  Invoke-MenuItem $app 2 3
  Check 'View menu turns vim mode off' ((Find-ById $app.Win 'VimStatus') -eq $null) ''
  Set-Text $app ''
  Send-Keys $app @(0x4A)
  Check 'with vim mode off, j types a letter' ((Get-Text $app) -ceq 'j') "'$(Get-Text $app)'"
  Type-Keys $app ' h'
  Check 'with vim mode off, Space types a space' ((Get-Text $app) -ceq 'j h') "'$(Get-Text $app)'"
  Send-KeysToFocus $app @(0x11, 0x10, 0x48)
  Check 'with vim mode off, Ctrl+Shift+H makes a heading' ((Get-Text $app) -ceq '# j h') "'$(Get-Text $app)'"
  [void][Ui]::Close($app.Win)
  $dlg = Find-Dialog $app 5
  if ($dlg) { Click-DialogButton $dlg '7' }
  Check 'vim test window closed' ($app.Proc.WaitForExit(5000)) ''

  # 19. Doom Emacs keys, with real key presses: moving sections, adding above and below, checkboxes.
  $app = Start-App $Exe @()
  Start-Sleep -Seconds 2
  Set-Text $app "# A`na`n`n# B`nb"
  Send-Keys $app @(0x11, 0x24)
  Send-KeysToFocus $app @(0x12, 0x28)
  Check 'Alt+Down moves a section' ((Get-NText $app) -ceq "# B`nb`n`n# A`na") (Get-NText $app)
  Send-KeysToFocus $app @(0x12, 0x26)
  Check 'Alt+Up moves it back' ((Get-NText $app) -ceq "# A`na`n`n# B`nb") (Get-NText $app)
  Send-KeysToFocus $app @(0x12, 0x4A)
  Check 'Alt+J moves a section too' ((Get-NText $app) -ceq "# B`nb`n`n# A`na") (Get-NText $app)
  Send-KeysToFocus $app @(0x12, 0x4B)
  Check 'Alt+K moves it back' ((Get-NText $app) -ceq "# A`na`n`n# B`nb") (Get-NText $app)
  Send-KeysToFocus $app @(0x11, 0x5A)
  Check 'Ctrl+Z undoes a move in one step' ((Get-NText $app) -ceq "# B`nb`n`n# A`na") (Get-NText $app)
  Set-Text $app '## A'
  Send-Keys $app @(0x11, 0x24)
  Send-KeysToFocus $app @(0x12, 0x4C)
  Check 'Alt+L demotes' ((Get-NText $app) -ceq '### A') (Get-NText $app)
  Send-KeysToFocus $app @(0x12, 0x48)
  Check 'Alt+H promotes' ((Get-NText $app) -ceq '## A') (Get-NText $app)
  Set-Text $app "a`nb"
  Send-Keys $app @(0x11, 0x24)
  Send-KeysToFocus $app @(0x12, 0x10, 0x28)
  Check 'Alt+Shift+Down moves a line' ((Get-NText $app) -ceq "b`na") (Get-NText $app)
  Send-KeysToFocus $app @(0x12, 0x10, 0x4B)
  Check 'Alt+Shift+K moves it back' ((Get-NText $app) -ceq "a`nb") (Get-NText $app)
  Set-Text $app '- a'
  Send-Keys $app @(0x11, 0x23)
  Send-KeysToFocus $app @(0x12, 0x10, 0x0D)
  Check 'Alt+Shift+Enter adds a checkbox item' ((Get-NText $app) -ceq "- a`n- [ ] ") (Get-NText $app)
  Type-Keys $app 'x'
  Send-KeysToFocus $app @(0x11, 0x10, 0x58)
  Check 'Ctrl+Shift+X checks it' ((Get-NText $app) -ceq "- a`n- [x] x") (Get-NText $app)
  Send-KeysToFocus $app @(0x11, 0x10, 0x0D)
  Check 'Ctrl+Shift+Enter adds above' ((Get-NText $app) -ceq "- a`n- [ ] `n- [x] x") (Get-NText $app)
  Set-Text $app '# A'
  Send-Keys $app @(0x11, 0x23)
  Send-KeysToFocus $app @(0x11, 0x12, 0x0D)
  Check 'Ctrl+Alt+Enter adds a subheading' ((Get-NText $app) -ceq "# A`n`n## ") (Get-NText $app)

  # The same keys and the leader in vim mode.
  Invoke-MenuItem $app 2 3
  Set-Text $app "# A`na`n`n# B`nb"
  Send-Keys $app @(0x1B)
  Type-Keys $app 'gg'
  Send-KeysToFocus $app @(0x12, 0x28)
  Check 'Alt+Down in normal mode moves a section' ((Get-NText $app) -ceq "# B`nb`n`n# A`na") (Get-NText $app)
  Check 'Alt+Down stays in normal mode' ((Get-VimStatus $app) -ceq 'NORMAL') (Get-VimStatus $app)
  Type-Keys $app 'j'
  Type-Keys $app ' sk'
  Check 'Space s k moves the section under the cursor' ((Get-NText $app) -ceq "# A`na`n`n# B`nb") (Get-NText $app)
  $beforeList = Get-NText $app
  Set-Text $app '- a'
  Send-Keys $app @(0x1B)
  Send-KeysToFocus $app @(0x11, 0x0D)
  Check 'Ctrl+Enter in normal mode adds an item' ((Get-NText $app) -ceq "- a`n- ") (Get-NText $app)
  Check 'Ctrl+Enter from normal mode goes to insert mode' ((Get-VimStatus $app) -ceq 'INSERT') (Get-VimStatus $app)
  Send-KeysToFocus $app @(0x1B)
  Set-Text $app $beforeList
  Send-Keys $app @(0x1B)
  Type-Keys $app 'gg'
  Type-Keys $app ']h'
  Type-Keys $app 'x'
  Check ']h goes to the next heading' ((Get-NText $app) -ceq "# A`na`n`n B`nb") (Get-NText $app)
  Type-Keys $app 'u'
  Type-Keys $app 'gg'
  Type-Keys $app 'daR'
  Check 'daR deletes a section' ((Get-NText $app) -ceq "# B`nb") (Get-NText $app)
  Set-Text $app "one`ntwo`n`nthree"
  Send-Keys $app @(0x1B)
  Type-Keys $app 'gg'
  Type-Keys $app 'dap'
  Check 'dap deletes a paragraph' ((Get-NText $app) -ceq 'three') (Get-NText $app)
  Type-Keys $app ' x'
  Check 'Space x adds a checkbox' ((Get-NText $app) -ceq '- [ ] three') (Get-NText $app)
  Type-Keys $app ' x'
  Check 'Space x checks it' ((Get-NText $app) -ceq '- [x] three') (Get-NText $app)
  Type-Keys $app '] '
  Check '] Space adds a blank line' ((Get-NText $app) -ceq "- [x] three`n") (Get-NText $app)
  Shot $app (Join-Path $shots '11-doom-keys.png')
  [void][Ui]::Close($app.Win)
  $dlg = Find-Dialog $app 5
  if ($dlg) { Click-DialogButton $dlg '7' }
  Check 'doom keys test window closed' ($app.Proc.WaitForExit(5000)) ''

  # 20. Surround, folding and narrowing in vim mode, with real key presses. The saved file always holds the whole document.
  $foldDoc = Join-Path $docs 'fold.md'
  $whole = "# A`nalpha`n`n## B`nbeta`n`n# C`ngamma`n"
  [IO.File]::WriteAllText($foldDoc, $whole)
  $app = Start-App $Exe @("`"$foldDoc`"")
  [void](Wait-Until { Find-ByName $app.Win 'gamma' } 15)
  Check 'vim mode is on for the fold tests' ((Get-VimStatus $app) -ceq 'NORMAL') (Get-VimStatus $app)

  Set-Text $app 'a word b'
  Send-Keys $app @(0x1B)
  Type-Keys $app 'wysiw"'
  Check 'ysiw" wraps a word' ((Get-NText $app) -ceq 'a "word" b') (Get-NText $app)
  Type-Keys $app 'u'
  Check 'u undoes surround in one step' ((Get-NText $app) -ceq 'a word b') (Get-NText $app)
  Type-Keys $app 'ysiw)'
  Check 'ysiw) wraps tightly' ((Get-NText $app) -ceq 'a (word) b') (Get-NText $app)
  Type-Keys $app 'lcs)*'
  Check 'cs)* changes the pair' ((Get-NText $app) -ceq 'a *word* b') (Get-NText $app)
  Type-Keys $app 'lds*'
  Check 'ds* removes the pair' ((Get-NText $app) -ceq 'a word b') (Get-NText $app)
  Type-Keys $app 'viwS]'
  Check 'Visual S wraps the selection' ((Get-NText $app) -ceq 'a [word] b') (Get-NText $app)
  Check 'Visual S returns to normal mode' ((Get-VimStatus $app) -ceq 'NORMAL') (Get-VimStatus $app)
  Type-Keys $app 'S'
  Send-KeysToFocus $app @(0x1B)
  Check 'S in normal mode still changes the line' ((Get-NText $app) -ceq '') (Get-NText $app)

  Set-Text $app $whole
  Send-Keys $app @(0x1B)
  Type-Keys $app 'z'
  Check 'z shows the fold keys' ((Get-VimStatus $app) -like 'NORMAL*z*') (Get-VimStatus $app)
  Shot $app (Join-Path $shots '12-fold-hint.png')
  Send-KeysToFocus $app @(0x1B)
  Type-Keys $app 'gg'
  Send-KeysToFocus $app @(0x09)
  Start-Sleep -Milliseconds 300
  Shot $app (Join-Path $shots '13-folded.png')
  Check 'Tab folds without changing the text' ((Get-NText $app) -ceq $whole) (Get-NText $app)
  Type-Keys $app ':w'
  Send-KeysToFocus $app @(0x0D)
  Check 'saving while folded writes the whole document' ([IO.File]::ReadAllText($foldDoc) -ceq $whole) ''
  Check 'folding does not touch the preview' ((Find-ByName $app.Win 'alpha') -ne $null) ''
  Type-Keys $app 'jx'
  Check 'j skips the folded lines' ((Get-NText $app) -ceq "# A`nalpha`n`n## B`nbeta`n`n C`ngamma`n") (Get-NText $app)
  Type-Keys $app 'u'
  Type-Keys $app 'k'
  Send-KeysToFocus $app @(0x09)
  Start-Sleep -Milliseconds 300
  Shot $app (Join-Path $shots '14-unfolded-one-level.png')
  Type-Keys $app 'jx'
  Check 'Tab opens one level and j enters it' ((Get-NText $app) -ceq "# A`nlpha`n`n## B`nbeta`n`n# C`ngamma`n") (Get-NText $app)
  Type-Keys $app 'u'
  Type-Keys $app 'zM'
  Start-Sleep -Milliseconds 300
  Shot $app (Join-Path $shots '15-overview.png')
  Type-Keys $app 'gg'
  Type-Keys $app 'dd'
  Check 'dd on a folded heading takes the section' ((Get-NText $app) -ceq "# C`ngamma`n") (Get-NText $app)
  Check 'dd says the hidden lines went too' ((Get-VimStatus $app) -like 'NORMAL*u*') (Get-VimStatus $app)
  Type-Keys $app 'u'
  Check 'u brings the section back' ((Get-NText $app) -ceq $whole) (Get-NText $app)
  Type-Keys $app 'zR'
  Type-Keys $app 'gg'
  Send-KeysToFocus $app @(0x09)
  Type-Keys $app '/alpha'
  Send-KeysToFocus $app @(0x0D)
  Type-Keys $app 'x'
  Check 'search opens the fold it lands in' ((Get-NText $app) -ceq "# A`nlpha`n`n## B`nbeta`n`n# C`ngamma`n") (Get-NText $app)
  Type-Keys $app 'u'
  Type-Keys $app 'gg'
  Send-KeysToFocus $app @(0x09)
  Send-KeysToFocus $app @(0x12, 0x28)
  Check 'Alt+Down moves a folded section' ((Get-NText $app) -ceq "# C`ngamma`n`n# A`nalpha`n`n## B`nbeta`n") (Get-NText $app)
  Start-Sleep -Milliseconds 300
  Shot $app (Join-Path $shots '16-moved-folded.png')
  Type-Keys $app 'jx'
  Check 'a moved section stays folded' ((Get-NText $app) -ceq "# C`ngamma`n`n A`nalpha`n`n## B`nbeta`n") (Get-NText $app)
  [void][Ui]::Close($app.Win)
  $dlg = Find-Dialog $app 5
  if ($dlg) { Click-DialogButton $dlg '7' }
  Check 'fold test window closed' ($app.Proc.WaitForExit(5000)) ''

  $app = Start-App $Exe @("`"$foldDoc`"")
  [void](Wait-Until { Find-ByName $app.Win 'gamma' } 15)
  Send-Keys $app @(0x1B)
  Type-Keys $app '/beta'
  Send-KeysToFocus $app @(0x0D)
  Type-Keys $app ' sn'
  $plainTitle = Get-Title $app
  Check 'the title shows the narrowed view' ($plainTitle -like '*`[*`]*') $plainTitle
  $gone = Wait-Until { (Find-ByName $app.Win 'gamma') -eq $null } 5
  Check 'the preview shows only the section' ($gone -and (Find-ByName $app.Win 'beta') -ne $null) ''
  Check 'the document stays whole while narrowed' ((Get-NText $app) -ceq $whole) (Get-NText $app)
  Start-Sleep -Milliseconds 300
  Shot $app (Join-Path $shots '17-narrowed.png')
  Type-Keys $app 'G'
  Type-Keys $app 'AX'
  Send-KeysToFocus $app @(0x1B)
  $narrowEdit = "# A`nalpha`n`n## B`nbetaX`n`n# C`ngamma`n"
  Check 'typing while narrowed lands in the section' ((Get-NText $app) -ceq $narrowEdit) (Get-NText $app)
  Send-KeysToFocus $app @(0x11, 0x53)
  Check 'saving while narrowed writes the whole document' ([IO.File]::ReadAllText($foldDoc) -ceq $narrowEdit) ''
  Type-Keys $app 'gg'
  Type-Keys $app 'dG'
  Check 'dG stops at the end of the section' ((Get-NText $app) -ceq "# A`nalpha`n`n`n`n# C`ngamma`n") (Get-NText $app)
  Type-Keys $app 'u'
  Check 'u restores the section' ((Get-NText $app) -ceq $narrowEdit) (Get-NText $app)
  Send-KeysToFocus $app @(0x11, 0x41)
  Send-KeysToFocus $app @(0x2E)
  Check 'Ctrl+A and Delete stay in the section' ((Get-NText $app) -ceq "# A`nalpha`n`n`n`n# C`ngamma`n") (Get-NText $app)
  Send-KeysToFocus $app @(0x11, 0x5A)
  Check 'Ctrl+Z restores it' ((Get-NText $app) -ceq $narrowEdit) (Get-NText $app)
  Send-KeysToFocus $app @(0x1B)
  Type-Keys $app ' sN'
  Check 'Space s N shows the whole document again' ((Get-Title $app) -notlike '*`[*') (Get-Title $app)
  Check 'the preview shows the whole document again' ((Wait-Until { Find-ByName $app.Win 'gamma' } 5) -ne $null) ''
  [void][Ui]::Close($app.Win)
  Check 'narrow test window closes without a prompt' ($app.Proc.WaitForExit(5000)) ''

  # 21. Folding and narrowing without vim mode, and the keys the new editor must not change.
  [IO.File]::WriteAllText($foldDoc, $whole)
  $app = Start-App $Exe @("`"$foldDoc`"")
  [void](Wait-Until { Find-ByName $app.Win 'gamma' } 15)
  Invoke-MenuItem $app 2 3
  Send-Keys $app @(0x11, 0x24)
  Send-KeysToFocus $app @(0x09)
  Check 'Tab on a heading folds instead of typing' ((Get-NText $app) -ceq $whole) (Get-NText $app)
  Send-KeysToFocus $app @(0x28)
  Send-KeysToFocus $app @(0x24)
  Type-Keys $app 'Z'
  Check 'Down skips the folded lines' ((Get-NText $app) -ceq "# A`nalpha`n`n## B`nbeta`n`nZ# C`ngamma`n") (Get-NText $app)
  Send-KeysToFocus $app @(0x11, 0x5A)
  Send-KeysToFocus $app @(0x11, 0x24)
  Send-KeysToFocus $app @(0x09)
  Send-KeysToFocus $app @(0x28)
  Send-KeysToFocus $app @(0x24)
  Type-Keys $app 'Y'
  Check 'Tab opens it again' ((Get-NText $app) -ceq "# A`nYalpha`n`n## B`nbeta`n`n# C`ngamma`n") (Get-NText $app)
  Send-KeysToFocus $app @(0x11, 0x5A)
  Send-KeysToFocus $app @(0x11, 0x24)
  Send-KeysToFocus $app @(0x10, 0x09)
  Send-KeysToFocus $app @(0x28)
  Send-KeysToFocus $app @(0x24)
  Type-Keys $app 'W'
  Check 'Shift+Tab leaves the top headings' ((Get-NText $app) -ceq "# A`nalpha`n`n## B`nbeta`n`nW# C`ngamma`n") (Get-NText $app)
  Send-KeysToFocus $app @(0x11, 0x5A)
  Invoke-MenuItem $app 2 5
  Invoke-MenuItem $app 2 5
  Send-Keys $app @(0x11, 0x24)
  Send-KeysToFocus $app @(0x28)
  Send-KeysToFocus $app @(0x24)
  Type-Keys $app 'V'
  Check 'the View menu cycles back to all open' ((Get-NText $app) -ceq "# A`nValpha`n`n## B`nbeta`n`n# C`ngamma`n") (Get-NText $app)
  Send-KeysToFocus $app @(0x11, 0x5A)
  Invoke-MenuItem $app 2 4
  Send-Keys $app @(0x28)
  Send-KeysToFocus $app @(0x24)
  Type-Keys $app 'U'
  Check 'the View menu folds the section' ((Get-NText $app) -ceq "# A`nalpha`n`n## B`nbeta`n`nU# C`ngamma`n") (Get-NText $app)
  Send-KeysToFocus $app @(0x11, 0x5A)
  Send-KeysToFocus $app @(0x11, 0x24)
  Send-KeysToFocus $app @(0x09)
  Send-KeysToFocus $app @(0x11, 0x10, 0x4E)
  Check 'Ctrl+Shift+N narrows' ((Get-Title $app) -like '*`[*`]*') (Get-Title $app)
  Start-Sleep -Milliseconds 300
  Shot $app (Join-Path $shots '19-narrowed-with-a-fold.png')
  Send-KeysToFocus $app @(0x11, 0x23)
  Type-Keys $app 'T'
  Check 'Ctrl+End stays in the section' ((Get-NText $app) -ceq "# A`nalpha`n`n## B`nbetaT`n`n# C`ngamma`n") (Get-NText $app)
  Send-KeysToFocus $app @(0x11, 0x5A)
  Invoke-MenuItem $app 2 6
  Check 'the View menu widens' ((Get-Title $app) -notlike '*`[*') (Get-Title $app)
  Check 'nothing is left over after folding and narrowing' ((Get-NText $app) -ceq $whole) (Get-NText $app)

  Set-Text $app 'keep this line'
  Send-Keys $app @(0x11, 0x44)
  Check 'Ctrl+D does not delete a line' ((Get-NText $app) -ceq 'keep this line') (Get-NText $app)
  Send-KeysToFocus $app @(0x11, 0x23)
  Send-KeysToFocus $app @(0x09)
  Check 'Tab on plain text types a tab' ((Get-NText $app) -ceq "keep this line`t") (Get-NText $app)
  Send-KeysToFocus $app @(0x0D)
  Type-Keys $app 'x'
  Check 'Enter does not copy the indent or add anything' ((Get-NText $app) -ceq "keep this line`t`nx") (Get-NText $app)
  Set-Text $app '  indented'
  Send-Keys $app @(0x11, 0x23)
  Send-KeysToFocus $app @(0x0D)
  Check 'Enter keeps no automatic indent' ((Get-NText $app) -ceq "  indented`n") (Get-NText $app)
  Set-Text $app 'see https://example.com now'
  Start-Sleep -Milliseconds 300
  Shot $app (Join-Path $shots '18-plain-link.png')

  # Copy and paste use the real clipboard, so they run only when it holds plain text that can be put back.
  Add-Type -AssemblyName System.Windows.Forms
  $clipData = [System.Windows.Forms.Clipboard]::GetDataObject()
  $clipFormats = if ($clipData) { @($clipData.GetFormats()) } else { @() }
  $plainFormats = 'Text', 'UnicodeText', 'System.String', 'OEMText', 'Locale'
  if (@($clipFormats | Where-Object { $plainFormats -notcontains $_ }).Count -eq 0) {
    $clipText = if ($clipFormats.Count -gt 0) { [System.Windows.Forms.Clipboard]::GetText() } else { $null }
    try {
      Set-Text $app 'cut me'
      Send-Keys $app @(0x11, 0x41)
      Send-KeysToFocus $app @(0x11, 0x58)
      Check 'Ctrl+X cuts the selection' ((Get-NText $app) -ceq '') (Get-NText $app)
      Send-KeysToFocus $app @(0x11, 0x56)
      Check 'Ctrl+V pastes it' ((Get-NText $app) -ceq 'cut me') (Get-NText $app)
      Send-KeysToFocus $app @(0x11, 0x56)
      Check 'Ctrl+V at the caret pastes again' ((Get-NText $app) -ceq 'cut mecut me') (Get-NText $app)
      Send-KeysToFocus $app @(0x11, 0x41)
      Send-KeysToFocus $app @(0x11, 0x43)
      Send-KeysToFocus $app @(0x11, 0x23)
      Send-KeysToFocus $app @(0x11, 0x56)
      Check 'Ctrl+C copies the selection' ((Get-NText $app) -ceq 'cut mecut mecut mecut me') (Get-NText $app)
    }
    finally {
      if ($clipText) { [System.Windows.Forms.Clipboard]::SetText($clipText) } else { [System.Windows.Forms.Clipboard]::Clear() }
    }
  }
  else { $results.Add("SKIP  Copy and paste  the clipboard holds more than plain text: $($clipFormats -join ',')") }

  [void][Ui]::Close($app.Win)
  $dlg = Find-Dialog $app 5
  if ($dlg) { Click-DialogButton $dlg '7' }
  Check 'non-vim fold test window closed' ($app.Proc.WaitForExit(5000)) ''

  # 22. The file sidebar: moving around, opening, and managing files with real key presses.
  $treeDir = Join-Path $docs 'tree'
  New-Item -ItemType Directory -Force (Join-Path $treeDir 'sub'), (Join-Path $treeDir '.git') | Out-Null
  $docA = Join-Path $treeDir 'a.md'
  $docB = Join-Path $treeDir 'b.md'
  [IO.File]::WriteAllText($docA, "# firstdoc`n")
  [IO.File]::WriteAllText($docB, "# seconddoc`n")
  [IO.File]::WriteAllText((Join-Path $treeDir 'sub\c.md'), "# thirddoc`n")
  [IO.File]::WriteAllBytes((Join-Path $treeDir 'legacy.md'), [byte[]](0xC7, 0xD1, 0xB1, 0xDB))
  $app = Start-App $Exe @("`"$docA`"")
  [void](Wait-Until { Find-ByName $app.Win 'firstdoc' } 15)
  Invoke-MenuItem $app 2 3
  Check 'vim mode is on for the sidebar tests' ((Get-VimStatus $app) -ceq 'NORMAL') (Get-VimStatus $app)
  Send-Keys $app @(0x1B)
  Check 'the sidebar starts closed' ((Find-ById $app.Win 'SidebarList') -eq $null) ''
  Type-Keys $app ' e'
  Check 'Space e opens the sidebar' ((Find-ById $app.Win 'SidebarList') -ne $null) ''
  Check 'Space e moves the focus to the sidebar' (Test-SidebarFocused) (Get-FocusedId)
  Check 'the sidebar selects the current file' ((Get-SidebarSelection $app) -ceq 'a.md') (Get-SidebarSelection $app)
  Check 'the sidebar hides .git' ((Find-ByName $app.Win '.git') -eq $null) ''
  Start-Sleep -Milliseconds 300
  Shot $app (Join-Path $shots '20-sidebar.png')

  Type-Keys $app 'j'
  Check 'j moves down the sidebar' ((Get-SidebarSelection $app) -ceq 'b.md') (Get-SidebarSelection $app)
  Type-Keys $app 'kk'
  Check 'k moves up the sidebar' ((Get-SidebarSelection $app) -ceq 'sub') (Get-SidebarSelection $app)
  Type-Keys $app 'l'
  Check 'l opens a folder' ((Find-ByName $app.Win 'c.md') -ne $null) ''
  Type-Keys $app 'j'
  Check 'j goes into the folder' ((Get-SidebarSelection $app) -ceq 'c.md') (Get-SidebarSelection $app)
  Type-Keys $app 'hh'
  Check 'h closes the folder' ((Find-ByName $app.Win 'c.md') -eq $null) ''
  Check 'typing in the sidebar does not touch the document' ((Get-Title $app) -ceq 'a.md - MdPad') (Get-Title $app)

  Type-Keys $app 'jj'
  Type-Keys $app 'l'
  [void](Wait-Until { (Get-Title $app) -ceq 'b.md - MdPad' } 5)
  Check 'l opens a file' ((Get-Title $app) -ceq 'b.md - MdPad') (Get-Title $app)
  Check 'the opened file is in the editor' ((Get-NText $app) -ceq "# seconddoc`n") (Get-NText $app)
  Check 'opening a file moves the focus to the editor' ((Get-FocusedId) -ceq 'EditorText') (Get-FocusedId)
  Check 'the sidebar stays open' ((Find-ById $app.Win 'SidebarList') -ne $null) ''
  Start-Sleep -Milliseconds 300
  Shot $app (Join-Path $shots '21-sidebar-opened.png')

  # Unsaved text stays in its own document when another file is shown.
  Type-Keys $app 'x'
  Send-KeysToFocus $app @(0x11, 0x57)
  Type-Keys $app 'h'
  Check 'Ctrl+W h moves to the sidebar' (Test-SidebarFocused) (Get-FocusedId)
  Type-Keys $app 'k'
  Type-Keys $app 'l'
  Check 'showing another file with unsaved text does not ask' ((Find-Dialog $app 1) -eq $null) ''
  Check 'the other file is shown' ((Get-Title $app) -ceq 'a.md - MdPad') (Get-Title $app)
  Check 'the other file has its own text' ((Get-NText $app) -ceq "# firstdoc`n") (Get-NText $app)
  Type-Keys $app 'H'
  Check 'the unsaved text is still there' ((Get-NText $app) -ceq " seconddoc`n") (Get-NText $app)
  Check 'the unsaved document is still marked' ((Get-Title $app) -ceq '*b.md - MdPad') (Get-Title $app)
  Type-Keys $app 'u'
  Check 'undo still works after that' ((Get-Title $app) -ceq 'b.md - MdPad') (Get-Title $app)

  # A file that is not UTF-8 text stays closed instead of being garbled.
  Send-KeysToFocus $app @(0x11, 0x57)
  Type-Keys $app 'hG'
  Check 'G goes to the last row' ((Get-SidebarSelection $app) -ceq 'legacy.md') (Get-SidebarSelection $app)
  Type-Keys $app 'l'
  Check 'a file that is not UTF-8 is refused' ((Get-Title $app) -ceq 'b.md - MdPad') (Get-Title $app)
  Check 'the refusal is explained' ((Get-SidebarStatus $app).Length -gt 0) (Get-SidebarStatus $app)
  Check 'the refused file is untouched' (([IO.File]::ReadAllBytes((Join-Path $treeDir 'legacy.md')) -join ',') -ceq '199,209,177,219') ''

  # Managing files.
  Type-Keys $app 'cf'
  Check 'cf opens the input line' ((Get-FocusedId) -ceq 'SidebarInput') (Get-FocusedId)
  Send-KeysToFocus $app @(0x1B)
  Check 'Esc cancels the input line' (Test-SidebarFocused) (Get-FocusedId)
  Type-Keys $app 'cf'
  Type-Keys $app 'note'
  Send-KeysToFocus $app @(0x0D)
  $note = Join-Path $treeDir 'note.md'
  Check 'cf creates a file with .md' ((Test-Path $note) -and [IO.File]::ReadAllText($note) -ceq '') ''
  Check 'cf selects the new file' ((Get-SidebarSelection $app) -ceq 'note.md') (Get-SidebarSelection $app)
  Check 'cf leaves the document open' ((Get-Title $app) -ceq 'b.md - MdPad') (Get-Title $app)
  [IO.File]::WriteAllText($note, 'keep me')
  Type-Keys $app 'k'
  Type-Keys $app 'cf'
  Type-Keys $app 'note'
  Send-KeysToFocus $app @(0x0D)
  Check 'cf never overwrites' ([IO.File]::ReadAllText($note) -ceq 'keep me') ''
  Check 'cf says the file exists' ((Get-SidebarStatus $app) -like '*note.md*') (Get-SidebarStatus $app)
  Type-Keys $app 'j'
  Type-Keys $app 'R'
  Type-Keys $app 'renamed'
  Send-KeysToFocus $app @(0x0D)
  $renamed = Join-Path $treeDir 'renamed.md'
  Check 'R keeps the extension when only the name is typed' ((Test-Path $renamed) -and -not (Test-Path $note)) ''
  Type-Keys $app 'yf'
  Type-Keys $app 'copied.md'
  Send-KeysToFocus $app @(0x0D)
  $copied = Join-Path $treeDir 'copied.md'
  Check 'yf copies' ((Test-Path $copied) -and (Test-Path $renamed) -and [IO.File]::ReadAllText($copied) -ceq 'keep me') ''
  Type-Keys $app 'm'
  Type-Keys $app 'sub/moved.md'
  Send-KeysToFocus $app @(0x0D)
  $moved = Join-Path $treeDir 'sub\moved.md'
  Check 'm moves' ((Test-Path $moved) -and -not (Test-Path $copied)) ''
  Check 'm follows the file' ((Get-SidebarSelection $app) -ceq 'moved.md') (Get-SidebarSelection $app)
  Type-Keys $app 'cd'
  Type-Keys $app 'newdir'
  Send-KeysToFocus $app @(0x0D)
  $newDir = Join-Path $treeDir 'sub\newdir'
  Check 'cd creates a folder' (Test-Path $newDir) ''
  Check 'cd selects the folder' ((Get-SidebarSelection $app) -ceq 'newdir') (Get-SidebarSelection $app)

  Type-Keys $app 'd'
  Check 'd asks first' ((Get-SidebarStatus $app) -like '*(y/n)*') (Get-SidebarStatus $app)
  Type-Keys $app 'n'
  Check 'n keeps the folder' (Test-Path $newDir) ''
  Type-Keys $app 'dy'
  Check 'y sends the folder to the trash' ((-not (Test-Path $newDir)) -and (Test-Path (Join-Path $trash 'newdir'))) ''
  Start-Sleep -Milliseconds 300
  Shot $app (Join-Path $shots '22-sidebar-managed.png')

  # Renaming and deleting the open document.
  Type-Keys $app 'q'
  Check 'q closes the sidebar' ((Find-ById $app.Win 'SidebarList') -eq $null) ''
  Check 'q returns to the editor' ((Get-FocusedId) -ceq 'EditorText') (Get-FocusedId)
  Type-Keys $app ' e'
  Check 'reopening selects the current file' ((Get-SidebarSelection $app) -ceq 'b.md') (Get-SidebarSelection $app)
  Type-Keys $app 'R'
  Type-Keys $app 'open'
  Send-KeysToFocus $app @(0x0D)
  $docOpen = Join-Path $treeDir 'open.md'
  Check 'renaming the open file follows it' ((Get-Title $app) -ceq 'open.md - MdPad') (Get-Title $app)
  Type-Keys $app ':w'
  Send-KeysToFocus $app @(0x0D)
  Check 'the renamed document saves to the new name' ((Test-Path $docOpen) -and -not (Test-Path $docB)) ''
  Send-KeysToFocus $app @(0x11, 0x57)
  Type-Keys $app 'hdy'
  $title = Get-Title $app
  Check 'deleting the open file closes it' ($title -notlike '*open.md*' -and -not $title.StartsWith('*')) $title
  Check 'the deleted document goes to the trash' ((-not (Test-Path $docOpen)) -and (Test-Path (Join-Path $trash 'open.md'))) ''
  Check 'the document seen before it comes back' ((Get-NText $app) -ceq "# firstdoc`n") (Get-NText $app)

  # Deleting an open file with unsaved text asks first.
  Type-Keys $app 'gg'
  $wanted = 0
  while ((Get-SidebarSelection $app) -cne 'a.md' -and $wanted -lt 12) { Type-Keys $app 'j'; $wanted++ }
  Type-Keys $app 'l'
  [void](Wait-Until { (Get-Title $app) -ceq 'a.md - MdPad' } 5)
  Type-Keys $app 'x'
  Send-KeysToFocus $app @(0x11, 0x57)
  Type-Keys $app 'hd'
  Type-Keys $app 'y'
  $dlg = Find-Dialog $app 5
  Check 'deleting an open file with unsaved text asks first' ($dlg -ne $null) ''
  if ($dlg) {
    Click-DialogButton $dlg '2'
    Start-Sleep -Milliseconds 500
  }
  Check 'cancelling keeps the file' (Test-Path $docA) ''
  Check 'cancelling keeps the unsaved text' ((Get-NText $app) -ceq " firstdoc`n") (Get-NText $app)
  Send-Keys $app @(0x1B)
  Type-Keys $app 'u'

  # The root of the tree can move up and back. Alt+Shift+H must not reach the document in the sidebar.
  Send-KeysToFocus $app @(0x11, 0x57)
  Type-Keys $app 'h'
  Send-KeysToFocus $app @(0x12, 0x10, 0x48)
  Check 'Alt+Shift+H goes above the root' ((Find-ByName $app.Win 'media.md') -ne $null) ''
  Check 'the old root stays selected' ((Get-SidebarSelection $app) -ceq 'tree') (Get-SidebarSelection $app)
  Send-KeysToFocus $app @(0x12, 0x10, 0x4C)
  Check 'Alt+Shift+L makes a folder the root' ((Find-ByName $app.Win 'media.md') -eq $null) ''
  Check 'the root keys leave the document alone' ((Get-Title $app) -ceq 'a.md - MdPad') (Get-Title $app)

  # Hangul input mode: the keys are still commands, and the input line takes Hangul.
  Send-KeysToFocus $app @(0x1B)
  Type-Keys $app 'i'
  $toggled = Enter-Hangul $app
  if ($toggled -ne $null) {
    Send-KeysToFocus $app @(0x1B)
    Type-Keys $app 'u'
    $before = Get-NText $app
    Send-KeysToFocus $app @(0x11, 0x57)
    Type-Keys $app 'h'
    Type-Keys $app 'gg'
    Check 'Hangul mode: gg goes to the top' ((Get-SidebarSelection $app) -ceq 'tree') (Get-SidebarSelection $app)
    Type-Keys $app 'j'
    Check 'Hangul mode: j moves in the sidebar' ((Get-SidebarSelection $app) -ceq 'sub') (Get-SidebarSelection $app)
    Check 'Hangul mode: sidebar keys type nothing' ((Get-NText $app) -ceq $before) (Get-NText $app)
    Type-Keys $app 'k'
    Type-Keys $app 'cf'
    Send-KeysToFocus $app @(0x52)     # r and k compose the first syllable
    Send-KeysToFocus $app @(0x4B)
    Send-KeysToFocus $app @(0x0D)
    $hangulName = [string][char]0xAC00 + '.md'
    Check 'Hangul mode: the input line takes a Hangul name' (Test-Path (Join-Path $treeDir $hangulName)) ''
    Check 'Hangul mode: the new file is selected' ((Get-SidebarSelection $app) -ceq $hangulName) (Get-SidebarSelection $app)
    if ($toggled) { Send-KeysToFocus $app @(0x15) }
  }
  else { $results.Add("SKIP  Sidebar in Hangul input mode  no Korean IME in this session?") }

  # Without vim mode the sidebar opens from the menu and the shortcut, and the arrows work.
  Send-KeysToFocus $app @(0x1B)
  Invoke-MenuItem $app 2 3
  Invoke-MenuItem $app 2 7
  Check 'the View menu closes the sidebar' ((Find-ById $app.Win 'SidebarList') -eq $null) ''
  Send-Keys $app @(0x11, 0x10, 0x45)
  Check 'Ctrl+Shift+E opens the sidebar' ((Find-ById $app.Win 'SidebarList') -ne $null) ''
  Check 'Ctrl+Shift+E moves the focus' (Test-SidebarFocused) (Get-FocusedId)
  $first = Get-SidebarSelection $app
  Send-KeysToFocus $app @(0x28)
  Check 'the Down arrow moves in the sidebar' ((Get-SidebarSelection $app) -cne $first) (Get-SidebarSelection $app)
  Send-KeysToFocus $app @(0x26)
  Check 'the Up arrow moves back' ((Get-SidebarSelection $app) -ceq $first) (Get-SidebarSelection $app)
  Send-KeysToFocus $app @(0x11, 0x10, 0x45)
  Check 'Ctrl+Shift+E closes the sidebar' ((Find-ById $app.Win 'SidebarList') -eq $null) ''
  Invoke-MenuItem $app 2 3
  [void][Ui]::Close($app.Win)
  $dlg = Find-Dialog $app 3
  if ($dlg) { Click-DialogButton $dlg '7' }
  Check 'sidebar test window closed' ($app.Proc.WaitForExit(5000)) ''

  # The last folder is remembered for an untitled window, and a refused file also stays closed from the command line.
  $app = Start-App $Exe @()
  Start-Sleep -Seconds 2
  Send-Keys $app @(0x1B)
  Type-Keys $app ' e'
  Check 'an untitled window opens the last folder' ((Get-SidebarSelection $app) -ceq 'tree') (Get-SidebarSelection $app)
  [void][Ui]::Close($app.Win)
  Check 'untitled sidebar window closed' ($app.Proc.WaitForExit(5000)) ''
  $app = Start-App $Exe @("`"$(Join-Path $treeDir 'legacy.md')`"")
  $dlg = Find-Dialog $app 8
  Check 'opening a file that is not UTF-8 warns' ($dlg -ne $null) ''
  if ($dlg) { Click-DialogButton $dlg '2' }
  $app = Refresh-App $app
  Start-Sleep -Milliseconds 500
  Check 'the refused file is not shown' ((Get-NText $app) -ceq '') (Get-NText $app)
  Check 'the refused file is not the document' (-not (Get-Title $app).Contains('legacy')) (Get-Title $app)
  [void][Ui]::Close($app.Win)
  Check 'refused file window closed' ($app.Proc.WaitForExit(5000)) ''

  # 23. Automatic recovery: unsaved text survives the window being killed, and the original file stays untouched until saving.
  $recoveryDir = Join-Path $env:MDPAD_DATA_DIR 'recovery'
  function Count-RecoveryFiles($filter) { if (Test-Path $recoveryDir) { @(Get-ChildItem $recoveryDir -Filter $filter).Count } else { 0 } }
  function Get-RecoveryCount { Count-RecoveryFiles '*.md' }
  # A copy is written in two steps, its text and then its information. Killing a window between them loses the name, so wait for both.
  function Wait-RecoveryCount($count) { [void](Wait-Until { (Get-RecoveryCount) -eq $count -and (Count-RecoveryFiles '*.json') -eq $count } 8); Get-RecoveryCount }
  function Kill-App($target) {
    Stop-Process -Id $target.Proc.Id -Force
    [void]$target.Proc.WaitForExit(5000)
    Start-Sleep -Milliseconds 500
  }
  function Close-Discarding($target) {
    [void][Ui]::Close($target.Win)
    $question = Find-Dialog $target 3
    if ($question) { Click-DialogButton $question '7' }
    [void]$target.Proc.WaitForExit(5000)
  }
  $recDoc = Join-Path $docs 'recover.md'
  [IO.File]::WriteAllText($recDoc, "saved text`n")

  $app = Start-App $Exe @("`"$recDoc`"")
  [void](Wait-Until { Find-ByName $app.Win 'saved text' } 15)
  Start-Sleep -Seconds 3
  Check 'a clean document has no copy' ((Get-RecoveryCount) -eq 0) "$(Get-RecoveryCount)"
  Set-Text $app "saved text`nunsaved line`n"
  Check 'unsaved text gets a copy within seconds' ((Wait-RecoveryCount 1) -eq 1) "$(Get-RecoveryCount)"
  $copyFile = @(Get-ChildItem $recoveryDir -Filter *.md)[0].FullName
  Check 'the copy holds the unsaved text' ([IO.File]::ReadAllText($copyFile) -ceq "saved text`nunsaved line`n") ''
  Check 'the original stays untouched while editing' ([IO.File]::ReadAllText($recDoc) -ceq "saved text`n") ''
  Set-Text $app "saved text`nunsaved line`nlater line`n"
  [void](Wait-Until { [IO.File]::ReadAllText($copyFile) -ceq "saved text`nunsaved line`nlater line`n" } 8)
  Check 'the copy follows later edits' ([IO.File]::ReadAllText($copyFile) -ceq "saved text`nunsaved line`nlater line`n") ''

  # Another running window is not offered this copy.
  $other = Start-App $Exe @()
  Start-Sleep -Seconds 2
  Check 'a running window is not offered for recovery' ((Find-Dialog $other 2) -eq $null) ''
  [void][Ui]::Close($other.Win)
  [void]$other.Proc.WaitForExit(5000)

  # Killed like a crash or a power cut. Answering later keeps the copy.
  Kill-App $app
  Check 'the copy survives a kill' ((Get-RecoveryCount) -eq 1) "$(Get-RecoveryCount)"
  $app = Start-App $Exe @()
  $dlg = Find-Dialog $app 8
  Check 'the next start offers the copy' ($dlg -ne $null) ''
  if ($dlg) {
    [Ui]::Shot((Get-Hwnd $dlg), (Join-Path $shots '23-recovery-question.png'))
    Click-DialogButton $dlg '2'
    Start-Sleep -Milliseconds 500
  }
  Check 'answering later keeps the copy' ((Get-RecoveryCount) -eq 1) "$(Get-RecoveryCount)"
  Check 'answering later leaves the window empty' ((Get-NText $app) -ceq '') (Get-NText $app)
  [void][Ui]::Close($app.Win)
  [void]$app.Proc.WaitForExit(5000)
  Check 'closing an empty window keeps the copy' ((Get-RecoveryCount) -eq 1) "$(Get-RecoveryCount)"

  # Answering yes brings the text back as unsaved work under its own name.
  $app = Start-App $Exe @()
  $dlg = Find-Dialog $app 8
  Check 'the copy is offered again' ($dlg -ne $null) ''
  if ($dlg) { Click-DialogButton $dlg '6' }
  [void](Wait-Until { (Get-Title $app) -ceq '*recover.md - MdPad' } 5)
  Check 'recovery opens the document as unsaved' ((Get-Title $app) -ceq '*recover.md - MdPad') (Get-Title $app)
  Check 'recovery brings the text back' ((Get-NText $app) -ceq "saved text`nunsaved line`nlater line`n") (Get-NText $app)
  Check 'recovery does not touch the original' ([IO.File]::ReadAllText($recDoc) -ceq "saved text`n") ''
  Check 'the recovered text stays protected' ((Get-RecoveryCount) -eq 1) "$(Get-RecoveryCount)"
  Shot $app (Join-Path $shots '24-recovered.png')
  Send-Keys $app @(0x11, 0x53)
  Check 'saving writes the recovered text with the old line endings' ([IO.File]::ReadAllText($recDoc) -ceq "saved text`nunsaved line`nlater line`n") ''
  Check 'saving makes the document clean' ((Get-Title $app) -ceq 'recover.md - MdPad') (Get-Title $app)
  Check 'saving removes the copy' ((Wait-RecoveryCount 0) -eq 0) "$(Get-RecoveryCount)"

  # Going back to the saved text removes the copy too.
  Set-Text $app "changed for a moment`n"
  [void](Wait-RecoveryCount 1)
  Set-Text $app "saved text`nunsaved line`nlater line`n"
  Check 'matching the saved text removes the copy' ((Wait-RecoveryCount 0) -eq 0) "$(Get-RecoveryCount)"

  # Answering no sends the copy to the trash.
  Set-Text $app "throw me away`n"
  [void](Wait-RecoveryCount 1)
  Kill-App $app
  $app = Start-App $Exe @()
  $dlg = Find-Dialog $app 8
  if ($dlg) { Click-DialogButton $dlg '7' }
  Check 'answering no removes the copy' ((Wait-RecoveryCount 0) -eq 0) "$(Get-RecoveryCount)"
  Check 'answering no leaves the window empty' ((Get-NText $app) -ceq '') (Get-NText $app)
  $thrown = @(Get-ChildItem $trash -Filter *.md | Where-Object { [IO.File]::ReadAllText($_.FullName) -ceq "throw me away`n" })
  Check 'the thrown text is in the trash' ($thrown.Count -eq 1) "$($thrown.Count)"
  [void][Ui]::Close($app.Win)
  [void]$app.Proc.WaitForExit(5000)

  # Opening the same file after a crash recovers in place.
  $recSaved = [IO.File]::ReadAllText($recDoc)
  $app = Start-App $Exe @("`"$recDoc`"")
  [void](Wait-Until { Find-ByName $app.Win 'saved text' } 15)
  Set-Text $app "same file again`n"
  [void](Wait-RecoveryCount 1)
  Kill-App $app
  $app = Start-App $Exe @("`"$recDoc`"")
  $dlg = Find-Dialog $app 8
  if ($dlg) { Click-DialogButton $dlg '6' }
  [void](Wait-Until { (Get-NText $app) -ceq "same file again`n" } 5)
  Check 'opening the same file recovers in place' ((Get-NText $app) -ceq "same file again`n") (Get-NText $app)
  Check 'recovering in place stays one window' (@(Get-CimInstance Win32_Process -Filter "Name='MdPad.exe' AND ParentProcessId=$($app.Proc.Id)").Count -eq 0) ''
  Check 'recovering in place keeps the name' ((Get-Title $app) -ceq '*recover.md - MdPad') (Get-Title $app)

  # If the file changed after the copy was made, saving must not overwrite that change.
  [void](Wait-RecoveryCount 1)
  Kill-App $app
  [IO.File]::WriteAllText($recDoc, "changed elsewhere`n")
  $app = Start-App $Exe @()
  $dlg = Find-Dialog $app 8
  if ($dlg) { Click-DialogButton $dlg '6' }
  [void](Wait-Until { (Get-NText $app) -ceq "same file again`n" } 5)
  $title = Get-Title $app
  Check 'a changed original is recovered without its name' ($title.StartsWith('*') -and -not $title.Contains('recover.md')) $title
  Check 'a changed original keeps its change' ([IO.File]::ReadAllText($recDoc) -ceq "changed elsewhere`n") ''
  Close-Discarding $app
  Check 'discarding on close removes the copy' ((Wait-RecoveryCount 0) -eq 0) "$(Get-RecoveryCount)"

  # A copy with nothing new is removed without asking.
  $app = Start-App $Exe @("`"$recDoc`"")
  [void](Wait-Until { Find-ByName $app.Win 'changed elsewhere' } 15)
  Set-Text $app "not saved yet`n"
  [void](Wait-RecoveryCount 1)
  Kill-App $app
  [IO.File]::WriteAllText($recDoc, "not saved yet`n")
  $app = Start-App $Exe @()
  Check 'a copy equal to the file is not offered' ((Find-Dialog $app 3) -eq $null) ''
  Check 'a copy equal to the file is removed' ((Wait-RecoveryCount 0) -eq 0) "$(Get-RecoveryCount)"
  [void][Ui]::Close($app.Win)
  [void]$app.Proc.WaitForExit(5000)

  # Untitled text, two windows at once: both come back as documents of one window.
  $first = Start-App $Exe @()
  Start-Sleep -Seconds 2
  Set-Text $first 'first orphan'
  $second = Start-App $Exe @()
  Start-Sleep -Seconds 2
  Set-Text $second 'second orphan'
  Check 'each window keeps its own copy' ((Wait-RecoveryCount 2) -eq 2) "$(Get-RecoveryCount)"
  Kill-App $first
  Kill-App $second
  $app = Start-App $Exe @()
  $dlg = Find-Dialog $app 8
  if ($dlg) { Click-DialogButton $dlg '6' }
  Start-Sleep -Seconds 1
  $dlg = Find-Dialog $app 8
  Check 'the second copy is offered too' ($dlg -ne $null) ''
  if ($dlg) { Click-DialogButton $dlg '6' }
  Start-Sleep -Seconds 1
  Check 'both copies stay in one window' (@(Get-CimInstance Win32_Process -Filter "Name='MdPad.exe' AND ParentProcessId=$($app.Proc.Id)").Count -eq 0) ''
  $shownFirst = Get-NText $app
  Send-Keys $app @(0x11, 0x09)
  $shownSecond = Get-NText $app
  $texts = @($shownFirst, $shownSecond) | Sort-Object
  Check 'both untitled texts come back' (($texts -join '+') -ceq 'first orphan+second orphan') ($texts -join '+')
  Check 'recovered untitled text is unsaved' ((Get-Title $app).StartsWith('*')) (Get-Title $app)
  Check 'each recovered text keeps a copy' ((Wait-RecoveryCount 2) -eq 2) "$(Get-RecoveryCount)"
  [void][Ui]::Close($app.Win)
  foreach ($n in 1, 2) {
    $question = Find-Dialog $app 3
    Check "closing asks about recovered text $n" ($question -ne $null) ''
    if ($question) { Click-DialogButton $question '7' }
    Start-Sleep -Milliseconds 500
  }
  [void]$app.Proc.WaitForExit(5000)
  Check 'closing leaves no copies' ((Wait-RecoveryCount 0) -eq 0) "$(Get-RecoveryCount)"
}
catch {
  $results.Add("ERROR  $($_.Exception.Message)  at line $($_.InvocationInfo.ScriptLineNumber)")
}
finally {
  foreach ($p in $script:started) { if (-not $p.HasExited) { Stop-Process -Id $p.Id -Force } }
}

$results
"Tested: $Exe"
"Screenshots: $shots"
if ($results -match '^(FAIL|ERROR)') { exit 1 }
