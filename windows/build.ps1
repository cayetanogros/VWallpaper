# Builds the self-contained app and its installer: .\build.ps1  ->  dist\VWallpaper-Setup.exe
# Needs the .NET 10 SDK, 7-Zip and Inno Setup 6.
$ErrorActionPreference = "Stop"
$root = $PSScriptRoot
$publish = "$root\dist\publish"

# libmpv plays the videos, HEVC included, without depending on the codecs of each PC. LGPL build, pinned.
$mpv = "https://github.com/zhongfly/mpv-winbuild/releases/download/2026-12-25-af4a2cd749/mpv-dev-lgpl-x86_64-20261225-git-af4a2cd749.7z"
$sha256 = "f50b754efb9a9dbb86e24c203e4a3bb3aee4fc60968061d75882cf8efdc9db79"
# Our own copy, in case the original is no longer published.
$mirror = "https://github.com/cayetanogros/VWallpaper/releases/download/windows-libmpv/libmpv.7z"
if (-not (Test-Path "$root\lib\libmpv-2.dll")) {
  New-Item "$root\lib" -ItemType Directory -Force | Out-Null
  $archive = "$root\lib\libmpv.7z"
  try { Invoke-WebRequest $mpv -OutFile $archive } catch { Invoke-WebRequest $mirror -OutFile $archive }
  if ((Get-FileHash $archive -Algorithm SHA256).Hash -ne $sha256) { throw "libmpv: the checksum does not match" }
  $7z = @("$env:ProgramFiles\7-Zip\7z.exe", "7z") | Where-Object { Get-Command $_ -ErrorAction Ignore } | Select-Object -First 1
  & $7z e $archive "-o$root\lib" libmpv-2.dll -y | Out-Null
  if (-not (Test-Path "$root\lib\libmpv-2.dll")) { throw "libmpv-2.dll is not in the archive" }
  Remove-Item $archive
}

$iscc = @("$env:LOCALAPPDATA\Programs\Inno Setup 6\ISCC.exe", "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe", "$env:ProgramFiles\Inno Setup 6\ISCC.exe") |
  Where-Object { Test-Path $_ } | Select-Object -First 1
if (-not $iscc) { throw "Inno Setup 6 not found (https://jrsoftware.org/isdl.php)" }

if (Test-Path $publish) { Remove-Item $publish -Recurse -Force }
dotnet publish "$root\VWallpaper\VWallpaper.csproj" -c Release --self-contained true -p:DebugType=none -o $publish
if ($LASTEXITCODE -ne 0) { throw "dotnet publish failed" }

& $iscc /Q "$root\installer\VWallpaper.iss"
if ($LASTEXITCODE -ne 0) { throw "Inno Setup failed" }
$setup = Get-Item "$root\dist\VWallpaper-Setup.exe"
"OK: $($setup.FullName) ({0:N0} MB)" -f ($setup.Length / 1MB)
