<#
  zardOS - primer arranque.
  Instala las apps en Rust de rust-apps.json y ELIMINA / REDIRIGE las equivalentes de Windows 11:
    - Appx restantes (por si algo se reinstaló)  -> Remove-AppxPackage
    - Binarios de sistema (notepad, calc, taskmgr) -> IFEO "Debugger" redirige a la app Rust
      (borrar taskmgr.exe/explorer.exe rompe SFC/Windows Update; la redirección es el método robusto)
    - Asociaciones de archivo -> la app Rust
#>
$ErrorActionPreference = 'Continue'
$Here = Split-Path -Parent $MyInvocation.MyCommand.Path
$Log  = "$env:ProgramData\zardOS\setup.log"
New-Item -ItemType Directory -Force (Split-Path $Log) | Out-Null
Start-Transcript -Path $Log -Append | Out-Null

$cfg = Get-Content "$Here\rust-apps.json" -Raw | ConvertFrom-Json

# 1. Esperar a winget (App Installer)
for ($i = 0; $i -lt 30 -and -not (Get-Command winget -ErrorAction SilentlyContinue); $i++) { Start-Sleep 10 }

# 2. Rust toolchain para las apps que solo existen en crates.io
if ($cfg.apps | Where-Object cargo) {
    if (-not (Get-Command cargo -ErrorAction SilentlyContinue)) {
        winget install -e --id Rustlang.Rustup --silent --accept-source-agreements --accept-package-agreements
        $env:Path += ";$env:USERPROFILE\.cargo\bin"
        rustup default stable
    }
}

# 3. Instalar
$failed = @()
foreach ($a in $cfg.apps) {
    Write-Host "==> $($a.name) ($($a.role))"
    if ($a.winget) {
        winget install -e --id $a.winget --silent --accept-source-agreements --accept-package-agreements
        # 0x8A15007D: an elevated winget refuses user-scope portable packages (the CLI tools);
        # machine scope works and puts them on the machine PATH.
        if ($LASTEXITCODE -eq -1978335107) {
            winget install -e --id $a.winget --silent --scope machine --accept-source-agreements --accept-package-agreements
        }
        # winget checks the manifest's SHA-256 itself. 0x8A15002B = already installed.
        if ($LASTEXITCODE -ne 0 -and $LASTEXITCODE -ne -1978335189) { $failed += "$($a.name) (winget $LASTEXITCODE)" }
    } elseif ($a.cargo) {
        cargo install --locked $a.cargo
        if ($LASTEXITCODE -ne 0) { $failed += "$($a.name) (cargo $LASTEXITCODE)" }
    } elseif ($a.github) {
        # Portable exe from a GitHub release. With 'version' + 'sha256' in the config both are pinned
        # (for projects that publish no .sha256); otherwise the latest release and its .sha256.
        # Per-user folder so the app can update itself without admin rights.
        $dir = "$env:LOCALAPPDATA\Programs\$($a.name)"
        New-Item -ItemType Directory -Force $dir | Out-Null
        $base = if ($a.version) { "https://github.com/$($a.github)/releases/download/$($a.version)/$($a.asset)" }
                else { "https://github.com/$($a.github)/releases/latest/download/$($a.asset)" }
        $dest = Join-Path $dir $(if ($a.exe) { $a.exe } else { $a.asset })
        try {
            [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
            # -ErrorAction Stop: with 'Continue' a failed download is not caught, and an empty
            # hash would then "match" an empty expected hash.
            Invoke-WebRequest $base -OutFile "$dest.download" -UseBasicParsing -ErrorAction Stop
            $want = if ($a.sha256) { $a.sha256 }
                    else {
                        # PowerShell 5.1 returns Content as byte[] for application/octet-stream.
                        $c = (Invoke-WebRequest "$base.sha256" -UseBasicParsing -ErrorAction Stop).Content
                        if ($c -is [byte[]]) { $c = [Text.Encoding]::ASCII.GetString($c) }
                        ($c -split '\s+')[0].Trim()
                    }
            $got  = (Get-FileHash "$dest.download" -Algorithm SHA256 -ErrorAction Stop).Hash
            if (-not $want -or $got -ne $want) { throw "SHA-256 mismatch: got $got, release says $want" }
            if ($a.installer) {
                # Verified installer: run it silently, then drop it.
                $setup = Join-Path $dir $a.asset
                Move-Item "$dest.download" $setup -Force
                $p = if ($setup -like '*.msi') {
                    Start-Process msiexec.exe -ArgumentList (@('/i', "`"$setup`"") + $a.installer) -Wait -PassThru
                } else { Start-Process $setup -ArgumentList $a.installer -Wait -PassThru }
                if ($p.ExitCode -ne 0) { $failed += "$($a.name) (installer $($p.ExitCode))" }
                Remove-Item $setup -ErrorAction SilentlyContinue
            } elseif ($a.asset -like '*.zip') {
                # Verified archive: keep only the exe, and put its folder on the user's PATH (CLI tools).
                $tmp = Join-Path $env:TEMP "zardos-$($a.name)"
                # Expand-Archive in PowerShell 5.1 refuses any extension but .zip.
                Move-Item "$dest.download" "$dest.zip" -Force
                Expand-Archive "$dest.zip" $tmp -Force -ErrorAction Stop
                Copy-Item (Get-ChildItem $tmp -Recurse -Filter $a.exe | Select-Object -First 1).FullName $dest -Force -ErrorAction Stop
                Remove-Item $tmp, "$dest.zip" -Recurse -Force
                $userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
                if (($userPath -split ';') -notcontains $dir) {
                    [Environment]::SetEnvironmentVariable('Path', ($userPath.TrimEnd(';') + ";$dir").TrimStart(';'), 'User')
                }
            } else {
                Move-Item "$dest.download" $dest -Force
            }
        } catch {
            $failed += "$($a.name) ($_)"
            Remove-Item "$dest.download" -ErrorAction SilentlyContinue
        }
    }
}
# One summary at the end: a warning per app scrolls away in a long first-logon run.
if ($failed) { Write-Warning ("No se instalaron: " + ($failed -join '; ')) }
else { Write-Host '==> Todas las apps instaladas' }
$env:Path = [Environment]::GetEnvironmentVariable('Path','Machine') + ';' + [Environment]::GetEnvironmentVariable('Path','User') + ";$env:USERPROFILE\.cargo\bin"

function Find-Exe($name) {
    $c = Get-Command $name -ErrorAction SilentlyContinue
    if ($c) { return $c.Source }
    Get-ChildItem "$env:ProgramFiles","${env:ProgramFiles(x86)}","$env:LOCALAPPDATA\Programs","$env:LOCALAPPDATA\Microsoft\WinGet\Packages" `
        -Filter $name -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1 -ExpandProperty FullName
}

# 4. Redirigir binarios de sistema (IFEO) a través de zardos-shim.exe, que descarta la ruta
#    del exe original que Windows antepone. Funciona aunque el exe original esté borrado.
$term = Find-Exe 'alacritty.exe'
$shim = "$env:WINDIR\zardos-shim.exe"
Copy-Item "$Here\zardos-shim.exe" $shim -Force -ErrorAction SilentlyContinue
foreach ($a in $cfg.apps | Where-Object redirect) {
    $exe = Find-Exe $a.exe
    if (-not $exe) { Write-Warning "No encontrado $($a.exe); no se redirige $($a.redirect)"; continue }
    $target = if ($a.terminal -and $term) { "`"$term`" -e `"$exe`"" } else { "`"$exe`"" }
    $cmd = if (Test-Path $shim) { "`"$shim`" $target --" } else { $target }
    $k = "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Image File Execution Options\$($a.redirect)"
    New-Item $k -Force | Out-Null
    Set-ItemProperty $k -Name Debugger -Value $cmd
    Write-Host "    $($a.redirect) -> $cmd"
}

# 5. Asociaciones de archivo
foreach ($a in $cfg.apps | Where-Object assoc) {
    $exe = Find-Exe $a.exe; if (-not $exe) { continue }
    $progId = "zardOS.$($a.name)"
    $open = if ($a.terminal -and $term) { "`"$term`" -e `"$exe`" `"%1`"" } else { "`"$exe`" `"%1`"" }
    cmd /c "ftype $progId=$open" | Out-Null
    foreach ($ext in $a.assoc) { cmd /c "assoc $ext=$progId" | Out-Null }
}

# 6. Gestor de archivos: Win+E y "abrir carpeta" -> Arke
$sd = Find-Exe 'arke.exe'
if ($sd) {
    # Win+E
    $k = 'HKCU:\Software\Classes\CLSID\{52205fd8-5dfb-447d-801a-d0b52f2e83e1}\shell\opennewwindow\command'
    New-Item $k -Force | Out-Null
    Set-ItemProperty $k -Name '(default)' -Value "`"$sd`""
    Set-ItemProperty $k -Name DelegateExecute -Value ''
    # Doble clic en carpeta
    $k = 'HKCU:\Software\Classes\Directory\shell\open\command'
    New-Item $k -Force | Out-Null
    Set-ItemProperty $k -Name '(default)' -Value "`"$sd`" `"%1`""
    Set-ItemProperty $k -Name DelegateExecute -Value ''
}

# 7. Barrer de nuevo apps de Windows 11 que se hayan colado
$remove = Get-Content "$Here\appx-remove.txt" -ErrorAction SilentlyContinue |
    ForEach-Object { ($_ -split '#')[0].Trim() } | Where-Object { $_ }
foreach ($p in $remove) {
    Get-AppxPackage -AllUsers "$p*" | Remove-AppxPackage -AllUsers -ErrorAction SilentlyContinue
}

# 8. Autostart komorebi
$kom = Find-Exe 'komorebic.exe'
if ($kom) {
    Set-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run' -Name komorebi -Value "`"$kom`" start --whkd"
}

# 9. Plan de energía eficiente + quitar apps de inicio inútiles
& "$Here\Set-PowerPlan.ps1"
Get-ScheduledTask -TaskPath '\Microsoft\Windows\*' -ErrorAction SilentlyContinue |
    Where-Object { $_.TaskName -match 'Consolidator|UsbCeip|Compatibility Appraiser|ProgramDataUpdater|QueueReporting|Proxy|MapsUpdateTask' } |
    Disable-ScheduledTask -ErrorAction SilentlyContinue | Out-Null

# 10. Wallpaper for this user: the default theme can reapply img0.jpg after the registry default.
$wp = "$env:WINDIR\Web\Wallpaper\zardOS\zardos.jpg"
if (Test-Path $wp) {
    Set-ItemProperty 'HKCU:\Control Panel\Desktop' -Name Wallpaper -Value $wp
    Set-ItemProperty 'HKCU:\Control Panel\Desktop' -Name WallpaperStyle -Value '10'
    Add-Type -Namespace ZardOS -Name Native -MemberDefinition '[DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern bool SystemParametersInfo(int a, int b, string c, int d);'
    # SPI_SETDESKWALLPAPER = 0x14; SPIF_UPDATEINIFILE | SPIF_SENDCHANGE = 3
    [ZardOS.Native]::SystemParametersInfo(0x14, 0, $wp, 3) | Out-Null
}

Unregister-ScheduledTask -TaskPath '\zardOS\' -TaskName 'FirstLogon' -Confirm:$false -ErrorAction SilentlyContinue
Stop-Transcript | Out-Null
