# Installs the app and uses it like a person would, taking pictures: Tests\ui.ps1 <setup.exe> <folder for the pictures>
# It changes the desktop of the PC it runs on: meant for the GitHub runners.
param([string]$Setup, [string]$Out)
$ErrorActionPreference = "Stop"
Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes, System.Drawing, System.Windows.Forms
Add-Type @"
using System; using System.Runtime.InteropServices;
public static class U {
  [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
  [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int c);
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
}
"@
[U]::SetProcessDPIAware() | Out-Null
New-Item $Out -ItemType Directory -Force | Out-Null
$log = "$env:LOCALAPPDATA\VWallpaper\log.txt"
$failures = 0
$A = [Windows.Automation.AutomationElement]; $P = [Windows.Automation.PropertyCondition]; $T = [Windows.Automation.TreeScope]

function Shot($name) {
  $b = [Windows.Forms.SystemInformation]::VirtualScreen
  $bmp = New-Object Drawing.Bitmap $b.Width, $b.Height
  $g = [Drawing.Graphics]::FromImage($bmp); $g.CopyFromScreen($b.Location, [Drawing.Point]::Empty, $b.Size)
  $bmp.Save("$Out\$name.png"); $g.Dispose()
  # Average color of the top left area, where nothing else is drawn, to tell whether the wallpaper changed.
  $r = 0; $n = 0; for ($x = 300; $x -lt 900; $x += 40) { for ($y = 100; $y -lt 600; $y += 40) { $c = $bmp.GetPixel($x, $y); $r += "$($c.R),$($c.G),$($c.B);".GetHashCode() % 1000; $n++ } }
  $bmp.Dispose(); return $r
}
function Check($what, [scriptblock]$test, $seconds = 20) {
  for ($i = 0; $i -lt $seconds * 2; $i++) { if (& $test) { "ok    $what" | Out-Host; return }; Start-Sleep -Milliseconds 500 }
  "FAIL  $what" | Out-Host; $script:failures++
}
function LogHas($text) { (Test-Path $log) -and [bool](Select-String -Path $log -Pattern $text -Quiet) }
function LogCount($text) { @(Select-String -Path $log -Pattern $text).Count }
function Win { $A::RootElement.FindFirst($T::Children, (New-Object Windows.Automation.PropertyCondition $A::NameProperty, "VWallpaper")) }
function Find($name, $root = (Win)) { $root.FindFirst($T::Descendants, (New-Object Windows.Automation.AndCondition (New-Object Windows.Automation.PropertyCondition $A::NameProperty, $name), (New-Object Windows.Automation.PropertyCondition $A::IsEnabledProperty, $true))) }
function Press($name) { $e = Find $name; if (-not $e) { throw "No '$name'" }; $e.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke() }
function State($how) { [U]::ShowWindow([IntPtr](Win).Current.NativeWindowHandle, $how) | Out-Null }

try {
  (New-Object -ComObject Shell.Application).MinimizeAll(); Start-Sleep 2
  $before = Shot "00-before"
  Start-Process $Setup "/VERYSILENT /SUPPRESSMSGBOXES" -Wait
  $exe = "$env:LOCALAPPDATA\Programs\VWallpaper\VWallpaper.exe"
  Check "installed" { Test-Path $exe }
  Start-Process $exe
  Check "window opens" { Win }
  Check "catalog loads" { Find "Space 3" } 40
  Start-Sleep 6; $null = Shot "01-first-run"

  Press "Space 3"
  Check "wallpaper shown" { LogHas "shows catalog:espacio/default/espacio-3" } 40
  Start-Sleep 3; $null = Shot "02-one-selected"
  State 6; Start-Sleep 2; $one = Shot "03-desktop"
  Check "desktop changed" { $one -ne $before } 1
  Start-Sleep 2; Check "it moves" { (Shot "04-desktop-later") -ne $one } 1

  State 9; Start-Sleep 1
  Press "Landscape 3"; Press "Neon 2"
  Check "rotating three" { Find "Rotating 3 videos" }
  Check "downloads finish" { (Test-Path "$env:LOCALAPPDATA\VWallpaper\Catalog") -and @(Get-ChildItem "$env:LOCALAPPDATA\VWallpaper\Catalog" -Recurse -Filter *.mp4).Count -ge 14 } 180
  State 6; Start-Sleep 1; State 9; Start-Sleep 1
  $shown = LogCount " shows "
  Press "Next Wallpaper"; State 6
  Check "next video" { (LogCount " shows ") -gt $shown }
  Start-Sleep -Milliseconds 700; $null = Shot "05-crossfade"; Start-Sleep 3; $null = Shot "06-next"

  $paused = LogCount " paused"
  State 3; Check "pauses when covered" { (LogCount " paused") -gt $paused }
  $null = Shot "07-maximized"
  $playing = LogCount " playing"
  State 6; Check "resumes when visible" { (LogCount " playing") -gt $playing }

  State 9; Start-Sleep 1
  $box = Find "Search videos"; $box.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern).SetValue("neon"); Start-Sleep 2
  Check "search finds five" { Find "5 videos" }
  $null = Shot "08-search"
  $box.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern).SetValue(""); Start-Sleep 1

  Check "nothing broke" { -not (LogHas "Exception") } 1

  Start-Process $exe "--quit" -Wait
  Check "quits" { -not (Get-Process VWallpaper -ErrorAction Ignore) } 10
  Start-Sleep 2; $after = Shot "09-after-quit"
  Check "old wallpaper is back" { $after -eq $before } 1

  # In Spanish and dark, started like Windows does.
  $env:VWALLPAPER_LANG = "es"
  Set-ItemProperty "HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize" AppsUseLightTheme 0 -Type DWord
  Start-Process $exe "--background"
  Check "wallpaper back after restart" { LogHas " shows " } 40
  Check "no window in the background" { -not (Win) } 1
  Start-Process $exe; Check "second launch opens the window" { Win }
  Start-Sleep 5; $null = Shot "10-spanish"; Start-Sleep 10; $null = Shot "10-spanish-later"
  (Find "Ajustes").SetFocus(); [Windows.Forms.SendKeys]::SendWait(" "); Start-Sleep 2; $null = Shot "11-settings"
  [Windows.Forms.SendKeys]::SendWait("%{F4}"); Start-Sleep 1
  $m = (Get-Process VWallpaper); "memory $([int]($m.WorkingSet64/1MB)) MB, cpu $([int]$m.CPU) s" | Out-Host

  $run = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Run"
  Check "starts with Windows" { (Get-ItemProperty $run).VWallpaper } 1
  Start-Process "$env:LOCALAPPDATA\Programs\VWallpaper\unins000.exe" "/VERYSILENT /SUPPRESSMSGBOXES" -Wait
  Check "uninstalled" { -not (Test-Path $exe) }
  Check "no longer starts" { -not (Get-ItemProperty $run).VWallpaper }
}
catch { "FAIL  $($_ | Out-String)" | Out-Host; $failures++; $null = Shot "99-error" }
finally { if (Test-Path $log) { Copy-Item $log "$Out\log.txt"; Get-Content $log | Out-Host } }
if ($failures) { throw "$failures checks failed" }
