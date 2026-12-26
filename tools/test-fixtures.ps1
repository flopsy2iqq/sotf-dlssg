<#
.SYNOPSIS
  Fake DLLs for the script tests (dot-sourced by test-dev-scripts.ps1 and
  test-release-tools.ps1). Nothing here is ever loaded or run.
#>

function Write-Bytes([string]$Path, [byte[]]$Bytes) {
    $dir = Split-Path -Parent $Path
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    [IO.File]::WriteAllBytes($Path, $Bytes)
}

function Write-Text([string]$Path, [string]$Text) { Write-Bytes $Path (New-Object System.Text.UTF8Encoding($false)).GetBytes($Text) }

function Get-Sha([string]$Path) { return (Get-FileHash -Algorithm SHA256 -LiteralPath $Path).Hash.ToLowerInvariant() }

# What the bridge exports (src\exports.def), as far as the scripts check it.
$goodExports = @('CreateDXGIFactory', 'CreateDXGIFactory1', 'CreateDXGIFactory2', 'DXGIGetDebugInterface1',
    'DXGIDeclareAdapterRemovalSupport')

# A structurally valid PE32+ DLL header with an export table, and optionally
# import and delay-import directories that name DLLs. It is never loaded; it
# only has to satisfy the install script's header, export and import checks.
# $Marker is a text in it: the installer knows its own bridge by "sotf-dlssg".
function New-FakePeDll([string]$Path, [string[]]$Exports, [uint16]$Machine = 0x8664, [string]$Salt = '',
    [string[]]$Imports = @(), [string[]]$DelayImports = @(), [switch]$Exe, [string]$Marker = 'sotf-dlssg.dll') {
    $names = @($Exports | Sort-Object)
    $n = $names.Count
    $secRva = 0x1000
    $dirSize = 40
    $funcOff = $dirSize
    $namePtrOff = $funcOff + 4 * $n
    $ordOff = $namePtrOff + 4 * $n
    $strOff = $ordOff + 2 * $n
    $strings = New-Object System.Collections.Generic.List[byte]
    $dllNameRva = $secRva + $strOff
    $strings.AddRange([Text.Encoding]::ASCII.GetBytes("$Marker$Salt")); $strings.Add(0)
    $nameRvas = @()
    foreach ($name in $names) {
        $nameRvas += $secRva + $strOff + $strings.Count
        $strings.AddRange([Text.Encoding]::ASCII.GetBytes($name)); $strings.Add(0)
    }
    $importNameRvas = @()
    foreach ($name in @($Imports) + @($DelayImports)) {
        $importNameRvas += $secRva + $strOff + $strings.Count
        $strings.AddRange([Text.Encoding]::ASCII.GetBytes($name)); $strings.Add(0)
    }
    # Import descriptors (20 bytes) and delay-import descriptors (32 bytes),
    # each list ended by a zero entry, after the strings.
    $impOff = [int]([Math]::Ceiling(($strOff + $strings.Count) / 8.0) * 8)
    $delayOff = $impOff + 20 * (@($Imports).Count + 1)
    $secSize = $delayOff + 32 * (@($DelayImports).Count + 1)
    $rawSize = [int]([Math]::Ceiling($secSize / 512.0) * 512)
    if ($rawSize -eq 0) { $rawSize = 512 }
    $b = New-Object byte[] (0x200 + $rawSize)
    $put16 = { param($o, $v) [BitConverter]::GetBytes([uint16]$v).CopyTo($b, $o) }
    $put32 = { param($o, $v) [BitConverter]::GetBytes([uint32]$v).CopyTo($b, $o) }
    $put64 = { param($o, $v) [BitConverter]::GetBytes([uint64]$v).CopyTo($b, $o) }
    $b[0] = 0x4D; $b[1] = 0x5A
    & $put32 0x3C 0x80
    $b[0x80] = 0x50; $b[0x81] = 0x45
    $coff = 0x84
    & $put16 ($coff + 0) $Machine
    & $put16 ($coff + 2) 1
    & $put16 ($coff + 16) 0xF0
    # Characteristics: an executable image, large-address aware, and with
    # -Exe not a DLL.
    & $put16 ($coff + 18) $(if ($Exe) { 0x0022 } else { 0x2022 })
    $opt = $coff + 20
    & $put16 ($opt + 0) 0x20B
    & $put64 ($opt + 24) 0x180000000
    & $put32 ($opt + 32) 0x1000
    & $put32 ($opt + 36) 0x200
    & $put32 ($opt + 56) (0x1000 + [int]([Math]::Ceiling($secSize / 4096.0) * 4096))
    & $put32 ($opt + 60) 0x200
    & $put16 ($opt + 68) 2
    & $put32 ($opt + 108) 16
    & $put32 ($opt + 112) $secRva
    & $put32 ($opt + 116) $secSize
    $sec = $opt + 0xF0
    [Text.Encoding]::ASCII.GetBytes('.edata').CopyTo($b, $sec)
    & $put32 ($sec + 8) $secSize
    & $put32 ($sec + 12) $secRva
    & $put32 ($sec + 16) $rawSize
    & $put32 ($sec + 20) 0x200
    & $put32 ($sec + 36) 0x40000040
    $d = 0x200
    & $put32 ($d + 12) $dllNameRva
    & $put32 ($d + 16) 1
    & $put32 ($d + 20) $n
    & $put32 ($d + 24) $n
    & $put32 ($d + 28) ($secRva + $funcOff)
    & $put32 ($d + 32) ($secRva + $namePtrOff)
    & $put32 ($d + 36) ($secRva + $ordOff)
    for ($i = 0; $i -lt $n; $i++) {
        & $put32 ($d + $funcOff + 4 * $i) $secRva
        & $put32 ($d + $namePtrOff + 4 * $i) $nameRvas[$i]
        & $put16 ($d + $ordOff + 2 * $i) $i
    }
    $strings.ToArray().CopyTo($b, $d + $strOff)
    $k = 0
    if (@($Imports).Count -gt 0) {
        & $put32 ($opt + 120) ($secRva + $impOff)
        & $put32 ($opt + 124) (20 * (@($Imports).Count + 1))
        for ($i = 0; $i -lt @($Imports).Count; $i++) {
            & $put32 ($d + $impOff + 20 * $i + 12) $importNameRvas[$k]
            $k++
        }
    }
    if (@($DelayImports).Count -gt 0) {
        & $put32 ($opt + 112 + 8 * 13) ($secRva + $delayOff)
        & $put32 ($opt + 116 + 8 * 13) (32 * (@($DelayImports).Count + 1))
        for ($i = 0; $i -lt @($DelayImports).Count; $i++) {
            & $put32 ($d + $delayOff + 32 * $i) 1  # Attributes: RVA-based
            & $put32 ($d + $delayOff + 32 * $i + 4) $importNameRvas[$k]
            $k++
        }
    }
    Write-Bytes $Path $b
}

# The Windows SDK's x64 rc.exe and MSVC's x64 link.exe, or $null.
function Find-ResourceTools {
    $kits = Join-Path ${env:ProgramFiles(x86)} 'Windows Kits\10\bin'
    $rc = Get-ChildItem -Path $kits -Filter rc.exe -Recurse -ErrorAction SilentlyContinue |
        Where-Object { $_.FullName -match '\\x64\\rc\.exe$' } | Sort-Object FullName -Descending | Select-Object -First 1
    $vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
    $link = $null
    if (Test-Path -LiteralPath $vswhere) {
        $link = & $vswhere -latest -products * -find 'VC\Tools\MSVC\**\bin\Hostx64\x64\link.exe' | Select-Object -First 1
    }
    Write-Host "    rc.exe: $(if ($rc) { $rc.FullName } else { 'not found' })"
    Write-Host "    link.exe: $(if ($link) { $link } else { 'not found' })"
    if (-not $rc -or -not $link) { return $null }
    return [pscustomobject]@{ Rc = $rc.FullName; Link = $link }
}

# Resource-only DLL with the given ProductName. Returns the path, or $null
# when rc.exe or link.exe fails.
function New-VersionResourceDll($ToolPaths, [string]$OutPath, [string]$ProductName) {
    $rc = $ToolPaths.Rc
    $link = $ToolPaths.Link
    $work = Join-Path (Split-Path -Parent $OutPath) 'obj'
    New-Item -ItemType Directory -Path $work -Force | Out-Null
    $rcFile = Join-Path $work 'version.rc'
    $resFile = Join-Path $work 'version.res'
    Write-Text $rcFile ((@'
1 VERSIONINFO
FILEVERSION 6,8,0,2155
PRODUCTVERSION 6,8,0,2155
FILEOS 0x40004
FILETYPE 0x2
BEGIN
  BLOCK "StringFileInfo"
  BEGIN
    BLOCK "040904b0"
    BEGIN
      VALUE "ProductName", "@PRODUCT@"
      VALUE "ProductVersion", "6.8.0.2155"
      VALUE "FileVersion", "6.8.0.2155"
      VALUE "FileDescription", "Fake dxgi.dll for the sotf-dlssg dev script tests"
    END
  END
  BLOCK "VarFileInfo"
  BEGIN
    VALUE "Translation", 0x409, 1200
  END
END
'@ -replace "`r?`n", "`r`n") -replace '@PRODUCT@', $ProductName)
    $eap = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $out = & $rc /nologo /fo $resFile $rcFile 2>&1
        if ($LASTEXITCODE -ne 0) { Write-Host "    rc.exe failed: $out"; return $null }
        $out = & $link /NOLOGO /DLL /NOENTRY /NODEFAULTLIB /MACHINE:X64 "/OUT:$OutPath" $resFile 2>&1
        if ($LASTEXITCODE -ne 0) { Write-Host "    link.exe failed: $out"; return $null }
    } finally {
        $ErrorActionPreference = $eap
        Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
    }
    if ((Get-Item -LiteralPath $OutPath).VersionInfo.ProductName -ne $ProductName) { return $null }
    return $OutPath
}
