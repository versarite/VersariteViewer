unit uNd2Container;

{
  Unit: uNd2Container

  Purpose
  -------
  Nikon .nd2 files as containers (M4, Dec 4 2026): registers the .nd2
  reader (uNd2File) with the core's containers (uContainers), so an
  .nd2 is a one-time folder, as a .lif is. Nd2MetadataFor gives a
  frame's µm, objective and stage position to uImageScale's metadata
  reader 'Nikon ND2' (as the 'Leica LIF' one there; this unit stays
  free of the LCL, so TestNd2 builds with plain fpc).

  What the entries are
  --------------------
  - Separate pictures (a custom loop - frames captured one by one in
    NIS-Elements, each at its own stage position, brightfield and
    fluorescence mixed, as in the user's Ti files - XY positions, or
    nested loops): one entry per frame, ids 'Frame01' ... ('Frame001'
    from 100 frames), names 'Frame 1    +19.8 s'.
  - One stack (a single z or time loop): one entry, id 'Stack', with
    its frames (side panel: left double-click), shown as the maximum
    projection; a frame's id 'Stack|#z03' / 'Stack|#t03' (1-based), as
    a .lif stack's.

  Owns
  ----
  The cached TNd2File of the frames' lists, the notes and the metadata
  (under a lock). Decoding opens the file on its own (re-entrant: the
  scanner lists while workers decode).

  Threads
  -------
  Any (scanner, decode workers, the metadata reader).

  Uses (MView units)
  ------------------
  interface:      (none)
  implementation: uTypes, uContainers, uNd2File
  Libraries:      SysUtils, SyncObjs

  Used by
  -------
  VersariteImageLab.lpr (its uses list), uImageScale (Nd2MetadataFor),
  test\TestNd2.lpr
}

{$mode ObjFPC}{$H+}

interface

uses
  SysUtils;

{ The frame (0-based) an entry id means: 'Frame03' -> 2; 'Stack' -> -1
  (the projection); 'Stack|#z03' -> 2 (AIsStackFrame). False for an id
  the file can't have. }
function Nd2FrameOfId(const AId: string; ACount: Integer; out AFrame: Integer;
  out AIsStackFrame: Boolean): Boolean;

{ The facts of the image AFileName (a virtual name inside an .nd2):
  µm per pixel (0 = unknown) for the size AWidth x AHeight, microscope,
  objective, and the panel's lines (the file's, then the frame's time
  and stage position). False for any other name. Any thread. }
function Nd2MetadataFor(const AFileName: string; out APixelSize: Double;
  out AWidth, AHeight: Integer; out AMicroscope, AObjective: string;
  out ALines: TStringArray): Boolean;

implementation

uses
  SyncObjs,
  uTypes,
  uContainers,
  uNd2File;

const
  StackId = 'Stack';

var
  CacheLock: TCriticalSection = nil;
  CacheNd2: TNd2File = nil;
  CacheName: string = '';
  CacheAge: LongInt = 0;

function Digits(ACount: Integer): Integer;
begin
  if ACount >= 100 then
    Result := 3
  else
    Result := 2;
  if ACount >= 1000 then
    Result := 4;
end;

function FrameId(AFrame, ACount: Integer): string;
begin
  Result := 'Frame' + Format('%.*d', [Digits(ACount), AFrame + 1]);
end;

function NumberText(AValue: Double; ADigits: Integer): string;
var
  Fmt: TFormatSettings;
begin
  Fmt := DefaultFormatSettings;
  Fmt.DecimalSeparator := '.';
  Result := FloatToStrF(AValue, ffFixed, 15, ADigits, Fmt);
end;

function NumberAfter(const AText: string; AStart: Integer; out AValue: Integer): Boolean;
var
  I: Integer;
begin
  Result := False;
  AValue := 0;
  if AStart > Length(AText) then
    Exit;
  for I := AStart to Length(AText) do
  begin
    if not (AText[I] in ['0'..'9']) or (AValue > 1000000) then
      Exit;
    AValue := AValue * 10 + Ord(AText[I]) - Ord('0');
  end;
  Result := AValue >= 1;
end;

function Nd2FrameOfId(const AId: string; ACount: Integer; out AFrame: Integer;
  out AIsStackFrame: Boolean): Boolean;
var
  N: Integer;
  Tail: string;
begin
  Result := False;
  AFrame := -1;
  AIsStackFrame := False;
  if SameText(AId, StackId) then
    Exit(True);
  if SameText(Copy(AId, 1, 5), 'Frame') then
  begin
    if NumberAfter(AId, 6, N) and (N <= ACount) then
    begin
      AFrame := N - 1;
      Result := True;
    end;
    Exit;
  end;
  { 'Stack|#z03' }
  if SameText(Copy(AId, 1, Length(StackId) + 1), StackId + ContainerSeparator) then
  begin
    Tail := Copy(AId, Length(StackId) + 2, MaxInt);
    if (Length(Tail) >= 3) and (Tail[1] = '#') and (Tail[2] in ['z', 't', 'Z', 'T'])
      and NumberAfter(Tail, 3, N) and (N <= ACount) then
    begin
      AFrame := N - 1;
      AIsStackFrame := True;
      Result := True;
    end;
  end;
end;

{ The cached file (CacheLock held): opened again when the file changed. }
function CachedNd2Locked(const AFile: string): TNd2File;
var
  Age: LongInt;
begin
  Result := nil;
  Age := FileAge(AFile);
  if Age = -1 then
    Exit;
  if (CacheNd2 <> nil) and SameText(CacheName, AFile) and (CacheAge = Age) then
    Exit(CacheNd2);
  FreeAndNil(CacheNd2);
  CacheName := '';
  CacheNd2 := TNd2File.Create;
  if not CacheNd2.Open(AFile) then
  begin
    FreeAndNil(CacheNd2);
    Exit;
  end;
  CacheName := AFile;
  CacheAge := Age;
  Result := CacheNd2;
end;

function FrameName(ANd2: TNd2File; AFrame: Integer): string;
var
  F: TNd2Frame;
begin
  Result := 'Frame ' + IntToStr(AFrame + 1);
  F := ANd2.Frames[AFrame];
  if F.TimeMs >= 0 then
    Result := Result + '    +' + NumberText(F.TimeMs / 1000, 1) + ' s';
end;

function ListNd2(const AFile: string; out AEntries: TContainerEntryArray): Boolean;
var
  Nd2: TNd2File;
  I: Integer;
begin
  AEntries := nil;
  Nd2 := TNd2File.Create;
  try
    Result := Nd2.Open(AFile);
    if not Result then
      Exit;
    if Nd2.Arrangement = naPictures then
    begin
      SetLength(AEntries, Nd2.FrameCount);
      for I := 0 to Nd2.FrameCount - 1 do
      begin
        AEntries[I].Id := FrameId(I, Nd2.FrameCount);
        AEntries[I].Name := FrameName(Nd2, I);
        AEntries[I].Frames := 0;
        AEntries[I].Time := -1;
      end;
    end
    else
    begin
      SetLength(AEntries, 1);
      AEntries[0].Id := StackId;
      AEntries[0].Name := StackId + ' (' + Nd2.Summary + ')';
      AEntries[0].Frames := Nd2.FrameCount;
      AEntries[0].Time := -1;
    end;
  finally
    Nd2.Free;
  end;
end;

{ A stack's frames: ids 'Stack|#z03', names 'z 3    1.00 µm' /
  't 3    5.2 s'. }
function FramesNd2(const AFile, AId: string; out AEntries: TContainerEntryArray): Boolean;
var
  Nd2: TNd2File;
  F: Integer;
  Letter: Char;
  Name: string;
begin
  AEntries := nil;
  Result := False;
  if not SameText(AId, StackId) then
    Exit;
  CacheLock.Enter;
  try
    Nd2 := CachedNd2Locked(AFile);
    if (Nd2 = nil) or (Nd2.Arrangement = naPictures) then
      Exit;
    if Nd2.Arrangement = naDepth then
      Letter := 'z'
    else
      Letter := 't';
    SetLength(AEntries, Nd2.FrameCount);
    for F := 0 to Nd2.FrameCount - 1 do
    begin
      AEntries[F].Id := StackId + ContainerSeparator + '#' + Letter + Format('%.2d', [F + 1]);
      Name := Letter + ' ' + IntToStr(F + 1);
      if (Letter = 't') and (Nd2.Frames[F].TimeMs >= 0) then
        Name := Name + '    ' + NumberText(Nd2.Frames[F].TimeMs / 1000, 1) + ' s'
      else if (Letter = 'z') and (Nd2.ZStep > 0) then
        Name := Name + '    ' + NumberText(F * Nd2.ZStep, 2) + ' µm';
      AEntries[F].Name := Name;
      AEntries[F].Frames := 0;
      if (Letter = 't') and (Nd2.Frames[F].TimeMs >= 0) then
        AEntries[F].Time := Nd2.Frames[F].TimeMs / 1000
      else
        AEntries[F].Time := -1;
    end;
    Result := True;
  finally
    CacheLock.Leave;
  end;
end;

{ The info line's note: a stack 'z 12 × 0.50 µm (projection)'; a
  picture its time and stage position. }
function NoteNd2(const AFile, AId: string): string;
var
  Nd2: TNd2File;
  Frame: Integer;
  IsStackFrame: Boolean;
begin
  Result := '';
  { The UI thread asks: never wait for a list being read. }
  if not CacheLock.TryEnter then
    Exit;
  try
    Nd2 := CachedNd2Locked(AFile);
    if Nd2 = nil then
      Exit;
    if not Nd2FrameOfId(AId, Nd2.FrameCount, Frame, IsStackFrame) then
      Exit;
    if Frame < 0 then
      Result := Nd2.Summary + ' (projection)'
    else if not IsStackFrame then
      Result := Nd2.FrameLine(Frame);
  finally
    CacheLock.Leave;
  end;
end;

function DecodeNd2(const AFile, AId: string; ACancel: TCancelCheck;
  out AWidth, AHeight: Integer; out ARGBA: TBytes; out AError: string): Boolean;
var
  Nd2: TNd2File;
  Frame: Integer;
  IsStackFrame: Boolean;
begin
  AWidth := 0;
  AHeight := 0;
  ARGBA := nil;
  AError := '';
  Result := False;
  Nd2 := TNd2File.Create;
  try
    if not Nd2.Open(AFile) then
    begin
      AError := ExtractFileName(AFile) + ': ' + Nd2.ErrorText;
      Exit;
    end;
    if not Nd2FrameOfId(AId, Nd2.FrameCount, Frame, IsStackFrame) then
    begin
      AError := AId + ' is not in ' + ExtractFileName(AFile) + ' (any more)';
      Exit;
    end;
    if Frame < 0 then
      Result := Nd2.RenderProjectionRGBA(AWidth, AHeight, ARGBA, TNd2Cancel(ACancel))
    else
      Result := Nd2.RenderFrameRGBA(Frame, AWidth, AHeight, ARGBA, TNd2Cancel(ACancel));
    if not Result then
      AError := Nd2.ErrorText;
  finally
    Nd2.Free;
  end;
end;

function Nd2MetadataFor(const AFileName: string; out APixelSize: Double;
  out AWidth, AHeight: Integer; out AMicroscope, AObjective: string;
  out ALines: TStringArray): Boolean;
var
  Nd2File, Id, Line: string;
  Nd2: TNd2File;
  Frame: Integer;
  IsStackFrame: Boolean;
begin
  Result := False;
  APixelSize := 0;
  AWidth := 0;
  AHeight := 0;
  AMicroscope := '';
  AObjective := '';
  ALines := nil;
  if CacheLock = nil then
    Exit;                         { shutting down (finalization ran) }
  if not SplitVirtual(AFileName, Nd2File, Id) then
    Exit;
  if not SameText(ExtractFileExt(Nd2File), '.nd2') then
    Exit;
  CacheLock.Enter;
  try
    Nd2 := CachedNd2Locked(Nd2File);
    if Nd2 = nil then
      Exit;
    if not Nd2FrameOfId(Id, Nd2.FrameCount, Frame, IsStackFrame) then
      Exit;
    APixelSize := Nd2.PixelSize;
    AWidth := Nd2.Width;
    AHeight := Nd2.Height;
    AMicroscope := Nd2.Microscope;
    AObjective := Nd2.Objective;
    ALines := Copy(Nd2.Lines);
    if Frame >= 0 then
    begin
      Line := Nd2.FrameLine(Frame);
      if Line <> '' then
      begin
        SetLength(ALines, Length(ALines) + 1);
        ALines[High(ALines)] := Line;
      end;
    end;
    Result := True;
  finally
    CacheLock.Leave;
  end;
end;

initialization
  CacheLock := TCriticalSection.Create;
  RegisterContainerReader('Nikon ND2', '.nd2', @ListNd2, @DecodeNd2);
  RegisterContainerStacks('.nd2', @FramesNd2, @NoteNd2);

finalization
  FreeAndNil(CacheNd2);
  FreeAndNil(CacheLock);
end.
