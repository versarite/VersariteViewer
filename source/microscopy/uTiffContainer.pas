unit uTiffContainer;

{
  Unit: uTiffContainer

  Purpose
  -------
  Multipage TIFFs as containers (Dec 23 2026, user: a Thorlabs camera
  writes very long multipage TIFFs - ThorCam, 1280 x 1024, 8-bit grey or
  RGB, uncompressed, one strip per page, up to hundreds of pages - they
  are movies). The Lab shows such a file as an .nd2 with one stack: one
  item in its folder (its first frame, small); opened, one entry
  'Movie' - the side panel lists its frames (left double-click) and
  plays it (right double-click), as a .lif / .nd2 z or time stack.
  ThorCam writes no frame times: the frames get them from the frame
  rate in the Lab's ini, [TiffMovies] FrameRate (default 10 per second),
  so a movie plays at its pace. Movies recorded by the Lab's own
  recorder (uTiffMovieWriter) carry each frame's time ('t=1.234567' in
  its ImageDescription) and play as they were taken; their 16-bit
  frames carry MaxSampleValue (the camera's range), and are scaled by
  it (alike - no flicker), not each by its own lowest and highest.

  Only TIFFs with more than one page: a content check (TiffHasPages,
  registered with RegisterContainerProbe) - a single-page TIFF stays an
  ordinary image, read by the core as before.

  What it reads
  -------------
  Classic and BigTIFF, both byte orders. Strips (not tiles), chunky
  (planar 1), 8 or 16 bits per sample, 1 (grey: BlackIsZero or
  WhiteIsZero), 3 (RGB) or 4 (RGB + extra) samples; uncompressed, LZW,
  Deflate or PackBits, with or without the horizontal predictor. 16-bit
  pages are stretched from their own lowest to their highest value.
  Reduced-resolution pages (NewSubfileType bit 0, e.g. thumbnails) are
  not listed. Anything else: the page's error says what it is.

  Owns
  ----
  The page list of the last file asked (offsets of every page's IFD,
  under a lock), so stepping through 300 pages doesn't walk the file
  each time. Decoding opens the file on its own (re-entrant).

  Threads
  -------
  Any (the scanner lists while decode workers decode).

  Uses (MView units)
  ------------------
  implementation: uTypes, uContainers, uTiffQuick (LzwDecodeStrip)
  Libraries:      Classes, SysUtils, SyncObjs, Math, ZStream, IniFiles

  Used by
  -------
  VersariteImageLab.lpr (its uses list)
}

{$mode ObjFPC}{$H+}

interface

uses
  SysUtils;

{ The IFD offsets of AFile's full-size pages (reduced-resolution pages
  left out); False if it isn't a readable TIFF. }
function TiffPageOffsets(const AFile: string; out AOffsets: array of Int64;
  out ACount: Integer): Boolean; overload;
{ True for a TIFF with more than one full-size page (two small reads). }
function TiffHasPages(const AFile: string): Boolean;

implementation

uses
  Classes,
  SyncObjs,
  Math,
  ZStream,
  IniFiles,
  uTypes,
  uContainers,
  uEdition,
  uTiffQuick;

const
  MaxPages = 100000;            { a broken chain can't run forever }
  MovieId = 'Movie';            { the one stack; its frames 'Movie|#t001' }
  FramePrefix = '|#t';
  MovieSection = 'TiffMovies';
  KeyFrameRate = 'FrameRate';
  DefaultFrameRate = 10.0;

  TagNewSubfile = 254;
  TagWidth = 256;
  TagHeight = 257;
  TagBits = 258;
  TagCompression = 259;
  TagPhotometric = 262;
  TagStripOffsets = 273;
  TagSamples = 277;
  TagRowsPerStrip = 278;
  TagStripCounts = 279;
  TagPlanar = 284;
  TagPredictor = 317;
  TagDescription = 270;
  TagMaxSample = 281;
  TagTileWidth = 322;

type
  TInt64Array = array of Int64;
  TDoubleArray = array of Double;

  { The file's form: byte order and classic / BigTIFF. }
  TTiffForm = record
    Big: Boolean;               { BigTIFF (43) }
    Motorola: Boolean;          { 'MM' }
  end;

  TTiffPage = record
    Width, Height: Integer;
    Bits: Integer;              { per sample (all samples alike) }
    Samples: Integer;
    Compression: Integer;
    Photometric: Integer;
    Planar: Integer;
    Predictor: Integer;
    RowsPerStrip: Int64;
    Tiled: Boolean;
    SubfileType: Int64;
    MaxSample: Integer;           { 0 = not given }
    Time: Double;                 { 't=' in the description; -1 = none }
    StripOffsets: TInt64Array;
    StripCounts: TInt64Array;
  end;

  { One file's pages, cached. }
  TTiffPages = record
    FileName: string;
    Size: Int64;
    Time: LongInt;
    Form: TTiffForm;
    Offsets: TInt64Array;       { IFD offsets of the full-size pages }
    Times: TDoubleArray;        { each page's 't=' ; nil = not all have one }
  end;

var
  CacheLock: TCriticalSection = nil;
  Cache: TTiffPages;

{ ---- reading the structure ---- }

function SwapIf(const AForm: TTiffForm; AValue: Word): Word; inline;
begin
  if AForm.Motorola then
    Result := Swap(AValue)
  else
    Result := AValue;
end;

function U16(const AForm: TTiffForm; P: PByte): Word;
begin
  if AForm.Motorola then
    Result := (Word(P[0]) shl 8) or P[1]
  else
    Result := P[0] or (Word(P[1]) shl 8);
end;

function U32(const AForm: TTiffForm; P: PByte): LongWord;
begin
  if AForm.Motorola then
    Result := (LongWord(P[0]) shl 24) or (LongWord(P[1]) shl 16) or (LongWord(P[2]) shl 8) or P[3]
  else
    Result := P[0] or (LongWord(P[1]) shl 8) or (LongWord(P[2]) shl 16) or (LongWord(P[3]) shl 24);
end;

function U64(const AForm: TTiffForm; P: PByte): QWord;
begin
  if AForm.Motorola then
    Result := (QWord(U32(AForm, P)) shl 32) or U32(AForm, P + 4)
  else
    Result := U32(AForm, P) or (QWord(U32(AForm, P + 4)) shl 32);
end;

function ReadAt(AStream: TStream; APos: Int64; var ABuffer; ACount: Integer): Boolean;
begin
  Result := False;
  if (APos < 0) or (APos + ACount > AStream.Size) then
    Exit;
  AStream.Position := APos;
  Result := AStream.Read(ABuffer, ACount) = ACount;
end;

{ The header: form and the first IFD's offset. }
function ReadHeader(AStream: TStream; out AForm: TTiffForm; out AFirst: Int64): Boolean;
var
  H: array[0..15] of Byte;
begin
  Result := False;
  AFirst := 0;
  AForm := Default(TTiffForm);
  if not ReadAt(AStream, 0, H, 8) then
    Exit;
  if (H[0] = Ord('I')) and (H[1] = Ord('I')) then
    AForm.Motorola := False
  else if (H[0] = Ord('M')) and (H[1] = Ord('M')) then
    AForm.Motorola := True
  else
    Exit;
  case U16(AForm, @H[2]) of
    42: AFirst := U32(AForm, @H[4]);
    43:
      begin
        if not ReadAt(AStream, 0, H, 16) then
          Exit;
        AForm.Big := True;
        if U16(AForm, @H[4]) <> 8 then
          Exit;
        AFirst := Int64(U64(AForm, @H[8]));
      end;
  else
    Exit;
  end;
  Result := AFirst > 0;
end;

function EntrySize(const AForm: TTiffForm): Integer;
begin
  if AForm.Big then
    Result := 20
  else
    Result := 12;
end;

{ The IFD at AOffset: its entry count and the next IFD's offset. }
function ReadIfdHead(AStream: TStream; const AForm: TTiffForm; AOffset: Int64;
  out ACount: Int64; out ANext: Int64): Boolean;
var
  B: array[0..7] of Byte;
  CountSize: Integer;
begin
  Result := False;
  ACount := 0;
  ANext := 0;
  if AForm.Big then
    CountSize := 8
  else
    CountSize := 2;
  if not ReadAt(AStream, AOffset, B, CountSize) then
    Exit;
  if AForm.Big then
    ACount := Int64(U64(AForm, @B[0]))
  else
    ACount := U16(AForm, @B[0]);
  if (ACount <= 0) or (ACount > 4096) then
    Exit;
  if AForm.Big then
  begin
    if not ReadAt(AStream, AOffset + CountSize + ACount * EntrySize(AForm), B, 8) then
      Exit;
    ANext := Int64(U64(AForm, @B[0]));
  end
  else
  begin
    if not ReadAt(AStream, AOffset + CountSize + ACount * EntrySize(AForm), B, 4) then
      Exit;
    ANext := U32(AForm, @B[0]);
  end;
  Result := True;
end;

function TypeSize(AType: Integer): Integer;
begin
  case AType of
    1, 2, 6, 7: Result := 1;     { BYTE, ASCII, SBYTE, UNDEFINED }
    3, 8: Result := 2;           { SHORT, SSHORT }
    4, 9, 11: Result := 4;       { LONG, SLONG, FLOAT }
    5, 10, 12, 16, 17, 18: Result := 8;   { RATIONAL, DOUBLE, LONG8, IFD8 }
  else
    Result := 0;
  end;
end;

{ An entry's integer values (BYTE, SHORT, LONG, LONG8). }
function EntryValues(AStream: TStream; const AForm: TTiffForm; P: PByte;
  out AValues: TInt64Array): Boolean;
var
  Typ, Size, I: Integer;
  Count, Total, Off: Int64;
  Data: array of Byte;
  ValueField: PByte;
begin
  Result := False;
  AValues := nil;
  Typ := U16(AForm, P + 2);
  if AForm.Big then
  begin
    Count := Int64(U64(AForm, P + 4));
    ValueField := P + 12;
  end
  else
  begin
    Count := U32(AForm, P + 4);
    ValueField := P + 8;
  end;
  Size := TypeSize(Typ);
  if not (Typ in [1, 3, 4, 16]) or (Count <= 0) or (Count > 10000000) then
    Exit;
  Total := Count * Size;
  SetLength(Data, Total);
  if (AForm.Big and (Total <= 8)) or ((not AForm.Big) and (Total <= 4)) then
    Move(ValueField^, Data[0], Total)
  else
  begin
    if AForm.Big then
      Off := Int64(U64(AForm, ValueField))
    else
      Off := U32(AForm, ValueField);
    if not ReadAt(AStream, Off, Data[0], Total) then
      Exit;
  end;
  SetLength(AValues, Count);
  for I := 0 to Count - 1 do
    case Typ of
      1: AValues[I] := Data[I];
      3: AValues[I] := U16(AForm, @Data[I * 2]);
      4: AValues[I] := U32(AForm, @Data[I * 4]);
      16: AValues[I] := Int64(U64(AForm, @Data[I * 8]));
    end;
  Result := True;
end;

{ 't=1.234' in an ASCII entry (the recorder's description); -1 = none. }
function EntryTime(AStream: TStream; const AForm: TTiffForm; P: PByte): Double;
var
  Count, Off: Int64;
  Text: AnsiString;
  ValueField: PByte;
  I, J: Integer;
  FS: TFormatSettings;
begin
  Result := -1;
  if U16(AForm, P + 2) <> 2 then
    Exit;
  if AForm.Big then
  begin
    Count := Int64(U64(AForm, P + 4));
    ValueField := P + 12;
  end
  else
  begin
    Count := U32(AForm, P + 4);
    ValueField := P + 8;
  end;
  if (Count < 8) or (Count > 4096) then
    Exit;
  SetLength(Text, Count);
  if (AForm.Big and (Count <= 8)) or ((not AForm.Big) and (Count <= 4)) then
    Move(ValueField^, Text[1], Count)
  else
  begin
    if AForm.Big then
      Off := Int64(U64(AForm, ValueField))
    else
      Off := U32(AForm, ValueField);
    if not ReadAt(AStream, Off, Text[1], Count) then
      Exit;
  end;
  if Copy(Text, 1, 12) <> 'VersariteCam' then
    Exit;
  I := Pos(' t=', Text);
  if I = 0 then
    Exit;
  Inc(I, 3);
  J := I;
  while (J <= Length(Text)) and (Text[J] in ['0'..'9', '.', '-', 'e', 'E', '+']) do
    Inc(J);
  FS := DefaultFormatSettings;
  FS.DecimalSeparator := '.';
  if not TryStrToFloat(string(Copy(Text, I, J - I)), Result, FS) then
    Result := -1;
end;

{ The page at the IFD AOffset. }
function ReadPage(AStream: TStream; const AForm: TTiffForm; AOffset: Int64;
  out APage: TTiffPage): Boolean;
var
  Count, Next: Int64;
  Entries: array of Byte;
  I, Tag, ES, CountSize: Integer;
  V: TInt64Array;
begin
  Result := False;
  APage := Default(TTiffPage);
  APage.Bits := 1;
  APage.Samples := 1;
  APage.Compression := 1;
  APage.Photometric := 1;
  APage.Planar := 1;
  APage.Predictor := 1;
  APage.RowsPerStrip := High(LongInt);
  APage.Time := -1;
  if not ReadIfdHead(AStream, AForm, AOffset, Count, Next) then
    Exit;
  ES := EntrySize(AForm);
  if AForm.Big then
    CountSize := 8
  else
    CountSize := 2;
  SetLength(Entries, Count * ES);
  if not ReadAt(AStream, AOffset + CountSize, Entries[0], Count * ES) then
    Exit;
  for I := 0 to Count - 1 do
  begin
    Tag := U16(AForm, @Entries[I * ES]);
    case Tag of
      TagNewSubfile, TagWidth, TagHeight, TagBits, TagCompression,
      TagPhotometric, TagStripOffsets, TagSamples, TagRowsPerStrip, TagStripCounts,
      TagPlanar, TagPredictor, TagTileWidth, TagMaxSample: ;
      TagDescription:
        begin
          APage.Time := EntryTime(AStream, AForm, @Entries[I * ES]);
          Continue;
        end;
    else
      Continue;
    end;
    if not EntryValues(AStream, AForm, @Entries[I * ES], V) then
      Continue;
    case Tag of
      TagNewSubfile: APage.SubfileType := V[0];
      TagWidth: APage.Width := V[0];
      TagHeight: APage.Height := V[0];
      TagBits: APage.Bits := V[0];
      TagCompression: APage.Compression := V[0];
      TagPhotometric: APage.Photometric := V[0];
      TagStripOffsets: APage.StripOffsets := V;
      TagSamples: APage.Samples := V[0];
      TagRowsPerStrip: APage.RowsPerStrip := V[0];
      TagStripCounts: APage.StripCounts := V;
      TagPlanar: APage.Planar := V[0];
      TagPredictor: APage.Predictor := V[0];
      TagTileWidth: APage.Tiled := True;
      TagMaxSample: APage.MaxSample := V[0];
    end;
  end;
  if APage.RowsPerStrip <= 0 then
    APage.RowsPerStrip := APage.Height;
  Result := (APage.Width > 0) and (APage.Height > 0);
end;

{ Walks the IFD chain: the offsets of the full-size pages. }
function WalkPages(AStream: TStream; const AForm: TTiffForm; AFirst: Int64;
  out AOffsets: TInt64Array; out ATimes: TDoubleArray): Boolean;
var
  Offset, Count, Next: Int64;
  N: Integer;
  Page: TTiffPage;
  Seen: Integer;
  Timed: Boolean;
begin
  AOffsets := nil;
  ATimes := nil;
  Timed := True;
  N := 0;
  Seen := 0;
  Offset := AFirst;
  while (Offset > 0) and (Seen < MaxPages) do
  begin
    Inc(Seen);
    if not ReadIfdHead(AStream, AForm, Offset, Count, Next) then
      Break;
    { A reduced-resolution page (bit 0 of NewSubfileType): not listed. }
    if ReadPage(AStream, AForm, Offset, Page) and ((Page.SubfileType and 1) = 0) then
    begin
      if N = Length(AOffsets) then
      begin
        SetLength(AOffsets, 64 + 2 * N);
        SetLength(ATimes, Length(AOffsets));
      end;
      AOffsets[N] := Offset;
      ATimes[N] := Page.Time;
      if Page.Time < 0 then
        Timed := False;
      Inc(N);
    end;
    if Next <= Offset then
      Break;                       { backwards: a loop or the end }
    Offset := Next;
  end;
  SetLength(AOffsets, N);
  if Timed then
    SetLength(ATimes, N)
  else
    ATimes := nil;
  Result := N > 0;
end;

{ The pages of AFile (cached for the last file). }
function PagesOf(const AFile: string; out APages: TTiffPages): Boolean;
var
  F: TFileStream;
  First: Int64;
  Info: TSearchRec;
  Size: Int64;
  Time: LongInt;
begin
  Result := False;
  APages := Default(TTiffPages);
  if FindFirst(AFile, faAnyFile, Info) <> 0 then
    Exit;
  Size := Info.Size;
  Time := Info.Time;
  FindClose(Info);
  CacheLock.Enter;
  try
    if SameText(Cache.FileName, AFile) and (Cache.Size = Size) and (Cache.Time = Time) then
    begin
      APages := Cache;
      APages.Offsets := Copy(Cache.Offsets, 0, Length(Cache.Offsets));
      APages.Times := Copy(Cache.Times, 0, Length(Cache.Times));
      Exit(True);
    end;
  finally
    CacheLock.Leave;
  end;
  try
    F := TFileStream.Create(AFile, fmOpenRead or fmShareDenyNone);
  except
    Exit;
  end;
  try
    if not ReadHeader(F, APages.Form, First) then
      Exit;
    if not WalkPages(F, APages.Form, First, APages.Offsets, APages.Times) then
      Exit;
  finally
    F.Free;
  end;
  APages.FileName := AFile;
  APages.Size := Size;
  APages.Time := Time;
  CacheLock.Enter;
  try
    Cache := APages;
    Cache.Offsets := Copy(APages.Offsets, 0, Length(APages.Offsets));
    Cache.Times := Copy(APages.Times, 0, Length(APages.Times));
  finally
    CacheLock.Leave;
  end;
  Result := True;
end;

function TiffPageOffsets(const AFile: string; out AOffsets: array of Int64;
  out ACount: Integer): Boolean;
var
  P: TTiffPages;
  I: Integer;
begin
  ACount := 0;
  Result := PagesOf(AFile, P);
  if not Result then
    Exit;
  ACount := Length(P.Offsets);
  for I := 0 to Min(High(AOffsets), High(P.Offsets)) do
    AOffsets[I] := P.Offsets[I];
end;

function TiffHasPages(const AFile: string): Boolean;
var
  F: TFileStream;
  Form: TTiffForm;
  First, Count, Next: Int64;
  Page: TTiffPage;
begin
  Result := False;
  try
    F := TFileStream.Create(AFile, fmOpenRead or fmShareDenyNone);
  except
    Exit;
  end;
  try
    try
      if not ReadHeader(F, Form, First) then
        Exit;
      if not ReadIfdHead(F, Form, First, Count, Next) then
        Exit;
      { A second page after the first; a thumbnail after it doesn't count. }
      while (Next > 0) and (Next > First) do
      begin
        if not ReadPage(F, Form, Next, Page) then
          Exit;
        if (Page.SubfileType and 1) = 0 then
          Exit(True);
        First := Next;
        if not ReadIfdHead(F, Form, First, Count, Next) then
          Exit;
      end;
    except
      Result := False;
    end;
  finally
    F.Free;
  end;
end;

{ ---- the container reader ---- }

function Digits(ACount: Integer): Integer;
begin
  Result := Max(3, Length(IntToStr(ACount)));
end;

function FrameId(AFrame, ACount: Integer): string;
var
  S: string;
begin
  S := IntToStr(AFrame + 1);
  Result := MovieId + FramePrefix + StringOfChar('0', Digits(ACount) - Length(S)) + S;
end;

{ 'Movie' -> 0 (its first frame stands for it); 'Movie|#t007' -> 6.
  False for anything else. }
function PageOfId(const AId: string; ACount: Integer; out APage: Integer): Boolean;
var
  N: Integer;
begin
  Result := False;
  APage := -1;
  if SameText(AId, MovieId) then
  begin
    APage := 0;
    Exit(ACount > 0);
  end;
  if not SameText(Copy(AId, 1, Length(MovieId + FramePrefix)), MovieId + FramePrefix) then
    Exit;
  if not TryStrToInt(Copy(AId, Length(MovieId + FramePrefix) + 1, MaxInt), N) then
    Exit;
  if (N < 1) or (N > ACount) then
    Exit;
  APage := N - 1;
  Result := True;
end;

{ Frames per second from the Lab's ini ([TiffMovies] FrameRate), read
  when the frames are listed. }
function FrameRate: Double;
var
  Ini: TMemIniFile;
  Text: string;
  FS: TFormatSettings;
begin
  Result := DefaultFrameRate;
  if not FileExists(EditionIniFileName) then
    Exit;
  try
    Ini := TMemIniFile.Create(EditionIniFileName);
    try
      Text := Trim(Ini.ReadString(MovieSection, KeyFrameRate, ''));
    finally
      Ini.Free;
    end;
    FS := DefaultFormatSettings;
    FS.DecimalSeparator := '.';
    Text := StringReplace(Text, ',', '.', []);
    if (Text <> '') and TryStrToFloat(Text, Result, FS) then
      Result := EnsureRange(Result, 0.1, 1000)
    else
      Result := DefaultFrameRate;
  except
    Result := DefaultFrameRate;
  end;
end;

{ One entry: the movie, a stack of all its pages. }
function ListTiff(const AFile: string; out AEntries: TContainerEntryArray): Boolean;
var
  P: TTiffPages;
begin
  AEntries := nil;
  Result := PagesOf(AFile, P);
  if not Result then
    Exit;
  SetLength(AEntries, 1);
  AEntries[0].Id := MovieId;
  AEntries[0].Name := Format('Movie  (%d frames)', [Length(P.Offsets)]);
  AEntries[0].Frames := Length(P.Offsets);
  AEntries[0].Time := -1;
end;

{ The movie's frames, timed by [TiffMovies] FrameRate. }
function FramesTiff(const AFile, AId: string; out AEntries: TContainerEntryArray): Boolean;
var
  P: TTiffPages;
  I: Integer;
  Fps: Double;
begin
  AEntries := nil;
  Result := SameText(AId, MovieId) and PagesOf(AFile, P);
  if not Result then
    Exit;
  Fps := FrameRate;
  SetLength(AEntries, Length(P.Offsets));
  for I := 0 to High(P.Offsets) do
  begin
    AEntries[I].Id := FrameId(I, Length(P.Offsets));
    if Length(P.Times) = Length(P.Offsets) then
      AEntries[I].Time := P.Times[I] - P.Times[0]     { as recorded }
    else
      AEntries[I].Time := I / Fps;
    AEntries[I].Name := Format('Frame %d    %.3f s', [I + 1, AEntries[I].Time]);
    AEntries[I].Frames := 0;
  end;
end;

{ 'frame 5 of 103  1280 x 1024, 8-bit grey' for the info line ('103
  frames, 10 fps' for the movie itself). }
function NoteTiff(const AFile, AId: string): string;
var
  P: TTiffPages;
  Page: Integer;
  F: TFileStream;
  T: TTiffPage;
  Kind: string;
begin
  Result := '';
  if not PagesOf(AFile, P) or not PageOfId(AId, Length(P.Offsets), Page) then
    Exit;
  if SameText(AId, MovieId) then
  begin
    if (Length(P.Times) = Length(P.Offsets)) and (Length(P.Times) > 1)
      and (P.Times[High(P.Times)] > P.Times[0]) then
      Result := Format('%d frames in %.2f s, %.1f fps (recorded)', [Length(P.Offsets),
        P.Times[High(P.Times)] - P.Times[0],
        (Length(P.Times) - 1) / (P.Times[High(P.Times)] - P.Times[0])])
    else
      Result := Format('%d frames, %s fps', [Length(P.Offsets), FloatToStrF(FrameRate, ffGeneral, 4, 1)]);
    Exit;
  end;
  Result := Format('frame %d of %d', [Page + 1, Length(P.Offsets)]);
  try
    F := TFileStream.Create(AFile, fmOpenRead or fmShareDenyNone);
    try
      if ReadPage(F, P.Form, P.Offsets[Page], T) then
      begin
        if T.Samples >= 3 then
          Kind := 'RGB'
        else
          Kind := 'grey';
        Result := Result + Format('  %d x %d, %d-bit %s', [T.Width, T.Height, T.Bits, Kind]);
      end;
    finally
      F.Free;
    end;
  except
    { the page number is enough }
  end;
end;

{ ---- decoding a page ---- }

{ PackBits into ADest (ADestLen bytes); the bytes written. }
function PackBitsDecode(ASrc: PByte; ASrcLen: Integer; ADest: PByte; ADestLen: Integer): Integer;
var
  S, D, N, I: Integer;
  B: ShortInt;
begin
  S := 0;
  D := 0;
  while (S < ASrcLen) and (D < ADestLen) do
  begin
    B := ShortInt(ASrc[S]);
    Inc(S);
    if B >= 0 then
    begin
      N := B + 1;
      for I := 1 to N do
      begin
        if (S >= ASrcLen) or (D >= ADestLen) then
          Break;
        ADest[D] := ASrc[S];
        Inc(S);
        Inc(D);
      end;
    end
    else if B <> -128 then
    begin
      N := 1 - B;
      if S >= ASrcLen then
        Break;
      for I := 1 to N do
      begin
        if D >= ADestLen then
          Break;
        ADest[D] := ASrc[S];
        Inc(D);
      end;
      Inc(S);
    end;
  end;
  Result := D;
end;

{ Deflate (zlib) into ADest; the bytes written. }
function DeflateDecode(ASrc: PByte; ASrcLen: Integer; ADest: PByte; ADestLen: Integer): Integer;
var
  Src: TMemoryStream;
  Z: TDecompressionStream;
  Got: Integer;
begin
  Result := 0;
  Src := TMemoryStream.Create;
  try
    Src.WriteBuffer(ASrc^, ASrcLen);
    Src.Position := 0;
    Z := TDecompressionStream.Create(Src);
    try
      repeat
        Got := Z.Read(ADest[Result], ADestLen - Result);
        Inc(Result, Got);
      until (Got <= 0) or (Result >= ADestLen);
    finally
      Z.Free;
    end;
  finally
    Src.Free;
  end;
end;

function DecodeTiff(const AFile, AId: string; ACancel: TCancelCheck;
  out AWidth, AHeight: Integer; out ARGBA: TBytes; out AError: string): Boolean;
var
  P: TTiffPages;
  PageIndex, S, Row, RowsHere, X, Y, C, BytesPerSample, RowBytes: Integer;
  T: TTiffPage;
  F: TFileStream;
  Raw: TBytes;                  { the page's samples, all rows }
  Squeezed: TBytes;
  Want, Done, Got: Int64;
  Lo, Hi, V: Integer;
  Scale: Double;
  Src, Dst: PByte;
  Px: array[0..2] of Integer;

  function Sample(AX, AY, AC: Integer): Integer; inline;
  var
    Q: PByte;
  begin
    Q := @Raw[AY * RowBytes + (AX * T.Samples + AC) * BytesPerSample];
    if BytesPerSample = 1 then
      Result := Q^
    else if P.Form.Motorola then
      Result := (Q[0] shl 8) or Q[1]
    else
      Result := Q[0] or (Q[1] shl 8);
  end;

begin
  Result := False;
  AWidth := 0;
  AHeight := 0;
  ARGBA := nil;
  AError := '';
  if not PagesOf(AFile, P) then
  begin
    AError := ExtractFileName(AFile) + ' can''t be read as a TIFF';
    Exit;
  end;
  if not PageOfId(AId, Length(P.Offsets), PageIndex) then
  begin
    AError := 'no ' + AId + ' in ' + ExtractFileName(AFile);
    Exit;
  end;
  try
    F := TFileStream.Create(AFile, fmOpenRead or fmShareDenyNone);
  except
    on E: Exception do
    begin
      AError := E.Message;
      Exit;
    end;
  end;
  try
    if not ReadPage(F, P.Form, P.Offsets[PageIndex], T) then
    begin
      AError := 'page ' + IntToStr(PageIndex + 1) + ' can''t be read';
      Exit;
    end;
    { What this reader takes. }
    if T.Tiled then
      AError := 'tiled TIFF pages are not supported'
    else if T.Planar <> 1 then
      AError := 'TIFF pages with separate colour planes are not supported'
    else if not (T.Bits in [8, 16]) then
      AError := Format('%d-bit TIFF pages are not supported', [T.Bits])
    else if not (T.Samples in [1, 3, 4]) then
      AError := Format('TIFF pages with %d samples are not supported', [T.Samples])
    else if (T.Compression <> 1) and (T.Compression <> 5) and (T.Compression <> 8)
      and (T.Compression <> 32946) and (T.Compression <> 32773) then
      AError := Format('TIFF compression %d is not supported', [T.Compression])
    else if (T.Samples = 1) and not (T.Photometric in [0, 1]) then
      AError := Format('TIFF colour model %d is not supported', [T.Photometric])
    else if (Length(T.StripOffsets) = 0) or (Length(T.StripOffsets) <> Length(T.StripCounts)) then
      AError := 'the page has no image data';
    if AError <> '' then
      Exit;
    BytesPerSample := T.Bits div 8;
    RowBytes := T.Width * T.Samples * BytesPerSample;
    if Int64(RowBytes) * T.Height > 1024 * 1024 * 1024 then
    begin
      AError := 'the page is too large';
      Exit;
    end;
    SetLength(Raw, Int64(RowBytes) * T.Height);
    { The strips, one after the other. }
    Row := 0;
    for S := 0 to High(T.StripOffsets) do
    begin
      if Row >= T.Height then
        Break;
      if Assigned(ACancel) and ACancel() then
      begin
        AError := 'cancelled';
        Exit;
      end;
      RowsHere := Min(T.RowsPerStrip, T.Height - Row);
      Want := Int64(RowsHere) * RowBytes;
      Dst := @Raw[Int64(Row) * RowBytes];
      if T.Compression = 1 then
      begin
        if not ReadAt(F, T.StripOffsets[S], Dst^, Min(Want, T.StripCounts[S])) then
        begin
          AError := 'the file ends inside page ' + IntToStr(PageIndex + 1);
          Exit;
        end;
      end
      else
      begin
        SetLength(Squeezed, T.StripCounts[S]);
        if (T.StripCounts[S] <= 0) or not ReadAt(F, T.StripOffsets[S], Squeezed[0], Length(Squeezed)) then
        begin
          AError := 'the file ends inside page ' + IntToStr(PageIndex + 1);
          Exit;
        end;
        case T.Compression of
          5: Got := LzwDecodeStrip(@Squeezed[0], Length(Squeezed), Dst, Want);
          8, 32946: Got := DeflateDecode(@Squeezed[0], Length(Squeezed), Dst, Want);
          32773: Got := PackBitsDecode(@Squeezed[0], Length(Squeezed), Dst, Want);
        else
          Got := 0;
        end;
        if Got <= 0 then
        begin
          AError := 'page ' + IntToStr(PageIndex + 1) + ' can''t be decompressed';
          Exit;
        end;
      end;
      { The horizontal predictor: differences along each row. }
      if T.Predictor = 2 then
        for Y := 0 to RowsHere - 1 do
        begin
          Src := Dst + Y * RowBytes;
          if BytesPerSample = 1 then
            for X := T.Samples to T.Width * T.Samples - 1 do
              Src[X] := Byte(Src[X] + Src[X - T.Samples])
          else
            for X := T.Samples to T.Width * T.Samples - 1 do
            begin
              if P.Form.Motorola then
              begin
                V := ((Src[2 * X] shl 8) or Src[2 * X + 1]) +
                  ((Src[2 * (X - T.Samples)] shl 8) or Src[2 * (X - T.Samples) + 1]);
                Src[2 * X] := (V shr 8) and $FF;
                Src[2 * X + 1] := V and $FF;
              end
              else
              begin
                V := (Src[2 * X] or (Src[2 * X + 1] shl 8)) +
                  (Src[2 * (X - T.Samples)] or (Src[2 * (X - T.Samples) + 1] shl 8));
                Src[2 * X] := V and $FF;
                Src[2 * X + 1] := (V shr 8) and $FF;
              end;
            end;
        end;
      Inc(Row, RowsHere);
    end;
    Squeezed := nil;

    { 16 bits: from the page's lowest to its highest value. }
    Lo := 0;
    Hi := 255;
    if (BytesPerSample = 2) and (T.MaxSample > 0) and (T.MaxSample < 65535) then
    begin
      Lo := 0;                    { the camera's range: frames alike }
      Hi := T.MaxSample;
    end
    else if BytesPerSample = 2 then
    begin
      Lo := 65535;
      Hi := 0;
      for Y := 0 to T.Height - 1 do
        for X := 0 to T.Width - 1 do
          for C := 0 to Min(T.Samples, 3) - 1 do
          begin
            V := Sample(X, Y, C);
            if V < Lo then
              Lo := V;
            if V > Hi then
              Hi := V;
          end;
      if Hi <= Lo then
        Hi := Lo + 1;
    end;
    Scale := 255 / (Hi - Lo);

    SetLength(ARGBA, Int64(T.Width) * T.Height * 4);
    Dst := @ARGBA[0];
    for Y := 0 to T.Height - 1 do
    begin
      if Assigned(ACancel) and ((Y and 255) = 0) and ACancel() then
      begin
        AError := 'cancelled';
        ARGBA := nil;
        Exit;
      end;
      for X := 0 to T.Width - 1 do
      begin
        if T.Samples = 1 then
        begin
          V := Sample(X, Y, 0);
          if BytesPerSample = 2 then
            V := Round((V - Lo) * Scale);
          if T.Photometric = 0 then
            V := 255 - V;                 { WhiteIsZero }
          Px[0] := V;
          Px[1] := V;
          Px[2] := V;
        end
        else
          for C := 0 to 2 do
          begin
            V := Sample(X, Y, C);
            if BytesPerSample = 2 then
              V := Round((V - Lo) * Scale);
            Px[C] := V;
          end;
        Dst[0] := EnsureRange(Px[0], 0, 255);
        Dst[1] := EnsureRange(Px[1], 0, 255);
        Dst[2] := EnsureRange(Px[2], 0, 255);
        Dst[3] := 255;
        Inc(Dst, 4);
      end;
    end;
    AWidth := T.Width;
    AHeight := T.Height;
    Result := True;
  finally
    F.Free;
  end;
end;

initialization
  CacheLock := TCriticalSection.Create;
  RegisterContainerReader('Multipage TIFF', '.tif', @ListTiff, @DecodeTiff);
  RegisterContainerReader('Multipage TIFF', '.tiff', @ListTiff, @DecodeTiff);
  RegisterContainerStacks('.tif', @FramesTiff, @NoteTiff);
  RegisterContainerStacks('.tiff', @FramesTiff, @NoteTiff);
  RegisterEditionKey(MovieSection, KeyFrameRate, '10',
    'Multipage TIFF movies (Thorlabs): frames per second they play at, as they were taken; '
    + 'the files hold no frame times.');
  { Only TIFFs with more pages than one; single pages stay images. }
  RegisterContainerProbe('.tif', @TiffHasPages);
  RegisterContainerProbe('.tiff', @TiffHasPages);

finalization
  FreeAndNil(CacheLock);
end.
