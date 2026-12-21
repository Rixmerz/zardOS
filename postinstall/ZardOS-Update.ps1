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

$Allow = 'Security Updates|Critical Updates|Update Rollups|Definition Updates|Updates'   # categorías WU
$Block = 'Feature update|Preview|Edge|Copilot|Teams|OneDrive|Outlook|Upgrade|Windows 11, version'

$session  = New-Object -ComObject Microsoft.Update.Session
$searcher = $session.CreateUpdateSearcher()
$crit = "IsInstalled=0 and IsHidden=0"
if ($NoDrivers) { $crit += " and Type='Software'" }
$found = $searcher.Search($crit).Updates

$accept = New-Object -ComObject Microsoft.Update.UpdateColl
foreach ($u in $found) {
    $cats = ($u.Categories | ForEach-Object Name) -join ', '
    $ok = ($u.Type -eq 2) -or (($cats -match $Allow) -and ($u.Title -notmatch $Block))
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
