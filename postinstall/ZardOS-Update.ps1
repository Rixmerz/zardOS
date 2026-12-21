<#
  zardOS-Update: actualizador propio. Windows Update automático está apagado.
  1. Busca las actualizaciones aplicables con la API de Windows Update (sin instalar nada).
  2. Filtra: SOLO seguridad, acumulativos, .NET, drivers firmados y Defender. Descarta
     "feature updates", previews, apps, Edge, Copilot y similares (lista en $Block).
  3. Instala lo aceptado.
  4. Vuelve a aplicar la purga: borra los binarios/appx/servicios que la actualización restauró.
  Uso: ZardOS-Update.ps1 [-ListOnly] [-NoDrivers]
#>
param([switch]$ListOnly, [switch]$NoDrivers)
$ErrorActionPreference = 'Stop'
$Here = Split-Path -Parent $MyInvocation.MyCommand.Path
Import-Module "$Here\ZardOS.Purge.psm1" -Force

# Categorías de WU por GUID (no dependen del idioma de Windows).
$AllowCat = @(
    '0fa1201d-4330-4fa8-8ae9-b877473b6441'  # Security Updates
    'e6cf1350-c01b-414d-a61f-263d14d133b4'  # Critical Updates
    '28bc880e-0592-4cbf-8f95-c79b17911d5f'  # Update Rollups
    'e0789628-ce08-4437-be74-2495b842f43b'  # Definition Updates (Defender)
    'cd5ffd1e-e932-4e3a-bf74-18bf0b1bbd83'  # Updates
    'ebfc1fc5-71a4-4f7b-9aca-3b9a503104a0'  # Drivers
)
$BlockCat = @(
    '3689bdc8-b205-4af4-8d4a-a63924c5e9d5'  # Upgrades (feature updates)
    'b54e7d24-7add-428f-8b75-90a396fa584f'  # Feature Packs
)
$Block = 'Feature update|Preview|Edge|Copilot|Teams|OneDrive|Outlook|Upgrade|Windows 11, version'

$session  = New-Object -ComObject Microsoft.Update.Session
$searcher = $session.CreateUpdateSearcher()
$crit = "IsInstalled=0 and IsHidden=0"
if ($NoDrivers) { $crit += " and Type='Software'" }
$found = $searcher.Search($crit).Updates

$accept = New-Object -ComObject Microsoft.Update.UpdateColl
foreach ($u in $found) {
    $ids  = @($u.Categories | ForEach-Object { $_.CategoryID.ToLower() })
    $cats = ($u.Categories | ForEach-Object Name) -join ', '
    $ok = (($u.Type -eq 2) -or ($ids | Where-Object { $AllowCat -contains $_ })) -and
          -not ($ids | Where-Object { $BlockCat -contains $_ }) -and
          ($u.Title -notmatch $Block) -and -not $u.BrowseOnly
    Write-Host ("[{0}] {1}  ({2})" -f ($(if ($ok) {'OK  '} else {'SKIP'})), $u.Title, $cats)
    if ($ok) { if (-not $u.EulaAccepted) { $u.AcceptEula() }; [void]$accept.Add($u) }
    else     { $u.IsHidden = $true }   # oculto: no vuelve a ofrecerse
}
if ($ListOnly -or $accept.Count -eq 0) { return }

$dl = $session.CreateUpdateDownloader(); $dl.Updates = $accept; [void]$dl.Download()
$in = $session.CreateUpdateInstaller();  $in.Updates = $accept; $res = $in.Install()
Write-Host "Instalación: ResultCode=$($res.ResultCode) Reboot=$($res.RebootRequired)"

if ($res.RebootRequired) {
    # La purga debe correr DESPUÉS del reinicio (los archivos se reemplazan al arrancar).
    schtasks /Create /TN 'zardOS\PostUpdatePurge' /SC ONSTART /RU SYSTEM /RL HIGHEST /F `
        /TR "powershell -NoProfile -ExecutionPolicy Bypass -Command `"Import-Module '$Here\ZardOS.Purge.psm1'; Invoke-ZardPurge -Root C:\ -ConfigDir '$Here' -Online; schtasks /Delete /TN zardOS\PostUpdatePurge /F`"" | Out-Null
    Write-Host 'Reinicia: la purga se reaplicará en el próximo arranque.'
} else {
    Invoke-ZardPurge -Root "$env:SystemDrive\" -ConfigDir $Here -Online
}
