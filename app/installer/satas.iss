; Satas installer (Inno Setup 6). Build: ISCC.exe installer\satas.iss
; Installs for the current user only (no admin), into %LOCALAPPDATA%\Programs\Satas.

#define AppName "Satas"
#define AppVersion "1.28.0"
#define Src "..\build\windows\x64\runner\Release"
; Microsoft Visual C++ files that Satas.exe needs and a clean Windows does not have. They come with Visual Studio's
; Build Tools; look for your version number under VC\Redist\MSVC, or give the folder: ISCC /DCrt="..." installer\satas.iss
#ifndef Crt
  #define Crt "C:\Program Files (x86)\Microsoft Visual Studio\18\BuildTools\VC\Redist\MSVC\14.52.37025\x64\Microsoft.VC145.CRT"
#endif
#if !FileExists(Crt + "\msvcp140.dll")
  #error The Visual C++ files are not at Crt
#endif

[Setup]
AppId={{6F1C2B7E-5A43-4C1D-9E8B-SATAS0WIN001}
AppName={#AppName}
AppVersion={#AppVersion}
AppVerName={#AppName} {#AppVersion}
AppPublisher=Satas
DefaultDirName={localappdata}\Programs\Satas
DefaultGroupName=Satas
DisableProgramGroupPage=yes
DirExistsWarning=no
PrivilegesRequired=lowest
OutputDir=..\release
OutputBaseFilename=Satas-Setup-{#AppVersion}
SetupIconFile=..\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\Satas.exe
UninstallDisplayName=Satas
Compression=lzma2/ultra64
SolidCompression=yes
WizardStyle=modern
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
CloseApplications=force
RestartApplications=no

[Tasks]
Name: "desktopicon"; Description: "Make a desktop shortcut"; GroupDescription: "Shortcuts:"

[Files]
Source: "{#Src}\*"; DestDir: "{app}"; Excludes: "*.exp,*.lib"; Flags: ignoreversion recursesubdirs createallsubdirs
Source: "{#Crt}\msvcp140.dll"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#Crt}\vcruntime140.dll"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#Crt}\vcruntime140_1.dll"; DestDir: "{app}"; Flags: ignoreversion

[Icons]
Name: "{userprograms}\Satas"; Filename: "{app}\Satas.exe"
Name: "{userdesktop}\Satas"; Filename: "{app}\Satas.exe"; Tasks: desktopicon

[Registry]
; The screen-time recorder adds itself at sign-in from inside Satas; remove that on uninstall.
Root: HKCU; Subkey: "Software\Microsoft\Windows\CurrentVersion\Run"; ValueType: none; ValueName: "Satas screen time"; Flags: uninsdeletevalue dontcreatekey
; The same for the menu bar.
Root: HKCU; Subkey: "Software\Microsoft\Windows\CurrentVersion\Run"; ValueType: none; ValueName: "Satas bar"; Flags: uninsdeletevalue dontcreatekey

[Run]
; The recorder goes on at once, also when Satas is not opened now (only if it was switched on).
Filename: "{app}\Satas.exe"; Parameters: "--tracker"; Flags: nowait; Check: RecorderOn
; The Mac-style menu bar comes back too (only if it was on).
Filename: "{app}\Satas.exe"; Parameters: "--bar"; Flags: nowait; Check: BarOn
Filename: "{app}\Satas.exe"; Description: "Open Satas now"; Flags: nowait postinstall skipifsilent

[UninstallRun]
Filename: "{sys}\taskkill.exe"; Parameters: "/F /IM Satas.exe"; Flags: runhidden; RunOnceId: "StopSatas"
; The scheduled task that writes down the health of the drives.
Filename: "{sys}\schtasks.exe"; Parameters: "/Delete /TN ""Satas disk history"" /F"; Flags: runhidden; RunOnceId: "RemoveTask"
; Your settings, history and notes in %LOCALAPPDATA%\Satas are kept, so a reinstall picks them up.

[Code]
var
  WasOn: Boolean;

function StopFile: String;
begin
  Result := ExpandConstant('{localappdata}\Satas\usage\.stop');
end;

function BarOn: Boolean;
begin
  Result := RegValueExists(HKCU, 'Software\Microsoft\Windows\CurrentVersion\Run', 'Satas bar');
end;

function RecorderOn: Boolean;
begin
  Result := WasOn;
end;

// Every running recorder (older versions could run two) saves its numbers and quits before the files are replaced.
function PrepareToInstall(var NeedsRestart: Boolean): String;
begin
  Result := '';
  WasOn := RegValueExists(HKCU, 'Software\Microsoft\Windows\CurrentVersion\Run', 'Satas screen time') and not FileExists(StopFile);
  if WasOn and SaveStringToFile(StopFile, 'update', False) then
  begin
    Sleep(7000); // it looks every 5 seconds
    DeleteFile(StopFile);
  end;
  // The menu bar looks every 3 seconds.
  if BarOn and SaveStringToFile(ExpandConstant('{localappdata}\Satas\bar.stop'), 'update', False) then
  begin
    Sleep(4000);
    DeleteFile(ExpandConstant('{localappdata}\Satas\bar.stop'));
  end;
end;
