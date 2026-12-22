# Purga reutilizable: offline (build, -Root = imagen montada) y online (tras actualizar, -Root = C:\).
function Read-ZList([string]$Path) {
    Get-Content $Path | ForEach-Object { ($_ -split '#')[0].Trim() } | Where-Object { $_ }
}
function Remove-ZOwned([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path)) { return }
    # takeown /r on a file writes to stderr; with the caller's ErrorActionPreference=Stop,
    # Windows PowerShell 5.1 turns that 2>&1 output into a terminating error.
    $ErrorActionPreference = 'Continue'
    # takeown /r fails on a file ("not a valid directory path") and then takes nothing, so the
    # delete fails: recurse only into folders.
    if (Test-Path -LiteralPath $Path -PathType Container) {
        & takeown /f $Path /a /r /d y 2>&1 | Out-Null
        & icacls $Path /grant '*S-1-5-32-544:F' /t /c /q 2>&1 | Out-Null
    } else {
        & takeown /f $Path /a 2>&1 | Out-Null
        & icacls $Path /grant '*S-1-5-32-544:F' /c /q 2>&1 | Out-Null
    }
    Remove-Item -LiteralPath $Path -Recurse -Force -ErrorAction SilentlyContinue
    if (Test-Path -LiteralPath $Path) { Write-Warning "No se pudo borrar $Path" } else { Write-Host "  - $Path" }
}
function Invoke-ZardPurge {
    param([Parameter(Mandatory)][string]$Root, [Parameter(Mandatory)][string]$ConfigDir, [switch]$Online, [string]$Exclude)
    foreach ($rel in Read-ZList (Join-Path $ConfigDir 'system-binaries-remove.txt')) {
        if ($Exclude -and $rel -match $Exclude) { continue }
        Remove-ZOwned (Join-Path $Root $rel)
    }
    $appx = Read-ZList (Join-Path $ConfigDir 'appx-remove.txt')
    if ($Online) {
        foreach ($p in $appx) {
            Get-AppxPackage -AllUsers "$p*" | Remove-AppxPackage -AllUsers -ErrorAction SilentlyContinue
            Get-AppxProvisionedPackage -Online | Where-Object DisplayName -like "$p*" |
                Remove-AppxProvisionedPackage -Online -ErrorAction SilentlyContinue | Out-Null
        }
        foreach ($s in Read-ZList (Join-Path $ConfigDir 'services-disable.txt')) {
            # Through the service manager: an elevated administrator (Install-ZardOS) may not write
            # some service keys (DPS, TrkWks), which SYSTEM can.
            if (Test-Path "HKLM:\SYSTEM\CurrentControlSet\Services\$s") { sc.exe config $s start= disabled | Out-Null }
        }
    } else {
        Get-AppxProvisionedPackage -Path $Root | ForEach-Object {
            $pkg = $_
            if ($appx | Where-Object { $pkg.DisplayName -like "$_*" }) {
                Write-Host "  - Appx $($pkg.DisplayName)"
                Remove-AppxProvisionedPackage -Path $Root -PackageName $pkg.PackageName | Out-Null
            }
        }
    }
}
Export-ModuleMember -Function Invoke-ZardPurge, Read-ZList, Remove-ZOwned
