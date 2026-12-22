pub mod apps;
pub mod audio;
pub mod curtain;
pub mod display;
pub mod input;
pub mod lights;
pub mod media;
pub mod system;
pub mod taskbar;
pub mod theme;
pub mod tracker;
pub mod tray;
pub mod weather;

use windows::core::{PCWSTR, PWSTR};
use windows::Win32::Foundation::HWND;
use windows::Win32::System::Com::{CoInitializeEx, CoTaskMemFree, COINIT_APARTMENTTHREADED, COINIT_MULTITHREADED};

/// A string Windows can read. Keep it alive for as long as the pointer is used.
pub struct Wide(Vec<u16>);

impl Wide {
    pub fn ptr(&self) -> PCWSTR {
        PCWSTR(self.0.as_ptr())
    }
}

pub fn wide(s: impl AsRef<std::ffi::OsStr>) -> Wide {
    use std::os::windows::ffi::OsStrExt;
    Wide(s.as_ref().encode_wide().chain([0]).collect())
}

pub fn hwnd(raw: isize) -> HWND {
    HWND(raw as *mut _)
}

pub fn raw(h: HWND) -> isize {
    h.0 as isize
}

/// Reads and frees a string the shell allocated for us.
pub unsafe fn take(p: PWSTR) -> String {
    let s = p.to_string().unwrap_or_default();
    CoTaskMemFree(Some(p.0 as *const _));
    s
}

/// Windows stops ordinary programs messaging one run as administrator. If that's
/// how Orchard was started, let through the messages others need to send us.
pub fn hear_everyone(h: HWND) {
    use windows::Win32::UI::WindowsAndMessaging::{ChangeWindowMessageFilterEx, MSGFLT_ALLOW, WM_COPYDATA};
    let _ = unsafe { ChangeWindowMessageFilterEx(h, WM_COPYDATA, MSGFLT_ALLOW, None) };
}

/// The shell wants COM on whichever thread calls it. Repeat calls are free.
pub fn com() {
    let _ = unsafe { CoInitializeEx(None, COINIT_APARTMENTTHREADED) };
}

/// For threads that only wait on WinRT calls and never touch the shell.
pub fn com_mta() {
    let _ = unsafe { CoInitializeEx(None, COINIT_MULTITHREADED) };
}
