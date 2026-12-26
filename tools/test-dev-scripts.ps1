<#
.SYNOPSIS
  Tests the installer, the uninstaller and the log collector on fake game folders.

.DESCRIPTION
  Everything happens under -FakeRoot (default build\dev-scripts-test): fake game
  folders, a package built by make-package.ps1 from fake DLLs, a fake %TEMP% and
  %LOCALAPPDATA%, and local stand-ins for the downloads with pins of their own. The
  only real files are NVIDIA's signed Streamline DLLs in -StreamlineDir, which are
  copied and never loaded. The GPU is always given (-GpuDeviceIds).

  Safety net (Assert-SafeArguments): no script is started on a folder outside
  -FakeRoot, with a real download, with a Windows prompt, or with the real
  driver-profile helper, which is always a .ps1 stand-in here.

  -FakeRoot is deleted and re-created on every run, and deleted again after a
  passing run unless -Keep is given; only when it holds the marker file this
  script writes.

  Exits 0 when every check passes, 1 otherwise.

.PARAMETER Case
  Only the cases with these ids, such as IN1 or SM* (wildcards allowed).

.EXAMPLE
  powershell -NoProfile -ExecutionPolicy Bypass -File tools\test-dev-scripts.ps1
#>
param(
    [string]$FakeRoot,
    [string]$StreamlineDir,
    [string[]]$Case = @(),
    [switch]$Keep
)

$ErrorActionPreference = 'Stop'
$Case = @($Case | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })
$tools = $PSScriptRoot
$repo = Split-Path -Parent $tools
. (Join-Path $tools 'dev-common.ps1')
. (Join-Path $tools 'test-fixtures.ps1')

if (-not $FakeRoot) { $FakeRoot = Join-Path $repo 'build\dev-scripts-test' }
$FakeRoot = [IO.Path]::GetFullPath($FakeRoot).TrimEnd('\')
$markerName = '.sfg-dev-scripts-test-root'

function Remove-FakeRoot {
    if (-not (Test-Path -LiteralPath $FakeRoot)) { return $true }
    if (-not (Test-Path -LiteralPath (Join-Path $FakeRoot $markerName) -PathType Leaf)) {
        Write-Host "test-dev-scripts: $FakeRoot exists but has no $markerName marker; refusing to delete it"
        return $false
    }
    Remove-Item -LiteralPath $FakeRoot -Recurse -Force
    return $true
}

# The scripts refuse while the game runs, and this never stops a process it did
# not start.
if (@(Get-RunningGame).Count -gt 0) {
    Write-Host "test-dev-scripts: $($script:SfgGameExe) is running; close it first"
    exit 1
}
if (-not (Remove-FakeRoot)) { exit 1 }
New-Item -ItemType Directory -Path $FakeRoot | Out-Null
[IO.File]::WriteAllText((Join-Path $FakeRoot $markerName), 'created by tools\test-dev-scripts.ps1')
$tempDir = Join-Path $FakeRoot 'tmp'
$fakeLocalAppData = Join-Path $FakeRoot 'localappdata'
foreach ($d in @($tempDir, $fakeLocalAppData)) { New-Item -ItemType Directory -Path $d | Out-Null }
$env:TEMP = $tempDir
$env:TMP = $tempDir
$env:LOCALAPPDATA = $fakeLocalAppData

$script:passed = 0
$script:failed = 0
$script:failedNames = New-Object System.Collections.Generic.List[string]
$script:currentCase = ''
$utf8 = New-Object System.Text.UTF8Encoding($false)

function Check([bool]$Condition, [string]$Name) {
    if ($Condition) {
        $script:passed++
        Write-Host "    ok    $Name"
    } else {
        $script:failed++
        $script:failedNames.Add("$($script:currentCase): $Name")
        Write-Host "    FAIL  $Name"
    }
}

# Runs one case; an unexpected error fails that case and the run goes on.
function Invoke-Case([string]$Name, [scriptblock]$Body) {
    if ($Case.Count -and -not ($Case | Where-Object { $Name -like "$($_):*" })) { return }
    $script:currentCase = $Name
    Write-Host ''
    Write-Host "== $Name"
    try {
        & $Body
    } catch {
        Check $false "no unexpected error ($($_.Exception.Message) at line $($_.InvocationInfo.ScriptLineNumber))"
    }
}

function Test-UnderFakeRoot([string]$Path) {
    if (-not $Path) { return $false }
    return [IO.Path]::GetFullPath($Path).StartsWith($FakeRoot + '\', [StringComparison]::OrdinalIgnoreCase)
}

# A drive letter that no drive and no PowerShell drive uses, from Z: down
# to D:, or $null: a path on it stands for a drive that no longer exists.
function Get-FreeDriveLetter {
    $used = @([IO.DriveInfo]::GetDrives() | ForEach-Object { $_.Name.Substring(0, 1).ToUpperInvariant() }) +
        @(Get-PSDrive | ForEach-Object { $_.Name.ToUpperInvariant() })
    foreach ($c in [char[]]'ZYXWVUTSRQPONMLKJIHGFED') {
        if ($used -notcontains [string]$c) { return [string]$c }
    }
    return $null
}

# The value after $Name in $Arguments, or $null.
function Get-ArgumentValue([string[]]$Arguments, [string]$Name) {
    $i = [array]::IndexOf($Arguments, $Name)
    if ($i -ge 0 -and $i + 1 -lt $Arguments.Count) { return $Arguments[$i + 1] }
    return $null
}

# The safety net, see the description.
function Assert-SafeArguments([string]$Script, [string[]]$Arguments) {
    $leaf = Split-Path -Leaf $Script
    $dir = Split-Path -Parent $Script
    # A launcher or script in <game>\sotf-dlssg works on that game folder.
    $installed = $leaf -like '*.bat' -and (Test-UnderFakeRoot $Script) -and (Split-Path -Leaf $dir) -eq 'sotf-dlssg' -and
        (Test-Path -LiteralPath (Join-Path (Split-Path -Parent $dir) $script:SfgGameExe) -PathType Leaf)
    $game = Get-ArgumentValue $Arguments '-GameDir'
    if ($installed -and -not $game) { $game = Split-Path -Parent $dir }
    # The folder picker's runs have no -GameDir: they search a fake Steam folder.
    if (-not (Test-UnderFakeRoot $game) -and -not ($leaf -eq 'install.ps1' -and -not $game -and (Test-UnderFakeRoot (Get-ArgumentValue $Arguments '-SteamPath')))) {
        throw "refusing to run $Script on a game folder outside $FakeRoot"
    }
    if (@('install.ps1', 'install.bat') -contains $leaf) {
        if ($Arguments -notcontains '-FailDownloads') {
            foreach ($need in @(@('-NoSpoof', '-SpoofSourceDir'), @('-NoMfgUnlocker', '-MfgSourceDir'), @('-StreamlineDir', '-StreamlineDir'))) {
                if ($Arguments -notcontains $need[0] -and $Arguments -notcontains $need[1]) { throw "refusing to run $Script without $($need -join ' or '): it could download" }
            }
        }
        if ($Arguments -notcontains '-GpuDeviceIds') { throw "refusing to run $Script without -GpuDeviceIds" }
        if ($Arguments -notcontains '-DrsHelper') { throw "refusing to run $Script without -DrsHelper: it could change the NVIDIA driver profile" }
    }
    if ($leaf -match '^(install|uninstall)\.' -and $Arguments -notcontains '-NoElevate' -and $Arguments -notcontains '-FakeElevation') {
        throw "refusing to run $Script without -NoElevate"
    }
    if ($leaf -match 'uninstall\.' -and $Arguments -notcontains '-DrsHelper' -and (Test-Path -LiteralPath (Get-ManifestPath $game) -PathType Leaf) -and
        (Get-ManifestDriverProfile (Get-Manifest $game))) {
        throw "refusing to run $Script without -DrsHelper: the manifest records a driver profile change"
    }
}

function Invoke-Tool([string]$Script, [string[]]$Arguments) {
    Assert-SafeArguments $Script $Arguments
    $eap = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $output = @(& powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $Script @Arguments 2>&1 | ForEach-Object { "$_" })
        $code = $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $eap
    }
    foreach ($line in $output) { Write-Host "      | $line" }
    return [pscustomobject]@{ Code = $code; Text = ($output -join "`n") }
}

# Runs a .bat through cmd.exe, with -FakeRoot as the current folder and an
# empty stdin; the same safety net as Invoke-Tool. StdErr is what cmd.exe and
# the scripts wrote to stderr ("The batch file cannot be found" lands there).
function Invoke-Bat([string]$Bat, [string[]]$Arguments) {
    Assert-SafeArguments $Bat $Arguments
    $id = [guid]::NewGuid().ToString('N').Substring(0, 8)
    $stdin = Join-Path $tempDir "bat-$id-in.txt"
    $stdout = Join-Path $tempDir "bat-$id-out.txt"
    $stderr = Join-Path $tempDir "bat-$id-err.txt"
    [IO.File]::WriteAllText($stdin, '')
    $argText = (@($Arguments | ForEach-Object { ConvertTo-CommandLineArg $_ })) -join ' '
    $proc = Start-Process -FilePath (Join-Path $env:SystemRoot 'System32\cmd.exe') -ArgumentList ('/d /c ""' + $Bat + '" ' + $argText + '"') `
        -WorkingDirectory $FakeRoot -RedirectStandardInput $stdin -RedirectStandardOutput $stdout -RedirectStandardError $stderr -NoNewWindow -PassThru
    # Opened now, so that the exit code is still there after the wait.
    [void]$proc.Handle
    if (-not $proc.WaitForExit(600000)) {
        Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue
        throw "$Bat did not end within 10 minutes"
    }
    $oem = [Text.Encoding]::GetEncoding([Globalization.CultureInfo]::CurrentCulture.TextInfo.OEMCodePage)
    $errText = [IO.File]::ReadAllText($stderr, $oem)
    $text = [IO.File]::ReadAllText($stdout, $oem) + $errText
    foreach ($line in ($text -split "`r?`n")) { if ($line) { Write-Host "      | $line" } }
    return [pscustomobject]@{ Code = $proc.ExitCode; Text = $text; StdErr = $errText }
}

function Get-ZipEntryNames([string]$Zip) {
    Add-Type -AssemblyName System.IO.Compression
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $archive = [System.IO.Compression.ZipFile]::OpenRead($Zip)
    try { return @($archive.Entries | ForEach-Object { $_.FullName.Replace('\', '/') }) } finally { $archive.Dispose() }
}

# The text of one zip entry (forward slashes), or $null when there is none.
function Get-ZipEntryText([string]$Zip, [string]$Name) {
    Add-Type -AssemblyName System.IO.Compression
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $archive = [System.IO.Compression.ZipFile]::OpenRead($Zip)
    try {
        $entry = @($archive.Entries | Where-Object { $_.FullName.Replace('\', '/') -eq $Name }) | Select-Object -First 1
        if (-not $entry) { return $null }
        $reader = New-Object System.IO.StreamReader($entry.Open(), $utf8)
        try { return $reader.ReadToEnd() } finally { $reader.Dispose() }
    } finally {
        $archive.Dispose()
    }
}


# ---------------------------------------------------------------------------
# Fixtures

$dllV1 = Join-Path $FakeRoot 'fake build\sotf-dlssg.dll'
$dllV2 = Join-Path $FakeRoot 'fake build\v2\sotf-dlssg.dll'
New-FakePeDll $dllV1 $goodExports -Imports @('KERNEL32.dll')
New-FakePeDll $dllV2 $goodExports -Imports @('KERNEL32.dll') -Salt '-v2'
$drsFakeExe = Join-Path $FakeRoot 'fake build\sotf-dlssg-drs.exe'
New-FakePeDll $drsFakeExe @() -Salt '-drs' -Imports @('KERNEL32.dll') -Exe

if (-not $StreamlineDir) { $StreamlineDir = Join-Path $repo 'deps\streamline-2.14.1\bin\x64' }
$slReal = Get-NormalizedPath $StreamlineDir
$problem = Get-StreamlineRuntimeProblem $slReal
if ($problem) {
    Write-Host "test-dev-scripts: FAILED, $slReal is not the pinned Streamline runtime ($problem). Get it with tools\fetch-deps.ps1 -Only Streamline."
    exit 1
}

$resourceTools = Find-ResourceTools
$fakeReShade = $null
$fakeOther = $null
if ($resourceTools) {
    $fakeReShade = New-VersionResourceDll $resourceTools (Join-Path $FakeRoot 'fake reshade\dxgi.dll') 'ReShade'
    $fakeOther = New-VersionResourceDll $resourceTools (Join-Path $FakeRoot 'fake other\dxgi.dll') 'Some Overlay'
}
if (-not $fakeReShade -or -not $fakeOther) {
    Write-Host 'test-dev-scripts: FAILED, cannot build the fake dxgi.dll files (needs the Windows SDK rc.exe and MSVC link.exe)'
    exit 1
}

# Drops the Authenticode certificate table of a PE32+ file: its data
# directory entry (index 4) holds a file offset, and the table ends the file.
function Remove-PeSignature([string]$Path) {
    $b = [IO.File]::ReadAllBytes($Path)
    $opt = [BitConverter]::ToInt32($b, 0x3C) + 24
    if ([BitConverter]::ToUInt16($b, $opt) -ne 0x20B) { throw "$Path is not PE32+" }
    $entry = $opt + 112 + 8 * 4
    $offset = [BitConverter]::ToInt32($b, $entry)
    if ($offset -le 0) { throw "$Path has no certificate table" }
    for ($i = 0; $i -lt 8; $i++) { $b[$entry + $i] = 0 }
    $out = New-Object byte[] $offset
    [Array]::Copy($b, $out, $offset)
    [IO.File]::WriteAllBytes($Path, $out)
}

# dlssg_for_sm86 fixtures: a fake version.dll and dlssg_sm86.ini, and pins
# files for them, correct ones and ones that each get one value wrong.
$spoofNames = @('version.dll', 'dlssg_sm86.ini')
$spoofSrc = Join-Path $FakeRoot 'spoof\src'
New-FakePeDll (Join-Path $spoofSrc 'version.dll') @('GetFileVersionInfoW', 'VerQueryValueW') -Salt '-spoof'
Write-Text (Join-Path $spoofSrc 'dlssg_sm86.ini') "; fake dlssg_for_sm86 settings for the tests`r`n[general]`r`nlog=1`r`n"

function New-SpoofPinsFile([string]$Name, [hashtable]$Wrong = @{}) {
    $pins = [ordered]@{}
    foreach ($n in $spoofNames) {
        $f = Join-Path $spoofSrc $n
        $pins[$n] = [ordered]@{ gitSha1 = (Get-GitBlobSha1 $f); sha256 = (Get-Sha $f); size = (Get-Item -LiteralPath $f).Length }
    }
    foreach ($n in $Wrong.Keys) { foreach ($k in $Wrong[$n].Keys) { $pins[$n][$k] = $Wrong[$n][$k] } }
    $path = Join-Path $FakeRoot "spoof\pins-$Name.json"
    Write-Text $path ($pins | ConvertTo-Json -Depth 4)
    return $path
}
$spoofPins = New-SpoofPinsFile 'good'

# MFG-Unlocker fixtures: a stand-in for the release asset (a zip that holds
# a fake MFGUnlocker.dll exporting MfgUnlockSingleModuleQuery, never the
# real one) and pins files for it, correct ones and ones that each get one
# value wrong. The package install takes the zip from -MfgSourceDir.
Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem
$mfgDll = Join-Path $FakeRoot 'mfg\dll\MFGUnlocker.dll'
New-FakePeDll $mfgDll @('MfgUnlockSingleModuleQuery', 'GetFileVersionInfoW', 'VerQueryValueW') -Salt '-mfg'
$mfgAsset = Get-MfgAsset

# A zip with these entries: name in the zip -> file to store.
function New-MfgZip([string]$Zip, [hashtable]$Entries) {
    New-Item -ItemType Directory -Path (Split-Path -Parent $Zip) -Force | Out-Null
    if (Test-Path -LiteralPath $Zip) { Remove-Item -LiteralPath $Zip -Force }
    $archive = [System.IO.Compression.ZipFile]::Open($Zip, [System.IO.Compression.ZipArchiveMode]::Create)
    try {
        foreach ($name in $Entries.Keys) {
            [void][System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile($archive, $Entries[$name], $name)
        }
    } finally {
        $archive.Dispose()
    }
    return $Zip
}

$mfgSrc = Join-Path $FakeRoot 'mfg\src'
$mfgZip = New-MfgZip (Join-Path $mfgSrc $mfgAsset) @{ 'MFGUnlocker.dll' = $mfgDll }

function New-MfgPinsFile([string]$Name, [string]$Zip = $mfgZip, [hashtable]$Wrong = @{}) {
    $pins = [ordered]@{ zipSize = (Get-Item -LiteralPath $Zip).Length; zipSha256 = (Get-Sha $Zip); dllSha256 = (Get-Sha $mfgDll) }
    foreach ($k in $Wrong.Keys) { $pins[$k] = $Wrong[$k] }
    $path = Join-Path $FakeRoot "mfg\pins-$Name.json"
    Write-Text $path ($pins | ConvertTo-Json -Depth 3)
    return $path
}
$mfgPins = New-MfgPinsFile 'good'


$fakeDrsScript = @'
# A stand-in for sotf-dlssg-drs.exe (tools\test-dev-scripts.ps1): the driver
# settings are state.json next to it (profile: the profile that holds
# the game's exe, empty for none; app and global: their values of 0xB0CC0875, null
# for not set; saveFails: admin, error or empty; noDriver; foreign: the
# profile is another game's predefined one; offFails: readback or json, a
# failure of off after the change was saved; appPredefined: the app value
# is NVIDIA's; predefinedNow: NVIDIA's value that a restore brings back,
# null for the recorded one), and each call is
# a line of calls.txt. Its JSON results and exit codes are those of
# src/drs_tool.h.
$ErrorActionPreference = 'Stop'
$utf8 = New-Object System.Text.UTF8Encoding($false)
$statePath = Join-Path $PSScriptRoot 'state.json'
$state = [IO.File]::ReadAllText($statePath, $utf8) | ConvertFrom-Json
[IO.File]::AppendAllText((Join-Path $PSScriptRoot 'calls.txt'), (($args -join ' ') + "`r`n"), $utf8)
$cmd = if ($args.Count -ge 2) { [string]$args[1] } else { '' }
$opt = @{}
for ($i = 2; $i + 1 -lt $args.Count; $i += 2) { $opt[[string]$args[$i]] = [string]$args[$i + 1] }
$lines = New-Object System.Collections.Generic.List[string]
$lines.Add("fake sotf-dlssg-drs: smooth-motion $cmd")
function Val($v, [bool]$Predefined = $false) {
    if ($null -eq $v) { return [ordered]@{ present = $false; value = $null; predefined = $false } }
    return [ordered]@{ present = $true; value = [long]$v; predefined = $Predefined }
}
function Done([int]$Code, $Json) {
    if ($Json -and $opt['--json'] -and $cmd -ne 'restore') { [IO.File]::WriteAllText($opt['--json'], ($Json | ConvertTo-Json -Depth 5), $utf8) }
    if ($opt['--log']) { [IO.File]::WriteAllText($opt['--log'], (($lines -join "`r`n") + "`r`n"), $utf8) }
    exit $Code
}
function Save { [IO.File]::WriteAllText($statePath, ($state | ConvertTo-Json), $utf8) }
if ($state.noDriver) {
    $lines.Add('the NVIDIA driver settings could not be read: the fake has no driver')
    Done 2 ([ordered]@{ command = $cmd; result = 'no-driver'; exitCode = 2 })
}
if ($cmd -eq 'restore') {
    try { $rec = [IO.File]::ReadAllText($opt['--json'], $utf8) | ConvertFrom-Json } catch { $lines.Add('no record'); Done 7 $null }
    if (-not $state.profile -or [string]$rec.profile -ne [string]$state.profile) { $lines.Add('nothing to restore: the profile is gone'); Done 3 $null }
    if ($null -eq $state.app -or [long]$state.app -ne [long]$rec.written) { $lines.Add("left as it is: $($state.app)"); Done 6 $null }
    if ($state.saveFails -eq 'admin') { $lines.Add('not restored: needs administrator rights'); Done 4 $null }
    # Deleting the install's value over NVIDIA's predefined one brings back
    # NVIDIA's value of now (predefinedNow, when a newer driver changed it).
    $state.app = if ($rec.before.present) { [long]$rec.before.value } else { $null }
    $state.appPredefined = [bool]($rec.before.present -and $rec.before.predefined)
    if ($state.appPredefined -and $null -ne $state.predefinedNow) { $state.app = [long]$state.predefinedNow }
    Save
    $lines.Add("restored: $($state.app)")
    Done 0 $null
}
if (-not $state.profile) {
    $lines.Add('no NVIDIA driver profile holds the exe')
    Done 3 ([ordered]@{ command = $cmd; result = 'no-profile'; exitCode = 3; profile = $null })
}
$effective = 7
$source = 'default'
if ($null -ne $state.app) { $effective = [long]$state.app; $source = 'app' } elseif ($null -ne $state.global) { $effective = [long]$state.global; $source = 'global' }
$write = ($effective -band 2) -ne 0
$value = $effective -band (-bnot [long]2)
$json = [ordered]@{ tool = 'sotf-dlssg-drs fake'; command = $cmd; result = 'read'; exitCode = 0; exe = $opt['--exe']; profile = [string]$state.profile;
    profilePredefined = [bool]$state.foreign; settingId = '0xB0CC0875' }
$json[$(if ($cmd -eq 'off') { 'before' } else { 'app' })] = Val $state.app ([bool]$state.appPredefined)
$json.global = Val $state.global
$json.effective = $effective
$json.source = $source
$json.plan = [ordered]@{ action = $(if ($write) { 'write' } else { 'none' }); value = $(if ($write) { $value } else { $null }) }
if ($cmd -eq 'off') { $json.written = $null; $json.after = $null }
if ($write -and $state.foreign) {
    $json.result = 'foreign-profile'
    $json.exitCode = 8
    $lines.Add("not changed: the driver gives the exe NVIDIA's predefined profile `"$($state.profile)`", which belongs to another game")
    Done 8 $json
}
if ($cmd -eq 'status') { Done 0 $json }
if (-not $write) { $json.result = 'unchanged'; $lines.Add('nothing to change'); Done 0 $json }
if ($state.saveFails) {
    $code = if ($state.saveFails -eq 'admin') { 4 } else { 5 }
    $json.result = if ($code -eq 4) { 'needs-admin' } else { 'failed' }
    $json.exitCode = $code
    $lines.Add("not changed: $($state.saveFails)")
    Done $code $json
}
$state.app = $value
$state.appPredefined = $false
Save
# Saved, then failed: the read-back (exit 5), or the
# final record file, which keeps the record written before the change (7).
if ($state.offFails -eq 'readback') {
    $json.result = 'failed'
    $json.exitCode = 5
    $json.written = $value
    $lines.Add("failed: wrote $value, but the driver settings could not be read back")
    Done 5 $json
}
if ($state.offFails -eq 'json') {
    $json.result = 'planned'
    $json.exitCode = 5
    $lines.Add("wrote $value; the result could not be written")
    Done 7 $json
}
$json.result = 'written'
$json.written = $value
$json.after = Val $value
$lines.Add("wrote $value")
Done 0 $json
'@

# A stand-in helper of its own for one case, with its driver settings.
function New-FakeDrs([string]$Name, $App = $null, $GlobalApis = $null, [string]$Profile = 'Sons of the Forest', [string]$SaveFails = '',
    [switch]$NoDriver, [switch]$Foreign, [string]$OffFails = '', [switch]$AppPredefined) {
    $dir = Join-Path $FakeRoot "drs\$Name"
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
    $path = Join-Path $dir 'sotf-dlssg-drs.ps1'
    Write-Text $path $fakeDrsScript
    Set-FakeDrsState $path ([ordered]@{ profile = $Profile; app = $App; global = $GlobalApis; saveFails = $SaveFails; noDriver = [bool]$NoDriver;
        foreign = [bool]$Foreign; offFails = $OffFails; appPredefined = [bool]$AppPredefined; predefinedNow = $null })
    return $path
}
function Get-FakeDrsState([string]$Fake) { return Read-Manifest (Join-Path (Split-Path -Parent $Fake) 'state.json') }
function Set-FakeDrsState([string]$Fake, $State) { Write-Text (Join-Path (Split-Path -Parent $Fake) 'state.json') ($State | ConvertTo-Json) }
# The commands the helper ran, in order: "status,off".
function Get-FakeDrsCalls([string]$Fake) {
    $p = Join-Path (Split-Path -Parent $Fake) 'calls.txt'
    if (-not (Test-Path -LiteralPath $p)) { return '' }
    return (@([IO.File]::ReadAllLines($p) | Where-Object { $_ } | ForEach-Object { ($_ -split ' ')[1] }) -join ',')
}
$pickerScript = @'
# A stand-in for install.ps1's folder picker (tools\test-dev-scripts.ps1).
# -Mode pick appends "pick|<Initial>|<Title>" to calls.txt and answers the
# next line of answers.txt ("<cancel>", or no line left, is Cancel); -Mode
# warn appends "warn|<Text>".
param([string]$Mode, [string]$Title, [string]$Initial, [string]$Text)
$utf8 = New-Object System.Text.UTF8Encoding($false)
$calls = Join-Path $PSScriptRoot 'calls.txt'
if ($Mode -eq 'warn') {
    [IO.File]::AppendAllText($calls, "warn|$Text`r`n", $utf8)
    return
}
[IO.File]::AppendAllText($calls, "pick|$Initial|$Title`r`n", $utf8)
$answers = Join-Path $PSScriptRoot 'answers.txt'
$lines = @()
if (Test-Path -LiteralPath $answers) { $lines = @([IO.File]::ReadAllLines($answers, $utf8) | Where-Object { $_ }) }
if ($lines.Count -eq 0) { return $null }
[IO.File]::WriteAllLines($answers, [string[]]@($lines | Select-Object -Skip 1), $utf8)
if ($lines[0] -eq '<cancel>') { return $null }
return $lines[0]
'@

# A stand-in picker that answers these folders in turn ('<cancel>' cancels).
function New-FakePicker([string]$Name, [string[]]$Answers) {
    $dir = Join-Path $FakeRoot "picker\$Name"
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
    $path = Join-Path $dir 'pick.ps1'
    Write-Text $path $pickerScript
    Write-Text (Join-Path $dir 'answers.txt') ((@($Answers) -join "`r`n") + "`r`n")
    return $path
}
function Get-PickerCalls([string]$Picker) {
    $p = Join-Path (Split-Path -Parent $Picker) 'calls.txt'
    if (-not (Test-Path -LiteralPath $p)) { return @() }
    return @([IO.File]::ReadAllLines($p) | Where-Object { $_ })
}

# A game folder as Steam installs it; the files are only names here.
function New-FakeGame([string]$Name, [switch]$RedLoader) {
    $game = Join-Path $FakeRoot "games\$Name\Sons Of The Forest"
    foreach ($f in @('SonsOfTheForest.exe', 'GameAssembly.dll', 'UnityPlayer.dll', 'nvngx_dlss.dll', 'SonsOfTheForest_Data\globalgamemanagers')) {
        Write-Text (Join-Path $game $f) "fake $f"
    }
    if ($RedLoader) {
        New-FakePeDll (Join-Path $game 'version.dll') @('GetFileVersionInfoW') -Marker 'RedLoader.Bootstrap'
        Write-Text (Join-Path $game '_RedLoader\net6\RedLoader.dll') 'fake RedLoader'
        Write-Text (Join-Path $game 'Mods\SomeMod.dll') 'fake mod'
    }
    return $game
}
function Get-ManifestPath([string]$Game) { return Join-Path $Game $script:SfgManifestRel }
function Get-Manifest([string]$Game) { return Read-Manifest (Get-ManifestPath $Game) }

# Every file with its hash and every folder, relative to $Dir.
function Get-TreeState([string]$Dir) {
    $n = (Get-NormalizedPath $Dir).Length + 1
    return (@(Get-ChildItem -LiteralPath $Dir -Recurse -Force | Sort-Object FullName | ForEach-Object {
                if ($_.PSIsContainer) { "$($_.FullName.Substring($n))|dir" } else { "$($_.FullName.Substring($n))|$(Get-Sha $_.FullName)" }
            }) -join "`n")
}
# The same without what the install is allowed to write.
function Get-ForeignState([string]$Dir) {
    return (@((Get-TreeState $Dir) -split "`n" | Where-Object { $_ -notmatch '^(?:dxgi\.dll|sotf-dlssg)[\\|]' }) -join "`n")
}

# The package, built once; the cases that change it use a copy of their own.
$packageOut = Join-Path $FakeRoot 'package'
$packageText = @(& powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File (Join-Path $tools 'make-package.ps1') -Dll $dllV1 `
        -DrsHelper $drsFakeExe -OutDir $packageOut -Version '9.8.7')
$packageCode = $LASTEXITCODE
if ($packageCode -ne 0) {
    $packageText | ForEach-Object { Write-Host $_ }
    Write-Host 'test-dev-scripts: FAILED, make-package.ps1 failed'
    exit 1
}
$pkg = Join-Path $packageOut 'sotf-dlssg-9.8.7'
function New-PackageCopy([string]$Name) {
    $dest = Join-Path $FakeRoot "packages\$Name"
    New-Item -ItemType Directory -Path $dest -Force | Out-Null
    foreach ($item in @(Get-ChildItem -LiteralPath $pkg -Force)) { Copy-Item -LiteralPath $item.FullName -Destination $dest -Recurse }
    if (Test-Path -LiteralPath (Join-Path $dest 'files\deps')) { Remove-Item -LiteralPath (Join-Path $dest 'files\deps') -Recurse -Force }
    return $dest
}

$gpu = @{ Rtx20 = '10DE:1E84=NVIDIA GeForce RTX 2070 SUPER'; Rtx30 = '10DE:2206'; Rtx2050 = '10DE:25A9'; Rtx40 = '10DE:2684'; Rtx50 = '10DE:2B85'
    Gtx16 = '10DE:2184=NVIDIA GeForce GTX 1660'; Amd = '1002:744C'; Intel = '8086:9A49' }
$noDrs = New-FakeDrs 'unused' -App 5

# The package install with local stand-ins for the downloads. $Extra comes
# last; -Without leaves out one of the defaults (by its name).
function Install([string]$Game, [string]$Gpu, [string[]]$Extra = @(), [string[]]$Without = @(), [string]$From = $pkg) {
    $defaults = [ordered]@{ '-StreamlineDir' = $slReal; '-SpoofSourceDir' = $spoofSrc; '-SpoofPins' = $spoofPins; '-MfgSourceDir' = $mfgSrc
        '-MfgPins' = $mfgPins; '-DrsHelper' = $noDrs }
    $all = @('-GameDir', $Game, '-GpuDeviceIds', $Gpu, '-NoPause', '-NoElevate')
    foreach ($k in $defaults.Keys) { if ($Extra -notcontains $k -and $Without -notcontains $k) { $all += @($k, $defaults[$k]) } }
    # A copy of the package per install, so that no staged download is reused.
    $deps = Join-Path $From 'files\deps'
    if ($From -eq $pkg -and (Test-Path -LiteralPath $deps)) { Remove-Item -LiteralPath $deps -Recurse -Force }
    return Invoke-Tool (Join-Path $From 'scripts\install.ps1') ($all + $Extra)
}
function Uninstall([string]$Game, [string[]]$Extra = @()) {
    return Invoke-Tool (Join-Path $pkg 'scripts\uninstall.ps1') (@('-GameDir', $Game, '-NoPause', '-NoElevate') + $Extra)
}
function Test-Refused($Result) { return $Result.Code -ne 0 -and $Result.Text -match 'REFUSED:' }
function Test-Has([string]$Game, [string]$Rel, [string]$Source) {
    $p = Join-Path $Game $Rel
    return (Test-Path -LiteralPath $p -PathType Leaf) -and (Get-Sha $p) -eq (Get-Sha $Source)
}
function Test-HasSpoof([string]$Game) {
    return (Test-Has $Game 'sotf-dlssg\spoof\version.dll' (Join-Path $spoofSrc 'version.dll')) -and
        (Test-Has $Game 'sotf-dlssg\spoof\dlssg_sm86.ini' (Join-Path $spoofSrc 'dlssg_sm86.ini'))
}
function Test-HasMfg([string]$Game) { return Test-Has $Game 'sotf-dlssg\mfg\version.dll' $mfgDll }

# ---------------------------------------------------------------------------
# The helpers in dev-common.ps1

Invoke-Case 'CO1: the pins and the GPU table agree with the bridge''s source' {
    $h = [IO.File]::ReadAllText((Join-Path $repo 'src\mfg_loader.h'))
    Check ($h.Contains("`"$($script:SfgMfgPin.Version)`"") -and $h.Contains($script:SfgMfgPin.DllSha256)) 'MFG-Unlocker''s version and SHA-256 are those of src\mfg_loader.h'
    Check ([IO.File]::ReadAllText((Join-Path $repo 'src\spoof_loader.h')).Contains((Get-SpoofPins '')['version.dll'].sha256)) 'dlssg_for_sm86''s SHA-256 is that of src\spoof_loader.h'
    $bad = @()
    $n = 0
    foreach ($line in [IO.File]::ReadAllLines((Join-Path $repo 'tests\gpu_cases.txt'))) {
        if (-not $line -or $line.StartsWith('#')) { continue }
        $n++
        $id, $name, $arch, $class = $line -split '\|'
        $v, $d = $id -split ':'
        $a = New-GpuAdapter ([Convert]::ToInt32($v, 16)) ([Convert]::ToInt32($d, 16)) $name
        if ("$($a.Arch)" -ne $arch -or "$($a.SpoofGpu)" -ne $class) { $bad += "$line is $($a.Arch), $($a.SpoofGpu)" }
    }
    Check ($n -gt 20 -and $bad.Count -eq 0) "the $n cases of tests\gpu_cases.txt are classified as the bridge does ($($bad -join '; '))"
}

Invoke-Case 'CO2: only the install''s own paths count as installed' {
    foreach ($ok in @('dxgi.dll', 'sotf-dlssg\sl\sl.common.dll', 'sotf-dlssg\spoof\version.dll', 'sotf-dlssg\uninstall.bat')) { Check (Test-InstalledRelPath $ok) "$ok is" }
    foreach ($no in @('', 'version.dll', 'SonsOfTheForest.exe', 'sotf-dlssg', 'sotf-dlssg\..\version.dll', 'sotf-dlssg\sl\..\..\UnityPlayer.dll', 'C:\Windows\x.dll',
            '..\x.dll', '_RedLoader\x.dll', 'Mods\x.dll', 'sotf-dlssg/x.dll')) { Check (-not (Test-InstalledRelPath $no)) "'$no' is not" }
}

Invoke-Case 'CO3: personal data is taken out of every text' {
    $t = Protect-Text "C:\Users\Jane Roe\AppData\x, D:/Users/jane/y, `"C:\\Users\\jane\\z`" on $([Environment]::MachineName) by $([Environment]::UserName); 76561198000000001 STEAM_0:1:123456 [U:1:123456] at 203.0.113.7:27015, jane.roe@example.com, driver 32.0.16.2147, SHA 8c87c9499461da561edd529aa9bf7831d67d7b94ebb1c1a5ed54ef4934e1ea4c"
    foreach ($no in @('Jane', 'Roe', '76561198000000001', 'STEAM_0', 'U:1:', '203.0.113.7', 'example.com', [Environment]::MachineName)) { Check (-not $t.ToLowerInvariant().Contains($no.ToLowerInvariant())) "no '$(if ($no -eq [Environment]::MachineName) { 'computer name' } else { $no })' is left" }
    Check ($t.Contains('%USERPROFILE%\AppData\x') -and $t.Contains('%USERPROFILE%/y') -and $t.Contains('%USERPROFILE%\\z')) 'the rest of the paths stays'
    Check ($t.Contains('32.0.16.2147') -and $t.Contains('8c87c9499461da561edd529aa9bf7831d67d7b94ebb1c1a5ed54ef4934e1ea4c')) 'a driver version and a hash stay'
}

Invoke-Case 'CO4: the question takes yes, no and Enter' {
    foreach ($yes in @('', 'y', 'Y', ' yes ', ([string][char]0x0434), ([string][char]0x0414 + [char]0x0430))) { Check (Read-Confirmation 'q' { param($Prompt) $yes }) "'$yes' is yes" }
    foreach ($no in @('n', 'no', 'x', ([string][char]0x043D))) { Check (-not (Read-Confirmation 'q' { param($Prompt) $no })) "'$no' is no" }
}

# A Steam folder whose second library holds the game.
function New-FakeSteam([string]$Name, [string]$InstallDir = 'Sons Of The Forest', [string]$Exe = 'SonsOfTheForest.exe', [string]$Library = '') {
    $steam = Join-Path $FakeRoot "steam\$Name\steam"
    $lib = Join-Path $FakeRoot "steam\$Name\library"
    Write-Text (Join-Path $lib "steamapps\appmanifest_1326470.acf") "`"AppState`"`n{`n`t`"appid`"`t`t`"1326470`"`n`t`"installdir`"`t`t`"$InstallDir`"`n}`n"
    $game = Join-Path $lib "steamapps\common\$InstallDir"
    Write-Text (Join-Path $game $Exe) 'fake'
    $paths = @($steam) + @($Library | Where-Object { $_ }) + $lib
    $vdf = "`"libraryfolders`"`n{`n"
    for ($i = 0; $i -lt $paths.Count; $i++) { $vdf += "`t`"$i`"`n`t{`n`t`t`"path`"`t`t`"$($paths[$i].Replace('\', '\\'))`"`n`t}`n" }
    Write-Text (Join-Path $steam 'steamapps\libraryfolders.vdf') "$vdf}`n"
    return [pscustomobject]@{ Steam = $steam; Game = $game }
}

Invoke-Case 'ST1: the game is found through Steam''s libraries' {
    $s = New-FakeSteam 'plain'
    Check ((Find-GameDir $s.Steam) -eq $s.Game) 'in the second library'
    $s = New-FakeSteam 'renamed' -InstallDir 'SOTF'
    Check ((Find-GameDir $s.Steam) -eq $s.Game) 'under the folder name that Steam''s manifest gives'
    $letter = Get-FreeDriveLetter
    if ($letter) {
        $s = New-FakeSteam 'missing-drive' -Library "${letter}:\SteamLibrary"
        Check ((Find-GameDir $s.Steam) -eq $s.Game) 'a library on a drive that no longer exists is skipped'
        Check (($script:SfgSkippedLibraries -join ';') -match "drive ${letter}: does not exist") 'and named with the reason'
    }
    $s = New-FakeSteam 'server' -Exe 'SonsOfTheForestDS.exe'
    Check ($null -eq (Find-GameDir $s.Steam)) 'a dedicated server is not taken for the game'
}

# ---------------------------------------------------------------------------
# The package

Invoke-Case 'PK1: the package holds the scripts and nothing of others' {
    $n = $pkg.Length + 1
    $files = @(Get-ChildItem -LiteralPath $pkg -Recurse -File | ForEach-Object { $_.FullName.Substring($n) } | Where-Object { $_ -notlike 'files\deps\*' } | Sort-Object)
    $scripts = @('collect-logs.ps1', 'collect-sysinfo.ps1', 'dev-common.ps1', 'dev-uninstall.ps1', 'uninstall.ps1')
    $want = @('install.bat', 'files\sotf-dlssg.dll', 'files\sotf-dlssg.ini', 'files\sotf-dlssg\sotf-dlssg-drs.exe', 'files\sotf-dlssg\uninstall.bat',
        'files\sotf-dlssg\collect-logs.bat', 'tools\uninstall.bat', 'tools\collect-logs.bat', 'scripts\install.ps1', 'scripts\dev-install.ps1', 'scripts\fetch-deps.ps1') +
        @($scripts | ForEach-Object { "scripts\$_"; "files\sotf-dlssg\scripts\$_" }) +
        @('INSTALL.md', 'INSTALL.ru.md', 'CHANGELOG.md', 'LICENSE', 'EXCEPTIONS.md', 'THIRD_PARTY_NOTICES.txt' | ForEach-Object { "docs\$_" })
    $diff = @(Compare-Object $files @($want | Sort-Object) | ForEach-Object { "$($_.SideIndicator) $($_.InputObject)" })
    Check ($diff.Count -eq 0) "it holds exactly the expected files ($($diff -join ', '))"
    Check ((@(Get-ZipEntryNames "$pkg.zip" | Where-Object { $_ -notlike '*/' })).Count -eq $want.Count) 'and so does the zip'
    foreach ($no in @('files\sl.interposer.dll', 'files\version.dll', 'files\dlssg_sm86.ini', 'files\MFGUnlocker.dll', 'files\nvngx_dlssg.dll')) { Check (Test-RehostedFile $no) "$no would be refused" }
    $old = @(Get-ChildItem -LiteralPath $pkg -Recurse -File -Include '*.ps1', '*.bat', '*.md', '*.txt', '*.ini' | Where-Object { [IO.File]::ReadAllText($_.FullName) -match '(?i)\bacs\.exe|assettocorsa|Content Manager|Custom Shaders|\bCSP\b' })
    Check ($old.Count -eq 0) "nothing in it still speaks of Assetto Corsa's files ($(($old | ForEach-Object { $_.Name }) -join ', '))"
}

# ---------------------------------------------------------------------------
# Install, upgrade, uninstall

Invoke-Case 'IN1: fresh install on an RTX 50 next to RedLoader, and the uninstall leaves the game as before' {
    $game = New-FakeGame 'IN1' -RedLoader
    $before = Get-TreeState $game
    $r = Install $game $gpu.Rtx50
    Check ($r.Code -eq 0) 'the install exits 0'
    Check (Test-Has $game 'dxgi.dll' $dllV1) 'the bridge is <game>\dxgi.dll'
    foreach ($n in $script:SfgSlRuntimeSha256.Keys) { Check (Test-Has $game "sotf-dlssg\sl\$n" (Join-Path $slReal $n)) "sotf-dlssg\sl\$n" }
    foreach ($n in @('uninstall.bat', 'collect-logs.bat', 'sotf-dlssg-drs.exe', 'scripts\uninstall.ps1', 'scripts\dev-common.ps1')) { Check (Test-Has $game "sotf-dlssg\$n" (Join-Path $pkg "files\sotf-dlssg\$n")) "sotf-dlssg\$n" }
    Check (Test-Has $game 'sotf-dlssg\sotf-dlssg.ini' (Join-Path $tools 'package\sotf-dlssg.ini')) 'the default settings'
    Check (-not (Test-Path -LiteralPath (Join-Path $game 'sotf-dlssg\spoof')) -and -not (Test-Path -LiteralPath (Join-Path $game 'sotf-dlssg\mfg'))) 'no dlssg_for_sm86 and no MFG-Unlocker'
    Check ((Get-ForeignState $game) -eq $before) 'RedLoader, its mods and the game''s files are untouched'
    Check ($r.Text -match 'RedLoader is installed') 'and the installer says so'
    $m = Get-Manifest $game
    Check ($m.state -eq 'installed' -and $m.schema -eq 1 -and @($m.files).Count -eq 17) "the record of the install lists its files ($(@($m.files).Count))"
    Check (@($m.files | Where-Object { -not (Test-Has $game $_.path (Join-Path $game $_.path)) -or (Get-Sha (Join-Path $game $_.path)) -ne $_.sha256 }).Count -eq 0) 'with their hashes'
    $r = Uninstall $game
    Check ($r.Code -eq 0) 'the uninstall exits 0'
    Check ((Get-TreeState $game) -eq $before) 'the game folder is exactly as it was'
    $r = Uninstall $game
    Check (Test-Refused $r) 'a second uninstall says that nothing is installed'
}

Invoke-Case 'IN2: an upgrade replaces the files and keeps the settings' {
    $game = New-FakeGame 'IN2'
    $before = Get-TreeState $game
    [void](Install $game $gpu.Rtx50)
    $ini = Join-Path $game 'sotf-dlssg\sotf-dlssg.ini'
    Write-Text $ini "[bridge]`r`nfg_multiplier=4`r`n"
    $changed = Join-Path $game 'sotf-dlssg\collect-logs.bat'
    Write-Text $changed 'changed by hand'
    # A file of the old version that the new one does not have.
    $gone = Join-Path $game 'sotf-dlssg\scripts\old-tool.ps1'
    Write-Text $gone 'old'
    $m = Get-Manifest $game
    $m.files = @($m.files) + [pscustomobject]@{ path = 'sotf-dlssg\scripts\old-tool.ps1'; sha256 = (Get-Sha $gone); part = 'tools' }
    Write-Text (Get-ManifestPath $game) ($m | ConvertTo-Json -Depth 8)
    $p2 = New-PackageCopy 'v2'
    Copy-Item -LiteralPath $dllV2 -Destination (Join-Path $p2 'files\sotf-dlssg.dll') -Force
    $r = Install $game $gpu.Rtx50 -From $p2
    Check ($r.Code -eq 0 -and $r.Text -match 'this run upgrades it') 'the second install is an upgrade'
    Check (Test-Has $game 'dxgi.dll' $dllV2) 'the new bridge is in place'
    Check ([IO.File]::ReadAllText($ini) -eq "[bridge]`r`nfg_multiplier=4`r`n") 'the settings are kept byte for byte'
    Check (-not (Test-Path -LiteralPath $gone)) 'a file the new version does not have is removed'
    $kept = @(Get-ChildItem -LiteralPath (Join-Path $game 'sotf-dlssg\install\backup') -File -ErrorAction SilentlyContinue)
    Check ($kept.Count -eq 1 -and [IO.File]::ReadAllText($kept[0].FullName) -eq 'changed by hand') 'a file changed by hand is replaced, with a copy kept; no other backups stay'
    Check ((Get-Manifest $game).installedUtc -eq $m.installedUtc) 'the record keeps the date of the first install'
    [void](Uninstall $game)
    Check ((Get-TreeState $game) -eq $before) 'the uninstall leaves the game folder as it was'
}

Invoke-Case 'IN3: a failure puts everything back' {
    $game = New-FakeGame 'IN3'
    $before = Get-TreeState $game
    # A file where the install needs a folder.
    $p = New-PackageCopy 'broken'
    Remove-Item -LiteralPath (Join-Path $p 'files\sotf-dlssg\scripts\dev-common.ps1')
    $r = Install $game $gpu.Rtx50 -From $p
    Check ((Test-Refused $r) -and (Get-TreeState $game) -eq $before) 'a package without the uninstaller''s scripts is refused, and nothing changes'
    [void](Install $game $gpu.Rtx30)
    $installed = Get-TreeState $game
    $p2 = New-PackageCopy 'v2-locked'
    Copy-Item -LiteralPath $dllV2 -Destination (Join-Path $p2 'files\sotf-dlssg.dll') -Force
    [IO.File]::AppendAllText((Join-Path $p2 'files\sotf-dlssg\collect-logs.bat'), "rem v2`r`n")
    $lock = [IO.File]::Open((Join-Path $game 'dxgi.dll'), 'Open', 'Read', 'Read')
    try { $r = Install $game $gpu.Rtx50 -From $p2 } finally { $lock.Dispose() }
    Check ($r.Code -ne 0 -and $r.Text -match 'rolled back') 'an upgrade that cannot replace the last file fails'
    Check ((Get-TreeState $game) -eq $installed) 'and the earlier install is back, dlssg_for_sm86 included'
}

Invoke-Case 'IN4: another program''s dxgi.dll is never replaced' {
    $unnamed = Join-Path $FakeRoot 'fake unnamed\dxgi.dll'
    New-FakePeDll $unnamed $goodExports -Marker 'another proxy'
    foreach ($c in @(@{ Name = 'ReShade'; Dll = $fakeReShade; Say = 'd3d11\.dll' }, @{ Name = 'another product'; Dll = $fakeOther; Say = 'Some Overlay' },
            @{ Name = 'an unnamed one'; Dll = $unnamed; Say = 'does not say which program' })) {
        $game = New-FakeGame "IN4-$($c.Name)"
        Copy-Item -LiteralPath $c.Dll -Destination (Join-Path $game 'dxgi.dll')
        $before = Get-TreeState $game
        $r = Install $game $gpu.Rtx50
        Check ((Test-Refused $r) -and $r.Text -match $c.Say) "$($c.Name): refused, with what to do"
        Check ((Get-TreeState $game) -eq $before) "$($c.Name): nothing changed"
        $r = Uninstall $game
        Check ((Test-Refused $r) -and (Get-TreeState $game) -eq $before) "$($c.Name): the uninstaller leaves it as well"
    }
    $game = New-FakeGame 'IN4-later'
    [void](Install $game $gpu.Rtx50)
    Copy-Item -LiteralPath $fakeReShade -Destination (Join-Path $game 'dxgi.dll') -Force
    $r = Install $game $gpu.Rtx50
    Check ((Test-Refused $r) -and (Test-Has $game 'dxgi.dll' $fakeReShade)) 'ReShade installed over sotf-dlssg: an upgrade is refused'
    $r = Uninstall $game
    Check ($r.Code -eq 0 -and (Test-Has $game 'dxgi.dll' $fakeReShade) -and -not (Test-Path -LiteralPath (Join-Path $game 'sotf-dlssg'))) 'the uninstall removes sotf-dlssg and keeps ReShade'
}

Invoke-Case 'IN5: wrong folders are refused' {
    $empty = Join-Path $FakeRoot 'games\IN5\empty'
    New-Item -ItemType Directory -Path $empty -Force | Out-Null
    $r = Install $empty $gpu.Rtx50
    Check ((Test-Refused $r) -and $r.Text -match 'has no SonsOfTheForest\.exe') 'a folder without the game'
    $server = New-FakeGame 'IN5-server'
    Write-Text (Join-Path $server 'SonsOfTheForestDS.exe') 'fake server'
    $before = Get-TreeState $server
    $r = Install $server $gpu.Rtx50
    Check ((Test-Refused $r) -and $r.Text -match 'dedicated server' -and (Get-TreeState $server) -eq $before) 'a dedicated server'
    $r = Install (Join-Path $FakeRoot 'games\IN5\missing') $gpu.Rtx50
    Check (Test-Refused $r) 'a folder that does not exist'
}

Invoke-Case 'IN6: nothing happens while the game runs' {
    $game = New-FakeGame 'IN6'
    [void](Install $game $gpu.Rtx50)
    $before = Get-TreeState $game
    # A program of our own with the game's name that only sleeps.
    $exe = Join-Path $FakeRoot 'running\SonsOfTheForest.exe'
    New-Item -ItemType Directory -Path (Split-Path -Parent $exe) -Force | Out-Null
    Add-Type -TypeDefinition 'public static class SfgSleeper { public static void Main() { System.Threading.Thread.Sleep(120000); } }' -OutputAssembly $exe -OutputType WindowsApplication
    $p = Start-Process -FilePath $exe -PassThru
    try {
        $r = Install $game $gpu.Rtx50
        Check ((Test-Refused $r) -and $r.Text -match 'is running' -and (Get-TreeState $game) -eq $before) 'the install is refused'
        $r = Uninstall $game
        Check ((Test-Refused $r) -and $r.Text -match 'is running' -and (Get-TreeState $game) -eq $before) 'the uninstall is refused'
    } finally {
        Stop-Process -Id $p.Id -Force
        $p.WaitForExit()
    }
}

Invoke-Case 'IN7: a folder this account may not write into' {
    $game = New-FakeGame 'IN7'
    $before = Get-TreeState $game
    & icacls.exe $game /deny '*S-1-1-0:(WD,AD)' | Out-Null
    try {
        $r = Install $game $gpu.Rtx50
        Check ((Test-Refused $r) -and $r.Text -match 'may not write|does not let even an administrator write') 'the install stops before any download'
    } finally {
        & icacls.exe $game /remove:d '*S-1-1-0' | Out-Null
    }
    Check ((Get-TreeState $game) -eq $before) 'and changes nothing'
    $a = @(Get-InstallElevationArguments @{ NoPause = [switch]$true; SmoothMotion = 'Off' } 'D:\My Games\SOTF')
    Check (($a -join '|') -match '-GameDir\|D:\\My Games\\SOTF' -and $a -contains '-Elevated' -and $a -contains '-NoPause' -and ($a -join '|') -match '-SmoothMotion\|Off') 'the run with administrator rights gets the folder and the options'
}

# ---------------------------------------------------------------------------
# GPU families

Invoke-Case 'GP1: each GPU family gets what it needs' {
    foreach ($c in @(
            @{ Name = 'RTX 20'; Gpu = $gpu.Rtx20; Spoof = $true; Mfg = $false; Say = 'an RTX 20 GPU' },
            @{ Name = 'RTX 30'; Gpu = $gpu.Rtx30; Spoof = $true; Mfg = $false; Say = 'an RTX 30' },
            @{ Name = 'RTX 2050 laptop with an Intel GPU'; Gpu = "$($gpu.Intel),$($gpu.Rtx2050)"; Spoof = $true; Mfg = $false; Say = 'dlssg_for_sm86' },
            @{ Name = 'RTX 40'; Gpu = $gpu.Rtx40; Spoof = $false; Mfg = $true; Say = 'MFG-Unlocker lifts that limit' },
            @{ Name = 'RTX 40 laptop with an AMD GPU'; Gpu = "$($gpu.Amd),$($gpu.Rtx40)"; Spoof = $false; Mfg = $true; Say = 'MFG-Unlocker' },
            @{ Name = 'RTX 50'; Gpu = $gpu.Rtx50; Spoof = $false; Mfg = $false; Say = 'natively' },
            @{ Name = 'RTX 40 and RTX 30 together'; Gpu = "$($gpu.Rtx40),$($gpu.Rtx30)"; Spoof = $false; Mfg = $false; Say = 'needs a PC whose NVIDIA GPUs are all RTX 40' },
            @{ Name = 'GTX 16'; Gpu = $gpu.Gtx16; Spoof = $false; Mfg = $false; Say = 'cannot run DLSS Frame Generation' })) {
        $game = New-FakeGame "GP1-$($c.Name)" -RedLoader
        $before = Get-TreeState $game
        $r = Install $game $c.Gpu
        Check ($r.Code -eq 0 -and $r.Text.Contains($c.Say)) "$($c.Name): installed, and it says '$($c.Say)'"
        Check ((Test-HasSpoof $game) -eq $c.Spoof -and (Test-Path -LiteralPath (Join-Path $game 'sotf-dlssg\spoof')) -eq $c.Spoof) "$($c.Name): dlssg_for_sm86 $(if ($c.Spoof) { 'is there' } else { 'is not' })"
        Check ((Test-HasMfg $game) -eq $c.Mfg -and (Test-Path -LiteralPath (Join-Path $game 'sotf-dlssg\mfg')) -eq $c.Mfg) "$($c.Name): MFG-Unlocker $(if ($c.Mfg) { 'is there' } else { 'is not' })"
        Check ((Get-ForeignState $game) -eq $before) "$($c.Name): RedLoader's version.dll is untouched"
        [void](Uninstall $game)
        Check ((Get-TreeState $game) -eq $before) "$($c.Name): the uninstall leaves the game folder as it was"
    }
    $game = New-FakeGame 'GP1-none'
    $before = Get-TreeState $game
    $r = Install $game $gpu.Amd
    Check ((Test-Refused $r) -and $r.Text -match 'no NVIDIA GPU' -and (Get-TreeState $game) -eq $before) 'no NVIDIA GPU: refused, nothing changed'
}

Invoke-Case 'GP2: another GPU, -NoSpoof and -NoMfgUnlocker remove what is no longer wanted' {
    $game = New-FakeGame 'GP2'
    [void](Install $game $gpu.Rtx30)
    $r = Install $game $gpu.Rtx40
    Check ($r.Code -eq 0 -and -not (Test-Path -LiteralPath (Join-Path $game 'sotf-dlssg\spoof')) -and (Test-HasMfg $game)) 'RTX 30 to RTX 40: MFG-Unlocker instead of dlssg_for_sm86'
    $r = Install $game $gpu.Rtx40 @('-NoMfgUnlocker')
    Check ($r.Code -eq 0 -and -not (Test-Path -LiteralPath (Join-Path $game 'sotf-dlssg\mfg'))) '-NoMfgUnlocker removes MFG-Unlocker'
    [void](Install $game $gpu.Rtx30)
    $r = Install $game $gpu.Rtx30 @('-NoSpoof')
    Check ($r.Code -eq 0 -and -not (Test-Path -LiteralPath (Join-Path $game 'sotf-dlssg\spoof'))) '-NoSpoof removes dlssg_for_sm86'
}

Invoke-Case 'GP3: the installed add-ons are used again, and a changed dlssg_sm86.ini stays' {
    $game = New-FakeGame 'GP3'
    [void](Install $game $gpu.Rtx30)
    $r = Install $game $gpu.Rtx30 @('-SpoofSourceDir', (Join-Path $FakeRoot 'nothing here'))
    Check ($r.Code -eq 0 -and $r.Text -match 'dlssg_for_sm86 0\.3\.5 is already here and intact') 'dlssg_for_sm86 is not downloaded again'
    $ini = Join-Path $game 'sotf-dlssg\spoof\dlssg_sm86.ini'
    Write-Text $ini "[general]`r`nlog=0`r`n"
    foreach ($run in 1, 2) {
        $r = Install $game $gpu.Rtx30
        Check ($r.Code -eq 0 -and [IO.File]::ReadAllText($ini) -eq "[general]`r`nlog=0`r`n" -and $r.Text -match 'stays as it is') "upgrade ${run}: the changed ini stays"
    }
    $game = New-FakeGame 'GP3-40'
    [void](Install $game $gpu.Rtx40)
    $r = Install $game $gpu.Rtx40 @('-MfgSourceDir', (Join-Path $FakeRoot 'nothing here'))
    Check ($r.Code -eq 0 -and (Test-HasMfg $game) -and $r.Text -match 'MFG-Unlocker 1\.5\.0-hotfix\.1 is already here') 'MFG-Unlocker is not downloaded again'
}

Invoke-Case 'GP4: MFG-Unlocker that the user installed stays the only one' {
    $game = New-FakeGame 'GP4'
    Copy-Item -LiteralPath $mfgDll -Destination (Join-Path $game 'winmm.dll')
    Write-Text (Join-Path $game 'RTXMFG-Universal.json') '{}'
    $before = Get-TreeState $game
    $r = Install $game $gpu.Rtx40
    Check ($r.Code -eq 0 -and $r.Text -match 'already have MFG-Unlocker' -and -not (Test-Path -LiteralPath (Join-Path $game 'sotf-dlssg\mfg'))) 'no second copy is added'
    [void](Uninstall $game)
    Check ((Get-TreeState $game) -eq $before) 'the uninstall keeps it and its settings'
}

Invoke-Case 'GP5: with dlssg_for_sm86 next to the exe (the constant set to ''''), RedLoader''s version.dll stays' {
    $p = New-PackageCopy 'spoof-in-game-folder'
    foreach ($f in @('scripts\dev-common.ps1', 'files\sotf-dlssg\scripts\dev-common.ps1')) {
        $path = Join-Path $p $f
        $text = [IO.File]::ReadAllText($path)
        $new = $text.Replace("`$script:SfgSpoofRelDir = 'sotf-dlssg\spoof'", "`$script:SfgSpoofRelDir = ''")
        if ($new -eq $text) { throw 'the constant was not found' }
        [IO.File]::WriteAllText($path, $new)
    }
    $game = New-FakeGame 'GP5'
    $before = Get-TreeState $game
    $r = Install $game $gpu.Rtx30 -From $p
    Check ($r.Code -eq 0 -and (Test-Has $game 'version.dll' (Join-Path $spoofSrc 'version.dll')) -and (Test-Has $game 'dlssg_sm86.ini' (Join-Path $spoofSrc 'dlssg_sm86.ini'))) 'without RedLoader both files go next to the exe'
    $r = Invoke-Tool (Join-Path $p 'scripts\uninstall.ps1') @('-GameDir', $game, '-NoPause', '-NoElevate')
    Check ($r.Code -eq 0 -and (Get-TreeState $game) -eq $before) 'and the uninstall removes them'
    $game = New-FakeGame 'GP5-red' -RedLoader
    $before = Get-TreeState $game
    $r = Install $game $gpu.Rtx30 -From $p
    Check ($r.Code -eq 0 -and $r.Text -match 'belongs to another program' -and (Get-ForeignState $game) -eq $before) 'with RedLoader: its version.dll stays, with a warning'
}

# ---------------------------------------------------------------------------
# Failed downloads

Invoke-Case 'DL1: a failed or wrong download' {
    $game = New-FakeGame 'DL1'
    $before = Get-TreeState $game
    $r = Install $game $gpu.Rtx50 @('-FailDownloads') -Without @('-StreamlineDir')
    Check ((Test-Refused $r) -and $r.Text.Contains('streamline-sdk-v2.14.1.zip') -and $r.Text -match 'next to\s+install\.bat' -and $r.Text.Contains('https://github.com/NVIDIA-RTX/Streamline/releases/download/')) 'Streamline: refused, with the address and the file to save by hand'
    Check ((Get-TreeState $game) -eq $before) 'and nothing changed'
    $p = New-PackageCopy 'wrong-zip'
    Write-Text (Join-Path $p 'streamline-sdk-v2.14.1.zip') 'not a zip'
    $r = Install $game $gpu.Rtx50 @('-FailDownloads') -Without @('-StreamlineDir') -From $p
    Check ((Test-Refused $r) -and $r.Text -match "it is not NVIDIA's file" -and (Get-TreeState $game) -eq $before) 'a wrong file put there by hand is refused'
    $r = Install $game $gpu.Rtx30 @('-FailDownloads') -Without @('-SpoofSourceDir', '-SpoofPins')
    Check ((Test-Refused $r) -and $r.Text -match 'raw\.githubusercontent\.com/sdli1995/dlssg_for_sm86' -and (Get-TreeState $game) -eq $before) 'dlssg_for_sm86 on an RTX 30: refused, nothing changed'
    $r = Install $game $gpu.Rtx30 @('-SpoofPins', (New-SpoofPinsFile 'wrong' @{ 'version.dll' = @{ sha256 = ('0' * 64) } }))
    Check ((Test-Refused $r) -and (Get-TreeState $game) -eq $before) 'dlssg_for_sm86 with another SHA-256: refused, nothing changed'
    foreach ($c in @(@{ Name = 'failed'; Extra = @('-FailDownloads'); Without = @('-MfgSourceDir', '-MfgPins') },
            @{ Name = 'wrong'; Extra = @('-MfgPins', (New-MfgPinsFile 'wrong' $mfgZip @{ zipSha256 = ('0' * 64) })); Without = @() })) {
        $game = New-FakeGame "DL1-mfg-$($c.Name)"
        $r = Install $game $gpu.Rtx40 $c.Extra -Without $c.Without
        Check ($r.Code -eq 0 -and $r.Text -match 'runs at 2X' -and (Test-Has $game 'dxgi.dll' $dllV1) -and -not (Test-Path -LiteralPath (Join-Path $game 'sotf-dlssg\mfg'))) "MFG-Unlocker, $($c.Name) download: a warning, and everything else is installed"
    }
}

Invoke-Case 'DL2: an intact installed Streamline is used again' {
    $game = New-FakeGame 'DL2'
    [void](Install $game $gpu.Rtx50)
    $r = Install $game $gpu.Rtx50 @('-FailDownloads') -Without @('-StreamlineDir')
    Check ($r.Code -eq 0 -and $r.Text -match 'already installed and intact') 'an upgrade without a network works'
    [IO.File]::AppendAllText((Join-Path $game 'sotf-dlssg\sl\sl.pcl.dll'), 'x')
    $r = Install $game $gpu.Rtx50 @('-FailDownloads') -Without @('-StreamlineDir')
    Check ((Test-Refused $r) -and $r.Text -match 'sl\.pcl\.dll has SHA-256') 'a damaged one is downloaded again'
}

Invoke-Case 'DL3: Streamline DLLs without NVIDIA''s signature are refused' {
    $dir = Join-Path $FakeRoot 'streamline unsigned'
    New-Item -ItemType Directory -Path $dir | Out-Null
    foreach ($n in $script:SfgSlRuntimeSha256.Keys) { Copy-Item -LiteralPath (Join-Path $slReal $n) -Destination $dir }
    Remove-PeSignature (Join-Path $dir 'sl.pcl.dll')
    $game = New-FakeGame 'DL3'
    $before = Get-TreeState $game
    $r = Install $game $gpu.Rtx50 @('-StreamlineDir', $dir)
    Check ($r.Code -ne 0 -and $r.Text -match 'sl\.pcl\.dll: signature status' -and (Get-TreeState $game) -eq $before) 'refused, nothing changed'
}

# ---------------------------------------------------------------------------
# NVIDIA Smooth Motion

Invoke-Case 'SM1: Smooth Motion goes off after a yes, and the uninstall restores it' {
    foreach ($c in @(@{ Name = 'not set'; App = $null; Off = 5 }, @{ Name = 'set to 3'; App = 3; Off = 1 })) {
        $game = New-FakeGame "SM1-$($c.Name)"
        $drs = New-FakeDrs "SM1-$($c.Name)" -App $c.App
        $r = Install $game $gpu.Rtx50 @('-DrsHelper', $drs, '-SmoothMotion', 'Off')
        Check ($r.Code -eq 0 -and $r.Text -match 'turned off for this game') "$($c.Name): turned off"
        Check ((Get-FakeDrsState $drs).app -eq $c.Off -and (Get-FakeDrsCalls $drs) -eq 'status,off') "$($c.Name): only the DX11 bit is cleared ($($c.Off))"
        $rec = Get-ManifestDriverProfile (Get-Manifest $game)
        Check ($rec.profile -eq 'Sons of the Forest' -and $rec.written -eq $c.Off) "$($c.Name): the change is recorded"
        $r = Install $game $gpu.Rtx50 @('-DrsHelper', $drs, '-SmoothMotion', 'Off')
        Check ($r.Code -eq 0 -and $r.Text -match 'since an earlier install' -and (Get-ManifestDriverProfile (Get-Manifest $game)).written -eq $c.Off) "$($c.Name): an upgrade keeps the record"
        $r = Uninstall $game @('-DrsHelper', $drs)
        Check ($r.Code -eq 0 -and (Get-FakeDrsState $drs).app -eq $c.App) "$($c.Name): the uninstall puts the old state back"
    }
}

Invoke-Case 'SM2: nothing is changed without a yes' {
    $game = New-FakeGame 'SM2'
    $drs = New-FakeDrs 'SM2'
    $r = Install $game $gpu.Rtx40 @('-DrsHelper', $drs)
    Check ($r.Code -eq 0 -and $r.Text -match 'this session cannot be asked' -and (Get-FakeDrsCalls $drs) -eq 'status') 'a session that cannot be asked: only read, with the steps by hand'
    $r = Install $game $gpu.Rtx40 @('-DrsHelper', $drs, '-SmoothMotion', 'Keep')
    Check ($r.Code -eq 0 -and (Get-FakeDrsCalls $drs) -eq 'status') '-SmoothMotion Keep: not even read'
    $r = Install $game $gpu.Rtx40 @('-DrsHelper', $drs, '-SmoothMotion', 'Off', '-DrsDeclineUac')
    Check ($r.Code -eq 0 -and $r.Text -match 'was not turned off' -and $null -eq (Get-FakeDrsState $drs).app -and -not (Get-ManifestDriverProfile (Get-Manifest $game))) 'the Windows prompt declined: a warning, and nothing is recorded'
    foreach ($g in @('Rtx20', 'Rtx30')) {
        $drs = New-FakeDrs "SM2-$g"
        $r = Install (New-FakeGame "SM2-$g") $gpu[$g] @('-DrsHelper', $drs, '-SmoothMotion', 'Off')
        Check ($r.Code -eq 0 -and (Get-FakeDrsCalls $drs) -eq '') "$g has no Smooth Motion: the driver profile is not touched"
    }
}

Invoke-Case 'SM3: a problem with the driver profile is a warning' {
    foreach ($c in @(@{ Name = 'no driver'; Args = @{ NoDriver = $true } }, @{ Name = 'no profile'; Args = @{ Profile = '' } }, @{ Name = 'another game''s profile'; Args = @{ Profile = 'Other'; Foreign = $true } },
            @{ Name = 'no rights'; Args = @{ SaveFails = 'admin' } })) {
        $game = New-FakeGame "SM3-$($c.Name)"
        $a = $c.Args
        $drs = New-FakeDrs "SM3-$($c.Name)" @a
        $r = Install $game $gpu.Rtx50 @('-DrsHelper', $drs, '-SmoothMotion', 'Off')
        Check ($r.Code -eq 0 -and $r.Text -match 'WARNING: NVIDIA Smooth Motion was not turned off' -and (Test-Has $game 'dxgi.dll' $dllV1)) "$($c.Name): installed, with a warning"
        Check (-not (Get-ManifestDriverProfile (Get-Manifest $game))) "$($c.Name): nothing is recorded"
    }
    $game = New-FakeGame 'SM3-readback'
    $drs = New-FakeDrs 'SM3-readback' -OffFails 'readback'
    $r = Install $game $gpu.Rtx50 @('-DrsHelper', $drs, '-SmoothMotion', 'Off')
    Check ((Get-ManifestDriverProfile (Get-Manifest $game)).written -eq 5) 'a helper that fails after it saved the change: the change is recorded all the same'
}

Invoke-Case 'SM4: the uninstall leaves a setting that was changed since' {
    $game = New-FakeGame 'SM4'
    $drs = New-FakeDrs 'SM4'
    [void](Install $game $gpu.Rtx50 @('-DrsHelper', $drs, '-SmoothMotion', 'Off'))
    $s = Get-FakeDrsState $drs
    $s.app = 0
    Set-FakeDrsState $drs $s
    $r = Uninstall $game @('-DrsHelper', $drs)
    Check ($r.Code -eq 0 -and $r.Text -match 'left as it is' -and (Get-FakeDrsState $drs).app -eq 0) 'changed since: left, without a prompt'
    [void](Install $game $gpu.Rtx50 @('-DrsHelper', (New-FakeDrs 'SM4-b'), '-SmoothMotion', 'Off'))
    $r = Uninstall $game @('-DrsHelper', (Join-Path $FakeRoot 'drs\SM4-b\sotf-dlssg-drs.ps1'), '-DrsDeclineUac')
    Check ($r.Code -eq 0 -and $r.Text -match 'was not restored' -and $r.Text -match 'NVIDIA Profile Inspector' -and -not (Test-Path -LiteralPath (Join-Path $game 'sotf-dlssg'))) 'the prompt declined: the steps by hand, and the rest is removed'
}

# ---------------------------------------------------------------------------
# The uninstaller

# What the bridge and the two add-ons write while the game runs.
function Add-RunFiles([string]$Game) {
    Write-Text (Join-Path $Game 'sotf-dlssg\logs\bridge.log') "log`r`n"
    Write-Text (Join-Path $Game 'dlssg_sm86\logs\loader_1.jsonl') '{}'
    foreach ($f in @(Get-MfgOwnFiles $Game)) { Write-Text $f '{}' }
}

Invoke-Case 'UN1: what the add-ons wrote goes too, unless it was there before' {
    foreach ($c in @(@{ Gpu = 'Rtx30'; Gone = 'dlssg_sm86' }, @{ Gpu = 'Rtx40'; Gone = 'RTXMFG-Universal.json' })) {
        $game = New-FakeGame "UN1-$($c.Gpu)"
        $before = Get-TreeState $game
        [void](Install $game $gpu[$c.Gpu])
        Write-Text (Join-Path $game 'sotf-dlssg\logs\bridge.log') "log`r`n"
        if ($c.Gpu -eq 'Rtx30') { Write-Text (Join-Path $game 'dlssg_sm86\logs\loader_1.jsonl') '{}' } else { foreach ($f in @(Get-MfgOwnFiles $game)) { Write-Text $f '{}' } }
        [void](Uninstall $game)
        Check ((Get-TreeState $game) -eq $before) "$($c.Gpu): the game folder is as before"
        Check (@(Get-MfgOwnFiles $game | Where-Object { Test-Path -LiteralPath $_ }).Count -eq 0) "$($c.Gpu): no log is left in %TEMP%"
        $game = New-FakeGame "UN1-$($c.Gpu)-had"
        Add-RunFiles $game
        Remove-Item -LiteralPath (Join-Path $game 'sotf-dlssg') -Recurse -Force
        $before = Get-TreeState $game
        [void](Install $game $gpu[$c.Gpu])
        [void](Uninstall $game)
        Check ((Get-TreeState $game) -eq $before) "$($c.Gpu): files that were there before the install stay"
    }
}

Invoke-Case 'UN2: -KeepData keeps the settings and the logs' {
    $game = New-FakeGame 'UN2'
    [void](Install $game $gpu.Rtx50)
    Write-Text (Join-Path $game 'sotf-dlssg\logs\bridge.log') "log`r`n"
    $r = Uninstall $game @('-KeepData')
    $left = @(Get-ChildItem -LiteralPath (Join-Path $game 'sotf-dlssg') -Recurse -File | ForEach-Object { $_.Name } | Sort-Object) -join '|'
    Check ($r.Code -eq 0 -and $left -eq 'bridge.log|sotf-dlssg.ini' -and -not (Test-Path -LiteralPath (Join-Path $game 'dxgi.dll'))) "only those two are left ($left)"
    $r = Install $game $gpu.Rtx50
    Check ($r.Code -eq 0 -and $r.Text -match 'kept your settings') 'and the next install uses them'
}

Invoke-Case 'UN3: uninstall.bat in the game folder removes everything, itself included' {
    foreach ($mode in @('plain', 'with administrator rights')) {
        $game = New-FakeGame "UN3-$mode" -RedLoader
        $before = Get-TreeState $game
        [void](Install $game $gpu.Rtx30)
        $r = Invoke-Bat (Join-Path $game 'sotf-dlssg\uninstall.bat') @('-NoPause', $(if ($mode -eq 'plain') { '-NoElevate' } else { '-FakeElevation' }))
        Check ($r.Code -eq 0) "${mode}: uninstall.bat exits 0"
        Check ((Get-TreeState $game) -eq $before) "${mode}: the game folder is as before"
        Check ($r.StdErr.Trim() -eq '') "${mode}: cmd.exe does not complain about the deleted batch file"
    }
}

Invoke-Case 'UN4: an uninstall works without the record of the install, and never follows a link' {
    $game = New-FakeGame 'UN4'
    $before = Get-TreeState $game
    [void](Install $game $gpu.Rtx30)
    Remove-Item -LiteralPath (Get-ManifestPath $game) -Force
    $outside = Join-Path $FakeRoot 'outside'
    Write-Text (Join-Path $outside 'precious.txt') 'keep me'
    & cmd.exe /d /c mklink /J "$(Join-Path $game 'sotf-dlssg\link')" "$outside" | Out-Null
    $r = Uninstall $game
    Check ($r.Code -eq 0 -and (Get-TreeState $game) -eq $before) 'the game folder is as before'
    Check (Test-Path -LiteralPath (Join-Path $outside 'precious.txt')) 'what a junction in the folder pointed to is still there'
}

# ---------------------------------------------------------------------------
# The folder window

function Install-Picked([string]$Steam, [string]$Picker, [string[]]$Extra = @()) {
    return Invoke-Tool (Join-Path $pkg 'scripts\install.ps1') (@('-SteamPath', $Steam, '-FolderPicker', $Picker, '-AssumeInteractive', '-StreamlineDir', $slReal,
            '-NoSpoof', '-NoMfgUnlocker', '-GpuDeviceIds', $gpu.Rtx50, '-DrsHelper', $noDrs, '-NoPause', '-NoElevate') + $Extra)
}

Invoke-Case 'FP1: install.bat asks for the folder in a window, with the one from Steam selected' {
    $steam = New-FakeSteam 'FP1'
    $wrong = Join-Path $FakeRoot 'games\FP1-wrong'
    New-Item -ItemType Directory -Path $wrong -Force | Out-Null
    $picker = New-FakePicker 'FP1' @($wrong, $steam.Game)
    $r = Install-Picked $steam.Steam $picker
    $calls = @(Get-PickerCalls $picker)
    Check ($r.Code -eq 0 -and (Test-Has $steam.Game 'dxgi.dll' $dllV1)) 'the chosen folder gets the install'
    Check ($calls.Count -eq 3 -and $calls[0].StartsWith("pick|$($steam.Game)|") -and $calls[1] -match '^warn\|.*has no SonsOfTheForest\.exe' -and $calls[2].StartsWith('pick|')) 'a wrong folder gets a warning, and the window opens again'
    $steam = New-FakeSteam 'FP1-cancel'
    $before = Get-TreeState $steam.Game
    $r = Install-Picked $steam.Steam (New-FakePicker 'FP1-cancel' @('<cancel>'))
    Check ($r.Code -eq 1 -and $r.Text -match 'cancelled: no game folder was chosen; nothing was changed' -and (Get-TreeState $steam.Game) -eq $before) 'Cancel ends the install'
    $picker = New-FakePicker 'FP1-nodialog' @('<cancel>')
    $r = Install-Picked $steam.Steam $picker @('-NoFolderDialog')
    Check ($r.Code -eq 0 -and @(Get-PickerCalls $picker).Count -eq 0 -and (Test-Has $steam.Game 'dxgi.dll' $dllV1)) '-NoFolderDialog takes the folder from Steam'
    Initialize-FolderPickerShim
    Check $true 'the Explorer window''s shim compiles'
}

Invoke-Case 'FP2: install.bat passes its arguments on, and says so when the zip was not unpacked' {
    $game = New-FakeGame 'FP2 with spaces'
    $r = Invoke-Bat (Join-Path $pkg 'install.bat') @('-GameDir', $game, '-StreamlineDir', $slReal, '-NoSpoof', '-NoMfgUnlocker', '-GpuDeviceIds', $gpu.Rtx50, '-DrsHelper', $noDrs, '-NoPause', '-NoElevate')
    Check ($r.Code -eq 0 -and (Test-Has $game 'dxgi.dll' $dllV1)) 'install.bat installs'
    $alone = Join-Path $FakeRoot 'packages\alone\install.bat'
    Write-Text $alone ([IO.File]::ReadAllText((Join-Path $pkg 'install.bat')))
    $r = Invoke-Bat $alone @('-GameDir', $game, '-StreamlineDir', $slReal, '-NoSpoof', '-NoMfgUnlocker', '-GpuDeviceIds', $gpu.Rtx50, '-DrsHelper', $noDrs, '-NoPause', '-NoElevate')
    Check ($r.Code -eq 1 -and $r.Text -match 'Unpack the whole zip first') 'alone it asks to unpack the zip'
}

# ---------------------------------------------------------------------------
# collect-logs.ps1 and collect-sysinfo.ps1

# Player.log and SonsGameSettings.cfg with the kinds of lines the game writes;
# every personal value in them holds one of $secrets.
$secrets = @('76561198000000042', 'Secret Server', 'hunter2', 'JaneRoe', 'SECRET-PC', '203.0.113.9', '109775240000000001', 'hello chat', 'jane@example.com', 'D:\Private')
$playerLog = @'
Mono path[0] = 'D:/Private/Sons Of The Forest/SonsOfTheForest_Data/Managed'
Initialize engine version: 2022.2.16f1 (d535843d11e1)
[Subsystems] Discovering subsystems at path C:/Users/JaneRoe/Sons Of The Forest/SonsOfTheForest_Data/UnitySubsystems
GfxDevice: creating device client; threaded=1; jobified=1
Direct3D:
    Version:  Direct3D 11.0 [level 11.1]
    Renderer: NVIDIA GeForce RTX 3080 (ID=0x2206)
    Vendor:   NVIDIA
    VRAM:     10051 MB
    Driver:   32.0.16.2147
Command line: SonsOfTheForest.exe +connect 203.0.113.9:8766 +password hunter2
User data path: C:/Users/JaneRoe/AppData/LocalLow/Endnight/SonsOfTheForest
Version : 53951
DeviceName : SECRET-PC
OperatingSystem : Windows 10  (10.0.19045) 64bit
GraphicsDeviceName : NVIDIA GeForce RTX 3080
GraphicsMemorySize : 10051
Fps Limiter set to 60
Fps Limiter set to 60
Steam user 76561198000000042 JaneRoe logged in, jane@example.com
LobbyChatUpdate {"m_ulSteamIDLobby":109775240000000001,"m_ulSteamIDUserChanged":76561198000000042}
Joining Secret Server (203.0.113.9:8766)
[Chat] JaneRoe: hello chat, New resolution is 1 x 1
New resolution is 2560 x 1440 JaneRoe
d3d11: failed to create 2D texture id=1 width=16384 [HRESULT 0x887A0005]
Crash!!!
0x00007FFB12345678 (dxgi) DXGIDeclareAdapterRemovalSupport C:\Users\JaneRoe\x
'@
$settings = '{"_settings":[{"Name":"Graphics.Dlss","SettingType":3,"StringValue":"Quality"},{"Name":"Display.FullScreen","SettingType":0,"BoolValue":true},{"Name":"Graphics.Gamma","SettingType":1,"FloatValue":1.5},{"Name":"Camera.FovOffset","SettingType":1,"FloatValue":10.0},{"Name":"Graphics.Odd","SettingType":3,"StringValue":"C:\\Users\\JaneRoe"},{"Name":"Multiplayer.ServerName","SettingType":3,"StringValue":"Secret Server"},{"Name":"Multiplayer.Password","SettingType":3,"StringValue":"hunter2"},{"Name":"Audio.Device","SettingType":3,"StringValue":"JaneRoe"}]}'

function Get-CollectedZip([string]$Game, [string]$SettingsDir, [string]$Name, [string[]]$Extra = @()) {
    $out = Join-Path $FakeRoot "collected\$Name"
    New-Item -ItemType Directory -Path $out -Force | Out-Null
    $r = Invoke-Tool (Join-Path $tools 'collect-logs.ps1') (@('-GameDir', $Game, '-SettingsDir', $SettingsDir, '-OutDir', $out, '-SkipSysinfo', '-NoPause') + $Extra)
    $items = @(Get-ChildItem -LiteralPath $out -Force)
    Check ($r.Code -eq 0 -and $items.Count -eq 1 -and $items[0].Name -match '^sotf-dlssg-logs-\d{8}-\d{6}\.zip$') "${Name}: exactly one zip is written"
    $all = [ordered]@{}
    if ($items.Count) { foreach ($n in @(Get-ZipEntryNames $items[0].FullName)) { $all[$n] = Get-ZipEntryText $items[0].FullName $n } }
    return $all
}

Invoke-Case 'CL1: the zip has the logs and the graphics facts, and nothing personal' {
    $game = New-FakeGame 'CL1' -RedLoader
    [void](Install $game $gpu.Rtx30)
    Write-Text (Join-Path $game 'sotf-dlssg\logs\bridge.log') "frame generation on; C:\Users\JaneRoe\x 76561198000000042`r`n"
    Write-Text (Join-Path $game 'dlssg_sm86\logs\loader_1.jsonl') '{"path":"C:\\Users\\JaneRoe\\y"}'
    $dir = Join-Path $FakeRoot 'endnight\SonsOfTheForest'
    Write-Text (Join-Path $dir 'Player.log') $playerLog
    Write-Text (Join-Path $dir 'Player-prev.log') $playerLog
    Write-Text (Join-Path $dir 'SonsGameSettings.cfg') $settings
    Write-Text (Join-Path $dir 'Saves\76561198000000042\save.json') 'Secret Server'
    $before = "$(Get-TreeState $game)`n$(Get-TreeState $dir)"
    $zip = Get-CollectedZip $game $dir 'CL1'
    Check ("$(Get-TreeState $game)`n$(Get-TreeState $dir)" -eq $before) 'nothing in the game or the settings folder changed'
    foreach ($n in @('sotf-dlssg/logs/bridge.log', 'sotf-dlssg/sotf-dlssg.ini', 'sotf-dlssg/install/manifest.json', 'dlssg_sm86/loader_1.jsonl', 'game-files.txt', 'player-log.txt',
            'player-prev-log.txt', 'graphics-settings.txt', 'crash-events.txt', 'collect-logs.txt')) { Check ($zip.Contains($n)) "it holds $n" }
    $log = [string]$zip['player-log.txt']
    foreach ($want in @('Initialize engine version: 2022.2.16f1', 'Renderer: NVIDIA GeForce RTX 3080 (ID=0x2206)', 'Driver:   32.0.16.2147', 'Version : 53951', 'OperatingSystem : Windows 10  (10.0.19045)',
            'Fps Limiter set to 60', 'New resolution is 2560 x 1440', 'd3d11: failed to create 2D texture', 'Crash!!!', '0x00007FFB12345678 (dxgi)')) { Check ($log.Contains($want)) "player-log.txt has '$want'" }
    Check (([regex]::Matches($log, 'Fps Limiter')).Count -eq 1) 'a repeated line comes once'
    $set = [string]$zip['graphics-settings.txt'] -replace "`r", ''
    Check ($set -eq "Graphics.Dlss = Quality`nDisplay.FullScreen = True`nGraphics.Gamma = 1.5`nCamera.FovOffset = 10.0`nGraphics.Odd = (left out)") "graphics-settings.txt has the graphics settings only ($($set -replace "`n", '; '))"
    foreach ($secret in $secrets) {
        $where = @($zip.Keys | Where-Object { "$_ $($zip[$_])".IndexOf($secret, [StringComparison]::OrdinalIgnoreCase) -ge 0 })
        Check ($where.Count -eq 0) "'$secret' is nowhere in the zip ($($where -join ', '))"
    }
    $name = [Environment]::UserName
    Check (@($zip.Keys | Where-Object { $zip[$_] -match "(?i)[\\/]users[\\/]+$([regex]::Escape($name))\b" }).Count -eq 0) 'nor is this PC''s user name in a path'
}

Invoke-Case 'CL2: missing folders and a broken settings file still give a zip' {
    $game = New-FakeGame 'CL2'
    $zip = Get-CollectedZip $game (Join-Path $FakeRoot 'no such folder') 'missing'
    Check ([string]$zip['collect-logs.txt'] -match 'missing: .*Player\.log' -and [string]$zip['collect-logs.txt'] -match 'the game has not run with sotf-dlssg yet') 'what is missing is named'
    $dir = Join-Path $FakeRoot 'endnight\broken'
    Write-Text (Join-Path $dir 'SonsGameSettings.cfg') 'Secret not JSON'
    $zip = Get-CollectedZip $game $dir 'broken'
    Check ([string]$zip['collect-logs.txt'] -match 'FAILED: graphics settings:') 'a section that fails is named'
    Check (@($zip.Keys | Where-Object { [string]$zip[$_] -match 'Secret' }).Count -eq 0) 'without quoting the file'
}

# A tester started files\sotf-dlssg\collect-logs.bat of the unpacked package, which
# passes that folder as the game's: the zip came without the mod's log.
Invoke-Case 'CL4: started from the unpacked package it still finds the game' {
    $s = New-FakeSteam 'collect'
    Write-Text (Join-Path $s.Game 'sotf-dlssg\logs\bridge.log') "from the real game folder`r`n"
    $unpacked = Join-Path $FakeRoot 'unpacked\files'
    Write-Text (Join-Path $unpacked 'sotf-dlssg\sotf-dlssg.ini') "[general]`r`n"
    $none = Join-Path $FakeRoot 'no such folder'
    $zip = Get-CollectedZip $unpacked $none 'package' @('-SteamPath', $s.Steam)
    Check ([string]$zip['sotf-dlssg/logs/bridge.log'] -match 'from the real game folder') 'the log of the game that Steam knows is in the zip'
    Check ([string]$zip['collect-logs.txt'] -match 'has no SonsOfTheForest\.exe' -and [string]$zip['collect-logs.txt'] -match 'found through Steam') 'and the zip says so'
    $zip = Get-CollectedZip $unpacked $none 'no-steam' @('-SteamPath', $none)
    Check ([string]$zip['collect-logs.txt'] -match "was not found in Steam's libraries") 'without the game in Steam it still writes a zip, with the reason'
}

Invoke-Case 'CL3: collect-sysinfo.ps1 changes nothing and keeps no raw dxdiag file (static)' {
    $path = Join-Path $tools 'collect-sysinfo.ps1'
    $tokens = $null
    $errors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($path, [ref]$tokens, [ref]$errors)
    Check (@($errors).Count -eq 0) 'it parses'
    $commands = @($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] }, $true) | ForEach-Object { $_.GetCommandName() } | Where-Object { $_ })
    $bad = @($commands | Where-Object { $_ -match '^(Set|New|Remove|Rename|Clear|Stop|Restart|Add)-' -and $_ -ne 'New-Object' -or $_ -match '^(reg|bcdedit|sc)(\.exe)?$' } | Sort-Object -Unique)
    Check ($bad.Count -eq 0) "no command that changes the system ($($bad -join ', '))"
    $text = [IO.File]::ReadAllText($path)
    Check ($text -match '\$line = Protect-Text \$line' -and ([regex]::Matches($text, '\[IO\.File\]::Delete\(\$dx\)')).Count -eq 2) 'every line is stripped of personal data, and dxdiag''s file is deleted'
}

# ---------------------------------------------------------------------------
Write-Host ''
if ($script:failed -gt 0) {
    Write-Host "test-dev-scripts: FAILED, $($script:failed) of $($script:passed + $script:failed) checks"
    foreach ($n in $script:failedNames) { Write-Host "  $n" }
    Write-Host "  the fake folders are kept in $FakeRoot"
    exit 1
}
if ($Keep) {
    Write-Host "test-dev-scripts: fake folders kept in $FakeRoot (-Keep)"
} else {
    # TEMP points inside the folder; move it out before deleting.
    $env:TEMP = Split-Path -Parent $FakeRoot
    $env:TMP = $env:TEMP
    if (-not (Remove-FakeRoot)) { exit 1 }
}
Write-Host "test-dev-scripts: OK, $($script:passed) checks passed"
exit 0
