#define AppName "Zynko Hub"
#ifndef AppVersion
  #define AppVersion "1.0.0"
#endif

[Setup]
AppId={{97132DD1-51EE-4E20-9C7B-BC7F85AE912A}
AppName={#AppName}
AppVersion={#AppVersion}
AppPublisher=Zynko
DefaultDirName={localappdata}\Programs\Zynko\Hub
DefaultGroupName=Zynko Hub
PrivilegesRequired=lowest
ArchitecturesAllowed=x64
ArchitecturesInstallIn64BitMode=x64
OutputDir=..\build\installers
OutputBaseFilename=ZynkoHub-Setup-{#AppVersion}-windows-x64
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
UninstallDisplayName=Zynko Hub

[Tasks]
Name: "desktopicon"; Description: "Create a desktop shortcut"; Flags: unchecked

[Files]
Source: "..\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\Zynko Hub"; Filename: "{app}\control_hub.exe"
Name: "{autodesktop}\Zynko Hub"; Filename: "{app}\control_hub.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\control_hub.exe"; Description: "Launch Zynko Hub"; Flags: postinstall nowait skipifsilent
