unit uTotalCommander;

{
  Unit: uTotalCommander

  Purpose
  -------
  "Side by side with Total Commander" (Phase G, G1, user): finds Total
  Commander (its window, or the program to start), tells it to open a
  folder, and puts windows exactly into a half of the screen.

  Owns
  ----
  Nothing (plain functions over the Windows API).

  Knows
  -----
  - Total Commander's main window class (TTOTAL_CMD), its documented
    command line (/O = use the running one, /S = the paths are
    source / target, /L= the source panel's folder) and its registry
    entry (HKCU / HKLM \Software\Ghisler\Total Commander, InstallDir).

  Responsibilities
  ----------------
  - TTotalCommanderLink (1.4): Total Commander as the viewer's file
    manager (uFileManager), registered on Windows; it carries the calls
    below and the follower (uTCFollow).
  - FindTotalCommanderWindow: the running Total Commander's window, 0 if
    none.
  - TotalCommanderExe: the program: the configured path (the program or
    its folder) if it exists, else '' (Day 40: no more looking for an
    installation - there can be several).
  - OpenInTotalCommander: starts it (or passes to the running one) with
    the folder in its active panel.
  - PlaceWindow: a window, restored if minimised or maximised, placed so
    that its visible frame fills the rectangle (Windows 10 / 11 windows
    have invisible borders a few pixels wide: corrected, so two halves
    meet exactly).

  Does NOT
  --------
  - Decide the halves or keep any state (the main form does).
  - Work on other systems: there every function says "not found" /
    False.

  Threads
  -------
  UI thread (window functions). Reads the registry and checks a few
  files: small, only when the user asks for it.

  Uses (MView units)
  ------------------
  interface:      uFileManager
  implementation: uTCFollow
  Libraries:      Classes, SysUtils, Types; Windows, ShellApi, Registry
                  (Windows only)

  Used by
  -------
  uMainForm, uMView, uTCFollow
}

{$mode ObjFPC}{$H+}

interface

uses
  Classes,
  SysUtils,
  Types,
  uFileManager;

type
  { Total Commander as the file manager (1.4). The window is looked up
    at every call (it may have been closed or started meanwhile). }
  TTotalCommanderLink = class(TFileManager)
  private
    FFollower: TObject;          { TTCFollower, made on the first Poll }
    FProgram: string;            { [FileManager] TotalCommander= }
    function Follower: TObject;
  public
    destructor Destroy; override;
    function Name: string; override;
    function IsRunning: Boolean; override;
    function IsShown: Boolean; override;
    function ProgramPath(const AConfigured: string): string; override;
    procedure Configure(const AProgram: string); override;
    function IsConfigured: Boolean; override;
    function Open(const AProgram, AFolder: string): Boolean; override;
    function PlaceAt(const ARect: TRect): Boolean; override;
    function WindowRect(out ARect: TRect): Boolean; override;
    function MoveToWork(const AFrom, ATo: TRect): Boolean; override;
    function Poll(AWantFile: Boolean; out AFolder, AFile: string): Boolean; override;
    function CursorSupported: Boolean; override;
    function PanelItems(out ALeft, ARight: string): Boolean; override;
    function Info: string; override;
    procedure Restart; override;
    function FrontState: Integer; override;
    function PlaceUnder(AWindow: THandle): Boolean; override;
  end;

function FindTotalCommanderWindow: THandle;
{ AConfigured: [FileManager] TotalCommander ('' = none); AWindow: the
  running one's window (0 = none). }
function TotalCommanderExe(const AConfigured: string; AWindow: THandle): string;
{ AFolder '' = just bring it up. True if it could be started. }
function OpenInTotalCommander(const AExe, AFolder: string): Boolean;
{ True if the window was placed (False: e.g. it runs as administrator
  and MView doesn't). }
function PlaceWindow(AWindow: THandle; const ARect: Types.TRect): Boolean;
{ Day 31 (user, two screens): ARect moved from the work area AFrom to
  ATo, at the same place relative to it, and kept inside ATo (made
  smaller only when it is larger than ATo). }
function ShiftIntoWork(const ARect, AFrom, ATo: Types.TRect): Types.TRect;
{ AWindow (another program's) moved from the screen with work area AFrom
  to the one with ATo, its size kept; a maximised one is maximised there.
  False if it could not be moved. }
function MoveWindowToWork(AWindow: THandle; const AFrom, ATo: Types.TRect): Boolean;

implementation

uses
  uTCFollow
{$IFDEF WINDOWS}
  , Windows,
  ShellApi,
  Registry
{$ENDIF}
  ;

{ The window's rectangle (0 = none: False). }
function TotalCommanderWindowRect(AWindow: THandle; out ARect: Types.TRect): Boolean; forward;
function TotalCommanderWindowShown(AWindow: THandle): Boolean; forward;

{ TTotalCommanderLink }

destructor TTotalCommanderLink.Destroy;
begin
  FFollower.Free;
  inherited Destroy;
end;

function TTotalCommanderLink.Follower: TObject;
begin
  if FFollower = nil then
    FFollower := TTCFollower.Create;
  Result := FFollower;
end;

function TTotalCommanderLink.Name: string;
begin
  Result := 'Total Commander';
end;

function TTotalCommanderLink.IsRunning: Boolean;
begin
  Result := FindTotalCommanderWindow <> 0;
end;

function TTotalCommanderLink.IsShown: Boolean;
begin
  Result := TotalCommanderWindowShown(FindTotalCommanderWindow);
end;

function TTotalCommanderLink.ProgramPath(const AConfigured: string): string;
begin
  Result := TotalCommanderExe(AConfigured, FindTotalCommanderWindow);
end;

procedure TTotalCommanderLink.Configure(const AProgram: string);
begin
  FProgram := Trim(AProgram);
end;

{ Day 40 (user): only the configured program (there can be several
  installations); without it VV says it needs its path. }
function TTotalCommanderLink.IsConfigured: Boolean;
begin
  Result := TotalCommanderExe(FProgram, 0) <> '';
end;

function TTotalCommanderLink.Open(const AProgram, AFolder: string): Boolean;
begin
  Result := OpenInTotalCommander(AProgram, AFolder);
end;

function TTotalCommanderLink.PlaceAt(const ARect: TRect): Boolean;
var
  Wnd: THandle;
begin
  Wnd := FindTotalCommanderWindow;
  Result := (Wnd <> 0) and PlaceWindow(Wnd, ARect);
end;

function TTotalCommanderLink.WindowRect(out ARect: TRect): Boolean;
begin
  Result := TotalCommanderWindowRect(FindTotalCommanderWindow, ARect);
end;

{ Dec 24 2026: directly under VV in the z-order (no focus taken). }
function TTotalCommanderLink.PlaceUnder(AWindow: THandle): Boolean;
{$IFDEF WINDOWS}
var
  Wnd: THandle;
{$ENDIF}
begin
  {$IFDEF WINDOWS}
  Wnd := FindTotalCommanderWindow;
  Result := (Wnd <> 0) and (AWindow <> 0) and SetWindowPos(Wnd, AWindow, 0, 0, 0, 0,
    SWP_NOMOVE or SWP_NOSIZE or SWP_NOACTIVATE or SWP_NOOWNERZORDER);
  {$ELSE}
  Result := False;
  {$ENDIF}
end;

{ Dec 23 2026: its main window is the foreground window. }
function TTotalCommanderLink.FrontState: Integer;
{$IFDEF WINDOWS}
var
  Wnd: THandle;
{$ENDIF}
begin
  {$IFDEF WINDOWS}
  Wnd := FindTotalCommanderWindow;
  if (Wnd <> 0) and (THandle(GetForegroundWindow) = Wnd) then
    Result := 1
  else
    Result := 0;
  {$ELSE}
  Result := -1;
  {$ENDIF}
end;

function TTotalCommanderLink.MoveToWork(const AFrom, ATo: TRect): Boolean;
var
  Wnd: THandle;
begin
  Wnd := FindTotalCommanderWindow;
  Result := (Wnd <> 0) and MoveWindowToWork(Wnd, AFrom, ATo);
end;

function TTotalCommanderLink.Poll(AWantFile: Boolean; out AFolder, AFile: string): Boolean;
begin
  Result := TTCFollower(Follower).Poll(AWantFile, AFolder, AFile);
end;

function TTotalCommanderLink.CursorSupported: Boolean;
begin
  Result := (FFollower <> nil) and TTCFollower(FFollower).CursorSupported;
end;

function TTotalCommanderLink.PanelItems(out ALeft, ARight: string): Boolean;
begin
  Result := TTCFollower(Follower).PanelItems(ALeft, ARight);
end;

procedure TTotalCommanderLink.Restart;
begin
  FreeAndNil(FFollower);
end;

function TTotalCommanderLink.Info: string;
begin
  if FFollower = nil then
    Result := ''
  else
    Result := TTCFollower(FFollower).Info;
end;

{$IFDEF WINDOWS}

const
  DWMWA_EXTENDED_FRAME_BOUNDS_ID = 9;
  PROCESS_QUERY_LIMITED_INFORMATION_ID = $1000;
  KEY_WOW64_64KEY_ID = $0100;
  KEY_WOW64_32KEY_ID = $0200;

type
  { A Windows RECT, declared here so no unit's TRect is mixed up. }
  TWinRect = record
    Left, Top, Right, Bottom: LongInt;
  end;

function MViewDwmGetWindowAttribute(AWnd: HWND; AAttribute: DWORD; AValue: Pointer;
  ASize: DWORD): HRESULT; stdcall; external 'dwmapi.dll' name 'DwmGetWindowAttribute';
function MViewGetWindowRect(AWnd: HWND; ARect: Pointer): BOOL; stdcall;
  external 'user32.dll' name 'GetWindowRect';
function MViewGetWindowThreadProcessId(AWnd: HWND; AProcessId: Pointer): DWORD; stdcall;
  external 'user32.dll' name 'GetWindowThreadProcessId';
function MViewQueryFullProcessImageNameW(AProcess: THandle; AFlags: DWORD;
  AName: PWideChar; var ASize: DWORD): BOOL; stdcall;
  external 'kernel32.dll' name 'QueryFullProcessImageNameW';

function ExeOfWindow(AWindow: THandle): string; forward;

{ A main window of the class TTOTAL_CMD whose process really is
  TOTALCMD.EXE or TOTALCMD64.EXE (Day 40, user: another program's window
  of that class, or a leftover, must not be taken for Total Commander and
  moved / resized side by side). }
function FindTotalCommanderWindow: THandle;
var
  Wnd: HWND;
  ExeName: string;
begin
  Result := 0;
  Wnd := FindWindowExW(0, 0, 'TTOTAL_CMD', nil);
  while Wnd <> 0 do
  begin
    ExeName := UpperCase(ExtractFileName(ExeOfWindow(Wnd)));
    if (ExeName = 'TOTALCMD.EXE') or (ExeName = 'TOTALCMD64.EXE') then
      Exit(Wnd);
    Wnd := FindWindowExW(0, Wnd, 'TTOTAL_CMD', nil);
  end;
end;

function TotalCommanderWindowRect(AWindow: THandle; out ARect: Types.TRect): Boolean;
var
  R: TWinRect;
begin
  ARect := Types.Rect(0, 0, 0, 0);
  Result := (AWindow <> 0) and MViewGetWindowRect(AWindow, @R);
  if Result then
    ARect := Types.Rect(R.Left, R.Top, R.Right, R.Bottom);
end;

function TotalCommanderWindowShown(AWindow: THandle): Boolean;
begin
  Result := (AWindow <> 0) and IsWindowVisible(AWindow);
end;

{ The program file of the process that owns AWindow. }
function ExeOfWindow(AWindow: THandle): string;
var
  Pid, Size: DWORD;
  Process: THandle;
  Buffer: array[0..MAX_PATH * 2] of WideChar;
  Name: WideString;
begin
  Result := '';
  if AWindow = 0 then
    Exit;
  Pid := 0;
  MViewGetWindowThreadProcessId(AWindow, @Pid);
  if Pid = 0 then
    Exit;
  Process := OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION_ID, False, Pid);
  if Process = 0 then
    Exit;
  try
    Size := Length(Buffer);
    if MViewQueryFullProcessImageNameW(Process, 0, @Buffer[0], Size) then
    begin
      SetString(Name, PWideChar(@Buffer[0]), Size);
      Result := UTF8Encode(Name);
    end;
  finally
    CloseHandle(Process);
  end;
end;

function ExeInFolder(const AFolder: string): string;
var
  Dir: string;
begin
  Result := '';
  if Trim(AFolder) = '' then
    Exit;
  Dir := IncludeTrailingPathDelimiter(Trim(AFolder));
  if FileExists(Dir + 'TOTALCMD64.EXE') then
    Result := Dir + 'TOTALCMD64.EXE'
  else if FileExists(Dir + 'TOTALCMD.EXE') then
    Result := Dir + 'TOTALCMD.EXE';
end;

function InstallDirFromRegistry(ARoot: HKEY; AAccess: LongWord): string;
var
  Reg: TRegistry;
begin
  Result := '';
  Reg := TRegistry.Create(KEY_READ or AAccess);
  try
    Reg.RootKey := ARoot;
    { OpenKey with the access given at Create (it keeps the WOW64 view). }
    if Reg.OpenKey('Software\Ghisler\Total Commander', False) then
    begin
      if Reg.ValueExists('InstallDir') then
        Result := Reg.ReadString('InstallDir');
      Reg.CloseKey;
    end;
  except
    Result := '';
  end;
  Reg.Free;
end;

function TotalCommanderExe(const AConfigured: string; AWindow: THandle): string;
begin
  { The configured path (the program, or its folder) - only that (Day 40,
    user: there can be several installations; no guessing). }
  Result := Trim(AConfigured);
  if Result <> '' then
  begin
    if FileExists(Result) then
      Exit;
    Result := ExeInFolder(Result);
  end;
end;

function OpenInTotalCommander(const AExe, AFolder: string): Boolean;
var
  Params, Folder: string;
begin
  Result := False;
  if (AExe = '') or not FileExists(AExe) then
    Exit;
  Params := '/O /S';
  Folder := Trim(AFolder);
  { 1.3 (user: started side by side, Total Commander didn't come - the
    last session's folder had been renamed): a folder that isn't there
    is not handed on (Total Commander stops at it); the nearest folder
    above it that is, else none. }
  while (Folder <> '') and not DirectoryExists(Folder) do
  begin
    if SameText(ExtractFileDir(ExcludeTrailingPathDelimiter(Folder)),
      ExcludeTrailingPathDelimiter(Folder)) then
      Folder := ''
    else
      Folder := ExtractFileDir(ExcludeTrailingPathDelimiter(Folder));
  end;
  if Folder <> '' then
  begin
    { A drive's root keeps its backslash; "D:\" in quotes would end in \"
      (read as an escaped quote), so no quotes where no space needs them. }
    if Length(ExcludeTrailingPathDelimiter(Folder)) <= 2 then
      Folder := IncludeTrailingPathDelimiter(ExcludeTrailingPathDelimiter(Folder))
    else
      Folder := ExcludeTrailingPathDelimiter(Folder);
    if Pos(' ', Folder) > 0 then
      Params := Params + ' /L="' + Folder + '"'
    else
      Params := Params + ' /L=' + Folder;
  end;
  Result := ShellExecuteW(0, 'open', PWideChar(UTF8Decode(AExe)), PWideChar(UTF8Decode(Params)),
    nil, SW_SHOWNORMAL) > 32;
end;

function PlaceWindow(AWindow: THandle; const ARect: Types.TRect): Boolean;
var
  Outer, Frame: TWinRect;
  L, T, R, B: Integer;
begin
  Result := False;
  if (AWindow = 0) or not IsWindow(AWindow) then
    Exit;
  if IsIconic(AWindow) or IsZoomed(AWindow) then
    ShowWindow(AWindow, SW_RESTORE);
  { The invisible borders: the window rectangle minus the visible frame. }
  L := 0;
  T := 0;
  R := 0;
  B := 0;
  if MViewGetWindowRect(AWindow, @Outer)
    and (MViewDwmGetWindowAttribute(AWindow, DWMWA_EXTENDED_FRAME_BOUNDS_ID, @Frame,
      SizeOf(Frame)) = S_OK) then
  begin
    L := Frame.Left - Outer.Left;
    T := Frame.Top - Outer.Top;
    R := Outer.Right - Frame.Right;
    B := Outer.Bottom - Frame.Bottom;
  end;
  Result := SetWindowPos(AWindow, 0, ARect.Left - L, ARect.Top - T,
    (ARect.Right - ARect.Left) + L + R, (ARect.Bottom - ARect.Top) + T + B,
    SWP_NOZORDER or SWP_NOACTIVATE);
end;

function MoveWindowToWork(AWindow: THandle; const AFrom, ATo: Types.TRect): Boolean;
var
  Outer, Frame: TWinRect;
  R: Types.TRect;
  Maximised: Boolean;
begin
  Result := False;
  if (AWindow = 0) or not IsWindow(AWindow) then
    Exit;
  Maximised := IsZoomed(AWindow);
  if IsIconic(AWindow) or Maximised then
    ShowWindow(AWindow, SW_RESTORE);
  { Its visible frame (without the invisible borders), as PlaceWindow
    takes it. }
  if not MViewGetWindowRect(AWindow, @Outer) then
    Exit;
  if MViewDwmGetWindowAttribute(AWindow, DWMWA_EXTENDED_FRAME_BOUNDS_ID, @Frame,
    SizeOf(Frame)) <> S_OK then
    Frame := Outer;
  R := ShiftIntoWork(Types.Rect(Frame.Left, Frame.Top, Frame.Right, Frame.Bottom), AFrom, ATo);
  Result := PlaceWindow(AWindow, R);
  if Result and Maximised then
    ShowWindow(AWindow, SW_MAXIMIZE);
end;

{$ELSE}

function MoveWindowToWork(AWindow: THandle; const AFrom, ATo: Types.TRect): Boolean;
begin
  Result := False;
end;

function TotalCommanderWindowRect(AWindow: THandle; out ARect: Types.TRect): Boolean;
begin
  ARect := Types.Rect(0, 0, 0, 0);
  Result := False;
end;

function TotalCommanderWindowShown(AWindow: THandle): Boolean;
begin
  Result := False;
end;

function FindTotalCommanderWindow: THandle;
begin
  Result := 0;
end;

function TotalCommanderExe(const AConfigured: string; AWindow: THandle): string;
begin
  Result := '';
end;

function OpenInTotalCommander(const AExe, AFolder: string): Boolean;
begin
  Result := False;
end;

function PlaceWindow(AWindow: THandle; const ARect: Types.TRect): Boolean;
begin
  Result := False;
end;

{$ENDIF}

function ShiftIntoWork(const ARect, AFrom, ATo: Types.TRect): Types.TRect;
var
  W, H, L, T: Integer;
begin
  W := ARect.Right - ARect.Left;
  H := ARect.Bottom - ARect.Top;
  if W > ATo.Right - ATo.Left then
    W := ATo.Right - ATo.Left;
  if H > ATo.Bottom - ATo.Top then
    H := ATo.Bottom - ATo.Top;
  L := ARect.Left - AFrom.Left + ATo.Left;
  T := ARect.Top - AFrom.Top + ATo.Top;
  if L + W > ATo.Right then
    L := ATo.Right - W;
  if T + H > ATo.Bottom then
    T := ATo.Bottom - H;
  if L < ATo.Left then
    L := ATo.Left;
  if T < ATo.Top then
    T := ATo.Top;
  Result := Types.Rect(L, T, L + W, T + H);
end;

{$IFDEF WINDOWS}
initialization
  RegisterFileManager(dmTotalCommander, TTotalCommanderLink);
{$ENDIF}

end.
