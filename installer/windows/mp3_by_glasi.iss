#ifndef MyAppVersion
  #define MyAppVersion "0.3.0"
#endif

#define MyAppName "MP3 by Glasi"
#define MyAppExeName "mp3_by_glasi.exe"

[Setup]
AppId={{E248A4A9-23C1-4D42-9C8D-CFAE1E9D5F2D}
AppName={#MyAppName}
AppVersion={#MyAppVersion}
AppPublisher=MP3 by Glasi
DefaultDirName={localappdata}\Programs\MP3 by Glasi
DefaultGroupName=MP3 by Glasi
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
ChangesAssociations=yes
OutputDir=..\..\dist
OutputBaseFilename=MP3-by-Glasi-Setup-{#MyAppVersion}
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
UninstallDisplayIcon={app}\{#MyAppExeName}

[Files]
Source: "..\..\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\MP3 by Glasi"; Filename: "{app}\{#MyAppExeName}"
Name: "{autodesktop}\MP3 by Glasi"; Filename: "{app}\{#MyAppExeName}"; Tasks: desktopicon

[Tasks]
Name: "desktopicon"; Description: "Desktop-Verknüpfung erstellen"; GroupDescription: "Zusätzliche Verknüpfungen:"; Flags: unchecked

[Registry]
; Register as a possible default for the current user. Never modify UserChoice
; or the default value of an existing extension.
Root: HKCU; Subkey: "Software\GlasiSoftware\MP3byGlasi"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\GlasiSoftware\MP3byGlasi\Capabilities"; ValueType: string; ValueName: "ApplicationName"; ValueData: "{#MyAppName}"
Root: HKCU; Subkey: "Software\GlasiSoftware\MP3byGlasi\Capabilities"; ValueType: string; ValueName: "ApplicationDescription"; ValueData: "Musikplayer mit Spinning-Trainingsplanung"
Root: HKCU; Subkey: "Software\RegisteredApplications"; ValueType: string; ValueName: "{#MyAppName}"; ValueData: "Software\GlasiSoftware\MP3byGlasi\Capabilities"; Flags: uninsdeletevalue
Root: HKCU; Subkey: "Software\Classes\GlasiSoftware.MP3byGlasi.Audio"; ValueType: string; ValueData: "MP3 by Glasi Audiodatei"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\GlasiSoftware.MP3byGlasi.Audio\DefaultIcon"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"",0"
Root: HKCU; Subkey: "Software\Classes\GlasiSoftware.MP3byGlasi.Audio\shell\open\command"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"" ""%1"""
Root: HKCU; Subkey: "Software\GlasiSoftware\MP3byGlasi\Capabilities\FileAssociations"; ValueType: string; ValueName: ".mp3"; ValueData: "GlasiSoftware.MP3byGlasi.Audio"
Root: HKCU; Subkey: "Software\Classes\.mp3\OpenWithProgids"; ValueType: string; ValueName: "GlasiSoftware.MP3byGlasi.Audio"; ValueData: ""; Flags: uninsdeletevalue
Root: HKCU; Subkey: "Software\GlasiSoftware\MP3byGlasi\Capabilities\FileAssociations"; ValueType: string; ValueName: ".flac"; ValueData: "GlasiSoftware.MP3byGlasi.Audio"
Root: HKCU; Subkey: "Software\Classes\.flac\OpenWithProgids"; ValueType: string; ValueName: "GlasiSoftware.MP3byGlasi.Audio"; ValueData: ""; Flags: uninsdeletevalue
Root: HKCU; Subkey: "Software\GlasiSoftware\MP3byGlasi\Capabilities\FileAssociations"; ValueType: string; ValueName: ".wav"; ValueData: "GlasiSoftware.MP3byGlasi.Audio"
Root: HKCU; Subkey: "Software\Classes\.wav\OpenWithProgids"; ValueType: string; ValueName: "GlasiSoftware.MP3byGlasi.Audio"; ValueData: ""; Flags: uninsdeletevalue
Root: HKCU; Subkey: "Software\GlasiSoftware\MP3byGlasi\Capabilities\FileAssociations"; ValueType: string; ValueName: ".m4a"; ValueData: "GlasiSoftware.MP3byGlasi.Audio"
Root: HKCU; Subkey: "Software\Classes\.m4a\OpenWithProgids"; ValueType: string; ValueName: "GlasiSoftware.MP3byGlasi.Audio"; ValueData: ""; Flags: uninsdeletevalue
Root: HKCU; Subkey: "Software\GlasiSoftware\MP3byGlasi\Capabilities\FileAssociations"; ValueType: string; ValueName: ".ogg"; ValueData: "GlasiSoftware.MP3byGlasi.Audio"
Root: HKCU; Subkey: "Software\Classes\.ogg\OpenWithProgids"; ValueType: string; ValueName: "GlasiSoftware.MP3byGlasi.Audio"; ValueData: ""; Flags: uninsdeletevalue
Root: HKCU; Subkey: "Software\GlasiSoftware\MP3byGlasi\Capabilities\FileAssociations"; ValueType: string; ValueName: ".opus"; ValueData: "GlasiSoftware.MP3byGlasi.Audio"
Root: HKCU; Subkey: "Software\Classes\.opus\OpenWithProgids"; ValueType: string; ValueName: "GlasiSoftware.MP3byGlasi.Audio"; ValueData: ""; Flags: uninsdeletevalue
Root: HKCU; Subkey: "Software\GlasiSoftware\MP3byGlasi\Capabilities\FileAssociations"; ValueType: string; ValueName: ".ape"; ValueData: "GlasiSoftware.MP3byGlasi.Audio"
Root: HKCU; Subkey: "Software\Classes\.ape\OpenWithProgids"; ValueType: string; ValueName: "GlasiSoftware.MP3byGlasi.Audio"; ValueData: ""; Flags: uninsdeletevalue
Root: HKCU; Subkey: "Software\GlasiSoftware\MP3byGlasi\Capabilities\FileAssociations"; ValueType: string; ValueName: ".aif"; ValueData: "GlasiSoftware.MP3byGlasi.Audio"
Root: HKCU; Subkey: "Software\Classes\.aif\OpenWithProgids"; ValueType: string; ValueName: "GlasiSoftware.MP3byGlasi.Audio"; ValueData: ""; Flags: uninsdeletevalue
Root: HKCU; Subkey: "Software\GlasiSoftware\MP3byGlasi\Capabilities\FileAssociations"; ValueType: string; ValueName: ".aiff"; ValueData: "GlasiSoftware.MP3byGlasi.Audio"
Root: HKCU; Subkey: "Software\Classes\.aiff\OpenWithProgids"; ValueType: string; ValueName: "GlasiSoftware.MP3byGlasi.Audio"; ValueData: ""; Flags: uninsdeletevalue

[Run]
Filename: "{app}\{#MyAppExeName}"; Description: "MP3 by Glasi starten"; Flags: nowait postinstall skipifsilent
