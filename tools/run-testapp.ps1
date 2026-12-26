<#
.SYNOPSIS
  Runs the test app's scenarios against the built bridge and checks its log.

.DESCRIPTION
  testapp.exe (tools\testapp) stands in for the game: a Unity window and swap
  chain, a fake GameAssembly.dll and a fake NGX module. Needs an NVIDIA GPU,
  so CI does not run it. Prints PASS or FAIL per scenario; the exit code is
  the number of failures. Logs: build\testapp-logs\<scenario>.log.

  Without -SpoofDir, DLSS-G runs only on RTX 40 and newer; the scenarios that
  need it are skipped elsewhere. DLSS-G generates nothing for a window without
  the focus, so those scenarios show a window in front for a few seconds.

.PARAMETER SpoofDir
  A folder with version.dll and dlssg_sm86.ini of dlssg_for_sm86, for RTX 20
  and 30 (tools\fetch-deps.ps1 -Only Spoof). Copied next to the test app for
  the run and removed after it.

.PARAMETER Only
  Run only these scenarios.
#>
param(
    [string]$SpoofDir = '',
    [string[]]$Only = @(),
    [string]$Config = 'Release'
)

$ErrorActionPreference = 'Stop'
$Only = @($Only | ForEach-Object { $_ -split ',' } | Where-Object { $_ })  # "powershell -File" passes one string
$root = Split-Path -Parent $PSScriptRoot
$dir = Join-Path $root "build\tools\testapp\$Config"
$exe = Join-Path $dir 'testapp.exe'
$data = Join-Path $dir 'sotf-dlssg'
$out = Join-Path $root 'build\testapp-logs'
if (-not (Test-Path -LiteralPath $exe)) { Write-Host "run-testapp: build the testapp target first ($exe)"; exit 1 }
if (Get-Process -Name SonsOfTheForest -ErrorAction SilentlyContinue) { Write-Host 'run-testapp: the game is running'; exit 1 }
New-Item -ItemType Directory -Force $out, $data, (Join-Path $root 'build\tmp') | Out-Null

# Args: the test app's. Ini: lines of [bridge]. Want / Not: patterns that the
# log must / must not contain. Fg: needs DLSS-G.
$offline = "proxy_without_fg=1`r`ntag_without_fg=1"
$scenarios = @(
    @{ Name = 'default'; Args = '--frames 700 --fps 120'; Ini = $offline
       Want = 'proxy swap chain created', 'camera: all names found', 'matched by jitter', 'first tags and constants set',
              'captures=(\d+) camera_ok=\1 tagged=\1 .*camera_by_jitter=\1', 'hudless: [1-9]\.\d% of the sampled',
              'interface: last pass ran (\d+) \(without commands 0\), events \1 .*, pictures [1-9]\d*, before DLSS \d+, other target [1-9]\d*, refused 0;'
       Not = ' ERROR ', 'camera by order' }
    @{ Name = 'resize'; Args = '--frames 300 --fps 120 --resize'; Ini = $offline
       Want = 'captures=(\d+) camera_ok=\1 tagged=\1 '; Not = ' ERROR ', 'ResizeBuffers failed' }
    @{ Name = 'exclusive'; Args = '--frames 60 --fps 120 --blt'; Ini = $offline
       Want = 'main window\).*pass-through: '; Not = 'proxy swap chain created' }
    @{ Name = 'no-camera'; Args = '--frames 200 --fps 120 --no-camera'; Ini = $offline
       Want = 'frame without DLSS-G: camera: ', 'captures=[1-9]\d* camera_ok=0 tagged=0 '; Not = ' ERROR ' }
    @{ Name = 'off'; Args = '--frames 60 --fps 120'; Ini = 'enabled=0'; Want = @('enabled=0'); Not = 'proxy swap chain created', 'hooked at GameAssembly' }
    @{ Name = 'fg-2x'; Args = '--frames 480 --fps 60 --focus'; Ini = ''; Fg = $true
       Want = 'fg: DLSS-G active', 'fg_frames=(\d+) generated=\1 '; Not = ' ERROR ' }
    @{ Name = 'fg-menu'; Args = '--frames 600 --fps 60 --focus --menu'; Ini = ''; Fg = $true
       Want = @('fg: DLSS-G active'); Not = @(' ERROR ') }
    @{ Name = 'fg-row'; Args = '--frames 600 --fps 60 --focus --page'; Ini = ''; Fg = $true
       Want = 'the Frame Generation row was added', 'first DLSS-G Present at 3X', 'fg_frames=60 generated=120 ', 'off by the user'
       Not = @(' ERROR ') }
    @{ Name = 'fg-resize'; Args = '--frames 480 --fps 60 --focus --resize'; Ini = ''; Fg = $true
       Want = @('fg_frames=(\d+) generated=\1 '); Not = ' ERROR ', 'slSetTagForFrame failed' }
)

$failed = 0
$oldTemp = $env:TEMP; $oldTmp = $env:TMP
$env:TEMP = $env:TMP = Join-Path $root 'build\tmp'
$spoof = Join-Path $data 'spoof'
try {
    if ($SpoofDir) {
        New-Item -ItemType Directory -Force $spoof | Out-Null
        Copy-Item -LiteralPath (Join-Path $SpoofDir 'version.dll'), (Join-Path $SpoofDir 'dlssg_sm86.ini') -Destination $spoof
    }
    foreach ($s in $scenarios) {
        if ($Only.Count -and $Only -notcontains $s.Name) { continue }
        [IO.File]::WriteAllText((Join-Path $data 'sotf-dlssg.ini'), "[bridge]`r`n$($s.Ini)`r`n[debug]`r`nprobe=1`r`n")
        $p = Start-Process -FilePath $exe -ArgumentList $s.Args -WorkingDirectory $dir -NoNewWindow -PassThru `
            -RedirectStandardOutput (Join-Path $out "$($s.Name).out.txt")
        $null = $p.Handle
        if (-not $p.WaitForExit(120000)) { $p.Kill(); $p.WaitForExit() }
        $log = ''
        $logFile = Join-Path $data 'logs\bridge.log'
        if (Test-Path -LiteralPath $logFile) {
            Copy-Item -LiteralPath $logFile -Destination (Join-Path $out "$($s.Name).log")
            $log = [IO.File]::ReadAllText($logFile)
        }
        if ($s.Fg -and $log -match 'DLSS-G not supported on this adapter|DLSS-G is not supported on this adapter') {
            Write-Host "SKIP $($s.Name): this GPU needs -SpoofDir"
            continue
        }
        $problems = @()
        if ($p.ExitCode -ne 0) { $problems += "exit code $($p.ExitCode)" }
        foreach ($w in $s.Want) { if ($log -notmatch $w) { $problems += "missing: $w" } }
        foreach ($n in $s.Not) { if ($log -match $n) { $problems += "unexpected: $n" } }
        if ($problems.Count) { $failed++; Write-Host "FAIL $($s.Name): $($problems -join '; ')" } else { Write-Host "PASS $($s.Name)" }
    }
} finally {
    $env:TEMP = $oldTemp; $env:TMP = $oldTmp
    if ($SpoofDir -and (Test-Path -LiteralPath $spoof)) { Remove-Item -LiteralPath $spoof -Recurse -Force }
}
exit $failed
