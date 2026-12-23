# MdPad를 빌드해 %LOCALAPPDATA%\Programs\MdPad\versions\ 에 새 버전으로 추가한다.
# 열려 있는 창은 쓰던 버전 그대로 두고, 다음에 여는 창부터 새 버전이 열린다.
# 사용법: pwsh -File install.ps1
$ErrorActionPreference = 'Stop'

$root = Join-Path $env:LOCALAPPDATA 'Programs\MdPad'
$versions = Join-Path $root 'versions'
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$staging = Join-Path $versions ".staging-$stamp"

# 1. 새 버전. 다 만든 뒤에 폴더 이름을 바꿔서, 실행기가 덜 복사된 버전을 고르지 않게 한다.
dotnet publish (Join-Path $PSScriptRoot 'MdPad.csproj') -c Release -o $staging --nologo
if ($LASTEXITCODE -ne 0) {
    Remove-Item $staging -Recurse -Force -ErrorAction SilentlyContinue
    throw '빌드에 실패했습니다. 설치된 버전은 그대로입니다.'
}
Rename-Item $staging $stamp

# 2. 실행기와 시작 메뉴 바로가기. 시작 메뉴·작업 표시줄·.md 연결은 모두 이 실행기를 가리킨다.
dotnet publish (Join-Path $PSScriptRoot 'launcher\MdPad.Launcher.csproj') -c Release -o $root --nologo
if ($LASTEXITCODE -ne 0) { throw '실행기 빌드에 실패했습니다.' }
Start-Process (Join-Path $root 'MdPad.exe') -ArgumentList '--register' -Wait

# 3. 로컬 MCP 서버(MdPad.Mcp)와 Antigravity 플러그인 번들 설치.
#    Antigravity가 기존 MdPad.Mcp.exe를 띄워 두고 있어도 덮어쓰기 충돌이 나지 않도록 버전별 폴더에 배포한다.
$mcpVersions = Join-Path $root 'mcp-versions'
$mcpStaging = Join-Path $mcpVersions ".staging-$stamp"
dotnet publish (Join-Path $PSScriptRoot 'mcp\MdPad.Mcp.csproj') -c Release -o $mcpStaging --nologo
if ($LASTEXITCODE -ne 0) {
    Remove-Item $mcpStaging -Recurse -Force -ErrorAction SilentlyContinue
    throw 'MCP 서버 빌드에 실패했습니다.'
}
Rename-Item $mcpStaging $stamp
$mcpDir = Join-Path $mcpVersions $stamp

$pluginSrc = Join-Path $PSScriptRoot 'plugin'
$pluginDst = Join-Path $env:USERPROFILE '.gemini\config\plugins\mdpad'
if (Test-Path $pluginSrc) {
    New-Item -ItemType Directory -Force -Path $pluginDst | Out-Null
    Copy-Item -Path (Join-Path $pluginSrc '*') -Destination $pluginDst -Recurse -Force
    $mcpExe = Join-Path $mcpDir 'MdPad.Mcp.exe'
    $mcpConfig = @{
        mcpServers = @{
            mcp = @{
                command = $mcpExe
            }
        }
    } | ConvertTo-Json -Depth 4
    [System.IO.File]::WriteAllText((Join-Path $pluginDst 'mcp_config.json'), $mcpConfig + "`n", [System.Text.UTF8Encoding]::new($false))
}

# Claude Code에 이미 등록한 MCP 서버의 경로도 새 버전으로 바꾼다. 등록한 적이 없으면 두고, 설정의 다른 글은 건드리지 않는다.
# 바꾸지 못해도 설치는 끝낸다. 이전 버전이 아직 남아 있어 연결은 끊기지 않는다.
$claudeConfig = Join-Path $env:USERPROFILE '.claude.json'
if (Test-Path $claudeConfig) {
    $claudeNew = "$claudeConfig.mdpad-$stamp"
    try {
        $utf8 = [System.Text.UTF8Encoding]::new($false, $true)
        $before = [System.IO.File]::ReadAllText($claudeConfig, $utf8)
        $prefix = [regex]::Escape($mcpVersions.Replace('\', '\\') + '\\')
        $pattern = '(?<="command"\s*:\s*"' + $prefix + ')[^"\\]+(?=\\\\MdPad\.Mcp\.exe")'
        $after = [regex]::Replace($before, $pattern, $stamp, 'IgnoreCase')
        if ($after -cne $before) {
            [System.IO.File]::WriteAllText($claudeNew, $after, $utf8)
            [System.IO.File]::Replace($claudeNew, $claudeConfig, [NullString]::Value)
            Write-Host 'Claude Code의 MdPad MCP 경로를 새 버전으로 바꿨습니다. 새 세션부터 적용됩니다.'
        }
    }
    catch {
        Remove-Item $claudeNew -Force -ErrorAction SilentlyContinue
        Write-Warning "Claude Code의 MdPad MCP 경로를 바꾸지 못했습니다: $($_.Exception.Message)"
    }
}

# 4. 최근 3개 버전만 남긴다. 실행 중인 exe는 지울 수 없으므로,
#    exe가 지워지는(= 그 버전으로 열린 프로세스가 없는) 폴더만 통째로 지운다.
foreach ($pair in @(@($versions, 'MdPad.exe'), @($mcpVersions, 'MdPad.Mcp.exe'))) {
    $dirRoot = $pair[0]
    $exeName = $pair[1]
    if (-not (Test-Path $dirRoot)) { continue }
    Get-ChildItem $dirRoot -Directory -Filter '.staging-*' | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
    Get-ChildItem $dirRoot -Directory |
        Where-Object { $_.Name -notlike '.*' } |
        Sort-Object Name -Descending |
        Select-Object -Skip 3 |
        ForEach-Object {
            $exe = Join-Path $_.FullName $exeName
            try { if (Test-Path $exe) { Remove-Item $exe -ErrorAction Stop } } catch { return }
            Remove-Item $_.FullName -Recurse -Force -ErrorAction SilentlyContinue
        }
}

Write-Host "MdPad $stamp 설치 완료(MCP 서버 및 Antigravity 플러그인 포함). 다음에 여는 창부터 이 버전이 열립니다."
