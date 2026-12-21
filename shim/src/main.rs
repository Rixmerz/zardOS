//! zardos-shim
//!
//! Windows lanza un "Debugger" de IFEO así:
//!     <Debugger> C:\Windows\System32\notepad.exe archivo.txt
//! Este shim recibe primero su propio destino y luego esa línea:
//!     zardos-shim.exe <destino> [args-del-destino...] -- <exe-original> [args...]
//! Descarta <exe-original> y lanza <exe-destino> [args...], sin ventana de consola propia.
#![cfg_attr(windows, windows_subsystem = "windows")]

use std::ffi::OsString;
use std::path::Path;
use std::process::{exit, Command};

/// Formato: <shim> <destino> [args-del-destino...] -- <exe-original> [args...]
/// Sin "--", todo lo que sigue al destino se trata como la línea de IFEO.
/// Devuelve (destino, argumentos finales) o None si falta el destino.
pub fn plan(args: &[OsString]) -> Option<(OsString, Vec<OsString>)> {
    let mut it = args.iter().skip(1); // argv[0] = el propio shim
    let target = it.next()?.clone();
    let rest: Vec<OsString> = it.cloned().collect();
    let (mut fixed, mut ifeo) = match rest.iter().position(|a| a == "--") {
        Some(i) => (rest[..i].to_vec(), rest[i + 1..].to_vec()),
        None => (Vec::new(), rest),
    };
    // Quitar el ejecutable original que antepone IFEO.
    let first_is_exe = ifeo
        .first()
        .and_then(|f| Path::new(f).extension().map(|e| e.eq_ignore_ascii_case("exe")))
        .unwrap_or(false);
    if first_is_exe {
        ifeo.remove(0);
    }
    fixed.append(&mut ifeo);
    Some((target, fixed))
}

fn main() {
    let args: Vec<OsString> = std::env::args_os().collect();
    let Some((target, rest)) = plan(&args) else {
        eprintln!("uso: zardos-shim <destino> [args...] -- <exe-original> [args...]");
        exit(2);
    };
    match Command::new(&target).args(&rest).spawn() {
        Ok(_) => exit(0),
        Err(e) => {
            eprintln!("zardos-shim: no se pudo lanzar {:?}: {e}", target);
            exit(1);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    fn v(s: &[&str]) -> Vec<OsString> { s.iter().map(OsString::from).collect() }

    #[test]
    fn descarta_exe_original() {
        let (t, r) = plan(&v(&["shim", "zed.exe", "C:\\Windows\\System32\\notepad.exe", "a.txt"])).unwrap();
        assert_eq!(t, "zed.exe");
        assert_eq!(r, v(&["a.txt"]));
    }
    #[test]
    fn sin_archivo() {
        let (_, r) = plan(&v(&["shim", "btm.exe", "C:\\Windows\\System32\\Taskmgr.exe", "/4"])).unwrap();
        assert_eq!(r, v(&["/4"]));
    }
    #[test]
    fn separador_y_mayusculas() {
        let (_, r) = plan(&v(&["shim", "zed.exe", "--", "NOTEPAD.EXE"])).unwrap();
        assert!(r.is_empty());
    }
    #[test]
    fn no_quita_archivos_normales() {
        let (_, r) = plan(&v(&["shim", "zed.exe", "notas.txt"])).unwrap();
        assert_eq!(r, v(&["notas.txt"]));
    }
    #[test]
    fn args_fijos_del_destino() {
        // IFEO: Debugger = shim wezterm.exe start C:\x\btm.exe --
        let (t, r) = plan(&v(&["shim", "wezterm.exe", "start", "C:\\x\\btm.exe", "--",
                                "C:\\Windows\\System32\\Taskmgr.exe"])).unwrap();
        assert_eq!(t, "wezterm.exe");
        assert_eq!(r, v(&["start", "C:\\x\\btm.exe"]));
    }
    #[test]
    fn notepad_con_separador() {
        let (_, r) = plan(&v(&["shim", "zed.exe", "--", "C:\\Windows\\notepad.exe", "C:\\a b\\x.txt"])).unwrap();
        assert_eq!(r, v(&["C:\\a b\\x.txt"]));
    }
    #[test]
    fn invalido() {
        assert!(plan(&v(&["shim"])).is_none());
    }
}
