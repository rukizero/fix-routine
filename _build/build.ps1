# Build + deploy: fix.ps1 (source) -> <Out>\fix.ps1, fix.bat, fix.exe
# Run: powershell -ExecutionPolicy Bypass -File build.ps1 [-Out E:\fix_DOL]
param([string]$Out = 'E:\fix_DOL')
$ErrorActionPreference = 'Stop'
$build = $PSScriptRoot
$root  = Split-Path $build -Parent
$src   = Join-Path $root 'fix.ps1'

$body = [IO.File]::ReadAllText($src)
if ($body -match '[^\x00-\x7F]') { throw 'fix.ps1 must be ASCII only (piped to powershell stdin by fix.exe)' }
$err = $null
[void][System.Management.Automation.Language.Parser]::ParseFile($src, [ref]$null, [ref]$err)
if ($err.Count) { throw "fix.ps1 parse errors: $($err | ForEach-Object Message)" }

New-Item -ItemType Directory -Force -Path $Out | Out-Null

# fix.ps1 copy
Copy-Item -LiteralPath $src -Destination (Join-Path $Out 'fix.ps1') -Force

# fix.bat with CRLF line endings (cmd misreads LF-only files)
$bat = [IO.File]::ReadAllText((Join-Path $build 'fix.bat.template')) -replace "`r`n", "`n" -replace "`n", "`r`n"
[IO.File]::WriteAllText((Join-Path $Out 'fix.bat'), $bat, (New-Object Text.ASCIIEncoding))

# self-update URL (raw GitHub link to fix.ps1), from _build\update_url.txt
$urlFile = Join-Path $build 'update_url.txt'
$url = if (Test-Path $urlFile) { (Get-Content $urlFile -TotalCount 1).Trim() } else { '' }
$cfg = Join-Path $env:TEMP 'fix_routine_config.cs'
[IO.File]::WriteAllText($cfg, "static class FixConfig { public const string UpdateUrl = `"$url`"; }`r`n")

# fix.exe with fix.ps1 embedded
$csc = 'C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe'
& $csc /nologo /target:exe /platform:anycpu /optimize+ `
    "/out:$(Join-Path $Out 'fix.exe')" `
    "/win32manifest:$(Join-Path $build 'app.manifest')" `
    "/resource:$src,fix.ps1" `
    (Join-Path $build 'FixLauncher.cs') $cfg
if ($LASTEXITCODE -ne 0) { throw "csc failed ($LASTEXITCODE)" }
Remove-Item $cfg -Force
Write-Host "Built to $Out : fix.ps1, fix.bat, fix.exe (update url: $(if ($url) { $url } else { 'none' }))" -ForegroundColor Green
