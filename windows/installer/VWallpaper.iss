; Installer of VWallpaper for Windows (Inno Setup 6). build.ps1 publishes the app in dist\publish first.
; Per user, in %LOCALAPPDATA%\Programs\VWallpaper, without administrator permissions.
#define PublishDir AddBackslash(SourcePath) + "..\dist\publish"
#define AppVersion GetVersionNumbersString(PublishDir + "\VWallpaper.exe")

[Setup]
; Identifies the app for updates and uninstalling: never change it.
AppId={{8E0E1B5C-0B5A-4B52-9B1E-6B7C0C5B2F41}
AppName=VWallpaper
AppVersion={#AppVersion}
AppVerName=VWallpaper
AppPublisher=VWallpaper
AppPublisherURL=https://github.com/cayetanogros/VWallpaper
VersionInfoVersion={#AppVersion}
PrivilegesRequired=lowest
DefaultDirName={autopf}\VWallpaper
DisableDirPage=yes
DisableProgramGroupPage=yes
DisableReadyPage=yes
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0.17763
SetupIconFile=..\VWallpaper\Assets\VWallpaper.ico
UninstallDisplayIcon={app}\VWallpaper.exe
UninstallDisplayName=VWallpaper
CloseApplications=no
OutputDir=..\dist
OutputBaseFilename=VWallpaper-Setup
Compression=lzma2/ultra64
SolidCompression=yes
WizardStyle=modern

[Languages]
Name: "en"; MessagesFile: "compiler:Default.isl"
Name: "es"; MessagesFile: "compiler:Languages\Spanish.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked

[Files]
Source: "{#PublishDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\VWallpaper"; Filename: "{app}\VWallpaper.exe"
Name: "{autodesktop}\VWallpaper"; Filename: "{app}\VWallpaper.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\VWallpaper.exe"; Description: "{cm:LaunchProgram,VWallpaper}"; Flags: nowait postinstall skipifsilent

[UninstallRun]
Filename: "{app}\VWallpaper.exe"; Parameters: "--quit"; RunOnceId: "Quit"

[Registry]
; The app writes it itself; here only so that uninstalling removes it.
Root: HKCU; Subkey: "Software\Microsoft\Windows\CurrentVersion\Run"; ValueName: "VWallpaper"; ValueType: none; Flags: uninsdeletevalue dontcreatekey

; The library and the settings (%LOCALAPPDATA%\VWallpaper) are kept when uninstalling.

[Code]
// It lives next to the clock, so closing its window is not enough to replace the files.
function PrepareToInstall(var NeedsRestart: Boolean): String;
var
  Code: Integer;
begin
  if FileExists(ExpandConstant('{app}\VWallpaper.exe')) then
    Exec(ExpandConstant('{app}\VWallpaper.exe'), '--quit', '', SW_HIDE, ewWaitUntilTerminated, Code);
  Result := '';
end;
