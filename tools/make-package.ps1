<#
.SYNOPSIS
  Builds the release zip sotf-dlssg-<Version>.zip.

.DESCRIPTION
  Writes <OutDir>\sotf-dlssg-<Version>\ and a zip of that folder next to it:
    install.bat            double-click to install: runs scripts\install.ps1
    docs\                  INSTALL.md, INSTALL.ru.md, CHANGELOG.md, LICENSE,
                           EXCEPTIONS.md, THIRD_PARTY_NOTICES.txt
    files\sotf-dlssg.dll   the bridge (-Dll)
    files\sotf-dlssg.ini   the default settings
    files\sotf-dlssg\      what the install puts into <game>\sotf-dlssg, so that the
                           unpacked package can be deleted afterwards:
                           uninstall.bat, collect-logs.bat, the driver-profile
                           helper sotf-dlssg-drs.exe (-DrsHelper) and scripts\
    scripts\               install.ps1 and the scripts it runs
    tools\                 uninstall.bat and collect-logs.bat for the package

  It never holds an NVIDIA DLL, a dlssg_for_sm86 file or an MFG-Unlocker file:
  install.ps1 downloads those from their authors on the user's PC. The script
  fails when the package would hold any DLL other than files\sotf-dlssg.dll, any
  program other than the helper, or a file named like one of those projects'
  (Test-RehostedFile in dev-common.ps1); when the bridge or the helper imports
  a DLL outside its allow-list; and when a document is missing.

  An existing package folder and zip of the same version are replaced.

.PARAMETER Dll
  Default: build\Release\sotf-dlssg.dll.

.PARAMETER DrsHelper
  Default: build\Release\sotf-dlssg-drs.exe.

.PARAMETER OutDir
  Default: build\package.

.PARAMETER Version
  Default: the project VERSION in CMakeLists.txt.

.EXAMPLE
  powershell -NoProfile -ExecutionPolicy Bypass -File tools\make-package.ps1
#>
param(
    [string]$Dll,
    [string]$DrsHelper,
    [string]$OutDir,
    [string]$Version
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2.0
. (Join-Path $PSScriptRoot 'dev-common.ps1')

$repo = Split-Path -Parent $PSScriptRoot
# Repository paths; each lands in docs\ under its file name.
$docs = @('docs\INSTALL.md', 'docs\INSTALL.ru.md', 'CHANGELOG.md', 'LICENSE', 'EXCEPTIONS.md', 'THIRD_PARTY_NOTICES.txt')
if (-not $Dll) { $Dll = Join-Path $repo "build\Release\$($script:SfgDllName)" }
if (-not $DrsHelper) { $DrsHelper = Join-Path $repo "build\Release\$($script:SfgDrsHelperName)" }
if (-not $OutDir) { $OutDir = Join-Path $repo 'build\package' }

try {
    foreach ($part in @(@{ What = 'bridge'; Path = $Dll }, @{ What = 'driver-profile helper'; Path = $DrsHelper })) {
        if (-not (Test-Path -LiteralPath $part.Path -PathType Leaf)) {
            throw "the $($part.What) $($part.Path) was not found. Build it first: cmake --build build --config Release"
        }
    }
    $problems = @(Test-BridgeDll $Dll)
    if (-not (Test-OurBridge $Dll)) { $problems += 'the installer would not recognise it as sotf-dlssg (the text "sotf-dlssg" is not in it)' }
    if ($problems.Count -gt 0) { throw "$Dll cannot be packaged: $($problems -join '; ')" }
    $problems = @(Test-DrsHelperExe $DrsHelper)
    if ($problems.Count -gt 0) { throw "$DrsHelper cannot be packaged: $($problems -join '; ')" }

    if (-not $Version) {
        $m = [regex]::Match([System.IO.File]::ReadAllText((Join-Path $repo 'CMakeLists.txt')), 'project\s*\(\s*\S+\s+VERSION\s+([0-9][0-9.]*)')
        if (-not $m.Success) { throw 'no project VERSION in CMakeLists.txt; pass -Version' }
        $Version = $m.Groups[1].Value
    }
    if ($Version -notmatch '^[0-9A-Za-z.\-]+$') { throw "unusable -Version '$Version'" }

    $pkg = Join-Path ([System.IO.Path]::GetFullPath($OutDir)) "sotf-dlssg-$Version"
    $zip = "$pkg.zip"
    if (Test-Path -LiteralPath $pkg) { Remove-Item -LiteralPath $pkg -Recurse -Force }
    if (Test-Path -LiteralPath $zip) { Remove-Item -LiteralPath $zip -Force }

    $forGame = "files\$($script:SfgDataDirName)"
    $copies = @(
        @((Join-Path $PSScriptRoot 'package\install.bat'), 'install.bat'),
        @($Dll, "files\$($script:SfgDllName)"),
        @((Join-Path $PSScriptRoot "package\$($script:SfgConfigName)"), "files\$($script:SfgConfigName)"),
        @($DrsHelper, "$forGame\$($script:SfgDrsHelperName)"),
        @((Join-Path $PSScriptRoot 'package\install.ps1'), 'scripts\install.ps1')
    )
    foreach ($f in @('dev-install.ps1', 'fetch-deps.ps1')) { $copies += , @((Join-Path $PSScriptRoot $f), "scripts\$f") }
    foreach ($f in $script:SfgToolBats) {
        $copies += , @((Join-Path $PSScriptRoot "package\$f"), "tools\$f")
        $copies += , @((Join-Path $PSScriptRoot "package\installed\$f"), "$forGame\$f")
    }
    # The scripts both the package and the copy in the game folder run.
    foreach ($f in @('package\uninstall.ps1', 'dev-uninstall.ps1', 'dev-common.ps1', 'collect-logs.ps1', 'collect-sysinfo.ps1')) {
        foreach ($to in @('scripts', "$forGame\$($script:SfgToolsScriptsDirName)")) {
            $copies += , @((Join-Path $PSScriptRoot $f), "$to\$(Split-Path -Leaf $f)")
        }
    }
    foreach ($f in $docs) { $copies += , @((Join-Path $repo $f), "docs\$(Split-Path -Leaf $f)") }
    foreach ($c in $copies) {
        if (-not (Test-Path -LiteralPath $c[0] -PathType Leaf)) { throw "$($c[0]) is missing; the package must carry it" }
        $to = Join-Path $pkg $c[1]
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $to) | Out-Null
        Copy-Item -LiteralPath $c[0] -Destination $to
    }

    $files = @(Get-ChildItem -LiteralPath $pkg -Recurse -File | Sort-Object FullName)
    $bad = @($files | Where-Object { Test-RehostedFile $_.FullName.Substring($pkg.Length + 1) })
    if ($bad.Count -gt 0) { throw "the package would hold files it must not: $(($bad | ForEach-Object { $_.FullName }) -join ', ')" }

    Add-Type -AssemblyName System.IO.Compression
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    [System.IO.Compression.ZipFile]::CreateFromDirectory($pkg, $zip, [System.IO.Compression.CompressionLevel]::Optimal, $true)

    Write-Host "make-package: $pkg"
    foreach ($f in $files) { Write-Host ('  {0,-44} {1,10:N0} bytes' -f $f.FullName.Substring($pkg.Length + 1), $f.Length) }
    Write-Host "  $($script:SfgDllName) SHA-256 $(Get-Sha256OfFile $Dll)"
    Write-Host "  $($script:SfgDrsHelperName) SHA-256 $(Get-Sha256OfFile $DrsHelper)"
    Write-Host "make-package: $zip ($('{0:N0}' -f (Get-Item -LiteralPath $zip).Length) bytes)"
    exit 0
} catch {
    Write-Host "make-package: FAILED: $($_.Exception.Message)"
    exit 1
}
