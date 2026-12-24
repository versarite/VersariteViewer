unit uSortFolders;

{
  Unit: uSortFolders

  Purpose
  -------
  The folders of the sort panel (Phase G, G1): the slots the user sorts
  images into (left click on the panel = copy, right click = move), and
  the folders used recently. Only the list and its place in MView.ini;
  no drawing, no file work.

  Owns
  ----
  - FSlots: the slots (folder, name, colour, icon file), in panel order.
  - FRecent: the recently assigned folders, newest first, at most
    MaxRecentFolders.

  Knows
  -----
  - The TCustomIniFile handed to LoadFromIni / SaveToIni (TConfig's).

  Responsibilities
  ----------------
  - Slots: add (a folder dropped on "+"), replace a slot's folder, set
    its colour or icon, remove it. A new slot gets the folder's own name
    ("D:\Sorted\Good" -> "Good") and the first colour not in use.
  - Recent folders: every folder assigned to a slot goes to the front of
    the list (no duplicates).
  - Several lists (Day 27, testers): the slots above are the current
    list's; CycleList goes to the next / previous one, past the last a
    new empty list, then round again. Empty lists are dropped when left.
  - Dynamic lists and pinned folders (Day 32, user): a list can be
    dynamic ([DirList<n>] Dynamic=1): a folder copied or moved into goes
    up one place (NoteUsed), but only when ApplyUse is called - TMView
    does that once the mouse has left the panel, so the list never moves
    under a resting mouse. A pinned folder (Slot<n>Pinned=1, in any list)
    stays on top in the order given; the pinned ones come first, the
    others never climb above them, and Move keeps each in its part
    (SlotRange).
  - Rapid Selection (Day 27, testers): a fixed list of ten slots
    (Selection1 .. Selection9, Selection0 in one folder; keys 1 .. 0),
    shown instead of the current list while on; not one of the cycled
    lists and never written.
  - Named lists and lists that follow a folder (Dec 15 2026, user: too
    many lists to know them by number): [DirList<n>] Name=, shown in the
    panel's header and the list overview; Root= a folder - while the
    image shown is in it (or below), TMView shows this list (the most
    specific root wins; ListForFolder). A list with a name or a root is
    kept even when empty. The overview reorders lists (MoveList), shows
    any of them (ShowList) and moves / copies buttons between them
    (TransferSlot).
  - Read and write each list's [DirList<n>] keys Slot<n>Folder / Name /
    Color / Icon, and [Sort] List (the current one) and Recent<n>: one
    key per value, so any folder name is safe. Old keys of removed slots
    and sections of removed lists are deleted when writing. Slots in
    [Sort] itself (before Day 27) are read as list 1 and moved.
  - Slot colours by name (Green, Blue, Red, Yellow, Orange, Purple,
    Cyan, Grey) and as RGB for drawing.

  Does NOT
  --------
  - Check whether a folder exists (that reads the disk: the file mover
    does it on its thread).
  - Draw the panel, copy or move files, or read the other [Sort] keys
    (TConfig: EdgeDelayMs, Pinned, DeletedFolder, IconFolder,
    TotalCommander).

  Threads
  -------
  UI thread only.

  Uses (MView units)
  ------------------
  None: depends only on the libraries below.
  Libraries:      Classes, SysUtils, IniFiles

  Used by
  -------
  uConfig, uMView, uSortPanel, umainform
}

{$mode ObjFPC}{$H+}

interface

uses
  Classes,
  SysUtils,
  IniFiles,
  Math;

const
  SortSection = 'Sort';
  MaxSortSlots = 256;   { Dec 15 2026 (user): was 64 }
  MaxSortLists = 99;
  ListSectionPrefix = 'DirList';
  { [Sort] List: the folder list shown (1-based). }
  KEY_LIST = 'List';
  { [DirList<n>] Dynamic=1 (Day 32): used folders go up. }
  KEY_DYNAMIC = 'Dynamic';
  { [DirList<n>] Name= / Root= (Dec 15 2026): the list's name; the folder
    it follows. }
  KEY_LIST_NAME = 'Name';
  KEY_LIST_ROOT = 'Root';
  { Rapid Selection: ten slots, keys 1 .. 9, 0. }
  RapidSlots = 10;
  MaxRecentFolders = 8;
  { An old section (M2c pinned containers to the side panel; since Day 25
    they are transient): only erased, never written. }
  ContainersSection = 'Containers';

type

  { Pink and Brown (Day 27): ten colours, one for each Rapid Selection key. }
  TSlotColor = (scGreen, scBlue, scRed, scYellow, scOrange, scPurple, scCyan, scGrey,
    scPink, scBrown);

  TSortSlot = record
    Folder: string;     { full path, without trailing delimiter }
    Name: string;       { shown on the panel }
    Color: TSlotColor;
    Icon: string;       { icon file (name in the icon folder, or a full path); '' = none }
    Pinned: Boolean;    { on top, in the order given (Day 32) }
  end;

  TSortSlots = array of TSortSlot;
  TSortSlotLists = array of TSortSlots;

  { Per list (as FLists): dynamic (Day 32), its name and the folder it
    follows (Dec 15 2026). }
  TSortListInfo = record
    Dynamic: Boolean;
    Name: string;
    Root: string;
  end;
  TSortListInfos = array of TSortListInfo;

  TSortFolders = class(TObject)
  private
    FSlots: TSortSlots;          { the list shown: the current one, or Rapid Selection's }
    FLists: TSortSlotLists;      { all lists; FLists[FCurrent] is behind FSlots }
    FInfo: TSortListInfos;       { per list (as FLists): dynamic, name, root }
    FUsed: TStringList;          { folders used, to go up at the next ApplyUse }
    FCurrent: Integer;
    FRapid: Boolean;
    FRecent: TStringList;
    { Copy / cut / paste of a button (1.1): the entry, cut or copied, and
      the list it was cut from. }
    FClip: TSortSlot;
    FHasClip: Boolean;
    FClipCut: Boolean;
    FClipList: Integer;
    function ClipMatches(const ASlot: TSortSlot): Boolean;
    function FirstFreeColor: TSlotColor;
    procedure StoreCurrent;
    procedure ReadSlots(AIni: TCustomIniFile; const ASection: string; out ASlots: TSortSlots);
    procedure WriteSlots(AIni: TCustomIniFile; const ASection: string; const ASlots: TSortSlots);
    procedure SyncDynamic;
    procedure MoveSlot(AFrom, ATo: Integer);
    { Kept when lists are renumbered: slots, a name or a root. }
    function ListKept(AList: Integer): Boolean;
  public
    constructor Create;
    destructor Destroy; override;

    function Count: Integer;
    function Slot(AIndex: Integer): TSortSlot;
    { The number on slot AIndex's folder: 1, 2, ...; Rapid Selection:
      its key (1 .. 9, 0). }
    function SlotLabel(AIndex: Integer): string;

    { Several lists (Day 27): how many there are (an empty new one
      counts while shown), which one is shown (0-based). }
    function ListCount: Integer;
    property ListIndex: Integer read FCurrent;
    { ADir = 1: the next list, -1: the previous one; past the last
      occupied list a new empty one, then round again. }
    procedure CycleList(ADir: Integer);
    { CycleList(ADir) would show a new, empty list (the arrow is drawn red,
      Day 27). False while there is no occupied list at all. }
    function NextIsNew(ADir: Integer): Boolean;
    { 1.4 (user, Double Commander's cm_RemoteCreateSortFromSubdirs): a new,
      empty list after the occupied ones, shown. False: Rapid Selection,
      or there are MaxSortLists lists already. }
    function NewList: Boolean;
    { Dec 24 2026 (user, the folder lists window): a new, empty list just
      right of AList (after it in the order), shown. False as NewList. }
    function NewListAfter(AList: Integer): Boolean;

    { Named lists, lists that follow a folder, the overview (Dec 15 2026).
      AList: 0-based, < ListCount. }
    function ListName(AList: Integer): string;
    { The name, or "List <n>". }
    function ListTitle(AList: Integer): string;
    procedure SetListName(AList: Integer; const AName: string);
    function ListRoot(AList: Integer): string;
    procedure SetListRoot(AList: Integer; const ARoot: string);
    function ListDynamic(AList: Integer): Boolean;
    { A list's buttons (the shown one's as they are now). }
    function ListSlots(AList: Integer): TSortSlots;
    { Shows list AList (not in Rapid Selection). False if not done. }
    function ShowList(AList: Integer): Boolean;
    { Puts list AFrom at place ATo; the shown one stays shown. }
    procedure MoveList(AFrom, ATo: Integer);
    { Button AIndex of list AFromList to list AToList, before button
      AToIndex there (>= its count: at the end); ACopy: it stays where it
      was too. Within one list: a move. False with the reason (the folder
      is there already, the list is full). }
    function TransferSlot(AFromList, AIndex, AToList, AToIndex: Integer;
      ACopy: Boolean; out AReason: string): Boolean;
    { The list whose root holds AFolder (the longest root), -1 = none. }
    function ListForFolder(const AFolder: string): Integer;
    { A folder (dropped on the list overview, Dec 16 2026) as a new
      button of list AList, before button AIndex (>= its count: at the
      end). False with the reason (there already, the list full). }
    function InsertFolder(AList, AIndex: Integer; const AFolder: string;
      out AReason: string): Boolean;

    { Rapid Selection (Day 27): on = the ten fixed slots, AFolders[0] for
      key 1 .. AFolders[9] for key 0 (full paths; [Sort] RapidFolder1 ..
      RapidFolder0, 1.1); off = the list before (AFolders not used). }
    procedure SetRapid(AOn: Boolean; const AFolders: array of string);
    property Rapid: Boolean read FRapid;

    { AIndex = Count adds a slot (when there is room); otherwise the
      slot's folder is replaced (its name follows the new folder, its
      colour and icon stay). Returns the slot's index, -1 if not done. }
    function SetFolder(AIndex: Integer; const AFolder: string): Integer;
    procedure SetColor(AIndex: Integer; AColor: TSlotColor);
    procedure SetIcon(AIndex: Integer; const AIcon: string);
    procedure SetName(AIndex: Integer; const AName: string);
    procedure Remove(AIndex: Integer);
    { ATo is kept within AFrom's part of the list (SlotRange). }
    procedure Move(AFrom, ATo: Integer);

    { Dynamic sorting and pinning (Day 32, user). Dynamic: the list shown
      (never Rapid Selection). }
    function Dynamic: Boolean;
    procedure SetDynamic(AOn: Boolean);
    function PinnedCount: Integer;
    { Pins (on top, below the last pinned one) or unpins (first below the
      pinned ones) slot AIndex; its new index. }
    function SetPinned(AIndex: Integer; AOn: Boolean): Integer;
    { Where slot AIndex may go: the pinned part or the rest. }
    procedure SlotRange(AIndex: Integer; out ALow, AHigh: Integer);
    { A copy / move into AFolder is done: in a dynamic list it goes up
      one place at the next ApplyUse (not pinned ones, never above them). }
    procedure NoteUsed(const AFolder: string);
    function HasUse: Boolean;
    { Moves them; True if the list changed. Also done before another
      list is shown and before Rapid Selection. }
    function ApplyUse: Boolean;

    { Copy / cut / paste of a button between the lists (1.1, testers).
      Copy and Cut remember the entry; a cut one stays where it is,
      dimmed (IsCutSlot), until it is pasted (then it leaves its place)
      or the cut is cancelled. PasteSlot puts it after AAfter (-1 = on
      top) in the list shown: its index, or -1 with the reason. A copy
      can be pasted again; a folder the list has already is not added. }
    procedure CopySlot(AIndex: Integer; ACut: Boolean);
    function PasteSlot(AAfter: Integer; out AReason: string): Integer;
    procedure CancelCut;
    function HasClip: Boolean;
    function ClipIsCut: Boolean;
    function ClipName: string;
    function IsCutSlot(AIndex: Integer): Boolean;

    procedure AddRecent(const AFolder: string);
    function Recent: TStrings;

    procedure Assign(ASource: TSortFolders);
    { No slots, no recent folders. }
    procedure Clear;
    procedure LoadFromIni(AIni: TCustomIniFile);
    procedure SaveToIni(AIni: TCustomIniFile);
  end;


function SlotColorName(AColor: TSlotColor): string;
function ParseSlotColor(const AName: string; ADefault: TSlotColor): TSlotColor;
{ $00BBGGRR, as TColor. }
function SlotColorValue(AColor: TSlotColor): LongWord;
{ The last part of a folder: "D:\Sorted\Good" -> "Good" ("D:\" -> "D:"). }
function FolderDisplayName(const AFolder: string): string;
{ The icon name a slot finds by itself (stage 2): its folder's last part
  without characters a file name can't have ("D:\" -> "D"); 'icon' if
  nothing is left. "D:\Sorted\Good" -> "Good" (Good.ico / Good.png). }
function IconBaseName(const AFolder: string): string;

implementation

const
  ColorNames: array[TSlotColor] of string =
    ('Green', 'Blue', 'Red', 'Yellow', 'Orange', 'Purple', 'Cyan', 'Grey', 'Pink', 'Brown');
  { $00BBGGRR }
  ColorValues: array[TSlotColor] of LongWord =
    ($0040A040, $00D07030, $003838D0, $0020C8E0, $002090F0, $00B04890, $00C0B030, $00909090,
     $00A060E8, $00305C8C);

function SlotColorName(AColor: TSlotColor): string;
begin
  Result := ColorNames[AColor];
end;

function ParseSlotColor(const AName: string; ADefault: TSlotColor): TSlotColor;
var
  C: TSlotColor;
begin
  for C := Low(TSlotColor) to High(TSlotColor) do
    if SameText(Trim(AName), ColorNames[C]) then
      Exit(C);
  Result := ADefault;
end;

function SlotColorValue(AColor: TSlotColor): LongWord;
begin
  Result := ColorValues[AColor];
end;

function FolderDisplayName(const AFolder: string): string;
var
  F: string;
begin
  F := ExcludeTrailingPathDelimiter(Trim(AFolder));
  Result := ExtractFileName(F);
  if Result = '' then
    Result := F;
end;

{ TSortFolders }

{ The pinned slots first, each part in its order (Day 32). }
procedure PinnedFirst(var ASlots: TSortSlots);
var
  Sorted: TSortSlots;
  I, N: Integer;
begin
  SetLength(Sorted, Length(ASlots));
  N := 0;
  for I := 0 to High(ASlots) do
    if ASlots[I].Pinned then
    begin
      Sorted[N] := ASlots[I];
      Inc(N);
    end;
  for I := 0 to High(ASlots) do
    if not ASlots[I].Pinned then
    begin
      Sorted[N] := ASlots[I];
      Inc(N);
    end;
  ASlots := Sorted;
end;

constructor TSortFolders.Create;
begin
  inherited Create;
  FRecent := TStringList.Create;
  FUsed := TStringList.Create;
  SetLength(FLists, 1);
  SyncDynamic;
  FCurrent := 0;
end;

destructor TSortFolders.Destroy;
begin
  FUsed.Free;
  FRecent.Free;
  inherited Destroy;
end;

{ FInfo as long as FLists (a new list: not dynamic, no name, no root). }
procedure TSortFolders.SyncDynamic;
var
  I, Old: Integer;
begin
  Old := Length(FInfo);
  SetLength(FInfo, Length(FLists));
  for I := Old to High(FInfo) do
    FInfo[I] := Default(TSortListInfo);
end;

function TSortFolders.ListKept(AList: Integer): Boolean;
begin
  Result := (AList >= 0) and (AList <= High(FLists))
    and ((Length(FLists[AList]) > 0)
      or ((AList <= High(FInfo)) and ((FInfo[AList].Name <> '') or (FInfo[AList].Root <> ''))));
end;

function TSortFolders.Dynamic: Boolean;
begin
  Result := (not FRapid) and (FCurrent >= 0) and (FCurrent <= High(FInfo))
    and FInfo[FCurrent].Dynamic;
end;

procedure TSortFolders.SetDynamic(AOn: Boolean);
begin
  if FRapid then
    Exit;
  SyncDynamic;
  if (FCurrent >= 0) and (FCurrent <= High(FInfo)) then
    FInfo[FCurrent].Dynamic := AOn;
  if not AOn then
    FUsed.Clear;
end;

function TSortFolders.PinnedCount: Integer;
var
  I: Integer;
begin
  Result := 0;
  if FRapid then
    Exit;
  for I := 0 to High(FSlots) do
    if FSlots[I].Pinned then
      Inc(Result);
end;

function TSortFolders.SetPinned(AIndex: Integer; AOn: Boolean): Integer;
var
  N: Integer;
begin
  Result := AIndex;
  if FRapid or (AIndex < 0) or (AIndex >= Length(FSlots)) or (FSlots[AIndex].Pinned = AOn) then
    Exit;
  N := PinnedCount;
  FSlots[AIndex].Pinned := AOn;
  { Pinned: below the last pinned one (N, before this one counts); unpinned:
    the first of the rest (the pinned ones are now N - 1). }
  if AOn then
    Result := N
  else
    Result := N - 1;
  MoveSlot(AIndex, Result);
  StoreCurrent;
end;

procedure TSortFolders.SlotRange(AIndex: Integer; out ALow, AHigh: Integer);
var
  N: Integer;
begin
  N := PinnedCount;
  if (AIndex >= 0) and (AIndex < Length(FSlots)) and FSlots[AIndex].Pinned then
  begin
    ALow := 0;
    AHigh := N - 1;
  end
  else
  begin
    ALow := N;
    AHigh := High(FSlots);
  end;
end;

procedure TSortFolders.NoteUsed(const AFolder: string);
var
  F: string;
begin
  if not Dynamic or (Trim(AFolder) = '') then
    Exit;
  F := ExcludeTrailingPathDelimiter(AFolder);
  { Once per ApplyUse (1.4). A run of files sorted one after the other
    into the same folder is noted only once: TMView (TFileJob.SameRun). }
  if FUsed.IndexOf(F) < 0 then
    FUsed.Add(F);
end;

function TSortFolders.HasUse: Boolean;
begin
  Result := FUsed.Count > 0;
end;

function TSortFolders.ApplyUse: Boolean;
var
  K, I, Here, N: Integer;
  S: TSortSlot;
begin
  Result := False;
  if FUsed.Count = 0 then
    Exit;
  if Dynamic then
  begin
    N := PinnedCount;
    for K := 0 to FUsed.Count - 1 do
    begin
      Here := -1;
      for I := 0 to High(FSlots) do
        if SameText(FSlots[I].Folder, FUsed[K]) then
        begin
          Here := I;
          Break;
        end;
      { One place up; pinned ones stay, the others not above them. }
      if (Here > N) and not FSlots[Here].Pinned then
      begin
        S := FSlots[Here - 1];
        FSlots[Here - 1] := FSlots[Here];
        FSlots[Here] := S;
        Result := True;
      end;
    end;
    if Result then
      StoreCurrent;
  end;
  FUsed.Clear;
end;

function TSortFolders.Count: Integer;
begin
  Result := Length(FSlots);
end;

function TSortFolders.Slot(AIndex: Integer): TSortSlot;
begin
  Result := FSlots[AIndex];
end;

function TSortFolders.SlotLabel(AIndex: Integer): string;
begin
  if FRapid then
    Result := IntToStr((AIndex + 1) mod 10)
  else
    Result := IntToStr(AIndex + 1);
end;

{ The shown list back into FLists (it is worked on in FSlots). }
procedure TSortFolders.StoreCurrent;
begin
  if not FRapid then
    FLists[FCurrent] := Copy(FSlots, 0, Length(FSlots));
end;

function TSortFolders.ListCount: Integer;
begin
  Result := Length(FLists);
end;

procedure TSortFolders.CycleList(ADir: Integer);
var
  Kept: TSortSlotLists;
  KeptDynamic: TSortListInfos;
  I, Pos, Occupied, NewClip: Integer;
begin
  NewClip := -1;
  if FRapid or (ADir = 0) then
    Exit;
  ApplyUse;
  StoreCurrent;
  SyncDynamic;
  { Empty lists go (not named ones, Dec 15 2026); the empty one shown
    stands for "new". }
  Kept := nil;
  KeptDynamic := nil;
  Pos := -1;
  for I := 0 to High(FLists) do
    if ListKept(I) then
    begin
      if I = FCurrent then
        Pos := Length(Kept);
      if I = FClipList then
        NewClip := Length(Kept);         { the cut one's list, renumbered }
      SetLength(Kept, Length(Kept) + 1);
      Kept[High(Kept)] := FLists[I];
      SetLength(KeptDynamic, Length(Kept));
      KeptDynamic[High(KeptDynamic)] := FInfo[I];
    end;
  FClipList := NewClip;
  Occupied := Length(Kept);
  if Pos < 0 then
    Pos := Occupied;                  { on the new, empty list }
  { Positions 0 .. Occupied - 1, and Occupied = a new empty list. }
  if ADir > 0 then
    Pos := (Pos + 1) mod (Occupied + 1)
  else
    Pos := (Pos + Occupied) mod (Occupied + 1);
  if (Pos = Occupied) and (Occupied >= MaxSortLists) then
    Pos := 0;
  if Pos = Occupied then
  begin
    SetLength(Kept, Occupied + 1);
    Kept[Occupied] := nil;
  end;
  if Length(Kept) = 0 then
    SetLength(Kept, 1);
  FLists := Kept;
  FInfo := KeptDynamic;
  SyncDynamic;
  FCurrent := Pos;
  FSlots := Copy(FLists[FCurrent], 0, Length(FLists[FCurrent]));
end;

function TSortFolders.NewList: Boolean;
var
  Kept: TSortSlotLists;
  KeptDynamic: TSortListInfos;
  I, NewClip: Integer;
begin
  Result := False;
  if FRapid then
    Exit;
  ApplyUse;
  StoreCurrent;
  SyncDynamic;
  { As CycleList: empty lists go, the others keep their order. }
  Kept := nil;
  KeptDynamic := nil;
  NewClip := -1;
  for I := 0 to High(FLists) do
    if ListKept(I) then
    begin
      if I = FClipList then
        NewClip := Length(Kept);
      SetLength(Kept, Length(Kept) + 1);
      Kept[High(Kept)] := FLists[I];
      SetLength(KeptDynamic, Length(Kept));
      KeptDynamic[High(KeptDynamic)] := FInfo[I];
    end;
  if Length(Kept) >= MaxSortLists then
    Exit;
  SetLength(Kept, Length(Kept) + 1);
  Kept[High(Kept)] := nil;
  SetLength(KeptDynamic, Length(Kept));
  KeptDynamic[High(KeptDynamic)] := Default(TSortListInfo);
  FClipList := NewClip;
  FLists := Kept;
  FInfo := KeptDynamic;
  SyncDynamic;
  FCurrent := High(FLists);
  FSlots := nil;
  Result := True;
end;

function TSortFolders.NextIsNew(ADir: Integer): Boolean;
var
  I, Pos, Occupied: Integer;
begin
  Result := False;
  if FRapid or (ADir = 0) then
    Exit;
  { As CycleList counts: the occupied lists, the shown one by FSlots. }
  Occupied := 0;
  Pos := -1;
  for I := 0 to High(FLists) do
  begin
    if I = FCurrent then
    begin
      if (Length(FSlots) = 0) and not ListKept(I) then
        Continue;
      Pos := Occupied;
    end
    else if not ListKept(I) then
      Continue;
    Inc(Occupied);
  end;
  if Occupied = 0 then
    Exit;
  if Pos < 0 then
    Pos := Occupied;
  if ADir > 0 then
    Pos := (Pos + 1) mod (Occupied + 1)
  else
    Pos := (Pos + Occupied) mod (Occupied + 1);
  Result := (Pos = Occupied) and (Occupied < MaxSortLists);
end;

procedure TSortFolders.SetRapid(AOn: Boolean; const AFolders: array of string);
const
  Colors: array[0..RapidSlots - 1] of TSlotColor =
    (scGreen, scBlue, scRed, scYellow, scOrange, scPurple, scCyan, scGrey, scPink, scBrown);
var
  I: Integer;
  Folder: string;
begin
  if AOn then
  begin
    ApplyUse;
    StoreCurrent;
    SetLength(FSlots, RapidSlots);
    for I := 0 to RapidSlots - 1 do
    begin
      if I <= High(AFolders) then
        Folder := ExcludeTrailingPathDelimiter(Trim(AFolders[I]))
      else
        Folder := '';
      FSlots[I].Folder := Folder;
      FSlots[I].Name := ExtractFileName(Folder);
      if FSlots[I].Name = '' then
        FSlots[I].Name := Folder;
      FSlots[I].Color := Colors[I];
      FSlots[I].Icon := '-';           { the numbered folder, never an icon }
      FSlots[I].Pinned := False;
    end;
    FRapid := True;
  end
  else if FRapid then
  begin
    FRapid := False;
    FSlots := Copy(FLists[FCurrent], 0, Length(FLists[FCurrent]));
  end;
end;

function TSortFolders.FirstFreeColor: TSlotColor;
var
  C: TSlotColor;
  I: Integer;
  Used: Boolean;
begin
  for C := Low(TSlotColor) to High(TSlotColor) do
  begin
    Used := False;
    for I := 0 to High(FSlots) do
      if FSlots[I].Color = C then
        Used := True;
    if not Used then
      Exit(C);
  end;
  { All in use: go round. }
  Result := TSlotColor(Length(FSlots) mod (Ord(High(TSlotColor)) + 1));
end;

function TSortFolders.SetFolder(AIndex: Integer; const AFolder: string): Integer;
var
  F: string;
begin
  Result := -1;
  F := ExcludeTrailingPathDelimiter(Trim(AFolder));
  if (F = '') or FRapid then
    Exit;
  if (AIndex = Length(FSlots)) and (Length(FSlots) < MaxSortSlots) then
  begin
    SetLength(FSlots, Length(FSlots) + 1);
    FSlots[AIndex].Color := FirstFreeColor;
    FSlots[AIndex].Icon := '';
    FSlots[AIndex].Pinned := False;
  end
  else if (AIndex < 0) or (AIndex >= Length(FSlots)) then
    Exit;
  FSlots[AIndex].Folder := F;
  FSlots[AIndex].Name := FolderDisplayName(F);
  AddRecent(F);
  Result := AIndex;
end;

procedure TSortFolders.SetColor(AIndex: Integer; AColor: TSlotColor);
begin
  if not FRapid and (AIndex >= 0) and (AIndex < Length(FSlots)) then
    FSlots[AIndex].Color := AColor;
end;

procedure TSortFolders.SetIcon(AIndex: Integer; const AIcon: string);
begin
  if not FRapid and (AIndex >= 0) and (AIndex < Length(FSlots)) then
    FSlots[AIndex].Icon := Trim(AIcon);
end;

procedure TSortFolders.SetName(AIndex: Integer; const AName: string);
begin
  if not FRapid and (AIndex >= 0) and (AIndex < Length(FSlots)) and (Trim(AName) <> '') then
    FSlots[AIndex].Name := Trim(AName);
end;

procedure TSortFolders.Remove(AIndex: Integer);
var
  I: Integer;
begin
  if FRapid or (AIndex < 0) or (AIndex >= Length(FSlots)) then
    Exit;
  for I := AIndex to High(FSlots) - 1 do
    FSlots[I] := FSlots[I + 1];
  SetLength(FSlots, Length(FSlots) - 1);
end;

procedure TSortFolders.Move(AFrom, ATo: Integer);
var
  Low_, High_: Integer;
begin
  if FRapid or (AFrom < 0) or (AFrom >= Length(FSlots)) then
    Exit;
  { Within its part (Day 32): pinned among the pinned, the rest below. }
  SlotRange(AFrom, Low_, High_);
  MoveSlot(AFrom, EnsureRange(ATo, Low_, Max(Low_, High_)));
end;

procedure TSortFolders.MoveSlot(AFrom, ATo: Integer);
var
  S: TSortSlot;
  I: Integer;
begin
  if FRapid or (AFrom < 0) or (AFrom >= Length(FSlots)) or (ATo < 0) or (ATo >= Length(FSlots))
    or (AFrom = ATo) then
    Exit;
  S := FSlots[AFrom];
  if AFrom < ATo then
    for I := AFrom to ATo - 1 do
      FSlots[I] := FSlots[I + 1]
  else
    for I := AFrom downto ATo + 1 do
      FSlots[I] := FSlots[I - 1];
  FSlots[ATo] := S;
end;

function TSortFolders.ClipMatches(const ASlot: TSortSlot): Boolean;
begin
  Result := SameText(ASlot.Folder, FClip.Folder) and (ASlot.Name = FClip.Name);
end;

procedure TSortFolders.CopySlot(AIndex: Integer; ACut: Boolean);
begin
  if FRapid or (AIndex < 0) or (AIndex >= Length(FSlots)) then
    Exit;
  FClip := FSlots[AIndex];
  FHasClip := True;
  FClipCut := ACut;
  FClipList := FCurrent;
end;

procedure TSortFolders.CancelCut;
begin
  if FHasClip and FClipCut then
    FHasClip := False;
end;

function TSortFolders.HasClip: Boolean;
begin
  Result := FHasClip and not FRapid;
end;

function TSortFolders.ClipIsCut: Boolean;
begin
  Result := FHasClip and FClipCut;
end;

function TSortFolders.ClipName: string;
begin
  if FHasClip then
    Result := FClip.Name
  else
    Result := '';
end;

function TSortFolders.IsCutSlot(AIndex: Integer): Boolean;
begin
  Result := FHasClip and FClipCut and not FRapid and (FClipList = FCurrent)
    and (AIndex >= 0) and (AIndex < Length(FSlots)) and ClipMatches(FSlots[AIndex]);
end;

function TSortFolders.PasteSlot(AAfter: Integer; out AReason: string): Integer;
var
  I, J, L, Here: Integer;
  Found: Boolean;
begin
  Result := -1;
  AReason := '';
  if not FHasClip or FRapid then
  begin
    AReason := 'nothing to paste';
    Exit;
  end;
  AAfter := EnsureRange(AAfter, -1, High(FSlots));
  { The folder in this list already: a cut one from this list moves; a
    copy (or one cut elsewhere) is not added twice. }
  Here := -1;
  for I := 0 to High(FSlots) do
    if SameText(FSlots[I].Folder, FClip.Folder) then
      Here := I;
  if Here >= 0 then
  begin
    if FClipCut and (FClipList = FCurrent) and ClipMatches(FSlots[Here]) then
    begin
      { A move within the list. }
      if Here <= AAfter then
        Dec(AAfter);
      for I := Here to High(FSlots) - 1 do
        FSlots[I] := FSlots[I + 1];
      SetLength(FSlots, Length(FSlots) - 1);
    end
    else
    begin
      AReason := FClip.Name + ' is in this list already';
      Exit;
    end;
  end
  else
  begin
    if Length(FSlots) >= MaxSortSlots then
    begin
      AReason := Format('this list is full (%d buttons)', [MaxSortSlots]);
      Exit;
    end;
    { A cut one leaves the list it was cut from (that one first, else
      wherever it is). }
    if FClipCut then
    begin
      StoreCurrent;
      Found := False;
      for J := -1 to High(FLists) do
      begin
        if J = -1 then
          L := FClipList
        else
          L := J;
        if (L < 0) or (L > High(FLists)) or (L = FCurrent) then
          Continue;
        for I := 0 to High(FLists[L]) do
          if ClipMatches(FLists[L][I]) then
          begin
            Delete(FLists[L], I, 1);
            Found := True;
            Break;
          end;
        if Found then
          Break;
      end;
    end;
  end;
  { In after AAfter. }
  SetLength(FSlots, Length(FSlots) + 1);
  for I := High(FSlots) downto AAfter + 2 do
    FSlots[I] := FSlots[I - 1];
  FSlots[AAfter + 1] := FClip;
  Result := AAfter + 1;
  { A pinned one stays among the pinned, an unpinned one below them. }
  PinnedFirst(FSlots);
  for I := 0 to High(FSlots) do
    if SameText(FSlots[I].Folder, FClip.Folder) and (FSlots[I].Name = FClip.Name) then
      Result := I;
  StoreCurrent;
  if FClipCut then
    FHasClip := False;
end;

{ ---- Named lists, roots, the overview (Dec 15 2026) ---- }

function TSortFolders.ListName(AList: Integer): string;
begin
  if (AList >= 0) and (AList <= High(FInfo)) then
    Result := FInfo[AList].Name
  else
    Result := '';
end;

function TSortFolders.ListTitle(AList: Integer): string;
begin
  Result := ListName(AList);
  if Result = '' then
    Result := 'List ' + IntToStr(AList + 1);
end;

procedure TSortFolders.SetListName(AList: Integer; const AName: string);
begin
  SyncDynamic;
  if (AList >= 0) and (AList <= High(FInfo)) then
    FInfo[AList].Name := Trim(AName);
end;

function TSortFolders.ListRoot(AList: Integer): string;
begin
  if (AList >= 0) and (AList <= High(FInfo)) then
    Result := FInfo[AList].Root
  else
    Result := '';
end;

procedure TSortFolders.SetListRoot(AList: Integer; const ARoot: string);
begin
  SyncDynamic;
  if (AList >= 0) and (AList <= High(FInfo)) then
    FInfo[AList].Root := ExcludeTrailingPathDelimiter(Trim(ARoot));
end;

function TSortFolders.ListDynamic(AList: Integer): Boolean;
begin
  Result := (AList >= 0) and (AList <= High(FInfo)) and FInfo[AList].Dynamic;
end;

function TSortFolders.ListSlots(AList: Integer): TSortSlots;
begin
  if (AList = FCurrent) and not FRapid then
    Result := Copy(FSlots, 0, Length(FSlots))
  else if (AList >= 0) and (AList <= High(FLists)) then
    Result := Copy(FLists[AList], 0, Length(FLists[AList]))
  else
    Result := nil;
end;

function TSortFolders.ShowList(AList: Integer): Boolean;
begin
  Result := False;
  if FRapid or (AList < 0) or (AList > High(FLists)) then
    Exit;
  if AList = FCurrent then
    Exit(True);
  ApplyUse;
  StoreCurrent;
  FCurrent := AList;
  FSlots := Copy(FLists[FCurrent], 0, Length(FLists[FCurrent]));
  Result := True;
end;

function TSortFolders.NewListAfter(AList: Integer): Boolean;
var
  I, Pos: Integer;
begin
  { Where AList will be once NewList has dropped the empty lists: the
    kept ones before it (and it, if kept). }
  StoreCurrent;
  Pos := 0;
  for I := 0 to Min(AList, High(FLists)) do
    if ListKept(I) then
      Inc(Pos);
  Result := NewList;
  if Result and (FCurrent <> Pos) then
    MoveList(FCurrent, Pos);
end;

procedure TSortFolders.MoveList(AFrom, ATo: Integer);
var
  L: TSortSlots;
  Info: TSortListInfo;
  I: Integer;

  { Where list number AOld ends up. }
  function Moved(AOld: Integer): Integer;
  begin
    if AOld = AFrom then
      Result := ATo
    else if (AFrom < ATo) and (AOld > AFrom) and (AOld <= ATo) then
      Result := AOld - 1
    else if (AFrom > ATo) and (AOld >= ATo) and (AOld < AFrom) then
      Result := AOld + 1
    else
      Result := AOld;
  end;

begin
  if (AFrom < 0) or (AFrom > High(FLists)) then
    Exit;
  ATo := EnsureRange(ATo, 0, High(FLists));
  if AFrom = ATo then
    Exit;
  StoreCurrent;
  SyncDynamic;
  L := FLists[AFrom];
  Info := FInfo[AFrom];
  if AFrom < ATo then
    for I := AFrom to ATo - 1 do
    begin
      FLists[I] := FLists[I + 1];
      FInfo[I] := FInfo[I + 1];
    end
  else
    for I := AFrom downto ATo + 1 do
    begin
      FLists[I] := FLists[I - 1];
      FInfo[I] := FInfo[I - 1];
    end;
  FLists[ATo] := L;
  FInfo[ATo] := Info;
  FCurrent := Moved(FCurrent);
  if FClipList >= 0 then
    FClipList := Moved(FClipList);
end;

function TSortFolders.TransferSlot(AFromList, AIndex, AToList, AToIndex: Integer;
  ACopy: Boolean; out AReason: string): Boolean;
var
  S: TSortSlot;
  Src, Dst: TSortSlots;
  I: Integer;
begin
  Result := False;
  AReason := '';
  if (AFromList < 0) or (AFromList > High(FLists)) or (AToList < 0)
    or (AToList > High(FLists)) then
    Exit;
  StoreCurrent;
  Src := FLists[AFromList];
  if (AIndex < 0) or (AIndex > High(Src)) then
    Exit;
  S := Src[AIndex];
  if AFromList = AToList then
  begin
    { Within the list: a move (pinned ones among the pinned). }
    if ACopy then
    begin
      AReason := S.Name + ' is in this list already';
      Exit;
    end;
    if AToIndex > AIndex then
      Dec(AToIndex);
    AToIndex := EnsureRange(AToIndex, 0, High(Src));
    if AToIndex = AIndex then
      Exit(True);
    Dst := Copy(Src, 0, Length(Src));
    Delete(Dst, AIndex, 1);
    Insert(S, Dst, AToIndex);
    PinnedFirst(Dst);
    FLists[AToList] := Dst;
  end
  else
  begin
    Dst := FLists[AToList];
    for I := 0 to High(Dst) do
      if SameText(Dst[I].Folder, S.Folder) then
      begin
        AReason := S.Name + ' is in "' + ListTitle(AToList) + '" already';
        Exit;
      end;
    if Length(Dst) >= MaxSortSlots then
    begin
      AReason := Format('"%s" is full (%d buttons)', [ListTitle(AToList), MaxSortSlots]);
      Exit;
    end;
    Dst := Copy(Dst, 0, Length(Dst));
    Insert(S, Dst, EnsureRange(AToIndex, 0, Length(Dst)));
    PinnedFirst(Dst);
    FLists[AToList] := Dst;
    if not ACopy then
    begin
      Src := Copy(Src, 0, Length(Src));
      Delete(Src, AIndex, 1);
      FLists[AFromList] := Src;
    end;
  end;
  { The shown list follows. }
  if not FRapid then
    FSlots := Copy(FLists[FCurrent], 0, Length(FLists[FCurrent]));
  Result := True;
end;

function TSortFolders.ListForFolder(const AFolder: string): Integer;
var
  I, Best: Integer;
  F, R: string;
begin
  Result := -1;
  F := ExcludeTrailingPathDelimiter(Trim(AFolder));
  if F = '' then
    Exit;
  Best := -1;
  for I := 0 to High(FInfo) do
  begin
    if I > High(FLists) then
      Break;
    R := FInfo[I].Root;
    if R = '' then
      Continue;
    { The root itself, or below it (not "D:\Microx" for "D:\Micro"). }
    if SameText(F, R) or ((Length(F) > Length(R)) and SameText(Copy(F, 1, Length(R)), R)
      and (F[Length(R) + 1] in ['\', '/'])) then
      if Length(R) > Best then
      begin
        Best := Length(R);
        Result := I;
      end;
  end;
end;

function TSortFolders.InsertFolder(AList, AIndex: Integer; const AFolder: string;
  out AReason: string): Boolean;
var
  F: string;
  Dst: TSortSlots;
  S: TSortSlot;
  C: TSlotColor;
  I: Integer;
  Used: Boolean;
begin
  Result := False;
  AReason := '';
  F := ExcludeTrailingPathDelimiter(Trim(AFolder));
  if (F = '') or (AList < 0) or (AList > High(FLists)) then
    Exit;
  StoreCurrent;
  Dst := FLists[AList];
  for I := 0 to High(Dst) do
    if SameText(Dst[I].Folder, F) then
    begin
      AReason := Dst[I].Name + ' is in "' + ListTitle(AList) + '" already';
      Exit;
    end;
  if Length(Dst) >= MaxSortSlots then
  begin
    AReason := Format('"%s" is full (%d buttons)', [ListTitle(AList), MaxSortSlots]);
    Exit;
  end;
  S := Default(TSortSlot);
  S.Folder := F;
  S.Name := FolderDisplayName(F);
  S.Icon := '';
  S.Pinned := False;
  { The first colour that list doesn't use (as FirstFreeColor). }
  S.Color := Low(TSlotColor);
  for C := Low(TSlotColor) to High(TSlotColor) do
  begin
    Used := False;
    for I := 0 to High(Dst) do
      if Dst[I].Color = C then
        Used := True;
    if not Used then
    begin
      S.Color := C;
      Break;
    end;
  end;
  Dst := Copy(Dst, 0, Length(Dst));
  Insert(S, Dst, EnsureRange(AIndex, 0, Length(Dst)));
  PinnedFirst(Dst);
  FLists[AList] := Dst;
  if not FRapid then
    FSlots := Copy(FLists[FCurrent], 0, Length(FLists[FCurrent]));
  AddRecent(F);
  Result := True;
end;

procedure TSortFolders.AddRecent(const AFolder: string);
var
  F: string;
  I: Integer;
begin
  F := ExcludeTrailingPathDelimiter(Trim(AFolder));
  if F = '' then
    Exit;
  for I := FRecent.Count - 1 downto 0 do
    if SameText(FRecent[I], F) then
      FRecent.Delete(I);
  FRecent.Insert(0, F);
  while FRecent.Count > MaxRecentFolders do
    FRecent.Delete(FRecent.Count - 1);
end;

function TSortFolders.Recent: TStrings;
begin
  Result := FRecent;
end;

procedure TSortFolders.Assign(ASource: TSortFolders);
var
  I: Integer;
begin
  SetLength(FLists, Length(ASource.FLists));
  for I := 0 to High(FLists) do
    FLists[I] := Copy(ASource.FLists[I], 0, Length(ASource.FLists[I]));
  FSlots := Copy(ASource.FSlots, 0, Length(ASource.FSlots));
  FInfo := Copy(ASource.FInfo, 0, Length(ASource.FInfo));
  SyncDynamic;
  FUsed.Assign(ASource.FUsed);
  FCurrent := ASource.FCurrent;
  FRapid := ASource.FRapid;
  FRecent.Assign(ASource.FRecent);
end;

procedure TSortFolders.Clear;
begin
  FHasClip := False;
  SetLength(FSlots, 0);
  SetLength(FLists, 1);
  FLists[0] := nil;
  FInfo := nil;
  SyncDynamic;
  FUsed.Clear;
  FCurrent := 0;
  FRapid := False;
  FRecent.Clear;
end;

procedure TSortFolders.ReadSlots(AIni: TCustomIniFile; const ASection: string;
  out ASlots: TSortSlots);
var
  I: Integer;
  F, Key: string;
begin
  ASlots := nil;
  { Slots are numbered 1..n without gaps when MView writes them; a gap
    left by hand is skipped over. }
  for I := 1 to MaxSortSlots do
  begin
    Key := 'Slot' + IntToStr(I);
    F := ExcludeTrailingPathDelimiter(Trim(AIni.ReadString(ASection, Key + 'Folder', '')));
    if F = '' then
      Continue;
    SetLength(ASlots, Length(ASlots) + 1);
    with ASlots[High(ASlots)] do
    begin
      Folder := F;
      Name := Trim(AIni.ReadString(ASection, Key + 'Name', ''));
      if Name = '' then
        Name := FolderDisplayName(F);
      Color := ParseSlotColor(AIni.ReadString(ASection, Key + 'Color', ''),
        TSlotColor((Length(ASlots) - 1) mod (Ord(High(TSlotColor)) + 1)));
      Icon := Trim(AIni.ReadString(ASection, Key + 'Icon', ''));
      Pinned := AIni.ReadBool(ASection, Key + 'Pinned', False);
    end;
  end;
  { Pinned ones on top (also when edited by hand). }
  PinnedFirst(ASlots);
end;

procedure TSortFolders.LoadFromIni(AIni: TCustomIniFile);
var
  I, N: Integer;
  F, Section: string;
  List: TSortSlots;
  Info: TSortListInfo;
begin
  FRapid := False;
  FHasClip := False;
  FRecent.Clear;
  FUsed.Clear;
  FLists := nil;
  FInfo := nil;
  { [DirList1], [DirList2], ... (Day 27); before: the slots in [Sort]. }
  for N := 1 to MaxSortLists do
  begin
    Section := ListSectionPrefix + IntToStr(N);
    if not AIni.SectionExists(Section) then
      Continue;
    ReadSlots(AIni, Section, List);
    Info := Default(TSortListInfo);
    Info.Dynamic := AIni.ReadBool(Section, KEY_DYNAMIC, False);
    Info.Name := Trim(AIni.ReadString(Section, KEY_LIST_NAME, ''));
    Info.Root := ExcludeTrailingPathDelimiter(Trim(AIni.ReadString(Section, KEY_LIST_ROOT, '')));
    if (Length(List) > 0) or (Info.Name <> '') or (Info.Root <> '') then
    begin
      SetLength(FLists, Length(FLists) + 1);
      FLists[High(FLists)] := List;
      SetLength(FInfo, Length(FLists));
      FInfo[High(FInfo)] := Info;
    end;
  end;
  if Length(FLists) = 0 then
  begin
    SetLength(FLists, 1);
    ReadSlots(AIni, SortSection, FLists[0]);
  end;
  SyncDynamic;
  FCurrent := EnsureRange(AIni.ReadInteger(SortSection, KEY_LIST, 1) - 1, 0, High(FLists));
  FSlots := Copy(FLists[FCurrent], 0, Length(FLists[FCurrent]));
  for I := 1 to MaxRecentFolders do
  begin
    F := ExcludeTrailingPathDelimiter(Trim(AIni.ReadString(SortSection, 'Recent' + IntToStr(I), '')));
    if (F <> '') and (FRecent.IndexOf(F) < 0) then
      FRecent.Add(F);
  end;
end;

procedure TSortFolders.WriteSlots(AIni: TCustomIniFile; const ASection: string;
  const ASlots: TSortSlots);
var
  I: Integer;
  Key: string;
begin
  { Keys of slots that no longer exist go. }
  for I := Length(ASlots) + 1 to MaxSortSlots do
  begin
    Key := 'Slot' + IntToStr(I);
    if AIni.ValueExists(ASection, Key + 'Folder') then
    begin
      AIni.DeleteKey(ASection, Key + 'Folder');
      AIni.DeleteKey(ASection, Key + 'Name');
      AIni.DeleteKey(ASection, Key + 'Color');
      AIni.DeleteKey(ASection, Key + 'Icon');
      AIni.DeleteKey(ASection, Key + 'Pinned');
    end;
  end;
  for I := 0 to High(ASlots) do
  begin
    Key := 'Slot' + IntToStr(I + 1);
    AIni.WriteString(ASection, Key + 'Folder', ASlots[I].Folder);
    AIni.WriteString(ASection, Key + 'Name', ASlots[I].Name);
    AIni.WriteString(ASection, Key + 'Color', ColorNames[ASlots[I].Color]);
    AIni.WriteString(ASection, Key + 'Icon', ASlots[I].Icon);
    if ASlots[I].Pinned then
      AIni.WriteBool(ASection, Key + 'Pinned', True)
    else if AIni.ValueExists(ASection, Key + 'Pinned') then
      AIni.DeleteKey(ASection, Key + 'Pinned');
  end;
end;

procedure TSortFolders.SaveToIni(AIni: TCustomIniFile);
var
  I, N, Current: Integer;
  NoSlots: TSortSlots;
begin
  StoreCurrent;
  { The slots of the old layout in [Sort] go (now [DirList1]). }
  NoSlots := nil;
  WriteSlots(AIni, SortSection, NoSlots);
  { The occupied lists, numbered without gaps; an empty one is not kept. }
  N := 0;
  Current := 0;
  SyncDynamic;
  for I := 0 to High(FLists) do
  begin
    if not ListKept(I) then
      Continue;
    Inc(N);
    if I <= FCurrent then
      Current := N;
    AIni.EraseSection(ListSectionPrefix + IntToStr(N));
    if FInfo[I].Name <> '' then
      AIni.WriteString(ListSectionPrefix + IntToStr(N), KEY_LIST_NAME, FInfo[I].Name);
    if FInfo[I].Root <> '' then
      AIni.WriteString(ListSectionPrefix + IntToStr(N), KEY_LIST_ROOT, FInfo[I].Root);
    WriteSlots(AIni, ListSectionPrefix + IntToStr(N), FLists[I]);
    if FInfo[I].Dynamic then
      AIni.WriteBool(ListSectionPrefix + IntToStr(N), KEY_DYNAMIC, True);
  end;
  for I := N + 1 to MaxSortLists do
    if AIni.SectionExists(ListSectionPrefix + IntToStr(I)) then
      AIni.EraseSection(ListSectionPrefix + IntToStr(I));
  AIni.WriteInteger(SortSection, KEY_LIST, Max(1, Current));
  for I := 1 to MaxRecentFolders do
    if I <= FRecent.Count then
      AIni.WriteString(SortSection, 'Recent' + IntToStr(I), FRecent[I - 1])
    else if AIni.ValueExists(SortSection, 'Recent' + IntToStr(I)) then
      AIni.DeleteKey(SortSection, 'Recent' + IntToStr(I));
end;

function IconBaseName(const AFolder: string): string;
var
  I: Integer;
begin
  Result := FolderDisplayName(AFolder);
  for I := Length(Result) downto 1 do
    if Result[I] in ['\', '/', ':', '*', '?', '"', '<', '>', '|'] then
      Delete(Result, I, 1);
  Result := Trim(Result);
  if Result = '' then
    Result := 'icon';
end;

end.
