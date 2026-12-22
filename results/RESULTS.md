# zardOS results

Measured on 2026-12-21. Both VMs ran on the same host with the same libvirt layout: 8 GB RAM, 4 vCPU,
OVMF without Secure Boot, TPM 2.0, SATA disk, e1000e NIC. The base image is Windows 11 Pro build 26300
(`Windows11_Client_x64_en-us_26300_9457.iso`).

- **stock** (`zstock`): installed unattended from the original ISO.
- **zardOS** (`ztest`): installed from `zardOS-test.iso`. It was built from commit `54930e4` and has the
  test answer file in place of `autounattend.xml`. The SHA-256 of the ISO is
  `dfef8f3a91a31aa78a1984f9c8fe8022546a989b77ff4e564e9710fd3c456b5a`.

## Phase C: idle footprint

Each run comes from a real reboot. The script was started 5 minutes after the guest agent answered, and
the run used `tools-bench/Measure-ZardOS.ps1 -Seconds 60` at commit `9640cda`. PLAN.md asks for
`-Seconds 120`, so these runs are shorter than the plan. Raw data: `stock-run{1,2,3}.json` and
`zardos-run{1,2,3}.json`.

| Metric (median of 3) | stock | zardOS | Change |
|---|---|---|---|
| RAM used, idle (MB) | 2181 | 1816 | -365 (-17%) |
| Boot to first logon, `boot_logon_seconds` (s) | 12.5 | 9.6 | -2.9 (-23%) |
| Disk used on C: (GB) | 21.8 | 16.8 | -5.0 |
| Processes | 126 | 105 | -21 |
| Threads | 1333 | 1013 | -320 |
| Running services | 84 | 75 | -9 |
| CPU load, `cpu_idle_avg_pct` (%) | 3.08 | 5.80 | +2.72 |
| Interrupts/s | 1023 | 1013 | -10 |

Per run:

| Run | stock RAM / boot / procs / CPU | zardOS RAM / boot / procs / CPU |
|---|---|---|
| 1 | 2181 MB / 20.8 s / 125 / 5.44% | 1816 MB / 10.3 s / 105 / 5.80% |
| 2 | 2167 MB / 12.5 s / 126 / 3.08% | 1832 MB / 9.6 s / 106 / 5.05% |
| 3 | 2213 MB / 12.4 s / 128 / 2.73% | 1773 MB / 6.7 s / 103 / 8.95% |

Notes:

- `cpu_idle_avg_pct` holds the average of `\Processor(_Total)\% Processor Time`. That is CPU load, not
  idle time. Both values are low and spread widely between runs, so 3 runs do not show a real
  difference.
- `boot_seconds` reads event 100 of the Diagnostics-Performance log, which zardOS turns off, so it is
  null on zardOS. `boot_logon_seconds` measures the time from kernel start (Kernel-General 12) to the
  first user logon (Winlogon 7001), and it works on both systems.
- `discharge_mw` is null because a VM has no battery.

### Earlier runs (`*-v1-run*.json`)

The first set was measured before `9640cda` and has no `boot_logon_seconds`. On zardOS it was taken from
the same install. Medians:

- **stock:** 2216 MB, `boot_seconds` 49.0 s, 21.1 GB, 125 processes, 9.01% CPU.
- **zardOS:** 1843 MB, `boot_seconds` null, 16.8 GB, 106 processes, 5.33% CPU.

The same comparison holds: about 17% less RAM, about 4.3 GB less disk, and 19 fewer processes.

## Caveat: zardOS was measured without its first-logon apps

The zardOS VM has no `C:\ProgramData\zardOS\setup.log` and no tasks under `\zardOS\`. That means the
first-logon task from `SetupComplete.cmd` either was not created or did not run, so none of the 27 apps
in `config/rust-apps.json` were installed. These numbers describe the purged base image, not a finished
zardOS. Repeat phase C once first logon works.

## Bugs found while measuring

| Commit | Problem |
|---|---|
| `09ccc3f` | No zardOS ISO could install. The build deleted `Winre.wim`, and Windows 11 Setup stops with 0x80070003 when it cannot extract it. |
| `c0b8259` | `Measure-ZardOS`: `threads` reported the process count, and `boot_seconds` read a timestamp field, so it came back empty. |
| `7c46f70` | `Remove-ZOwned` aborted the build when the caller set `ErrorActionPreference=Stop`. |
| `2b57799` | On build 26300 the UCPD driver blocks writing `Policies\Microsoft\Dsh`. The build now removes the Widgets package instead. |
| `54930e4` | The build failed when `-OutputIso` pointed at a drive root, for example `D:\zardOS.iso`. |
| `9640cda` | `Measure-ZardOS` had no boot time on zardOS. Added `boot_logon_seconds`. |

## Phase D: zardOS-Update on the zardOS VM

Run on `ztest` as SYSTEM with `ZardOS-Update.ps1 -NoApps`. The VM uses the ISO from `54930e4`, and the
fixed scripts from `7c6668d` were copied into `C:\Windows\Setup\Scripts`.

| Check | Result |
|---|---|
| Restore point created | Yes: one `zardOS-Update` point per run (0 -> 6). |
| Cumulative update installs | Yes, after the fix: KB5143579 took the build from 26300.9457 to 26300.10251. .NET KB5137299, Defender, MSRT and an audio driver also report ResultCode 2. Before the fix every download failed with 0x80246007 / 0x80240034, because DoSvc was disabled. |
| Purge reapplied, without reboot | Yes, after the fix: it deleted OneDriveSetup.exe, GameBarPresenceWriter.exe, DeviceCensus.exe and wsqmcons.exe, which had survived the build because of `takeown /r` on files. |
| Purge reapplied, after reboot | Yes, after the fix: a binary planted as `wsqmcons.exe` was deleted by `\zardOS\PostUpdatePurge` at the next boot, and the task then removed itself. Before the fix the task was never created (schtasks "Invalid syntax"). This was tested by running the new block on its own, not a full script run that ends in a reboot. |
| App updates (winget/GitHub) | Not run: `-NoApps`, and the VM has no first-logon apps. |

### After the update (build 26300.10251)

| Check | Result |
|---|---|
| `DISM /Online /Cleanup-Image /ScanHealth` | **Fails: "The component store is repairable"** (exit 0, 3 corruptions). CBS.log names the 3 files as `CSI Payload Corrupt`: `img0.jpg`, `img0_1920x1200.jpg` and `img19_1920x1200.jpg`. These are the stock wallpapers that the build overwrites with the zardOS wallpaper (`cd789e6`). The purged binaries are not listed. The wallpaper has to be applied without replacing CBS-owned files. |
| IFEO redirects (taskmgr, notepad, calc) | First run on the updated system: no `Debugger` values, because `Setup-ZardOS.ps1` never ran at first logon. After running it by hand as `zt` (elevated, like the FirstLogon task), all three entries point through `C:\Windows\zardos-shim.exe`. **taskmgr.exe opens Argus** (process `argus` started). **notepad.exe and calc.exe open nothing visible:** they go through Alacritty (Edit and Kalker are terminal apps), and Alacritty exits 1 on this VM with "OpenGL error requesting shader version", because the virtual GPU has no OpenGL. Process-creation auditing (event 4688) shows every redirect fires: notepad.exe and calc.exe each start `zardos-shim.exe`, which starts `alacritty.exe`; taskmgr.exe starts `zardos-shim.exe`, which starts `argus.exe`. Edit and Kalker never start only because Alacritty dies before running them. A PC without OpenGL 3.3 (basic display driver, some VMs) would hit the same failure. `ouch` (cargo) failed to compile during setup. |
| Win+Shift+S | Works: the Snipping Tool capture bar opened (Microsoft.ScreenSketch 11.2307.64.0). The zardOS wallpaper and the zardOS-Update desktop shortcut are visible, so `SetupComplete.cmd` ran at least in part. |

## PLAN.md success criteria

Checked against the phase C medians above and the phase D run. PLAN.md section 6 sets the targets.

| Criterion | Target | Measured | Result |
|---|---|---|---|
| RAM used | <= 60% of stock | 1816 / 2181 MB = 83% | Fail |
| Processes | <= 60% of stock | 105 / 126 = 83% | Fail |
| Running services | <= 70% of stock | 75 / 84 = 89% | Fail |
| CPU load at idle | <= stock and < 1% | 5.80% vs 3.08% | Fail |
| Interrupts/s | <= stock | 1013 vs 1023 | Pass |
| Disk used after install | <= 70% of stock | 16.8 / 21.8 GB = 77% | Fail |
| Boot | <= stock | 9.6 s vs 12.5 s | Pass |
| `cargo build` / `7z b` on the Max plan | >= 100% of stock | not run | Not checked |
| Phase B checklist | all OK | partial: Win+Shift+S works, taskmgr reaches Argus, notepad/calc reach the shim but Alacritty has no OpenGL on the VM, first logon did not run Setup-ZardOS | Fail |
| Update + purge (phase D) | works and the next patch installs | one cumulative update installed and the purge reapplied; a second patch was not tried | Partial |

zardOS is lighter than stock on every footprint metric except CPU load, but it misses the PLAN.md
targets. The CPU result rests on 3 short runs with a wide spread. The image was measured without its
first-logon apps, so the gap may change once first logon works.

## First-logon fixes on ztest

Checked on `ztest` with the scripts from the commits below copied in by hand. The ISO was not rebuilt.

| Commit | Check | Result |
|---|---|---|
| `b151fc5` | FirstLogon task created as SYSTEM, then a reboot with autologon | Task registered (Users group, Highest). After the reboot, Setup-ZardOS started as `ZTEST\zt` 11 s after boot in an elevated window. |
| `216039c` | Wallpaper set at first logon instead of overwriting `img0.jpg` | The user's `Wallpaper` changed from `img0.jpg` to `zardos.jpg` (task result 0). |
| `236fc64` | Install loop for Arke and ouch, run as `ZTEST\zt` | No failures. Arke passes its SHA-256 check, and `ouch --version` prints 0.8.3 with its folder on the user's PATH. |
| - | Brave and ArtCraft Launcher started as `ZTEST\zt` | Both open. The launcher shows DeckCraft 0.20.0, GridCraft 0.20.0 and WordCraft 0.21.0 as installed. |

## Not run yet

- **Phase 2.1** (`Test-ZardOSImage`) on the rebuilt ISO.
- **Phase B** functional checklist: file associations and Win+E to Arke. Brave, ArtCraft, Win+Shift+S
  and the wallpaper are checked above.
- **notepad/calc redirects on real hardware** (Alacritty needs OpenGL).
- **A new ISO** with the fixes above, then a clean **DISM ScanHealth** and first logon running on a fresh
  install. The builder's work disk needs about 60 GB, and the host has 38 GB free.
- **Phase C with first-logon apps installed.**
