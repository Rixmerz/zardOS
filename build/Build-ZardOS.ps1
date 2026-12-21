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

    Requiere: Windows 11 (unico host soportado), PowerShell 5.1+ como Administrador, Windows ADK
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
    [switch] $DeleteExplorer,
    [string] $Shell,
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
if ($DeleteExplorer -and -not $Shell) {
    throw '-DeleteExplorer requiere -Shell "C:\ruta\a\shell.exe" (sin shell = pantalla negra tras el login).'
}
# Windows 11 only: Windows 10 is out of support. Build 22000 is the first Windows 11 release.
if ([Environment]::OSVersion.Version.Build -lt 22000) { throw 'zardOS se construye solo en Windows 11 (build 22000+).' }
$oscdimg = @(
    "${env:ProgramFiles(x86)}\Windows Kits\10\Assessment and Deployment Kit\Deployment Tools\amd64\Oscdimg\oscdimg.exe",
    (Join-Path $Root 'tools\oscdimg.exe')
) | Where-Object { Test-Path $_ } | Select-Object -First 1
if (-not $oscdimg) { throw 'No se encontró oscdimg.exe. Instala Windows ADK (Deployment Tools) o colócalo en tools\.' }

# --- 1. Copiar ISO ----------------------------------------------------------
Log "Preparando $WorkDir"
if (Test-Path $WorkDir) {
    # An interrupted build leaves the image mounted, or its files owned by
    # TrustedInstaller, which even SYSTEM cannot delete: discard and take ownership first.
    Get-WindowsImage -Mounted | Where-Object { $_.Path -like "$WorkDir*" } |
        ForEach-Object { Dismount-WindowsImage -Path $_.Path -Discard | Out-Null }
    dism.exe /Cleanup-Mountpoints | Out-Null
    takeown.exe /F $WorkDir /R /D Y /SKIPSL | Out-Null
    icacls.exe $WorkDir /grant '*S-1-5-32-544:F' /T /C /Q | Out-Null
    Remove-Item $WorkDir -Recurse -Force
}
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
    # 3a. Appx + binarios de sistema (misma purga que usa ZardOS-Update tras actualizar)
    Import-Module "$Root\postinstall\ZardOS.Purge.psm1" -Force
    $exclude = if ($KeepEdge) { 'Edge' } else { $null }
    Invoke-ZardPurge -Root $MountDir -ConfigDir $ConfigDir -Exclude $exclude

    # Winre.wim stays in the image: Windows 11 24H2+ Setup extracts it to build SafeOS and fails
    # with 0x80070003 without it. SetupComplete.cmd disables WinRE and deletes it after install.

    if ($DeleteExplorer) {
        Log "Shell reemplazado por: $Shell"
        Remove-ZOwned "$MountDir\Windows\explorer.exe"
        Remove-ZOwned "$MountDir\Windows\SysWOW64\explorer.exe"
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

    # 3d. Tareas programadas
    foreach ($t in Read-List 'tasks-disable.txt') {
        Remove-ZOwned (Join-Path "$MountDir\Windows\System32\Tasks" $t)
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
            # Through cmd: with ErrorActionPreference Stop, PowerShell 5.1 turns reg.exe stderr
            # into a terminating error that hides which file failed.
            $out = cmd /c "reg import `"$(Join-Path $ConfigDir $r)`" 2>&1"
            if ($LASTEXITCODE -ne 0) { throw "reg import failed in ${r}: $out" }
        }
        if ($DeleteExplorer) {
            Set-ItemProperty 'HKLM:\zSOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon' -Name Shell -Value $Shell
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
    Copy-Item "$Root\shim\dist\zardos-shim.exe" $payload -Force
    Copy-Item "$ConfigDir\rust-apps.json", "$ConfigDir\appx-remove.txt", "$ConfigDir\system-binaries-remove.txt", "$ConfigDir\services-disable.txt" $payload -Force

    # 3g. Wallpaper: the default theme reapplies img0.jpg on first logon, so a registry
    # value alone is overwritten; replace Windows' own default images instead.
    Log 'Aplicando wallpaper zardOS'
    $wp = Join-Path $Root 'assets\wallpaper\zardos.jpg'
    $wpDir = "$MountDir\Windows\Web\Wallpaper\zardOS"
    New-Item -ItemType Directory -Force $wpDir | Out-Null
    Copy-Item $wp $wpDir -Force
    $defaults = @(Get-Item "$MountDir\Windows\Web\Wallpaper\Windows\img0.jpg" -ErrorAction SilentlyContinue) +
                @(Get-ChildItem "$MountDir\Windows\Web\4K\Wallpaper\Windows" -Filter *.jpg -ErrorAction SilentlyContinue)
    foreach ($f in $defaults) {
        # Owned by TrustedInstaller in the image: SYSTEM may read but not write them.
        takeown.exe /F $f.FullName | Out-Null
        icacls.exe $f.FullName /grant '*S-1-5-32-544:F' /Q | Out-Null
        Copy-Item $wp $f.FullName -Force
    }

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
# A drive root (D:\zardOS.iso -> D:\) already exists and New-Item rejects it.
$outDir = Split-Path $OutputIso
if (-not (Test-Path -LiteralPath $outDir)) { New-Item -ItemType Directory -Force $outDir | Out-Null }
Log "Generando $OutputIso"
& $oscdimg -m -o -u2 -udfver102 `
    "-bootdata:2#p0,e,b$IsoDir\boot\etfsboot.com#pEF,e,b$IsoDir\efi\microsoft\boot\efisys.bin" `
    $IsoDir $OutputIso
if ($LASTEXITCODE -ne 0) { throw 'oscdimg falló.' }

Remove-Item $WorkDir -Recurse -Force
Log "Listo: $OutputIso"
