<#
.SYNOPSIS
    Construye una ISO mínima de Windows 11 (zardOS) a partir de una ISO oficial.

.DESCRIPTION
    1. Monta la ISO oficial y copia su contenido.
    2. Exporta solo la edición elegida de install.wim/esd.
    3. Monta la imagen offline y elimina: Appx bloat, capabilities, Edge, OneDrive,
       tareas de telemetría; deshabilita servicios; aplica tweaks de registro
       (sin BitLocker automático, sin telemetría, sin Copilot/Recall, sin cuenta MS...).
    4. Parchea boot.wim para saltar requisitos TPM/SecureBoot/RAM (opcional).
    5. Inyecta autounattend.xml + scripts de post-instalación (apps en Rust).
    6. Genera la ISO con oscdimg (Windows ADK).

    Requiere: Windows 10/11, PowerShell 5.1+ como Administrador, Windows ADK
    (Deployment Tools) para oscdimg.exe.

.EXAMPLE
    .\Build-ZardOS.ps1 -SourceIso D:\Win11_24H2_Spanish_x64.iso -Edition "Windows 11 Pro"
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)] [string] $SourceIso,
    [string] $Edition     = 'Windows 11 Pro',
    [string] $WorkDir     = "$env:SystemDrive\zardos-work",
    [string] $OutputIso   = "$PSScriptRoot\..\out\zardOS.iso",
    [switch] $KeepEdge,
    [switch] $NoBypassRequirements,
    [switch] $DisableVBS,
    [ValidateSet('max','fast','recovery')] [string] $Compression = 'max'
)

$ErrorActionPreference = 'Stop'
$Root      = Resolve-Path "$PSScriptRoot\.."
$ConfigDir = Join-Path $Root 'config'
$IsoDir    = Join-Path $WorkDir 'iso'
$MountDir  = Join-Path $WorkDir 'mount'

function Log($m) { Write-Host "[zardOS] $m" -ForegroundColor Cyan }
function Read-List($file) {
    Get-Content (Join-Path $ConfigDir $file) |
        ForEach-Object { ($_ -split '#')[0].Trim() } |
        Where-Object { $_ }
}

# --- 0. Comprobaciones ------------------------------------------------------
if (-not ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole('Administrators')) {
    throw 'Ejecuta como Administrador.'
}
$oscdimg = @(
    "${env:ProgramFiles(x86)}\Windows Kits\10\Assessment and Deployment Kit\Deployment Tools\amd64\Oscdimg\oscdimg.exe",
    (Join-Path $Root 'tools\oscdimg.exe')
) | Where-Object { Test-Path $_ } | Select-Object -First 1
if (-not $oscdimg) { throw 'No se encontró oscdimg.exe. Instala Windows ADK (Deployment Tools) o colócalo en tools\.' }

# --- 1. Copiar ISO ----------------------------------------------------------
Log "Preparando $WorkDir"
if (Test-Path $WorkDir) { Remove-Item $WorkDir -Recurse -Force }
New-Item -ItemType Directory -Path $IsoDir, $MountDir | Out-Null

$img = Mount-DiskImage -ImagePath (Resolve-Path $SourceIso) -PassThru
try {
    $drive = ($img | Get-Volume).DriveLetter + ':'
    Log "Copiando contenido de $drive"
    robocopy "$drive\" $IsoDir /E /NFL /NDL /NJH /NJS | Out-Null
} finally { Dismount-DiskImage -ImagePath (Resolve-Path $SourceIso) | Out-Null }
Get-ChildItem $IsoDir -Recurse | ForEach-Object { $_.Attributes = $_.Attributes -band -bnot [IO.FileAttributes]::ReadOnly }

# --- 2. Exportar solo la edición elegida ------------------------------------
$src = @("$IsoDir\sources\install.wim", "$IsoDir\sources\install.esd") | Where-Object { Test-Path $_ } | Select-Object -First 1
$index = (Get-WindowsImage -ImagePath $src | Where-Object ImageName -eq $Edition).ImageIndex
if (-not $index) {
    Get-WindowsImage -ImagePath $src | Format-Table ImageIndex, ImageName
    throw "Edición '$Edition' no encontrada."
}
$wim = "$WorkDir\install.wim"
Log "Exportando '$Edition' (index $index)"
Export-WindowsImage -SourceImagePath $src -SourceIndex $index -DestinationImagePath $wim -CompressionType max | Out-Null
Remove-Item $src -Force

# --- 3. Montar y limpiar ----------------------------------------------------
Log 'Montando install.wim'
Mount-WindowsImage -ImagePath $wim -Index 1 -Path $MountDir | Out-Null
try {
    # 3a. Appx
    $patterns = Read-List 'appx-remove.txt'
    Get-AppxProvisionedPackage -Path $MountDir | ForEach-Object {
        $pkg = $_
        if ($patterns | Where-Object { $pkg.DisplayName -like "$_*" }) {
            Log "  - Appx $($pkg.DisplayName)"
            Remove-AppxProvisionedPackage -Path $MountDir -PackageName $pkg.PackageName | Out-Null
        }
    }

    # 3b. Capabilities
    $caps = Read-List 'capabilities-remove.txt'
    Get-WindowsCapability -Path $MountDir | Where-Object State -eq 'Installed' | ForEach-Object {
        $c = $_
        if ($caps | Where-Object { $c.Name -like "$_*" }) {
            Log "  - Capability $($c.Name)"
            try { Remove-WindowsCapability -Path $MountDir -Name $c.Name | Out-Null } catch { Write-Warning $_ }
        }
    }

    # 3c. Edge + OneDrive (archivos)
    function Remove-Owned($path) {
        if (Test-Path $path) {
            & takeown /f $path /r /d y | Out-Null
            & icacls $path /grant "*S-1-5-32-544:F" /t /c /q | Out-Null
            Remove-Item $path -Recurse -Force -ErrorAction SilentlyContinue
            Log "  - $path"
        }
    }
    if (-not $KeepEdge) {
        Remove-Owned "$MountDir\Program Files (x86)\Microsoft\Edge"
        Remove-Owned "$MountDir\Program Files (x86)\Microsoft\EdgeUpdate"
        Remove-Owned "$MountDir\Program Files (x86)\Microsoft\EdgeCore"
        # WebView2 se conserva: muchas apps lo necesitan.
    }
    Remove-Owned "$MountDir\Windows\System32\OneDriveSetup.exe"
    Remove-Owned "$MountDir\Windows\SysWOW64\OneDriveSetup.exe"

    # 3d. Tareas programadas
    foreach ($t in Read-List 'tasks-disable.txt') {
        Remove-Owned (Join-Path "$MountDir\Windows\System32\Tasks" $t)
    }

    # 3e. Registro offline
    Log 'Aplicando tweaks de registro'
    reg load HKLM\zSOFTWARE "$MountDir\Windows\System32\config\SOFTWARE" | Out-Null
    reg load HKLM\zSYSTEM   "$MountDir\Windows\System32\config\SYSTEM"   | Out-Null
    reg load HKLM\zNTUSER   "$MountDir\Users\Default\ntuser.dat"         | Out-Null
    reg load HKLM\zDEFAULT  "$MountDir\Windows\System32\config\default"  | Out-Null
    try {
        foreach ($svc in Read-List 'services-disable.txt') {
            $k = "HKLM:\zSYSTEM\ControlSet001\Services\$svc"
            if (Test-Path $k) { Set-ItemProperty $k -Name Start -Value 4 -Type DWord; Log "  - servicio $svc" }
        }
        $regs = @('tweaks.reg', 'performance.reg')
        if ($DisableVBS) { $regs += 'performance-vbs-off.reg' }
        foreach ($r in $regs) {
            & reg import (Join-Path $ConfigDir $r) 2>$null
            if ($LASTEXITCODE -ne 0) { Write-Warning "reg import devolvió error en $r" }
        }
        # Quitar la entrada de OneDrive del perfil por defecto
        Remove-ItemProperty 'HKLM:\zNTUSER\Software\Microsoft\Windows\CurrentVersion\Run' -Name OneDriveSetup -ErrorAction SilentlyContinue
    } finally {
        [GC]::Collect(); Start-Sleep 2
        'zSOFTWARE','zSYSTEM','zNTUSER','zDEFAULT' | ForEach-Object { reg unload "HKLM\$_" | Out-Null }
    }

    # 3f. Payload de post-instalación
    Log 'Copiando payload zardOS'
    $payload = "$MountDir\Windows\Setup\Scripts"
    New-Item -ItemType Directory -Force $payload | Out-Null
    Copy-Item "$Root\postinstall\*" $payload -Recurse -Force
    Copy-Item "$ConfigDir\rust-apps.json", "$ConfigDir\appx-remove.txt" $payload -Force

    Log 'Limpiando componentes (ResetBase)'
    & dism /Image:$MountDir /Cleanup-Image /StartComponentCleanup /ResetBase | Out-Null
}
catch {
    Dismount-WindowsImage -Path $MountDir -Discard | Out-Null
    throw
}
Log 'Desmontando y guardando install.wim'
Dismount-WindowsImage -Path $MountDir -Save | Out-Null

Log "Recomprimiendo ($Compression)"
$final = "$IsoDir\sources\install.wim"
Export-WindowsImage -SourceImagePath $wim -SourceIndex 1 -DestinationImagePath $final -CompressionType $Compression | Out-Null
Remove-Item $wim -Force

# --- 4. boot.wim: saltar requisitos ----------------------------------------
if (-not $NoBypassRequirements) {
    Log 'Parcheando boot.wim (TPM/SecureBoot/RAM/CPU)'
    Mount-WindowsImage -ImagePath "$IsoDir\sources\boot.wim" -Index 2 -Path $MountDir | Out-Null
    reg load HKLM\zBOOT "$MountDir\Windows\System32\config\SYSTEM" | Out-Null
    try {
        $k = 'HKLM:\zBOOT\Setup\LabConfig'
        New-Item $k -Force | Out-Null
        'BypassTPMCheck','BypassSecureBootCheck','BypassRAMCheck','BypassCPUCheck','BypassStorageCheck' |
            ForEach-Object { Set-ItemProperty $k -Name $_ -Value 1 -Type DWord }
    } finally { [GC]::Collect(); Start-Sleep 2; reg unload HKLM\zBOOT | Out-Null }
    Dismount-WindowsImage -Path $MountDir -Save | Out-Null
}

# --- 5. Unattend ------------------------------------------------------------
Copy-Item "$Root\autounattend\autounattend.xml" "$IsoDir\autounattend.xml" -Force

# --- 6. ISO -----------------------------------------------------------------
New-Item -ItemType Directory -Force (Split-Path $OutputIso) | Out-Null
Log "Generando $OutputIso"
& $oscdimg -m -o -u2 -udfver102 `
    "-bootdata:2#p0,e,b$IsoDir\boot\etfsboot.com#pEF,e,b$IsoDir\efi\microsoft\boot\efisys.bin" `
    $IsoDir $OutputIso
if ($LASTEXITCODE -ne 0) { throw 'oscdimg falló.' }

Remove-Item $WorkDir -Recurse -Force
Log "Listo: $OutputIso"
