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
$up = Wait-Until 45 { ([Desk]::Visible($app.Id) | Measure-Object).Count -ge 4 }
Start-Sleep 5
$windows = [Desk]::Visible($app.Id)
$windows | ForEach-Object { Write-Host "      window: $_" }
Shot '2-first-run'
Check 'stays running' (-not $app.HasExited) "exit $($app.ExitCode)"
Check 'menu bar, dock, island and Welcome are up' $up "$($windows.Count) windows"
$now = [Desk]::WorkArea()
Check 'maximized windows will clear the menu bar and dock' ($now.Top -ge 30 -and $now.Bottom -lt [System.Windows.Forms.Screen]::PrimaryScreen.Bounds.Bottom - 40) "work area $($now.Top) to $($now.Bottom)"
if ($hadTaskbar) { Check 'Windows taskbar is hidden' (-not [Desk]::TaskbarShows($app.Id)) }

# A maximized app shows whether the reserved space and window buttons work.
$note = Start-Process notepad -WindowStyle Maximized -PassThru
Start-Sleep 5
Shot '3-with-an-app'
Stop-Process $note -Force -ErrorAction SilentlyContinue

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
Check 'boots to the wallpaper, not Settings' ($windows.Count -eq 3) "$($windows.Count) windows"
Stop-Process -Id $app.Id -Force
Start-Sleep 3

$p = Start-Process "$env:LOCALAPPDATA\Orchard\uninstall.exe" '/S' -PassThru -Wait
Check 'uninstalls' (Wait-Until 20 { -not (Test-Path $exe) })
Shot '6-after'
if ($script:failed) { Write-Host "$($script:failed) checks failed"; exit 1 }
