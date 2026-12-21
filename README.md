# zardOS

Windows 11 mínimo: sin bloat, sin telemetría, sin OneDrive, sin Edge, sin BitLocker automático,
y con las apps por defecto **reemplazadas por alternativas escritas en Rust**.

## Qué hace

| Fase | Dónde | Qué |
|---|---|---|
| Build (offline) | `build/Build-ZardOS.ps1` | Monta la ISO oficial, elimina Appx/capabilities/Edge/OneDrive/tareas, deshabilita servicios, aplica `config/tweaks.reg`, salta TPM/SecureBoot y genera `out/zardOS.iso` |
| Instalación | `autounattend/autounattend.xml` | Cuenta local (sin cuenta MS), sin cifrado automático, sin pantallas de privacidad |
| Primer logon | `postinstall/Setup-ZardOS.ps1` | Instala las apps Rust y elimina/redirige las de Windows |

## Reemplazos (Windows 11 → Rust)

| Windows 11 | Rust | Cómo se reemplaza |
|---|---|---|
| Explorador de archivos | **Spacedrive** (GUI) / **yazi** (TUI) | Win+E y abrir carpeta → Spacedrive |
| Administrador de tareas | **bottom** (`btm`) | `Taskmgr.exe` redirigido (IFEO) → Ctrl+Shift+Esc abre bottom |
| Bloc de notas | **Zed** | Appx eliminada + `notepad.exe` redirigido + asociaciones |
| Fotos | **Oculante** | Appx eliminada + asociaciones de imagen |
| Calculadora | **Kalker** | Appx eliminada + `calc.exe` redirigido |
| Windows Terminal | **WezTerm** + **Nushell** | Appx eliminada |
| Snap Layouts | **komorebi** + **whkd** | autostart |
| Windows Search | **fd** + **ripgrep** | servicio `WSearch` deshabilitado |
| Extractor ZIP | **ouch** | — |
| CLI | eza, bat, dust, procs, zoxide, starship | — |

Lista editable en `config/rust-apps.json`.

> **Por qué redirigir y no borrar `explorer.exe`/`taskmgr.exe`:** son archivos protegidos por
> el component store; borrarlos rompe SFC, Windows Update y el escritorio (Explorer también es
> la barra de tareas). La redirección IFEO deja todo funcional y el usuario solo ve la app Rust.

## Lo que se elimina

- **Apps:** Copilot, Cortana, Teams, Outlook, Xbox, Clipchamp, Bing, Mapas, Noticias, Tiempo, Your Phone,
  Solitario, Office Hub, Dev Home, Family, Quick Assist, Notas, To Do, Paint, Recortes, Notepad, Fotos,
  Calculadora, Terminal… (`config/appx-remove.txt`)
- **Componentes:** IE, WMP, WordPad, Steps Recorder, Fax, Hello Face, OCR/voz… (`config/capabilities-remove.txt`)
- **Edge** (WebView2 se conserva) y **OneDrive**
- **Servicios:** telemetría, Xbox, BitLocker, SysMain, indexador, mapas, Insider… (`config/services-disable.txt`)
- **Tweaks:** sin Recall/Copilot, sin anuncios ni apps sugeridas, sin widgets, sin búsqueda web,
  tema oscuro sin transparencia, menú contextual clásico, sin almacenamiento reservado.

## Potente y de bajo consumo

- **Menos procesos:** sin apps en segundo plano, sin Game DVR, sin P2P de updates, sin indexador ni SysMain,
  ~45 servicios deshabilitados, tareas de telemetría fuera.
- **Plan de energía `zardOS Eficiente`** (`postinstall/Set-PowerPlan.ps1`): CPU al 100% y turbo bajo carga,
  5% mínimo con aparcamiento de núcleos, EPP equilibrado, PCIe ASPM, suspensión selectiva de USB y sin hibernación.
  Para jugar o compilar: `Set-PowerPlan.ps1 -Max` (Ultimate Performance).
- **Respuesta:** prioridad al programa en primer plano, menú sin retardo, inicio sin espera, efectos visuales mínimos.
- **Disco:** NTFS sin marca de último acceso ni nombres 8.3, sin hiberfil.sys ni almacenamiento reservado.
- **Opcional `-DisableVBS`:** apaga VBS/Memory Integrity (+5-15% CPU/juegos, menos protección).
- **Apps Rust:** nativas, sin Electron (Spacedrive usa Tauri + WebView2), arrancan en milisegundos y usan poca RAM.

## Uso

Requisitos: Windows 10/11, PowerShell como Administrador, [Windows ADK](https://learn.microsoft.com/windows-hardware/get-started/adk-install) (Deployment Tools → `oscdimg.exe`) y una ISO oficial de Windows 11.

```powershell
Set-ExecutionPolicy -Scope Process Bypass
.\build\Build-ZardOS.ps1 -SourceIso D:\Win11_24H2_x64.iso -Edition "Windows 11 Pro"
```

Opciones: `-DisableVBS`, `-KeepEdge`, `-NoBypassRequirements`, `-Compression recovery` (ISO más pequeña, build más lento).

## Notas

- Se mantienen Microsoft Store y App Installer (winget los necesita). Para quitarlos, descomenta en `appx-remove.txt`
  y cambia la instalación de apps a `cargo`/scoop.
- Windows Update y Defender siguen activos (seguridad). Los cumulativos pueden reinstalar algunas apps;
  la tarea de primer logon vuelve a barrerlas.
- Prueba siempre primero en una VM (Hyper-V / VirtualBox / QEMU).
- No se redistribuyen binarios de Microsoft: el script trabaja sobre tu propia ISO.
