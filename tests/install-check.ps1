# install.ps1과 실행기 검증: 새 버전 추가, 바로가기, 열린 창 유지, 오래된 버전 정리.
# 실제 설치 폴더에 버전을 여러 개 추가했다가 정리하며, 이 스크립트가 직접 연 창만 닫는다.
# 사용법 (PowerShell 7): pwsh -NoProfile -File tests\install-check.ps1
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent $PSScriptRoot
$root = Join-Path $env:LOCALAPPDATA 'Programs\MdPad'
$versions = Join-Path $root 'versions'
$results = [System.Collections.Generic.List[string]]::new()
$opened = [System.Collections.Generic.List[object]]::new()

# 한글과 공백이 섞인 경로의 문서로 실행기의 인자 전달을 확인한다.
$docDir = Join-Path $env:TEMP 'mdpad-install-check\한글 폴더'
New-Item -ItemType Directory -Force $docDir | Out-Null
$doc = Join-Path $docDir '첫 글.md'
[IO.File]::WriteAllText($doc, "# 첫 글`n")

function Check($name, [bool]$ok, $detail = '') { $results.Add(('{0}  {1}  {2}' -f ($ok ? 'PASS' : 'FAIL'), $name, $detail)) }
function Run-Install { $out = pwsh -NoProfile -File (Join-Path $repo 'install.ps1') 2>&1; Start-Sleep -Seconds 1; "$($out | Select-Object -Last 1)" }
function Get-Versions { @(Get-ChildItem $versions -Directory -ErrorAction SilentlyContinue | Where-Object Name -notlike '.*' | Sort-Object Name | ForEach-Object Name) }
function Get-VersionOf($procId) { Split-Path -Leaf (Split-Path -Parent (Get-CimInstance Win32_Process -Filter "ProcessId=$procId").ExecutablePath) }

# 실행기를 띄우고, 이 호출 전에는 없던 창만 돌려준다.
function Open-Window($title, [string[]]$launchArgs) {
  $known = @(Get-Process MdPad -ErrorAction SilentlyContinue | ForEach-Object Id)
  if ($launchArgs) { Start-Process "$root\MdPad.exe" -ArgumentList $launchArgs } else { Start-Process "$root\MdPad.exe" }
  $deadline = (Get-Date).AddSeconds(15)
  while ((Get-Date) -lt $deadline) {
    $p = Get-Process MdPad -ErrorAction SilentlyContinue | Where-Object { $_.Id -notin $known -and $_.MainWindowTitle -eq $title } | Select-Object -First 1
    if ($p) { $opened.Add($p); return $p }
    Start-Sleep -Milliseconds 300
  }
}

try {
  # 1. 설치하면 새 버전이 추가되고, 실행기 exe 하나와 앱 ID가 든 시작 메뉴 바로가기가 생긴다.
  $before = @(Get-Versions)
  $r = Run-Install
  $v1 = @(Get-Versions)[-1]
  Check 'install adds a version' ($before -notcontains $v1) $r
  Check 'launcher is one exe' ((Test-Path "$root\MdPad.exe") -and -not (Test-Path "$root\MdPad.dll")) ''
  $lnkDir = [Environment]::GetFolderPath('Programs')
  $target = (New-Object -ComObject WScript.Shell).CreateShortcut((Join-Path $lnkDir 'MdPad.lnk')).TargetPath
  Check 'shortcut points to launcher' ($target -eq "$root\MdPad.exe") $target
  $aumid = (New-Object -ComObject Shell.Application).NameSpace($lnkDir).ParseName('MdPad.lnk').ExtendedProperty('System.AppUserModel.ID')
  Check 'shortcut app ID' ($aumid -eq 'GutMutCode.MdPad') $aumid

  # 2. 실행기는 최신 버전에 문서 경로를 넘겨 연다.
  $w1 = Open-Window '첫 글.md - MdPad' @("`"$doc`"")
  Check 'launcher opens document' ($null -ne $w1) ''
  Check 'window runs newest (v1)' ((Get-VersionOf $w1.Id) -eq $v1) "$(Get-VersionOf $w1.Id) expected $v1"

  # 3. 창을 열어 둔 채 설치할 수 있고, 다음 실행부터 새 버전이 열린다.
  $r = Run-Install
  $v2 = @(Get-Versions)[-1]
  Check 'install while window open' ($v2 -ne $v1) $r
  Check 'open window untouched' ((-not $w1.HasExited) -and (Get-VersionOf $w1.Id) -eq $v1) ''
  $w2 = Open-Window '제목 없음 - MdPad'
  Check 'next launch runs v2' ($null -ne $w2 -and (Get-VersionOf $w2.Id) -eq $v2) $(if ($w2) { "$(Get-VersionOf $w2.Id) expected $v2" })

  # 4. 두 번 더 설치하면 v1은 최근 3개 밖으로 밀리지만, 창이 쓰고 있어서 남는다.
  $null = Run-Install
  $null = Run-Install
  $vs = @(Get-Versions)
  Check 'in-use old version kept' ($vs -contains $v1 -and $vs.Count -eq 4) ($vs -join ', ')
  Check 'in-use version still has exe' (Test-Path (Join-Path $versions "$v1\MdPad.exe")) ''

  # 5. 창을 닫고 다시 설치하면 최근 3개만 남는다.
  $null = $w1.CloseMainWindow(); $null = $w2.CloseMainWindow()
  Check 'windows closed' ($w1.WaitForExit(5000) -and $w2.WaitForExit(5000)) ''
  $null = Run-Install
  $vs = @(Get-Versions)
  Check 'pruned to newest 3' ($vs.Count -eq 3 -and $vs -notcontains $v1 -and $vs -notcontains $v2) ($vs -join ', ')
}
catch { $results.Add("ERROR  $($_.Exception.Message)  line $($_.InvocationInfo.ScriptLineNumber)") }
finally {
  foreach ($p in $opened) { if (-not $p.HasExited) { Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue } }
}
$results
if ($results -match '^(FAIL|ERROR)') { exit 1 }
