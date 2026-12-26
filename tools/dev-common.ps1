<#
.SYNOPSIS
  Constants and helpers shared by the installer, the uninstaller, the log
  collector and the release scripts (dot-sourced).

.DESCRIPTION
  Defines functions and constants only; it changes nothing when dot-sourced.
#>

$script:SfgDllName = 'sotf-dlssg.dll'
$script:SfgDataDirName = 'sotf-dlssg'

# ---------------------------------------------------------------------------
# The game

$script:SfgGameName = 'Sons Of The Forest'
$script:SfgGameExe = 'SonsOfTheForest.exe'
# The dedicated server's program: a folder with it is refused.
$script:SfgServerExe = 'SonsOfTheForestDS.exe'
$script:SfgSteamAppId = '1326470'
# The folder Steam installs the game into, when its manifest names none.
$script:SfgSteamFolder = 'Sons Of The Forest'
# NVIDIA's own driver profile that holds SonsOfTheForest.exe, in any folder.
$script:SfgDriverProfileName = 'Sons of the Forest'

# ---------------------------------------------------------------------------
# What the install puts where (paths relative to the game folder)

# The bridge. UnityPlayer.dll loads dxgi.dll by name, so it has to have that name.
$script:SfgBridgeRel = 'dxgi.dll'
# dlssg_for_sm86 and MFG-Unlocker are both named version.dll, the name that the
# mod loader RedLoader uses next to the game's exe. Each goes into a folder of
# its own, and the bridge loads it by its full path. These two constants are the
# only place that names the folders. With '' for the first one, dlssg_for_sm86
# goes next to SonsOfTheForest.exe; a version.dll there that is not ours
# (RedLoader's, for example) then keeps it out.
$script:SfgSpoofRelDir = 'sotf-dlssg\spoof'
$script:SfgMfgRelDir = 'sotf-dlssg\mfg'
# The Streamline runtime the bridge loads.
$script:SfgSlDirName = 'sl'
$script:SfgConfigName = 'sotf-dlssg.ini'
# The record of the install, which the next install and the uninstaller read.
$script:SfgManifestRel = 'sotf-dlssg\install\manifest.json'
$script:SfgManifestSchema = 1
# The uninstaller, the log collector and the driver-profile helper in
# <game>\sotf-dlssg, and the folder there with the scripts the two run.
$script:SfgToolsScriptsDirName = 'scripts'
$script:SfgToolBats = @('uninstall.bat', 'collect-logs.bat')

# DLLs the bridge may import: present in System32 on every Windows 10/11 x64
# installation. Never VERSION.dll (a name that proxies use), the VC runtime,
# d3d11/d3d12/dxgi or d3dcompiler.
$script:SfgImportAllowList = @('KERNEL32.dll', 'USER32.dll', 'ADVAPI32.dll', 'SHELL32.dll', 'ole32.dll')
# The driver-profile helper, which may run elevated from the game folder:
# KERNEL32 only (a KnownDLL, never taken from the helper's own folder).
$script:SfgDrsHelperName = 'sotf-dlssg-drs.exe'
$script:SfgHelperImportAllowList = @('KERNEL32.dll')

# ---------------------------------------------------------------------------
# Streamline 2.14.1: streamline-sdk-v2.14.1.zip of NVIDIA's GitHub release,
# pinned by size and SHA-256 (fetch-deps.ps1 downloads it and checks both), and
# the SHA-256 of each file the install copies from the zip's bin\x64 into
# <game>\sotf-dlssg\sl: the six DLLs, which must also carry NVIDIA's
# Authenticode signature, and the two license files next to them. An upgrade
# uses the installed copy again instead of downloading the zip when every one
# of these files is there and intact (Get-StreamlineRuntimeProblem).
$script:SfgSlDlls = @('sl.interposer.dll', 'sl.common.dll', 'sl.dlss_g.dll', 'sl.reflex.dll', 'sl.pcl.dll', 'nvngx_dlssg.dll')
$script:SfgSlSignerCn = 'NVIDIA Corporation'
$script:SfgSlVersion = '2.14.1'
$script:SfgSlZipSize = 275994000
$script:SfgSlZipSha256 = '92c4d954631a1710da86ca3fa8d5034f2b9503838c95fc4ae977ae149319781b'
$script:SfgSlRuntimeSha256 = [ordered]@{
    'sl.interposer.dll'      = '8c87c9499461da561edd529aa9bf7831d67d7b94ebb1c1a5ed54ef4934e1ea4c'
    'sl.common.dll'          = '82924a8954dd671e09351c5de0eb87ad0eb25b944cc9f9ab955ca1d9950de15d'
    'sl.dlss_g.dll'          = 'f4a6b2b14dcc0b1485989e430d3b4e3a44ac1800b92ba1ad74f476e64fb2b09c'
    'sl.reflex.dll'          = '0ce9725e3e03ea9e7f81d008b57f33ee365973d2e349131c8b1c3e3378fe2db0'
    'sl.pcl.dll'             = 'f13d51cfa05f4cd514df2026049e2db8adf359221713170ad386fd499915b582'
    'nvngx_dlssg.dll'        = 'ff6e90eb78b827927dff5b4ecc6b1c870c2e9bca29ed9f48c7d348cc9e170b82'
    'nvngx_dlss.license.txt' = '3027f23ca5a46dd9cb8183fbd522983a86f64d7daac5982912bf9f214671f294'
    'reflex.license.txt'     = 'ebf83c07fb3b2939908c3795d887afde3161c89a28ba391724efc784ce1bdabe'
}

$script:Latin1 = [System.Text.Encoding]::GetEncoding(28591)
$script:Utf8NoBom = New-Object System.Text.UTF8Encoding($false)

# ---------------------------------------------------------------------------
# Errors and files

# A refusal is an expected stop with a message for the user; anything else is
# reported as an unexpected error with its script position.
function Stop-Refused([string]$Message) {
    $ex = New-Object System.Exception $Message
    $ex.Data['sfg.refusal'] = $true
    throw $ex
}

function Test-IsRefusal($ErrorRecord) {
    return [bool]$ErrorRecord.Exception.Data['sfg.refusal']
}

function Get-Sha256OfFile([string]$Path) {
    return (Get-FileHash -Algorithm SHA256 -LiteralPath $Path).Hash.ToLowerInvariant()
}

# Empty when the file carries a valid Authenticode signature whose signer's
# common name is NVIDIA Corporation; otherwise the reason.
function Get-NvidiaSignatureProblem([string]$Path) {
    $sig = Get-AuthenticodeSignature -LiteralPath $Path
    if ($sig.Status -ne 'Valid') { return "signature status $($sig.Status) ($($sig.StatusMessage))" }
    if (-not $sig.SignerCertificate) { return 'no signer certificate' }
    $cn = $sig.SignerCertificate.GetNameInfo([System.Security.Cryptography.X509Certificates.X509NameType]::SimpleName, $false)
    if ($cn -ne $script:SfgSlSignerCn) { return "signed by '$cn', not '$($script:SfgSlSignerCn)'" }
    return ''
}

# Empty when $Dir holds each file of $script:SfgSlRuntimeSha256 with its
# pinned SHA-256 and each DLL carries NVIDIA's signature, the checks a
# download gets; otherwise the first problem.
function Get-StreamlineRuntimeProblem([string]$Dir) {
    if (-not (Test-Path -LiteralPath $Dir -PathType Container)) { return "$Dir does not exist" }
    foreach ($name in $script:SfgSlRuntimeSha256.Keys) {
        $path = Join-Path $Dir $name
        if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { return "$name is missing" }
        $sha = Get-Sha256OfFile $path
        if ($sha -ne $script:SfgSlRuntimeSha256[$name]) { return "$name has SHA-256 $sha, not the pinned $($script:SfgSlRuntimeSha256[$name])" }
    }
    foreach ($name in $script:SfgSlDlls) {
        $problem = Get-NvidiaSignatureProblem (Join-Path $Dir $name)
        if ($problem) { return "$name`: $problem" }
    }
    return ''
}

function Get-NormalizedPath([string]$Path) {
    $full = [System.IO.Path]::GetFullPath($Path)
    if ($full.Length -gt 3) { $full = $full.TrimEnd('\', '/') }
    return $full
}

function Test-SamePath([string]$A, [string]$B) {
    return [string]::Equals((Get-NormalizedPath $A), (Get-NormalizedPath $B), [System.StringComparison]::OrdinalIgnoreCase)
}

# True when the error, or any exception inside it, is an access-denied
# failure: writing into a game folder under Program Files without elevation.
function Test-AccessDenied($ErrorRecord) {
    if ($ErrorRecord.CategoryInfo -and $ErrorRecord.CategoryInfo.Category -eq 'PermissionDenied') { return $true }
    $e = $ErrorRecord.Exception
    while ($e) {
        if ($e -is [System.UnauthorizedAccessException]) { return $true }
        if ($e -is [System.IO.IOException] -and ($e.HResult -band 0xFFFF) -eq 5) { return $true }
        $e = $e.InnerException
    }
    return $false
}

function Write-AccessDeniedHint([string]$GameDir) {
    Write-Host "  Windows denied access to the game folder. When $($script:SfgGameName) is under C:\Program Files (x86),"
    Write-Host '  only an elevated PowerShell may change it: open the Start menu, right-click Windows PowerShell,'
    Write-Host '  choose "Run as administrator", and run the same command again there.'
    if ($GameDir) { Write-Host "  (game folder: $GameDir)" }
}

# Where a file of the two version.dll projects goes, relative to the game folder.
function Get-SpoofRel([string]$Name) {
    if ($script:SfgSpoofRelDir) { return "$($script:SfgSpoofRelDir)\$Name" }
    return $Name
}
function Get-MfgRel { return "$($script:SfgMfgRelDir)\version.dll" }

# True when $Rel, a path a manifest names, is one the install can have
# written: the bridge, a dlssg_for_sm86 file, or a file inside
# <game>\sotf-dlssg. Anything else in a manifest is never touched.
function Test-InstalledRelPath([string]$Rel) {
    if (-not $Rel -or $Rel -match '[/:*?"<>|]' -or $Rel -match '(^|\\)\.*(\\|$)') { return $false }
    if ($Rel -ieq $script:SfgBridgeRel) { return $true }
    foreach ($name in $script:SfgSpoofNames) { if ($Rel -ieq (Get-SpoofRel $name)) { return $true } }
    return $Rel.StartsWith("$($script:SfgDataDirName)\", [System.StringComparison]::OrdinalIgnoreCase)
}

# True when $Rel (relative to the game folder) is one of the tools: a .bat file
# or the driver-profile helper directly in <game>\sotf-dlssg, or a file in its
# scripts folder.
function Test-ToolRelPath([string]$Rel) {
    foreach ($name in @($script:SfgToolBats) + $script:SfgDrsHelperName) {
        if ($Rel -ieq "$($script:SfgDataDirName)\$name") { return $true }
    }
    return $Rel -match ('^(?i:' + [regex]::Escape("$($script:SfgDataDirName)\$($script:SfgToolsScriptsDirName)\") + ')[^\\/:*?"<>|]+$')
}

# Deletes a folder of ours with everything in it. A link or junction inside is
# removed itself, never what it points to.
function Remove-OwnFolder([string]$Dir) {
    if (-not (Test-Path -LiteralPath $Dir)) { return }
    $self = Get-Item -LiteralPath $Dir -Force
    if ($self.Attributes -band [System.IO.FileAttributes]::ReparsePoint) {
        [System.IO.Directory]::Delete($self.FullName, $false)
        return
    }
    foreach ($item in @(Get-ChildItem -LiteralPath $Dir -Force)) {
        if ($item.PSIsContainer) { Remove-OwnFolder $item.FullName } else { Remove-Item -LiteralPath $item.FullName -Force }
    }
    Remove-Item -LiteralPath $Dir -Force
}

# ---------------------------------------------------------------------------
# What is in the game folder

# The version resource's ProductName, '' without one.
function Get-FileProductName([string]$Path) {
    try {
        $name = (Get-Item -LiteralPath $Path).VersionInfo.ProductName
        if ($name) { return $name.Trim() }
    } catch { }
    return ''
}

# True for a build of this project's bridge: it exports CreateDXGIFactory1 and
# holds the project's name, which it writes into its log.
function Test-OurBridge([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $false }
    try {
        if (@((Get-PeInfo $Path).Exports) -notcontains 'CreateDXGIFactory1') { return $false }
        return $script:Latin1.GetString([System.IO.File]::ReadAllBytes($Path)).Contains('sotf-dlssg')
    } catch {
        return $false
    }
}

# Empty when the game folder has no dxgi.dll or this project's; otherwise why
# the install stops there, and what the user can do. A dxgi.dll of another
# program is never replaced.
function Get-ForeignDxgiProblem([string]$GameDir) {
    $path = Join-Path $GameDir $script:SfgBridgeRel
    if (-not (Test-Path -LiteralPath $path) -or (Test-OurBridge $path)) { return '' }
    $product = Get-FileProductName $path
    if ($product -eq 'ReShade') {
        return ("ReShade is installed for this game as $path, and sotf-dlssg needs that file name itself. It was left as it is. " +
            'Choose one: (1) remove ReShade from this game with the ReShade setup program (it asks for the game and offers ' +
            '"Uninstall"); or (2) rename ReShade''s dxgi.dll in the game folder to d3d11.dll, a name ReShade also works under ' +
            '(nobody has tested it together with sotf-dlssg). Then run install.bat again')
    }
    $what = if ($product) { "It says it is `"$product`"" } else { 'It does not say which program it belongs to' }
    return ("another program's dxgi.dll is in the game folder ($path). $what. sotf-dlssg needs that file name itself and never " +
        'replaces a file it did not install. If you no longer use that program, uninstall it, or rename the file, then run install.bat again')
}

# The mod loader RedLoader: its version.dll next to the exe and its folder.
# It is only named in a message; no script here ever changes its files.
function Test-RedLoader([string]$GameDir) {
    return (Test-Path -LiteralPath (Join-Path $GameDir '_RedLoader') -PathType Container)
}

function Get-RunningGame {
    $name = [System.IO.Path]::GetFileNameWithoutExtension($script:SfgGameExe)
    return @(Get-Process -Name $name -ErrorAction SilentlyContinue)
}

# Refuses while the game runs.
function Assert-GameClosed {
    $running = @(Get-RunningGame)
    if ($running.Count -gt 0) {
        Stop-Refused ("$($script:SfgGameExe) is running (process $(($running | ForEach-Object { $_.Id }) -join ', ')). " +
            "Close $($script:SfgGameName) first.")
    }
}

# ---------------------------------------------------------------------------
# Steam discovery

# The Steam folders from the registry, then Steam's default folder
# (C:\Program Files (x86)\Steam) in case the registry has none.
function Get-SteamRoots {
    $roots = @()
    foreach ($key in @(
            @{ Path = 'HKCU:\Software\Valve\Steam'; Name = 'SteamPath' },
            @{ Path = 'HKLM:\SOFTWARE\WOW6432Node\Valve\Steam'; Name = 'InstallPath' },
            @{ Path = 'HKLM:\SOFTWARE\Valve\Steam'; Name = 'InstallPath' })) {
        try {
            $value = (Get-ItemProperty -LiteralPath $key.Path -Name $key.Name -ErrorAction Stop).($key.Name)
            if ($value) { $roots += ($value -replace '/', '\') }
        } catch {
            continue
        }
    }
    $programFilesX86 = [Environment]::GetEnvironmentVariable('ProgramFiles(x86)')
    if ($programFilesX86) {
        $default = Join-Path $programFilesX86 'Steam'
        if (-not @($roots | Where-Object { Test-SamePath $_ $default }).Count) { $roots += $default }
    }
    return $roots
}

# Library folders listed in steamapps\libraryfolders.vdf, in both the current
# format ("path" "D:\\SteamLibrary") and the pre-2021 one ("1" "D:\\SteamLibrary").
function Get-SteamLibraries([string]$SteamRoot) {
    $libraries = @($SteamRoot)
    $vdf = Join-Path $SteamRoot 'steamapps\libraryfolders.vdf'
    if (Test-Path -LiteralPath $vdf -PathType Leaf) {
        $text = [System.IO.File]::ReadAllText($vdf)
        $pattern = '(?m)^\s*"(?:path|\d+)"\s+"((?:[^"\\]|\\.)*)"\s*$'
        foreach ($m in [regex]::Matches($text, $pattern)) {
            $libraries += ($m.Groups[1].Value -replace '\\(.)', '$1')
        }
    }
    return $libraries
}

# [IO.Path]::Combine, not Join-Path: Join-Path throws for a drive that does
# not exist.
function Get-AppInstallDirName([string]$Library) {
    $acf = [IO.Path]::Combine($Library, 'steamapps', "appmanifest_$($script:SfgSteamAppId).acf")
    if (Test-Path -LiteralPath $acf -PathType Leaf) {
        $m = [regex]::Match([System.IO.File]::ReadAllText($acf), '(?m)^\s*"installdir"\s+"((?:[^"\\]|\\.)*)"')
        if ($m.Success -and $m.Groups[1].Value) { return ($m.Groups[1].Value -replace '\\(.)', '$1') }
    }
    return $script:SfgSteamFolder
}


# The libraries the last Find-GameDir could not search, as "<library> (<why>)";
# Resolve-GameDir names them when the game is not found.
$script:SfgSkippedLibraries = @()

# Why a library folder that Test-Path does not find is missing.
function Get-MissingLibraryReason([string]$Library) {
    $root = [IO.Path]::GetPathRoot($Library)
    if ($root -match '^[A-Za-z]:\\?$' -and -not (Test-Path -LiteralPath ($root.Substring(0, 2) + '\'))) {
        return "drive $($root.Substring(0, 2)) does not exist"
    }
    return 'folder not found'
}

# With -SteamPath only that Steam folder is searched; otherwise the Steam
# folders from the registry. $null when the game is not found. A library that
# cannot be searched (its drive no longer exists, or its path is not usable)
# is skipped and recorded in $script:SfgSkippedLibraries, and the search goes
# on with the next one.
function Find-GameDir([string]$SteamPath) {
    $script:SfgSkippedLibraries = @()
    $roots = if ($SteamPath) { @($SteamPath) } else { @(Get-SteamRoots) }
    foreach ($root in $roots) {
        if (-not (Test-Path -LiteralPath $root -PathType Container)) { continue }
        foreach ($library in @(Get-SteamLibraries $root)) {
            try {
                if (-not (Test-Path -LiteralPath $library -PathType Container)) {
                    $script:SfgSkippedLibraries += "$library ($(Get-MissingLibraryReason $library))"
                    continue
                }
                $candidate = [IO.Path]::Combine($library, 'steamapps', 'common', (Get-AppInstallDirName $library))
                if (-not (Get-GameFolderProblem $candidate)) { return Get-NormalizedPath $candidate }
            } catch {
                $script:SfgSkippedLibraries += "$library ($($_.Exception.Message))"
                continue
            }
        }
    }
    return $null
}

# Empty when $Dir is the game's folder; otherwise what is wrong with it.
function Get-GameFolderProblem([string]$Dir) {
    if (-not (Test-Path -LiteralPath $Dir -PathType Container)) { return "'$Dir' is not a folder" }
    if (Test-Path -LiteralPath ([IO.Path]::Combine($Dir, $script:SfgServerExe)) -PathType Leaf) {
        return ("'$Dir' is a dedicated server ($($script:SfgServerExe)). A server draws no picture, so frame generation has nothing " +
            "to do there. Install sotf-dlssg into the game itself, the folder with $($script:SfgGameExe)")
    }
    if (-not (Test-Path -LiteralPath ([IO.Path]::Combine($Dir, $script:SfgGameExe)) -PathType Leaf)) {
        return "'$Dir' has no $($script:SfgGameExe), so it is not the $($script:SfgGameName) folder"
    }
    return ''
}

# The game folder: -GameDir, or the one found through Steam (-SteamPath:
# search only that Steam folder). Refuses a folder that is not the game's.
function Resolve-GameDir([string]$GameDir, [string]$SteamPath = '') {
    if (-not $GameDir) {
        $found = Find-GameDir $SteamPath
        if (-not $found) {
            $skipped = @($script:SfgSkippedLibraries)
            $why = if ($skipped.Count) { " Skipped Steam libraries: $($skipped -join '; ')." } else { '' }
            Stop-Refused "$($script:SfgGameName) was not found in Steam's libraries.$why Pass -GameDir <the folder with $($script:SfgGameExe)>."
        }
        return $found
    }
    $problem = Get-GameFolderProblem $GameDir
    if ($problem) { Stop-Refused "$problem." }
    return Get-NormalizedPath (Resolve-Path -LiteralPath $GameDir).ProviderPath
}

# ---------------------------------------------------------------------------
# PE checks for the bridge DLL

function Get-PeInfo([string]$Path) {
    $b = [System.IO.File]::ReadAllBytes($Path)
    if ($b.Length -lt 0x40 -or $b[0] -ne 0x4D -or $b[1] -ne 0x5A) { throw 'no MZ header' }
    $pe = [BitConverter]::ToInt32($b, 0x3C)
    if ($pe -lt 0 -or $pe + 24 -gt $b.Length -or $b[$pe] -ne 0x50 -or $b[$pe + 1] -ne 0x45 -or $b[$pe + 2] -ne 0 -or $b[$pe + 3] -ne 0) {
        throw 'no PE signature'
    }
    $machine = [BitConverter]::ToUInt16($b, $pe + 4)
    $sectionCount = [BitConverter]::ToUInt16($b, $pe + 6)
    $optSize = [BitConverter]::ToUInt16($b, $pe + 20)
    $characteristics = [BitConverter]::ToUInt16($b, $pe + 22)
    $opt = $pe + 24
    $magic = [BitConverter]::ToUInt16($b, $opt)
    if ($magic -eq 0x20B) {
        $dirCountOff = $opt + 108; $dirOff = $opt + 112
        $imageBase = [BitConverter]::ToUInt64($b, $opt + 24)
    } elseif ($magic -eq 0x10B) {
        $dirCountOff = $opt + 92; $dirOff = $opt + 96
        $imageBase = [uint64][BitConverter]::ToUInt32($b, $opt + 28)
    } else {
        throw ('unknown optional header magic 0x{0:X}' -f $magic)
    }
    $sections = @()
    $s = $opt + $optSize
    for ($i = 0; $i -lt $sectionCount; $i++) {
        $o = $s + 40 * $i
        $sections += [pscustomobject]@{
            VirtualSize    = [BitConverter]::ToUInt32($b, $o + 8)
            VirtualAddress = [BitConverter]::ToUInt32($b, $o + 12)
            RawSize        = [BitConverter]::ToUInt32($b, $o + 16)
            RawPointer     = [BitConverter]::ToUInt32($b, $o + 20)
        }
    }
    $toOffset = {
        param([uint32]$Rva)
        foreach ($sec in $sections) {
            $size = [Math]::Max([uint32]$sec.VirtualSize, [uint32]$sec.RawSize)
            if ($Rva -ge $sec.VirtualAddress -and $Rva -lt $sec.VirtualAddress + $size) {
                return [int]($Rva - $sec.VirtualAddress + $sec.RawPointer)
            }
        }
        throw ('RVA 0x{0:X} is outside every section' -f $Rva)
    }
    $readName = {
        param([uint32]$Rva)
        $start = & $toOffset $Rva
        $end = $start
        while ($end -lt $b.Length -and $b[$end] -ne 0 -and $end - $start -lt 1024) { $end++ }
        return [System.Text.Encoding]::ASCII.GetString($b, $start, $end - $start)
    }
    $dirCount = [BitConverter]::ToUInt32($b, $dirCountOff)
    $dirRva = {
        param([int]$Index)
        if ($dirCount -le $Index) { return [uint32]0 }
        return [BitConverter]::ToUInt32($b, $dirOff + 8 * $Index)
    }

    $exports = @()
    $exportRva = & $dirRva 0
    if ($exportRva -ne 0) {
        $e = & $toOffset $exportRva
        $nameCount = [BitConverter]::ToUInt32($b, $e + 24)
        if ($nameCount -gt 65536) { throw 'implausible export count' }
        if ($nameCount -gt 0) {
            $names = & $toOffset ([BitConverter]::ToUInt32($b, $e + 32))
            for ($i = 0; $i -lt $nameCount; $i++) {
                $exports += & $readName ([BitConverter]::ToUInt32($b, $names + 4 * $i))
            }
        }
    }

    # IMAGE_IMPORT_DESCRIPTOR (20 bytes, Name at +12) up to an all-zero entry.
    $imports = @()
    $importRva = & $dirRva 1
    if ($importRva -ne 0) {
        $d = & $toOffset $importRva
        for ($i = 0; $i -lt 4096; $i++) {
            if ($d + 20 -gt $b.Length) { throw 'import directory runs past the end of the file' }
            $nameRva = [BitConverter]::ToUInt32($b, $d + 12)
            if ($nameRva -eq 0) { break }
            $imports += & $readName $nameRva
            $d += 20
        }
    }

    # IMAGE_DELAYLOAD_DESCRIPTOR (32 bytes, DllNameRVA at +4) up to DllNameRVA 0.
    # Attributes bit 0 clear is the old format, which stores addresses, not RVAs.
    $delayImports = @()
    $delayRva = & $dirRva 13
    if ($delayRva -ne 0) {
        $d = & $toOffset $delayRva
        for ($i = 0; $i -lt 4096; $i++) {
            if ($d + 32 -gt $b.Length) { throw 'delay-import directory runs past the end of the file' }
            $name = [uint64][BitConverter]::ToUInt32($b, $d + 4)
            if ($name -eq 0) { break }
            if (([BitConverter]::ToUInt32($b, $d) -band 1) -eq 0) { $name -= $imageBase }
            $delayImports += & $readName ([uint32]$name)
            $d += 32
        }
    }

    return [pscustomobject]@{
        Machine      = $machine
        IsDll        = ($characteristics -band 0x2000) -ne 0
        Exports      = $exports
        Imports      = $imports
        DelayImports = $delayImports
    }
}

# Problems that keep a DLL from being installed as the game's dxgi.dll: an
# empty result means it is acceptable.
function Test-BridgeDll([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return @("file not found: $Path") }
    try {
        $info = Get-PeInfo $Path
    } catch {
        return @("not a valid PE file ($($_.Exception.Message))")
    }
    $problems = @()
    if ($info.Machine -ne 0x8664) { $problems += ('not an x64 image (machine 0x{0:X})' -f $info.Machine) }
    if (-not $info.IsDll) { $problems += 'not a DLL' }
    if ($info.Exports -notcontains 'CreateDXGIFactory1') {
        $problems += 'does not export CreateDXGIFactory1; the game could not start with it as its dxgi.dll'
    }
    # -notcontains compares case-insensitively, like the loader.
    foreach ($name in @($info.Imports)) {
        if ($script:SfgImportAllowList -notcontains $name) {
            $problems += "imports $name, which is outside the allow-list ($($script:SfgImportAllowList -join ', ')); if that DLL failed to load, the game would not start"
        }
    }
    foreach ($name in @($info.DelayImports)) {
        if ($script:SfgImportAllowList -notcontains $name) {
            $problems += "delay-imports $name, which is outside the allow-list ($($script:SfgImportAllowList -join ', '))"
        }
    }
    return $problems
}
# ---------------------------------------------------------------------------
# File writes

function Move-OverTarget([string]$Temp, [string]$Target) {
    if (Test-Path -LiteralPath $Target -PathType Leaf) {
        # A plain $null would reach .NET as "" (an illegal path); no backup file.
        [System.IO.File]::Replace($Temp, $Target, [NullString]::Value)
    } else {
        [System.IO.File]::Move($Temp, $Target)
    }
}

function Copy-FileViaTemp([string]$Source, [string]$Target) {
    $temp = "$Target.new"
    if (Test-Path -LiteralPath $temp) { Remove-Item -LiteralPath $temp -Force }
    Copy-Item -LiteralPath $Source -Destination $temp -Force
    $expected = Get-Sha256OfFile $Source
    if ((Get-Sha256OfFile $temp) -ne $expected) {
        Remove-Item -LiteralPath $temp -Force
        throw "hash check of $temp failed"
    }
    Move-OverTarget $temp $Target
    return $expected
}

function Write-Utf8NoBom([string]$Path, [string]$Text) {
    [System.IO.File]::WriteAllText($Path, $Text, $script:Utf8NoBom)
}

# The install manifest, which Write-Utf8NoBom writes: read as UTF-8, not as
# Get-Content does in Windows PowerShell 5.1 (the ANSI code page), which
# garbles a game folder path with Cyrillic or other non-ASCII letters.
function Read-Manifest([string]$Path) {
    return [System.IO.File]::ReadAllText($Path, $script:Utf8NoBom) | ConvertFrom-Json
}

# The id git gives a file's content: SHA-1 over "blob <size>\0" + bytes.
function Get-GitBlobSha1([string]$Path) {
    $bytes = [System.IO.File]::ReadAllBytes($Path)
    $header = [System.Text.Encoding]::ASCII.GetBytes("blob $($bytes.Length)`0")
    $sha = [System.Security.Cryptography.SHA1]::Create()
    try {
        [void]$sha.TransformBlock($header, 0, $header.Length, $null, 0)
        [void]$sha.TransformFinalBlock($bytes, 0, $bytes.Length)
        return ([BitConverter]::ToString($sha.Hash) -replace '-', '').ToLowerInvariant()
    } finally {
        $sha.Dispose()
    }
}
# ---------------------------------------------------------------------------
# GPU architecture from the PCI device ID: a port of src/gpu_info.cpp, which
# tools\test-dev-scripts.ps1 compares this table with. Device IDs from the
# PCI ID Repository, version 2026.09.25; each range spans the lowest to the
# highest GPU-function ID of the listed chips.

$script:SfgNvidiaVendorId = 0x10DE
# GA100 (A100) is SM80; every other Ampere chip is SM86.
$script:SfgGa100First = 0x2080
$script:SfgGa100Last = 0x20FF
# The lowest Turing ID (TU102, TITAN RTX). NVIDIA IDs below it are older chips.
$script:SfgFirstTuringId = 0x1E02
$script:SfgGpuRanges = @(
    [pscustomobject]@{ First = 0x1E02; Last = 0x1FF9; Arch = 'Turing' }     # TU102, TU104, TU106, TU117
    [pscustomobject]@{ First = 0x2080; Last = 0x20FF; Arch = 'Ampere' }     # GA100
    [pscustomobject]@{ First = 0x2182; Last = 0x21D1; Arch = 'Turing' }     # TU116
    [pscustomobject]@{ First = 0x2200; Last = 0x223F; Arch = 'Ampere' }     # GA102
    [pscustomobject]@{ First = 0x2414; Last = 0x25FB; Arch = 'Ampere' }     # GA103, GA104, GA106, GA107
    [pscustomobject]@{ First = 0x2681; Last = 0x28F8; Arch = 'Ada' }        # AD102, AD103, AD104, AD106, AD107
    [pscustomobject]@{ First = 0x2B85; Last = 0x2DF9; Arch = 'Blackwell' }  # GB202, GB203, GB206, GB207
    [pscustomobject]@{ First = 0x2F04; Last = 0x2F58; Arch = 'Blackwell' }  # GB205
)

# NonNvidia, OlderNvidia, Turing, Ampere, Ada, Blackwell or Unknown (an
# NVIDIA ID above Turing that the table does not know).
function Get-GpuArch([int]$VendorId, [int]$DeviceId) {
    if ($VendorId -ne $script:SfgNvidiaVendorId) { return 'NonNvidia' }
    foreach ($r in $script:SfgGpuRanges) {
        if ($DeviceId -ge $r.First -and $DeviceId -le $r.Last) { return $r.Arch }
    }
    if ($DeviceId -lt $script:SfgFirstTuringId) { return 'OlderNvidia' }
    return 'Unknown'
}

# An SM86 Ampere chip (GA102 to GA107, desktop and laptop, the RTX 2050
# included, which is a GA107): the GPUs dlssg_for_sm86 is for.
function Test-AmpereSm86([int]$VendorId, [int]$DeviceId) {
    return (Get-GpuArch $VendorId $DeviceId) -eq 'Ampere' -and
        ($DeviceId -lt $script:SfgGa100First -or $DeviceId -gt $script:SfgGa100Last)
}

# TU102, TU104 and TU106, the Turing dies with tensor cores (TITAN RTX
# 0x1E02 to the last TU106 ID 0x1F76; TU117 starts at 0x1F81, TU116 at
# 0x2182), and the name rule: as kTensorTuringFirst, kTensorTuringLast and
# kRtxNameToken in src/gpu_info.cpp.
$script:SfgTensorTuringFirst = 0x1E02
$script:SfgTensorTuringLast = 0x1F76
$script:SfgRtxNameToken = 'RTX'

# An RTX-class Turing chip (GeForce RTX 20, TITAN RTX, Quadro RTX, desktop
# and laptop): a TU102..TU106 device ID AND "RTX" in the adapter name (any
# case). That keeps out TU116 and TU117 (GTX 16, MX, T-series) by the ID and
# the GTX cards on TU106 (GTX 1660 SUPER 10DE:1F09, GTX 1650 10DE:1F0A) by
# the name; none of them has tensor cores or DLSS.
function Test-TuringRtx([int]$VendorId, [int]$DeviceId, [string]$Name) {
    if ((Get-GpuArch $VendorId $DeviceId) -ne 'Turing') { return $false }
    if ($DeviceId -lt $script:SfgTensorTuringFirst -or $DeviceId -gt $script:SfgTensorTuringLast) { return $false }
    return "$Name".ToUpperInvariant().Contains($script:SfgRtxNameToken)
}

# What the GPU is for dlssg_for_sm86, as SpoofGpuOf in src/gpu_info.cpp:
# AmpereSm86 (RTX 30, RTX 2050), TuringRtx (RTX 20, experimental: the
# spoof's README says 0.3.1 and newer run there with the same dlssg_sm86.ini)
# or None. tests/gpu_cases.txt holds the cases both sides check.
function Get-SpoofGpu([int]$VendorId, [int]$DeviceId, [string]$Name) {
    if (Test-AmpereSm86 $VendorId $DeviceId) { return 'AmpereSm86' }
    if (Test-TuringRtx $VendorId $DeviceId $Name) { return 'TuringRtx' }
    return 'None'
}

# The vendor and device ID in a PNPDeviceID such as
# PCI\VEN_10DE&DEV_2206&SUBSYS_38971462&REV_A1\...; $null without them.
function ConvertFrom-PnpDeviceId([string]$PnpDeviceId) {
    $m = [regex]::Match("$PnpDeviceId", '(?i)VEN_([0-9A-F]{4})&DEV_([0-9A-F]{4})')
    if (-not $m.Success) { return $null }
    return [pscustomobject]@{
        VendorId = [Convert]::ToInt32($m.Groups[1].Value, 16)
        DeviceId = [Convert]::ToInt32($m.Groups[2].Value, 16)
    }
}

# Only for the installer's text: a TU102, TU104 or TU106 device ID whose name
# says neither RTX nor GTX or CMP (the TU106 cards without tensor cores). That
# is most likely an RTX 20 that Windows does not name yet ("Microsoft Basic
# Display Adapter" before the NVIDIA driver is installed), or a Tesla T4. It
# still gets no dlssg_for_sm86 (Get-SpoofGpu decides that).
function Test-TuringTensorIdWithoutRtxName($Adapter) {
    if ($Adapter.Arch -ne 'Turing' -or $Adapter.SpoofGpu -eq 'TuringRtx') { return $false }
    if ($Adapter.DeviceId -lt $script:SfgTensorTuringFirst -or $Adapter.DeviceId -gt $script:SfgTensorTuringLast) { return $false }
    return "$($Adapter.Name)" -notmatch '(?i)GTX|CMP'
}

function New-GpuAdapter([int]$VendorId, [int]$DeviceId, [string]$Name) {
    return [pscustomobject]@{
        VendorId = $VendorId
        DeviceId = $DeviceId
        Id       = '{0:X4}:{1:X4}' -f $VendorId, $DeviceId
        Name     = $Name
        Arch     = Get-GpuArch $VendorId $DeviceId
        Sm86     = [bool](Test-AmpereSm86 $VendorId $DeviceId)
        SpoofGpu = Get-SpoofGpu $VendorId $DeviceId $Name
    }
}

# How the installer names an adapter's GPU class.
function Get-GpuArchText($Adapter) {
    switch ($Adapter.Arch) {
        'Ampere' { if ($Adapter.Sm86) { return 'RTX 30 or RTX 2050 (Ampere SM86)' } else { return 'Ampere SM80 (A100)' } }
        'Ada' { return 'RTX 40, Ada' }
        'Blackwell' { return 'RTX 50, Blackwell' }
        'Turing' {
            if ($Adapter.SpoofGpu -eq 'TuringRtx') { return 'RTX 20, Turing with tensor cores' }
            if (Test-TuringTensorIdWithoutRtxName $Adapter) { return 'Turing TU102, TU104 or TU106 whose name does not say RTX' }
            return 'GTX 16, MX or T-series, Turing without tensor cores'
        }
        'OlderNvidia' { return 'older than RTX 20' }
    }
    return 'not in this installer''s GPU table'
}

# Every display adapter, from the PNPDeviceID and the name of each
# Win32_VideoController. $DeviceIds ('VVVV:DDDD' PCI IDs in hex, one per
# adapter, or 'VVVV:DDDD=name' with the name Windows would report; "a,b"
# counts as two) replaces that query, for tests on a PC whose own GPU does
# not matter.
function Get-GpuAdapters([string[]]$DeviceIds) {
    $adapters = @()
    $ids = @($DeviceIds | ForEach-Object { "$_" -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    if ($ids.Count -gt 0) {
        foreach ($id in $ids) {
            if ($id -notmatch '^([0-9A-Fa-f]{4}):([0-9A-Fa-f]{4})(?:=(.+))?$') {
                Stop-Refused "-GpuDeviceIds '$id' is not a PCI vendor:device ID such as 10DE:2206 (or 10DE:2206=its name)."
            }
            $name = if ($Matches[3]) { $Matches[3].Trim() } else { 'an adapter from -GpuDeviceIds' }
            $adapters += New-GpuAdapter ([Convert]::ToInt32($Matches[1], 16)) ([Convert]::ToInt32($Matches[2], 16)) $name
        }
        return $adapters
    }
    foreach ($vc in @(Get-CimInstance -ClassName Win32_VideoController -ErrorAction Stop)) {
        $pci = ConvertFrom-PnpDeviceId ([string]$vc.PNPDeviceID)
        if ($pci) { $adapters += New-GpuAdapter $pci.VendorId $pci.DeviceId ([string]$vc.Name) }
    }
    return $adapters
}

# ---------------------------------------------------------------------------
# dlssg_for_sm86: exactly two files of commit 9621db5 of
# sdli1995/dlssg_for_sm86, the files of its tag 0.3.5. The GitHub contents
# API lists both as plain git blobs at that commit (version.dll 30021920
# bytes, not a Git LFS pointer; the repository has no .gitattributes), so
# raw.githubusercontent.com/<repository>/<commit>/<name> serves them. Never
# the repository archive, which holds archive/0.1.0/version.dll (flagged by
# Defender), and nothing under alternatives/.

$script:SfgSpoofProject = 'dlssg_for_sm86'
$script:SfgSpoofVersion = '0.3.5'
$script:SfgSpoofRepository = 'sdli1995/dlssg_for_sm86'
$script:SfgSpoofCommit = '9621db573e07ed54f50c15bbb585ed9a7bdfac28'
$script:SfgSpoofNames = @('version.dll', 'dlssg_sm86.ini')
# Where it writes its logs, next to the game's exe (or next to its own DLL).
$script:SfgSpoofDataDirName = 'dlssg_sm86'
# The folder under deps\ that fetch-deps.ps1 stages the files in.
$script:SfgSpoofDirName = "dlssg_for_sm86-$($script:SfgSpoofVersion)"

function Get-SpoofUrl([string]$Name) {
    return "https://raw.githubusercontent.com/$($script:SfgSpoofRepository)/$($script:SfgSpoofCommit)/$Name"
}

# Name -> { gitSha1, sha256 ($null: not pinned), size ($null: not pinned) }.
# $PinsFile, for tests only, gives other pins for local fixture files as JSON:
# {"version.dll": {"gitSha1": "...", "sha256": "...", "size": 123}, ...}.
function Get-SpoofPins([string]$PinsFile) {
    $pins = [ordered]@{}
    if (-not $PinsFile) {
        $pins['version.dll'] = [pscustomobject]@{
            gitSha1 = 'efd92261f2b74e0a0fb927d74bce7a1c0c2413f7'
            sha256  = 'c3934a09399f022504227c72df0bf8c0de55f9a08880dddde898c5262cefa838'
            size    = [long]30021920
        }
        $pins['dlssg_sm86.ini'] = [pscustomobject]@{ gitSha1 = '2c97d64f2239b7d511f7d0a36c16e149dd3329f6'; sha256 = $null; size = [long]3548 }
        return $pins
    }
    if (-not (Test-Path -LiteralPath $PinsFile -PathType Leaf)) { Stop-Refused "-SpoofPins file not found: $PinsFile" }
    $json = [System.IO.File]::ReadAllText($PinsFile) | ConvertFrom-Json
    foreach ($name in $script:SfgSpoofNames) {
        $p = $json.PSObject.Properties[$name]
        if (-not $p -or -not $p.Value.PSObject.Properties['gitSha1'] -or -not $p.Value.gitSha1) {
            Stop-Refused "-SpoofPins $PinsFile has no gitSha1 for $name."
        }
        $v = $p.Value
        $sha256 = $null
        if ($v.PSObject.Properties['sha256'] -and $v.sha256) { $sha256 = ([string]$v.sha256).ToLowerInvariant() }
        $size = $null
        if ($v.PSObject.Properties['size'] -and $null -ne $v.size) { $size = [long]$v.size }
        $pins[$name] = [pscustomobject]@{ gitSha1 = ([string]$v.gitSha1).ToLowerInvariant(); sha256 = $sha256; size = $size }
    }
    return $pins
}

# Empty when the file matches its pins (size, git blob SHA-1, SHA-256);
# otherwise the first mismatch.
function Get-SpoofFileProblem([string]$Path, $Pin) {
    $name = Split-Path -Leaf $Path
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return "$name is missing" }
    $size = (Get-Item -LiteralPath $Path).Length
    if ($null -ne $Pin.size -and $size -ne $Pin.size) { return "$name is $size bytes, expected $($Pin.size) bytes" }
    $git = Get-GitBlobSha1 $Path
    if ($git -ne $Pin.gitSha1) { return "$name has git blob SHA-1 $git, expected $($Pin.gitSha1)" }
    if ($Pin.sha256) {
        $sha = Get-Sha256OfFile $Path
        if ($sha -ne $Pin.sha256) { return "$name has SHA-256 $sha, expected $($Pin.sha256)" }
    }
    return ''
}

# ---------------------------------------------------------------------------
# MFG-Unlocker (github.com/dashdogy/MFG-Unlocker, by dashdogy; MIT code plus
# Intel XeSS-derived data under Intel's terms). NVIDIA allows DLSS-G 2X only
# on RTX 40 and enables 3X/4X on RTX 50; MFG-Unlocker lifts that by patching
# NVIDIA's DLSS-G code in memory. On a PC whose NVIDIA GPUs are all RTX 40,
# the package install downloads the pinned release asset from its author's
# GitHub (never re-hosted), checks the zip's size and SHA-256 and the
# SHA-256 of MFGUnlocker.dll inside it, and puts that DLL into
# <game>\sotf-dlssg\mfg\version.dll, where the bridge loads it by full path
# (src/mfg_loader.h). A failed download or a mismatch skips it, and the rest
# is installed (2X stays).
#
# The pin: release v1.5.0-hotfix.1, which is release 1.5.0 plus only the fix
# for the video memory that was lost each time frame generation was set up
# again (upstream PR #80); the zip from the release and the DLL from its
# SHA256SUMS.txt. src/mfg_loader.h (kMfgPin) holds the same version and DLL
# hash; tools\test-dev-scripts.ps1 (MP0) checks that both agree, so a later
# release is this line and kMfgPin. An installed copy of an earlier pin that
# the manifest records as ours is replaced on the next install.
$script:SfgMfgPin = [pscustomobject]@{ Version = '1.5.0-hotfix.1'; ZipSize = [long]3093604; ZipSha256 = '7498a5363bc6f3dca9ad9bdb22fe3c9948831ca213a483deb78ee18015c5f2f8'; DllSha256 = '4ac118f5cbb13a556c84979c2a2d2210a756dce172a9425ff62d870694747a2e' }
$script:SfgMfgProject = 'MFG-Unlocker'
$script:SfgMfgRepository = 'dashdogy/MFG-Unlocker'
# The DLL in the release zip, and where the install puts it: version.dll is
# one of MFG-Unlocker's proxy names (it takes its exports from its file name),
# in a folder where nothing binds it by name.
$script:SfgMfgZipDll = 'MFGUnlocker.dll'
# MFG-Unlocker's proxy names in 1.5.0 and its hotfix (source/native/proxy_exports.txt), and
# the names of its earlier and split builds; a copy the user installed next
# to the game's exe (or in an ASI loader's folder) has one of them.
$script:SfgMfgProxyNames = @('version.dll', 'dinput8.dll', 'winmm.dll', 'd3d9.dll', 'd3d10.dll', 'd3d11.dll', 'd3d12.dll', 'dxgi.dll',
    'dsound.dll', 'wininet.dll', 'winhttp.dll', 'binkw64.dll', 'bink2w64.dll', 'xinput1_1.dll', 'xinput1_2.dll', 'xinput1_3.dll',
    'xinput1_4.dll', 'xinput9_1_0.dll', 'xinputuap.dll')
$script:SfgMfgLegacyNames = @('MFGUnlocker.dll', 'RTXMFG.dll', 'RTXMFGCore.dll', 'RTX40MFG.asi', 'RTX40MFGCore.dll', 'RTX40MFG-Universal.asi',
    'RTX30MFG.asi', 'RTX30MFGCore.dll', 'RTX30FGCore.dll', 'RTX30FG3xCore.dll')
$script:SfgMfgQueryExport = 'MfgUnlockSingleModuleQuery'
# What MFG-Unlocker itself writes (its source at tag v1.5.0): settings and
# status next to the game's exe (unified_control_paths.h, overlay_platform.cpp)
# and its log in %TEMP% (diagnostic_paths.h, patcher.cpp), named by Get-MfgLogStem.
$script:SfgMfgGameFiles = @('RTXMFG-Universal.json', 'RTXMFG-Universal.status.json', 'RTX40MFG-UI.ini', 'RTX40MFG-UI-layout.ini')
$script:SfgMfgTempSuffixes = @('.log', '.previous.log', '-intervals.csv')

function Get-MfgTag { return "v$($script:SfgMfgPin.Version)" }
function Get-MfgAsset { return "MFGUnlocker-v$($script:SfgMfgPin.Version).zip" }
function Get-MfgUrl { return "https://github.com/$($script:SfgMfgRepository)/releases/download/$(Get-MfgTag)/$(Get-MfgAsset)" }
# The folder under deps\ that fetch-deps.ps1 stages MFGUnlocker.dll in.
function Get-MfgStageDirName { return "mfg-unlocker-$($script:SfgMfgPin.Version)" }

# { ZipSize, ZipSha256, DllSha256 }: the pin, or for tests only the pins of a
# local fixture zip from $PinsFile, JSON {"zipSize": 1, "zipSha256": "...", "dllSha256": "..."}.
function Get-MfgPins([string]$PinsFile) {
    if (-not $PinsFile) {
        return [pscustomobject]@{ ZipSize = $script:SfgMfgPin.ZipSize; ZipSha256 = $script:SfgMfgPin.ZipSha256; DllSha256 = $script:SfgMfgPin.DllSha256 }
    }
    if (-not (Test-Path -LiteralPath $PinsFile -PathType Leaf)) { Stop-Refused "-MfgPins file not found: $PinsFile" }
    $json = [System.IO.File]::ReadAllText($PinsFile) | ConvertFrom-Json
    foreach ($k in @('zipSize', 'zipSha256', 'dllSha256')) {
        if (-not $json.PSObject.Properties[$k] -or $null -eq $json.$k) { Stop-Refused "-MfgPins $PinsFile has no $k." }
    }
    return [pscustomobject]@{ ZipSize = [long]$json.zipSize; ZipSha256 = ([string]$json.zipSha256).ToLowerInvariant(); DllSha256 = ([string]$json.dllSha256).ToLowerInvariant() }
}

# MFG-Unlocker's log name for an exe, without the suffix: "RTXMFG-", the exe's
# file name without extension (lower case, at most 40 characters, anything
# but a-z, 0-9, - and _ as _), "-" and 16 hex digits of the FNV-1a 64 hash of
# the exe's full path, UTF-16 units with A-Z lowered and / as \.
function Get-MfgLogStem([string]$ExePath) {
    Add-Type -AssemblyName System.Numerics
    $mask = [System.Numerics.BigInteger]::Pow(2, 64)
    $hash = [System.Numerics.BigInteger]::Parse('14695981039346656037')
    $prime = [System.Numerics.BigInteger]::Parse('1099511628211')
    foreach ($ch in $ExePath.ToCharArray()) {
        $c = [int]$ch
        if ($c -eq 0x2F) { $c = 0x5C }
        if ($c -ge 0x41 -and $c -le 0x5A) { $c += 0x20 }
        $hash = [System.Numerics.BigInteger]::op_ExclusiveOr($hash, [System.Numerics.BigInteger]$c)
        $hash = [System.Numerics.BigInteger]::Remainder([System.Numerics.BigInteger]::Multiply($hash, $prime), $mask)
    }
    $leaf = ($ExePath -split '[\\/]')[-1]
    $dot = $leaf.LastIndexOf('.')
    $stem = if ($dot -gt 0) { $leaf.Substring(0, $dot) } else { $leaf }
    if ($stem.Length -gt 40) { $stem = $stem.Substring(0, 40) }
    $clean = -join @($stem.ToCharArray() | ForEach-Object {
            $c = [int]$_
            if ($c -ge 0x41 -and $c -le 0x5A) { $c += 0x20 }
            $ch = [char]$c
            if (($c -ge 0x61 -and $c -le 0x7A) -or ($c -ge 0x30 -and $c -le 0x39) -or $ch -eq '-' -or $ch -eq '_') { $ch } else { '_' }
        })
    return 'RTXMFG-{0}-{1}' -f $clean, $hash.ToString('X16').TrimStart('0').PadLeft(16, '0')
}

# MFG-Unlocker's own files for the game in $GameDir: its settings next to
# the game's exe and its logs in $TempDir (default: this process's %TEMP%); existing
# or not.
function Get-MfgOwnFiles([string]$GameDir, [string]$TempDir) {
    if (-not $TempDir) { $TempDir = [System.IO.Path]::GetTempPath() }
    $files = @($script:SfgMfgGameFiles | ForEach-Object { Join-Path $GameDir $_ })
    $stem = Get-MfgLogStem (Join-Path $GameDir $script:SfgGameExe)
    $files += @($script:SfgMfgTempSuffixes | ForEach-Object { Join-Path $TempDir "$stem$_" })
    return $files
}

# True when the PE file exports MfgUnlockSingleModuleQuery; false for a file
# that is not a readable PE file.
function Test-MfgExport([string]$Path) {
    try {
        return @((Get-PeInfo $Path).Exports) -contains $script:SfgMfgQueryExport
    } catch {
        return $false
    }
}

# The copies of MFG-Unlocker the user installed for this game: a proxy name
# next to the game's exe that exports MfgUnlockSingleModuleQuery, and the names of
# its builds next to the game's exe and in the folders ASI loaders read (plugins,
# scripts, asi). Ours in <game>\sotf-dlssg\mfg is not one of them.
function Find-UserMfgCopies([string]$GameDir) {
    $found = @()
    foreach ($name in $script:SfgMfgProxyNames) {
        $path = Join-Path $GameDir $name
        if ((Test-Path -LiteralPath $path -PathType Leaf) -and (Test-MfgExport $path)) { $found += $path }
    }
    foreach ($dir in @('', 'plugins', 'scripts', 'asi')) {
        foreach ($name in $script:SfgMfgLegacyNames) {
            $path = if ($dir) { Join-Path (Join-Path $GameDir $dir) $name } else { Join-Path $GameDir $name }
            if (Test-Path -LiteralPath $path -PathType Leaf) { $found += $path }
        }
    }
    return $found
}

# ---------------------------------------------------------------------------
# The package's re-host guard: make-package.ps1 refuses a
# package with any of these. $Rel is a path in the package; its only
# binaries are this project's own, files\sotf-dlssg.dll and the driver-profile
# helper files\sotf-dlssg\sotf-dlssg-drs.exe, and nothing of NVIDIA,
# dlssg_for_sm86 or MFG-Unlocker is ever in it (the install downloads them
# from their authors).
function Test-RehostedFile([string]$Rel) {
    $leaf = ($Rel -split '[\\/]')[-1]
    if ($leaf -match '(?i)\.dll$' -and $Rel -ine 'files\sotf-dlssg.dll') { return $true }
    if ($leaf -match '(?i)\.exe$' -and $Rel -ine "files\$($script:SfgDataDirName)\$($script:SfgDrsHelperName)") { return $true }
    if ($leaf -match '(?i)\.asi$') { return $true }
    return $leaf -match '(?i)^(nvngx|sl\.|dlssg_sm86|mfgunlocker|rtxmfg|rtx[34]0mfg|rtx30fg)'
}

# Problems that keep a file from being the driver-profile helper the package
# ships: an x64 executable (not a DLL) that imports nothing outside
# $script:SfgHelperImportAllowList. Empty when it is acceptable.
function Test-DrsHelperExe([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return @("file not found: $Path") }
    try {
        $info = Get-PeInfo $Path
    } catch {
        return @("not a valid PE file ($($_.Exception.Message))")
    }
    $problems = @()
    if ($info.Machine -ne 0x8664) { $problems += ('not an x64 image (machine 0x{0:X})' -f $info.Machine) }
    if ($info.IsDll) { $problems += 'a DLL, not a program' }
    foreach ($name in @($info.Imports) + @($info.DelayImports)) {
        if ($script:SfgHelperImportAllowList -notcontains $name) {
            $problems += "imports $name, which is outside the helper's allow-list ($($script:SfgHelperImportAllowList -join ', '))"
        }
    }
    return $problems
}

# ---------------------------------------------------------------------------
# Elevation for the package's install.ps1 and uninstall.ps1: a game under
# C:\Program Files (x86) can be changed only with administrator rights.

# True when this account may create files in $Dir: a probe file is created
# and deleted again.
function Test-DirWritable([string]$Dir) {
    $probe = Join-Path $Dir (".sotf-dlssg-write-test-{0}.tmp" -f $PID)
    try {
        [System.IO.File]::WriteAllBytes($probe, [byte[]]@())
    } catch {
        if (Test-AccessDenied $_) { return $false }
        throw
    }
    Remove-Item -LiteralPath $probe -Force
    return $true
}

function Test-IsAdministrator {
    $principal = New-Object System.Security.Principal.WindowsPrincipal ([System.Security.Principal.WindowsIdentity]::GetCurrent())
    return $principal.IsInRole([System.Security.Principal.WindowsBuiltInRole]::Administrator)
}

# One argument as Windows command-line text, quoted the way
# CommandLineToArgvW reads it back.
function ConvertTo-CommandLineArg([string]$Arg) {
    if ($Arg.Length -gt 0 -and $Arg -notmatch '[\s"]') { return $Arg }
    $text = [regex]::Replace($Arg, '(\\*)"', '$1$1\"')
    $text = [regex]::Replace($text, '(\\+)$', '$1$1')
    return '"' + $text + '"'
}

# A script's bound parameters ($PSBoundParameters) as arguments to pass on,
# with the values in $Set added or replaced. Arrays go as "a,b".
function Get-ForwardArguments($Bound, [hashtable]$Set) {
    $values = [ordered]@{}
    foreach ($k in @($Bound.Keys)) { $values[$k] = $Bound[$k] }
    foreach ($k in @($Set.Keys)) { $values[$k] = $Set[$k] }
    $list = @()
    foreach ($k in @($values.Keys)) {
        $v = $values[$k]
        if ($null -eq $v) { continue }
        if ($v -is [System.Management.Automation.SwitchParameter] -or $v -is [bool]) {
            if ([bool]$v) { $list += "-$k" }
            continue
        }
        $list += "-$k"
        if ($v -is [array]) { $list += (@($v) -join ',') } else { $list += [string]$v }
    }
    return $list
}

# ---------------------------------------------------------------------------
# The folder picker of install.bat: without -GameDir the user chooses the
# game folder in a window, before anything is changed or downloaded. The
# picker is Explorer's own (IFileOpenDialog with FOS_PICKFOLDERS, through
# the C# shim below, owned by the console window so that it opens in front);
# when that cannot be shown, WinForms' FolderBrowserDialog.

$script:SfgFolderPickerTitle = "sotf-dlssg: choose the $($script:SfgGameName) folder (the one with $($script:SfgGameExe))"

$script:SfgFolderPickerShim = @'
using System;
using System.Runtime.InteropServices;

namespace SotfDlssg {
    public static class FolderPicker {
        [ComImport, Guid("DC1C5A9C-E88A-4dde-A5A1-60F82A20AEF7")]
        private class FileOpenDialogClass { }

        [ComImport, Guid("42f85136-db7e-439c-85f1-e4075d135fc8"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
        private interface IFileOpenDialog {
            [PreserveSig] int Show(IntPtr parent);
            void SetFileTypes(uint count, IntPtr filters);
            void SetFileTypeIndex(uint index);
            void GetFileTypeIndex(out uint index);
            void Advise(IntPtr events, out uint cookie);
            void Unadvise(uint cookie);
            void SetOptions(uint options);
            void GetOptions(out uint options);
            void SetDefaultFolder(IShellItem item);
            void SetFolder(IShellItem item);
            void GetFolder(out IShellItem item);
            void GetCurrentSelection(out IShellItem item);
            void SetFileName([MarshalAs(UnmanagedType.LPWStr)] string name);
            void GetFileName([MarshalAs(UnmanagedType.LPWStr)] out string name);
            void SetTitle([MarshalAs(UnmanagedType.LPWStr)] string title);
            void SetOkButtonLabel([MarshalAs(UnmanagedType.LPWStr)] string text);
            void SetFileNameLabel([MarshalAs(UnmanagedType.LPWStr)] string label);
            void GetResult(out IShellItem item);
            void AddPlace(IShellItem item, int placement);
            void SetDefaultExtension([MarshalAs(UnmanagedType.LPWStr)] string extension);
            void Close(int hr);
            void SetClientGuid(ref Guid guid);
            void ClearClientData();
            void SetFilter(IntPtr filter);
            void GetResults(out IntPtr items);
            void GetSelectedItems(out IntPtr items);
        }

        [ComImport, Guid("43826D1E-E718-42EE-BC55-A1E261C37BFE"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
        private interface IShellItem {
            void BindToHandler(IntPtr bindContext, ref Guid handler, ref Guid iid, out IntPtr result);
            void GetParent(out IShellItem parent);
            void GetDisplayName(uint form, [MarshalAs(UnmanagedType.LPWStr)] out string name);
            void GetAttributes(uint mask, out uint attributes);
            void Compare(IShellItem other, uint hint, out int order);
        }

        [DllImport("shell32.dll", CharSet = CharSet.Unicode, PreserveSig = false)]
        private static extern void SHCreateItemFromParsingName(string path, IntPtr bindContext,
            [MarshalAs(UnmanagedType.LPStruct)] Guid iid, [MarshalAs(UnmanagedType.Interface)] out IShellItem item);

        [DllImport("kernel32.dll")]
        public static extern IntPtr GetConsoleWindow();

        private const uint FOS_NOCHANGEDIR = 0x8;
        private const uint FOS_PICKFOLDERS = 0x20;
        private const uint FOS_FORCEFILESYSTEM = 0x40;
        private const uint FOS_PATHMUSTEXIST = 0x800;
        private const uint SIGDN_FILESYSPATH = 0x80058000;
        private const int HRESULT_CANCELLED = unchecked((int)0x800704C7);
        // This PC.
        private const string ComputerFolder = "::{20D04FE0-3AEA-1069-A2D8-08002B30309D}";

        private static IShellItem Item(string path) {
            IShellItem item;
            SHCreateItemFromParsingName(path, IntPtr.Zero, typeof(IShellItem).GUID, out item);
            return item;
        }

        // The chosen folder, or null for Cancel. selected is preselected (the
        // dialog opens in its parent with its name filled in); without one
        // the dialog opens at This PC. Throws when the dialog cannot be shown.
        public static string Pick(string title, string selected) {
            IFileOpenDialog dialog = (IFileOpenDialog)new FileOpenDialogClass();
            try {
                uint options;
                dialog.GetOptions(out options);
                dialog.SetOptions(options | FOS_PICKFOLDERS | FOS_FORCEFILESYSTEM | FOS_PATHMUSTEXIST | FOS_NOCHANGEDIR);
                dialog.SetTitle(title);
                bool placed = false;
                if (!string.IsNullOrEmpty(selected)) {
                    try {
                        string trimmed = selected.TrimEnd('\\');
                        string parent = System.IO.Path.GetDirectoryName(trimmed);
                        if (!string.IsNullOrEmpty(parent)) {
                            dialog.SetFolder(Item(parent));
                            dialog.SetFileName(System.IO.Path.GetFileName(trimmed));
                            placed = true;
                        }
                    } catch (Exception) {
                    }
                }
                if (!placed) {
                    try {
                        dialog.SetFolder(Item(ComputerFolder));
                    } catch (Exception) {
                    }
                }
                int hr = dialog.Show(GetConsoleWindow());
                if (hr == HRESULT_CANCELLED) return null;
                if (hr != 0) Marshal.ThrowExceptionForHR(hr);
                IShellItem result;
                dialog.GetResult(out result);
                string path;
                result.GetDisplayName(SIGDN_FILESYSPATH, out path);
                return path;
            } finally {
                Marshal.ReleaseComObject(dialog);
            }
        }
    }
}
'@

# Compiles the shim once per process (Windows PowerShell 5.1 compiles C# 5).
function Initialize-FolderPickerShim {
    if ('SotfDlssg.FolderPicker' -as [type]) { return }
    Add-Type -TypeDefinition $script:SfgFolderPickerShim -Language CSharp
}

# True when this PowerShell can show a window to the user: an interactive
# session whose input is not redirected, a host not started with
# -NonInteractive, and a console window to own the dialog.
function Test-InteractiveSession {
    if (-not [Environment]::UserInteractive) { return $false }
    try { if ([Console]::IsInputRedirected) { return $false } } catch { return $false }
    if (@([Environment]::GetCommandLineArgs() | Where-Object { $_ -ieq '-NonInteractive' }).Count -gt 0) { return $false }
    try {
        Initialize-FolderPickerShim
        return [SotfDlssg.FolderPicker]::GetConsoleWindow() -ne [IntPtr]::Zero
    } catch {
        return $false
    }
}

# Asks for the game folder until the right one is chosen: & $Pick $Title
# $Initial shows the picker and gives the chosen path or $null (Cancel), &
# $Warn $Text says what is wrong with a folder. $Initial is preselected
# (the folder found through Steam, or a refused one). $null on Cancel.
function Select-GameFolder([string]$Initial, [scriptblock]$Pick, [scriptblock]$Warn) {
    while ($true) {
        $picked = & $Pick $script:SfgFolderPickerTitle $Initial
        if (-not $picked) { return $null }
        $picked = [string]$picked
        $problem = Get-GameFolderProblem $picked
        if (-not $problem) { return $picked }
        & $Warn ("$problem. Choose the folder that holds $($script:SfgGameExe); for Steam that is usually " +
            "...\steamapps\common\$($script:SfgSteamFolder).")
        $Initial = $picked
    }
}

# The real picker: Explorer's folder dialog, else FolderBrowserDialog. The
# chosen path, or $null for Cancel.
function Show-FolderPicker([string]$Title, [string]$Initial) {
    try {
        Initialize-FolderPickerShim
        return [SotfDlssg.FolderPicker]::Pick($Title, $Initial)
    } catch {
        Write-Host "  the Explorer folder picker could not open ($($_.Exception.Message)); the older folder dialog opens instead"
    }
    Add-Type -AssemblyName System.Windows.Forms
    $dialog = New-Object System.Windows.Forms.FolderBrowserDialog
    try {
        $dialog.Description = $Title
        $dialog.ShowNewFolderButton = $false
        if ($Initial -and (Test-Path -LiteralPath $Initial -PathType Container)) {
            $dialog.SelectedPath = $Initial
        } else {
            $dialog.RootFolder = [Environment+SpecialFolder]::MyComputer
        }
        if ($dialog.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) { return $dialog.SelectedPath }
        return $null
    } finally {
        $dialog.Dispose()
    }
}

# The real warning for a wrong folder: a message box.
function Show-FolderWarning([string]$Text) {
    try {
        Add-Type -AssemblyName System.Windows.Forms
        [void][System.Windows.Forms.MessageBox]::Show($Text, 'sotf-dlssg', [System.Windows.Forms.MessageBoxButtons]::OK,
            [System.Windows.Forms.MessageBoxIcon]::Warning)
    } catch {
    }
}

# The arguments of the installer's elevated run: the caller's, with the game
# folder as -GameDir, so that the folder picker never shows twice.
function Get-InstallElevationArguments($Bound, [string]$Game) {
    return Get-ForwardArguments $Bound @{ GameDir = $Game; Elevated = $true }
}

# Starts $Script again in an elevated Windows PowerShell (Windows shows its
# UAC prompt) and waits for it; returns its exit code. Throws when the
# prompt is declined. -WithoutUac, for tests only: the second run is a
# plain Windows PowerShell in this console, started without asking Windows
# for administrator rights.
function Invoke-ElevatedScript([string]$Script, [string[]]$Arguments, [switch]$WithoutUac) {
    $all = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $Script) + @($Arguments)
    $text = (@($all | ForEach-Object { ConvertTo-CommandLineArg $_ })) -join ' '
    $exe = Join-Path $PSHOME 'powershell.exe'
    if ($WithoutUac) {
        $process = Start-Process -FilePath $exe -ArgumentList $text -NoNewWindow -PassThru
    } else {
        $process = Start-Process -FilePath $exe -ArgumentList $text -Verb RunAs -PassThru
    }
    # Opened now, so that the exit code is still there after the wait.
    [void]$process.Handle
    $process.WaitForExit()
    return $process.ExitCode
}

# ---------------------------------------------------------------------------
# NVIDIA Smooth Motion: the driver's own frame generation
# (RTX 40 and 50) takes over the game's window, even while the NVIDIA App
# shows it off, and DLSS-G cannot run on top of it. The package install turns
# it off for this game only with the driver-profile helper
# sotf-dlssg-drs.exe, which it puts into <game>\sotf-dlssg as one of the tools:
# "Smooth Motion - Enabled APIs" (0xB0CC0875) loses its DX11 bit in the
# driver profile that holds the game's exe (src/smooth_motion.h). The manifest
# records the change (driverProfile), and dev-uninstall.ps1 puts
# the old state back while the profile still holds the value written.

$script:SfgSmoothMotionSettingId = '0xB0CC0875'
# The helper's exit codes (src/drs_tool.h).
$script:SfgDrsExit = @{ Ok = 0; Usage = 1; NoDriver = 2; NoProfile = 3; NeedsAdmin = 4; Failed = 5; Changed = 6; File = 7;
    ForeignProfile = 8 }

# True when one of the adapters is an RTX 40 or RTX 50 (Ada or Blackwell),
# the GPUs Smooth Motion runs on.
function Test-SmoothMotionGpu($Adapters) {
    return @($Adapters | Where-Object { $_.VendorId -eq $script:SfgNvidiaVendorId -and ($_.Arch -eq 'Ada' -or $_.Arch -eq 'Blackwell') }).Count -gt 0
}

# A new, empty folder for the helper's --json and --log files.
function New-DrsWorkDir {
    $dir = Join-Path ([IO.Path]::GetTempPath()) ('sotf-dlssg-drs-' + [guid]::NewGuid().ToString('N').Substring(0, 12))
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
    return $dir
}

# The JSON the helper wrote, or $null when there is none or it is not JSON.
function Read-DrsJson([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $null }
    try { return Read-Manifest $Path } catch { return $null }
}

# Runs the helper with $Arguments plus "--log <file>" and returns
# @{ Code = <its exit code>; Log = <the lines it wrote> }. Its console text
# goes to the log, which the caller shows (an elevated run has its own
# window). -Elevate: the command changes the driver settings, which needs
# administrator rights: when this PowerShell has none, Windows asks for them
# (UAC); a declined prompt throws (Start-DrsElevatedProcess), and with
# -NoElevate it is not asked and this throws as well. A .ps1 helper is a
# stand-in for the tests (test-dev-scripts.ps1): it runs in this console
# with Windows PowerShell, never elevated. -DeclineUac, for tests only:
# throws as a declined prompt does, without asking.
function Invoke-DrsHelper([string]$Helper, [string[]]$Arguments, [string]$WorkDir, [switch]$Elevate, [switch]$NoElevate,
    [switch]$DeclineUac) {
    $log = Join-Path $WorkDir ('drs-{0}.log' -f [guid]::NewGuid().ToString('N').Substring(0, 8))
    $all = @($Arguments) + @('--log', $log)
    if ($Helper -like '*.ps1') {
        if ($Elevate -and $DeclineUac) { [void](Start-DrsElevatedProcess $Helper '' -DeclineUac) }
        & (Join-Path $PSHOME 'powershell.exe') -NoProfile -ExecutionPolicy Bypass -File $Helper @all | Out-Null
        $code = $LASTEXITCODE
    } elseif (-not $Elevate -or (Test-IsAdministrator)) {
        & $Helper @all | Out-Null
        $code = $LASTEXITCODE
    } else {
        if ($NoElevate -and -not $DeclineUac) {
            throw 'it needs administrator rights, and -NoElevate keeps Windows from being asked for them'
        }
        $text = (@($all | ForEach-Object { ConvertTo-CommandLineArg $_ })) -join ' '
        $process = Start-DrsElevatedProcess $Helper $text -DeclineUac:$DeclineUac
        # Opened now, so that the exit code is still there after the wait.
        [void]$process.Handle
        $process.WaitForExit()
        $code = $process.ExitCode
    }
    $lines = @()
    if (Test-Path -LiteralPath $log -PathType Leaf) {
        $lines = @([IO.File]::ReadAllLines($log, $script:Utf8NoBom) | Where-Object { $_ })
    }
    return [pscustomobject]@{ Code = $code; Log = $lines }
}

# Starts $FileName with $Arguments (command-line text) elevated, hidden:
# Windows shows its UAC prompt. [Diagnostics.Process]::Start, because
# Start-Process -Verb RunAs in Windows PowerShell 5.1 throws an
# InvalidOperationException without the Windows error for a declined prompt;
# this throws a MethodInvocationException around the
# Win32Exception with NativeErrorCode 1223 (ERROR_CANCELLED), which
# Get-DrsStartFailure finds. -DeclineUac, for tests only: throws that same
# exception through a .NET call, without asking Windows.
function Start-DrsElevatedProcess([string]$FileName, [string]$Arguments, [switch]$DeclineUac) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $FileName
    $psi.Arguments = $Arguments
    $psi.Verb = 'runas'
    $psi.UseShellExecute = $true
    $psi.WindowStyle = [System.Diagnostics.ProcessWindowStyle]::Hidden
    if ($DeclineUac) {
        [System.Runtime.ExceptionServices.ExceptionDispatchInfo]::Capture((New-Object System.ComponentModel.Win32Exception 1223)).Throw()
    }
    return [System.Diagnostics.Process]::Start($psi)
}

# Removes the mark of the web (the Zone.Identifier stream that a file from a
# downloaded zip carries, and that a copy keeps) from the driver-profile
# helper, which runs elevated: with it Windows shows SmartScreen before the
# UAC prompt. The file's bytes stay as they are.
function Unblock-DrsHelper([string]$Path) {
    if (Test-Path -LiteralPath $Path -PathType Leaf) { Unblock-File -LiteralPath $Path }
}

# $Text, which announces the Windows prompt for administrator rights, or ''
# when this PowerShell has them already and the helper runs without a
# prompt. The caller passes Test-IsAdministrator.
function Get-UacNote([bool]$IsAdministrator, [string]$Text) {
    if ($IsAdministrator) { return '' }
    return $Text
}

# Why the helper could not start: a declined Windows prompt, or the error.
function Get-DrsStartFailure($ErrorRecord) {
    $e = $ErrorRecord.Exception
    while ($e) {
        if ($e -is [System.ComponentModel.Win32Exception] -and $e.NativeErrorCode -eq 1223) {
            return 'the Windows prompt for administrator rights was declined'
        }
        $e = $e.InnerException
    }
    return "the helper could not run ($($ErrorRecord.Exception.Message))"
}

# "not set" or "5 (DX12, Vulkan)" for a value the helper reported
# ({present, value}), as src/smooth_motion.cpp names the API bits.
function Format-SmoothMotionValue($Value) {
    if (-not $Value -or -not $Value.present) { return 'not set' }
    $v = [long]$Value.value
    $apis = @()
    if ($v -band 1) { $apis += 'DX12' }
    if ($v -band 2) { $apis += 'DX11' }
    if ($v -band 4) { $apis += 'Vulkan' }
    $other = $v -band (-bnot [long]7)
    if ($other -ne 0) { $apis += ('other bits 0x{0:X8}' -f $other) }
    if ($apis.Count -eq 0) { $apis = @('none') }
    return "$v ($($apis -join ', '))"
}

# What a failing exit code of the helper means, for a warning.
function Get-DrsExitText([int]$Code, [string]$Exe) {
    if ($Code -eq $script:SfgDrsExit.NoDriver) { return 'the NVIDIA driver settings could not be read' }
    if ($Code -eq $script:SfgDrsExit.NoProfile) { return "no NVIDIA driver profile holds $Exe" }
    if ($Code -eq $script:SfgDrsExit.NeedsAdmin) { return 'saving the driver settings needs administrator rights' }
    if ($Code -eq $script:SfgDrsExit.Failed) { return 'the driver settings could not be changed, or they read back differently' }
    if ($Code -eq $script:SfgDrsExit.Changed) { return 'the setting was changed since the install' }
    if ($Code -eq $script:SfgDrsExit.File) { return 'the helper could not write or read its record' }
    if ($Code -eq $script:SfgDrsExit.ForeignProfile) {
        return "another game's predefined NVIDIA driver profile holds $Exe, and sotf-dlssg leaves that profile alone"
    }
    return "the driver-profile helper ended with exit code $Code"
}

# The manifest's record of the change (driverProfile), or $null.
function Get-ManifestDriverProfile($Manifest) {
    if ($Manifest -and $Manifest.PSObject.Properties['driverProfile'] -and $Manifest.driverProfile) { return $Manifest.driverProfile }
    return $null
}

# Sets the manifest's driverProfile to $Record ($null: none) and writes the
# manifest again; every other part stays as it is.
function Set-ManifestDriverProfile([string]$ManifestPath, $Record) {
    $manifest = Read-Manifest $ManifestPath
    if ($manifest.PSObject.Properties['driverProfile']) {
        $manifest.driverProfile = $Record
    } else {
        $manifest | Add-Member -NotePropertyName 'driverProfile' -NotePropertyValue $Record
    }
    Write-Utf8NoBom $ManifestPath ($manifest | ConvertTo-Json -Depth 8)
}

# What to do by hand when the helper could not restore the setting: the
# steps in NVIDIA Profile Inspector for that record.
function Get-SmoothMotionManualRestore($Record) {
    $predefined = $Record.before -and $Record.before.PSObject.Properties['predefined'] -and $Record.before.predefined
    $what = if ($Record.before -and $Record.before.present -and -not $predefined) {
        "set it back to $([long]$Record.before.value)"
    } else {
        'delete the value (right-click it, "Delete user-defined value"), or set it to 7'
    }
    return "in NVIDIA Profile Inspector, open the profile `"$($Record.profile)`", find `"Smooth Motion - Enabled APIs`" " +
        "($($script:SfgSmoothMotionSettingId)) and $what, then click Apply changes"
}

# Asks a yes/no question in the console: $true for Enter, "y", "yes" and the
# Russian "d" and "da" (in Cyrillic); $false for anything else. & $Read
# $Prompt gives the answer (Read-Host by default; the tests pass their own).
function Read-Confirmation([string]$Question, [scriptblock]$Read = { param($Prompt) Read-Host $Prompt }) {
    $answer = "$(& $Read "$Question [Y/n]")".Trim().ToLowerInvariant()
    $yes = @('', 'y', 'yes', [string][char]0x0434, ([string][char]0x0434 + [char]0x0430))
    return $yes -contains $answer
}

# True when the console can take an answer.
function Test-ConsoleInput {
    if (-not [Environment]::UserInteractive) { return $false }
    try { if ([Console]::IsInputRedirected) { return $false } } catch { return $false }
    return @([Environment]::GetCommandLineArgs() | Where-Object { $_ -ieq '-NonInteractive' }).Count -eq 0
}

# The last line of a script that was started by a double click: the window
# stays open until Enter. Never with redirected input.
function Wait-BeforeClose([bool]$NoPause) {
    if ($NoPause) { return }
    try { if ([Console]::IsInputRedirected) { return } } catch { return }
    try { [void](Read-Host 'Press Enter to exit') } catch { }
}

# ---------------------------------------------------------------------------
# Privacy: what the log collector lets into its zip. The game's Player.log and
# its settings file hold server names, Steam IDs, chat and folder names, so
# only what these functions recognise is taken from them, and every other text
# goes through Protect-Text.

# $Text without the Windows user name, the computer's name, Steam IDs
# (and other 17 to 19 digit IDs, such as lobbies), network addresses with a
# port, and e-mail addresses.
function Protect-Text([string]$Text) {
    if (-not $Text) { return $Text }
    # C:\Users\<name>, C:/Users/<name> and the JSON form C:\\Users\\<name>.
    $Text = [regex]::Replace($Text, '(?i)[a-z]:(\\\\|\\|/)users\1[^\\/:*?"<>|\r\n]+', '%USERPROFILE%')
    $computer = [Environment]::MachineName
    if ($computer -and $computer.Length -ge 3) {
        $Text = [regex]::Replace($Text, '(?i)(?<![\w-])' + [regex]::Escape($computer) + '(?![\w-])', '<computer>')
    }
    $user = [Environment]::UserName
    if ($user -and $user.Length -ge 3) {
        $Text = [regex]::Replace($Text, '(?i)(?<![\w-])' + [regex]::Escape($user) + '(?![\w-])', '<user>')
    }
    $Text = [regex]::Replace($Text, '(?<!\w)\d{17,19}(?!\w)', '<id>')
    $Text = [regex]::Replace($Text, '(?i)STEAM_\d:\d:\d+|\[U:\d:\d+\]', '<id>')
    $Text = [regex]::Replace($Text, '(?<![\d.])(?:\d{1,3}\.){3}\d{1,3}:\d{2,5}(?!\d)', '<address>')
    return [regex]::Replace($Text, '[\w.+-]+@[\w-]+(?:\.[\w-]+)+', '<e-mail>')
}

# The lines of Player.log that describe the graphics: Unity's version, the GPU
# and its driver, the window, and Direct3D errors and native stack frames. Each
# pattern starts at the beginning of the line and names all that is taken, so
# the rest of the line, and every other line, is left out.
$script:SfgPlayerLogPatterns = @(
    '^Initialize engine version: [\w.]+',
    '^GfxDevice: creating device client; threaded=\d+; jobified=\d+',
    '^\s*(?:Direct3D:|Version:\s+Direct3D [\w.]+ \[level [\d.]+\])',
    '^\s*Renderer: [\w ()/.+-]+ \(ID=0x[0-9A-Fa-f]+\)',
    '^\s*(?:Vendor:\s+[\w ,.()-]{1,40}|VRAM:\s+\d+ MB|Driver:\s+[\d.]+)',
    '^Version : \d+',
    '^OperatingSystem : Windows [\w .()]{1,60}',
    '^SystemMemorySize : \d+',
    '^Graphics(?:DeviceID|DeviceVendorID|MemorySize|ShaderLevel|MultiThreaded) : \w+',
    '^Graphics(?:DeviceName|DeviceType|DeviceVendor|DeviceVersion) : [\w ()/.+\[\]-]{1,80}',
    '^HdrDisplaySupportFlags : [\w ,]{1,80}',
    '^Screen\.(?:fullScreen|fullScreenMode) : \w+',
    '^New resolution is \d+ x \d+(?: \(\d+:\d+\))?',
    '^Setting resolution to \d+ x \d+ \(\w+\)',
    '^DynamicResolutionScaler is \w+',
    '^Fps Limiter set to -?\d+',
    '^(?i:d3d11|d3d12|dxgi): [\w ,.=:()\[\]-]{1,200}',
    '^(?i:Crash!!!|========== OUTPUTTING STACK TRACE ==================)',
    '^0x[0-9A-Fa-f]{16} \([\w.-]{1,60}\)'
)

# What those patterns find in $Line, or $null.
function Select-PlayerLogText([string]$Line) {
    foreach ($p in $script:SfgPlayerLogPatterns) {
        $m = [regex]::Match($Line, $p)
        if ($m.Success) { return Protect-Text $m.Value.Trim() }
    }
    return $null
}

# The graphics settings in the text of SonsGameSettings.cfg (a JSON list of
# {Name, SettingType, <kind>Value}), as "Name = value": only the names
# Graphics.*, Display.* and Camera.FovOffset. A text value that is not a plain
# word such as "Quality" is left out.
function Get-GraphicsSettings([string]$Json) {
    $lines = @()
    # The parser's own message quotes the text, so it is not passed on.
    try { $settings = @(($Json | ConvertFrom-Json)._settings) } catch { throw 'the settings file is not the JSON this expects' }
    foreach ($s in $settings) {
        if (-not $s -or -not $s.PSObject.Properties['Name']) { continue }
        $name = [string]$s.Name
        if ($name -cnotmatch '^(?:(?:Graphics|Display)\.[A-Za-z]{1,40}|Camera\.FovOffset)$') { continue }
        $value = '(default)'
        foreach ($p in $s.PSObject.Properties) {
            if ($p.Name -eq 'StringValue') {
                $value = if ([string]$p.Value -cmatch '^[A-Za-z0-9 .+-]{1,30}$') { [string]$p.Value } else { '(left out)' }
            } elseif (@('IntValue', 'FloatValue', 'BoolValue') -contains $p.Name -and $p.Value -isnot [string]) {
                $value = [Convert]::ToString($p.Value, [Globalization.CultureInfo]::InvariantCulture)
            }
        }
        $lines += "$name = $value"
    }
    return $lines
}
