<#
.SYNOPSIS
    zardOS wizard: turns a clean, installed Windows 11 into zardOS, without building an ISO.
.DESCRIPTION
    Applies the same changes as Build-ZardOS.ps1, but to the running system:
    restore point, Appx/capability/binary purge, services and scheduled tasks, registry tweaks
    (machine, current user and the default profile for future users), no automatic repair, then
    Setup-ZardOS.ps1 for the Rust apps, redirects and file associations.
    Run it from an elevated PowerShell inside the repository (or the extracted release zip).
.EXAMPLE
    Set-ExecutionPolicy -Scope Process Bypass; .\Install-ZardOS.ps1
.EXAMPLE
    .\Install-ZardOS.ps1 -Unattended -NoApps
#>
[CmdletBinding()]
param(
    [switch] $Unattended,   # take the defaults without asking
    [switch] $DisableVBS,   # turn off VBS/Memory Integrity (faster, less protection)
    [switch] $NoApps,       # skip the Rust apps, redirects and associations
    [switch] $KeepRecovery  # keep WinRE and automatic repair
)
$ErrorActionPreference = 'Continue'
$Root      = $PSScriptRoot
$ConfigDir = Join-Path $Root 'config'
$Payload   = "$env:WINDIR\Setup\Scripts"   # same place as the ISO, so zardOS-Update works unchanged

function Say([string]$m)  { Write-Host "[zardOS] $m" -ForegroundColor Cyan }
function Ask([string]$q, [bool]$default) {
    if ($Unattended) { return $default }
    $hint = if ($default) { 'Y/n' } else { 'y/N' }
    $a = Read-Host "$q [$hint]"
    if ([string]::IsNullOrWhiteSpace($a)) { return $default }
    return $a -match '^(y|s)'
}

# --- Checks -------------------------------------------------------------------
$id = [Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
if (-not $id.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    throw 'Run this from an elevated PowerShell (Run as administrator).'
}
# Windows 10 no longer gets security updates from Microsoft, so zardOS supports Windows 11 only.
$build = [int](Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion').CurrentBuildNumber
if ($build -lt 22000) { throw "Windows 11 is required (this is build $build)." }
foreach ($f in 'tweaks.reg', 'performance.reg', 'appx-remove.txt', 'services-disable.txt') {
    if (-not (Test-Path (Join-Path $ConfigDir $f))) { throw "Missing config\${f}: run this from the zardOS folder." }
}

Write-Host ''
Write-Host '  zardOS wizard' -ForegroundColor Yellow
Write-Host "  Windows 11 build $build. A restore point is created first, so this can be undone."
Write-Host ''
$doApps     = (-not $NoApps) -and (Ask 'Install the Rust apps and redirect notepad/calc/taskmgr to them?' $true)
$doVBS      = $DisableVBS -or (Ask 'Turn off VBS / Memory Integrity (+5-15% CPU, less protection)?' $false)
$doRecovery = (-not $KeepRecovery) -and (Ask 'Turn off WinRE and automatic repair loops?' $true)
if (-not (Ask 'Apply zardOS now?' $true)) { Say 'Nothing changed.'; return }

$Log = "$env:ProgramData\zardOS\install.log"
New-Item -ItemType Directory -Force (Split-Path $Log) | Out-Null
Start-Transcript -Path $Log -Append | Out-Null

# --- 1. Restore point ------------------------------------------------------------
Say 'Creating a restore point'
Enable-ComputerRestore -Drive "$env:SystemDrive\" -ErrorAction SilentlyContinue
# Windows allows one restore point per 24 h by default; 0 lifts that for this one.
New-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\SystemRestore' -Name SystemRestorePointCreationFrequency -Value 0 -PropertyType DWord -Force | Out-Null
try { Checkpoint-Computer -Description 'Before zardOS' -RestorePointType MODIFY_SETTINGS -ErrorAction Stop }
catch { Write-Warning "No restore point: $_"; if (-not (Ask 'Continue without a restore point?' $false)) { Stop-Transcript | Out-Null; return } }

# --- 2. Payload (same layout as the ISO) -------------------------------------
Say "Copying zardOS scripts to $Payload"
New-Item -ItemType Directory -Force $Payload | Out-Null
Copy-Item "$Root\postinstall\*" $Payload -Recurse -Force
Copy-Item "$Root\shim\dist\zardos-shim.exe" $Payload -Force
Copy-Item "$ConfigDir\rust-apps.json", "$ConfigDir\appx-remove.txt", "$ConfigDir\system-binaries-remove.txt", "$ConfigDir\services-disable.txt" $Payload -Force
$wpDir = "$env:WINDIR\Web\Wallpaper\zardOS"   # Setup-ZardOS sets it only if the image is there
New-Item -ItemType Directory -Force $wpDir | Out-Null
Copy-Item "$Root\assets\wallpaper\zardos.jpg" $wpDir -Force

# --- 3. Purge: Appx, system binaries, services ---------------------------------
Say 'Removing Appx packages, Edge, OneDrive and disabling services'
Import-Module "$Root\postinstall\ZardOS.Purge.psm1" -Force
Invoke-ZardPurge -Root "$env:SystemDrive\" -ConfigDir $ConfigDir -Online

# Edge is gone, but its shortcuts stay behind as blank icons.
Get-ChildItem "$env:PUBLIC\Desktop", "$env:USERPROFILE\Desktop", "$env:ProgramData\Microsoft\Windows\Start Menu\Programs",
    "$env:APPDATA\Microsoft\Windows\Start Menu\Programs", "$env:APPDATA\Microsoft\Internet Explorer\Quick Launch" `
    -Filter 'Microsoft Edge*.lnk' -Recurse -ErrorAction SilentlyContinue | Remove-Item -Force -ErrorAction SilentlyContinue

Say 'Removing capabilities'
$caps = Get-Content (Join-Path $ConfigDir 'capabilities-remove.txt') | Where-Object { $_ -and $_ -notmatch '^\s*#' } | ForEach-Object { $_.Trim() }
Get-WindowsCapability -Online | Where-Object State -eq 'Installed' | ForEach-Object {
    $c = $_
    if ($caps | Where-Object { $c.Name -like "$_*" }) {
        Write-Host "  - $($c.Name)"
        Remove-WindowsCapability -Online -Name $c.Name -ErrorAction SilentlyContinue | Out-Null
    }
}

Say 'Disabling telemetry scheduled tasks'
foreach ($t in Get-Content (Join-Path $ConfigDir 'tasks-disable.txt') | Where-Object { $_ -and $_ -notmatch '^\s*#' }) {
    Get-ScheduledTask -TaskPath "\$($t.Trim())\*" -ErrorAction SilentlyContinue | Disable-ScheduledTask -ErrorAction SilentlyContinue | Out-Null
}

# --- 4. Registry --------------------------------------------------------------
# The .reg files target hives the build loads under HKLM\z*. Online they map to the live
# machine hives, the current user, and the default profile (future users), loaded as zNTUSER.
Say 'Applying registry tweaks'
$regs = @('tweaks.reg', 'performance.reg') + @(if ($doVBS) { 'performance-vbs-off.reg' })
$tmp  = Join-Path $env:TEMP 'zardos-reg'
New-Item -ItemType Directory -Force $tmp | Out-Null
reg load HKLM\zNTUSER "$env:SystemDrive\Users\Default\NTUSER.DAT" | Out-Null
try {
    foreach ($r in $regs) {
        $text = Get-Content (Join-Path $ConfigDir $r) -Raw -Encoding UTF8
        $machine = $text -replace '\\zSOFTWARE\\', '\SOFTWARE\' -replace '\\zSYSTEM\\', '\SYSTEM\' `
                         -replace 'HKEY_LOCAL_MACHINE\\zDEFAULT\\', 'HKEY_USERS\.DEFAULT\'
        $user = $machine -replace 'HKEY_LOCAL_MACHINE\\zNTUSER\\', 'HKEY_CURRENT_USER\'
        foreach ($pair in @(@("$r.default", $machine), @("$r.user", $user))) {
            $f = Join-Path $tmp $pair[0]
            Set-Content $f $pair[1] -Encoding Unicode   # reg.exe reads UTF-16 reliably
            $out = cmd /c "reg import `"$f`" 2>&1"
            if ($LASTEXITCODE -ne 0) { Write-Warning "reg import $($pair[0]): $out" }
        }
    }
    Remove-ItemProperty 'HKLM:\zNTUSER\Software\Microsoft\Windows\CurrentVersion\Run' -Name OneDriveSetup -ErrorAction SilentlyContinue
} finally {
    [GC]::Collect(); Start-Sleep 2
    reg unload HKLM\zNTUSER | Out-Null
    Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
}

# --- 5. Recovery and the update shortcut (what SetupComplete.cmd does after an ISO install) ---
if ($doRecovery) {
    Say 'Turning off WinRE and automatic repair'
    reagentc /disable | Out-Null
    Remove-Item "$env:WINDIR\System32\Recovery\Winre.wim" -Force -ErrorAction SilentlyContinue
    bcdedit /set '{default}' recoveryenabled No | Out-Null
    bcdedit /set '{default}' bootstatuspolicy IgnoreAllFailures | Out-Null
}
$lnk = "$env:PUBLIC\Desktop\zardOS-Update.cmd"
if (-not (Test-Path $lnk)) { cmd /c "mklink `"$lnk`" `"$Payload\zardOS-Update.cmd`"" | Out-Null }

# --- 6. Apps, redirects, associations, power plan, wallpaper ---------------------
if ($doApps) {
    Say 'Installing the Rust apps (this takes a while)'
    & "$Payload\Setup-ZardOS.ps1"
} else {
    & "$Payload\Set-PowerPlan.ps1"
}

Stop-Transcript | Out-Null
Say "Done. Log: $Log"
Say 'Restart Windows to finish (services and some tweaks apply at the next boot).'
