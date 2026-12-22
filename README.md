# Orchard

A Mac-style desktop for Windows 10 and 11. It runs over your real apps: dock, menu bar, Dynamic Island, Spotlight, Launchpad, Control Center, weather, and red, yellow and green window buttons. Your files, apps and settings stay where they are.

![Orchard in light mode](docs/light.jpg)

## Install

1. Download `Orchard_1.0.0_x64-setup.exe` and run it.
2. Windows will say it doesn't recognize the publisher, because the installer isn't signed. Choose **More info**, then **Run anyway**.

Quit from the tree menu in the top left, or press **Ctrl Alt Shift Q** at any time. The taskbar and your original colors come back. If Orchard ever crashes, a small helper puts the taskbar back for you.

## What it does

**Dock.** Stays out of the way until you move the mouse to the bottom of the screen (or always there, if you prefer). Magnifies under the pointer, bounces apps while they open, and marks the ones running. Drag icons to rearrange them, or drag one up and off to remove it. Right-click for windows and options. The weather sits at the right-hand end.

**Menu bar.** The front app's name, with File, Edit, View and Window menus that send the usual shortcuts to it. Weather, battery, network, Spotlight, Control Center and the clock are on the right. 
**Hidden apps.** Apps that run in the background, like chat, cloud sync and game launchers, sit behind an arrow in the menu bar. Click one to open it, or right-click for its own menu. Favorites can stay in the menu bar for good.

**Dynamic Island.** Shows what's playing from any app that uses media keys, plus volume, charging and timers. Point at it to open it. It comes as a notch or a floating pill.

**Spotlight.** Alt Space. Finds apps and files, does sums, starts timers (`timer 10`) and runs commands such as Dark Mode or Lock Screen.

**Weather.** Add as many places as you like in System Settings > Weather. The first one shows in the dock and menu bar.

**Home screen.** Turn on **Make Orchard my home screen** in System Settings and signing in takes you to a short start-up screen and then your wallpaper with the dock, menu bar and island. No windows open.

**Your colors.** Pick an accent and light or dark mode, and Windows apps follow. App icons can be default, dark, clear or tinted. In System Settings > Customize Apps, any app can have its own name, picture or symbol, background and icon color.

![Customizing an app in dark mode](docs/dark.jpg)

## Good to know

- The dock and menu bar appear on your main display only.
- Window buttons sit on the right, where Windows puts them, and only on the front window. Apps with unusual title bars keep their own.
- PowerShell, Command Prompt and other terminals work exactly as before. Orchard leaves their keys alone, and Edit > Copy there never sends the Ctrl C that stops a command.
- The File, Edit and View menus send standard shortcuts, so they do whatever the app does with those keys.
- Apps running as administrator ignore clicks and shortcuts from Orchard. Windows blocks that on purpose.
- Weather comes from [Open-Meteo](https://open-meteo.com/), free for non-commercial use. It gets each place's position to about a kilometer. Nothing else leaves your PC, apart from web searches you choose to run.

## Build it yourself

You need [Rust](https://rustup.rs) and [Node](https://nodejs.org) on Windows.

```bash
npx @tauri-apps/cli@2 build
```

The installer lands in `target/release/bundle/nsis`.

GitHub does the same on every push. Publish a release on the Releases page with a tag like `v1.2.0`, and the installer is built with that version and attached a few minutes later. To attach it to a release that's already out, use **Actions > Build > Run workflow**.

Run the tests with `cargo test`. The ones that drive a real desktop open Notepad and only run when asked:

```bash
cargo test -p orchard -- --ignored --test-threads=1
```

To work on the interface without Windows, serve the `ui` folder and open `dev/preview.html`. It runs on made-up data.

| Folder | What's in it |
| --- | --- |
| `ui` | The interface: plain HTML, CSS and JavaScript, no build step |
| `src-tauri` | Everything that talks to Windows |
| `core` | Settings, search, sums, color and icon logic, with no Windows code |
| `tools` | Draws the app icon |

The Inter typeface is included under the [SIL Open Font License](ui/fonts/LICENSE-Inter.txt).
