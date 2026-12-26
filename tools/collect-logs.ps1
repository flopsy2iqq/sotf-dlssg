<#
.SYNOPSIS
  Collects the sotf-dlssg logs and a system report into one zip for a bug report.

.DESCRIPTION
  Read-only: nothing in the game folder or on the system is changed, and nothing
  is sent anywhere. It writes sotf-dlssg-logs-<yyyyMMdd-HHmmss>.zip to the desktop
  (or into -OutDir) and prints its path. The zip holds:
    sotf-dlssg\...          the bridge's and Streamline's logs, sotf-dlssg.ini and
                            the record of the install
    dlssg_sm86\...          the newest logs of dlssg_for_sm86, when it is installed
    mfg-unlocker\...        MFG-Unlocker's settings and logs, when it ran
    game-files.txt          names, sizes and versions of the files next to the exe
                            and in <game>\sotf-dlssg
    player-log.txt,         the graphics lines of the game's Player.log and
    player-prev-log.txt     Player-prev.log, and nothing else of them
    graphics-settings.txt   the graphics and display settings of the game, and
                            nothing else of its settings file
    crash-events.txt        what Windows recorded about crashes of the game in the
                            last 7 days: the module, the code and the offset
    system.txt              Windows, CPU, GPUs, drivers and monitors
    collect-logs.txt        what was found and what was missing

  Privacy: Player.log and the settings file also hold server names, Steam IDs,
  chat and folder names. Only lines with a known graphics format are copied from
  them, never the files. In every text the zip gets, the Windows user name in
  paths, the computer's name, Steam IDs, network addresses and e-mail addresses
  are replaced (Protect-Text in dev-common.ps1).

.PARAMETER GameDir
  The game folder. Default, and when this is not the game's folder: found through
  Steam.

.PARAMETER SteamPath
  Search only this Steam folder for the game (for tests).

.PARAMETER OutDir
  Where the zip goes. Default: the desktop.

.PARAMETER SettingsDir
  The folder with Player.log and SonsGameSettings.cfg. Default:
  %USERPROFILE%\AppData\LocalLow\Endnight\SonsOfTheForest.

.PARAMETER SkipSysinfo
  Without system.txt (it takes up to a minute).

.EXAMPLE
  powershell -NoProfile -ExecutionPolicy Bypass -File .\collect-logs.ps1
#>
param(
    [string]$GameDir,
    [string]$SteamPath,
    [string]$OutDir,
    [string]$SettingsDir,
    [switch]$SkipSysinfo,
    [switch]$NoPause
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2.0
. (Join-Path $PSScriptRoot 'dev-common.ps1')

$MaxSpoofLogs = 20
$MaxPlayerLines = 4000
$notes = New-Object System.Collections.Generic.List[string]
function Note([string]$Line) {
    $Line = Protect-Text $Line
    $notes.Add($Line)
    Write-Host "  $Line"
}

# The text of a file, even while another process has it open for writing.
function Read-SharedText([string]$Path) {
    $stream = [System.IO.File]::Open($Path, 'Open', 'Read', 'ReadWrite, Delete')
    try {
        $reader = New-Object System.IO.StreamReader($stream, [System.Text.Encoding]::UTF8)
        try { return $reader.ReadToEnd() } finally { $reader.Dispose() }
    } finally {
        $stream.Dispose()
    }
}

function Write-Staged([string]$Rel, [string]$Text) {
    $path = Join-Path $staging $Rel
    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $path) | Out-Null
    [System.IO.File]::WriteAllText($path, (Protect-Text $Text), $script:Utf8NoBom)
}

# A text file into the zip, without personal data.
function Add-TextFile([string]$Source, [string]$Rel) {
    if (-not (Test-Path -LiteralPath $Source -PathType Leaf)) { Note "missing: $Source"; return }
    try {
        Write-Staged $Rel (Read-SharedText $Source)
        Note "collected $Rel"
    } catch {
        Note "could not read $($Source): $($_.Exception.Message)"
    }
}

function Get-FileLine([System.IO.FileInfo]$File, [bool]$Hash) {
    $line = '{0,-36} {1,12} {2:yyyy-MM-dd HH:mm}' -f $File.Name, $File.Length, $File.LastWriteTime
    if ($File.Extension -match '^\.(dll|exe)$') { $line += "  [$($File.VersionInfo.ProductName) $($File.VersionInfo.FileVersion)]" }
    if ($Hash) { try { $line += "  SHA-256 $(Get-Sha256OfFile $File.FullName)" } catch { } }
    return $line
}

# Each section has its own try: one that fails is noted, and the zip still comes.
function Invoke-Section([string]$Name, [scriptblock]$Body) {
    try {
        & $Body
    } catch {
        $info = $_.InvocationInfo
        Note "FAILED: ${Name}: $($_.Exception.Message) ($(if ($info -and $info.ScriptName) { "$(Split-Path -Leaf $info.ScriptName):$($info.ScriptLineNumber)" }))"
    }
}

# The graphics lines of Player.log, a long run of the same line once.
function Add-PlayerLog([string]$Name, [string]$Rel) {
    $path = [IO.Path]::Combine($SettingsDir, $Name)
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { Note "missing: $path"; return }
    $kept = New-Object System.Collections.Generic.List[string]
    $last = ''
    foreach ($line in ((Read-SharedText $path) -split "`r?`n")) {
        $text = Select-PlayerLogText $line
        if (-not $text -or $text -eq $last) { continue }
        $last = $text
        $kept.Add($text)
        if ($kept.Count -ge $MaxPlayerLines) { $kept.Add('(more lines left out)'); break }
    }
    Write-Staged $Rel ($kept.ToArray() -join "`r`n")
    Note "wrote $Rel ($($kept.Count) graphics lines of $Name; the rest of it is not in the zip)"
}

# Of a Windows Error Reporting event only the parts with a known format: the
# messages also hold the paths of dump and report files.
function Get-CrashEventText($Event) {
    $lines = @("=== $($Event.TimeCreated.ToString('yyyy-MM-dd HH:mm:ss')) event $($Event.Id) $($Event.ProviderName)")
    $values = @($Event.Properties | ForEach-Object { "$($_.Value)" } |
            Where-Object { $_ -match '^(?:[\w.-]{1,60}\.(?:exe|dll)|\d+(?:\.\d+){1,3}|(?:0x)?[0-9a-fA-F]{8,16}|APPCRASH|BEX64|AppHangB1|LiveKernelEvent)$' })
    return ($lines + ('  ' + ($values -join '  ')))
}

$code = 0
$staging = $null
try {
    if (-not $OutDir) {
        $OutDir = [Environment]::GetFolderPath('Desktop')
        if (-not $OutDir -or -not (Test-DirWritable $OutDir)) { $OutDir = $PSScriptRoot }
    }
    $OutDir = [System.IO.Path]::GetFullPath($ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutDir)).TrimEnd('\')
    $staging = Join-Path $OutDir "sotf-dlssg-logs-$(Get-Date -Format 'yyyyMMdd-HHmmss')"
    $zip = "$staging.zip"
    New-Item -ItemType Directory -Path $staging | Out-Null
    Write-Host "collect-logs: collecting into $zip"
    Note "collect-logs.ps1, $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss zzz')"
    if (-not $SettingsDir) { $SettingsDir = [IO.Path]::Combine($env:USERPROFILE, 'AppData\LocalLow\Endnight\SonsOfTheForest') }

    $game = $null
    try { $game = Resolve-GameDir $GameDir $SteamPath } catch { Note "game folder not found: $($_.Exception.Message)" }
    if (-not $game -and $GameDir) {
        # The launcher for the game folder was started from the unpacked package.
        try {
            $game = Resolve-GameDir '' $SteamPath
            Note 'using the game folder found through Steam instead'
        } catch { Note "game folder not found: $($_.Exception.Message)" }
    }
    if ($game) {
        Note "game folder: $game"
        $data = Join-Path $game $script:SfgDataDirName
        Invoke-Section 'sotf-dlssg' {
            $logs = Join-Path $data 'logs'
            if (Test-Path -LiteralPath $logs -PathType Container) {
                foreach ($f in @(Get-ChildItem -LiteralPath $logs -Recurse -File | Where-Object { $_.Extension -match '^\.(log|txt|json|jsonl)$' })) {
                    Add-TextFile $f.FullName "sotf-dlssg\logs\$($f.FullName.Substring($logs.Length + 1))"
                }
            } else {
                Note "missing: $logs (the game has not run with sotf-dlssg yet)"
            }
            Add-TextFile (Join-Path $data $script:SfgConfigName) "sotf-dlssg\$($script:SfgConfigName)"
            Add-TextFile (Join-Path $game $script:SfgManifestRel) 'sotf-dlssg\install\manifest.json'
        }
        Invoke-Section 'game-files.txt' {
            $listing = @("game folder $game", "RedLoader: $(if (Test-RedLoader $game) { 'installed' } else { 'not found' })", '')
            foreach ($f in @(Get-ChildItem -LiteralPath $game -File -Force | Sort-Object Name)) {
                $listing += Get-FileLine $f ($f.Extension -ieq '.dll' -and $f.Length -lt 60MB)
            }
            $own = @("$($script:SfgDataDirName)\$($script:SfgSlDirName)", $script:SfgMfgRelDir, $script:SfgSpoofRelDir | Where-Object { $_ })
            foreach ($sub in $own) {
                $listing += @('', "$sub\")
                $dir = Join-Path $game $sub
                if (-not (Test-Path -LiteralPath $dir -PathType Container)) { $listing += '(not there)'; continue }
                foreach ($f in @(Get-ChildItem -LiteralPath $dir -File -Force | Sort-Object Name)) { $listing += Get-FileLine $f $true }
            }
            Write-Staged 'game-files.txt' ($listing -join "`r`n")
            Note 'wrote game-files.txt'
        }
        Invoke-Section 'dlssg_for_sm86 logs' {
            # Next to the exe, or next to its own version.dll.
            $dirs = @($game, (Join-Path $game $script:SfgSpoofRelDir) | Select-Object -Unique | ForEach-Object { Join-Path $_ "$($script:SfgSpoofDataDirName)\logs" })
            $logs = @($dirs | Where-Object { Test-Path -LiteralPath $_ -PathType Container } |
                    ForEach-Object { Get-ChildItem -LiteralPath $_ -File -Filter '*.jsonl' } | Sort-Object LastWriteTime -Descending)
            foreach ($f in @($logs | Select-Object -First $MaxSpoofLogs)) { Add-TextFile $f.FullName "dlssg_sm86\$($f.Name)" }
            if ($logs.Count -eq 0) { Note 'no logs of dlssg_for_sm86 (it is for RTX 20 and RTX 30 only)' }
        }
        Invoke-Section 'MFG-Unlocker files' {
            $mfg = @(Get-MfgOwnFiles $game | Where-Object { Test-Path -LiteralPath $_ -PathType Leaf })
            foreach ($f in $mfg) { Add-TextFile $f "mfg-unlocker\$(Split-Path -Leaf $f)" }
            if ($mfg.Count -eq 0) { Note 'no files of MFG-Unlocker (it is for RTX 40 only)' }
        }
    }

    Invoke-Section 'Player.log' {
        Add-PlayerLog 'Player.log' 'player-log.txt'
        Add-PlayerLog 'Player-prev.log' 'player-prev-log.txt'
    }
    Invoke-Section 'graphics settings' {
        $cfg = [IO.Path]::Combine($SettingsDir, 'SonsGameSettings.cfg')
        if (Test-Path -LiteralPath $cfg -PathType Leaf) {
            $settings = @(Get-GraphicsSettings (Read-SharedText $cfg))
            Write-Staged 'graphics-settings.txt' ($settings -join "`r`n")
            Note "wrote graphics-settings.txt ($($settings.Count) settings; the rest of the file is not in the zip)"
        } else {
            Note "missing: $cfg"
        }
    }
    Invoke-Section 'crash-events.txt' {
        $events = @()
        try {
            $events = @(Get-WinEvent -FilterHashtable @{ LogName = 'Application'; Id = @(1000, 1001, 1002); StartTime = (Get-Date).AddDays(-7) } -ErrorAction Stop |
                    Where-Object { $_.Message -and $_.Message.IndexOf($script:SfgGameExe, [System.StringComparison]::OrdinalIgnoreCase) -ge 0 })
        } catch { }
        $text = @($events | ForEach-Object { Get-CrashEventText $_ })
        if ($text.Count -eq 0) { $text = @("no crash of $($script:SfgGameExe) recorded by Windows in the last 7 days") }
        Write-Staged 'crash-events.txt' ($text -join "`r`n")
        Note "wrote crash-events.txt ($($events.Count) events)"
    }
    if ($SkipSysinfo) {
        Note 'system.txt skipped (-SkipSysinfo)'
    } else {
        Invoke-Section 'system.txt' {
            Write-Host 'collect-logs: reading the system information; this takes up to a minute'
            $report = Join-Path $staging 'system.txt'
            & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot 'collect-sysinfo.ps1') -OutFile $report | Out-Null
            if (Test-Path -LiteralPath $report -PathType Leaf) { Note 'wrote system.txt' } else { Note 'FAILED: no system.txt' }
        }
    }

    [System.IO.File]::WriteAllLines((Join-Path $staging 'collect-logs.txt'), [string[]]$notes.ToArray(), $script:Utf8NoBom)
    Add-Type -AssemblyName System.IO.Compression
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    [System.IO.Compression.ZipFile]::CreateFromDirectory($staging, $zip, [System.IO.Compression.CompressionLevel]::Optimal, $false)
    Write-Host ''
    Write-Host "collect-logs: done. Attach this file to your report: $zip"
} catch {
    $code = 1
    Write-Host "collect-logs: FAILED: $($_.Exception.Message)"
} finally {
    if ($staging -and (Test-Path -LiteralPath $staging)) { Remove-Item -LiteralPath $staging -Recurse -Force -ErrorAction SilentlyContinue }
}
Wait-BeforeClose $NoPause
exit $code
