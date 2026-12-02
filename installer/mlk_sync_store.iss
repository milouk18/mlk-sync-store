; MLK Sync Store — Windows 10/11 installer (Inno Setup 6).
; Built by CI: ISCC /DAppVersion=x.y.z installer\mlk_sync_store.iss
; The shop's data (database, backups) is in the user's Documents / AppData
; folders: installing, updating or uninstalling never deletes it.

#ifndef AppVersion
  #define AppVersion "0.0.0"
#endif

[Setup]
; Fixed id: a new version installs over the old one (update).
AppId={{6C1F5E2A-6B0E-4C55-9F3B-3A7D2D1E9A41}
AppName=MLK Sync Store
AppVersion={#AppVersion}
AppPublisher=MLK
DefaultDirName={autopf}\MLK Sync Store
DefaultGroupName=MLK Sync Store
DisableProgramGroupPage=yes
OutputDir=Output
OutputBaseFilename=MLK-Sync-Store-Setup
Compression=lzma2
SolidCompression=yes
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
; Windows 10 or later (no Windows 7 / 8).
MinVersion=10.0
UninstallDisplayIcon={app}\mlk_sync_store.exe
CloseApplications=yes
PrivilegesRequiredOverridesAllowed=dialog

[Languages]
Name: "french"; MessagesFile: "compiler:Languages\French.isl"
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"

[Files]
Source: "..\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\MLK Sync Store"; Filename: "{app}\mlk_sync_store.exe"
Name: "{autodesktop}\MLK Sync Store"; Filename: "{app}\mlk_sync_store.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\mlk_sync_store.exe"; Description: "{cm:LaunchProgram,MLK Sync Store}"; Flags: nowait postinstall skipifsilent
