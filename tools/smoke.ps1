# Installs Orchard on a real Windows desktop, opens it the way a person would,
# and checks that it takes over and gives everything back. Used by CI.
$ErrorActionPreference = 'Stop'
$shots = New-Item -ItemType Directory -Force shots
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
Add-Type @'
using System;
using System.Text;
using System.Runtime.InteropServices;
using System.Collections.Generic;
public static class Desk {
  public delegate bool Each(IntPtr h, IntPtr l);
  [StructLayout(LayoutKind.Sequential)] public struct Rect { public int Left, Top, Right, Bottom; }
  [DllImport("user32.dll")] static extern bool EnumWindows(Each e, IntPtr l);
  [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetClassName(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr h, out Rect r);
  [DllImport("user32.dll")] static extern bool SystemParametersInfo(uint a, uint b, ref Rect r, uint c);
  [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
  public static Rect WorkArea() { var r = new Rect(); SystemParametersInfo(0x30, 0, ref r, 0); return r; }
  static string Class(IntPtr h) { var s = new StringBuilder(200); GetClassName(h, s, 200); return s.ToString(); }
  static uint Pid(IntPtr h) { uint p; GetWindowThreadProcessId(h, out p); return p; }
  public static string[] Visible(uint pid) {
    var all = new List<string>();
    EnumWindows((h, l) => { Rect r; if (Pid(h) == pid && IsWindowVisible(h)) { GetWindowRect(h, out r);
      if (r.Right > r.Left && r.Bottom > r.Top) all.Add(string.Format("{0} {1},{2} {3}x{4}", Class(h), r.Left, r.Top, r.Right - r.Left, r.Bottom - r.Top)); } return true; }, IntPtr.Zero);
    return all.ToArray();
  }
  [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
  public static string FrontTitle() { var s = new StringBuilder(300); GetWindowText(GetForegroundWindow(), s, 300); return s.ToString(); }
  [DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
  [DllImport("user32.dll")] public static extern void mouse_event(uint f, uint x, uint y, uint d, UIntPtr e);
  public static void Click() { mouse_event(2, 0, 0, 0, UIntPtr.Zero); System.Threading.Thread.Sleep(60); mouse_event(4, 0, 0, 0, UIntPtr.Zero); }
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr PostMessage(IntPtr h, uint m, IntPtr w, IntPtr l);
  public static void CloseTitled(uint pid, string title) {
    EnumWindows((h, l) => { var s = new StringBuilder(300); GetWindowText(h, s, 300); if (Pid(h) == pid && s.ToString() == title) PostMessage(h, 0x10, IntPtr.Zero, IntPtr.Zero); return true; }, IntPtr.Zero);
  }
  public static bool TaskbarShows(uint notPid) {
    bool shows = false;
    EnumWindows((h, l) => { if (Class(h) == "Shell_TrayWnd" && Pid(h) != notPid && IsWindowVisible(h)) shows = true; return true; }, IntPtr.Zero);
    return shows;
  }
}
'@
[void][Desk]::SetProcessDPIAware()

function Shot($name) {
  $b = [System.Windows.Forms.SystemInformation]::VirtualScreen
  $img = New-Object System.Drawing.Bitmap $b.Width, $b.Height
  $g = [System.Drawing.Graphics]::FromImage($img)
  $g.CopyFromScreen($b.Location, [System.Drawing.Point]::Empty, $b.Size)
  $img.Save("$shots\$name.png")
  $g.Dispose(); $img.Dispose()
}
$script:failed = 0
function Check($what, $ok, $detail = '') {
  if ($ok) { Write-Host "PASS  $what" } else { Write-Host "::error::FAIL  $what $detail"; $script:failed++ }
}
# Several ordinary characters are commands to SendKeys unless they're in braces.
function TypeLine($text) { [System.Windows.Forms.SendKeys]::SendWait(($text -replace '[+^%~(){}\[\]]', '{$0}') + '{ENTER}') }
function Ours($id) { @([Desk]::Visible($id) -match '^Tauri Window') }
# Menu bar flush with the top of the screen, dock flush with the bottom.
function Settled($id) {
  $b = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
  $all = Ours $id
  $dock = $all | ForEach-Object { if ($_ -match ' 0,(\d+) (\d+)x(\d+)$' -and [int]$matches[1] -gt 0) { [int]$matches[1] + [int]$matches[3] } }
  ($all -match " 0,0 $($b.Width)x").Count -eq 1 -and $dock -contains $b.Height
}
function Wait-Until($seconds, $test) {
  $end = (Get-Date).AddSeconds($seconds)
  while ((Get-Date) -lt $end) { if (& $test) { return $true }; Start-Sleep -Milliseconds 300 }
  return $false
}

$before = [Desk]::WorkArea()
$hadTaskbar = [Desk]::TaskbarShows(0)
Write-Host "Screen $([System.Windows.Forms.Screen]::PrimaryScreen.Bounds), work area $($before.Top) to $($before.Bottom), taskbar showing: $hadTaskbar"
Shot '1-before'

$setup = Get-ChildItem target\release\bundle\nsis\*-setup.exe | Select-Object -First 1
$p = Start-Process $setup.FullName '/S' -PassThru -Wait
Check 'installs quietly' ($p.ExitCode -eq 0) "exit $($p.ExitCode)"
$exe = "$env:LOCALAPPDATA\Orchard\orchard.exe"
Check 'program is in place' (Test-Path $exe)

# First run: the bars, plus the Welcome page.
$app = Start-Process $exe -PassThru
$up = Wait-Until 45 { (Ours $app.Id).Count -ge 4 }
Start-Sleep 5
$windows = [Desk]::Visible($app.Id)
$windows | ForEach-Object { Write-Host "      window: $_" }
Shot '2-first-run'
Check 'stays running' (-not $app.HasExited) "exit $($app.ExitCode)"
Check 'menu bar, dock, island and Welcome are up' $up "$($windows.Count) windows"
Check 'menu bar and dock sit at the screen edges' (Settled $app.Id)
$now = [Desk]::WorkArea()
Check 'maximized windows clear the menu bar and use the hidden dock''s space' ($now.Top -ge 30 -and $now.Bottom -eq [System.Windows.Forms.Screen]::PrimaryScreen.Bounds.Bottom) "work area $($now.Top) to $($now.Bottom)"
if ($hadTaskbar) { Check 'Windows taskbar is hidden' (-not [Desk]::TaskbarShows($app.Id)) }

# A maximized app shows whether the reserved space and window buttons work.
$note = Start-Process notepad -WindowStyle Maximized -PassThru
Start-Sleep 5
Shot '3-with-an-app'
Stop-Process $note -Force -ErrorAction SilentlyContinue

# Close the window, the way its red button does, then open Orchard again.
[Desk]::CloseTitled($app.Id, 'System Settings')
Start-Sleep 4
Check 'keeps running after its window is closed' (-not $app.HasExited -and (Ours $app.Id).Count -eq 3) "exited: $($app.HasExited), $((Ours $app.Id).Count) windows"
foreach ($round in 1..2) {
  $again = Start-Process $exe -PassThru
  $shown = Wait-Until 20 { (Ours $app.Id).Count -eq 4 }
  Start-Sleep 2
  Shot "2-reopened-$round"
  Check "opening it again brings the window back ($round)" $shown "first copy exited: $($app.HasExited), $((Ours $app.Id).Count) windows, second copy exited: $($again.HasExited)"
  [Desk]::CloseTitled($app.Id, 'System Settings')
  Start-Sleep 3
}
# This machine runs everything as administrator. An ordinary double click has to
# get through to an Orchard started that way.
runas /trustlevel:0x20000 "$exe" | Out-Null
$shown = Wait-Until 20 { (Ours $app.Id).Count -eq 4 }
Check 'an ordinary launch reaches one run as administrator' $shown "$((Ours $app.Id).Count) windows"
[Desk]::CloseTitled($app.Id, 'System Settings')
Start-Sleep 3

# A copy that got stuck while starting must not block the next one.
$log = "$env:APPDATA\app.orchard.desktop\start.log"
Check 'start log says it came up' ((Get-Content $log) -contains 'up')
Set-Content $log "Orchard`nopening windows"
(Get-Item $log).LastWriteTime = (Get-Date).AddMinutes(-2)
$stuck = $app
$app = Start-Process $exe -PassThru
Check 'a stuck copy is replaced by a working one' ((Wait-Until 45 { $stuck.HasExited -and (Ours $app.Id).Count -ge 3 }) -and -not $app.HasExited)
Start-Sleep 4

# Pull the plug. The helper has to put the taskbar back by itself.
Stop-Process -Id $app.Id -Force
if ($hadTaskbar) { Check 'taskbar returns after a crash' (Wait-Until 15 { [Desk]::TaskbarShows(0) }) }
$back = Wait-Until 15 { $w = [Desk]::WorkArea(); $w.Top -eq $before.Top -and $w.Bottom -eq $before.Bottom }
$w = [Desk]::WorkArea()
Check 'screen space returns after a crash' $back "work area $($w.Top) to $($w.Bottom)"

# Booting: start-up screen first, then the wallpaper with no window open.
$app = Start-Process $exe '--login' -PassThru
$curtain = Wait-Until 10 { [Desk]::Visible($app.Id) -match 'OrchardCurtain' }
Shot '4-start-up-screen'
Check 'start-up screen shows at sign-in' $curtain
Check 'start-up screen leaves' (Wait-Until 20 { -not ([Desk]::Visible($app.Id) -match 'OrchardCurtain') })
Start-Sleep 4
Shot '5-home-screen'
$windows = [Desk]::Visible($app.Id)
$windows | ForEach-Object { Write-Host "      window: $_" }
Check 'boots to the wallpaper, not Settings' ((Ours $app.Id).Count -eq 3) "$((Ours $app.Id).Count) windows"
Check 'menu bar and dock sit at the screen edges after booting' (Settled $app.Id)

# A real mouse over the dock and the island. Neither may vanish.
$b = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
foreach ($spot in @('dock', ($b.Height - 1)), @('island', 12)) {
  foreach ($nudge in 0..5) { [void][Desk]::SetCursorPos([int]($b.Width / 2) + $nudge * 6, $spot[1]); Start-Sleep -Milliseconds 120 }
  # Look before the self-repair could cover for it, and again once settled.
  $quick = (Ours $app.Id).Count
  Start-Sleep 1
  Shot "5-hover-$($spot[0])"
  Check "the $($spot[0]) stays when the mouse is on it" ($quick -eq 3 -and (Ours $app.Id).Count -eq 3) "$quick then $((Ours $app.Id).Count) windows"
}
[void][Desk]::SetCursorPos(300, 300)
Start-Sleep 1
Stop-Process -Id $app.Id -Force
Start-Sleep 3

$p = Start-Process "$env:LOCALAPPDATA\Orchard\uninstall.exe" '/S' -PassThru -Wait
Check 'uninstalls' (Wait-Until 20 { -not (Test-Path $exe) })
Shot '6-after'

# A debug build lets the test reach inside its pages. The real one doesn't.
Start-Sleep 3
$env:ORCHARD_INSPECT_PORT = '9333'
$app = Start-Process target\debug\orchard.exe '--login' -PassThru -NoNewWindow
Check 'debug build opens' (Wait-Until 45 { (Ours $app.Id).Count -ge 3 })
Start-Sleep 5
# The dock is hidden until the mouse rests on the bottom edge.
Check 'the dock starts hidden' ((node tools/smoke.mjs away) -eq 'true')
[void][Desk]::SetCursorPos(500, [System.Windows.Forms.Screen]::PrimaryScreen.Bounds.Height - 1)
Start-Sleep 2
Check 'the dock comes up at the bottom edge' ((node tools/smoke.mjs away) -eq 'false')
Shot '6-dock-up'
# Icons shift as they grow, so home in on it the way a hand would.
foreach ($try in 1..5) {
  $at = (node tools/smoke.mjs where) -split ' '
  [void][Desk]::SetCursorPos([int]$at[0], [int]$at[1])
  Start-Sleep -Milliseconds 700
}
[Desk]::Click()
Start-Sleep 2
Shot '6-clicked-launchpad'
Check 'a real click on the dock works' ((Ours $app.Id).Count -eq 4) "$((Ours $app.Id).Count) windows, clicked $at"
[System.Windows.Forms.SendKeys]::SendWait('{ESC}')
[void][Desk]::SetCursorPos(300, 300)
Start-Sleep 2
Check 'the dock hides again' ((node tools/smoke.mjs away) -eq 'true')

# Terminals opened from Orchard have to behave like any other. This variable is
# set after Orchard started, the way an installer adds a new command to PATH.
[Environment]::SetEnvironmentVariable('ORCHARD_FRESH', 'yes', 'User')
$terminals = @{
  cmd = @{ path = 'C:\Windows\System32\cmd.exe'; title = 'cmd.exe'; type = 'echo %ORCHARD_FRESH% %CD% > "OUT"' }
  powershell = @{ path = 'C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe'; title = 'powershell'; type = '"$env:ORCHARD_FRESH $PWD" | Out-File -Encoding ascii "OUT"' }
}
foreach ($name in $terminals.Keys) {
  $t = $terminals[$name]
  $out = Join-Path $env:TEMP "orchard-$name.txt"
  Remove-Item $out -ErrorAction SilentlyContinue
  node tools/smoke.mjs launch "exe:$($t.path)"
  # Only type once the new window is really in front.
  $front = Wait-Until 15 { [Desk]::FrontTitle() -match $t.title }
  Start-Sleep 2
  Shot "8-$name"
  if ($front) { TypeLine $t.type.Replace('OUT', $out) }
  [void](Wait-Until 10 { (Test-Path $out) -and (Get-Item $out).Length -gt 0 })
  $said = if (Test-Path $out) { (Get-Content $out -Raw).Trim() } else { "nothing, with '$([Desk]::FrontTitle())' in front" }
  Check "$name opens from Orchard, runs commands, and sees new settings" ($said -eq "yes $env:USERPROFILE") "got: $said"
  if ($front) { TypeLine 'exit' }
  Start-Sleep 1
}

foreach ($step in 'weather', 'spotlight', 'control', 'launchpad', 'apps') {
  node tools/smoke.mjs $step
  Check "in the app: $step" ($LASTEXITCODE -eq 0)
  Start-Sleep 2
  Shot "7-$step"
}

# Quit properly, then open it again, twice.
foreach ($round in 1..2) {
  node tools/smoke.mjs quit
  Check "quits completely ($round)" (Wait-Until 10 { $app.HasExited })
  if ($hadTaskbar) { Check "taskbar returns after quitting ($round)" (Wait-Until 10 { [Desk]::TaskbarShows(0) }) }
  Get-Content "$env:APPDATA\app.orchard.desktop\start.log" | ForEach-Object { Write-Host "      log: $_" }
  $app = Start-Process target\debug\orchard.exe -PassThru -NoNewWindow
  Check "opens again after quitting ($round)" ((Wait-Until 45 { (Ours $app.Id).Count -ge 3 }) -and -not $app.HasExited) "exited: $($app.HasExited)"
  Start-Sleep 4
}
Stop-Process -Id $app.Id -Force

if ($script:failed) { Write-Host "$($script:failed) checks failed"; exit 1 }
