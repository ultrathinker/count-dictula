; Installs Count Dictula for the current user, without administrator rights.
; Built by scripts\package.ps1, which passes Version and Source (the folder with the program).
#ifndef Version
  #error Run scripts\package.ps1
#endif

[Setup]
AppId={{6E0E6B0B-6C0D-4C55-9C1E-3D1C7A0B2F41}
AppName=Count Dictula
AppVersion={#Version}
AppVerName=Count Dictula {#Version}
AppPublisher=Count Dictula contributors
AppPublisherURL=https://github.com/ultrathinker/count-dictula
AppSupportURL=https://github.com/ultrathinker/count-dictula/issues
VersionInfoVersion={#Version}
DefaultDirName={autopf}\Count Dictula
DefaultGroupName=Count Dictula
DisableProgramGroupPage=yes
DisableDirPage=auto
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0.17763
OutputBaseFilename=count-dictula-{#Version}-setup
SetupIconFile=..\app\icon.ico
UninstallDisplayIcon={app}\count-dictula.exe
WizardStyle=modern dark
Compression=lzma2/max
SolidCompression=yes
; The program is asked to quit by the code below.
CloseApplications=no

[Tasks]
Name: autostart; Description: "Rise when Windows starts"
Name: desktopicon; Description: "Put an icon on the desktop"; Flags: unchecked

[Files]
Source: "{#Source}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs

[Icons]
Name: "{autoprograms}\Count Dictula"; Filename: "{app}\count-dictula.exe"
Name: "{autodesktop}\Count Dictula"; Filename: "{app}\count-dictula.exe"; Tasks: desktopicon

[Registry]
; The same value that the switch in the settings writes.
Root: HKCU; Subkey: "Software\Microsoft\Windows\CurrentVersion\Run"; ValueType: string; ValueName: "Count Dictula"; ValueData: """{app}\count-dictula.exe"" --tray"; Tasks: autostart

[Run]
Filename: "{app}\count-dictula.exe"; Description: "Wake the Count"; Flags: nowait postinstall skipifsilent

[Code]
{ Asks a running copy to quit, so its files can be replaced or removed. }
function QuitRunning(Exe: String): Boolean;
var
  Code: Integer;
begin
  Result := True;
  if FileExists(Exe) then
    Result := Exec(Exe, '--quit', '', SW_HIDE, ewWaitUntilTerminated, Code) and (Code = 0);
end;

function PrepareToInstall(var NeedsRestart: Boolean): String;
begin
  Result := '';
  if not QuitRunning(ExpandConstant('{app}\count-dictula.exe')) then
    Result := 'Count Dictula is still running. Quit it from the tray and try again.';
end;

function InitializeUninstall(): Boolean;
begin
  Result := QuitRunning(ExpandConstant('{app}\count-dictula.exe'));
  if not Result then
    SuppressibleMsgBox('Count Dictula is still running. Quit it from the tray and try again.', mbError, MB_OK, IDOK);
end;

procedure CurUninstallStepChanged(Step: TUninstallStep);
begin
  { The settings may have switched this on after the installation. }
  if Step = usPostUninstall then
    RegDeleteValue(HKCU, 'Software\Microsoft\Windows\CurrentVersion\Run', 'Count Dictula');
end;
