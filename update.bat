@echo off
setlocal
set "GH_UPDATE_FILE=%~f0"
set "GH_UPDATE_QUIET=%~1"
(
  powershell.exe -NoLogo -NoProfile -Command "$s=[IO.File]::ReadAllText($env:GH_UPDATE_FILE); & ([ScriptBlock]::Create(($s -split '(?m)^# POWERSHELL START\r?\n',2)[1])); exit $LASTEXITCODE"
  if errorlevel 1 (
    if /i not "%GH_UPDATE_QUIET%"=="/quiet" pause
    exit /b 1
  )
  if /i not "%GH_UPDATE_QUIET%"=="/quiet" pause
  exit /b 0
)
# POWERSHELL START
$ErrorActionPreference = 'Stop'
function Get-ContentHash([string]$path) {
    $sha = [Security.Cryptography.SHA256]::Create()
    try {
        $stream = [IO.File]::OpenRead($path)
        try { return [Convert]::ToBase64String($sha.ComputeHash($stream)) }
        finally { $stream.Dispose() }
    } finally { $sha.Dispose() }
}

$root = Split-Path -LiteralPath $env:GH_UPDATE_FILE
$url = 'https://codeload.github.com/cielthephantom2/gameheopo/zip/refs/heads/main?update=' + [DateTime]::UtcNow.Ticks
$mutex = New-Object Threading.Mutex($false, 'Local\gameheopo_update')
try { $locked = $mutex.WaitOne(0) } catch [Threading.AbandonedMutexException] { $locked = $true }
if (!$locked) { Write-Host 'Mot ban cap nhat khac dang chay.'; exit 1 }

$work = Join-Path $root ('.gh-update-' + [guid]::NewGuid().ToString('N'))
$changes = New-Object System.Collections.Stack
$keepBackup = $false
$result = 0
try {
    $running = Get-Process -Name GameHelper,Launcher -ErrorAction SilentlyContinue |
        Where-Object { $_.Path -and (Split-Path -Parent $_.Path) -eq $root }
    if ($running) { throw 'Hay dong GameHelper va Launcher truoc khi cap nhat.' }

    [void][IO.Directory]::CreateDirectory($work)
    $zip = Join-Path $work 'main.zip'
    Write-Host 'Dang tai gameheopo/main tu GitHub...'
    curl.exe --fail --location --silent --show-error --retry 2 --connect-timeout 20 --max-time 180 --output $zip $url
    if ($LASTEXITCODE -ne 0) { throw 'Khong tai duoc goi cap nhat tu GitHub.' }
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    [IO.Compression.ZipFile]::ExtractToDirectory($zip, $work)
    $source = Join-Path $work 'gameheopo-main'
    if (!(Test-Path -LiteralPath (Join-Path $source 'GameHelper.exe') -PathType Leaf)) {
        throw 'Goi tai ve thieu GameHelper.exe.'
    }

    $protected = @(
        '^(?:\.git(?:/|$)|\.gitignore$|configs/|imgui\.ini$|tempFileLocations\.dat$)'
        '^Plugins/(?:TMCore/|[^/]+/configs?/)'
        '^Plugins/(?:Radar/(?:important|boss_arena|stairs)_tgt_files\.txt|PreloadAlert/preloads\.txt)$'
        '^Plugins/(?:LootValue/price_cache\.json|PlayerBuffBar/icon_download\.log|RunecraftHelper/expedition_planner_log\.txt)$'
    ) -join '|'

    foreach ($file in Get-ChildItem -LiteralPath $source -Recurse -File -Force) {
        $relative = $file.FullName.Substring($source.Length + 1).Replace('\','/')
        if ($relative -match $protected) { continue }
        $target = Join-Path $root $relative
        $backup = $null
        if ([IO.File]::Exists($target)) {
            if ($file.Length -eq (Get-Item -LiteralPath $target).Length -and
                (Get-ContentHash $target) -ceq (Get-ContentHash $file.FullName)) { continue }
            $backup = Join-Path $work ('backup-' + $changes.Count)
            [IO.File]::Replace($file.FullName, $target, $backup)
        } else {
            [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($target))
            [IO.File]::Move($file.FullName, $target)
        }
        $changes.Push(@{ Target = $target; Backup = $backup })
    }
    Write-Host ("Da cap nhat {0} tep." -f $changes.Count)
} catch {
    $result = 1
    Write-Host ("Cap nhat that bai: " + $_.Exception.Message)
    while ($changes.Count) {
        $change = $changes.Pop()
        try {
            if ($change.Backup) { [IO.File]::Replace($change.Backup, $change.Target, [NullString]::Value) }
            else { [IO.File]::Delete($change.Target) }
        } catch {
            $keepBackup = $true
            Write-Host ("Khong the khoi phuc " + $change.Target + ". Ban sao luu: " + $work)
        }
    }
} finally {
    if (!$keepBackup -and [IO.Directory]::Exists($work)) {
        try { [IO.Directory]::Delete($work, $true) } catch { Write-Host ("Thu muc tam: " + $work) }
    }
    $mutex.ReleaseMutex()
    $mutex.Dispose()
}
exit $result
