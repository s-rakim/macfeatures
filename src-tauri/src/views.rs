//! Our own windows: where they sit, when they show, which parts take clicks.

use crate::win::{hwnd, input, raw, taskbar, tracker};
use crate::{app, emit_to, shared};
use serde_json::{json, Value};
use std::collections::HashMap;
use std::sync::Mutex;
use std::time::{Duration, Instant};
use tauri::{Manager, PhysicalPosition, PhysicalSize, WebviewUrl, WebviewWindow, WebviewWindowBuilder};
use windows::Win32::Foundation::RECT;
use windows::Win32::UI::WindowsAndMessaging::{ShowWindow, SW_HIDE, SW_SHOWNOACTIVATE};

pub const MENUBAR: f64 = 32.0;
const ISLAND: (f64, f64) = (620.0, 260.0);
/// Mostly empty windows that float over other apps.
pub const FLOATING: [&str; 2] = ["dock", "island"];
const BARS: [&str; 3] = ["menubar", "dock", "island"];
/// Windows that close as soon as you click somewhere else.
pub const FLEETING: [&str; 3] = ["popover", "spotlight", "launchpad"];

#[derive(Clone, Copy, Default, PartialEq)]
pub struct Screen {
    pub x: i32,
    pub y: i32,
    pub w: u32,
    pub h: u32,
    pub scale: f64,
}

#[derive(Default)]
struct Place {
    x: i32,
    y: i32,
    hits: Vec<[f64; 4]>,
}

static SCREEN: Mutex<Option<Screen>> = Mutex::new(None);
static PLACES: Mutex<Option<HashMap<String, Place>>> = Mutex::new(None);
static CLOSED: Mutex<Option<(String, Instant)>> = Mutex::new(None);

pub fn screen() -> Screen {
    SCREEN.lock().unwrap().unwrap_or(Screen { w: 1920, h: 1080, scale: 1.0, ..Default::default() })
}

fn window(label: &str) -> Option<WebviewWindow> {
    app().get_webview_window(label)
}

fn handle(label: &str) -> Option<isize> {
    window(label)?.hwnd().ok().map(|h| h.0 as isize)
}

pub fn create() -> tauri::Result<()> {
    for label in ["menubar", "dock", "island", "popover", "spotlight", "launchpad"] {
        let bar = BARS.contains(&label);
        WebviewWindowBuilder::new(app(), label, WebviewUrl::App(format!("{label}.html").into()))
            .title("Orchard")
            .decorations(false)
            .transparent(true)
            .shadow(false)
            .resizable(false)
            .skip_taskbar(true)
            .always_on_top(true)
            .visible(false)
            .focused(false)
            .focusable(!bar)
            .build()?;
    }
    Ok(())
}

/// Places everything for the current screen and settings.
pub fn layout() {
    let Some(monitor) = window("menubar").and_then(|w| w.primary_monitor().ok().flatten()) else { return };
    let (at, size, scale) = (monitor.position(), monitor.size(), monitor.scale_factor());
    let s = Screen { x: at.x, y: at.y, w: size.width, h: size.height, scale };
    *SCREEN.lock().unwrap() = Some(s);
    let settings = shared().settings.lock().unwrap().clone();
    let px = |v: f64| (v * scale).round() as i32;
    let dock_h = px(settings.dock.magnified.max(settings.dock.size) as f64 + 96.0);
    place("menubar", s.x, s.y, s.w as i32, px(MENUBAR));
    place("dock", s.x, s.y + s.h as i32 - dock_h, s.w as i32, dock_h);
    place("island", s.x + (s.w as i32 - px(ISLAND.0)) / 2, s.y, px(ISLAND.0), px(ISLAND.1));
    place("launchpad", s.x, s.y, s.w as i32, s.h as i32);
    let (sw, sh) = (px(760.0), px(560.0));
    place("spotlight", s.x + (s.w as i32 - sw) / 2, s.y + (s.h as f64 * 0.16) as i32, sw, sh);

    let whole = RECT { left: s.x, top: s.y, right: s.x + s.w as i32, bottom: s.y + s.h as i32 };
    if let Some(h) = handle("menubar") {
        taskbar::reserve(h, true, whole, px(MENUBAR));
    }
    if let Some(h) = handle("dock") {
        if settings.dock.autohide {
            taskbar::release(h);
        } else {
            taskbar::reserve(h, false, whole, px(settings.dock.size as f64 + 26.0));
        }
    }
    crate::emit("screen", json!({ "w": s.w as f64 / scale, "h": s.h as f64 / scale }));
}

fn place(label: &str, x: i32, y: i32, w: i32, h: i32) {
    if let Some(win) = window(label) {
        let _ = win.set_size(PhysicalSize::new(w.max(1) as u32, h.max(1) as u32));
        let _ = win.set_position(PhysicalPosition::new(x, y));
    }
    let mut places = PLACES.lock().unwrap();
    let p = places.get_or_insert_default().entry(label.into()).or_default();
    (p.x, p.y) = (x, y);
}

/// Lays everything out again if the resolution or scaling changed.
pub fn follow_screen() {
    let Some(m) = window("menubar").and_then(|w| w.primary_monitor().ok().flatten()) else { return };
    let now = Screen { x: m.position().x, y: m.position().y, w: m.size().width, h: m.size().height, scale: m.scale_factor() };
    if now != screen() {
        layout();
    }
}

pub fn set_bars_visible(on: bool) {
    let island = shared().settings.lock().unwrap().island.enabled;
    for label in BARS {
        let show = on && (label != "island" || island);
        if let Some(h) = handle(label) {
            let _ = unsafe { ShowWindow(hwnd(h), if show { SW_SHOWNOACTIVATE } else { SW_HIDE }) };
        }
    }
}

pub fn set_hits(label: &str, rects: Vec<[f64; 4]>) {
    PLACES.lock().unwrap().get_or_insert_default().entry(label.into()).or_default().hits = rects;
}

pub fn hits(label: &str, x: i32, y: i32) -> bool {
    let scale = screen().scale;
    let places = PLACES.lock().unwrap();
    let Some(p) = places.as_ref().and_then(|p| p.get(label)) else { return false };
    let (x, y) = ((x - p.x) as f64 / scale, (y - p.y) as f64 / scale);
    p.hits.iter().any(|[l, t, w, h]| x >= *l && x < l + w && y >= *t && y < t + h)
}

pub fn click_through(label: &str, on: bool) {
    if let Some(w) = window(label) {
        let _ = w.set_ignore_cursor_events(on);
    }
    if on {
        // The page never sees the pointer leave once clicks pass through it.
        emit_to(label, "leave", ());
    }
}

/// 0 top left, 1 top right, 2 bottom left, 3 bottom right.
pub fn corner_at(x: i32, y: i32) -> Option<usize> {
    let s = screen();
    let (l, r) = (x <= s.x + 1, x >= s.x + s.w as i32 - 2);
    let (t, b) = (y <= s.y + 1, y >= s.y + s.h as i32 - 2);
    match (l, r, t, b) {
        (true, _, true, _) => Some(0),
        (_, true, true, _) => Some(1),
        (true, _, _, true) => Some(2),
        (_, true, _, true) => Some(3),
        _ => None,
    }
}

pub fn run_corner(action: &str) {
    match action {
        "mission" => input::chord("win+tab"),
        "desktop" => input::chord("win+d"),
        "launchpad" => toggle("launchpad"),
        "lock" => drop(crate::win::system::power("lock")),
        _ => {}
    }
}

/// Asks the popover page to draw something. It measures itself, then calls
/// `popover_show` with the size it needs.
pub fn open_popover(kind: String, anchor: Value) {
    let just_closed = CLOSED.lock().unwrap().take().is_some_and(|(k, at)| k == kind && at.elapsed() < Duration::from_millis(250));
    let same = shared().popover.lock().unwrap().as_ref() == Some(&kind);
    if just_closed || same {
        return close("popover");
    }
    *shared().popover.lock().unwrap() = Some(kind.clone());
    crate::emit("popover", json!({ "kind": kind, "anchor": anchor }));
}

pub fn show_popover(x: f64, y: f64, w: f64, h: f64) {
    if shared().popover.lock().unwrap().is_none() {
        return;
    }
    let s = screen();
    let px = |v: f64| (v * s.scale).round() as i32;
    let left = px(x).clamp(0, (s.w as i32 - px(w)).max(0));
    place("popover", s.x + left, s.y + px(y).max(0), px(w), px(h));
    show("popover");
}

pub fn show(label: &str) {
    if let Some(w) = window(label) {
        let _ = w.show();
        if let Ok(h) = w.hwnd() {
            tracker::activate(hwnd(h.0 as isize));
        }
        let _ = w.set_focus();
        emit_to(label, "shown", ());
    }
}

pub fn close(label: &str) {
    if label == "popover" {
        if let Some(kind) = shared().popover.lock().unwrap().take() {
            *CLOSED.lock().unwrap() = Some((kind, Instant::now()));
            crate::emit("popover-closed", ());
        }
    }
    if let Some(w) = window(label) {
        if w.is_visible().unwrap_or(false) {
            let _ = w.hide();
            emit_to(label, "hidden", ());
        }
    }
}

/// Closes and hands the keyboard back to whatever app was in use.
pub fn dismiss(label: &str) {
    close(label);
    let front = tracker::front();
    if raw(front) != 0 {
        tracker::activate(front);
    }
}

pub fn toggle(label: &str) {
    if window(label).is_some_and(|w| w.is_visible().unwrap_or(false)) {
        dismiss(label);
    } else {
        show(label);
    }
}

pub fn open_settings(pane: &str) {
    if let Some(w) = window("settings") {
        emit_to("settings", "pane", pane);
        let _ = w.unminimize();
        let _ = w.show();
        let _ = w.set_focus();
        return;
    }
    let pane = pane.to_string();
    // Building a window from a command would deadlock the event loop on Windows.
    std::thread::spawn(move || {
        let url = WebviewUrl::App(format!("settings.html#{pane}").into());
        let built = WebviewWindowBuilder::new(app(), "settings", url)
            .title("System Settings")
            .decorations(false)
            .transparent(true)
            .shadow(true)
            .inner_size(860.0, 640.0)
            .min_inner_size(720.0, 480.0)
            .center()
            .build();
        if let Ok(w) = built {
            let _ = w.set_focus();
        }
    });
}
