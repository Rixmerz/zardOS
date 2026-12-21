<#
  Mide el "peso" de un Windows en reposo. Ejecútalo en Windows 11 de stock y en zardOS
  (misma VM/hardware, 5 min tras el logon) y compara los JSON.
  Uso: .\Measure-ZardOS.ps1 -Seconds 60 -Out stock.json
#>
param([int]$Seconds = 60, [string]$Out = "zardos-bench-$(Get-Date -f yyyyMMdd-HHmm).json")
$os  = Get-CimInstance Win32_OperatingSystem
$cpu = (Get-Counter '\Processor(_Total)\% Processor Time' -SampleInterval 1 -MaxSamples $Seconds).CounterSamples.CookedValue
$wakes = (Get-Counter '\Processor(_Total)\Interrupts/sec' -SampleInterval 1 -MaxSamples 10).CounterSamples.CookedValue
$batt = Get-CimInstance -Namespace root\wmi -ClassName BatteryStatus -ErrorAction SilentlyContinue
$r = [ordered]@{
  build            = "$($os.Caption) $($os.BuildNumber)"
  ram_used_mb      = [math]::Round(($os.TotalVisibleMemorySize - $os.FreePhysicalMemory) / 1KB)
  processes        = (Get-Process).Count
  threads          = (Get-Process | ForEach-Object { $_.Threads.Count } | Measure-Object -Sum).Sum
  services_running = (Get-Service | Where-Object Status -eq Running).Count
  cpu_idle_avg_pct = [math]::Round(($cpu | Measure-Object -Average).Average, 2)
  interrupts_sec   = [math]::Round(($wakes | Measure-Object -Average).Average)
  disk_used_gb     = [math]::Round((Get-PSDrive C).Used / 1GB, 1)
  boot_seconds     = (Get-WinEvent -FilterHashtable @{LogName='Microsoft-Windows-Diagnostics-Performance/Operational';Id=100} -MaxEvents 1 -ErrorAction SilentlyContinue |
                      ForEach-Object { [math]::Round([int](([xml]$_.ToXml()).Event.EventData.Data | Where-Object Name -eq 'BootTime').'#text' / 1000, 1) })
  # zardOS turns off the Diagnostics-Performance log, so event 100 is missing there; fall back to
  # kernel start (Kernel-General 12) -> first user logon (Winlogon 7001) of the current boot.
  boot_logon_seconds = (Get-WinEvent -FilterHashtable @{LogName='System';ProviderName='Microsoft-Windows-Kernel-General';Id=12} -MaxEvents 1 -ErrorAction SilentlyContinue |
                      ForEach-Object { $k = $_.TimeCreated
                        $l = Get-WinEvent -FilterHashtable @{LogName='System';ProviderName='Microsoft-Windows-Winlogon';Id=7001;StartTime=$k} -ErrorAction SilentlyContinue |
                             Sort-Object TimeCreated | Select-Object -First 1
                        if ($l) { [math]::Round(($l.TimeCreated - $k).TotalSeconds, 1) } })
  discharge_mw     = if ($batt) { $batt[0].DischargeRate } else { $null }
  power_plan       = (powercfg /getactivescheme) -replace '.*\((.*)\).*','$1'
}
$r | ConvertTo-Json | Tee-Object $Out
