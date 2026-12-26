<#
.SYNOPSIS
  Removes sotf-dlssg from a Sons Of The Forest folder.

.DESCRIPTION
  The part of the uninstaller that changes the game folder; the package's
  uninstall.ps1 runs it. After it the game folder is as it was before the
  install:
    - <game>\dxgi.dll goes when it is this project's bridge. Another program's
      dxgi.dll that was put there since stays, with a warning.
    - NVIDIA Smooth Motion goes back to what the driver profile had before,
      when the install turned it off, and only while the profile still holds
      the value the install wrote (Windows asks for administrator rights).
    - <game>\sotf-dlssg goes with everything in it. With -KeepData the settings
      (sotf-dlssg.ini) and the logs stay.
    - What dlssg_for_sm86 and MFG-Unlocker wrote next to the game's exe goes
      too, when the install put them there and the files were not there before
      it; and MFG-Unlocker's log for this game in %TEMP%.
  dlssg_for_sm86's cache %LOCALAPPDATA%\DlssgSm86 stays: every game that uses
  dlssg_for_sm86 shares it.

  It works without the record of the install too (an uninstall that was
  interrupted), for everything but the driver profile.

.PARAMETER GameDir
  The game folder. Default: found through Steam.

.PARAMETER KeepData
  Keep sotf-dlssg.ini and the logs in <game>\sotf-dlssg.

.PARAMETER KeepTools
  Leave the uninstaller's own files; the copy in the game folder passes this
  and removes them itself at its end.

.PARAMETER NoElevate
  For tests: never ask Windows for administrator rights.

.PARAMETER DrsHelper
  For tests: a stand-in for the driver-profile helper (a .ps1).

.PARAMETER DrsDeclineUac
  For tests: act as if the Windows prompt was declined.

.EXAMPLE
  powershell -NoProfile -ExecutionPolicy Bypass -File tools\dev-uninstall.ps1 -GameDir D:\test\game
#>
param(
    [string]$GameDir,
    [switch]$KeepData,
    [switch]$KeepTools,
    [switch]$NoElevate,
    [string]$DrsHelper,
    [switch]$DrsDeclineUac
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2.0
. (Join-Path $PSScriptRoot 'dev-common.ps1')

function Say([string]$Message) { Write-Host "dev-uninstall: $Message" }
function Step([string]$Message) { Write-Host "  $Message" }

# NVIDIA Smooth Motion back as it was before the install. Never throws: every
# problem is a warning, and the uninstall goes on.
function Restore-SmoothMotion([string]$Game, $Manifest) {
    $rec = Get-ManifestDriverProfile $Manifest
    if (-not $rec) { return }
    $byHand = Get-SmoothMotionManualRestore $rec
    $helperRel = "$($script:SfgDataDirName)\$($script:SfgDrsHelperName)"
    $helper = if ($DrsHelper) { $DrsHelper } else { Join-Path $Game $helperRel }
    if (-not (Test-Path -LiteralPath $helper -PathType Leaf)) {
        Step "WARNING: NVIDIA Smooth Motion was not restored: the driver-profile helper $helper is missing. To restore it by hand: $byHand."
        return
    }
    # Run elevated only while it is the file the install put there.
    if (-not $DrsHelper) {
        $own = @($Manifest.files | Where-Object { [string]$_.path -ieq $helperRel })
        if ($own.Count -ne 1 -or (Get-Sha256OfFile $helper) -ne [string]$own[0].sha256) {
            Step "WARNING: NVIDIA Smooth Motion was not restored: $helper is not the driver-profile helper the install put there. To restore it by hand: $byHand."
            return
        }
    }
    $exe = if ($rec.exe) { [string]$rec.exe } else { Join-Path $Game $script:SfgGameExe }
    $work = $null
    try {
        $work = New-DrsWorkDir
        # Read without administrator rights first: a value changed since needs
        # no prompt to be left alone.
        $statusJson = Join-Path $work 'status.json'
        $run = Invoke-DrsHelper $helper @('smooth-motion', 'status', '--exe', $exe, '--json', $statusJson) $work
        $status = Read-DrsJson $statusJson
        if ($run.Code -eq $script:SfgDrsExit.Ok -and $status -and [string]$status.profile -eq [string]$rec.profile -and
            -not ($status.app -and $status.app.present -and [long]$status.app.value -eq [long]$rec.written)) {
            Step ("NVIDIA Smooth Motion: left as it is: Smooth Motion - Enabled APIs in the `"$($rec.profile)`" profile is " +
                "$(Format-SmoothMotionValue $status.app) now, not the $([long]$rec.written) the install wrote; it was changed since.")
            return
        }
        $recordJson = Join-Path $work 'record.json'
        Write-Utf8NoBom $recordJson ($rec | ConvertTo-Json -Depth 5)
        Step ("NVIDIA Smooth Motion: restoring the `"$($rec.profile)`" driver profile as it was before the install" +
            (Get-UacNote (Test-IsAdministrator) '; Windows asks for administrator rights for this one change') + '.')
        try {
            Unblock-DrsHelper $helper
            $run = Invoke-DrsHelper $helper @('smooth-motion', 'restore', '--json', $recordJson) $work -Elevate -NoElevate:$NoElevate -DeclineUac:$DrsDeclineUac
        } catch {
            Step "WARNING: NVIDIA Smooth Motion was not restored: $(Get-DrsStartFailure $_). To restore it by hand: $byHand."
            return
        }
        foreach ($line in $run.Log) { Step "  $line" }
        if ($run.Code -eq $script:SfgDrsExit.Ok) {
            # The value read back now, not the recorded one: deleting ours
            # brings back NVIDIA's own, which a newer driver may have changed.
            $afterJson = Join-Path $work 'status-after.json'
            [void](Invoke-DrsHelper $helper @('smooth-motion', 'status', '--exe', $exe, '--json', $afterJson) $work)
            $after = Read-DrsJson $afterJson
            if ($after -and [string]$after.profile -eq [string]$rec.profile -and $after.app) {
                Step ("NVIDIA Smooth Motion: restored: Smooth Motion - Enabled APIs in `"$($rec.profile)`" now reads " +
                    "$(Format-SmoothMotionValue $after.app) (before the install: $(Format-SmoothMotionValue $rec.before)).")
            } else {
                Step 'NVIDIA Smooth Motion: restored (the helper read it back, see above).'
            }
        } elseif ($run.Code -eq $script:SfgDrsExit.Changed) {
            Step 'NVIDIA Smooth Motion: left as it is: the setting was changed since the install (see above).'
        } elseif ($run.Code -eq $script:SfgDrsExit.NoProfile) {
            Step "NVIDIA Smooth Motion: nothing to restore: the driver profile `"$($rec.profile)`" is gone."
        } else {
            Step "WARNING: NVIDIA Smooth Motion was not restored: $(Get-DrsExitText $run.Code $exe) (see above). To restore it by hand: $byHand."
        }
    } catch {
        Step "WARNING: NVIDIA Smooth Motion was not restored: $($_.Exception.Message). To restore it by hand: $byHand."
    } finally {
        if ($work -and (Test-Path -LiteralPath $work)) { Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue }
    }
}

$exitCode = 0
$game = $null
try {
    Assert-GameClosed
    $game = Resolve-GameDir $GameDir
    Step "game folder: $game"

    $bridge = Join-Path $game $script:SfgBridgeRel
    $dataDir = Join-Path $game $script:SfgDataDirName
    $manifestPath = Join-Path $game $script:SfgManifestRel
    $manifest = $null
    if (Test-Path -LiteralPath $manifestPath -PathType Leaf) { $manifest = Read-Manifest $manifestPath }
    $bridgeOurs = Test-OurBridge $bridge
    if (-not $manifest -and -not $bridgeOurs -and -not (Test-Path -LiteralPath $dataDir)) {
        Stop-Refused "sotf-dlssg is not installed in $game. Nothing was changed."
    }
    $files = @()
    if ($manifest) { $files = @($manifest.files | Where-Object { Test-InstalledRelPath ([string]$_.path) }) }

    # 1. The bridge first, so that the game no longer loads it even when a
    #    later step fails.
    if (Test-Path -LiteralPath "$bridge.new") { Remove-Item -LiteralPath "$bridge.new" -Force }
    if ($bridgeOurs) {
        Remove-Item -LiteralPath $bridge -Force
        Step "deleted $bridge"
    } elseif (Test-Path -LiteralPath $bridge) {
        Step "WARNING: $bridge is not sotf-dlssg's (ProductName '$(Get-FileProductName $bridge)'); another program put it there, so it stays"
    } else {
        Step "$bridge is already gone"
    }

    # 2. The driver profile, while the helper is still there.
    Restore-SmoothMotion $game $manifest

    # 3. Recorded files outside <game>\sotf-dlssg (dlssg_for_sm86, when it goes
    #    next to the exe): each only while it is the file installed.
    foreach ($f in @($files | Where-Object { [string]$_.part -eq 'spoof' -and -not ([string]$_.path).StartsWith("$($script:SfgDataDirName)\", [System.StringComparison]::OrdinalIgnoreCase) })) {
        $path = Join-Path $game ([string]$f.path)
        if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { continue }
        if ((Get-Sha256OfFile $path) -eq [string]$f.sha256) {
            Remove-Item -LiteralPath $path -Force
            Step "deleted $path"
        } else {
            Step "WARNING: $path was changed since the install; it stays. Delete it by hand if you no longer need it"
        }
    }

    # 4. What the two add-ons wrote next to the exe, unless it was there before
    #    the install or another copy of them is still in the game folder.
    if ($manifest) {
        $before = @($manifest.foundBefore | ForEach-Object { [string]$_ })
        $left = @()
        if ($manifest.used.spoof) { $left += $script:SfgSpoofDataDirName }
        $otherMfg = @(Find-UserMfgCopies $game)
        if ($manifest.used.mfg -and $otherMfg.Count -eq 0) {
            $left += $script:SfgMfgGameFiles
            foreach ($log in @(Get-MfgOwnFiles $game | Where-Object { -not (Test-SamePath (Split-Path -Parent $_) $game) })) {
                if (Test-Path -LiteralPath $log -PathType Leaf) { Remove-Item -LiteralPath $log -Force; Step "deleted $log" }
            }
        }
        foreach ($name in $left) {
            $path = Join-Path $game $name
            if (-not (Test-Path -LiteralPath $path)) { continue }
            if ($before -contains $name) { Step "kept $path (it was there before the install)"; continue }
            if (Test-Path -LiteralPath $path -PathType Container) { Remove-OwnFolder $path } else { Remove-Item -LiteralPath $path -Force }
            Step "deleted $path"
        }
    }

    # 5. <game>\sotf-dlssg. The tools stay for now with -KeepTools; with
    #    -KeepData the settings and the logs stay.
    if (Test-Path -LiteralPath $dataDir) {
        $keepNames = @()
        if ($KeepTools) { $keepNames += @($script:SfgToolBats) + $script:SfgDrsHelperName + $script:SfgToolsScriptsDirName }
        if ($KeepData) { $keepNames += @($script:SfgConfigName, 'logs') }
        if ($keepNames.Count -eq 0) {
            Remove-OwnFolder $dataDir
            Step "deleted $dataDir"
        } else {
            foreach ($item in @(Get-ChildItem -LiteralPath $dataDir -Force)) {
                if ($keepNames -contains $item.Name) { continue }
                if ($item.PSIsContainer) { Remove-OwnFolder $item.FullName } else { Remove-Item -LiteralPath $item.FullName -Force }
            }
            Step "deleted the files in $dataDir$(if ($KeepData) { ', but for your settings and the logs (-KeepData)' })"
            if (@(Get-ChildItem -LiteralPath $dataDir -Force).Count -eq 0) { Remove-Item -LiteralPath $dataDir -Force }
        }
    }
    if ($manifest -and $manifest.used.spoof -and $env:LOCALAPPDATA -and (Test-Path -LiteralPath (Join-Path $env:LOCALAPPDATA 'DlssgSm86'))) {
        Step "note: dlssg_for_sm86's cache $(Join-Path $env:LOCALAPPDATA 'DlssgSm86') stays, because every game that uses it shares it"
    }
    Say 'done.'
} catch {
    $exitCode = 1
    if (Test-IsRefusal $_) {
        Say "REFUSED: $($_.Exception.Message)"
    } else {
        Say "FAILED: $($_.Exception.Message)"
        Write-Host "  at $($_.InvocationInfo.ScriptName):$($_.InvocationInfo.ScriptLineNumber)"
        if (Test-AccessDenied $_) { Write-AccessDeniedHint $game }
    }
}
exit $exitCode
