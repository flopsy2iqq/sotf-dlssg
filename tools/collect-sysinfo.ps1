<#
.SYNOPSIS
  Writes what sotf-dlssg needs to know about a PC into one text report.

.DESCRIPTION
  Read-only, no administrator rights, and nothing is sent anywhere. The report
  holds the computer model, Windows version, CPU, every GPU with its driver,
  the state of hardware-accelerated GPU scheduling per GPU, the monitors, the
  power source, nvidia-smi's output, and Windows' graphics preference for the
  game. It leaves out the computer's and the user's name (Protect-Text).
  collect-logs.ps1 runs it; dxdiag, which it reads, takes up to a minute.

.PARAMETER OutFile
  Default: sotf-dlssg-system.txt in the current folder.

.EXAMPLE
  powershell -NoProfile -ExecutionPolicy Bypass -File collect-sysinfo.ps1
#>
param([string]$OutFile = 'sotf-dlssg-system.txt')

$ErrorActionPreference = 'Continue'
. (Join-Path $PSScriptRoot 'dev-common.ps1')
$OutFile = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutFile)
$report = New-Object System.Collections.Generic.List[string]
function Add([string]$line) { $line = Protect-Text $line; $report.Add($line); Write-Host $line }
function Section([string]$name) { Add ''; Add "=== $name" }

Add "sotf-dlssg system report, $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')"

Section 'Computer'
$cs = Get-CimInstance Win32_ComputerSystem
$product = Get-CimInstance Win32_ComputerSystemProduct
$bios = Get-CimInstance Win32_BIOS
Add "manufacturer: $($cs.Manufacturer)"
Add "model: $($cs.Model)  (product: $($product.Name))"
Add "BIOS: $($bios.SMBIOSBIOSVersion), $($bios.ReleaseDate)"
Add "RAM: $([math]::Round($cs.TotalPhysicalMemory / 1GB, 1)) GB"

Section 'Windows'
$os = Get-CimInstance Win32_OperatingSystem
$cv = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
Add "$($os.Caption) $($cv.DisplayVersion), build $($os.BuildNumber).$($cv.UBR)"

Section 'CPU'
Get-CimInstance Win32_Processor | ForEach-Object { Add "$($_.Name.Trim())" }

Section 'Power'
$bat = Get-CimInstance Win32_Battery
if ($bat) {
    $status = @{ 1 = 'on battery'; 2 = 'on AC power'; 3 = 'fully charged'; 6 = 'charging' }[[int]$bat.BatteryStatus]
    Add "battery: $($bat.EstimatedChargeRemaining)%, status $($bat.BatteryStatus) ($status)"
} else {
    Add 'no battery (desktop)'
}

Section 'GPUs (WMI)'
Get-CimInstance Win32_VideoController | ForEach-Object {
    $ids = if ($_.PNPDeviceID -match 'VEN_([0-9A-F]{4})&DEV_([0-9A-F]{4})') { "vendor 0x$($Matches[1]) device 0x$($Matches[2])" } else { $_.PNPDeviceID }
    Add "$($_.Name): driver $($_.DriverVersion) ($($_.DriverDate)), $ids, mode $($_.CurrentHorizontalResolution)x$($_.CurrentVerticalResolution) @ $($_.CurrentRefreshRate) Hz"
}

Section 'Hardware-accelerated GPU scheduling (registry)'
Add 'The registry value HwSchMode can be absent while HAGS is on (seen on hybrid laptops). The state of each GPU'
Add 'is its "Hardware Scheduling" line in the section "DirectX diagnostic (display devices)" below.'
try {
    $hw = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers' -Name HwSchMode -ErrorAction Stop).HwSchMode
    Add "HwSchMode = $hw (2 = on, 1 = off)"
} catch {
    Add 'HwSchMode not set (not a verdict: see "Hardware Scheduling" per GPU below)'
}

Section 'nvidia-smi'
$smi = Join-Path $env:SystemRoot 'System32\nvidia-smi.exe'
if (Test-Path $smi) {
    & $smi --query-gpu=name,driver_version,vbios_version,pci.device_id,memory.total,power.default_limit,power.max_limit --format=csv 2>&1 | ForEach-Object { Add "$_" }
} else {
    Add 'nvidia-smi not found'
}

Section 'DirectX diagnostic (display devices)'
# dxdiag's own file also holds the computer's name, so only the lines below are
# taken from it, and it is deleted.
$dx = "$OutFile.dxdiag"
if (Test-Path -LiteralPath $dx) { [IO.File]::Delete($dx) }
Write-Host '(running dxdiag, this takes up to a minute)'
Start-Process -FilePath (Join-Path $env:SystemRoot 'System32\dxdiag.exe') -ArgumentList "/t `"$dx`"" -Wait -WindowStyle Hidden
for ($i = 0; $i -lt 60 -and -not (Test-Path -LiteralPath $dx); $i++) { Start-Sleep -Seconds 1 }
if (Test-Path -LiteralPath $dx) {
    $keys = 'Card name', 'Manufacturer', 'Chip type', 'Dedicated Memory', 'Current Mode', 'Native Mode', 'Monitor Name',
            'Monitor Model', 'Output Type', 'Monitor Capabilities', 'Advanced Color', 'Hybrid Graphics GPU', 'Driver Version',
            'Driver Model', 'Hardware Scheduling', 'Graphics Preemption', 'Miracast', 'MPO Caps', 'Detachable'
    $inDisplay = $false
    foreach ($line in Get-Content -LiteralPath $dx) {
        if ($line -match '^\s*-+\s*$') { continue }
        if ($line -match '^(Display Devices|Render Devices)') { $inDisplay = $true; Add "--- $($line.Trim())"; continue }
        if ($line -match '^(Sound Devices|Video Capture Devices|DirectInput Devices|System Devices)') { $inDisplay = $false; continue }
        if (-not $inDisplay) { continue }
        foreach ($k in $keys) {
            if ($line -match "^\s*$([regex]::Escape($k)):\s*(.*)$") { Add ("  {0}: {1}" -f $k, $Matches[1].Trim()); break }
        }
    }
    [IO.File]::Delete($dx)
} else {
    Add 'dxdiag did not produce a report'
}

Section 'Graphics preference for the game (Windows settings, 2 = high performance)'
$prefs = Get-ItemProperty 'HKCU:\Software\Microsoft\DirectX\UserGpuPreferences' -ErrorAction SilentlyContinue
$found = @()
if ($prefs) {
    $found = @($prefs.PSObject.Properties | Where-Object { $_.Name -like "*\$($script:SfgGameExe)" } | ForEach-Object { "$($_.Value)" })
    $global = $prefs.PSObject.Properties['DirectXUserGlobalSettings']
    if ($global) { Add "all programs: $($global.Value)" }
}
if ($found.Count -gt 0) { foreach ($v in $found) { Add "$($script:SfgGameExe): $v" } } else { Add "$($script:SfgGameExe): none set" }

[IO.File]::WriteAllLines($OutFile, [string[]]$report.ToArray(), (New-Object System.Text.UTF8Encoding($false)))
Write-Host ''
Write-Host "Report written to $OutFile"
