; HishabFlow Commercial Windows Installer Script (Inno Setup 6+)
; Genuine native Win32/x64 desktop installation package — NOT a web wrapper.
; Preserves local encrypted SQLite database (%LOCALAPPDATA%\...\hishabflow\db\)
; and Windows Credential Manager DPAPI vault keys across upgrades and uninstalls.

#ifndef AppVersion
  #define AppVersion "1.0.0"
#endif
#ifndef BuildDir
  #define BuildDir "..\..\build\windows\x64\runner\Release"
#endif
#ifndef OutputDir
  #define OutputDir "..\..\dist\windows"
#endif

[Setup]
; Fixed AppId ensures seamless in-place upgrades without creating duplicate entries
AppId={{9E7B6E8C-3A4F-4D89-B92D-2F4D0A7F1101}
AppName=HishabFlow
AppVersion={#AppVersion}
AppVerName=HishabFlow {#AppVersion}
AppPublisher=HishabFlow
DefaultDirName={autopf}\HishabFlow
DefaultGroupName=HishabFlow
AllowNoIcons=yes
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0.19044
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog
OutputDir={#OutputDir}
OutputBaseFilename=HishabFlow-Setup-{#AppVersion}-x64
SetupIconFile=..\..\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\hishabflow.exe
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
CloseApplications=yes
RestartApplications=no
; Preserves user data stored outside {app} in %LOCALAPPDATA%/%APPDATA%
DirExistsWarning=no

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"

[Files]
Source: "{#BuildDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\HishabFlow"; Filename: "{app}\hishabflow.exe"
Name: "{group}\Uninstall HishabFlow"; Filename: "{uninstallexe}"
Name: "{autodesktop}\HishabFlow"; Filename: "{app}\hishabflow.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\hishabflow.exe"; Description: "{cm:LaunchProgram,HishabFlow}"; Flags: nowait postinstall skipifsilent

[Code]
function IsVCRedistInstalled(): Boolean;
var
  Installed: Cardinal;
begin
  Result := RegQueryDWordValue(HKLM, 'SOFTWARE\Microsoft\VisualStudio\14.0\VC\Runtimes\x64', 'Installed', Installed) and (Installed = 1);
  if not Result then
    Result := RegQueryDWordValue(HKLM64, 'SOFTWARE\Microsoft\VisualStudio\14.0\VC\Runtimes\x64', 'Installed', Installed) and (Installed = 1);
end;

function InitializeSetup(): Boolean;
begin
  Result := True;
  if not IsVCRedistInstalled() then
  begin
    MsgBox(
      'Microsoft Visual C++ 2015-2022 Redistributable (x64) was not detected on this PC.' + #13#10 + #13#10 +
      'Please install the official Microsoft VC++ x64 Redistributable (aka.ms/vs/17/release/vc_redist.x64.exe) if HishabFlow reports a missing DLL on launch.' + #13#10 + #13#10 +
      'Setup will continue installing HishabFlow.',
      mbInformation,
      MB_OK
    );
  end;
end;
