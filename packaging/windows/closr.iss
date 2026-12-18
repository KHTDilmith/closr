; GENERATED FROM release-manifests/windows.json, DO NOT EDIT.
; GENERATED FROM release.json, DO NOT EDIT.
; Closr — Inno Setup Script
; Local-first, wire-speed peer sharing engineered by Tyranox

#ifndef MyAppName
#define MyAppName "Closr"
#endif

#ifndef MyAppVersion
#define MyAppVersion "0.3.1"
#endif

#ifndef MyAppPublisher
#define MyAppPublisher "Tyranox"
#endif

#ifndef MyAppURL
#define MyAppURL "https://beside-license-worker.khthisald.workers.dev"
#endif

#ifndef MyAppExeName
#define MyAppExeName "Closr.exe"
#endif

#ifndef MyAppSourceDir
#define MyAppSourceDir "..\\..\\app-windows\\build\\windows\\x64\\runner\\Release"
#endif

#ifndef OutputDir
#define OutputDir "..\\..\\dist"
#endif

[Setup]
AppId={{9B78B45B-25F1-4F29-B101-C992E364372D}
AppName={#MyAppName}
AppVersion={#MyAppVersion}
AppVerName={#MyAppName} v{#MyAppVersion}
AppPublisher={#MyAppPublisher}
AppPublisherURL={#MyAppURL}
AppSupportURL={#MyAppURL}
AppUpdatesURL="https://github.com/TyranoxHQ/closr/releases"
DefaultDirName={autopf}\{#MyAppName}
DefaultGroupName={#MyAppName}
DisableProgramGroupPage=yes
LicenseFile=..\..\LICENSE
OutputDir={#OutputDir}
OutputBaseFilename=Closr-Setup-v{#MyAppVersion}-x64
SetupIconFile=..\..\app-windows\windows\runner\resources\app_icon.ico
Compression=lzma2/ultra64
SolidCompression=yes
WizardStyle=modern
UninstallDisplayIcon={app}\{#MyAppExeName}
UninstallDisplayName={#MyAppName} v{#MyAppVersion}
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog
CloseApplications=yes
CloseApplicationsFilter=Closr.exe,Beside.exe,app.exe,*.dll
RestartApplications=yes
ChangesAssociations=yes
VersionInfoVersion={#MyAppVersion}
VersionInfoCompany={#MyAppPublisher}
VersionInfoDescription={#MyAppName} Setup
VersionInfoProductName={#MyAppName}
VersionInfoProductVersion={#MyAppVersion}
VersionInfoCopyright=Copyright (C) 2026 {#MyAppPublisher}

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked
Name: "startup"; Description: "Start {#MyAppName} automatically when Windows starts (minimized to system tray)"; GroupDescription: "Startup options:"
Name: "contextmenu"; Description: "Add ""Send with {#MyAppName}"" to Windows Explorer right-click context menu"; GroupDescription: "Windows Explorer integration:"
Name: "sendto"; Description: "Add {#MyAppName} to Windows Explorer ""Send to"" menu"; GroupDescription: "Windows Explorer integration:"

[Registry]
; Clean up legacy Beside registry keys on in-place upgrade
Root: HKCU; Subkey: "Software\Microsoft\Windows\CurrentVersion\Run"; ValueType: none; ValueName: "Beside"; Flags: dontcreatekey deletevalue
Root: HKCU; Subkey: "Software\Classes\*\shell\Beside"; ValueType: none; Flags: dontcreatekey deletekey
Root: HKCU; Subkey: "Software\Classes\Directory\shell\Beside"; ValueType: none; Flags: dontcreatekey deletekey
Root: HKCU; Subkey: "Software\Classes\AppUserModelId\Com.ThismaLabs.Beside"; ValueType: none; Flags: dontcreatekey deletekey

; Windows Startup (Run key)
Root: HKCU; Subkey: "Software\Microsoft\Windows\CurrentVersion\Run"; ValueType: string; ValueName: "Closr"; ValueData: """{app}\{#MyAppExeName}"" --minimized"; Tasks: startup; Flags: uninsdeletevalue
Root: HKCU; Subkey: "Software\Microsoft\Windows\CurrentVersion\Run"; ValueType: none; ValueName: "Closr"; Flags: dontcreatekey uninsdeletevalue

; Windows Explorer context menu for files (*\shell\Closr)
Root: HKCU; Subkey: "Software\Classes\*\shell\Closr"; ValueType: string; ValueName: ""; ValueData: "Send with {#MyAppName}"; Tasks: contextmenu; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\*\shell\Closr"; ValueType: string; ValueName: "Icon"; ValueData: """{app}\{#MyAppExeName}"",0"; Tasks: contextmenu
Root: HKCU; Subkey: "Software\Classes\*\shell\Closr"; ValueType: string; ValueName: "MultiSelectModel"; ValueData: "Player"; Tasks: contextmenu
Root: HKCU; Subkey: "Software\Classes\*\shell\Closr\command"; ValueType: string; ValueName: ""; ValueData: """{app}\{#MyAppExeName}"" ""%1"""; Tasks: contextmenu
Root: HKCU; Subkey: "Software\Classes\*\shell\Closr"; ValueType: none; Flags: dontcreatekey uninsdeletekey

; Windows Explorer context menu for folders (Directory\shell\Closr)
Root: HKCU; Subkey: "Software\Classes\Directory\shell\Closr"; ValueType: string; ValueName: ""; ValueData: "Send with {#MyAppName}"; Tasks: contextmenu; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\Directory\shell\Closr"; ValueType: string; ValueName: "Icon"; ValueData: """{app}\{#MyAppExeName}"",0"; Tasks: contextmenu
Root: HKCU; Subkey: "Software\Classes\Directory\shell\Closr"; ValueType: string; ValueName: "MultiSelectModel"; ValueData: "Player"; Tasks: contextmenu
Root: HKCU; Subkey: "Software\Classes\Directory\shell\Closr\command"; ValueType: string; ValueName: ""; ValueData: """{app}\{#MyAppExeName}"" ""%1"""; Tasks: contextmenu
Root: HKCU; Subkey: "Software\Classes\Directory\shell\Closr"; ValueType: none; Flags: dontcreatekey uninsdeletekey

; COM Toast Activator registration for Windows 10/11 Action Center
Root: HKCU; Subkey: "Software\Classes\CLSID\{{D8B5E2A1-4F3C-4A9E-8C2B-1E5D6F7A8B9C}"; ValueType: string; ValueName: ""; ValueData: "Closr Toast Activator"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\CLSID\{{D8B5E2A1-4F3C-4A9E-8C2B-1E5D6F7A8B9C}\LocalServer32"; ValueType: string; ValueName: ""; ValueData: """{app}\{#MyAppExeName}"" --toast-activated"; Flags: uninsdeletekey

; AppUserModelId registration for clean native Windows notifications
Root: HKCU; Subkey: "Software\Classes\AppUserModelId\Com.Tyranox.Closr"; ValueType: string; ValueName: "DisplayName"; ValueData: "{#MyAppName}"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\AppUserModelId\Com.Tyranox.Closr"; ValueType: string; ValueName: "IconUri"; ValueData: """{app}\{#MyAppExeName}"",0"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\AppUserModelId\Com.Tyranox.Closr"; ValueType: string; ValueName: "CustomActivator"; ValueData: "{{D8B5E2A1-4F3C-4A9E-8C2B-1E5D6F7A8B9C}"; Flags: uninsdeletekey

[InstallDelete]
; Clean up legacy executable, shortcuts, and debug/log leftovers when upgrading over Beside v0.3.0
Type: files; Name: "{app}\Beside.exe"
Type: files; Name: "{app}\app.exe"
Type: files; Name: "{userstartup}\Beside.lnk"
Type: files; Name: "{userappdata}\Microsoft\Windows\SendTo\Beside.lnk"
Type: files; Name: "{autodesktop}\Beside.lnk"
Type: files; Name: "{autoprograms}\Beside.lnk"
Type: files; Name: "{app}\*.pdb"
Type: files; Name: "{app}\*.ilk"
Type: files; Name: "{app}\*.exp"
Type: files; Name: "{app}\*.lib"
Type: files; Name: "{app}\*.log"
Type: files; Name: "{app}\log.txt"

[Files]
Source: "{#MyAppSourceDir}\{#MyAppExeName}"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#MyAppSourceDir}\*.dll"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#MyAppSourceDir}\native_assets.json"; DestDir: "{app}"; Flags: ignoreversion skipifsourcedoesntexist
Source: "{#MyAppSourceDir}\data\*"; DestDir: "{app}\data"; Excludes: "*.pdb,*.lib,*.exp,*.ilk,*.log,*.env*"; Flags: ignoreversion recursesubdirs createallsubdirs
Source: "..\..\public-repo\LICENSE"; DestDir: "{app}"; DestName: "LICENSE.txt"; Flags: ignoreversion skipifsourcedoesntexist
Source: "..\..\public-repo\README.md"; DestDir: "{app}"; DestName: "README.md"; Flags: ignoreversion skipifsourcedoesntexist

[Icons]
Name: "{autoprograms}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"; AppUserModelID: "Com.Tyranox.Closr"
Name: "{group}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"; AppUserModelID: "Com.Tyranox.Closr"
Name: "{group}\{cm:UninstallProgram,{#MyAppName}}"; Filename: "{uninstallexe}"
Name: "{autodesktop}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"; Tasks: desktopicon; AppUserModelID: "Com.Tyranox.Closr"
Name: "{userappdata}\Microsoft\Windows\SendTo\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"; Tasks: sendto

[UninstallDelete]
Type: files; Name: "{app}\app.exe"
Type: files; Name: "{app}\log.txt"
Type: files; Name: "{userstartup}\{#MyAppName}.lnk"
Type: files; Name: "{userappdata}\Microsoft\Windows\SendTo\{#MyAppName}.lnk"
Type: files; Name: "{autodesktop}\{#MyAppName}.lnk"
Type: files; Name: "{autoprograms}\{#MyAppName}.lnk"
Type: dirifempty; Name: "{app}\data"
Type: dirifempty; Name: "{app}"

[Run]
Filename: "{app}\{#MyAppExeName}"; Description: "{cm:LaunchProgram,{#StringChange(MyAppName, '&', '&&')}}"; Flags: nowait postinstall skipifsilent


[Code]
// Beside Pro — Automatic Device Deactivation Hook on Uninstallation
// Frees the device slot on the license server when the application is cleanly uninstalled.
// No-op for Free tier. Non-blocking (ewNoWait), fails silently if offline.
function ExtractJsonValue(const Json, KeyName: String): String;
var
  SearchStr: String;
  StartPos, EndPos: Integer;
begin
  Result := '';
  SearchStr := '"' + KeyName + '":"';
  StartPos := Pos(SearchStr, Json);
  if StartPos > 0 then
  begin
    StartPos := StartPos + Length(SearchStr);
    EndPos := Pos('"', Copy(Json, StartPos, Length(Json) - StartPos + 1));
    if EndPos > 0 then
      Result := Copy(Json, StartPos, EndPos - 1);
  end;
end;

procedure CurStepChanged(CurStep: TSetupStep);
var
  ResultCode: Integer;
begin
  if CurStep = ssPostInstall then
  begin
    // Best-effort removal of legacy Beside firewall rules on upgrade (no-op if not elevated or absent).
    Exec('netsh', 'advfirewall firewall delete rule name="Beside"', '', SW_HIDE, ewNoWait, ResultCode);
    Exec('netsh', 'advfirewall firewall delete rule name="beside.exe"', '', SW_HIDE, ewNoWait, ResultCode);
    Exec('netsh', 'advfirewall firewall delete rule name="Beside - P2P Local File Transfer & Messaging"', '', SW_HIDE, ewNoWait, ResultCode);
  end;
end;

procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
var
  ConfigDir, ProLicensePath, KeyPath: String;
  LicenseKey, Fingerprint: String;
  JsonContent, KeyContent: AnsiString;
  Cmd: String;
  ResultCode: Integer;
begin
  if CurUninstallStep = usUninstall then
  begin
    // Check Closr config directory first, then legacy beside_config fallback
    ConfigDir := ExpandConstant('{userdocs}\closr_config');
    if not DirExists(ConfigDir) then
      ConfigDir := ExpandConstant('{userdocs}\beside_config');
    if not DirExists(ConfigDir) then
      ConfigDir := ExpandConstant('{localappdata}\closr_config');
    if not DirExists(ConfigDir) then
      ConfigDir := ExpandConstant('{localappdata}\beside_config');

    ProLicensePath := ConfigDir + '\pro_license.json';
    KeyPath := ConfigDir + '\.beside_pro_key';

    if FileExists(ProLicensePath) or FileExists(KeyPath) then
    begin
      LicenseKey := '';
      Fingerprint := '';

      // 1. Read persistent key if available
      if FileExists(KeyPath) then
      begin
        if LoadStringFromFile(KeyPath, KeyContent) then
          LicenseKey := Trim(KeyContent);
      end;

      // 2. Read fingerprint and fallback license_id from pro_license.json
      if FileExists(ProLicensePath) then
      begin
        if LoadStringFromFile(ProLicensePath, JsonContent) then
        begin
          Fingerprint := ExtractJsonValue(JsonContent, 'device_fingerprint');
          if LicenseKey = '' then
            LicenseKey := ExtractJsonValue(JsonContent, 'license_id');
        end;
      end;

      // 3. If valid Pro activation was present, notify license server asynchronously
      if (LicenseKey <> '') and (Fingerprint <> '') then
      begin
        Cmd := Format('/C curl -s -m 5 -X POST "https://beside-license-worker.khthisald.workers.dev/api/v1/deactivate" -H "Content-Type: application/json" -d "{\"license_key\":\"%s\",\"device_fingerprint\":\"%s\"}" >nul 2>&1', [LicenseKey, Fingerprint]);
        Exec(ExpandConstant('{cmd}'), Cmd, '', SW_HIDE, ewNoWait, ResultCode);
      end;
    end;
  end;
end;
