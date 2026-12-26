<#
.SYNOPSIS
  Removes sotf-dlssg from Sons Of The Forest.

.DESCRIPTION
  <game>\sotf-dlssg\uninstall.bat starts the copy of this script in the game
  folder (-InstalledCopy), which works on that game folder; the package's
  tools\uninstall.bat starts the package's own copy, which finds the game
  through Steam. It asks nothing. When the folder needs administrator rights, it
  starts itself again with them (Windows asks).

  scripts\dev-uninstall.ps1 does the work: after it the game folder is as it was
  before the install, and NVIDIA Smooth Motion is back when the installer had
  turned it off. The copy in the game folder then deletes itself, after the
  Enter at its end.

.PARAMETER GameDir
  The game folder (the one with SonsOfTheForest.exe).

.PARAMETER KeepData
  Keep the settings (sotf-dlssg.ini) and the logs in <game>\sotf-dlssg.

.PARAMETER NoPause
  Do not wait for Enter at the end.

.PARAMETER InstalledCopy
  Set by <game>\sotf-dlssg\uninstall.bat.

.EXAMPLE
  uninstall.bat

.EXAMPLE
  uninstall.bat -KeepData
#>
param(
    [string]$GameDir,
    [switch]$KeepData,
    [switch]$NoPause,
    [switch]$InstalledCopy,
    # Set by the script itself on the run with administrator rights.
    [switch]$Elevated,
    # For tests: never ask Windows for administrator rights; act as if they
    # were needed, without the prompt; a stand-in for the driver-profile helper;
    # a declined prompt.
    [switch]$NoElevate,
    [switch]$FakeElevation,
    [string]$DrsHelper,
    [switch]$DrsDeclineUac
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2.0
. (Join-Path $PSScriptRoot 'dev-common.ps1')

function Say([string]$Message) { Write-Host "uninstall: $Message" }

# The game folder that the copy in <game>\sotf-dlssg\scripts is in.
function Get-OwnGameDir {
    $dataDir = Split-Path -Parent $PSScriptRoot
    if ((Split-Path -Leaf $PSScriptRoot) -ne $script:SfgToolsScriptsDirName -or (Split-Path -Leaf $dataDir) -ne $script:SfgDataDirName) {
        Stop-Refused "-InstalledCopy is for the copy in <game>\$($script:SfgDataDirName)\$($script:SfgToolsScriptsDirName); this script is in $PSScriptRoot."
    }
    return Get-NormalizedPath (Split-Path -Parent $dataDir)
}

# The uninstaller's own files, after the Enter: the uninstall itself is done,
# so a problem here is only a warning.
function Remove-InstalledTools([string]$Game) {
    $dataDir = Join-Path $Game $script:SfgDataDirName
    try {
        foreach ($name in @($script:SfgToolBats) + $script:SfgDrsHelperName) {
            $path = Join-Path $dataDir $name
            if (Test-Path -LiteralPath $path -PathType Leaf) { Remove-Item -LiteralPath $path -Force }
        }
        Remove-OwnFolder (Join-Path $dataDir $script:SfgToolsScriptsDirName)
        if ((Test-Path -LiteralPath $dataDir) -and @(Get-ChildItem -LiteralPath $dataDir -Force).Count -eq 0) { Remove-Item -LiteralPath $dataDir -Force }
    } catch {
        Say "WARNING: the uninstaller could not remove itself completely ($($_.Exception.Message)). Delete the folder $dataDir by hand."
    }
}

$code = 1
$game = $null
try {
    if ($InstalledCopy) {
        $own = Get-OwnGameDir
        if ($GameDir -and -not (Test-SamePath $GameDir $own)) {
            Stop-Refused "this uninstaller belongs to $own, not to $GameDir. Nothing was changed."
        }
        $GameDir = $own
    }
    Assert-GameClosed
    $game = Resolve-GameDir $GameDir
    $fake = $FakeElevation -and -not $Elevated
    if ($fake -or -not (Test-DirWritable $game)) {
        if (-not $fake -and ($Elevated -or (Test-IsAdministrator))) {
            Stop-Refused "Windows does not let even an administrator change $game. Check that folder's permissions. Nothing was changed."
        }
        if ($NoElevate) { Stop-Refused "this account may not change $game, and -NoElevate forbids asking for administrator rights. Nothing was changed." }
        Say "this account may not change $game. The uninstaller starts again with administrator rights: confirm the Windows prompt, and follow the new window."
        try {
            $forward = Get-ForwardArguments $PSBoundParameters @{ GameDir = $game; Elevated = $true; FakeElevation = $false }
            $code = Invoke-ElevatedScript $PSCommandPath $forward -WithoutUac:$fake
        } catch {
            Stop-Refused "the uninstaller did not get administrator rights ($($_.Exception.Message)). Nothing was changed."
        }
        Say "the uninstaller with administrator rights ended with exit code $code."
        exit $code
    }
    $uninstallArgs = @{ GameDir = $game; KeepData = $KeepData; KeepTools = $InstalledCopy; NoElevate = $NoElevate; DrsDeclineUac = $DrsDeclineUac }
    if ($DrsHelper) { $uninstallArgs.DrsHelper = $DrsHelper }
    & (Join-Path $PSScriptRoot 'dev-uninstall.ps1') @uninstallArgs
    $code = $LASTEXITCODE
    if ($code -eq 0) { Say "sotf-dlssg is removed$(if ($KeepData) { '; your settings and the logs are kept' }). The game is as it was before." }
} catch {
    $code = 1
    if (Test-IsRefusal $_) {
        Say "REFUSED: $($_.Exception.Message)"
    } else {
        Say "FAILED: $($_.Exception.Message)"
        if (Test-AccessDenied $_) { Write-AccessDeniedHint $null }
    }
}
Wait-BeforeClose $NoPause
if ($InstalledCopy -and $code -eq 0) { Remove-InstalledTools $game }
exit $code
