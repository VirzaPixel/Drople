#ifndef AppVersion
  #define AppVersion "1.8.9"
#endif

[Setup]
AppId={{8D6B4A2F-5E91-4C8B-9F7A-2E4D1A3B7C90}
AppName=Drople
AppVersion={#AppVersion}
AppPublisher=Virza
AppPublisherURL=https://github.com/VirzaPixel/Drople
AppSupportURL=https://github.com/VirzaPixel/Drople/releases
DefaultDirName={autopf}\Drople
DefaultGroupName=Drople
DisableProgramGroupPage=yes
OutputDir=..\app\build
OutputBaseFilename=Drople_{#AppVersion}_windows-x64-setup
SetupIconFile=..\app\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\drople.exe
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
PrivilegesRequired=lowest

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked

[Files]
Source: "..\app\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\Drople"; Filename: "{app}\drople.exe"
Name: "{autodesktop}\Drople"; Filename: "{app}\drople.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\drople.exe"; Description: "{cm:LaunchProgram,Drople}"; Flags: nowait postinstall skipifsilent
