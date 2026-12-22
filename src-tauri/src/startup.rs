//! Notes how far starting up got, and says so out loud if it goes wrong.
//! Without this a failed start looks like nothing happening at all.

use crate::win::wide;
use std::path::PathBuf;
use std::sync::atomic::{AtomicBool, Ordering::SeqCst};
use std::sync::Mutex;
use std::time::Duration;
use windows::Win32::UI::WindowsAndMessaging::{MessageBoxW, MB_ICONERROR, MB_SETFOREGROUND, MB_TOPMOST};

static STEP: Mutex<String> = Mutex::new(String::new());
static UP: AtomicBool = AtomicBool::new(false);
static TOLD: AtomicBool = AtomicBool::new(false);

fn log_file() -> Option<PathBuf> {
    Some(crate::early_dir()?.join("start.log"))
}

fn write(line: &str, fresh: bool) {
    use std::io::Write;
    let Some(path) = log_file() else { return };
    let _ = path.parent().map(std::fs::create_dir_all);
    let file = std::fs::OpenOptions::new().create(true).write(true).append(!fresh).truncate(fresh).open(path);
    if let Ok(mut f) = file {
        let _ = writeln!(f, "{line}");
    }
}

pub fn begin() {
    write(&format!("Orchard {}", env!("CARGO_PKG_VERSION")), true);
    std::panic::set_hook(Box::new(|info| {
        write(&format!("failed: {info}"), false);
        // Once it's running, one thread failing isn't worth interrupting anyone.
        if !UP.load(SeqCst) {
            tell(&info.to_string());
        }
    }));
    std::thread::spawn(|| {
        std::thread::sleep(Duration::from_secs(40));
        if !UP.load(SeqCst) {
            write("still not up after 40 seconds", false);
            tell("It stopped responding.");
        }
    });
}

pub fn step(name: &str) {
    write(name, false);
    *STEP.lock().unwrap_or_else(|e| e.into_inner()) = name.into();
}

pub fn done() {
    UP.store(true, SeqCst);
    write("up", false);
}

fn tell(what: &str) {
    if TOLD.swap(true, SeqCst) {
        return;
    }
    let step = STEP.try_lock().map(|s| s.clone()).unwrap_or_default();
    let log = log_file().map(|p| p.display().to_string()).unwrap_or_default();
    let text = format!(
        "Orchard couldn’t start. It got as far as: {step}.\n\n{what}\n\nIf another dock or taskbar app is running, quit it and try again.\n\nDetails are in {log}"
    );
    unsafe { MessageBoxW(None, wide(text).ptr(), wide("Orchard").ptr(), MB_ICONERROR | MB_TOPMOST | MB_SETFOREGROUND) };
}
