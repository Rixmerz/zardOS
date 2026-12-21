@echo off
rem Windows Setup ejecuta este archivo automáticamente como SYSTEM al terminar la instalación.
rem Registra una tarea que corre en el primer logon (winget necesita sesión de usuario).
schtasks /Create /TN "zardOS\FirstLogon" /SC ONLOGON /RL HIGHEST /F ^
  /TR "powershell.exe -NoProfile -ExecutionPolicy Bypass -File %WINDIR%\Setup\Scripts\Setup-ZardOS.ps1"

rem --- Sin reparación automática: ni WinRE ni bucles de "Preparando reparación automática" ---
reagentc /disable
bcdedit /set {default} recoveryenabled No
bcdedit /set {default} bootstatuspolicy IgnoreAllFailures
bcdedit /set {default} bootmenupolicy Legacy
bcdedit /timeout 3
rem --- Updates manuales con zardOS-Update (purga incluida); acceso directo para todos ---
mklink "%PUBLIC%\Desktop\zardOS-Update.cmd" "%WINDIR%\Setup\Scripts\zardOS-Update.cmd"
