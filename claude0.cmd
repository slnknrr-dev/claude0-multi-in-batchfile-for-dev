@echo off
rem ==========================================================================
rem  claude0.cmd - runs several Claude desktop instances side by side,
rem  each with its own profile (login and data).
rem  https://github.com/slnknrr-dev/claude0-multi-in-batchfile-for-dev
rem  MIT License, (c) 2026 Yury Slinkin
rem
rem  The behaviour depends on the file name:
rem    claude<n>.cmd  first free profile slot, scanning upward from <n>
rem    claude.cmd     default Claude profile, no slot search
rem
rem  A slot is busy while a running Claude.exe has its directory in the
rem  command line. Slot <n> lives in
rem    %CLAUDE_DATA_ROOT%\direct_<first 13 hex digits of sha256(n)>
rem  Claude.exe is started with --user-data-dir=<slot dir>; all arguments
rem  are passed to it. --user-data-dir=<key> takes the path from a .env key.
rem
rem  Settings (KEY=VALUE, # comments), later files win:
rem    claude.env, <name>.env next to this file, then in the current dir
rem
rem    CLAUDE_DATA_ROOT    slot root     (default %LocalAppData%\Claude-Data)
rem    CLAUDE_PROFILE_<n>  own directory for slot <n>
rem    CLAUDE_WINGET_ID    winget id     (default Anthropic.Claude)
rem
rem  If Claude is not installed, it is installed with winget.
rem  The PowerShell part at the end of this file is written to %TEMP% and run.
rem ==========================================================================
setlocal

set "SELF=%~n0"
set "NUM=%SELF:claude=%"

rem keys file for .env alias validation (fresh each run)
set "MV_KEYFILE=%TEMP%\_mv_keys.txt"
if exist "%MV_KEYFILE%" del "%MV_KEYFILE%" >nul 2>&1

rem load .env with inheritance:
rem base claude.env (shared) + per-name <self>.env (override); cwd wins over bat-dir
call :loadenv "%~dp0claude.env"
if /i not "%SELF%"=="claude" call :loadenv "%~dp0%SELF%.env"
call :loadenv "%CD%\claude.env"
if /i not "%SELF%"=="claude" call :loadenv "%CD%\%SELF%.env"

rem extract embedded ps1
set "PSL=%TEMP%\claude-launch.ps1"
set "SKIP="
for /f "delims=:" %%N in ('findstr /b /n /c:":::PSBEGIN:::" "%~f0"') do set "SKIP=%%N"
> "%PSL%" (
    for /f "skip=%SKIP% tokens=1* delims=:" %%a in ('findstr /n "^" "%~f0"') do echo(%%b
)

set "MV_PASSARGS=%*"
powershell -NoProfile -ExecutionPolicy Bypass -File "%PSL%" -Num "%NUM%"
exit /b %errorlevel%

:loadenv
if not exist "%~1" exit /b
for /f "usebackq eol=# tokens=1,* delims==" %%k in ("%~1") do (
    set "%%k=%%l"
    >>"%MV_KEYFILE%" echo %%k
)
exit /b

:::PSBEGIN:::
param([string]$Num = '')
$ErrorActionPreference = 'Stop'

$passArgs = $env:MV_PASSARGS
$envKeys  = @()
if ($env:MV_KEYFILE -and (Test-Path $env:MV_KEYFILE)) {
    $envKeys = Get-Content $env:MV_KEYFILE | ForEach-Object { $_.Trim().ToLower() } | Where-Object { $_ }
}

function Resolve-Exe {
    $p = @(Get-AppxPackage *Claude*)[0]
    if (-not $p) { return $null }
    $a = @((Get-AppxPackageManifest $p).Package.Applications.Application)[0]
    Join-Path $p.InstallLocation $a.Executable
}

# detached launch via `cmd /c start` so Claude is not a child of this console
function Launch([string]$exe, [string[]]$a) {
    $line = ''
    foreach ($x in $a) {
        if ($x -match '\s') { $line += ' "' + $x + '"' } else { $line += ' ' + $x }
    }
    Start-Process -FilePath $env:ComSpec -ArgumentList "/c start `"`" `"$exe`"$line" -WindowStyle Hidden
}

$exe = Resolve-Exe
if (-not $exe) {
    $wid = if ($env:CLAUDE_WINGET_ID) { $env:CLAUDE_WINGET_ID } else { 'Anthropic.Claude' }
    Write-Host "Claude not installed - installing via winget $wid ..."
    winget install --id $wid -e --silent --accept-package-agreements --accept-source-agreements
    $exe = Resolve-Exe
}
if (-not $exe) { Write-Host 'Could not find or install Claude.'; exit 1 }

$dataRoot = if ($env:CLAUDE_DATA_ROOT) { $env:CLAUDE_DATA_ROOT } else { Join-Path $env:LOCALAPPDATA 'Claude-Data' }

function Hash13([string]$s) {
    $h = (New-Object System.Security.Cryptography.SHA256Managed).ComputeHash([System.Text.Encoding]::UTF8.GetBytes($s))
    ((([System.BitConverter]::ToString($h)) -replace '-','').Substring(0,13)).ToLower()
}
function Slot-Dir([string]$i) {
    $ov = [Environment]::GetEnvironmentVariable("CLAUDE_PROFILE_$i")
    if ($ov) { return $ov }
    Join-Path $dataRoot ("direct_" + (Hash13 $i))
}
function Is-Active([string]$dir) {
    $d = $dir.ToLower()
    foreach ($pr in Get-CimInstance Win32_Process) {
        if ($pr.Name -eq 'Claude.exe' -and $pr.CommandLine -and $pr.CommandLine.ToLower().Contains($d)) { return $true }
    }
    $false
}

$argList = @()
if ($passArgs) {
    foreach ($m in [regex]::Matches($passArgs, '[^\s"]+|"[^"]*"')) { $argList += $m.Value }
}

# explicit --user-data-dir -> alias resolve, launch as-is
$udd = $argList | Where-Object { $_ -like '--user-data-dir=*' } | Select-Object -First 1
if ($udd) {
    $val = $udd.Substring('--user-data-dir='.Length).Trim('"')
    if ($envKeys -contains $val.ToLower()) {
        $real = [Environment]::GetEnvironmentVariable($val)
        if ($real) { $argList = $argList | ForEach-Object { if ($_ -eq $udd) { '--user-data-dir=' + $real } else { $_ } } }
    }
    Launch $exe $argList
    exit 0
}

# no suffix -> plain launch (default profile)
if ([string]::IsNullOrEmpty($Num)) {
    Launch $exe $argList
    exit 0
}

# scan from Num upward for first inactive profile
$i = [int]$Num
while ($true) {
    $dir = Slot-Dir "$i"
    if (-not (Is-Active $dir)) {
        if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
        $final = @('--user-data-dir=' + $dir) + $argList
        Launch $exe $final
        Write-Host "Launched slot $i -> $dir"
        exit 0
    }
    $i++
    if ($i -gt 999) { Write-Host 'No free slot (scanned to 999).'; exit 1 }
}