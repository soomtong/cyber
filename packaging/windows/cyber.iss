; Windows installer (Inno Setup 6): puts cyber.exe and cyber-lsp.exe in "Program Files\cyberscript" and adds that folder to the system PATH.
;
;   zig build cli -Doptimize=ReleaseSafe -Dtarget=x86_64-windows-gnu -Dcpu=baseline
;   zig build lsp -Doptimize=ReleaseSafe -Dtarget=x86_64-windows-gnu -Dcpu=baseline
;   ISCC /DAppVersion=x.y.z packaging\windows\cyber.iss
;
; To try it without administrator rights and without touching the real PATH, give another registry key:
;   ISCC /DAppVersion=0.0.0 /DPrivileges=lowest /DEnvRoot=HKCU /DEnvKey=Software\CyberInstallerTest packaging\windows\cyber.iss

#ifndef AppVersion
  #error AppVersion is required: /DAppVersion=x.y.z (the output of `zig build version`)
#endif
#ifndef BinDir
  #define BinDir "..\..\zig-out\bin"
#endif
#ifndef Privileges
  #define Privileges "admin"
#endif
#ifndef EnvRoot
  #define EnvRoot "HKLM"
#endif
#ifndef EnvKey
  #define EnvKey "SYSTEM\CurrentControlSet\Control\Session Manager\Environment"
#endif

[Setup]
; Upgrades and uninstall find the earlier install by this id. Never change it.
AppId={{7C1B0E5A-3D0F-4C4B-9A57-2B8E6F1D9A43}
AppName=Cyber
AppVersion={#AppVersion}
AppPublisher=soomtong
AppPublisherURL=https://github.com/soomtong/cyber
DefaultDirName={autopf}\cyberscript
; No choice of folder: it goes on the system PATH, so it must be one that only administrators can write and that
; uninstall can take off the PATH again.
DisableDirPage=yes
DisableProgramGroupPage=yes
LicenseFile=..\..\LICENSE
PrivilegesRequired={#Privileges}
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
ChangesEnvironment=yes
OutputDir=..\..\zig-out\installer
OutputBaseFilename=cyber-windows-x64-setup
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
UninstallDisplayIcon={app}\cyber.exe

[Tasks]
Name: addpath; Description: "Add cyber to the PATH"

[Files]
Source: "{#BinDir}\cyber.exe"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#BinDir}\cyber-lsp.exe"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\..\LICENSE"; DestDir: "{app}"; Flags: ignoreversion

[Code]
const
  EnvKey = '{#EnvKey}';

{ Returns Path without the entries that name Dir. The other entries are kept as they are. }
function WithoutDir(Path, Dir: String; var Found: Boolean): String;
var
  Item: String;
  P: Integer;
  First: Boolean;
begin
  Result := '';
  Found := False;
  First := True;
  repeat
    P := Pos(';', Path);
    if P = 0 then
      Item := Path
    else begin
      Item := Copy(Path, 1, P - 1);
      Delete(Path, 1, P);
    end;
    if CompareText(RemoveBackslashUnlessRoot(RemoveQuotes(Trim(Item))), RemoveBackslashUnlessRoot(Dir)) = 0 then
      Found := True
    else begin
      if not First then
        Result := Result + ';';
      Result := Result + Item;
      First := False;
    end;
  until P = 0;
end;

{ False when Path exists but cannot be read as a string: writing it then would destroy it. }
function ReadPath(var Path: String): Boolean;
begin
  Path := '';
  Result := RegQueryStringValue({#EnvRoot}, EnvKey, 'Path', Path) or not RegValueExists({#EnvRoot}, EnvKey, 'Path');
end;

procedure WritePath(Path: String);
begin
  if not RegWriteExpandStringValue({#EnvRoot}, EnvKey, 'Path', Path) then
    SuppressibleMsgBox('Could not update the PATH.', mbError, MB_OK, IDOK);
end;

procedure AddToPath(Dir: String);
var
  Path: String;
  Found: Boolean;
begin
  if not ReadPath(Path) then
  begin
    SuppressibleMsgBox('Could not read the PATH. Add this folder to it by hand: ' + Dir, mbError, MB_OK, IDOK);
    exit;
  end;
  WithoutDir(Path, Dir, Found);
  if Found then
    exit;
  if (Path <> '') and (Path[Length(Path)] <> ';') then
    Path := Path + ';';
  WritePath(Path + Dir);
end;

procedure RemoveFromPath(Dir: String);
var
  Path: String;
  Found: Boolean;
begin
  if not ReadPath(Path) then
    exit;
  Path := WithoutDir(Path, Dir, Found);
  if Found then
    WritePath(Path);
end;

procedure CurStepChanged(CurStep: TSetupStep);
begin
  if (CurStep = ssPostInstall) and WizardIsTaskSelected('addpath') then
    AddToPath(ExpandConstant('{app}'));
end;

procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
begin
  if CurUninstallStep = usUninstall then
    RemoveFromPath(ExpandConstant('{app}'));
end;
