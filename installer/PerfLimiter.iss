; Installs for one person, without administrator rights. Built by check.ps1 -Package with Inno Setup 6.
#ifndef Version
  #error Run check.ps1 -Package
#endif
[Setup]
AppId={{8C0F0B5B-6B1C-4E0B-9C1E-3B7E2F1D5A64}
AppName=PerfLimiter
AppVersion={#Version}
AppVerName=PerfLimiter {#Version}
AppPublisher=OpenIteration
AppPublisherURL=https://github.com/OpenIteration/PerfLimiter/tree/windows
AppSupportURL=https://github.com/OpenIteration/PerfLimiter/issues
DefaultDirName={localappdata}\Programs\PerfLimiter
DisableProgramGroupPage=yes
DisableDirPage=yes
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0.18362
LicenseFile=..\LICENSE
SetupIconFile=..\PerfLimiter.ico
UninstallDisplayIcon={app}\PerfLimiter.exe
UninstallDisplayName=PerfLimiter
OutputDir=..\out\dist
OutputBaseFilename=PerfLimiter-Windows-{#Version}-x64-Setup
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
CloseApplications=no

[Files]
Source: "..\out\PerfLimiter.exe"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\LICENSE"; DestDir: "{app}"; DestName: "LICENSE.txt"; Flags: ignoreversion

[Icons]
Name: "{userprograms}\PerfLimiter"; Filename: "{app}\PerfLimiter.exe"

[Registry]
Root: HKCU; Subkey: "Software\Microsoft\Windows\CurrentVersion\Run"; ValueType: none; ValueName: "PerfLimiter"; Flags: dontcreatekey uninsdeletevalue

[Run]
Filename: "{app}\PerfLimiter.exe"; Description: "Open PerfLimiter"; Flags: postinstall nowait skipifsilent

[UninstallRun]
Filename: "{app}\PerfLimiter.exe"; Parameters: "--quit"; RunOnceId: "PutEverythingBack"; Flags: runhidden waituntilterminated

[UninstallDelete]
Type: filesandordirs; Name: "{localappdata}\PerfLimiter"

[Code]
function InitializeSetup(): Boolean;
var Release: Cardinal;
begin
  Result := RegQueryDWordValue(HKLM, 'SOFTWARE\Microsoft\NET Framework Setup\NDP\v4\Full', 'Release', Release) and (Release >= 528040);
  if not Result then SuppressibleMsgBox('PerfLimiter needs .NET Framework 4.8. It is part of current Windows 10 and 11: install the pending Windows updates first.', mbError, MB_OK, IDOK);
end;

// A running copy first puts the Windows settings back, then ends.
function PrepareToInstall(var NeedsRestart: Boolean): String;
var Code: Integer;
begin
  Result := '';
  if FileExists(ExpandConstant('{app}\PerfLimiter.exe')) then
    if not Exec(ExpandConstant('{app}\PerfLimiter.exe'), '--quit', '', SW_HIDE, ewWaitUntilTerminated, Code) or (Code <> 0) then
      Result := 'PerfLimiter is still running. Quit it from the icon next to the clock and try again.';
end;
