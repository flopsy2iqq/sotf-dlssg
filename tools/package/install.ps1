<#
.SYNOPSIS
  Installs sotf-dlssg into Sons Of The Forest.

.DESCRIPTION
  install.bat in the package root starts this script. It asks for the game
  folder in a window (with the one found through Steam selected), and on an
  RTX 40 or RTX 50 whether it may turn NVIDIA Smooth Motion off for this game;
  everything else runs by itself:

  1. The checks: the game is closed, the folder is the game's and not a
     dedicated server's, and there is no dxgi.dll of another program in it
     (ReShade, for example): sotf-dlssg never replaces one. RedLoader and its
     mods stay as they are. When the folder needs administrator rights, the
     installer starts itself again with them (Windows asks).
  2. NVIDIA Streamline 2.14.1, from NVIDIA's GitHub release, checked by its
     SHA-256 and NVIDIA's signatures. An intact copy of an earlier install is
     used again instead of a download.
  3. By the NVIDIA GPU: dlssg_for_sm86 on RTX 20, RTX 30 and RTX 2050, or
     MFG-Unlocker when every NVIDIA GPU is an RTX 40; both from their authors'
     repositories, checked against pinned hashes. RTX 50 needs neither. What an
     earlier install put there and this PC does not need any more is removed.
  4. scripts\dev-install.ps1 copies the files and records them, and undoes
     everything when a step fails. The uninstaller and the log collector go
     into <game>\sotf-dlssg, so the unpacked package can be deleted.
  5. NVIDIA Smooth Motion (RTX 40 and RTX 50), the driver's own frame
     generation, which DLSS Frame Generation cannot run together with. After
     your yes, the helper <game>\sotf-dlssg\sotf-dlssg-drs.exe takes DX11 out of
     "Smooth Motion - Enabled APIs" in the driver profile of this game only;
     Windows asks for administrator rights for it. The uninstaller puts the old
     value back.

  Run again, or from a newer package, it upgrades in place and keeps your
  settings. Undo with <game>\sotf-dlssg\uninstall.bat.

  When a download fails, the message names the address to open in a web browser
  and the file it saves; put that file next to install.bat, and the next run
  uses it after the same checks.

.PARAMETER GameDir
  The game folder (the one with SonsOfTheForest.exe); no window opens.

.PARAMETER NoFolderDialog
  Take the folder found through Steam without the window.

.PARAMETER NoSpoof
  Install without dlssg_for_sm86, and remove the copy an earlier install put
  there. On RTX 20 and RTX 30, frame generation then does not run.

.PARAMETER NoMfgUnlocker
  Install without MFG-Unlocker, and remove the copy an earlier install put
  there. On RTX 40, frame generation then runs at 2X only.

.PARAMETER SmoothMotion
  Ask (the default), Off: turn NVIDIA Smooth Motion off for this game without
  the question, or Keep: leave the driver profile alone.

.PARAMETER NoPause
  Do not wait for Enter at the end.

.EXAMPLE
  install.bat

.EXAMPLE
  install.bat -GameDir "D:\Games\Sons Of The Forest"

.EXAMPLE
  install.bat -NoMfgUnlocker -SmoothMotion Keep
#>
param(
    [string]$GameDir,
    [switch]$NoFolderDialog,
    [switch]$NoSpoof,
    [switch]$NoMfgUnlocker,
    [ValidateSet('Ask', 'Off', 'Keep')]
    [string]$SmoothMotion = 'Ask',
    [switch]$NoPause,
    # Set by the script itself on the run with administrator rights.
    [switch]$Elevated,

    # The rest is for tests (tools\test-dev-scripts.ps1) and development.
    # A folder with Streamline's DLLs instead of the download.
    [string]$StreamlineDir,
    # Never ask Windows for administrator rights.
    [switch]$NoElevate,
    # The display adapters as PCI IDs, such as "8086:9A49,10DE:25A0", each
    # optionally with a name: "10DE:1E84=NVIDIA GeForce RTX 2070 SUPER".
    [string[]]$GpuDeviceIds,
    # Local stand-ins for the downloads, and their pins (JSON).
    [string]$SpoofSourceDir,
    [string]$SpoofPins,
    [string]$MfgSourceDir,
    [string]$MfgPins,
    # Every download fails at once, as without a network.
    [switch]$FailDownloads,
    # A stand-in for the driver-profile helper, a declined Windows prompt, and
    # the step on any GPU (it does nothing in the game there).
    [string]$DrsHelper,
    [switch]$DrsDeclineUac,
    [switch]$SmoothMotionAnyGpu,
    # A stand-in for the folder window, a session that counts as interactive,
    # and the Steam folder to search.
    [string]$FolderPicker,
    [switch]$AssumeInteractive,
    [string]$SteamPath
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2.0
$scripts = $PSScriptRoot
$packageRoot = Split-Path -Parent $PSScriptRoot
$filesDir = Join-Path $packageRoot 'files'
$depsDir = Join-Path $filesDir 'deps'
. (Join-Path $scripts 'dev-common.ps1')

function Say([string]$Message) { Write-Host "install: $Message" }

# The uninstaller and the log collector that the install puts into the game folder.
function Get-InstalledTool([string]$Game, [string]$Name) { return Join-Path (Join-Path $Game $script:SfgDataDirName) $Name }

# The manifest of an earlier install, or $null.
function Get-EarlierManifest([string]$Game) {
    $path = Join-Path $Game $script:SfgManifestRel
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { return $null }
    try { return Read-Manifest $path } catch { return $null }
}

# The hash an earlier install recorded for a file ($Rel), or $null.
function Get-RecordedHash($Manifest, [string]$Rel) {
    if (-not $Manifest) { return $null }
    $rec = @($Manifest.files | Where-Object { [string]$_.path -ieq $Rel })
    if ($rec.Count -ne 1) { return $null }
    return [string]$rec[0].sha256
}

# ---------------------------------------------------------------------------
# Step 2: Streamline

# The installed Streamline of an earlier install, copied into $To and checked
# there like a download: the folder to install from, or why it cannot be used.
# The copy keeps dev-install.ps1 from reading and writing the same files.
function Copy-InstalledStreamline([string]$Game, [string]$To) {
    if (Test-Path -LiteralPath $To) { Remove-Item -LiteralPath $To -Recurse -Force }
    $from = Join-Path (Join-Path $Game $script:SfgDataDirName) $script:SfgSlDirName
    $problem = Get-StreamlineRuntimeProblem $from
    if (-not $problem) {
        New-Item -ItemType Directory -Path $To -Force | Out-Null
        foreach ($name in $script:SfgSlRuntimeSha256.Keys) { Copy-Item -LiteralPath (Join-Path $from $name) -Destination (Join-Path $To $name) }
        $problem = Get-StreamlineRuntimeProblem $To
    }
    if ($problem -and (Test-Path -LiteralPath $To)) { Remove-Item -LiteralPath $To -Recurse -Force }
    return [pscustomobject]@{ From = $from; Problem = $problem }
}

# The folder to install Streamline from, after a download when it is needed.
function Get-StreamlineFolder([string]$Game) {
    $v = $script:SfgSlVersion
    $copy = Join-Path $depsDir "streamline-$v-installed"
    $installed = Copy-InstalledStreamline $Game $copy
    if (-not $installed.Problem) {
        $script:temporaryStreamline = $copy
        Say "Streamline $v is already installed and intact; not downloaded again."
        return $copy
    }
    if (Test-Path -LiteralPath $installed.From -PathType Container) {
        Say "the installed Streamline $v cannot be used again ($($installed.Problem)), so it is downloaded again."
    }
    Say "getting NVIDIA Streamline $v from github.com/NVIDIA-RTX/Streamline (276 MB; this can take several minutes and shows no progress)"
    & (Join-Path $scripts 'fetch-deps.ps1') -Only Streamline -DepsDir $depsDir -LocalDir $packageRoot -FailDownloads:$FailDownloads | Out-Host
    if ($LASTEXITCODE -ne 0) { Stop-Refused 'getting Streamline failed (see above). Nothing was installed.' }
    return Join-Path $depsDir "streamline-$v\bin\x64"
}

# ---------------------------------------------------------------------------
# Step 3: the add-ons for RTX 20/30 and RTX 40

# Printed before the download; the install goes on without a question.
function Write-SpoofNotice([string]$Game, [string]$Class) {
    $v = $script:SfgSpoofVersion
    Say ("this PC has an $Class GPU. NVIDIA allows DLSS Frame Generation only on RTX 40 and newer; on yours it runs through " +
        'dlssg_for_sm86, which the installer now downloads:')
    Write-Host "  - What: dlssg_for_sm86 $v, the files version.dll and dlssg_sm86.ini of commit $($script:SfgSpoofCommit)"
    Write-Host "    of https://github.com/$($script:SfgSpoofRepository), checked against pinned hashes before anything is installed."
    Write-Host '  - Who: a third-party project by sdli1995, with Coldwood1026''s RTX 20 work. It is not part of sotf-dlssg and'
    Write-Host '    not NVIDIA software.'
    Write-Host '  - License: the repository has no LICENSE file; its README says the source is GPLv3, but no source is published.'
    Write-Host '  - NVIDIA: it embeds NVIDIA''s nvngx_dlssg.dll, which is not relicensed. Running it on RTX 20 or RTX 30'
    Write-Host '    circumvents a technical limitation, which section 4.d of the NVIDIA RTX SDKs License forbids, and you are'
    Write-Host '    that license''s licensee.'
    Write-Host '  - Risk: it runs inside the game and changes the GPU architecture that NVIDIA''s driver interface reports to it.'
    Write-Host "    If the game misbehaves, $(Get-InstalledTool $Game 'uninstall.bat') removes it again."
    Write-Host '  - To install without it: install.bat -NoSpoof'
}

# The dev-install.ps1 arguments for dlssg_for_sm86. Refuses when a download
# fails or does not match: without it, frame generation cannot run on such a GPU.
function Get-SpoofInstallArgs([string]$Game, $Nvidia, $Manifest) {
    $remove = @{ SpoofRemove = $true }
    $dllRel = Get-SpoofRel 'version.dll'
    $recorded = Get-RecordedHash $Manifest $dllRel
    $removed = if ($recorded) { ' The copy an earlier install put there is removed.' } else { '' }
    if ($NoSpoof) {
        Say "dlssg_for_sm86: skipped (-NoSpoof).$removed"
        return $remove
    }
    if (@($Nvidia | Where-Object { $_.Arch -eq 'Ada' -or $_.Arch -eq 'Blackwell' }).Count -gt 0) {
        Say "RTX 40 or RTX 50: DLSS Frame Generation runs on it natively, so dlssg_for_sm86 is not needed.$removed"
        return $remove
    }
    $sm86 = @($Nvidia | Where-Object { $_.SpoofGpu -eq 'AmpereSm86' })
    $rtx20 = @($Nvidia | Where-Object { $_.SpoofGpu -eq 'TuringRtx' })
    if ($sm86.Count -eq 0 -and $rtx20.Count -eq 0) {
        $unnamed = @($Nvidia | Where-Object { Test-TuringTensorIdWithoutRtxName $_ })
        if ($unnamed.Count -gt 0) {
            Say ("WARNING: Windows calls this GPU `"$($unnamed[0].Name)`" (PCI $($unnamed[0].Id)), which does not say RTX. If it is an RTX 20, " +
                'install the NVIDIA driver (R580 or newer) and run install.bat again; until then frame generation does not run.')
        } else {
            Say ('WARNING: this GPU cannot run DLSS Frame Generation: it needs an RTX 20, 30, 40 or 50 (or an RTX 2050). GTX, MX and ' +
                'T-series cards have no DLSS. sotf-dlssg is installed anyway; the game then runs as it does without it.')
        }
        return $remove
    }
    $class = if ($sm86.Count -gt 0) { 'RTX 30 or RTX 2050' } else { 'RTX 20' }

    $what = "$($script:SfgSpoofProject) $($script:SfgSpoofVersion)"
    $pins = Get-SpoofPins $SpoofPins
    $dll = Join-Path $Game $dllRel
    $dllThere = Test-Path -LiteralPath $dll -PathType Leaf
    # Next to the exe, version.dll may be another program's, such as RedLoader's.
    if (-not $script:SfgSpoofRelDir -and $dllThere -and (Get-SpoofFileProblem $dll $pins['version.dll']) -and (Get-Sha256OfFile $dll) -ne $recorded) {
        Say ("WARNING: $dll belongs to another program (the mod loader RedLoader uses that name). It was left as it is, and " +
            "$what was not installed, so frame generation does not run on this $class GPU.")
        return @{}
    }
    # Installed files that match their pins are used again; the ini may have
    # been changed by the user, and then stays.
    $staged = Join-Path $depsDir $script:SfgSpoofDirName
    if ($dllThere -and -not (Get-SpoofFileProblem $dll $pins['version.dll'])) {
        New-Item -ItemType Directory -Path $staged -Force | Out-Null
        Copy-Item -LiteralPath $dll -Destination (Join-Path $staged 'version.dll') -Force
    }
    $ini = Join-Path $Game (Get-SpoofRel 'dlssg_sm86.ini')
    if ((Test-Path -LiteralPath $ini -PathType Leaf) -and -not (Get-SpoofFileProblem $ini $pins['dlssg_sm86.ini'])) {
        New-Item -ItemType Directory -Path $staged -Force | Out-Null
        Copy-Item -LiteralPath $ini -Destination (Join-Path $staged 'dlssg_sm86.ini') -Force
    }
    $missing = @($script:SfgSpoofNames | Where-Object { Get-SpoofFileProblem (Join-Path $staged $_) $pins[$_] })
    if ($missing.Count -eq 0) {
        Say "$what is already here and intact; not downloaded again."
    } else {
        Write-SpoofNotice $Game $class
        $fetchArgs = @{ Only = 'Spoof'; SpoofFiles = $missing; DepsDir = $depsDir; LocalDir = $packageRoot; FailDownloads = $FailDownloads }
        if ($SpoofSourceDir) { $fetchArgs.SpoofSourceDir = $SpoofSourceDir }
        if ($SpoofPins) { $fetchArgs.SpoofPins = $SpoofPins }
        & (Join-Path $scripts 'fetch-deps.ps1') @fetchArgs | Out-Host
        if ($LASTEXITCODE -ne 0) { Stop-Refused "getting $what failed (see above). Nothing was installed." }
    }
    $files = @()
    foreach ($n in $script:SfgSpoofNames) {
        $file = Join-Path $staged $n
        $problem = Get-SpoofFileProblem $file $pins[$n]
        if ($problem) { Stop-Refused "the downloaded $problem. Nothing was installed." }
        $files += $file
    }
    return @{ SpoofInstall = $files }
}

# Printed before the download; the install goes on without a question.
function Write-MfgNotice([string]$Game) {
    $v = $script:SfgMfgPin.Version
    Say ('every NVIDIA GPU of this PC is an RTX 40. NVIDIA allows DLSS Frame Generation 2X there and 3X/4X only on RTX 50. ' +
        'MFG-Unlocker lifts that limit; the installer now downloads it:')
    Write-Host "  - What: MFG-Unlocker $v, the file MFGUnlocker.dll of the release asset $(Get-MfgAsset) of"
    Write-Host "    https://github.com/$($script:SfgMfgRepository), checked against its pinned SHA-256. It goes into"
    Write-Host "    $(Join-Path $Game (Get-MfgRel)); sotf-dlssg loads it from there."
    Write-Host '  - Who: a third-party project by dashdogy. It is not part of sotf-dlssg and not an NVIDIA project.'
    Write-Host '  - License: its code is under the MIT license; it also contains data derived from Intel XeSS, which stays'
    Write-Host '    under Intel''s terms.'
    Write-Host '  - NVIDIA: lifting the restriction of 3X/4X to RTX 50 circumvents a technical limitation, which section 4.d'
    Write-Host '    of the NVIDIA RTX SDKs License forbids, and you are that license''s licensee.'
    Write-Host '  - How: it changes NVIDIA''s DLSS-G code in memory while the game runs; no file on disk is changed.'
    Write-Host '  - Its own menu (Backspace) should stay on "Follow game", so that sotf-dlssg''s setting decides.'
    Write-Host '  - To install without it: install.bat -NoMfgUnlocker'
}

# The dev-install.ps1 arguments for MFG-Unlocker. A failed download is only a
# warning: frame generation then runs at 2X.
function Get-MfgInstallArgs([string]$Game, $Nvidia, $Manifest) {
    $remove = @{ MfgRemove = $true }
    $recorded = Get-RecordedHash $Manifest (Get-MfgRel)
    $removed = if ($recorded) { ' The copy an earlier install put there is removed.' } else { '' }
    if ($NoMfgUnlocker) {
        Say "MFG-Unlocker: skipped (-NoMfgUnlocker).$removed"
        return $remove
    }
    $ada = @($Nvidia | Where-Object { $_.Arch -eq 'Ada' })
    if ($ada.Count -ne $Nvidia.Count) {
        if ($ada.Count -gt 0) { Say "MFG-Unlocker: not installed; it needs a PC whose NVIDIA GPUs are all RTX 40.$removed" }
        elseif ($recorded) { Say "MFG-Unlocker: not needed on this GPU.$removed" }
        return $remove
    }
    $user = @(Find-UserMfgCopies $Game)
    if ($user.Count -gt 0) {
        Say ("WARNING: you already have MFG-Unlocker in the game folder ($($user -join ', ')). It was left as it is, and sotf-dlssg " +
            "does not add its own copy, because only one may run.$removed")
        return $remove
    }
    $what = "$($script:SfgMfgProject) $($script:SfgMfgPin.Version)"
    $pins = Get-MfgPins $MfgPins
    $target = Join-Path $Game (Get-MfgRel)
    $staged = Join-Path (Join-Path $depsDir (Get-MfgStageDirName)) $script:SfgMfgZipDll
    if ((Test-Path -LiteralPath $target -PathType Leaf) -and (Get-Sha256OfFile $target) -eq $pins.DllSha256) {
        New-Item -ItemType Directory -Path (Split-Path -Parent $staged) -Force | Out-Null
        Copy-Item -LiteralPath $target -Destination $staged -Force
        Say "$what is already here and intact; not downloaded again."
    } else {
        Write-MfgNotice $Game
        $fetchArgs = @{ Only = 'Mfg'; DepsDir = $depsDir; LocalDir = $packageRoot; FailDownloads = $FailDownloads }
        if ($MfgSourceDir) { $fetchArgs.MfgSourceDir = $MfgSourceDir }
        if ($MfgPins) { $fetchArgs.MfgPins = $MfgPins }
        & (Join-Path $scripts 'fetch-deps.ps1') @fetchArgs | Out-Host
    }
    if (-not (Test-Path -LiteralPath $staged -PathType Leaf) -or (Get-Sha256OfFile $staged) -ne $pins.DllSha256) {
        Say ("WARNING: getting $what failed (see above), so it is not installed, and frame generation runs at 2X on this RTX 40. " +
            'Everything else is installed; run install.bat again later to try once more.')
        return $remove
    }
    return @{ MfgInstall = $staged }
}

# ---------------------------------------------------------------------------
# Step 5: NVIDIA Smooth Motion

# The manifest's record of the change (driverProfile): what the uninstaller
# needs to put the profile's own value back.
function New-SmoothMotionRecord($From, $Before, [long]$Written) {
    return [ordered]@{
        tool       = [string]$From.tool
        profile    = [string]$From.profile
        exe        = [string]$From.exe
        settingId  = [string]$From.settingId
        before     = [ordered]@{ present = [bool]$Before.present; value = $Before.value; predefined = [bool]$Before.predefined }
        written    = $Written
        writtenUtc = [DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ')
    }
}

# Writes $Record into the manifest. $false, with a warning and the steps to
# restore the setting by hand, when it cannot.
function Save-SmoothMotionRecord([string]$ManifestPath, $Record) {
    try {
        Set-ManifestDriverProfile $ManifestPath $Record
        return $true
    } catch {
        Say ("WARNING: NVIDIA Smooth Motion was turned off, but the record of it could not be written into $ManifestPath " +
            "($($_.Exception.Message)); the uninstaller will not restore it. To restore it by hand: $(Get-SmoothMotionManualRestore $Record).")
        return $false
    }
}

$byHand = ('To turn it off by hand: in NVIDIA Profile Inspector, open the profile "' + $script:SfgDriverProfileName + '", set "Smooth Motion - ' +
    'Enabled APIs" (' + $script:SfgSmoothMotionSettingId + ') to 5 and click Apply changes')

# Whether to change the driver profile: -SmoothMotion Off, or a yes to the
# question. A session that cannot be asked changes nothing.
function Confirm-SmoothMotionOff($Status) {
    $g = $script:SfgGameName
    Say ("NVIDIA Smooth Motion is the NVIDIA driver's own frame generation. It can take over the game's window, even when the NVIDIA App " +
        'shows it off, and DLSS Frame Generation cannot run together with it.')
    $now = if ($Status.app -and $Status.app.present) { Format-SmoothMotionValue $Status.app } else {
        "not set, in effect $(Format-SmoothMotionValue ([pscustomobject]@{ present = $true; value = $Status.effective }))"
    }
    Write-Host "  The installer can turn it off for $g only: in the driver profile `"$($Status.profile)`", the setting"
    Write-Host ("  Smooth Motion - Enabled APIs ($($script:SfgSmoothMotionSettingId)) goes from $now to " +
        "$(Format-SmoothMotionValue ([pscustomobject]@{ present = $true; value = $Status.plan.value })).")
    Write-Host '  Other games keep their settings, and the uninstaller puts the old value back.'
    if ($SmoothMotion -eq 'Off') { return $true }
    if (-not (Test-ConsoleInput)) {
        Say ("WARNING: NVIDIA Smooth Motion was not turned off: this session cannot be asked. Run install.bat -SmoothMotion Off to do it " +
            "without the question. $byHand.")
        return $false
    }
    if (Read-Confirmation "  Turn NVIDIA Smooth Motion off for $g`?") { return $true }
    Say "NVIDIA Smooth Motion stays as it is. If frame generation does not start, run install.bat again and answer yes. $byHand."
    return $false
}

# Never throws and never fails the install: every problem is a warning.
function Invoke-SmoothMotionStep([string]$Game, $Adapters) {
    $manifestPath = Join-Path $Game $script:SfgManifestRel
    $earlier = Get-ManifestDriverProfile (Get-EarlierManifest $Game)
    if ($SmoothMotion -eq 'Keep') {
        $kept = if ($earlier) { ' The change an earlier install made stays recorded; uninstall.bat restores it.' } else { '' }
        Say "NVIDIA Smooth Motion: the driver profile is left alone (-SmoothMotion Keep).$kept"
        return
    }
    if (-not (Test-SmoothMotionGpu $Adapters) -and -not $SmoothMotionAnyGpu) { return }
    $helper = if ($DrsHelper) { $DrsHelper } else { Get-InstalledTool $Game $script:SfgDrsHelperName }
    $exe = Join-Path $Game $script:SfgGameExe
    $work = $null
    try {
        $work = New-DrsWorkDir
        $statusJson = Join-Path $work 'status.json'
        $run = Invoke-DrsHelper $helper @('smooth-motion', 'status', '--exe', $exe, '--json', $statusJson) $work
        $status = Read-DrsJson $statusJson
        if ($run.Code -ne $script:SfgDrsExit.Ok -or -not $status) {
            foreach ($line in $run.Log) { Write-Host "  $line" }
            Say "WARNING: NVIDIA Smooth Motion was not turned off: $(Get-DrsExitText $run.Code $exe). $byHand."
            return
        }
        if ($status.plan.action -ne 'write') {
            if ($earlier -and $status.app -and $status.app.present -and [long]$status.app.value -eq [long]$earlier.written -and
                [string]$status.profile -eq [string]$earlier.profile) {
                Say 'NVIDIA Smooth Motion: off for this game since an earlier install; uninstall.bat restores it.'
                return
            }
            if ($earlier) {
                Set-ManifestDriverProfile $manifestPath $null
                Say 'NVIDIA Smooth Motion: the setting an earlier install wrote was changed since, so the uninstaller will leave it alone.'
            }
            Say 'NVIDIA Smooth Motion: already off for this game; nothing to change.'
            return
        }
        if (-not (Confirm-SmoothMotionOff $status)) { return }
        $uac = Get-UacNote (Test-IsAdministrator) '  Windows now asks for administrator rights for this one change: the NVIDIA driver settings are protected.'
        if ($uac) { Write-Host $uac }
        $offJson = Join-Path $work 'off.json'
        try {
            $run = Invoke-DrsHelper $helper @('smooth-motion', 'off', '--exe', $exe, '--json', $offJson) $work -Elevate -NoElevate:$NoElevate -DeclineUac:$DrsDeclineUac
        } catch {
            Say ("WARNING: NVIDIA Smooth Motion was not turned off: $(Get-DrsStartFailure $_). Everything else is installed. If frame " +
                "generation does not start, run install.bat again and confirm the prompt. $byHand.")
            return
        }
        foreach ($line in $run.Log) { Write-Host "  $line" }
        $rec = Read-DrsJson $offJson
        $record = $null
        if ($run.Code -eq $script:SfgDrsExit.Ok -and $rec -and [string]$rec.result -eq 'written') {
            $record = New-SmoothMotionRecord $rec $rec.before ([long]$rec.written)
        } elseif ($run.Code -ne $script:SfgDrsExit.Ok) {
            # The change can be saved although the helper then failed (its read
            # back, or its result file). When the profile holds the planned
            # value now, that is our change, and the uninstaller must know it.
            $againJson = Join-Path $work 'status-again.json'
            [void](Invoke-DrsHelper $helper @('smooth-motion', 'status', '--exe', $exe, '--json', $againJson) $work)
            $again = Read-DrsJson $againJson
            if ($again -and [string]$again.profile -eq [string]$status.profile -and $again.app -and $again.app.present -and
                [long]$again.app.value -eq [long]$status.plan.value) {
                $record = New-SmoothMotionRecord $status $status.app ([long]$status.plan.value)
            }
        } else {
            Say 'NVIDIA Smooth Motion: already off for this game; nothing to change.'
            return
        }
        if (-not $record) {
            Say "WARNING: NVIDIA Smooth Motion was not turned off: $(Get-DrsExitText $run.Code $exe) (see above). Everything else is installed. $byHand."
            return
        }
        if (Save-SmoothMotionRecord $manifestPath $record) {
            Say ("NVIDIA Smooth Motion: turned off for this game (driver profile `"$($record.profile)`", " +
                "$(Format-SmoothMotionValue $record.before) -> $(Format-SmoothMotionValue ([pscustomobject]@{ present = $true; value = $record.written }))). " +
                'uninstall.bat puts it back.')
        }
    } catch {
        Say "WARNING: NVIDIA Smooth Motion was not checked: $($_.Exception.Message). Everything else is installed."
    } finally {
        if ($work -and (Test-Path -LiteralPath $work)) { Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue }
    }
}

# ---------------------------------------------------------------------------

# The game folder from the window, or $null for Cancel. Without a window (a
# session that cannot show one) '' lets Resolve-GameDir search Steam.
function Get-ChosenGameDir {
    if ($NoFolderDialog) { return '' }
    if (-not $AssumeInteractive -and -not (Test-InteractiveSession)) {
        Say 'this session cannot show the folder window, so the game folder is the one found through Steam.'
        return ''
    }
    if ($FolderPicker) {
        $pick = { param($Title, $Initial) & $FolderPicker -Mode pick -Title $Title -Initial $Initial }
        $warn = { param($Text) Say $Text; & $FolderPicker -Mode warn -Text $Text }
    } else {
        $pick = { param($Title, $Initial) Show-FolderPicker $Title $Initial }
        $warn = { param($Text) Say $Text; Show-FolderWarning $Text }
    }
    $found = Find-GameDir $SteamPath
    if ($found) {
        Say "check the game folder in the window that opened; the one found through Steam is selected ($found)."
    } else {
        Say "choose the game folder in the window that opened (the folder with $($script:SfgGameExe)); it was not found through Steam."
    }
    return Select-GameFolder $found $pick $warn
}

$code = 1
$temporaryStreamline = $null
try {
    Say "sotf-dlssg from $packageRoot"
    Assert-GameClosed
    if (-not $GameDir) {
        $chosen = Get-ChosenGameDir
        if ($null -eq $chosen) {
            Say 'cancelled: no game folder was chosen; nothing was changed.'
            Wait-BeforeClose $NoPause
            exit 1
        }
        $GameDir = $chosen
    }
    $game = Resolve-GameDir $GameDir $SteamPath
    Say "game folder: $game"
    # Before the long download, and again in dev-install.ps1.
    $foreign = Get-ForeignDxgiProblem $game
    if ($foreign) { Stop-Refused "$foreign. Nothing was installed." }
    if (Test-RedLoader $game) { Say 'RedLoader is installed. It and its mods stay as they are; sotf-dlssg does not use its files.' }

    if (-not (Test-DirWritable $game)) {
        if ($Elevated -or (Test-IsAdministrator)) {
            Stop-Refused "Windows does not let even an administrator write into $game. Check that folder's permissions. Nothing was installed."
        }
        if ($NoElevate) { Stop-Refused "this account may not write into $game, and -NoElevate forbids asking for administrator rights. Nothing was installed." }
        Say "this account may not write into $game. The installer starts again with administrator rights: confirm the Windows prompt, and follow the new window."
        try {
            $code = Invoke-ElevatedScript $PSCommandPath (Get-InstallElevationArguments $PSBoundParameters $game)
        } catch {
            Stop-Refused "the installer did not get administrator rights ($($_.Exception.Message)). Nothing was installed."
        }
        Say "the installer with administrator rights ended with exit code $code."
        exit $code
    }

    # Smart App Control blocks unsigned DLLs; with a blocked dxgi.dll the game does not start.
    $sac = $null
    try {
        $sac = (Get-ItemProperty -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Control\CI\Policy' -Name 'VerifiedAndReputablePolicyState' -ErrorAction Stop).VerifiedAndReputablePolicyState
    } catch { }
    if ($sac -eq 1) {
        Stop-Refused 'Windows Smart App Control is on. It blocks DLLs without a paid signature, such as this one, and the game would not start. Nothing was installed.'
    } elseif ($sac -eq 2) {
        Say "WARNING: Windows Smart App Control is in evaluation mode. If Windows turns it on later, the game no longer starts with sotf-dlssg; then run $(Get-InstalledTool $game 'uninstall.bat')."
    }

    $adapters = @()
    try {
        $adapters = @(Get-GpuAdapters $GpuDeviceIds)
    } catch {
        if (Test-IsRefusal $_) { throw }
        Stop-Refused "Windows did not say which GPU this PC has ($($_.Exception.Message)). Nothing was installed; restart the PC and run install.bat again."
    }
    $nvidia = @($adapters | Where-Object { $_.VendorId -eq $script:SfgNvidiaVendorId })
    foreach ($a in $nvidia) { Say "GPU: $($a.Name) (PCI $($a.Id), $(Get-GpuArchText $a))" }
    if ($nvidia.Count -eq 0) {
        Stop-Refused 'this PC has no NVIDIA GPU. DLSS Frame Generation needs an NVIDIA RTX 20, 30, 40 or 50. Nothing was installed.'
    }

    $manifest = Get-EarlierManifest $game
    if (-not $StreamlineDir) { $StreamlineDir = Get-StreamlineFolder $game }
    Say 'the Streamline DLLs are NVIDIA software; installing them means that you accept the licenses in these files:'
    foreach ($license in @(Get-ChildItem -LiteralPath $StreamlineDir -File -Filter '*license*' | Sort-Object Name)) { Write-Host "  $($license.FullName)" }

    $installArgs = @{
        GameDir       = $game
        Dll           = (Join-Path $filesDir $script:SfgDllName)
        StreamlineDir = $StreamlineDir
        Tools         = (Join-Path $filesDir $script:SfgDataDirName)
        DefaultConfig = (Join-Path $filesDir $script:SfgConfigName)
    }
    foreach ($more in @((Get-SpoofInstallArgs $game $nvidia $manifest), (Get-MfgInstallArgs $game $nvidia $manifest))) {
        foreach ($k in @($more.Keys)) { $installArgs[$k] = $more[$k] }
    }
    & (Join-Path $scripts 'dev-install.ps1') @installArgs
    $code = $LASTEXITCODE
    if ($code -eq 0) {
        Invoke-SmoothMotionStep $game $adapters
        Say 'installed. The unpacked folder and the zip can be deleted now.'
        Say "In the game, set Dynamic Resolution to DLSS in the graphics settings and click Apply: frame generation needs it."
        Say "If something goes wrong: $(Get-InstalledTool $game 'collect-logs.bat') makes a zip for a report, and $(Get-InstalledTool $game 'uninstall.bat') removes everything."
    } else {
        Say 'nothing was installed (see above).'
    }
} catch {
    $code = 1
    if (Test-IsRefusal $_) {
        Say "REFUSED: $($_.Exception.Message)"
    } else {
        Say "FAILED: $($_.Exception.Message)"
        if (Test-AccessDenied $_) { Write-AccessDeniedHint $null }
    }
} finally {
    # The copy of the installed Streamline was only the source of this run.
    if ($temporaryStreamline -and (Test-Path -LiteralPath $temporaryStreamline)) {
        Remove-Item -LiteralPath $temporaryStreamline -Recurse -Force -ErrorAction SilentlyContinue
    }
}
Wait-BeforeClose $NoPause
exit $code
