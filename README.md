# zardOS

Windows 11 mínimo: sin bloat, sin telemetría, sin OneDrive, sin Edge, sin BitLocker automático,
y con las apps por defecto **reemplazadas por alternativas escritas en Rust**.

## Qué hace

| Fase | Dónde | Qué |
|---|---|---|
| Build (offline) | `build/Build-ZardOS.ps1` | Monta la ISO oficial, elimina Appx/capabilities/Edge/OneDrive/tareas, deshabilita servicios, aplica `config/tweaks.reg`, salta TPM/SecureBoot y genera `out/zardOS.iso` |
| Instalación | `autounattend/autounattend.xml` | Cuenta local (sin cuenta MS), sin cifrado automático, sin pantallas de privacidad |
| Primer logon | `postinstall/Setup-ZardOS.ps1` | Instala las apps Rust y elimina/redirige las de Windows |
| Actualizar | `postinstall/ZardOS-Update.ps1` | Parches filtrados + purga |
| Medir | `tools-bench/Measure-ZardOS.ps1` | RAM, procesos, CPU en reposo, arranque y consumo, en JSON |

## Reemplazos (Windows 11 → Rust)

| Windows 11 | Rust | Cómo se reemplaza |
|---|---|---|
| Explorador de archivos | **Arke** (GUI, Rust + GPUI) / **yazi** (TUI) | Win+E y abrir carpeta → Arke |
| Administrador de tareas | **Argus** (GUI, GPUI) / **bottom** (TUI) | `Taskmgr.exe` redirigido (IFEO) → Ctrl+Shift+Esc abre Argus |
| Bloc de notas | **Microsoft Edit** (TUI) / **Zed** (código) | Appx eliminada + `notepad.exe` redirigido a Edit + asociaciones |
| Fotos | **Oculante** | Appx eliminada + asociaciones de imagen |
| Edge / Internet Explorer | **Brave** (no es Rust; el único navegador que trae zardOS) | Edge e IE eliminados; Brave por winget en el primer inicio |
| Calculadora | **Kalker** | Appx eliminada + `calc.exe` redirigido |
| Windows Terminal | **Alacritty** + **Nushell** | Appx eliminada |
| Snap Layouts | **komorebi** + **whkd** | autostart |
| Windows Search | **fd** + **ripgrep** | servicio `WSearch` deshabilitado |
| Word / Excel / PowerPoint | **WordCraft** / **GridCraft** / **DeckCraft** (ArtCraft, Rust) | Preinstaladas + asociaciones de .docx, .xlsx, .pptx… ArtCraft Launcher incluido para actualizarlas. **Alfa (0.2x)** |
| Extractor ZIP | **HatchZip** (GUI) / **ouch** (CLI) | Asociaciones de .zip, .7z, .rar… |
| CLI | eza, bat, dust, procs, zoxide, starship | — |

Lista editable en `config/rust-apps.json`.

**Taskmgr, notepad y calc no se borran: se redirigen** (IFEO, a través de `zardos-shim`, un lanzador en
Rust en `shim/`). Son archivos del sistema; borrarlos rompe SFC y las actualizaciones. **Sí se borran**
(`config/system-binaries-remove.txt`) mspaint, Edge, OneDrive y los ejecutables de telemetría.
**Recortes (Win+Shift+S) se conserva**: no hay reemplazo Rust maduro para capturar pantalla.

`explorer.exe` es además el escritorio, la barra y el menú Inicio: solo se borra con
`-DeleteExplorer -Shell "C:\ruta\shell.exe"`, porque sin otro shell el login acaba en pantalla negra.

## Actualizaciones: `zardOS-Update`

Windows Update automático está apagado. `zardOS-Update` (acceso directo en el escritorio):
1. Pregunta a Windows Update qué hay disponible, sin instalar nada (`-ListOnly` solo lista).
2. **Acepta** seguridad, acumulativos, Defender y drivers. **Oculta para siempre** feature updates,
   previews, Edge, Copilot, Teams, OneDrive y Outlook.
3. Instala y **vuelve a purgar**: borra otra vez los binarios y appx que el parche haya restaurado y
   reaplica los servicios deshabilitados (después del reinicio, si el parche lo pide).

Por qué no "aplicar solo una parte" del parche: un acumulativo es un único paquete CBS. Instalarlo a
medias corrompe el almacén de componentes y todos los parches siguientes fallarían. Instalarlo entero y
purgar después da el mismo resultado sin romper nada.

## Sin reparación automática

WinRE se elimina de la imagen (~500 MB) y se desactivan la reparación automática al arrancar, el
"Preparando reparación automática" en bucle y el mantenimiento y diagnóstico programados.
Menú de arranque clásico con F8. Recuperación: arrancar desde el USB de zardOS.

## Lo que se elimina

- **Apps:** Copilot, Cortana, Teams, Outlook, Xbox, Clipchamp, Bing, Mapas, Noticias, Tiempo, Your Phone,
  Solitario, Office Hub, Dev Home, Family, Quick Assist, Notas, To Do, Paint, Notepad, Fotos,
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
- **Apps Rust:** nativas, sin Electron ni WebView (Arke usa GPUI, el motor de Zed), arrancan en milisegundos y usan poca RAM.

## Install on an existing Windows 11 (wizard)

The recommended way: no ISO to build or download. On a clean, installed Windows 11, download this
repository (or the release zip), open PowerShell **as administrator** in its folder and run:

```powershell
Set-ExecutionPolicy -Scope Process Bypass
.\Install-ZardOS.ps1
```

It asks three questions (Rust apps, VBS, WinRE), creates a restore point, applies the same changes
as the ISO build to the running system, and installs the apps. Restart when it finishes.
`-Unattended` takes the defaults without asking. Windows 10 is refused: it no longer gets security
updates from Microsoft.

## Measured results

Medians of 3 idle runs on the same VM layout (8 GB, 4 vCPU), stock Windows 11 26300 against the zardOS
base image without its first-logon apps. Details and the per-criterion check are in
[`results/RESULTS.md`](results/RESULTS.md).

| Metric | stock | zardOS |
|---|---|---|
| RAM used, idle | 2181 MB | 1816 MB (-17%) |
| Boot to first logon | 12.5 s | 9.6 s (-23%) |
| Disk used on C: | 21.8 GB | 16.8 GB |
| Processes | 126 | 105 |
| Running services | 84 | 75 |

Of the PLAN.md targets, boot and interrupts pass. RAM, processes, services, disk and idle CPU do not
yet.

## Plan de pruebas

Ver [`PLAN.md`](PLAN.md): build, instalación, medición y criterios de éxito, para ejecutar con una VM Windows.

## Uso

Requisitos: Windows 11 (solo se soporta Windows 11: Windows 10 ya no recibe parches de seguridad), PowerShell como Administrador, [Windows ADK](https://learn.microsoft.com/windows-hardware/get-started/adk-install) (Deployment Tools → `oscdimg.exe`) y una ISO oficial de Windows 11.

```powershell
Set-ExecutionPolicy -Scope Process Bypass
.\build\Build-ZardOS.ps1 -SourceIso D:\Win11_24H2_x64.iso -Edition "Windows 11 Pro"
```

Opciones: `-DisableVBS`, `-KeepEdge`, `-NoBypassRequirements`, `-Compression recovery` (ISO más pequeña, build más lento).

## Notas

- Se mantienen Microsoft Store y App Installer (winget los necesita). Para quitarlos, descomenta en `appx-remove.txt`
  y cambia la instalación de apps a `cargo`/scoop.
- Defender sigue activo. SFC (`sfc /scannow`) restauraría lo borrado: no lo ejecutes; usa zardOS-Update.
- Prueba siempre primero en una VM (Hyper-V / VirtualBox / QEMU).
- No se redistribuyen binarios de Microsoft: el script trabaja sobre tu propia ISO.

## License and disclaimer

The zardOS scripts are released under the [MIT license](LICENSE). zardOS does not distribute Windows:
the wizard changes a Windows 11 you installed and licensed yourself, and `Build-ZardOS.ps1` works
from your own official ISO. zardOS is not affiliated with or endorsed by Microsoft; Windows is a
trademark of Microsoft Corporation. Use it at your own risk: the wizard creates a restore point first.
