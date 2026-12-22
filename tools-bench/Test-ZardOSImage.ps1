<#
.SYNOPSIS
    Verificación offline de una ISO zardOS frente a la ISO original (sin arrancar Windows).
.DESCRIPTION
    Monta en solo lectura el install.wim/esd de ambas ISOs y compara tamaño, Appx, capabilities,
    binarios borrados, servicios, WinRE, BitLocker y payload. Escribe un JSON y termina con
    exit 1 si algo que debía eliminarse o configurarse no lo está.
.EXAMPLE
    .\Test-ZardOSImage.ps1 -Iso .\out\zardOS.iso -SourceIso C:\iso\win11.iso -Report .\results\image-report.json
#>
param(
    [Parameter(Mandatory)] [string] $Iso,
    [Parameter(Mandatory)] [string] $SourceIso,
    [string] $Edition = 'Windows 11 Pro',
    [string] $Report  = 'image-report.json',
    [string] $MountBase = "$env:TEMP\zardos-test"
)
$ErrorActionPreference = 'Stop'
$Root = Resolve-Path "$PSScriptRoot\.."
$Cfg  = Join-Path $Root 'config'
Import-Module "$Root\postinstall\ZardOS.Purge.psm1" -Force
# Resolve and create the report folder before the long WIM inspection, so a bad path fails in seconds.
$Report = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Report)
# A drive root (D:\report.json -> D:\) already exists and New-Item rejects it.
$reportDir = Split-Path -Parent $Report
if (-not (Test-Path -LiteralPath $reportDir)) { New-Item -ItemType Directory -Force $reportDir | Out-Null }

function Inspect([string]$isoPath, [string]$tag, [switch]$Deep) {
    $isoPath = (Resolve-Path $isoPath).Path
    $vol = Mount-DiskImage -ImagePath $isoPath -PassThru | Get-Volume
    $m = Join-Path $MountBase $tag
    try {
        $d = "$($vol.DriveLetter):"
        $src = @("$d\sources\install.wim", "$d\sources\install.esd") | Where-Object { Test-Path $_ } | Select-Object -First 1
        $info = Get-WindowsImage -ImagePath $src | Where-Object ImageName -eq $Edition | Select-Object -First 1
        if (-not $info) { $info = Get-WindowsImage -ImagePath $src | Select-Object -First 1 }
        $detail = Get-WindowsImage -ImagePath $src -Index $info.ImageIndex

        New-Item -ItemType Directory -Force $m | Out-Null
        Mount-WindowsImage -ImagePath $src -Index $info.ImageIndex -Path $m -ReadOnly | Out-Null

        $appxNames = @(Get-AppxProvisionedPackage -Path $m | ForEach-Object DisplayName)
        $patterns  = Read-ZList "$Cfg\appx-remove.txt"
        $r = [ordered]@{
            edition        = $info.ImageName
            iso_gb         = [math]::Round((Get-Item $isoPath).Length / 1GB, 2)
            installed_gb   = [math]::Round($detail.ImageSize / 1GB, 2)
            appx_count     = $appxNames.Count
            capabilities   = @(Get-WindowsCapability -Path $m | Where-Object State -eq 'Installed').Count
            winre_present  = Test-Path "$m\Windows\System32\Recovery\Winre.wim"
            binaries_present = @(Read-ZList "$Cfg\system-binaries-remove.txt" | Where-Object { Test-Path -LiteralPath (Join-Path $m $_) })
            appx_leftover  = @($appxNames | Where-Object { $n = $_; $patterns | Where-Object { $n -like "$_*" } })
        }
        if ($Deep) {
            reg load HKLM\tzSYS "$m\Windows\System32\config\SYSTEM" | Out-Null
            try {
                $r.services_not_disabled = @(Read-ZList "$Cfg\services-disable.txt" | Where-Object {
                    $k = "HKLM:\tzSYS\ControlSet001\Services\$_"
                    (Test-Path $k) -and ((Get-ItemProperty $k).Start -ne 4) })
                $r.prevent_device_encryption = (Get-ItemProperty 'HKLM:\tzSYS\ControlSet001\Control\BitLocker' -ErrorAction SilentlyContinue).PreventDeviceEncryption
            } finally { [GC]::Collect(); Start-Sleep 2; reg unload HKLM\tzSYS | Out-Null }
            $r.payload_present = (Test-Path "$m\Windows\Setup\Scripts\Setup-ZardOS.ps1") -and
                                 (Test-Path "$m\Windows\Setup\Scripts\SetupComplete.cmd") -and
                                 (Test-Path "$m\Windows\Setup\Scripts\zardos-shim.exe")
            $r.autounattend_present = Test-Path "$d\autounattend.xml"
        }
        $r
    } finally {
        if (Test-Path "$m\Windows") { Dismount-WindowsImage -Path $m -Discard | Out-Null }
        Dismount-DiskImage -ImagePath $isoPath | Out-Null
    }
}

$res = [ordered]@{
    date     = (Get-Date).ToString('s')
    original = Inspect $SourceIso 'stock'
    zardos   = Inspect $Iso 'zardos' -Deep
}
$res | ConvertTo-Json -Depth 5 | Tee-Object -FilePath $Report

$z = $res.zardos; $o = $res.original
$fail = @()
if ($z.binaries_present.Count)      { $fail += "Binarios no eliminados: $($z.binaries_present -join ', ')" }
if ($z.appx_leftover.Count)         { $fail += "Appx no eliminadas: $($z.appx_leftover -join ', ')" }
if ($z.services_not_disabled.Count) { $fail += "Servicios no deshabilitados: $($z.services_not_disabled -join ', ')" }
if (-not $z.winre_present)          { $fail += 'Winre.wim missing: Windows 11 Setup fails with 0x80070003 without it' }
if ($z.prevent_device_encryption -ne 1) { $fail += 'PreventDeviceEncryption no aplicado' }
if (-not $z.payload_present)        { $fail += 'Falta payload de post-instalación (Setup-ZardOS/SetupComplete/zardos-shim)' }
if (-not $z.autounattend_present)   { $fail += 'Falta autounattend.xml en la raíz de la ISO' }
if ($z.installed_gb -ge $o.installed_gb) { $fail += "La imagen no es más pequeña ($($z.installed_gb) GB vs $($o.installed_gb) GB)" }

Write-Host ''
Write-Host ("Instalada: {0} GB -> {1} GB | Appx: {2} -> {3} | Capabilities: {4} -> {5} | ISO: {6} GB -> {7} GB" -f `
    $o.installed_gb, $z.installed_gb, $o.appx_count, $z.appx_count, $o.capabilities, $z.capabilities, $o.iso_gb, $z.iso_gb)
if ($fail) { $fail | ForEach-Object { Write-Host "FALLO: $_" -ForegroundColor Red }; exit 1 }
Write-Host 'OK: la imagen cumple todas las comprobaciones offline.' -ForegroundColor Green
