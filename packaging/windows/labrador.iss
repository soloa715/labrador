; Labrador's Windows installer (Inno Setup 6). Built by the release
; workflow:  iscc /DAppVersion=0.7.0 /DSourceDir=<flutter Release folder>
;                 /DOutputDir=<dist> packaging\windows\labrador.iss
; Installs for the current user (no admin prompt) into
; %LOCALAPPDATA%\Programs\Labrador, so the in-app updater can run it again
; silently. Choosing "all users" in the dialog installs to Program Files.

#ifndef AppVersion
  #define AppVersion "0.0.0"
#endif
#ifndef SourceDir
  #define SourceDir "..\..\app\build\windows\x64\runner\Release"
#endif
#ifndef OutputDir
  #define OutputDir "..\..\dist"
#endif

[Setup]
AppId={{6C1E7B4A-2F7D-4C55-9C8E-4C6F1B1A7A11}
AppName=Labrador
AppVersion={#AppVersion}
AppVerName=Labrador {#AppVersion}
AppPublisher=Labrador
AppPublisherURL=https://github.com/soloa715/labrador
AppSupportURL=https://github.com/soloa715/labrador/issues
AppUpdatesURL=https://github.com/soloa715/labrador/releases
DefaultDirName={autopf}\Labrador
DefaultGroupName=Labrador
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
OutputDir={#OutputDir}
OutputBaseFilename=labrador-windows-x64-setup
SetupIconFile=..\..\app\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\labrador.exe
LicenseFile=..\..\LICENSE
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
CloseApplications=yes
RestartApplications=no

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"

[Files]
Source: "{#SourceDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\Labrador"; Filename: "{app}\labrador.exe"
Name: "{autodesktop}\Labrador"; Filename: "{app}\labrador.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\labrador.exe"; Description: "{cm:LaunchProgram,Labrador}"; Flags: nowait postinstall skipifsilent
