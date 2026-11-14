# MdPad UI test for find and replace, the pickers, links, jumps and marks, zen mode, several documents, finding keys, the preview following the caret, turning the preview off and footnote links.
# It takes keyboard focus while it runs, so don't run it in the middle of writing.
# Usage: powershell -NoProfile -ExecutionPolicy Bypass -File tests\ui-features.ps1 [-Exe <path to MdPad.exe>]
# Keep this file ASCII: Windows PowerShell reads BOM-less scripts in the system code page.
param([string]$Exe = (Join-Path $PSScriptRoot '..\bin\Debug\net10.0-windows\MdPad.exe'))
$ErrorActionPreference = 'Stop'
$script:started = @()
. (Join-Path $PSScriptRoot 'ui-helpers.ps1')

if (-not (Test-Path $Exe)) { throw "MdPad.exe not found: $Exe (run dotnet build first)" }
$Exe = (Resolve-Path $Exe).Path

$work = Join-Path $env:TEMP 'mdpad-ui-features'
$shots = Join-Path $work 'shots'
$proj = Join-Path $work 'proj'
Remove-Item $work -Recurse -Force -ErrorAction SilentlyContinue
New-Item -ItemType Directory -Force $shots, (Join-Path $proj '.git'), (Join-Path $proj 'sub') | Out-Null

# Test windows keep their settings in the working folder, deleted files go to its trash folder,
# and new documents start in its notes folder.
$env:MDPAD_DATA_DIR = Join-Path $work ('data-' + [guid]::NewGuid().ToString('N'))
$env:MDPAD_TRASH_DIR = Join-Path $work 'trash'
$env:MDPAD_NOTES_DIR = Join-Path $work 'notes'
$recoveryDir = Join-Path $env:MDPAD_DATA_DIR 'recovery'

$notes = Join-Path $proj 'notes.md'
$other = Join-Path $proj 'other.md'
$deep = Join-Path $proj 'sub\deep.md'
$notesText = @"
# Top heading
apple one
PREVIEWLINK [goother](other.md)
filelink [x](sub/deep.md#deep-heading)
sectionlink [y](#second-heading)
missinglink [z](nope.md)
apple two

## Second heading
apple three
- [ ] todo item
last line
"@.Replace("`r`n", "`n")
function Reset-Files {
  [IO.File]::WriteAllText($notes, $notesText)
  [IO.File]::WriteAllText($other, "# Other file`nother needle text`n")
  [IO.File]::WriteAllText($deep, "intro line`n`n# Deep heading`n  deep needle here`n")
  [IO.File]::WriteAllBytes((Join-Path $proj 'legacy.md'), [byte[]](0xC7, 0xD1, 0xB1, 0xDB))
}
Reset-Files

$results = New-Object System.Collections.Generic.List[string]
function Check($name, [bool]$ok, $detail = '') {
  $results.Add(('{0}  {1}  {2}' -f $(if ($ok) { 'PASS' } else { 'FAIL' }), $name, ("$detail" -replace "`r?`n", '\n')))
}

function Name-Of($app, $id) { $e = Find-ById $app.Win $id; if ($e) { $e.Current.Name } }
function Value-Of($app, $id) { $e = Find-ById $app.Win $id; if ($e) { $e.GetCurrentPattern($VP::Pattern).Current.Value } }
function Exists($app, $id) { (Find-ById $app.Win $id) -ne $null }
function Key($app, [byte[]]$vks) { Send-KeysToFocus $app $vks }
function Set-Input($app, $id, $text) { (Find-ById $app.Win $id).GetCurrentPattern($VP::Pattern).SetValue($text); Start-Sleep -Milliseconds 300 }

function Picker-Items($app) {
  $list = Find-ById $app.Win 'PickerList'
  if (-not $list) { return @() }
  $isItem = New-Cond $AE::ControlTypeProperty ([System.Windows.Automation.ControlType]::ListItem)
  @($list.FindAll($TS::Children, $isItem) | ForEach-Object { $_.Current.Name })
}
function Picker-Selected($app) {
  $list = Find-ById $app.Win 'PickerList'
  if (-not $list) { return $null }
  $selected = $list.GetCurrentPattern([System.Windows.Automation.SelectionPattern]::Pattern).Current.GetSelection()
  if ($selected.Count -gt 0) { $selected[0].Current.Name }
}
function Click-Element($app, $element) {
  [void][Ui]::SetForegroundWindow($app.Hwnd)
  Start-Sleep -Milliseconds 200
  if ([Ui]::GetForegroundWindow() -ne $app.Hwnd) { throw 'MdPad is not the foreground window; refusing to click' }
  $r = $element.Current.BoundingRectangle
  [Ui]::ClickAt($app.Hwnd, [int]($r.Left + $r.Width / 2), [int]($r.Top + $r.Height / 2))
  Start-Sleep -Milliseconds 400
}
function Tab-Button($app, $label) {
  $tabs = Find-ById $app.Win 'DocTabs'
  if ($tabs) { Find-ByName $tabs $label }
}
function Close-Buttons($app) {
  $isClose = New-Object System.Windows.Automation.AndCondition((New-Cond $AE::NameProperty ([string][char]0xD7)), (New-Cond $AE::ControlTypeProperty ([System.Windows.Automation.ControlType]::Button)))
  (Find-ById $app.Win 'DocTabs').FindAll($TS::Descendants, $isClose)
}
function Set-Vim($a, [bool]$on) {
  if ((Exists $a 'VimStatus') -ne $on) { Invoke-MenuItem $a 2 3 }
}
function Open-Vim($path) {
  $a = Start-App $Exe @("`"$path`"")
  [void](Wait-Until { Find-ById $a.Win 'EditorText' } 15)
  Start-Sleep -Milliseconds 800
  Set-Vim $a $true
  Send-Keys $a @(0x1B)
  $a
}
function Close-Saying($app, $button) {
  [void][Ui]::Close($app.Win)
  while ($true) {
    $d = Find-Dialog $app 2
    if (-not $d) { break }
    Click-DialogButton $d $button
    Start-Sleep -Milliseconds 500
  }
  [void]$app.Proc.WaitForExit(5000)
}

# Where the caret is: type a marker in Vim mode, read the text around it, then undo. The text before the marker comes back.
function Caret-Text($app) {
  Type-Keys $app 'iZ'
  Key $app @(0x1B)
  $text = Get-NText $app
  Type-Keys $app 'u'
  $at = $text.IndexOf('Z')
  if ($at -lt 0) { return '' }
  $text.Substring($at + 1, [Math]::Min(12, $text.Length - $at - 1))
}
function Check-Caret($app, $name, $prefix) {
  $t = Caret-Text $app
  Check $name ($t.StartsWith($prefix)) $t
}

# A key search row as "what it does | its keys".
function Key-Rows($app) {
  $list = Find-ById $app.Win 'PickerList'
  if (-not $list) { return @() }
  $isItem = New-Cond $AE::ControlTypeProperty ([System.Windows.Automation.ControlType]::ListItem)
  $isText = New-Cond $AE::ControlTypeProperty ([System.Windows.Automation.ControlType]::Text)
  @($list.FindAll($TS::Children, $isItem) | ForEach-Object { (@($_.FindAll($TS::Children, $isText) | ForEach-Object { $_.Current.Name })) -join ' | ' })
}
function Hint-Words($app) {
  $list = Find-ById $app.Win 'KeyHintList'
  if (-not $list) { return @() }
  $isText = New-Cond $AE::ControlTypeProperty ([System.Windows.Automation.ControlType]::Text)
  @($list.FindAll($TS::Descendants, $isText) | ForEach-Object { $_.Current.Name })
}

# In Hangul mode these keys would otherwise compose; the Korean words below are written as char codes because this file stays ASCII.
$noneLabel = -join [char[]](0xC5C6, 0xC74C)
$wordHeading = -join [char[]](0xD5E4, 0xB529)
$wordSection = -join [char[]](0xC139, 0xC158)
$wordMove = -join [char[]](0xC774, 0xB3D9)
$wordOpenFile = -join [char[]](0xD30C, 0xC77C, 0x20, 0xC5F4, 0xAE30)

try {
  # ---- 2. Find and replace without vim mode ----
  $app = Start-App $Exe @("`"$notes`"")
  [void](Wait-Until { Find-ByName $app.Win 'goother' } 15)
  Check 'the find bar starts closed' (-not (Exists $app 'FindInput')) ''
  Send-Keys $app @(0x11, 0x46)
  Check 'Ctrl+F opens the find bar' (Exists $app 'FindInput') ''
  Check 'Ctrl+F focuses the find box' ((Get-FocusedId) -ceq 'FindInput') (Get-FocusedId)
  Check 'plain find hides the replace row' (-not (Exists $app 'ReplaceInput')) ''
  Type-Keys $app 'apple'
  Check 'typing counts matches' ((Name-Of $app 'FindCount') -ceq '1/3') (Name-Of $app 'FindCount')
  Shot $app (Join-Path $shots '30-find.png')
  Key $app @(0x0D)
  Check 'Enter goes to the next match' ((Name-Of $app 'FindCount') -ceq '2/3') (Name-Of $app 'FindCount')
  Key $app @(0x10, 0x0D)
  Check 'Shift+Enter goes back' ((Name-Of $app 'FindCount') -ceq '1/3') (Name-Of $app 'FindCount')
  Key $app @(0x10, 0x0D)
  Check 'going back wraps to the last match' ((Name-Of $app 'FindCount') -ceq '3/3') (Name-Of $app 'FindCount')
  Check 'finding does not change the text' ((Get-Title $app) -ceq 'notes.md - MdPad') (Get-Title $app)
  Check 'the find box keeps the focus' ((Get-FocusedId) -ceq 'FindInput') (Get-FocusedId)
  Key $app @(0x1B)
  Check 'Esc closes the find bar' (-not (Exists $app 'FindInput')) ''
  Check 'Esc returns to the editor' ((Get-FocusedId) -ceq 'EditorText') (Get-FocusedId)
  Type-Keys $app 'Q'
  Check 'the caret stayed on the match' ((Get-NText $app).Contains("Qapple three")) ''
  Send-KeysToFocus $app @(0x11, 0x5A)

  Send-Keys $app @(0x11, 0x46)
  Check 'reopening keeps the last search selected' ((Value-Of $app 'FindInput') -ceq 'apple') (Value-Of $app 'FindInput')
  Type-Keys $app 'zzzz'
  Check 'typing replaces the selected search' ((Value-Of $app 'FindInput') -ceq 'zzzz') (Value-Of $app 'FindInput')
  Check 'no match is told' ((Name-Of $app 'FindCount') -ceq $noneLabel) (Name-Of $app 'FindCount')
  Set-Input $app 'FindInput' '- [ ]'
  Check 'markdown symbols are found literally' ((Name-Of $app 'FindCount') -ceq '1/1') (Name-Of $app 'FindCount')
  Key $app @(0x1B)

  # A selection becomes the search.
  Select-Text $app 'todo'
  Send-Keys $app @(0x11, 0x46)
  Check 'a selection becomes the search' ((Value-Of $app 'FindInput') -ceq 'todo') (Value-Of $app 'FindInput')
  Key $app @(0x1B)

  # Replace.
  Set-Text $app $notesText
  Send-Keys $app @(0x11, 0x48)
  Check 'Ctrl+H shows the replace row' (Exists $app 'ReplaceInput') ''
  Set-Input $app 'FindInput' 'apple'
  Set-Input $app 'ReplaceInput' 'pear'
  (Find-ById $app.Win 'ReplaceInput').SetFocus()
  Start-Sleep -Milliseconds 200
  Shot $app (Join-Path $shots '31-replace.png')
  Key $app @(0x0D)
  Check 'Enter in the replace box replaces one' (((Get-NText $app) -split 'pear').Count -eq 2 -and ((Get-NText $app) -split 'apple').Count -eq 3) (Get-NText $app)
  Check 'the count follows' ((Name-Of $app 'FindCount') -like '*/2') (Name-Of $app 'FindCount')
  Key $app @(0x12, 0x41)
  Check 'Alt+A replaces the rest' (-not (Get-NText $app).Contains('apple') -and ((Get-NText $app) -split 'pear').Count -eq 4) (Get-NText $app)
  Check 'the file stays untouched until saved' ([IO.File]::ReadAllText($notes) -ceq $notesText) ''
  Key $app @(0x1B)
  Send-KeysToFocus $app @(0x11, 0x5A)
  Check 'undo brings back the replace-all at once' (((Get-NText $app) -split 'apple').Count -eq 3) (Get-NText $app)
  Send-KeysToFocus $app @(0x11, 0x5A)
  Check 'undo brings back the single replace' (((Get-NText $app) -split 'apple').Count -eq 4) (Get-NText $app)
  Set-Text $app $notesText

  # The buttons do the same.
  Send-Keys $app @(0x11, 0x48)
  Set-Input $app 'FindInput' 'apple'
  Set-Input $app 'ReplaceInput' 'kiwi'
  Click-Element $app (Find-ById $app.Win 'ReplaceAllButton')
  Check 'the replace-all button works' (-not (Get-NText $app).Contains('apple') -and ((Get-NText $app) -split 'kiwi').Count -eq 4) ''
  Check 'the focus goes back to the replace box' ((Get-FocusedId) -ceq 'ReplaceInput') (Get-FocusedId)
  Key $app @(0x1B)
  Check 'Esc still closes the find bar after a button' (-not (Exists $app 'FindInput')) ''
  Set-Text $app $notesText

  # Hangul in the find box.
  $hangul = [string][char]0xD55C + [char]0xAE00
  Set-Text $app ("first " + $hangul + " second " + $hangul)
  Send-Keys $app @(0x11, 0x46)
  Set-Input $app 'FindInput' $hangul
  Check 'Hangul is found' ((Name-Of $app 'FindCount') -like '*/2') (Name-Of $app 'FindCount')
  Key $app @(0x1B)
  Set-Text $app $notesText
  Close-Saying $app '7'

  # ---- 2. Search and replace with vim keys ----
  Reset-Files
  $app = Open-Vim $notes
  Type-Keys $app '/apple'
  Check '/ highlights while typing' ((Get-FocusedId) -ceq 'VimCommand') (Get-FocusedId)
  Start-Sleep -Milliseconds 200
  Shot $app (Join-Path $shots '32-incremental.png')
  Key $app @(0x1B)
  Check-Caret $app 'cancelling / keeps the caret' '# Top'
  Type-Keys $app '/apple'
  Key $app @(0x0D)
  Check '/ shows the count' ((Get-VimStatus $app) -like '*`[1/3`]*') (Get-VimStatus $app)
  Check-Caret $app '/ goes to the match' 'apple one'
  Type-Keys $app 'n'
  Check 'n shows the position' ((Get-VimStatus $app) -like '*`[2/3`]*') (Get-VimStatus $app)
  Type-Keys $app '*'
  Check '* goes to the next whole word' ((Get-VimStatus $app) -like '*`[3/3`]*') (Get-VimStatus $app)
  Shot $app (Join-Path $shots '33-star.png')
  Key $app @(0x1B)
  Type-Keys $app ':%s/apple/pear/g'
  Key $app @(0x0D)
  Check ':%s replaces everywhere' (-not (Get-NText $app).Contains('apple') -and ((Get-NText $app) -split 'pear').Count -eq 4) ''
  Type-Keys $app 'u'
  Check ':%s is one undo' (((Get-NText $app) -split 'apple').Count -eq 4) ''
  Type-Keys $app 'ggVj:s/o/0/'
  Key $app @(0x0D)
  Check ': in Visual works on the selected lines' ((Get-NText $app).StartsWith("# T0p heading`napple 0ne`n")) (Get-NText $app)
  Type-Keys $app 'u'
  Type-Keys $app ' sR'
  Check 'Space s R opens replace' (Exists $app 'ReplaceInput') ''
  Key $app @(0x1B)
  Check 'Esc in the find box goes back to Normal' ((Get-VimStatus $app) -like '*NORMAL*') (Get-VimStatus $app)
  Key $app @(0x11, 0x46)
  Check 'Ctrl+F works in Normal' (Exists $app 'FindInput') ''
  Set-Input $app 'FindInput' 'todo'
  Key $app @(0x1B)
  Check-Caret $app 'the find box moves the Vim cursor' 'todo item'
  Type-Keys $app 'ggn'
  Check-Caret $app 'n continues the search from the find box' 'todo item'

  # ---- 3. Headings and lines ----
  Type-Keys $app 'gg m.'
  Check 'Space m . opens the picker' (Exists $app 'PickerInput') ''
  Check 'the picker has the focus' ((Get-FocusedId) -ceq 'PickerInput') (Get-FocusedId)
  $items = @(Picker-Items $app)
  Check 'the picker lists headings' ($items.Count -eq 2 -and $items[0] -ceq 'Top heading' -and $items[1].Trim() -ceq 'Second heading') ($items -join '|')
  Shot $app (Join-Path $shots '34-headings.png')
  Key $app @(0x28)
  Check 'Down moves the selection' ((Picker-Selected $app).Trim() -ceq 'Second heading') (Picker-Selected $app)
  Key $app @(0x26)
  Check 'Up moves it back' ((Picker-Selected $app) -ceq 'Top heading') (Picker-Selected $app)
  Key $app @(0x11, 0x4A)
  Check 'Ctrl+J moves down' ((Picker-Selected $app).Trim() -ceq 'Second heading') (Picker-Selected $app)
  Key $app @(0x11, 0x4B)
  Check 'Ctrl+K moves up' ((Picker-Selected $app) -ceq 'Top heading') (Picker-Selected $app)
  Key $app @(0x11, 0x4E)
  Key $app @(0x11, 0x50)
  Check 'Ctrl+N and Ctrl+P move too' ((Picker-Selected $app) -ceq 'Top heading') (Picker-Selected $app)
  Type-Keys $app 'sec'
  $items = @(Picker-Items $app)
  Check 'typing narrows the list' ($items.Count -eq 1) ($items -join '|')
  Key $app @(0x0D)
  Check 'Enter closes the picker' (-not (Exists $app 'PickerInput')) ''
  Check 'Enter returns to the editor' ((Get-FocusedId) -ceq 'EditorText') (Get-FocusedId)
  Check-Caret $app 'Enter goes to the heading' '## Second'
  Key $app @(0x11, 0x4F)
  Check-Caret $app 'Ctrl+O comes back from a picked heading' '# Top'
  Check 'Ctrl+O in Normal does not open a file' ((Find-Dialog $app 1) -eq $null) ''
  Type-Keys $app ' si'
  Check 'Space s i opens the headings too' ((Picker-Items $app).Count -eq 2) ''
  Key $app @(0x1B)
  Check 'Esc closes the picker' (-not (Exists $app 'PickerInput')) ''
  Check 'Esc returns to the editor' ((Get-FocusedId) -ceq 'EditorText') (Get-FocusedId)
  Key $app @(0x11, 0x10, 0x4F)
  Check 'Ctrl+Shift+O opens the headings' ((Picker-Items $app).Count -eq 2) ''
  Key $app @(0x1B)
  Type-Keys $app 'G'
  Type-Keys $app ' si'
  Check 'the picker starts at the current section' ((Picker-Selected $app).Trim() -ceq 'Second heading') (Picker-Selected $app)
  Key $app @(0x1B)
  Type-Keys $app 'gg ss'
  Check 'Space s s lists the lines' ((Picker-Items $app).Count -gt 5) ''
  Type-Keys $app 'three'
  Key $app @(0x0D)
  Check-Caret $app 'Space s s goes to the typed text' 'three'
  Key $app @(0x1B)

  # Clicking away closes the picker; clicking a row accepts it.
  Type-Keys $app 'gg m.'
  $row = (Find-ById $app.Win 'PickerList').FindAll($TS::Children, (New-Cond $AE::ControlTypeProperty ([System.Windows.Automation.ControlType]::ListItem)))[1]
  Click-Element $app $row
  Check 'a click accepts a row' (-not (Exists $app 'PickerInput')) ''
  Check-Caret $app 'a click goes to that heading' '## Second'
  Type-Keys $app ' m.'
  $lower = (Get-Editor $app).Current.BoundingRectangle
  [Ui]::ClickAt($app.Hwnd, [int]($lower.Left + 200), [int]($lower.Bottom - 30))
  Start-Sleep -Milliseconds 400
  Check 'clicking the editor closes the picker' (-not (Exists $app 'PickerInput')) ''
  Check 'clicking the editor keeps the text' ((Get-Title $app) -ceq 'notes.md - MdPad') (Get-Title $app)
  Key $app @(0x1B)

  # ---- 4. Finding files ----
  Type-Keys $app '  '
  Check 'Space Space opens the file picker' (Exists $app 'PickerInput') ''
  [void](Wait-Until { (Picker-Items $app).Count -ge 4 } 5)
  $items = @(Picker-Items $app)
  Check 'the file picker lists the project' (($items -contains 'notes.md') -and ($items -contains 'sub\deep.md')) ($items -join '|')
  Check 'the file picker hides .git' (-not (($items -join '|').Contains('.git'))) ($items -join '|')
  Shot $app (Join-Path $shots '35-files.png')
  Type-Keys $app 'deep'
  Check 'typing picks the file' ((Picker-Selected $app) -ceq 'sub\deep.md') (Picker-Selected $app)
  Key $app @(0x0D)
  [void](Wait-Until { (Get-Title $app) -ceq 'deep.md - MdPad' } 5)
  Check 'Enter opens the file' ((Get-Title $app) -ceq 'deep.md - MdPad') (Get-Title $app)
  Check 'the first document stays open as a tab' ((Tab-Button $app 'notes.md') -ne $null) ''
  Type-Keys $app ' fr'
  $items = @(Picker-Items $app)
  Check 'Space f r leaves out the current file' (-not ($items -contains 'deep.md')) ($items -join '|')
  Key $app @(0x1B)
  Type-Keys $app ' f'
  Check 'Space f shows its keys' ((Get-VimStatus $app).Length -gt 10) (Get-VimStatus $app)
  Key $app @(0x1B)
  Type-Keys $app ' .'
  Check 'Space . opens the file picker' (Exists $app 'PickerInput') ''
  Set-Input $app 'PickerInput' 'other'
  [void](Wait-Until { (Picker-Selected $app) -ceq 'other.md' } 5)
  Key $app @(0x0D)
  [void](Wait-Until { (Get-Title $app) -ceq 'other.md - MdPad' } 5)
  Check 'Space . opens a file' ((Get-Title $app) -ceq 'other.md - MdPad') (Get-Title $app)
  Key $app @(0x11, 0x50)
  Check 'Ctrl+P opens the file picker' (Exists $app 'PickerInput') ''
  Key $app @(0x1B)
  Type-Keys $app ' fr'
  $items = @(Picker-Items $app)
  Check 'recent files come newest first' ($items.Count -ge 1 -and $items[0] -ceq 'deep.md') ($items -join '|')
  Key $app @(0x1B)

  # A name that does not exist opens a new document, and saving creates the file (and its folder).
  Type-Keys $app '  '
  Set-Input $app 'PickerInput' 'made\new note.md'
  [void](Wait-Until { (Name-Of $app 'PickerCount') -ceq $noneLabel } 5)
  Key $app @(0x0D)
  [void](Wait-Until { (Get-Title $app) -ceq 'new note.md - MdPad' } 5)
  Check 'a new name opens a new document' ((Get-Title $app) -ceq 'new note.md - MdPad') (Get-Title $app)
  Check 'the file is not created yet' (-not (Test-Path (Join-Path $proj 'made\new note.md'))) ''
  Type-Keys $app ':w'
  Key $app @(0x0D)
  Check 'saving creates the file' (Test-Path (Join-Path $proj 'made\new note.md')) ''
  Type-Keys $app ':q'
  Key $app @(0x0D)
  Check ':q closes one document of several' (-not $app.Proc.HasExited) ''
  Remove-Item (Join-Path $proj 'made') -Recurse -Force

  # ---- 5. Searching the folder ----
  Type-Keys $app ' /'
  Check 'Space / opens the folder search' (Exists $app 'PickerInput') ''
  Type-Keys $app 'needle'
  [void](Wait-Until { (Picker-Items $app).Count -ge 2 } 5)
  $items = @(Picker-Items $app)
  Check 'folder search finds every file' ($items.Count -eq 2) ($items -join '|')
  $deepHit = @($items | Where-Object { $_ -like 'sub\deep.md:4*' })
  Check 'a hit shows the path and the line' ($deepHit.Count -eq 1) ($items -join '|')
  Shot $app (Join-Path $shots '36-grep.png')
  $tries = 0
  while ((Picker-Selected $app) -notlike 'sub\deep.md*' -and $tries -lt 5) { Key $app @(0x28); $tries++ }
  Key $app @(0x0D)
  [void](Wait-Until { (Get-Title $app) -ceq 'deep.md - MdPad' } 5)
  Check 'Enter opens the hit' ((Get-Title $app) -ceq 'deep.md - MdPad') (Get-Title $app)
  Check-Caret $app 'Enter goes to the place' 'needle here'
  Key $app @(0x1B)
  Key $app @(0x11, 0x10, 0x46)
  Check 'Ctrl+Shift+F opens the folder search' (Exists $app 'PickerInput') ''
  Type-Keys $app 'nothing like this'
  [void](Wait-Until { (Name-Of $app 'PickerCount') -ceq $noneLabel } 5)
  Check 'no hit is told' ((Name-Of $app 'PickerCount') -ceq $noneLabel) (Name-Of $app 'PickerCount')
  Key $app @(0x0D)
  Check 'Enter with no hit stays put' ((Get-Title $app) -ceq 'deep.md - MdPad') (Get-Title $app)
  Close-Saying $app '7'

  # ---- 6. Links ----
  Reset-Files
  $app = Open-Vim $notes
  function Go-ToText($needle) {
    Type-Keys $app "/$needle"
    Key $app @(0x0D)
    Key $app @(0x1B)
  }
  Go-ToText 'goother'
  Key $app @(0x0D)
  [void](Wait-Until { (Get-Title $app) -ceq 'other.md - MdPad' } 5)
  Check 'Enter follows a link to a file' ((Get-Title $app) -ceq 'other.md - MdPad') (Get-Title $app)
  Key $app @(0x11, 0x4F)
  Check 'Ctrl+O comes back from a link' ((Get-Title $app) -ceq 'notes.md - MdPad') (Get-Title $app)
  Check-Caret $app 'Ctrl+O comes back to the same place' 'goother'
  Key $app @(0x11, 0x49)
  Check 'Ctrl+I goes forward again' ((Get-Title $app) -ceq 'other.md - MdPad') (Get-Title $app)
  Key $app @(0x11, 0x4F)
  Go-ToText 'filelink'
  Type-Keys $app 'f['
  Type-Keys $app 'gx'
  [void](Wait-Until { (Get-Title $app) -ceq 'deep.md - MdPad' } 5)
  Check 'gx follows a link' ((Get-Title $app) -ceq 'deep.md - MdPad') (Get-Title $app)
  Check-Caret $app 'a link with #heading goes to the heading' '# Deep'
  Key $app @(0x11, 0x4F)
  Go-ToText 'sectionlink'
  Type-Keys $app 'f['
  Key $app @(0x0D)
  Check 'a #heading link stays in the document' ((Get-Title $app) -ceq 'notes.md - MdPad') (Get-Title $app)
  Check-Caret $app 'a #heading link goes to the heading' '## Second'
  Go-ToText 'missinglink'
  Type-Keys $app 'f['
  Key $app @(0x0D)
  Check 'a missing file is told' ((Get-VimStatus $app) -like '*nope.md*') (Get-VimStatus $app)
  Check 'a missing file keeps the document' ((Get-Title $app) -ceq 'notes.md - MdPad') (Get-Title $app)
  Go-ToText 'todo item'
  Key $app @(0x0D)
  Check 'Enter toggles a checkbox' ((Get-NText $app).Contains('- [x] todo item')) ''
  Type-Keys $app 'u'
  Go-ToText 'last line'
  Key $app @(0x0D)
  Check 'Enter elsewhere moves down' ((Get-NText $app) -ceq $notesText) ''

  # The preview follows the same links.
  Start-Sleep -Milliseconds 600
  $previewLink = Wait-Until { Find-ByName $app.Win 'goother' } 5
  Check 'the preview shows the link' ($previewLink -ne $null) ''
  if ($previewLink) {
    Click-Element $app $previewLink
    [void](Wait-Until { (Get-Title $app) -ceq 'other.md - MdPad' } 5)
    Check 'a preview click opens a linked file here' ((Get-Title $app) -ceq 'other.md - MdPad') (Get-Title $app)
    Check 'a preview click returns to the editor' ((Get-FocusedId) -ceq 'EditorText') (Get-FocusedId)
    Key $app @(0x11, 0x4F)
    Check 'Ctrl+O comes back from a preview click' ((Get-Title $app) -ceq 'notes.md - MdPad') (Get-Title $app)
  }
  Start-Sleep -Milliseconds 600
  $previewHeading = Wait-Until { Find-ByName $app.Win 'y' } 5
  if ($previewHeading) {
    Type-Keys $app 'gg'
    Click-Element $app $previewHeading
    Start-Sleep -Milliseconds 300
    Check-Caret $app 'a preview #heading link moves the editor' '## Second'
  }
  else { $results.Add('SKIP  preview #heading link  the link was not found in the preview') }

  # Inserting links.
  Set-Text $app "plain word here`n"
  Start-Sleep -Milliseconds 300
  Send-Keys $app @(0x1B)
  Type-Keys $app 'gg$'
  Key $app @(0x11, 0x4B)
  Check 'Ctrl+K opens the link picker' (Exists $app 'PickerInput') ''
  Shot $app (Join-Path $shots '37-link.png')
  Set-Input $app 'PickerInput' 'https://example.invalid/x'
  Key $app @(0x0D)
  Check 'a typed web address is inserted' ((Get-NText $app).Contains('[](https://example.invalid/x)')) (Get-NText $app)
  Check 'an empty link starts typing its text' ((Get-VimStatus $app) -like '*INSERT*') (Get-VimStatus $app)
  Type-Keys $app 'site'
  Key $app @(0x1B)
  Check 'the text goes inside the brackets' ((Get-NText $app).Contains('[site](https://example.invalid/x)')) (Get-NText $app)
  Set-Text $app "plain word here`n"
  Start-Sleep -Milliseconds 300
  Send-Keys $app @(0x1B)
  Type-Keys $app 'ggwviw'
  Type-Keys $app ' ll'
  Check 'Space l l opens the link picker from Visual' (Exists $app 'PickerInput') ''
  [void](Wait-Until { (Picker-Items $app).Count -ge 4 } 5)
  Type-Keys $app 'deep'
  Key $app @(0x0D)
  Check 'a selection becomes the link text and a file its address' ((Get-NText $app) -ceq "plain [word](sub/deep.md) here`n") (Get-NText $app)
  Check 'a link with text stays in Normal' ((Get-VimStatus $app) -like '*NORMAL*') (Get-VimStatus $app)
  Type-Keys $app 'u'
  Check 'inserting a link is one undo' ((Get-NText $app) -ceq "plain word here`n") (Get-NText $app)
  Close-Saying $app '7'

  # ---- 7. Marks and jumps ----
  Reset-Files
  $app = Open-Vim $notes
  Type-Keys $app 'jma'
  Type-Keys $app 'G'
  Type-Keys $app '`a'
  Check-Caret $app 'a mark goes back to its place' 'apple one'
  Type-Keys $app 'jjjmb'
  Type-Keys $app ' sr'
  $items = @(Picker-Items $app)
  Check 'Space s r lists the marks' ($items.Count -eq 2 -and $items[0] -like 'a*apple one*' -and $items[1] -like 'b*') ($items -join '|')
  Key $app @(0x0D)
  Check-Caret $app 'picking a mark goes there' 'apple one'
  Type-Keys $app 'G'
  Type-Keys $app ' sJ'
  Check 'Space s J lists the jumps' ((Picker-Items $app).Count -ge 1) ''
  Key $app @(0x1B)
  Key $app @(0x11, 0x4F)
  Check-Caret $app 'Ctrl+O goes back from G' 'apple one'
  Key $app @(0x11, 0x49)
  Check-Caret $app 'Ctrl+I comes forward' 'last line'
  Type-Keys $app 'i'
  Key $app @(0x11, 0x49)
  Check 'Ctrl+I in Insert is still italic' ((Get-NText $app).Contains('**')) (Get-NText $app)
  Key $app @(0x1B)
  Type-Keys $app 'u'
  Check 'the italic is undone' ((Get-NText $app) -ceq $notesText) (Get-NText $app)
  Type-Keys $app 'i'
  Key $app @(0x11, 0x4F)
  $dlg = Find-Dialog $app 5
  Check 'Ctrl+O in Insert still opens a file' ($dlg -ne $null) ''
  if ($dlg) {
    Click-DialogButton $dlg '2'
    Start-Sleep -Milliseconds 500
  }
  Key $app @(0x1B)

  # ---- 8. Zen mode ----
  $before = (Get-Editor $app).Current.BoundingRectangle
  Type-Keys $app ' tz'
  Check 'Space t z hides the menu' (-not (Exists $app 'MainMenu')) ''
  Check 'Space t z hides the preview' (-not (Exists $app 'Preview')) ''
  $during = (Get-Editor $app).Current.BoundingRectangle
  Check 'the editor takes the width' ($during.Width -gt $before.Width * 1.5) "$($before.Width) -> $($during.Width)"
  Check 'zen keeps the focus in the editor' ((Get-FocusedId) -ceq 'EditorText') (Get-FocusedId)
  Start-Sleep -Milliseconds 300
  Shot $app (Join-Path $shots '38-zen.png')
  Type-Keys $app 'x'
  Check 'editing works in zen' ((Get-Title $app) -ceq '*notes.md - MdPad') (Get-Title $app)
  Type-Keys $app 'u'
  Type-Keys $app ' tz'
  Check 'Space t z brings the menu back' (Exists $app 'MainMenu') ''
  Check 'Space t z brings the preview back' (Exists $app 'Preview') ''
  $after = (Get-Editor $app).Current.BoundingRectangle
  Check 'the layout comes back' ([Math]::Abs($after.Width - $before.Width) -lt 2) "$($before.Width) -> $($after.Width)"
  Check 'the preview still works after zen' ((Wait-Until { Find-ByName $app.Win 'goother' } 5) -ne $null) ''
  Type-Keys $app ' uz'
  Check 'Space u z works too' (-not (Exists $app 'MainMenu')) ''
  Type-Keys $app ' uz'

  # The sidebar goes away with zen and comes back after it.
  Type-Keys $app ' e'
  Check 'the sidebar is open before zen' (Exists $app 'SidebarList') ''
  Send-KeysToFocus $app @(0x11, 0x57)
  Type-Keys $app 'l tz'
  Check 'zen hides the sidebar' (-not (Exists $app 'SidebarList')) ''
  Type-Keys $app ' tz'
  Check 'leaving zen brings the sidebar back' (Exists $app 'SidebarList') ''
  Check 'leaving zen keeps the focus in the editor' ((Get-FocusedId) -ceq 'EditorText') (Get-FocusedId)
  Type-Keys $app ' e'

  # Full screen.
  $windowBefore = $app.Win.Current.BoundingRectangle
  $pattern = $app.Win.GetCurrentPattern([System.Windows.Automation.WindowPattern]::Pattern)
  Key $app @(0x7A)
  Start-Sleep -Milliseconds 800
  Check 'F11 makes the window full screen' ($pattern.Current.WindowVisualState -eq 'Maximized') "$($pattern.Current.WindowVisualState)"
  Check 'F11 hides the menu' (-not (Exists $app 'MainMenu')) ''
  Start-Sleep -Milliseconds 300
  Shot $app (Join-Path $shots '39-zen-full.png')
  Key $app @(0x7A)
  Start-Sleep -Milliseconds 800
  Check 'F11 restores the window' ($pattern.Current.WindowVisualState -eq 'Normal') "$($pattern.Current.WindowVisualState)"
  $windowAfter = $app.Win.Current.BoundingRectangle
  Check 'the window size comes back' ([Math]::Abs($windowAfter.Width - $windowBefore.Width) -lt 2) "$($windowBefore.Width) -> $($windowAfter.Width)"
  Check 'F11 brings the menu back' (Exists $app 'MainMenu') ''
  Type-Keys $app ' tZ'
  Start-Sleep -Milliseconds 800
  Check 'Space t Z makes the window full screen' ($pattern.Current.WindowVisualState -eq 'Maximized') "$($pattern.Current.WindowVisualState)"
  Type-Keys $app ' tZ'
  Start-Sleep -Milliseconds 800
  Check 'Space t Z restores the window' ($pattern.Current.WindowVisualState -eq 'Normal') "$($pattern.Current.WindowVisualState)"
  Close-Saying $app '7'

  # Without vim mode: the menu item, F11 and Esc.
  $app = Start-App $Exe @("`"$notes`"")
  [void](Wait-Until { Find-ByName $app.Win 'goother' } 15)
  $pattern = $app.Win.GetCurrentPattern([System.Windows.Automation.WindowPattern]::Pattern)
  Set-Vim $app $false
  Invoke-MenuItem $app 2 9
  Start-Sleep -Milliseconds 600
  Check 'the View menu turns zen on' (-not (Exists $app 'MainMenu')) ''
  Send-Keys $app @(0x11, 0x46)
  Key $app @(0x1B)
  Check 'Esc closes the find bar first' (-not (Exists $app 'FindInput') -and -not (Exists $app 'MainMenu')) ''
  Send-Keys $app @(0x1B)
  Start-Sleep -Milliseconds 600
  Check 'Esc leaves zen without vim mode' (Exists $app 'MainMenu') ''
  Check 'Esc restores the window' ($pattern.Current.WindowVisualState -eq 'Normal') "$($pattern.Current.WindowVisualState)"
  [void][Ui]::Close($app.Win)
  Check 'zen window closed' ($app.Proc.WaitForExit(5000)) ''

  # ---- 9. Several documents ----
  Reset-Files
  $app = Open-Vim $notes
  Check 'one document shows no tabs' (-not (Exists $app 'DocTabs')) ''
  Type-Keys $app ':e other.md'
  Key $app @(0x0D)
  [void](Wait-Until { (Get-Title $app) -ceq 'other.md - MdPad' } 5)
  Check ':e opens a file next to the document' ((Get-Title $app) -ceq 'other.md - MdPad') (Get-Title $app)
  Check 'two documents show tabs' (Exists $app 'DocTabs') ''
  Check 'the tab has the name' ((Tab-Button $app 'notes.md') -ne $null -and (Tab-Button $app 'other.md') -ne $null) ''
  Start-Sleep -Milliseconds 300
  Shot $app (Join-Path $shots '40-tabs.png')
  Type-Keys $app ':e sub/deep.md'
  Key $app @(0x0D)
  [void](Wait-Until { (Get-Title $app) -ceq 'deep.md - MdPad' } 5)

  Type-Keys $app 'H'
  Check 'H goes to the previous document' ((Get-Title $app) -ceq 'other.md - MdPad') (Get-Title $app)
  Type-Keys $app 'L'
  Check 'L goes to the next document' ((Get-Title $app) -ceq 'deep.md - MdPad') (Get-Title $app)
  Type-Keys $app 'L'
  Check 'L wraps around' ((Get-Title $app) -ceq 'notes.md - MdPad') (Get-Title $app)
  Type-Keys $app ' b]'
  Check 'Space b ] goes next' ((Get-Title $app) -ceq 'other.md - MdPad') (Get-Title $app)
  Type-Keys $app ' b['
  Check 'Space b [ goes back' ((Get-Title $app) -ceq 'notes.md - MdPad') (Get-Title $app)
  Type-Keys $app ']b'
  Check ']b goes next' ((Get-Title $app) -ceq 'other.md - MdPad') (Get-Title $app)
  Type-Keys $app '[b'
  Check '[b goes back' ((Get-Title $app) -ceq 'notes.md - MdPad') (Get-Title $app)
  Type-Keys $app ':bn'
  Key $app @(0x0D)
  Check ':bn goes next' ((Get-Title $app) -ceq 'other.md - MdPad') (Get-Title $app)
  Type-Keys $app ':bp'
  Key $app @(0x0D)
  Check ':bp goes back' ((Get-Title $app) -ceq 'notes.md - MdPad') (Get-Title $app)
  Key $app @(0x11, 0x09)
  Check 'Ctrl+Tab goes next' ((Get-Title $app) -ceq 'other.md - MdPad') (Get-Title $app)
  Key $app @(0x11, 0x10, 0x09)
  Check 'Ctrl+Shift+Tab goes back' ((Get-Title $app) -ceq 'notes.md - MdPad') (Get-Title $app)
  Type-Keys $app ' `'
  Check 'Space ` goes to the last document' ((Get-Title $app) -ceq 'other.md - MdPad') (Get-Title $app)
  Type-Keys $app ' `'
  Check 'Space ` goes back again' ((Get-Title $app) -ceq 'notes.md - MdPad') (Get-Title $app)
  Type-Keys $app ' ,'
  $items = @(Picker-Items $app)
  Check 'Space , lists the documents by recent use' ($items.Count -eq 3 -and $items[0] -ceq 'other.md' -and $items[2] -ceq 'notes.md') ($items -join '|')
  Shot $app (Join-Path $shots '41-documents.png')
  Type-Keys $app 'deep'
  Key $app @(0x0D)
  Check 'picking a document shows it' ((Get-Title $app) -ceq 'deep.md - MdPad') (Get-Title $app)
  Type-Keys $app ' si'
  Key $app @(0x11, 0x09)
  Check 'switching documents closes the picker' (-not (Exists $app 'PickerInput')) ''
  Check 'switching documents returns to the editor' ((Get-FocusedId) -ceq 'EditorText') (Get-FocusedId)

  # Each document keeps its own caret, undo and unsaved text.
  Click-Element $app (Tab-Button $app 'notes.md')
  Check 'clicking a tab shows it' ((Get-Title $app) -ceq 'notes.md - MdPad') (Get-Title $app)
  Check 'clicking a tab keeps the focus in the editor' ((Get-FocusedId) -ceq 'EditorText') (Get-FocusedId)
  Type-Keys $app 'Gdd'
  $notesEdited = Get-NText $app
  Type-Keys $app 'gg'
  Type-Keys $app 'jj'
  Check 'the dirty tab is marked' ((Tab-Button $app '*notes.md') -ne $null) ''
  Type-Keys $app 'L'
  Check 'other.md has its own text' ((Get-NText $app) -ceq [IO.File]::ReadAllText($other)) (Get-NText $app)
  Type-Keys $app 'u'
  Check 'undo with nothing to undo stays in this document' ((Get-Title $app) -ceq 'other.md - MdPad') (Get-Title $app)
  Type-Keys $app 'H'
  Check 'unsaved text is still there' ((Get-NText $app) -ceq $notesEdited) ''
  Check 'the title is marked' ((Get-Title $app) -ceq '*notes.md - MdPad') (Get-Title $app)
  Check-Caret $app 'the caret is where it was' 'PREVIEWLINK'
  Type-Keys $app 'u'
  Check 'undo still works after coming back' ((Get-NText $app) -ceq $notesText) (Get-NText $app)
  Check 'undoing makes it clean' ((Get-Title $app) -ceq 'notes.md - MdPad') (Get-Title $app)

  # Folds and narrowing belong to the document.
  Type-Keys $app 'gg'
  Type-Keys $app 'zc'
  Type-Keys $app 'L'
  Type-Keys $app 'H'
  Type-Keys $app 'j'
  Check-Caret $app 'the fold is still closed after coming back' '# Top'
  Type-Keys $app 'ggzO'
  Type-Keys $app 'j'
  Check-Caret $app 'the fold opens again' 'apple one'
  Type-Keys $app '/Second'
  Key $app @(0x0D)
  Key $app @(0x1B)
  Type-Keys $app ' sn'
  Check 'narrowing is shown in the title' ((Get-Title $app) -like '*`[*`]*') (Get-Title $app)
  Type-Keys $app 'L'
  Check 'the other document is not narrowed' ((Get-Title $app) -ceq 'other.md - MdPad') (Get-Title $app)
  Check 'the other document shows all of its text' ((Get-NText $app) -ceq [IO.File]::ReadAllText($other)) ''
  Type-Keys $app 'H'
  Check 'narrowing comes back' ((Get-Title $app) -like '*`[*`]*') (Get-Title $app)
  Type-Keys $app ' sN'
  Check 'widening still works' ((Get-Title $app) -ceq 'notes.md - MdPad') (Get-Title $app)

  # Closing documents.
  Type-Keys $app 'x'
  Type-Keys $app ' bd'
  $dlg = Find-Dialog $app 5
  Check 'closing a dirty document asks' ($dlg -ne $null) ''
  if ($dlg) { Click-DialogButton $dlg '2'; Start-Sleep -Milliseconds 500 }
  Check 'cancel keeps the document' ((Get-Title $app) -ceq '*notes.md - MdPad') (Get-Title $app)
  Type-Keys $app ':q'
  Key $app @(0x0D)
  Check ':q refuses a dirty document' ((Get-VimStatus $app) -like '*:q!*') (Get-VimStatus $app)
  Check ':q keeps the window' (-not $app.Proc.HasExited) ''
  Type-Keys $app ':qa'
  Key $app @(0x0D)
  Check ':qa refuses dirty documents' ((Get-VimStatus $app) -like '*notes.md*') (Get-VimStatus $app)
  Check ':qa keeps the window' (-not $app.Proc.HasExited) ''
  Type-Keys $app ':bd!'
  Key $app @(0x0D)
  Check ':bd! closes without saving' ((Tab-Button $app '*notes.md') -eq $null -and (Tab-Button $app 'notes.md') -eq $null) ''
  Check ':bd! leaves the file alone' ([IO.File]::ReadAllText($notes) -ceq $notesText) ''
  $closeButton = Close-Buttons $app
  Check 'each tab has a close button' ($closeButton.Count -eq 2) "$($closeButton.Count)"
  Click-Element $app $closeButton[0]
  Check 'the close button closes a document, and one document has no tabs' (-not (Exists $app 'DocTabs')) ''
  Close-Saying $app '7'

  # :wa saves every dirty document, :qa then closes.
  Reset-Files
  $app = Open-Vim $notes
  Type-Keys $app 'x'
  Type-Keys $app ':e other.md'
  Key $app @(0x0D)
  [void](Wait-Until { (Get-Title $app) -ceq 'other.md - MdPad' } 5)
  Type-Keys $app 'x'
  Type-Keys $app ':e notes.md'
  Key $app @(0x0D)
  Check 'opening an open file shows it' ((Get-Title $app) -ceq '*notes.md - MdPad') (Get-Title $app)
  Check 'opening an open file makes no new tab' ((Close-Buttons $app).Count -eq 2) ''
  Check 'opening an open file keeps its unsaved text' ((Get-NText $app) -ceq $notesText.Substring(1)) ''
  Type-Keys $app ':wa'
  Key $app @(0x0D)
  Check ':wa saves the shown document' ([IO.File]::ReadAllText($notes) -ceq $notesText.Substring(1)) ''
  Check ':wa saves the other document' ([IO.File]::ReadAllText($other) -ceq "# Other file`nother needle text`n".Substring(1)) ''
  Check ':wa keeps the shown document' ((Get-Title $app) -ceq 'notes.md - MdPad') (Get-Title $app)
  Check ':wa says so' ((Get-VimStatus $app).Length -gt 6) (Get-VimStatus $app)
  Type-Keys $app ':qa'
  Key $app @(0x0D)
  Check ':qa closes the window when all is saved' ($app.Proc.WaitForExit(5000)) ''

  # :qa! discards everything.
  Reset-Files
  $app = Open-Vim $notes
  Type-Keys $app 'x'
  Type-Keys $app ':e other.md'
  Key $app @(0x0D)
  [void](Wait-Until { (Get-Title $app) -ceq 'other.md - MdPad' } 5)
  Type-Keys $app 'x:qa!'
  Key $app @(0x0D)
  Check ':qa! closes without asking' ($app.Proc.WaitForExit(5000)) ''
  Check ':qa! leaves the files alone' ([IO.File]::ReadAllText($notes) -ceq $notesText) ''

  # Closing the window asks about every dirty document; cancelling keeps the rest.
  Reset-Files
  $app = Open-Vim $notes
  Type-Keys $app 'x'
  Type-Keys $app ':e other.md'
  Key $app @(0x0D)
  [void](Wait-Until { (Get-Title $app) -ceq 'other.md - MdPad' } 5)
  Type-Keys $app 'x'
  [void][Ui]::Close($app.Win)
  $dlg = Find-Dialog $app 5
  Check 'closing asks about the shown document' ($dlg -ne $null -and (Get-Title $app) -ceq '*other.md - MdPad') (Get-Title $app)
  if ($dlg) { Click-DialogButton $dlg '7'; Start-Sleep -Milliseconds 500 }
  $dlg = Find-Dialog $app 5
  Check 'closing then asks about the other document' ($dlg -ne $null -and (Get-Title $app) -ceq '*notes.md - MdPad') (Get-Title $app)
  if ($dlg) { Click-DialogButton $dlg '2'; Start-Sleep -Milliseconds 500 }
  Check 'cancelling keeps the window' (-not $app.Proc.HasExited) ''
  Check 'cancelling keeps the unsaved text' ((Get-NText $app) -ceq $notesText.Substring(1)) ''
  Send-Keys $app @(0x1B)
  Type-Keys $app 'L'
  Check 'cancelling keeps the text answered before it' ((Get-Title $app) -ceq '*other.md - MdPad') (Get-Title $app)

  # The sidebar acts on every document it touches.
  Type-Keys $app ' e'
  Type-Keys $app 'gg'
  $tries = 0
  while ((Get-SidebarSelection $app) -cne 'notes.md' -and $tries -lt 12) { Type-Keys $app 'j'; $tries++ }
  Type-Keys $app 'R'
  Type-Keys $app 'renamed'
  Key $app @(0x0D)
  $renamed = Join-Path $proj 'renamed.md'
  Check 'renaming a file renames its document in the background' ((Tab-Button $app '*renamed.md') -ne $null) ''
  Check 'renaming leaves the shown document alone' ((Get-Title $app) -ceq '*other.md - MdPad') (Get-Title $app)
  Type-Keys $app 'd'
  Type-Keys $app 'y'
  $dlg = Find-Dialog $app 5
  Check 'deleting a dirty background document asks' ($dlg -ne $null) ''
  if ($dlg) { Click-DialogButton $dlg '7'; Start-Sleep -Milliseconds 500 }
  Check 'deleting removes the file' (-not (Test-Path $renamed)) ''
  Check 'deleting closes its document' (-not (Exists $app 'DocTabs')) ''
  Check 'the document on screen is the other one' ((Get-Title $app) -ceq '*other.md - MdPad') (Get-Title $app)
  Type-Keys $app 'gg'
  $tries = 0
  while ((Get-SidebarSelection $app) -cne 'other.md' -and $tries -lt 12) { Type-Keys $app 'j'; $tries++ }
  Check 'the sidebar reached the other file' ((Get-SidebarSelection $app) -ceq 'other.md') (Get-SidebarSelection $app)
  Type-Keys $app 'dy'
  $dlg = Find-Dialog $app 5
  if ($dlg) { Click-DialogButton $dlg '7'; Start-Sleep -Milliseconds 500 }
  $title = Get-Title $app
  Check 'deleting the last document leaves a blank one' ($title.EndsWith(' - MdPad') -and -not $title.Contains('other.md') -and -not $title.StartsWith('*')) $title
  Check 'the blank document is empty' ((Get-NText $app) -ceq '') (Get-NText $app)
  Close-Saying $app '7'

  # Several unsaved documents all survive a crash and come back in one window.
  Reset-Files
  $app = Open-Vim $notes
  Type-Keys $app 'x'
  Type-Keys $app ':e other.md'
  Key $app @(0x0D)
  [void](Wait-Until { (Get-Title $app) -ceq 'other.md - MdPad' } 5)
  Type-Keys $app 'x'
  Type-Keys $app ' bN'
  Type-Keys $app 'ifreshtext'
  Key $app @(0x1B)
  function Get-RecoveryCount { if (Test-Path $recoveryDir) { @(Get-ChildItem $recoveryDir -Filter *.md).Count } else { 0 } }
  [void](Wait-Until { (Get-RecoveryCount) -eq 3 } 8)
  Check 'every unsaved document has a copy' ((Get-RecoveryCount) -eq 3) "$(Get-RecoveryCount)"
  Shot $app (Join-Path $shots '42-three-dirty.png')
  Stop-Process -Id $app.Proc.Id -Force
  [void]$app.Proc.WaitForExit(5000)
  Start-Sleep -Milliseconds 500
  Check 'the copies survive a kill' ((Get-RecoveryCount) -eq 3) "$(Get-RecoveryCount)"
  $app = Start-App $Exe @()
  foreach ($n in 1, 2, 3) {
    $dlg = Find-Dialog $app 8
    Check "copy $n is offered" ($dlg -ne $null) ''
    if ($dlg) { Click-DialogButton $dlg '6'; Start-Sleep -Milliseconds 700 }
  }
  Check 'all come back as tabs' ((Tab-Button $app '*notes.md') -ne $null -and (Tab-Button $app '*other.md') -ne $null) ''
  $seen = @()
  foreach ($n in 1, 2, 3) {
    $seen += ,(Get-NText $app)
    Send-Keys $app @(0x11, 0x09)
  }
  Check 'the texts are all back' (($seen -contains $notesText.Substring(1)) -and ($seen -contains 'freshtext')) ($seen -join '|')
  Check 'the originals stay untouched' ([IO.File]::ReadAllText($notes) -ceq $notesText) ''
  Close-Saying $app '7'
  [void](Wait-Until { (Get-RecoveryCount) -eq 0 } 8)
  Check 'closing after answering removes the copies' ((Get-RecoveryCount) -eq 0) "$(Get-RecoveryCount)"

  # A letter still being composed goes into the document it was typed in.
  Reset-Files
  $app = Open-Vim $notes
  Type-Keys $app ':e other.md'
  Key $app @(0x0D)
  [void](Wait-Until { (Get-Title $app) -ceq 'other.md - MdPad' } 5)
  Type-Keys $app 'i'
  $toggled = Enter-Hangul $app
  if ($toggled -ne $null) {
    $withProbe = Get-NText $app
    Key $app @(0x47)    # g composes a letter
    Click-Element $app (Tab-Button $app 'notes.md')
    Start-Sleep -Milliseconds 400
    Check 'a composing letter does not move to the next document' ((Get-NText $app) -ceq $notesText) (Get-NText $app)
    Click-Element $app (Tab-Button $app '*other.md')
    Start-Sleep -Milliseconds 400
    Check 'a composing letter stays in its own document' ((Get-NText $app).Length -gt $withProbe.Length) (Get-NText $app)

    # The picker takes Hangul from the real input method.
    Key $app @(0x1B)
    Type-Keys $app ' ,'
    Key $app @(0x52)
    Key $app @(0x4B)
    Check 'the picker takes Hangul keys' ((Value-Of $app 'PickerInput').Length -gt 0 -and (Value-Of $app 'PickerInput')[0] -gt 0x3000) (Value-Of $app 'PickerInput')
    Key $app @(0x1B)
    if ($toggled) { Key $app @(0x15) }
  }
  else { $results.Add('SKIP  composing across documents  no Korean IME in this session?') }
  Close-Saying $app '7'

  # ---- 10. Finding keys without vim mode ----
  Reset-Files
  $app = Start-App $Exe @("`"$notes`"")
  [void](Wait-Until { Find-ByName $app.Win 'goother' } 15)
  Set-Vim $app $false
  Check 'the key search starts closed' (-not (Exists $app 'PickerInput')) ''
  Send-Keys $app @(0x70)
  Check 'F1 opens the key search' (Exists $app 'PickerInput') ''
  Check 'the key search takes the focus' ((Get-FocusedId) -ceq 'PickerInput') (Get-FocusedId)
  $rows = @(Key-Rows $app)
  Check 'a row shows its key' ($rows[0] -clike '*Ctrl+N*') $rows[0]
  Check 'no vim key is offered without vim mode' (-not ($rows -clike '*Space b*')) ($rows -join '/')
  Shot $app (Join-Path $shots '50-key-search.png')

  # The user's own word finds the row, and so does the key.
  Set-Input $app 'PickerInput' $wordHeading
  $rows = @(Key-Rows $app)
  Check 'the word heading finds the key' (($rows -clike '*Ctrl+Shift+H*').Count -gt 0) ($rows -join '/')
  Set-Input $app 'PickerInput' ($wordSection + ' ' + $wordMove)
  $rows = @(Key-Rows $app)
  Check 'the words section move find the key' ($rows[0] -clike '*Alt+*' -and $rows[1] -clike '*Alt+*') ($rows -join '/')
  Shot $app (Join-Path $shots '51-key-search-word.png')
  Set-Input $app 'PickerInput' 'ctrl+k'
  $rows = @(Key-Rows $app)
  Check 'a key finds its row' ($rows[0] -clike '*Ctrl+K*') $rows[0]
  Key $app @(0x1B)
  Check 'Esc closes the key search' (-not (Exists $app 'PickerInput')) ''
  Check 'Esc returns to the editor' ((Get-FocusedId) -ceq 'EditorText') (Get-FocusedId)
  Check 'looking at keys changes nothing' ((Get-Title $app) -ceq 'notes.md - MdPad') (Get-Title $app)

  # Enter runs what it found.
  Key $app @(0x70)
  Set-Input $app 'PickerInput' 'ctrl+b'
  Key $app @(0x0D)
  Check 'Enter closes the key search' (-not (Exists $app 'PickerInput')) ''
  Check 'Enter returns to the editor' ((Get-FocusedId) -ceq 'EditorText') (Get-FocusedId)
  Check 'Enter runs the found command' ((Get-NText $app).Contains('****')) (Get-NText $app).Substring(0, 12)
  Key $app @(0x11, 0x5A)
  Check 'what it ran can be undone' ((Get-NText $app) -ceq $notesText) ''

  # Other ways in.
  Key $app @(0x11, 0x10, 0x50)
  Check 'Ctrl+Shift+P opens the key search' (Exists $app 'PickerInput') ''
  Key $app @(0x1B)
  Invoke-MenuItem $app 6 0
  Check 'the Help menu opens the key search' (Exists $app 'PickerInput') ''
  Check 'the Help menu gives the focus to the search' ((Get-FocusedId) -ceq 'PickerInput') (Get-FocusedId)
  Key $app @(0x1B)
  Check 'closing returns to the editor, not the menu' ((Get-FocusedId) -ceq 'EditorText') (Get-FocusedId)

  # The same through the menu's own keys, which move the keyboard focus into the menu.
  Key $app @(0x12, 0x50)
  Start-Sleep -Milliseconds 300
  Type-Keys $app 'k'
  Check 'Alt+P then K opens the key search' (Exists $app 'PickerInput') ''
  Key $app @(0x1B)
  Check 'closing after the menu keys returns to the editor' ((Get-FocusedId) -ceq 'EditorText') (Get-FocusedId)
  Type-Keys $app 'q'
  Check 'keys go to the text again, not the menu' ((Get-NText $app).Contains('q')) ''
  Key $app @(0x11, 0x5A)

  # From the find bar, and back to it.
  Send-Keys $app @(0x11, 0x46)
  Key $app @(0x70)
  $rows = @(Key-Rows $app)
  Check 'in the find bar its keys come first' ($rows[0] -clike '*Enter*') $rows[0]
  Key $app @(0x1B)
  Check 'closing returns to the find bar' ((Get-FocusedId) -ceq 'FindInput') (Get-FocusedId)
  Key $app @(0x1B)

  # From another picker: the search replaces it, and closing returns to the editor.
  Send-Keys $app @(0x11, 0x50)
  Key $app @(0x70)
  $rows = @(Key-Rows $app)
  Check 'a key search inside a picker shows its keys first' ($rows[0] -clike '*Ctrl+J*') $rows[0]
  Key $app @(0x1B)
  Check 'closing returns to the editor, not the closed picker' ((Get-FocusedId) -ceq 'EditorText') (Get-FocusedId)

  # An ordinary picker keeps its own rows after the key search has been open.
  Send-Keys $app @(0x11, 0x50)
  Check 'the file picker comes back' (Exists $app 'PickerInput') ''
  Set-Input $app 'PickerInput' 'other'
  $items = @(Picker-Items $app)
  Check 'the file picker lists files' ($items -contains 'other.md') ($items -join '|')
  Key $app @(0x1B)

  # From the preview.
  Click-Element $app (Find-ById $app.Win 'Preview')
  [Ui]::Keys(@(0x70))
  $opened = Wait-Until { Exists $app 'PickerInput' } 3
  Check 'F1 works with the focus in the preview' ($opened -eq $true) ''
  if ($opened) { Key $app @(0x1B) }
  Send-Keys $app @(0x1B)

  # From the sidebar, and back to it.
  Send-Keys $app @(0x11, 0x10, 0x45)
  Start-Sleep -Milliseconds 400
  Check 'the sidebar has the focus' (Test-SidebarFocused) (Get-FocusedId)
  $before = Get-SidebarSelection $app
  Type-Keys $app '?'
  Check '? opens the key search in the sidebar' (Exists $app 'PickerInput') ''
  $rows = @(Key-Rows $app)
  Check 'in the sidebar its keys come first' ($rows[0] -clike '*j*') $rows[0]
  Key $app @(0x1B)
  Check 'closing returns to the sidebar' (Test-SidebarFocused) (Get-FocusedId)
  Check 'the sidebar keeps its place' ((Get-SidebarSelection $app) -ceq $before) (Get-SidebarSelection $app)
  Check 'keys go to the sidebar again, not the text' ((Get-NText $app) -ceq $notesText) ''
  Key $app @(0x70)
  Check 'F1 opens the key search in the sidebar' (Exists $app 'PickerInput') ''
  Set-Input $app 'PickerInput' 'cf'
  Key $app @(0x0D)
  Check 'a sidebar key found in the sidebar runs there' (Exists $app 'SidebarInput') ''
  Key $app @(0x1B)
  Check 'the sidebar got the focus back' (Test-SidebarFocused) (Get-FocusedId)
  Key $app @(0x1B)
  Check 'Esc from the sidebar reaches the editor' ((Get-FocusedId) -ceq 'EditorText') (Get-FocusedId)

  # A sidebar key found from the editor is only told, and does not type into the text.
  Key $app @(0x70)
  Set-Input $app 'PickerInput' 'cf'
  Key $app @(0x0D)
  Check 'a sidebar key found elsewhere does not run' (-not (Exists $app 'SidebarInput')) ''
  Check 'a sidebar key found elsewhere changes no text' ((Get-NText $app) -ceq $notesText) ''
  Send-Keys $app @(0x11, 0x10, 0x45)
  Start-Sleep -Milliseconds 300

  # The Vim mode menu row turns it on and off.
  Key $app @(0x70)
  Set-Input $app 'PickerInput' 'vim'
  Key $app @(0x0D)
  Check 'the key search can turn vim mode on' ((Get-VimStatus $app) -ceq 'NORMAL') (Get-VimStatus $app)
  Close-Saying $app '7'

  # ---- 11. The next keys in vim mode ----
  Reset-Files
  $app = Open-Vim $notes
  Check 'the key hint starts hidden' (-not (Exists $app 'KeyHintTitle')) ''
  Type-Keys $app ' '
  $title = Wait-Until { Name-Of $app 'KeyHintTitle' } 3
  Check 'Space shows the next keys' ($title -clike 'Space *') $title
  $words = @(Hint-Words $app)
  Check 'the hint lists a command key' ($words -ccontains 'e') ($words -join '/')
  Check 'the hint lists a group key' ($words -ccontains 's') ($words -join '/')
  Check 'the hint tells how to find keys' ($words -ccontains '? :') ($words -join '/')
  Check 'the status line still shows the keys' ((Get-VimStatus $app) -like 'NORMAL*SPC*') (Get-VimStatus $app)
  Check 'the status line has no long hint' ((Get-VimStatus $app).Length -lt 20) (Get-VimStatus $app)
  Shot $app (Join-Path $shots '52-key-hint.png')
  Key $app @(0x53)
  Start-Sleep -Milliseconds 100
  Check 'the next group shows at once' ((Name-Of $app 'KeyHintTitle') -clike 'Space s *') (Name-Of $app 'KeyHintTitle')
  $words = @(Hint-Words $app)
  Check 'the group lists its keys' ($words -ccontains 'k' -and $words -ccontains 'J') ($words -join '/')
  Shot $app (Join-Path $shots '53-key-hint-section.png')
  Key $app @(0x1B)
  Check 'Esc hides the hint' (-not (Exists $app 'KeyHintTitle')) ''
  Check 'Esc ends the command' ((Get-VimStatus $app) -ceq 'NORMAL') (Get-VimStatus $app)
  Check 'the hint changes no text' ((Get-NText $app) -ceq $notesText) ''

  # Keys pressed without waiting never bring it up.
  Type-Keys $app ' ff'
  Check 'a finished command leaves no hint' (-not (Exists $app 'KeyHintTitle')) ''
  Check 'a finished command still runs' (Exists $app 'PickerInput') ''
  Key $app @(0x1B)

  foreach ($pair in @(@('z', 'z *'), @('g', 'g *'), @(']', '] *'), @('[', '`[ *'), @('Z', 'Z *'))) {
    Type-Keys $app $pair[0]
    $title = Wait-Until { Name-Of $app 'KeyHintTitle' } 3
    Check "$($pair[0]) shows the next keys" ($title -clike $pair[1]) $title
    Key $app @(0x1B)
  }
  Type-Keys $app 'd'
  $title = Wait-Until { Name-Of $app 'KeyHintTitle' } 3
  Check 'd shows what it can take' ($title -clike 'd *') $title
  $words = @(Hint-Words $app)
  Check 'd lists the whole line and a motion' ($words -ccontains 'd' -and $words -ccontains 'w' -and $words -ccontains 'i') ($words -join '/')
  Key $app @(0x49)
  Start-Sleep -Milliseconds 100
  Check 'd i shows the text objects' ((Name-Of $app 'KeyHintTitle') -clike 'i *') (Name-Of $app 'KeyHintTitle')
  Check 'd i lists the section' (@(Hint-Words $app) -ccontains 'R') ''
  Shot $app (Join-Path $shots '54-key-hint-objects.png')
  Key $app @(0x1B)
  Type-Keys $app 'f'
  $title = Wait-Until { Name-Of $app 'KeyHintTitle' } 3
  Check 'f asks for a letter' ($title -ne $null) ''
  Key $app @(0x1B)
  Check 'the hints changed no text' ((Get-NText $app) -ceq $notesText) ''

  # Turning vim mode off takes the hint away.
  Type-Keys $app ' '
  [void](Wait-Until { Exists $app 'KeyHintTitle' } 3)
  Set-Vim $app $false
  Check 'turning vim mode off hides the hint' (-not (Exists $app 'KeyHintTitle')) ''
  Set-Vim $app $true
  Send-Keys $app @(0x1B)
  Start-Sleep -Milliseconds 500
  Check 'the hint does not come back' (-not (Exists $app 'KeyHintTitle')) ''

  # The key search in vim mode.
  Type-Keys $app ' ?'
  Check 'Space ? opens the key search' (Exists $app 'PickerInput') ''
  $rows = @(Key-Rows $app)
  Check 'vim keys are offered in vim mode' ($rows[0] -clike '*Space b N*') $rows[0]
  Key $app @(0x1B)
  Type-Keys $app ' :'
  Check 'Space : opens the key search' (Exists $app 'PickerInput') ''
  Key $app @(0x1B)
  Type-Keys $app ':help'
  Key $app @(0x0D)
  Check ':help opens the key search' (Exists $app 'PickerInput') ''
  Key $app @(0x1B)

  # Waiting for a key, F1 gives up the key first.
  Type-Keys $app ' '
  Key $app @(0x70)
  Check 'F1 while waiting opens the key search' (Exists $app 'PickerInput') ''
  Check 'F1 while waiting ends the wait' (-not (Exists $app 'KeyHintTitle')) ''
  Key $app @(0x1B)
  Check 'the wait stays ended' ((Get-VimStatus $app) -ceq 'NORMAL') (Get-VimStatus $app)

  # Enter presses the first key of the row.
  Type-Keys $app 'G'
  Key $app @(0x70)
  Set-Input $app 'PickerInput' 'gg'
  Key $app @(0x0D)
  Check-Caret $app 'Enter on gg goes to the top' '# Top'
  Key $app @(0x70)
  Set-Input $app 'PickerInput' 'space s j'
  Key $app @(0x0D)
  Start-Sleep -Milliseconds 200
  Check 'Enter on a leader key runs it' ((Get-NText $app).StartsWith('# Top heading')) (Get-NText $app).Substring(0, 12)
  Check 'a section alone cannot move, and it says so or moves' ((Get-VimStatus $app).StartsWith('NORMAL')) (Get-VimStatus $app)
  Key $app @(0x70)
  Set-Input $app 'PickerInput' 'ys'
  Key $app @(0x0D)
  $title = Wait-Until { Name-Of $app 'KeyHintTitle' } 3
  Check 'Enter on a key that takes more waits for it' ($title -clike 'ys *') $title
  Key $app @(0x1B)

  # From insert mode a vim key runs in normal mode; a window command leaves insert mode alone.
  Type-Keys $app 'i'
  Key $app @(0x70)
  Set-Input $app 'PickerInput' 'gg'
  Key $app @(0x0D)
  Check 'a vim key found in insert mode runs in normal mode' ((Get-VimStatus $app) -ceq 'NORMAL') (Get-VimStatus $app)
  Check 'finding it typed nothing' (-not (Get-Title $app).StartsWith('*')) (Get-Title $app)

  # A : command waits in the command line, so it cannot throw away writing by accident.
  Type-Keys $app 'x'
  Check 'the document is dirty' ((Get-Title $app).StartsWith('*')) (Get-Title $app)
  Key $app @(0x70)
  Set-Input $app 'PickerInput' ':q!'
  Key $app @(0x0D)
  Check ':q! goes to the command line' ((Value-Of $app 'VimCommand') -ceq 'q!') (Value-Of $app 'VimCommand')
  Check ':q! has not run' (-not $app.Proc.HasExited -and (Get-Title $app).StartsWith('*')) (Get-Title $app)
  Check 'the command line has the focus' ((Get-FocusedId) -ceq 'VimCommand') (Get-FocusedId)
  Key $app @(0x1B)
  Check 'Esc leaves the command there unrun' ((Get-Title $app).StartsWith('*')) (Get-Title $app)
  Type-Keys $app 'u'
  Key $app @(0x70)
  Set-Input $app 'PickerInput' ':%s'
  Key $app @(0x0D)
  Check ':%s leaves the words to write' ((Value-Of $app 'VimCommand') -ceq '%s/') (Value-Of $app 'VimCommand')
  Key $app @(0x1B)

  # A row with a window command runs that command, even when a file dialog comes of it.
  Key $app @(0x70)
  Set-Input $app 'PickerInput' $wordOpenFile
  Key $app @(0x0D)
  $dlg = Find-Dialog $app 5
  Check 'finding the open command opens the file dialog' ($dlg -ne $null) ''
  if ($dlg) { Click-DialogButton $dlg '2'; Start-Sleep -Milliseconds 500 }
  Check 'the dialog returns to the document' ((Get-Title $app) -ceq 'notes.md - MdPad') (Get-Title $app)
  Send-Keys $app @(0x1B)

  # F1 while typing a command comes back to it, and a chosen key closes it.
  Type-Keys $app ':w'
  Key $app @(0x70)
  Check 'F1 works in the command line' (Exists $app 'PickerInput') ''
  Key $app @(0x1B)
  Check 'closing returns to the command line' ((Get-FocusedId) -ceq 'VimCommand' -and (Value-Of $app 'VimCommand') -ceq 'w') (Get-FocusedId)
  Key $app @(0x70)
  Set-Input $app 'PickerInput' 'gg'
  Key $app @(0x0D)
  Check 'a chosen key closes the command line' (-not (Exists $app 'VimCommand')) ''
  Check 'and returns to the editor' ((Get-FocusedId) -ceq 'EditorText') (Get-FocusedId)

  # Zen mode has no menu, but the keys are still there.
  Type-Keys $app ' tz'
  Start-Sleep -Milliseconds 500
  Key $app @(0x70)
  Check 'F1 works in zen mode' (Exists $app 'PickerInput') ''
  Shot $app (Join-Path $shots '55-key-search-zen.png')
  Key $app @(0x1B)
  Type-Keys $app ' '
  $title = Wait-Until { Name-Of $app 'KeyHintTitle' } 3
  Check 'the hint shows in zen mode' ($title -clike 'Space *') $title
  Key $app @(0x1B)
  Type-Keys $app ' tz'
  Start-Sleep -Milliseconds 500
  Close-Saying $app '7'

  # The hint stays off the line being edited.
  $long = Join-Path $proj 'long.md'
  [IO.File]::WriteAllText($long, (((1..80) | ForEach-Object { "line $_" }) -join "`n") + "`n")
  $app = Open-Vim $long
  $editorBox = (Find-ById $app.Win 'Editor').Current.BoundingRectangle
  $middle = $editorBox.Top + $editorBox.Height / 2
  Type-Keys $app ' '
  [void](Wait-Until { Exists $app 'KeyHintTitle' } 3)
  $top = (Find-ById $app.Win 'KeyHintTitle').Current.BoundingRectangle.Top
  Check 'with the caret at the top the hint is at the bottom' ($top -gt $middle) "$top vs $middle"
  Key $app @(0x1B)
  Type-Keys $app 'G'
  Start-Sleep -Milliseconds 300
  Type-Keys $app ' '
  [void](Wait-Until { Exists $app 'KeyHintTitle' } 3)
  $top = (Find-ById $app.Win 'KeyHintTitle').Current.BoundingRectangle.Top
  Check 'with the caret at the bottom the hint is at the top' ($top -lt $middle) "$top vs $middle"
  Shot $app (Join-Path $shots '56-key-hint-top.png')
  Key $app @(0x1B)
  Close-Saying $app '7'

  # 12. The preview follows the caret, and leaves alone what only scrolled.
  function In-Preview($app, $name) {
    $found = Find-ByName $app.Win $name
    if (-not $found) { return $false }
    $box = $found.Current.BoundingRectangle
    $pane = (Find-ById $app.Win 'Preview').Current.BoundingRectangle
    ($box.Top -ge $pane.Top) -and ($box.Bottom -le $pane.Bottom)
  }
  function Wait-InPreview($app, $name) { [bool](Wait-Until { In-Preview $app $name } 3) }
  $filler = ((1..40) | ForEach-Object { "paragraph $_" }) -join "`n`n"
  $story = Join-Path $proj 'story.md'
  [IO.File]::WriteAllText($story, "FIRSTMARK`n`n$filler`n`nMIDDLEMARK`n`n$filler`n`nLASTMARK`n")
  $app = Start-App $Exe @("`"$story`"")
  [void](Wait-Until { Find-ByName $app.Win 'FIRSTMARK' } 15)
  Set-Vim $app $false
  Start-Sleep -Milliseconds 500
  Check 'the preview starts at the first line' (In-Preview $app 'FIRSTMARK') ''
  Check 'the end is out of sight at first' (-not (In-Preview $app 'LASTMARK')) ''
  Send-Keys $app @(0x11, 0x23)
  Check 'the preview follows the caret to the end' (Wait-InPreview $app 'LASTMARK') ''
  Check 'the first line has gone out of sight' (-not (In-Preview $app 'FIRSTMARK')) ''
  Send-Keys $app @(0x11, 0x24)
  Check 'the preview follows the caret back to the top' (Wait-InPreview $app 'FIRSTMARK') ''
  Send-Keys $app @(0x11, 0x46)
  Set-Input $app 'FindInput' 'MIDDLEMARK'
  Check 'finding text takes the preview along' (Wait-InPreview $app 'MIDDLEMARK') ''
  Key $app @(0x1B)
  Check 'closing the find bar leaves the preview there' (Wait-InPreview $app 'MIDDLEMARK') ''

  Send-Keys $app @(0x11, 0x24)
  Send-KeysRepeatedly $app @(0x28) 20
  $box = (Find-ByName $app.Win 'paragraph 10').Current.BoundingRectangle
  $pane = (Find-ById $app.Win 'Preview').Current.BoundingRectangle
  $where = ($box.Top - $pane.Top) / $pane.Height
  Check 'the line sits about as high as the caret' ($where -gt 0.4 -and $where -lt 0.85) "$where"
  Shot $app (Join-Path $shots '57-preview-follows.png')

  Send-Keys $app @(0x11, 0x24)
  [void](Wait-InPreview $app 'FIRSTMARK')
  (Get-Editor $app).GetCurrentPattern([System.Windows.Automation.ScrollPattern]::Pattern).SetScrollPercent(-1, 100)
  Start-Sleep -Milliseconds 800
  Check 'the editor did scroll' ((Get-ScrollPercent $app) -gt 90) "$(Get-ScrollPercent $app)"
  Check 'scrolling the editor alone leaves the preview where it is' (In-Preview $app 'FIRSTMARK') ''

  Send-Keys $app @(0x11, 0x23)
  Send-KeysToFocus $app @(0x0D)
  Type-Keys $app 'TYPEDMARK'
  Check 'text typed at the end stays in sight' (Wait-InPreview $app 'TYPEDMARK') ''
  Close-Saying $app '7'

  $app = Open-Vim $story
  Type-Keys $app 'G'
  Check 'vim G takes the preview along' (Wait-InPreview $app 'LASTMARK') ''
  Type-Keys $app 'gg'
  Check 'vim gg takes the preview along' (Wait-InPreview $app 'FIRSTMARK') ''
  Type-Keys $app 'VG'
  Check 'selecting in vim follows the moving end' (Wait-InPreview $app 'LASTMARK') ''
  Key $app @(0x1B)
  Close-Saying $app '7'

  # The line being written stays in sight even at its end, right above the next heading, with the caret at the top of the editor.
  $titled = Join-Path $proj 'titled.md'
  [IO.File]::WriteAllText($titled, "TOPLINE`n## SECONDMARK`n`n$filler`n")
  $app = Start-App $Exe @("`"$titled`"")
  [void](Wait-Until { Find-ByName $app.Win 'TOPLINE' } 15)
  Set-Vim $app $false
  Start-Sleep -Milliseconds 500
  Send-Keys $app @(0x23)
  Start-Sleep -Milliseconds 400
  Check 'the end of the first line keeps it in the preview' (In-Preview $app 'TOPLINE') ''
  Set-Vim $app $true
  Send-Keys $app @(0x1B)
  Type-Keys $app ' h'
  Start-Sleep -Milliseconds 500
  Check 'a heading made there stays in the preview' (In-Preview $app 'TOPLINE') "$((Get-NText $app).Split("`n")[0])"
  Close-Saying $app '7'

  # Lines count from the top of a narrowed section, as the preview shows only that.
  $parts = Join-Path $proj 'parts.md'
  [IO.File]::WriteAllText($parts, "# PARTONE`n`n$filler`n`n# PARTTWO`n`n$filler`n`nPARTEND`n")
  $app = Open-Vim $parts
  Type-Keys $app 'G'
  [void](Wait-InPreview $app 'PARTEND')
  Type-Keys $app ' sn'
  [void](Wait-Until { -not (Find-ByName $app.Win 'PARTONE') } 3)
  Check 'a narrowed preview shows only the section' ((Find-ByName $app.Win 'PARTONE') -eq $null) ''
  Check 'the narrowed preview stays at the caret' (Wait-InPreview $app 'PARTEND') ''
  Type-Keys $app 'gg'
  Check 'the top of a narrowed section is the top of the preview' (Wait-InPreview $app 'PARTTWO') ''
  Close-Saying $app '7'

  # 13. The preview turns off to widen the writing pane, stays off through zen mode and the next start, and catches up when it comes back.
  function Preview-Shown($app) {
    $pane = Find-ById $app.Win 'Preview'
    [bool]($pane -and -not $pane.Current.IsOffscreen -and $pane.Current.BoundingRectangle.Width -gt 0)
  }
  function Editor-Width($app) { (Get-Editor $app).Current.BoundingRectangle.Width }
  $app = Open-Vim $story
  Check 'the preview is on at first' (Preview-Shown $app) ''
  $wide = Editor-Width $app
  Type-Keys $app ' mp'
  Check 'Space m p turns the preview off' ([bool](Wait-Until { -not (Preview-Shown $app) } 3)) ''
  Check 'the writing pane takes its room' ((Editor-Width $app) -gt $wide * 1.5) "$wide -> $(Editor-Width $app)"
  Type-Keys $app 'GoHIDDENMARK'
  Key $app @(0x1B)
  Type-Keys $app ' tp'
  Check 'Space t p turns it back on' ([bool](Wait-Until { Preview-Shown $app } 3)) ''
  Check 'text written while it was off shows up' (Wait-InPreview $app 'HIDDENMARK') ''
  Check 'the writing pane goes back to its width' ([Math]::Abs((Editor-Width $app) - $wide) -lt 2) "$wide -> $(Editor-Width $app)"

  Send-Keys $app @(0x11, 0x10, 0x56)
  Check 'Ctrl+Shift+V turns it off' ([bool](Wait-Until { -not (Preview-Shown $app) } 3)) ''
  Type-Keys $app ' tz'
  Start-Sleep -Milliseconds 500
  Type-Keys $app ' tz'
  Start-Sleep -Milliseconds 500
  Check 'leaving zen mode keeps it off' (-not (Preview-Shown $app)) ''
  Close-Saying $app '7'

  $app = Open-Vim $story
  Check 'it is still off on the next start' (-not (Preview-Shown $app)) ''
  Send-Keys $app @(0x11, 0x10, 0x56)
  Check 'Ctrl+Shift+V turns it on again' ([bool](Wait-Until { Preview-Shown $app } 3)) ''
  Check 'it draws the document it skipped at start' (Wait-InPreview $app 'FIRSTMARK') ''
  Close-Saying $app '7'

  # 14. A footnote link moves within the preview, as on macOS, instead of looking for a heading of that name.
  $footnoted = Join-Path $proj 'footnoted.md'
  [IO.File]::WriteAllText($footnoted, "FOOTREF[^1]`n`n$filler`n`n[^1]: FOOTNOTETEXT`n")
  $app = Start-App $Exe @("`"$footnoted`"")
  [void](Wait-Until { Find-ByName $app.Win 'FOOTREF' } 15)
  Set-Vim $app $false
  Start-Sleep -Milliseconds 500
  Check 'the footnote starts out of sight' (-not (In-Preview $app 'FOOTNOTETEXT')) ''
  Click-Element $app (Find-ByName $app.Win '1')
  Check 'a footnote link scrolls the preview to the footnote' (Wait-InPreview $app 'FOOTNOTETEXT') ''
  Check 'a footnote link raises no warning' ((Find-Dialog $app 1) -eq $null) ''
  Click-Element $app (Find-ByName $app.Win ([string][char]0x21A9))
  Check 'the back link returns to the reference' (Wait-InPreview $app 'FOOTREF') ''
  Close-Saying $app '7'

  # 15. Pairs close as you type, as in Doom Emacs, also through the Korean input method and in vim insert mode.
  $paired = Join-Path $proj 'paired.md'
  [IO.File]::WriteAllText($paired, '')
  $app = Start-App $Exe @("`"$paired`"")
  [void](Wait-Until { Find-ById $app.Win 'EditorText' } 15)
  Set-Vim $app $false
  Start-Sleep -Milliseconds 500
  Send-Keys $app @(0x23)
  Type-Keys $app '(a'
  Check 'an opening bracket brings its closing one' ((Get-NText $app) -ceq '(a)') (Get-NText $app)
  Type-Keys $app ')b'
  Check 'typing the closing bracket steps over it' ((Get-NText $app) -ceq '(a)b') (Get-NText $app)
  Type-Keys $app ' ('
  Key $app @(0x08)
  Check 'Backspace in an empty pair deletes both' ((Get-NText $app) -ceq '(a)b ') (Get-NText $app)
  Type-Keys $app '**x'
  Check 'two stars make bold around the caret' ((Get-NText $app) -ceq '(a)b **x**') (Get-NText $app)
  Type-Keys $app '**.'
  Check 'typing bold to its end steps over the closing stars' ((Get-NText $app) -ceq '(a)b **x**.') (Get-NText $app)
  Type-Keys $app ' word'
  Send-KeysToFocus $app @(0x11, 0x10, 0x25)
  Type-Keys $app '"'
  Check 'a quote wraps the selected word' ((Get-NText $app) -ceq '(a)b **x**. "word"') (Get-NText $app)

  Send-KeysToFocus $app @(0x23)
  Key $app @(0x0D)
  $toggled = Enter-Hangul $app
  if ($toggled -ne $null) {
    $han = [string][char]0xD55C
    Type-Keys $app '('
    Key $app @(0x47)
    Key $app @(0x4B)
    Key $app @(0x53)
    Type-Keys $app ')'
    Check 'a bracket typed in Hangul mode closes and steps over' ((Get-NText $app).EndsWith("($han)")) (Get-NText $app)
    if ($toggled) { Key $app @(0x15) }
  }
  else { $results.Add('SKIP  pairs in Hangul mode  no Korean IME in this session?') }
  Close-Saying $app '7'

  [IO.File]::WriteAllText($paired, "one`ntwo`n")
  $app = Open-Vim $paired
  Type-Keys $app 'A ('
  Type-Keys $app 'x'
  Key $app @(0x1B)
  Type-Keys $app 'j.'
  Check 'vim . repeats the closing bracket too' ((Get-NText $app) -ceq "one (x)`ntwo (x)`n") (Get-NText $app)
  Close-Saying $app '7'

  # 16. zt zz zb scroll the cursor line to the top, middle and bottom without moving the caret, and the preview follows.
  function Preview-Place($app, $name) {
    $box = (Find-ByName $app.Win $name).Current.BoundingRectangle
    $pane = (Find-ById $app.Win 'Preview').Current.BoundingRectangle
    ($box.Top - $pane.Top) / $pane.Height
  }
  $app = Open-Vim $story
  Type-Keys $app '/MIDDLEMARK'
  Key $app @(0x0D)
  [void](Wait-InPreview $app 'MIDDLEMARK')
  Type-Keys $app 'zt'
  Start-Sleep -Milliseconds 600
  $place = Preview-Place $app 'MIDDLEMARK'
  Check 'zt brings the line to the top, and the preview follows' ($place -lt 0.15) "$place"
  Type-Keys $app 'zb'
  Start-Sleep -Milliseconds 600
  $place = Preview-Place $app 'MIDDLEMARK'
  Check 'zb takes the line to the bottom' ($place -gt 0.7) "$place"
  Type-Keys $app 'zz'
  Start-Sleep -Milliseconds 600
  $place = Preview-Place $app 'MIDDLEMARK'
  Check 'zz takes the line to the middle' ($place -gt 0.35 -and $place -lt 0.65) "$place"
  Check-Caret $app 'zt zb zz leave the caret on its line' 'MIDDLEMARK'
  Close-Saying $app '7'
}
catch {
  $results.Add("ERROR  $($_.Exception.Message)  at line $($_.InvocationInfo.ScriptLineNumber)")

  # A warning box in front of the test window is often the real cause.
  $isDialog = New-Cond $AE::ClassNameProperty '#32770'
  foreach ($open in @($app.Win.FindAll($TS::Children, $isDialog))) {
    $words = $open.FindAll($TS::Descendants, [System.Windows.Automation.Condition]::TrueCondition) | ForEach-Object { $_.Current.Name }
    $results.Add("DIALOG  $($words -join ' / ')")
  }
}
finally {
  foreach ($p in $script:started) { if (-not $p.HasExited) { Stop-Process -Id $p.Id -Force } }
}

$results
"Tested: $Exe"
"Screenshots: $shots"
if ($results -match '^(FAIL|ERROR)') { exit 1 }
