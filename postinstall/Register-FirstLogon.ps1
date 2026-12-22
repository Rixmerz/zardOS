# Registers the task that runs Setup-ZardOS.ps1 at the first user logon (winget needs a user session).
# SetupComplete.cmd runs this as SYSTEM, before any user exists: schtasks /SC ONLOGON then fails with
# "No mapping between account names and security IDs", so the task targets the Users group by SID.
$script = Join-Path $PSScriptRoot 'Setup-ZardOS.ps1'
$action = New-ScheduledTaskAction -Execute 'powershell.exe' `
    -Argument "-NoProfile -ExecutionPolicy Bypass -File `"$script`""
$principal = New-ScheduledTaskPrincipal -GroupId 'S-1-5-32-545' -RunLevel Highest
Register-ScheduledTask -TaskPath '\zardOS\' -TaskName 'FirstLogon' -Action $action `
    -Trigger (New-ScheduledTaskTrigger -AtLogOn) -Principal $principal -Force | Out-Null
