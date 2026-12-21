@echo off
rem Windows Setup ejecuta este archivo automáticamente como SYSTEM al terminar la instalación.
rem Registra una tarea que corre en el primer logon (winget necesita sesión de usuario).
schtasks /Create /TN "zardOS\FirstLogon" /SC ONLOGON /RL HIGHEST /F ^
  /TR "powershell.exe -NoProfile -ExecutionPolicy Bypass -File %WINDIR%\Setup\Scripts\Setup-ZardOS.ps1"
