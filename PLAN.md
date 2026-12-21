# zardOS: plan de ejecución para la sesión de Claude con VM Windows

> Para la sesión de Claude Code que corre en el computador del usuario, con acceso a una VM Windows.
> Objetivo: **un Windows 11 potente y de bajo consumo**, demostrado con mediciones contra un Windows 11 de stock.
> Este repo tiene todo el código; **nada se ha ejecutado todavía en Windows** (solo análisis sintáctico de
> los scripts y una prueba de la purga sobre carpetas falsas en Linux). Espera errores en la primera vuelta.

---

## 0. Reglas para la sesión

1. **Nunca toques el Windows anfitrión.** Todo el build, la instalación y las pruebas van dentro de VMs.
2. Antes de cada fase destructiva (instalar, borrar binarios), **toma un snapshot** de la VM.
3. Cada fallo: arregla el script en el repo, haz commit con un mensaje que explique la causa y repite la fase.
   No parchees a mano dentro de la VM sin llevar el cambio al repo.
4. Registra todas las mediciones en `results/` (JSON + resumen en `results/RESULTS.md`).
5. El objetivo solo se da por cumplido con números (sección 6), no con "parece más rápido".

---

## 1. Entorno

### 1.1 Máquinas virtuales (Hyper-V recomendado; VirtualBox/VMware/QEMU+KVM también valen)

| VM | Uso | Specs |
|---|---|---|
| `zbuild` | Construir la ISO (**solo Windows 11**: Windows 10 está fuera de soporte) | 4 vCPU, 8 GB RAM, disco de 120 GB, red |
| `zstock` | Windows 11 de stock (referencia) | **idénticas a `ztest`** |
| `ztest` | Instalar zardOS | 4 vCPU, 4 GB RAM, disco de 64 GB, UEFI, TPM virtual opcional |

`zstock` y `ztest` deben tener **exactamente** la misma CPU, RAM, disco y red, o la comparación no vale.

### 1.2 En `zbuild`
- Windows ADK → solo **Deployment Tools** (aporta `oscdimg.exe`).
  O bien: `winget install Microsoft.WindowsADK` y luego marcar Deployment Tools.
- Git, y PowerShell 7 opcional (los scripts apuntan a PowerShell 5.1, que viene de serie).
- ISO oficial de Windows 11 (24H2 o posterior, x64, multiedición) desde
  https://www.microsoft.com/software-download/windows11 → `C:\iso\win11.iso`.
- `git clone` del repo y checkout de la rama `claude/affectionate-gates-r6kaf3`.

---

## 2. Fase A: primer build

```powershell
Set-ExecutionPolicy -Scope Process Bypass
cd zardOS
.\build\Build-ZardOS.ps1 -SourceIso C:\iso\win11.iso -Edition "Windows 11 Pro" -WorkDir D:\zw
```

Puntos de fallo conocidos (revísalos primero si algo falla):
- **`Edition` no encontrada**: la ISO puede estar en otro idioma ("Windows 11 Pro" vs "Windows 11 Pro N"
  o nombres localizados). El script lista los índices: usa el nombre exacto.
- **`install.esd`**: `Export-WindowsImage` desde ESD funciona, pero tarda. Si falla, convierte primero con
  `dism /Export-Image /SourceImageFile:install.esd /SourceIndex:N /DestinationImageFile:install.wim /Compress:max`.
- **`reg load` / `reg unload` ocupado**: algún handle sigue abierto. El script hace `[GC]::Collect()`;
  si persiste, cierra regedit o el Explorer que esté mirando el hive y reintenta `reg unload`.
- **`reg import` con error**: valida `config/tweaks.reg` y `config/performance.reg`. Un valor que el
  driver `UCPD` protege (`TaskbarDa`, asociaciones `UserChoice`) no puede ir en un `.reg`: el build
  falla. Usa la política equivalente. Revisa la línea
  de `UserPreferencesMask` (binario) y las claves con espacios.
- **`takeown`/`icacls` sobre la imagen montada**: si quedan archivos sin borrar, el log lo avisa
  ("No se pudo borrar"). Puede hacer falta `/a` o el SID de TrustedInstaller.
- **`Remove-WindowsCapability`** puede fallar con algunas capabilities en uso; es un aviso, no un error fatal.
- **`dism /Cleanup-Image /ResetBase`** tarda de 10 a 30 min. Es normal.
- **Imagen montada que queda colgada** tras un fallo: `dism /Cleanup-Wim` y `dism /Unmount-Image /MountDir:D:\zw\mount /Discard`.

Salida esperada: `out\zardOS.iso`.

### 2.1 Verificación offline de la ISO

```powershell
.\tools-bench\Test-ZardOSImage.ps1 -Iso .\out\zardOS.iso -SourceIso C:\iso\win11.iso -Report .\results\image-report.json
```
Compara la ISO original con la de zardOS (tamaño instalado, Appx, capabilities) y falla (exit 1) si queda
algún binario o Appx de las listas, algún servicio sin `Start=4`, falta `Winre.wim` (Setup lo necesita; se borra tras instalar), falta `PreventDeviceEncryption`,
falta el payload (`Setup-ZardOS.ps1`, `SetupComplete.cmd`, `zardos-shim.exe`) o `autounattend.xml`, o si la
imagen no es más pequeña. Escrito sin haberlo ejecutado nunca: corrige lo que falle y haz commit.

---

## 3. Fase B: instalar y primer arranque

1. Snapshot `ztest-clean` (VM vacía).
2. Arranca `ztest` desde `zardOS.iso`. Debe:
   - no pedir cuenta Microsoft ni red obligatoria;
   - no mostrar las pantallas de privacidad;
   - crear una cuenta local.
3. Tras el primer login, `SetupComplete.cmd` deja programada `zardOS\FirstLogon`, que ejecuta
   `Setup-ZardOS.ps1`. Log: `C:\ProgramData\zardOS\setup.log`.
4. Snapshot `ztest-installed`.

Checklist funcional (anota el resultado en `results/RESULTS.md`):
- [ ] El escritorio carga (Explorer) y el menú Inicio abre.
- [ ] Ctrl+Shift+Esc → **Argus**.
- [ ] `notepad` → Edit (en Alacritty); doble clic en un `.txt` → Edit; en un `.md` → Zed; en un `.png` → Oculante; en un `.zip` → HatchZip.
- [ ] Win+E y doble clic en una carpeta → Arke.
- [ ] `calc` → Kalker.
- [ ] Están instalados yazi, nu, rg, fd, eza, bat, dust, procs, zoxide, starship, ouch, btm y hatchzip (`where.exe ...`).
- [ ] komorebi arranca solo en el login.
- [ ] No existen Edge, OneDrive, Teams, Copilot, Xbox, Clipchamp ni Outlook.
- [ ] `manage-bde -status` → sin cifrar; `reagentc /info` → deshabilitado.
- [ ] `powercfg /getactivescheme` → "zardOS Eficiente".
- [ ] Red, audio, USB y redimensionado de pantalla funcionan.
- [ ] El Visor de eventos no muestra errores críticos repetitivos (Sistema/Aplicación).

**Riesgos conocidos:**
- **Redirecciones IFEO**: pasan por `C:\Windows\zardos-shim.exe` (Rust, `shim/`), que descarta la ruta
  del exe original que Windows antepone (con tests unitarios; **nunca ejecutado en Windows**).
  Comprueba que `notepad x.txt` abre x.txt en Edit y que Ctrl+Shift+Esc abre Argus.
- **Argus**: el exe instalado se busca como `Argus.exe` (nombre sin verificar en Windows) y su sensor de kernel
  (driver PawnIO) queda **apagado**; no lo actives. Un antivirus puede marcar el `Debugger` de IFEO de
  `taskmgr.exe` (Kaspersky: `HEUR:Trojan.Multi.Ifeodeb.a`): es la redirección, no un virus.
- **`Taskmgr.exe`, `notepad.exe` y `calc.exe` ya no se borran**, solo se redirigen. En la fase D,
  comprueba que la redirección sigue funcionando después de un acumulativo.
- **Win+Shift+S** debe abrir Recortes (se conserva a propósito).
- **`zardOS-Update`** crea un punto de restauración antes de instalar: compruébalo con `Get-ComputerRestorePoint`.
- **IDs de winget**: algunos (`woelper.Oculante`, `Clement.bottom`, `sxyazi.yazi`)
  pueden haber cambiado. Comprueba con `winget search` y corrige `config/rust-apps.json`.
- **Arke** no está en winget: se baja `arke.exe` del último release de GitHub y se verifica con su `.sha256`.
  Si no abre la carpeta pasada como `"%1"` o Win+E sigue en Explorer (Windows lo envía directo desde fines
  de 2026), activa en Arke "Open folders in Arke" y "Win+E ... open Arke too"; si nada sirve,
  usa **yazi** dentro de Alacritty como gestor por defecto para carpetas.
- **Microsoft Store/App Installer**: si winget no aparece, instala App Installer desde
  https://github.com/microsoft/winget-cli/releases.

---

## 4. Fase C: medición (la prueba del objetivo)

Protocolo, **idéntico en `zstock` y `ztest`**:
1. Instalación limpia y todas las actualizaciones aplicadas (en zardOS, con `zardOS-Update`).
2. Reinicia, inicia sesión y **espera 10 minutos sin tocar nada**.
3. `.\tools-bench\Measure-ZardOS.ps1 -Seconds 120 -Out results\<vm>-run<N>.json`
4. Repite 3 veces (con un reinicio entre cada una) y usa la mediana.
5. Medidas extra:
   - **Arranque**: `boot_seconds` del script (evento 100 de Diagnostics-Performance).
   - **Consumo**: en una VM `discharge_mw` no existe. Usa como sustituto el tiempo de CPU en reposo e
     `interrupts_sec`. Si hay portátil físico disponible, repite en él con
     `powercfg /batteryreport` y `powercfg /energy /duration 60`.
   - **Rendimiento bajo carga** (que "bajo consumo" no signifique "lento"):
     - compilar algo grande: `cargo build --release` de ripgrep con `Measure-Command`;
     - 7-Zip benchmark: `7z b` (MIPS);
     - con `Set-PowerPlan.ps1` (eficiente) y con `Set-PowerPlan.ps1 -Max`.
6. `results/RESULTS.md`: tabla stock vs zardOS con la mediana de cada métrica.

---

## 5. Fase D: actualizaciones y robustez

1. Snapshot. Ejecuta `zardOS-Update.ps1 -ListOnly` y revisa qué acepta y qué oculta. El filtro usa
   GUIDs de categoría (no depende del idioma) más la lista de títulos `$Block`.
2. Ejecuta `zardOS-Update.ps1`, reinicia y comprueba que la tarea `zardOS\PostUpdatePurge` corrió y que
   los binarios de `system-binaries-remove.txt` vuelven a no existir.
3. `dism /Online /Cleanup-Image /ScanHealth`: anota si el almacén de componentes queda marcado como
   reparable (esperable por los borrados) y si eso bloquea el siguiente acumulativo.
4. Prueba un fallo de arranque provocado (por ejemplo, apagar a la fuerza durante el arranque 3 veces):
   no debe aparecer "Reparación automática". Comprueba que el USB de zardOS sirve como recuperación.
5. Opcional: build con `-DisableVBS` y medición de la diferencia.
6. Opcional: `-DeleteExplorer` solo si existe un shell alternativo probado.

---

## 6. Criterios de éxito

Objetivos orientativos para una VM de 4 vCPU y 4 GB (ajústalos tras medir el stock):

| Métrica (en reposo, mediana) | Condición para dar el objetivo por cumplido |
|---|---|
| RAM usada | ≤ 60% de la de stock |
| Procesos | ≤ 60% de stock |
| Servicios en ejecución | ≤ 70% de stock |
| CPU media en reposo | ≤ stock y < 1% |
| Interrupciones/s | ≤ stock |
| Disco usado tras instalar | ≤ 70% de stock |
| Arranque | ≤ stock |
| `cargo build` / `7z b` con el plan Max | **≥ 100% del stock** (no peor) |
| Checklist funcional (fase B) | todo OK |
| Actualización + purga (fase D) | funciona y el siguiente parche se instala |

Si alguna métrica no cumple: identifica los procesos y servicios culpables
(`Get-Process | Sort WS -Desc | Select -First 25`, `Get-Service | ? Status -eq Running`), añádelos a
`config/` (o justifica por qué deben quedarse), reconstruye y vuelve a medir.

---

## 7. Entregables

- Commits con todas las correcciones en la rama `claude/affectionate-gates-r6kaf3`.
- `results/*.json` + `results/RESULTS.md` con la tabla comparativa, el checklist y los problemas abiertos.
- README actualizado con las cifras reales (sustituye cualquier "+5-15%" u otra estimación sin medir).

## 8. Mapa del repo

| Ruta | Qué es |
|---|---|
| `build/Build-ZardOS.ps1` | Builder (DISM offline → ISO). Flags: `-KeepEdge`, `-DisableVBS`, `-DeleteExplorer -Shell`, `-NoBypassRequirements`, `-Compression` |
| `config/appx-remove.txt` | Appx que se eliminan |
| `config/capabilities-remove.txt` | Capabilities (FoD) que se eliminan |
| `config/system-binaries-remove.txt` | Binarios que se borran (build + tras cada update) |
| `config/services-disable.txt` | Servicios con Start=4 |
| `config/tasks-disable.txt` | Tareas programadas que se borran |
| `config/tweaks.reg`, `performance.reg`, `performance-vbs-off.reg` | Registro offline (hives `zSOFTWARE`, `zSYSTEM`, `zNTUSER`, `zDEFAULT`) |
| `config/rust-apps.json` | Apps Rust, a qué reemplazan, redirecciones y asociaciones |
| `autounattend/autounattend.xml` | OOBE sin cuenta MS ni BitLocker |
| `postinstall/SetupComplete.cmd` | Desactiva WinRE y la reparación automática; programa el primer logon |
| `postinstall/Setup-ZardOS.ps1` | Instala apps Rust, IFEO, asociaciones, plan de energía |
| `postinstall/Set-PowerPlan.ps1` | Planes "zardOS Eficiente" y `-Max` |
| `postinstall/ZardOS.Purge.psm1` | Purga compartida (offline y online) |
| `postinstall/ZardOS-Update.ps1` | Actualizador filtrado + purga |
| `tools-bench/Measure-ZardOS.ps1` | Mediciones en reposo → JSON |
| `tools-bench/Test-ZardOSImage.ps1` | Verificación offline de la ISO frente a la original |
| `shim/` | `zardos-shim` (Rust): lanzador IFEO. `cargo test`; binario en `shim/dist/` (recompilar: `cargo build --release --target x86_64-pc-windows-gnu`) |
