unit uContainers;

{
  Unit: uContainers

  Purpose
  -------
  Containers (M2b, Day 25): files that hold several images, such as a
  Leica .lif, are browsed as one-time folders. The microscopy edition
  registers a reader per kind (a container is a one-time folder, see
  Names); the core asks this unit, and only this
  unit, whether a name is a container or an image inside one. With no
  reader registered (MView) every answer is "no" and every code path is
  the old one.

  Names
  -----
  An image inside a container has a "virtual" name: the container's
  full path, '|', the entry's id:

      C:\data\sample.lif|Series009
      C:\data\sample.lif|Folder|Series009      (nested in the file)

  '|' can't occur in a Windows path, so a name with it is always
  virtual, and any code that misses it fails safe (FindFirst and
  FileExists find nothing). Ids never contain '\', '/' or ':' (the
  readers replace them), so ExtractFileDir of a virtual name is still
  the real folder the container lies in.

  A container is a one-time folder (user, Day 25; Dec 4 2026): not a
  folder of the tree (the folder gestures pass it like a file). In its
  folder it is ONE item among the images, at its place in the order,
  shown as its first image, small (DecodeContainerCover). Opened
  (OpenMedia on the container file: the side panel, a double-click on
  its item) it is a listing of its own: the wheel walks through its
  images only (ListedDirectory of an image inside it is the container
  file), and "back" returns to its folder, on its item. ItemDirectory /
  RealFolderOf of an image inside it are still the folder it lies in
  (saving, the file manager).
  (Before Dec 4 its images were listed with the folder's own: a folder
  with a few .nd2 of 30 frames each then hid its own images.)

  Owns
  ----
  The list of registered readers (records).

  Knows
  -----
  Nothing else.

  Responsibilities
  ----------------
  - RegisterContainerReader (an edition's initialization section): the
    extension ('.lif'), a function that lists the entries, one that
    decodes an entry to RGBA.
  - IsContainerName (by extension), IsVirtualName, MakeVirtualName,
    SplitVirtual, ContainerFileOf, ItemDirectory, ListedDirectory,
    ItemExists, RealFolderOf,
    DisplayItemName ('sample.lif › Series009'), ItemBaseName (for the
    names of saved copies: 'sample_Series009').
  - ListContainer: the entries' virtual names, with the container
    file's size and time (an entry's key changes when the file does).
  - DecodeContainerEntry: RGBA pixels of one entry (stacks: the maximum
    projection; a stack's frame by its own id).
  - DecodeContainerCover: the container file's item in its folder - its
    first entry, made small (ContainerCoverSide), made anew each time
    (not stored in the icon folder; user, Dec 4 2026).
  - Stacks (Day 26): RegisterContainerStacks adds to a reader the
    frames of an entry (ListContainerEntries with a virtual name: the
    stack's frames, their ids relative to the container file like any
    entry's) and a note on an entry for the info line
    (ContainerEntryNote: 't 11 × 2.6 s (projection)'). TContainerEntry.
    Frames > 1 marks a stack in a listing.
  A reader that raises counts as "can't read it".
  - Content checks (Dec 23 2026): an extension that ordinary images use
    too (.tif: Thorlabs multipage TIFFs) gets a probe
    (RegisterContainerProbe); such a file is a container only when the
    probe says so (the file has several pages). The answer is kept per
    path (ProbeCache, under a lock); a name without a folder is never
    probed (and isn't a container).

  Does NOT
  --------
  - Read any file format itself.

  Threads
  -------
  Registration before any thread starts (initialization sections).
  Everything else on any thread: the readers must be re-entrant (the
  scanner lists while several workers decode).

  Uses (MView units)
  ------------------
  interface:      uTypes (TCancelCheck)
  Libraries:      SysUtils

  Used by
  -------
  uDirectoryTree, uDirectoryImages, uDirectoryScanner, uNavigator,
  uMediaLoader, uMView, uMainForm, uImageSaver; the edition's readers
}

{$mode ObjFPC}{$H+}

interface

uses
  Classes,
  SysUtils,
  uTypes;

const
  ContainerSeparator = '|';

type
  TContainerEntry = record
    Id: string;          { no '\', '/', ':' or '|' at its ends; unique in the file }
    Name: string;        { shown: 'Series009' }
    Frames: Integer;     { a stack: its frames (> 1); else 0 or 1 (Day 26) }
    Time: Double;        { a stack's frame: seconds since the first; -1 = unknown }
  end;
  TContainerEntryArray = array of TContainerEntry;

  { The entries of AFile, in the file's order; False if it can't be read. }
  TContainerListFunc = function(const AFile: string; out AEntries: TContainerEntryArray): Boolean;
  { One entry as RGBA (R G B A per pixel, rows top down). }
  TContainerDecodeFunc = function(const AFile, AId: string; ACancel: TCancelCheck;
    out AWidth, AHeight: Integer; out ARGBA: TBytes; out AError: string): Boolean;

  { A stack's frames (Day 26): AId is the stack's id; the entries' ids
    are relative to AFile (decoded by the reader's decode function). }
  TContainerFramesFunc = function(const AFile, AId: string;
    out AEntries: TContainerEntryArray): Boolean;
  { A short note on an entry for the info line; '' = none. }
  TContainerNoteFunc = function(const AFile, AId: string): string;
  { Is this file (full path) really a container? For extensions ordinary
    images use too (Dec 23 2026). }
  TContainerProbeFunc = function(const AFile: string): Boolean;

procedure RegisterContainerReader(const AName, AExtension: string;
  AList: TContainerListFunc; ADecode: TContainerDecodeFunc);
{ After RegisterContainerReader for the same extension (Day 26). }
procedure RegisterContainerStacks(const AExtension: string; AFrames: TContainerFramesFunc;
  ANote: TContainerNoteFunc);
{ After RegisterContainerReader for the same extension (Dec 23 2026): a
  file with that extension is a container only if AProbe says so. }
procedure RegisterContainerProbe(const AExtension: string; AProbe: TContainerProbeFunc);
function ContainerReaderCount: Integer;
{ The extension (".zip") reader AIndex takes (0 .. ContainerReaderCount - 1). }
function ContainerReaderExtension(AIndex: Integer): string;

{ A file whose extension a registered reader takes (not a virtual name);
  for an extension with a probe (.tif) only a full path the probe
  accepts (read once per path, then remembered). }
function IsContainerName(const AFileName: string): Boolean;
{ An image inside a container ('...|...'). }
function IsVirtualName(const AName: string): Boolean;
function MakeVirtualName(const AFile, AId: string): string;
{ False (AFile = AName, AId = '') for an ordinary name. }
function SplitVirtual(const AName: string; out AFile, AId: string): Boolean;
{ The container file of a virtual name; an ordinary name as it is. }
function ContainerFileOf(const AName: string): string;
{ The real folder an item belongs to: for an image inside a container,
  the folder the container lies in; else ExtractFileDir (as the core
  always did). For saving next to it, and the file manager. }
function ItemDirectory(const AName: string): string;
{ The listing an item is in (Dec 4 2026): for an image inside a
  container, the container file (opened, it is a listing of its own);
  else ExtractFileDir. }
function ListedDirectory(const AName: string): string;
{ FileExists, for a virtual name that of its container. }
function ItemExists(const AName: string): Boolean;
{ The real folder on disk: where the container lies, or the file's. }
function RealFolderOf(const AName: string): string;
{ For the info line: 'sample.lif › Series009', or the file name. }
function DisplayItemName(const AName: string): string;
{ For the names of saved copies: 'sample_Series009', or the file name
  without its extension. }
function ItemBaseName(const AName: string): string;

{ The virtual names of AFile's entries and the container file's size
  and time. False if no reader takes it or it can't be read. }
function ListContainer(const AFile: string; out ANames: TStringArray;
  out ASize: Int64; out ATime: TDateTime): Boolean;
{ The entries themselves (names for a list). AFile a virtual name (a
  stack inside the container): its frames (Day 26). }
function ListContainerEntries(const AFile: string; out AEntries: TContainerEntryArray): Boolean;
{ The reader's note on an image inside a container; '' = none. }
function ContainerEntryNote(const AName: string): string;
function DecodeContainerEntry(const AName: string; ACancel: TCancelCheck;
  out AWidth, AHeight: Integer; out ARGBA: TBytes; out AError: string): Boolean;

const
  { The longest side of a container's item in its folder (pixels). }
  ContainerCoverSide = 320;

{ The container file AFile as an item of its folder: its first entry (a
  stack: its projection), scaled down to ContainerCoverSide (never up).
  False and AError if it has no entry or can't be read. }
function DecodeContainerCover(const AFile: string; ACancel: TCancelCheck;
  out AWidth, AHeight: Integer; out ARGBA: TBytes; out AError: string): Boolean;

implementation

type
  TReaderRecord = record
    Name: string;
    Extension: string;
    List: TContainerListFunc;
    Decode: TContainerDecodeFunc;
    Frames: TContainerFramesFunc;    { nil = no stacks }
    Note: TContainerNoteFunc;        { nil = no notes }
    Probe: TContainerProbeFunc;      { nil = every file of the extension }
  end;

var
  Readers: array of TReaderRecord;
  { Probe answers per full path (lower case): Objects 1 = container,
    2 = not. Any thread. }
  ProbeLock: TRTLCriticalSection;
  ProbeCache: TStringList = nil;

procedure RegisterContainerReader(const AName, AExtension: string;
  AList: TContainerListFunc; ADecode: TContainerDecodeFunc);
var
  N: Integer;
begin
  if (not Assigned(AList)) or (not Assigned(ADecode)) or (AExtension = '') then
    Exit;
  N := Length(Readers);
  SetLength(Readers, N + 1);
  Readers[N].Name := AName;
  Readers[N].Extension := LowerCase(AExtension);
  Readers[N].List := AList;
  Readers[N].Decode := ADecode;
  Readers[N].Frames := nil;
  Readers[N].Probe := nil;
  Readers[N].Note := nil;
end;

procedure RegisterContainerStacks(const AExtension: string; AFrames: TContainerFramesFunc;
  ANote: TContainerNoteFunc);
var
  I: Integer;
begin
  for I := 0 to High(Readers) do
    if Readers[I].Extension = LowerCase(AExtension) then
    begin
      Readers[I].Frames := AFrames;
      Readers[I].Note := ANote;
    end;
end;

procedure RegisterContainerProbe(const AExtension: string; AProbe: TContainerProbeFunc);
var
  I: Integer;
begin
  for I := 0 to High(Readers) do
    if Readers[I].Extension = LowerCase(AExtension) then
      Readers[I].Probe := AProbe;
end;

{ The probe's answer for AFile, asked once per path. }
function ProbedContainer(AReader: Integer; const AFile: string): Boolean;
const
  MaxRemembered = 50000;
var
  Key: string;
  Index: Integer;
begin
  Result := False;
  if ExtractFilePath(AFile) = '' then
    Exit;                         { a bare name: can't be opened }
  Key := LowerCase(AFile);
  EnterCriticalSection(ProbeLock);
  try
    if ProbeCache = nil then
    begin
      ProbeCache := TStringList.Create;
      ProbeCache.Sorted := True;
      ProbeCache.Duplicates := dupIgnore;
    end;
    Index := ProbeCache.IndexOf(Key);
    if Index >= 0 then
      Exit(PtrInt(ProbeCache.Objects[Index]) = 1);
  finally
    LeaveCriticalSection(ProbeLock);
  end;
  try
    Result := Readers[AReader].Probe(AFile);
  except
    Result := False;
  end;
  EnterCriticalSection(ProbeLock);
  try
    if ProbeCache.Count >= MaxRemembered then
      ProbeCache.Clear;
    if Result then
      ProbeCache.AddObject(Key, TObject(PtrInt(1)))
    else
      ProbeCache.AddObject(Key, TObject(PtrInt(2)));
  finally
    LeaveCriticalSection(ProbeLock);
  end;
end;

function ContainerReaderCount: Integer;
begin
  Result := Length(Readers);
end;

function ContainerReaderExtension(AIndex: Integer): string;
begin
  if (AIndex < 0) or (AIndex > High(Readers)) then
    Exit('');
  Result := Readers[AIndex].Extension;
end;

function ReaderIndexFor(const AFileName: string): Integer;
var
  Ext: string;
  I: Integer;
begin
  Result := -1;
  if Length(Readers) = 0 then
    Exit;
  Ext := LowerCase(ExtractFileExt(AFileName));
  for I := 0 to High(Readers) do
    if Readers[I].Extension = Ext then
      Exit(I);
end;

function IsVirtualName(const AName: string): Boolean;
begin
  Result := Pos(ContainerSeparator, AName) > 0;
end;

function IsContainerName(const AFileName: string): Boolean;
var
  Index: Integer;
begin
  Result := False;
  if (Length(Readers) = 0) or IsVirtualName(AFileName) then
    Exit;
  Index := ReaderIndexFor(AFileName);
  if Index < 0 then
    Exit;
  if Assigned(Readers[Index].Probe) then
    Result := ProbedContainer(Index, AFileName)
  else
    Result := True;
end;

function MakeVirtualName(const AFile, AId: string): string;
begin
  Result := AFile + ContainerSeparator + AId;
end;

function SplitVirtual(const AName: string; out AFile, AId: string): Boolean;
var
  P: Integer;
begin
  P := Pos(ContainerSeparator, AName);
  if P = 0 then
  begin
    AFile := AName;
    AId := '';
    Exit(False);
  end;
  AFile := Copy(AName, 1, P - 1);
  AId := Copy(AName, P + 1, MaxInt);
  Result := True;
end;

function ContainerFileOf(const AName: string): string;
var
  Id: string;
begin
  SplitVirtual(AName, Result, Id);
end;

function ItemDirectory(const AName: string): string;
begin
  { The folder the container lies in (user, Day 25: a .lif is a
    one-time folder; its images are listed with that folder's own). For
    an ordinary name exactly as before (a drive root keeps its slash). }
  Result := ExtractFileDir(ContainerFileOf(AName));
end;

function ListedDirectory(const AName: string): string;
begin
  if IsVirtualName(AName) then
    Result := ContainerFileOf(AName)
  else
    Result := ExtractFileDir(AName);
end;

function ItemExists(const AName: string): Boolean;
begin
  Result := FileExists(ContainerFileOf(AName));
end;

function RealFolderOf(const AName: string): string;
begin
  Result := ExtractFileDir(ContainerFileOf(AName));
end;

function DisplayItemName(const AName: string): string;
var
  FileName, Id: string;
begin
  if SplitVirtual(AName, FileName, Id) then
    Result := ExtractFileName(FileName) + ' › '
      + StringReplace(Id, ContainerSeparator, ' › ', [rfReplaceAll])
  else
    Result := ExtractFileName(AName);
end;

function ItemBaseName(const AName: string): string;
var
  FileName, Id: string;
begin
  if SplitVirtual(AName, FileName, Id) then
    Result := ChangeFileExt(ExtractFileName(FileName), '') + '_'
      + StringReplace(Id, ContainerSeparator, '_', [rfReplaceAll])
  else
    Result := ChangeFileExt(ExtractFileName(AName), '');
end;

function ListContainerEntries(const AFile: string; out AEntries: TContainerEntryArray): Boolean;
var
  Index: Integer;
  FileName, Id: string;
begin
  AEntries := nil;
  Result := False;
  { A stack inside the container: its frames. }
  if SplitVirtual(AFile, FileName, Id) then
  begin
    Index := ReaderIndexFor(FileName);
    if (Index < 0) or not Assigned(Readers[Index].Frames) then
      Exit;
    try
      Result := Readers[Index].Frames(FileName, Id, AEntries);
    except
      Result := False;
    end;
    if not Result then
      AEntries := nil;
    Exit;
  end;
  Index := ReaderIndexFor(AFile);
  if Index < 0 then
    Exit;
  try
    Result := Readers[Index].List(AFile, AEntries);
  except
    Result := False;
  end;
  if not Result then
    AEntries := nil;
end;

function ContainerEntryNote(const AName: string): string;
var
  Index: Integer;
  FileName, Id: string;
begin
  Result := '';
  if not SplitVirtual(AName, FileName, Id) then
    Exit;
  Index := ReaderIndexFor(FileName);
  if (Index < 0) or not Assigned(Readers[Index].Note) then
    Exit;
  try
    Result := Readers[Index].Note(FileName, Id);
  except
    Result := '';
  end;
end;

function ListContainer(const AFile: string; out ANames: TStringArray;
  out ASize: Int64; out ATime: TDateTime): Boolean;
var
  Entries: TContainerEntryArray;
  SearchRec: TSearchRec;
  I: Integer;
begin
  ANames := nil;
  ASize := 0;
  ATime := 0;
  Result := False;
  if not IsContainerName(AFile) then
    Exit;
  { The same fields a folder listing takes, so a key made here matches
    the one the worker makes. }
  if FindFirst(AFile, faAnyFile, SearchRec) <> 0 then
    Exit;
  try
    ASize := SearchRec.Size;
    ATime := FileDateToDateTime(SearchRec.Time);
  finally
    FindClose(SearchRec);
  end;
  if not ListContainerEntries(AFile, Entries) then
    Exit;
  SetLength(ANames, Length(Entries));
  for I := 0 to High(Entries) do
    ANames[I] := MakeVirtualName(AFile, Entries[I].Id);
  Result := True;
end;

function DecodeContainerEntry(const AName: string; ACancel: TCancelCheck;
  out AWidth, AHeight: Integer; out ARGBA: TBytes; out AError: string): Boolean;
var
  FileName, Id: string;
  Index: Integer;
begin
  AWidth := 0;
  AHeight := 0;
  ARGBA := nil;
  AError := '';
  Result := False;
  if not SplitVirtual(AName, FileName, Id) then
  begin
    AError := 'not an image inside a container';
    Exit;
  end;
  Index := ReaderIndexFor(FileName);
  if Index < 0 then
  begin
    AError := 'no reader for ' + ExtractFileExt(FileName) + ' files';
    Exit;
  end;
  try
    Result := Readers[Index].Decode(FileName, Id, ACancel, AWidth, AHeight, ARGBA, AError);
  except
    on E: Exception do
    begin
      Result := False;
      AError := E.Message;
    end;
  end;
  if not Result then
  begin
    ARGBA := nil;
    if AError = '' then
      AError := 'could not read ' + DisplayItemName(AName);
  end;
end;

{ RGBA scaled down so its longest side is AMaxSide (box filter: every
  source pixel counts, so thin bright structures don't vanish). }
procedure ShrinkRGBA(var AWidth, AHeight: Integer; var ARGBA: TBytes; AMaxSide: Integer);
var
  W, H, X, Y, SX, SY, X0, X1, Y0, Y1, C, N: Integer;
  Scale: Double;
  Sum: array[0..3] of Int64;
  Small: TBytes;
  P: PtrInt;
begin
  if (AWidth <= AMaxSide) and (AHeight <= AMaxSide) then
    Exit;
  if AWidth >= AHeight then
    Scale := AMaxSide / AWidth
  else
    Scale := AMaxSide / AHeight;
  W := Round(AWidth * Scale);
  H := Round(AHeight * Scale);
  if W < 1 then W := 1;
  if H < 1 then H := 1;
  SetLength(Small, W * H * 4);
  for Y := 0 to H - 1 do
  begin
    Y0 := (Y * AHeight) div H;
    Y1 := ((Y + 1) * AHeight) div H;
    if Y1 <= Y0 then Y1 := Y0 + 1;
    for X := 0 to W - 1 do
    begin
      X0 := (X * AWidth) div W;
      X1 := ((X + 1) * AWidth) div W;
      if X1 <= X0 then X1 := X0 + 1;
      for C := 0 to 3 do
        Sum[C] := 0;
      N := 0;
      for SY := Y0 to Y1 - 1 do
      begin
        P := (PtrInt(SY) * AWidth + X0) * 4;
        for SX := X0 to X1 - 1 do
        begin
          Inc(Sum[0], ARGBA[P]);
          Inc(Sum[1], ARGBA[P + 1]);
          Inc(Sum[2], ARGBA[P + 2]);
          Inc(Sum[3], ARGBA[P + 3]);
          Inc(P, 4);
          Inc(N);
        end;
      end;
      P := (PtrInt(Y) * W + X) * 4;
      for C := 0 to 3 do
        Small[P + C] := Sum[C] div N;
    end;
  end;
  ARGBA := Small;
  AWidth := W;
  AHeight := H;
end;

function DecodeContainerCover(const AFile: string; ACancel: TCancelCheck;
  out AWidth, AHeight: Integer; out ARGBA: TBytes; out AError: string): Boolean;
var
  Entries: TContainerEntryArray;
begin
  AWidth := 0;
  AHeight := 0;
  ARGBA := nil;
  AError := '';
  Result := False;
  if not IsContainerName(AFile) then
  begin
    AError := 'not a container';
    Exit;
  end;
  if not ListContainerEntries(AFile, Entries) then
  begin
    AError := ExtractFileName(AFile) + ' can''t be read';
    Exit;
  end;
  if Length(Entries) = 0 then
  begin
    AError := 'no images in ' + ExtractFileName(AFile);
    Exit;
  end;
  Result := DecodeContainerEntry(MakeVirtualName(AFile, Entries[0].Id), ACancel,
    AWidth, AHeight, ARGBA, AError);
  if Result then
    ShrinkRGBA(AWidth, AHeight, ARGBA, ContainerCoverSide);
end;

initialization
  InitCriticalSection(ProbeLock);

finalization
  FreeAndNil(ProbeCache);
  DoneCriticalSection(ProbeLock);

end.
