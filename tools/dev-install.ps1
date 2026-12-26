<#
.SYNOPSIS
  Installs the bridge and its files into a Sons Of The Forest folder.

.DESCRIPTION
  The part of the installer that changes the game folder: the package's
  install.ps1 finds the game, downloads and checks the third-party files, and
  then runs this script. A developer can run it directly on a local build.

  It
    - refuses while the game runs, a folder that is not the game's (or a
      dedicated server's), and a dxgi.dll of another program (ReShade, for
      example), which it never replaces;
    - requires the six Streamline DLLs, each signed by NVIDIA Corporation;
    - writes the record of the install, <game>\sotf-dlssg\install\manifest.json,
      before it changes anything else;
    - copies each file through a .new file, a hash check and a rename, in this
      order: Streamline (sotf-dlssg\sl), dlssg_for_sm86 and MFG-Unlocker (the
      folders named in dev-common.ps1), the uninstaller and the log collector
      (-Tools), the default settings, and last the bridge itself, dxgi.dll;
    - undoes everything when one step fails.

  Run again, it is an upgrade: files are replaced, and files that an earlier
  install put there and this one no longer has are removed. A file in
  <game>\sotf-dlssg that somebody changed since is replaced too, and a copy of
  it is kept in sotf-dlssg\install\backup. sotf-dlssg.ini is never changed, and
  a changed dlssg_sm86.ini stays as well.

  Outside <game>\sotf-dlssg it writes dxgi.dll and nothing else (and the two
  dlssg_for_sm86 files when dev-common.ps1 puts them next to the exe).

.PARAMETER GameDir
  The game folder (the one with SonsOfTheForest.exe). Default: found through
  Steam.

.PARAMETER Dll
  The bridge. Default: build\Release\sotf-dlssg.dll of this work tree.

.PARAMETER StreamlineDir
  The folder with the Streamline DLLs and their license files. Default:
  deps\streamline-2.14.1\bin\x64 of this work tree (tools\fetch-deps.ps1).

.PARAMETER SpoofInstall
  dlssg_for_sm86's files (version.dll, dlssg_sm86.ini), already checked.

.PARAMETER SpoofRemove
  Removes the dlssg_for_sm86 files that an earlier install put there.

.PARAMETER MfgInstall
  MFG-Unlocker's DLL, already checked.

.PARAMETER MfgRemove
  Removes the MFG-Unlocker that an earlier install put there.

.PARAMETER Tools
  The folder whose files go into <game>\sotf-dlssg: the package's
  files\sotf-dlssg (uninstall.bat, collect-logs.bat, the driver-profile helper
  and scripts\). Without it, tools an earlier install put there stay.

.PARAMETER DefaultConfig
  The settings file that a first install puts into <game>\sotf-dlssg. Default:
  package\sotf-dlssg.ini next to this script, or sotf-dlssg.ini in ..\files.

.EXAMPLE
  powershell -NoProfile -ExecutionPolicy Bypass -File tools\dev-install.ps1 -GameDir D:\test\game
#>
param(
    [string]$GameDir,
    [string]$Dll,
    [string]$StreamlineDir,
    [string[]]$SpoofInstall = @(),
    [switch]$SpoofRemove,
    [string]$MfgInstall,
    [switch]$MfgRemove,
    [string]$Tools,
    [string]$DefaultConfig
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2.0
. (Join-Path $PSScriptRoot 'dev-common.ps1')

function Say([string]$Message) { Write-Host "dev-install: $Message" }
function Step([string]$Message) { Write-Host "  $Message" }

# The Streamline files in $Dir: the six DLLs, which must carry NVIDIA's
# signature, and the license files next to them.
function Get-StreamlineSources([string]$Dir) {
    $problems = @()
    $files = @()
    foreach ($name in $script:SfgSlDlls) {
        $path = Join-Path $Dir $name
        if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { $problems += "$name is missing"; continue }
        $problem = Get-NvidiaSignatureProblem $path
        if ($problem) { $problems += "$name`: $problem" } else { $files += $path }
    }
    if ($problems.Count -gt 0) {
        Stop-Refused ("the Streamline files in $Dir cannot be installed: " + ($problems -join '; ') +
            '. Get them again with fetch-deps.ps1.')
    }
    return $files + @(Get-ChildItem -LiteralPath $Dir -File -Filter '*license*' | Sort-Object Name | ForEach-Object { $_.FullName })
}

# The tool files in $Dir with their path in the game folder. Refuses a folder
# with any other file, or without the uninstaller.
function Get-ToolSources([string]$Dir) {
    if (-not (Test-Path -LiteralPath $Dir -PathType Container)) { Stop-Refused "the tools folder $Dir was not found." }
    $root = Get-NormalizedPath (Resolve-Path -LiteralPath $Dir).ProviderPath
    foreach ($need in @('uninstall.bat', 'scripts\uninstall.ps1', 'scripts\dev-uninstall.ps1', 'scripts\dev-common.ps1')) {
        if (-not (Test-Path -LiteralPath (Join-Path $root $need) -PathType Leaf)) {
            Stop-Refused "the tools folder $root has no $need; the uninstaller in the game folder would not work."
        }
    }
    $sources = @()
    foreach ($f in @(Get-ChildItem -LiteralPath $root -File -Recurse -Force | Sort-Object FullName)) {
        $rel = "$($script:SfgDataDirName)\$($f.FullName.Substring($root.Length + 1))"
        if (-not (Test-ToolRelPath $rel)) { Stop-Refused "the tools folder $root holds $($f.FullName), which is not one of the tools." }
        $sources += [pscustomobject]@{ Source = $f.FullName; Rel = $rel }
    }
    return $sources
}

# How one file gets installed. $Recorded is the hash the last install recorded
# for the target ($null for none). Changed: the target is there and is neither
# that file nor the new one.
function New-FilePlan([string]$Source, [string]$Rel, [string]$Part, $Recorded) {
    $target = Join-Path $game $Rel
    $sourceHash = Get-Sha256OfFile $Source
    $targetHash = $null
    if (Test-Path -LiteralPath $target -PathType Leaf) { $targetHash = Get-Sha256OfFile $target }
    $old = $Recorded[$Rel.ToLowerInvariant()]
    return [pscustomobject]@{
        Source     = $Source
        Target     = $target
        Rel        = $Rel
        Part       = $Part
        SourceHash = $sourceHash
        TargetHash = $targetHash
        RecordHash = $sourceHash
        Changed    = [bool]($targetHash -and $targetHash -ne $sourceHash -and $targetHash -ne $old)
    }
}

function New-DirForInstall([string]$Dir) {
    if (Test-Path -LiteralPath $Dir) { return }
    New-DirForInstall (Split-Path -Parent $Dir)
    New-Item -ItemType Directory -Path $Dir | Out-Null
    $script:rollback += @{ Kind = 'dir'; Path = $Dir }
}

# Copies $Path into the backup folder for the rollback, and returns the copy.
function New-Backup([string]$Path, [string]$Hash) {
    New-DirForInstall $backupDir
    $backup = Join-Path $backupDir ('{0}.{1}' -f (Split-Path -Leaf $Path), $stamp)
    for ($i = 2; Test-Path -LiteralPath $backup; $i++) { $backup = Join-Path $backupDir ('{0}.{1}-{2}' -f (Split-Path -Leaf $Path), $stamp, $i) }
    Copy-Item -LiteralPath $Path -Destination $backup -Force
    if ((Get-Sha256OfFile $backup) -ne $Hash) { throw "hash check of the backup $backup failed" }
    $script:rollback += @{ Kind = 'restorefile'; Path = $Path; Backup = $backup }
    return $backup
}

# Copies one planned file through .new, a hash check and a rename.
function Install-PlannedFile($Plan) {
    if ($Plan.TargetHash -eq $Plan.SourceHash) {
        Step "$($Plan.Rel) is already this version"
        return
    }
    New-DirForInstall (Split-Path -Parent $Plan.Target)
    if ($Plan.TargetHash) {
        $backup = New-Backup $Plan.Target $Plan.TargetHash
        if ($Plan.Changed) {
            Step "note: $($Plan.Rel) was changed since the last install; a copy is kept as $backup"
        } else {
            $script:dropBackups += $backup
        }
    } else {
        $script:rollback += @{ Kind = 'file'; Path = $Plan.Target }
    }
    $script:tempFiles += "$($Plan.Target).new"
    [void](Copy-FileViaTemp $Plan.Source $Plan.Target)
    Step "copied $($Plan.Rel) (hash verified)"
}

$exitCode = 0
$rollback = @()
$dropBackups = @()
$tempFiles = @()
$game = $null
try {
    Assert-GameClosed
    $game = Resolve-GameDir $GameDir
    Step "game folder: $game"

    if (-not $Dll) { $Dll = Join-Path $PSScriptRoot "..\build\Release\$($script:SfgDllName)" }
    if (-not (Test-Path -LiteralPath $Dll -PathType Leaf)) {
        Stop-Refused "the bridge $Dll was not found. Build it first: cmake --build build --config Release --target sotf-dlssg"
    }
    $source = Get-NormalizedPath (Resolve-Path -LiteralPath $Dll).ProviderPath
    $dllProblems = @(Test-BridgeDll $source)
    if ($dllProblems.Count -gt 0) { Stop-Refused ("$source cannot be installed: " + ($dllProblems -join '; ')) }

    if (-not $StreamlineDir) { $StreamlineDir = Join-Path $PSScriptRoot '..\deps\streamline-2.14.1\bin\x64' }
    if (-not (Test-Path -LiteralPath $StreamlineDir -PathType Container)) {
        Stop-Refused "the Streamline folder $StreamlineDir was not found. Get it first with fetch-deps.ps1."
    }
    $slSources = @(Get-StreamlineSources (Get-NormalizedPath (Resolve-Path -LiteralPath $StreamlineDir).ProviderPath))
    Step "Streamline: $($script:SfgSlDlls.Count) DLLs signed by $($script:SfgSlSignerCn)"
    $toolSources = @()
    if ($Tools) { $toolSources = @(Get-ToolSources $Tools) }

    if (-not $DefaultConfig) { $DefaultConfig = Join-Path $PSScriptRoot "package\$($script:SfgConfigName)" }
    if (-not (Test-Path -LiteralPath $DefaultConfig -PathType Leaf)) { Stop-Refused "the default settings file $DefaultConfig was not found." }

    $foreign = Get-ForeignDxgiProblem $game
    if ($foreign) { Stop-Refused "$foreign. Nothing was changed." }

    $dataDir = Join-Path $game $script:SfgDataDirName
    $manifestPath = Join-Path $game $script:SfgManifestRel
    $installDir = Split-Path -Parent $manifestPath
    $backupDir = Join-Path $installDir 'backup'
    $stamp = [DateTime]::UtcNow.ToString('yyyyMMddHHmmss')
    $config = Join-Path $dataDir $script:SfgConfigName

    $manifest = $null
    $recorded = @{}
    $oldFiles = @()
    if (Test-Path -LiteralPath $manifestPath -PathType Leaf) {
        $manifest = Read-Manifest $manifestPath
        $oldFiles = @($manifest.files | Where-Object { Test-InstalledRelPath ([string]$_.path) })
        foreach ($f in $oldFiles) { $recorded[([string]$f.path).ToLowerInvariant()] = [string]$f.sha256 }
        Step "an earlier install was found (since $($manifest.installedUtc)); this run upgrades it"
    }

    # The plan, in the order the files are written.
    $plans = @()
    foreach ($file in $slSources) {
        $plans += New-FilePlan $file "$($script:SfgDataDirName)\$($script:SfgSlDirName)\$(Split-Path -Leaf $file)" 'streamline' $recorded
    }
    if ($SpoofInstall.Count -gt 0 -and $SpoofRemove) { Stop-Refused '-SpoofInstall and -SpoofRemove exclude each other.' }
    if ($MfgInstall -and $MfgRemove) { Stop-Refused '-MfgInstall and -MfgRemove exclude each other.' }
    foreach ($file in @($SpoofInstall | Where-Object { $_ })) {
        $name = Split-Path -Leaf $file
        if ($script:SfgSpoofNames -notcontains $name) { Stop-Refused "$file is not one of the dlssg_for_sm86 files ($($script:SfgSpoofNames -join ', '))." }
        if (-not (Test-Path -LiteralPath $file -PathType Leaf)) { Stop-Refused "$file was not found." }
        $plan = New-FilePlan $file (Get-SpoofRel $name) 'spoof' $recorded
        if ($plan.Changed -and $name -ieq 'dlssg_sm86.ini') {
            # Recorded with the hash of the file we would have written, so that
            # the next install still sees that somebody changed it.
            Step "note: $($plan.Rel) was changed since the last install and stays as it is"
            $plan.Source = $plan.Target
            $plan.SourceHash = $plan.TargetHash
            $plan.Changed = $false
        } elseif ($plan.Changed -and -not $script:SfgSpoofRelDir) {
            Stop-Refused "$($plan.Target) belongs to another program and is never replaced."
        }
        $plans += $plan
    }
    if ($MfgInstall) {
        if (-not (Test-Path -LiteralPath $MfgInstall -PathType Leaf)) { Stop-Refused "$MfgInstall was not found." }
        $plans += New-FilePlan $MfgInstall (Get-MfgRel) 'mfg' $recorded
    }
    foreach ($t in $toolSources) { $plans += New-FilePlan $t.Source $t.Rel 'tools' $recorded }
    $plans += New-FilePlan $source $script:SfgBridgeRel 'bridge' $recorded

    # Files of the last install that this one does not write. A part this run
    # says nothing about stays: the tools without -Tools, and dlssg_for_sm86
    # and MFG-Unlocker without their -Remove switch.
    $keptParts = @()
    if (-not $Tools) { $keptParts += 'tools' }
    if (-not $SpoofRemove) { $keptParts += 'spoof' }
    if (-not $MfgRemove) { $keptParts += 'mfg' }
    $planned = @{}
    foreach ($p in $plans) { $planned[$p.Rel.ToLowerInvariant()] = $true }
    $keep = @()
    $obsolete = @()
    foreach ($f in $oldFiles) {
        if ($planned.ContainsKey(([string]$f.path).ToLowerInvariant())) { continue }
        if ($keptParts -contains [string]$f.part) { $keep += $f } else { $obsolete += $f }
    }

    $now = [DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ')
    $installedUtc = $now
    $foundBefore = @()
    $used = [ordered]@{ spoof = $false; mfg = $false }
    if ($manifest) {
        $installedUtc = [string]$manifest.installedUtc
        $foundBefore = @($manifest.foundBefore | ForEach-Object { [string]$_ })
        $used.spoof = [bool]$manifest.used.spoof
        $used.mfg = [bool]$manifest.used.mfg
    } else {
        # What the two add-ons write into the game folder while it runs, when
        # it is there already: from another install of them, so the uninstall
        # leaves it.
        foreach ($name in @($script:SfgSpoofDataDirName) + $script:SfgMfgGameFiles) {
            if (Test-Path -LiteralPath (Join-Path $game $name)) { $foundBefore += $name }
        }
    }
    if (@($plans | Where-Object { $_.Part -eq 'spoof' }).Count -gt 0) { $used.spoof = $true }
    if ($MfgInstall) { $used.mfg = $true }
    $newManifest = [ordered]@{
        schema        = $script:SfgManifestSchema
        state         = 'installing'
        installedUtc  = $installedUtc
        updatedUtc    = $now
        gameDir       = $game
        files         = @($plans | ForEach-Object { [ordered]@{ path = $_.Rel; sha256 = $_.RecordHash; part = $_.Part } }) + @($keep)
        # Whether an install ever put these there, also when a later one
        # removed them: the uninstall then deletes what they wrote.
        used          = $used
        foundBefore   = $foundBefore
        driverProfile = Get-ManifestDriverProfile $manifest
    }

    # Changes start here; the record goes first, so that an interrupted
    # install can be undone.
    New-DirForInstall $installDir
    if ($manifest) {
        $rollback += @{ Kind = 'text'; Path = $manifestPath; Text = [System.IO.File]::ReadAllText($manifestPath, $script:Utf8NoBom) }
    } else {
        $rollback += @{ Kind = 'file'; Path = $manifestPath }
    }
    Write-Utf8NoBom $manifestPath ($newManifest | ConvertTo-Json -Depth 8)

    foreach ($plan in @($plans | Where-Object { $_.Part -ne 'bridge' })) {
        Install-PlannedFile $plan
        # The helper runs elevated; the mark of the web it kept from the
        # downloaded zip would bring SmartScreen before Windows' own prompt.
        if ($plan.Rel -ieq "$($script:SfgDataDirName)\$($script:SfgDrsHelperName)") { Unblock-DrsHelper $plan.Target }
    }
    if (Test-Path -LiteralPath $config -PathType Leaf) {
        Step "kept your settings, $config"
    } else {
        $rollback += @{ Kind = 'file'; Path = $config }
        [void](Copy-FileViaTemp $DefaultConfig $config)
        Step "wrote the default settings, $config"
    }
    foreach ($f in $obsolete) {
        $path = Join-Path $game ([string]$f.path)
        if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { continue }
        $hash = Get-Sha256OfFile $path
        $isOurs = $hash -eq [string]$f.sha256
        $inData = ([string]$f.path).StartsWith("$($script:SfgDataDirName)\", [System.StringComparison]::OrdinalIgnoreCase)
        if (-not $isOurs -and -not $inData) {
            Step "note: $path was changed since the last install; it stays, and it is no longer counted as ours"
            continue
        }
        $backup = New-Backup $path $hash
        Remove-Item -LiteralPath $path -Force
        if ($isOurs) { $dropBackups += $backup }
        Step "removed $($f.path), which this install does not need$(if (-not $isOurs) { "; it was changed, a copy is kept as $backup" })"
    }
    Install-PlannedFile ($plans | Where-Object { $_.Part -eq 'bridge' })

    $newManifest.state = 'installed'
    Write-Utf8NoBom $manifestPath ($newManifest | ConvertTo-Json -Depth 8)
    $rollback = @()

    # The backups of our own old files were only for the rollback; then the
    # folders that are empty now.
    foreach ($b in $dropBackups) { Remove-Item -LiteralPath $b -Force -ErrorAction SilentlyContinue }
    foreach ($d in @($backupDir, (Join-Path $game $script:SfgMfgRelDir), $(if ($script:SfgSpoofRelDir) { Join-Path $game $script:SfgSpoofRelDir }))) {
        if ($d -and (Test-Path -LiteralPath $d -PathType Container) -and @(Get-ChildItem -LiteralPath $d -Force).Count -eq 0) {
            Remove-Item -LiteralPath $d -Force
        }
    }
    Say "done: $(Join-Path $game $script:SfgBridgeRel) and $dataDir."
} catch {
    $exitCode = 1
    if (Test-IsRefusal $_) {
        Say "REFUSED: $($_.Exception.Message)"
    } else {
        Say "FAILED: $($_.Exception.Message)"
        Write-Host "  at $($_.InvocationInfo.ScriptName):$($_.InvocationInfo.ScriptLineNumber)"
        if (Test-AccessDenied $_) { Write-AccessDeniedHint $game }
    }
    [array]::Reverse($rollback)
    foreach ($item in $rollback) {
        try {
            if ($item.Kind -eq 'text') {
                Write-Utf8NoBom $item.Path $item.Text
                Write-Host "  rolled back: restored $($item.Path)"
            } elseif ($item.Kind -eq 'restorefile') {
                # A file that could not be replaced is still the old one.
                if (-not (Test-Path -LiteralPath $item.Path) -or (Get-Sha256OfFile $item.Path) -ne (Get-Sha256OfFile $item.Backup)) {
                    [void](Copy-FileViaTemp $item.Backup $item.Path)
                    Write-Host "  rolled back: restored $($item.Path)"
                }
                Remove-Item -LiteralPath $item.Backup -Force
            } elseif ($item.Kind -eq 'file' -and (Test-Path -LiteralPath $item.Path)) {
                Remove-Item -LiteralPath $item.Path -Force
                Write-Host "  rolled back: removed $($item.Path)"
            } elseif ($item.Kind -eq 'dir' -and (Test-Path -LiteralPath $item.Path) -and @(Get-ChildItem -LiteralPath $item.Path -Force).Count -eq 0) {
                Remove-Item -LiteralPath $item.Path -Force
                Write-Host "  rolled back: removed $($item.Path)"
            }
        } catch {
            Write-Host "  rollback of $($item.Path) failed: $($_.Exception.Message)"
        }
    }
    foreach ($temp in @($tempFiles)) {
        if (Test-Path -LiteralPath $temp) { Remove-Item -LiteralPath $temp -Force -ErrorAction SilentlyContinue }
    }
}
exit $exitCode
