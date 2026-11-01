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

# 3. 최근 3개 버전만 남긴다. 실행 중인 exe는 지울 수 없으므로,
#    MdPad.exe가 지워지는(= 그 버전으로 열린 창이 없는) 폴더만 통째로 지운다.
Get-ChildItem $versions -Directory -Filter '.staging-*' | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
Get-ChildItem $versions -Directory |
    Where-Object { $_.Name -notlike '.*' } |
    Sort-Object Name -Descending |
    Select-Object -Skip 3 |
    ForEach-Object {
        $exe = Join-Path $_.FullName 'MdPad.exe'
        try { if (Test-Path $exe) { Remove-Item $exe -ErrorAction Stop } } catch { return }
        Remove-Item $_.FullName -Recurse -Force -ErrorAction SilentlyContinue
    }

Write-Host "MdPad $stamp 설치 완료. 다음에 여는 창부터 이 버전이 열립니다."
