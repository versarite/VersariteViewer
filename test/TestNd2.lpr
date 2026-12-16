program TestNd2;

{
  Checks the Nikon .nd2 reader of the microscopy edition (M4, Dec 4
  2026), uNd2File and uNd2Container:
  - a small .nd2 made here (4 x 3 pixels, two 12-bit channels in 16
    bits, zlib-packed, a z stack of 3 frames with stage positions): the
    attributes, calibration, objective, channels and colours, the
    experiment, one channel's plane, a frame and the projection in
    colour, the container's entries, frames, notes and metadata;
  - the same as separate pictures (a custom loop), uncompressed;
  - damaged files: not an .nd2, cut off (no chunk map);
  - entry ids (Nd2FrameOfId);
  - the container's item in its folder (DecodeContainerCover, Dec 4);
  - the user's own Ti files, if they are in test\images\Microscope
    images (private: never in the repository): frame counts, sizes,
    pixel size, objective, camera, a few pixels and the pixel sums of a
    few frames, as a Python reference reader computed them.

  Build and run with build_test.bat (plain fpc).
}

{$mode ObjFPC}{$H+}

uses
  Classes,
  SysUtils,
  zstream,
  uContainers,
  uNd2File,
  uNd2Container;

var
  PassCount, FailCount: Integer;

procedure Check(const ALabel: string; ACondition: Boolean; const ADetail: string = '');
begin
  if ACondition then
  begin
    Inc(PassCount);
    WriteLn('  PASS  ', ALabel);
  end
  else
  begin
    Inc(FailCount);
    WriteLn('  FAIL  ', ALabel);
    if ADetail <> '' then
      WriteLn('         got: ', ADetail);
  end;
end;

function Near(A, B: Double): Boolean;
begin
  Result := Abs(A - B) < 1e-6 * Abs(B) + 1e-9;
end;

{ ---- writing the LV format ---- }

procedure Put(var AData: TBytes; const ABytes; ACount: Integer);
var
  N: Integer;
begin
  N := Length(AData);
  SetLength(AData, N + ACount);
  if ACount > 0 then
    Move(ABytes, AData[N], ACount);
end;

function Join(const AParts: array of TBytes): TBytes;
var
  I: Integer;
begin
  Result := nil;
  for I := 0 to High(AParts) do
    if Length(AParts[I]) > 0 then
      Put(Result, AParts[I][0], Length(AParts[I]));
end;

function Head(AType: Byte; const AName: string): TBytes;
var
  U: UnicodeString;
  Zero: Word;
  N: Byte;
begin
  Result := nil;
  U := UnicodeString(AName);
  Put(Result, AType, 1);
  N := Length(U) + 1;
  Put(Result, N, 1);
  if Length(U) > 0 then
    Put(Result, U[1], Length(U) * 2);
  Zero := 0;
  Put(Result, Zero, 2);
end;

function LvByte(const AName: string; AValue: Byte): TBytes;
begin
  Result := Head(1, AName);
  Put(Result, AValue, 1);
end;

function LvU32(const AName: string; AValue: LongWord): TBytes;
begin
  Result := Head(3, AName);
  Put(Result, AValue, 4);
end;

function LvDouble(const AName: string; AValue: Double): TBytes;
begin
  Result := Head(6, AName);
  Put(Result, AValue, 8);
end;

function LvString(const AName, AValue: string): TBytes;
var
  U: UnicodeString;
  Zero: Word;
begin
  Result := Head(8, AName);
  U := UnicodeString(AValue);
  if Length(U) > 0 then
    Put(Result, U[1], Length(U) * 2);
  Zero := 0;
  Put(Result, Zero, 2);
end;

function LvLevel(const AName: string; const AItems: array of TBytes): TBytes;
var
  Body: TBytes;
  Count: LongWord;
  Len, Off: QWord;
  I: Integer;
begin
  Result := Head(11, AName);
  Body := Join(AItems);
  Count := Length(AItems);
  Len := Length(Result) + 12 + Length(Body);
  Put(Result, Count, 4);
  Put(Result, Len, 8);
  if Length(Body) > 0 then
    Put(Result, Body[0], Length(Body));
  Off := 0;
  for I := 0 to High(AItems) do
    Put(Result, Off, 8);
end;

function Doubles(const AValues: array of Double): TBytes;
var
  I: Integer;
begin
  Result := nil;
  for I := 0 to High(AValues) do
    Put(Result, AValues[I], 8);
end;

{ ---- a small .nd2 made here ---- }

type
  TChunk = record
    Name: string;
    Data: TBytes;
  end;

{ The test value of frame F, channel C at (X, Y): fits 12 bits. }
function TestValue(F, C, X, Y: Integer): Word;
begin
  Result := (F * 100 + Y * 10 + X) * (C + 1) + 7;
end;

function Zipped(const AData: TBytes): TBytes;
var
  Output: TBytesStream;
  Zip: TCompressionStream;
begin
  Output := TBytesStream.Create;
  try
    Zip := TCompressionStream.Create(clDefault, Output);
    try
      Zip.WriteBuffer(AData[0], Length(AData));
    finally
      Zip.Free;
    end;
    Result := Copy(Output.Bytes, 0, Output.Size);
  finally
    Output.Free;
  end;
end;

procedure WriteChunk(AStream: TStream; const AName: string; const AData: TBytes);
var
  Magic, NameLen: LongWord;
  Size: QWord;
begin
  Magic := $0ABECEDA;
  NameLen := Length(AName);
  Size := Length(AData);
  AStream.WriteBuffer(Magic, 4);
  AStream.WriteBuffer(NameLen, 4);
  AStream.WriteBuffer(Size, 8);
  AStream.WriteBuffer(AName[1], NameLen);
  if Size > 0 then
    AStream.WriteBuffer(AData[0], Size);
end;

{ ALoop 4 = a z stack (zlib), 7 = custom pictures (uncompressed).
  ANoMap: no chunk map (cut off). }
procedure MakeSmallNd2(const AFileName: string; ALoop: Integer; ANoMap: Boolean = False);
const
  W = 4;
  H = 3;
  Frames = 3;
var
  Chunks: array of TChunk;
  Offsets: array of Int64;
  S: TFileStream;
  Pixels, Sig, Map: TBytes;
  F, C, X, Y, I: Integer;
  V: Word;
  T, MapOff: QWord;
  Compression: LongWord;
  Name: string;
  Ver: array[0..63] of Byte;

  procedure AddChunk(const AName: string; const AData: TBytes);
  begin
    SetLength(Chunks, Length(Chunks) + 1);
    Chunks[High(Chunks)].Name := AName;
    Chunks[High(Chunks)].Data := AData;
  end;

begin
  Chunks := nil;
  if ALoop = 4 then
    Compression := 0
  else
    Compression := 2;
  AddChunk('ImageAttributesLV!', LvLevel('SLxImageAttributes', [
    LvU32('uiWidth', W), LvU32('uiWidthBytes', W * 2 * 2), LvU32('uiHeight', H),
    LvU32('uiComp', 2), LvU32('uiBpcInMemory', 16), LvU32('uiBpcSignificant', 12),
    LvU32('uiSequenceCount', Frames), LvU32('eCompression', Compression),
    LvU32('ePixelType', 1)]));
  AddChunk('ImageCalibrationLV|0!', LvLevel('SLxCalibration', [
    LvDouble('dCalibration', 0.25), LvDouble('dAspect', 1), LvByte('bValid', 1),
    LvString('sObjective', 'Plan Apo 100x')]));
  AddChunk('ImageMetadataLV!', LvLevel('SLxExperiment', [
    LvU32('eType', ALoop),
    LvLevel('uLoopPars', [LvU32('uiCount', Frames), LvDouble('dZStep', 0.5)]),
    { a nested eType that must not count as a loop }
    LvLevel('sAutoFocusBeforeLoop', [LvU32('eType', 9)]),
    LvU32('uiNextLevelCount', 0)]));
  AddChunk('ImageMetadataSeqLV|0!', LvLevel('SLxPictureMetadata', [
    LvDouble('dTimeAbsolute', 2461378.5),
    LvLevel('sPicturePlanes', [LvU32('uiCount', 2),
      LvLevel('sPlaneNew', [
        LvLevel('a0', [LvString('sDescription', 'DAPI'), LvU32('uiColor', $FF0000)]),
        LvLevel('a1', [LvString('sDescription', 'FITC'), LvU32('uiColor', $00FF00)])])]),
    LvLevel('sSampleSetting', [LvLevel('a0', [
      LvLevel('pCameraSetting', [LvString('CameraUserName', 'Test Cam')]),
      LvLevel('pObjectiveSetting', [LvString('wsObjectiveName', 'Plan Apo 100x Oil'),
        LvDouble('dObjectiveMag', 100), LvDouble('dObjectiveNA', 1.45),
        LvDouble('dRefractIndex', 1.515)])])])]));
  for F := 0 to Frames - 1 do
  begin
    Pixels := nil;
    for Y := 0 to H - 1 do
      for X := 0 to W - 1 do
        for C := 0 to 1 do
        begin
          V := TestValue(F, C, X, Y);
          Put(Pixels, V, 2);
        end;
    if Compression = 0 then
      Pixels := Zipped(Pixels);
    AddChunk('ImageDataSeq|' + IntToStr(F) + '!', Join([Doubles([F * 1500.0]), Pixels]));
  end;
  AddChunk('CustomData|X!', Doubles([100, 100, 100]));
  AddChunk('CustomData|Y!', Doubles([-20, -20, -20]));
  AddChunk('CustomData|Z!', Doubles([10, 10.5, 11]));
  AddChunk('CustomData|AcqTimesCache!', Doubles([0, 1500, 3000]));

  S := TFileStream.Create(AFileName, fmCreate);
  try
    FillChar(Ver, SizeOf(Ver), 0);
    Name := 'Ver3.0';
    Move(Name[1], Ver[0], Length(Name));
    Sig := nil;
    Put(Sig, Ver, SizeOf(Ver));
    WriteChunk(S, 'ND2 FILE SIGNATURE CHUNK NAME01!', Sig);
    SetLength(Offsets, Length(Chunks));
    for I := 0 to High(Chunks) do
    begin
      Offsets[I] := S.Position;
      WriteChunk(S, Chunks[I].Name, Chunks[I].Data);
    end;
    if ANoMap then
      Exit;
    Map := nil;
    for I := 0 to High(Chunks) do
    begin
      Name := Chunks[I].Name;
      Put(Map, Name[1], Length(Name));
      T := Offsets[I];
      Put(Map, T, 8);
      T := Length(Chunks[I].Data);
      Put(Map, T, 8);
    end;
    Name := 'ND2 CHUNK MAP SIGNATURE 0000001!';
    Put(Map, Name[1], Length(Name));
    MapOff := S.Position;
    Put(Map, MapOff, 8);
    WriteChunk(S, 'ND2 FILEMAP SIGNATURE NAME 0001!', Map);
    S.WriteBuffer(Name[1], Length(Name));
    S.WriteBuffer(MapOff, 8);
  finally
    S.Free;
  end;
end;

{ ---- the tests ---- }

procedure TestSmallStack(const ADir: string);
var
  FileName: string;
  Nd2: TNd2File;
  Plane: TWordArrayNd2;
  W, H, I: Integer;
  RGBA: TBytes;
  Entries: TContainerEntryArray;
  Err: string;
  OK, AllRight: Boolean;
  Px: Double;
  PW, PH: Integer;
  Mic, Obj: string;
  Lines: TStringArray;
begin
  WriteLn('A small z stack (zlib, two channels)');
  FileName := ADir + 'stack.nd2';
  MakeSmallNd2(FileName, 4);
  Check('IsNd2File', IsNd2File(FileName));
  Nd2 := TNd2File.Create;
  try
    Check('opens', Nd2.Open(FileName), Nd2.ErrorText);
    Check('4 x 3, 2 components, 16/12 bits', (Nd2.Width = 4) and (Nd2.Height = 3)
      and (Nd2.Components = 2) and (Nd2.BitsInMemory = 16) and (Nd2.BitsSignificant = 12),
      Format('%d x %d, %d, %d/%d', [Nd2.Width, Nd2.Height, Nd2.Components, Nd2.BitsInMemory, Nd2.BitsSignificant]));
    Check('3 frames, lossless', (Nd2.FrameCount = 3) and (Nd2.Compression = 0));
    Check('pixel size 0.25 µm', Near(Nd2.PixelSize, 0.25), FloatToStr(Nd2.PixelSize));
    Check('objective from the picture, NA 1.45', (Nd2.Objective = 'Plan Apo 100x Oil') and Near(Nd2.ObjectiveNA, 1.45),
      Nd2.Objective + ' ' + FloatToStr(Nd2.ObjectiveNA));
    Check('camera', Nd2.Camera = 'Test Cam', Nd2.Camera);
    Check('one loop: z 3 (the autofocus eType not counted)', (Nd2.LoopCount = 1) and (Nd2.LoopTypes[0] = 4)
      and (Nd2.LoopCounts[0] = 3), IntToStr(Nd2.LoopCount));
    Check('a z stack, step 0.5 µm', (Nd2.Arrangement = naDepth) and Near(Nd2.ZStep, 0.5));
    Check('summary', Nd2.Summary = 'z 3 × 0.50 µm', Nd2.Summary);
    Check('channels DAPI blue, FITC green', (Nd2.ChannelCount = 2) and (Nd2.Channels[0].Name = 'DAPI')
      and (Nd2.Channels[0].Blue = 255) and (Nd2.Channels[0].Red = 0)
      and (Nd2.Channels[1].Name = 'FITC') and (Nd2.Channels[1].Green = 255) and (Nd2.Channels[1].Blue = 0));
    Check('stage positions', Nd2.Frames[1].HasPosition and Near(Nd2.Frames[1].Z, 10.5) and Near(Nd2.Frames[2].X, 100));
    Check('times', Near(Nd2.Frames[2].TimeMs, 3000));
    Check('started 2026-12-04 00:00 (JDN 2461378.5)', FormatDateTime('yyyy-mm-dd hh:nn', Nd2.Acquired) = '2026-12-04 00:00',
      FormatDateTime('yyyy-mm-dd hh:nn', Nd2.Acquired));
    OK := Nd2.ReadChannelPlane(2, 1, Plane);
    AllRight := OK and (Length(Plane) = 12);
    if AllRight then
      for I := 0 to 11 do
        if Plane[I] <> TestValue(2, 1, I mod 4, I div 4) then
          AllRight := False;
    Check('frame 3, channel 2: all 12 values', AllRight, Nd2.ErrorText);
    Check('frame 4 is not there', not Nd2.ReadChannelPlane(3, 0, Plane));
    Check('frame in colour', Nd2.RenderFrameRGBA(0, W, H, RGBA, nil) and (W = 4) and (H = 3)
      and (Length(RGBA) = 48) and (RGBA[3] = 255));
    { channel 1 blue, channel 2 green: the darkest pixel black, the
      brightest blue + green (stretched), no red anywhere. }
    AllRight := True;
    for I := 0 to 11 do
      if RGBA[I * 4] <> 0 then
        AllRight := False;
    Check('no red', AllRight);
    Check('brightest pixel: full blue and green', (RGBA[11 * 4 + 1] = 255) and (RGBA[11 * 4 + 2] = 255),
      Format('%d %d', [RGBA[11 * 4 + 1], RGBA[11 * 4 + 2]]));
    Check('projection', Nd2.RenderProjectionRGBA(W, H, RGBA, nil) and (Length(RGBA) = 48));
    Check('lines name the objective', (Length(Nd2.Lines) > 0)
      and (Pos('Objective: Plan Apo 100x Oil, NA 1.45', string.Join('|', Nd2.Lines)) > 0),
      string.Join(' | ', Nd2.Lines));
  finally
    Nd2.Free;
  end;
  { Through the containers. }
  Check('a container', IsContainerName(FileName));
  Check('one entry: the stack', ListContainerEntries(FileName, Entries) and (Length(Entries) = 1)
    and (Entries[0].Id = 'Stack') and (Entries[0].Frames = 3), IntToStr(Length(Entries)));
  Check('the stack''s frames', ListContainerEntries(MakeVirtualName(FileName, 'Stack'), Entries)
    and (Length(Entries) = 3) and (Entries[1].Id = 'Stack|#z02') and (Pos('0.50 µm', Entries[1].Name) > 0),
    IntToStr(Length(Entries)));
  Check('note: projection', ContainerEntryNote(MakeVirtualName(FileName, 'Stack')) = 'z 3 × 0.50 µm (projection)',
    ContainerEntryNote(MakeVirtualName(FileName, 'Stack')));
  Check('decode the stack', DecodeContainerEntry(MakeVirtualName(FileName, 'Stack'), nil, W, H, RGBA, Err)
    and (W = 4), Err);
  Check('decode a frame', DecodeContainerEntry(MakeVirtualName(FileName, 'Stack|#z03'), nil, W, H, RGBA, Err)
    and (H = 3), Err);
  Check('a frame that is not there', not DecodeContainerEntry(MakeVirtualName(FileName, 'Stack|#z04'), nil, W, H, RGBA, Err));
  Check('metadata', Nd2MetadataFor(MakeVirtualName(FileName, 'Stack|#z02'), Px, PW, PH, Mic, Obj, Lines)
    and Near(Px, 0.25) and (PW = 4) and (Obj = 'Plan Apo 100x Oil'));
  Check('no metadata for a plain file', not Nd2MetadataFor(FileName, Px, PW, PH, Mic, Obj, Lines));
end;

procedure TestSmallPictures(const ADir: string);
var
  FileName, Note: string;
  Nd2: TNd2File;
  Entries: TContainerEntryArray;
  Plane: TWordArrayNd2;
  W, H: Integer;
  RGBA: TBytes;
  Err: string;
  Px: Double;
  PW, PH: Integer;
  Mic, Obj: string;
  Lines: TStringArray;
begin
  WriteLn('Separate pictures (custom loop, uncompressed)');
  FileName := ADir + 'pictures.nd2';
  MakeSmallNd2(FileName, 7);
  Nd2 := TNd2File.Create;
  try
    Check('opens', Nd2.Open(FileName), Nd2.ErrorText);
    Check('pictures', (Nd2.Arrangement = naPictures) and (Nd2.Summary = '3 pictures'), Nd2.Summary);
    Check('uncompressed plane', Nd2.ReadChannelPlane(1, 0, Plane) and (Plane[5] = TestValue(1, 0, 1, 1)));
  finally
    Nd2.Free;
  end;
  Check('three entries', ListContainerEntries(FileName, Entries) and (Length(Entries) = 3)
    and (Entries[0].Id = 'Frame01') and (Entries[2].Id = 'Frame03') and (Entries[0].Frames = 0));
  Check('names with their times', (Length(Entries) = 3) and (Entries[1].Name = 'Frame 2    +1.5 s'),
    Entries[1].Name);
  Note := ContainerEntryNote(MakeVirtualName(FileName, 'Frame02'));
  Check('note: time and stage', Note = 'Frame 2 of 3: +1.5 s, stage X 100.0 Y -20.0 Z 10.50 µm', Note);
  Check('decode a picture', DecodeContainerEntry(MakeVirtualName(FileName, 'Frame03'), nil, W, H, RGBA, Err)
    and (W = 4) and (Length(RGBA) = 48), Err);
  Check('the frame''s line in the metadata', Nd2MetadataFor(MakeVirtualName(FileName, 'Frame02'),
    Px, PW, PH, Mic, Obj, Lines) and (Length(Lines) > 0) and (Pos('Frame 2 of 3', Lines[High(Lines)]) = 1));
  Check('channel line: as set for the first frame', Pos('as set for the first frame', string.Join('|', Lines)) > 0);
  { The container's item in its folder (Dec 4 2026): its first image,
    never larger (4 x 3 stays 4 x 3). }
  Check('cover: the first frame', DecodeContainerCover(FileName, nil, W, H, RGBA, Err)
    and (W = 4) and (H = 3) and (Length(RGBA) = 48), Err);
  Check('no cover of a frame', not DecodeContainerCover(MakeVirtualName(FileName, 'Frame01'), nil, W, H, RGBA, Err));
end;

procedure TestDamaged(const ADir: string);
var
  FileName: string;
  Nd2: TNd2File;
  S: TStringList;
begin
  WriteLn('Damaged files');
  FileName := ADir + 'text.nd2';
  S := TStringList.Create;
  try
    S.Text := 'not an nd2 file, just some text that is long enough to be read as a header' + StringOfChar('x', 200);
    S.SaveToFile(FileName);
  finally
    S.Free;
  end;
  Nd2 := TNd2File.Create;
  try
    Check('text: not opened', not Nd2.Open(FileName));
    Check('text: said so', Nd2.ErrorText = 'not an .nd2 file', Nd2.ErrorText);
    Check('text: not IsNd2File', not IsNd2File(FileName));
    FileName := ADir + 'cut.nd2';
    MakeSmallNd2(FileName, 7, True);
    Check('cut off: not opened', not Nd2.Open(FileName));
    Check('cut off: said so', Pos('chunk map', Nd2.ErrorText) > 0, Nd2.ErrorText);
    Check('missing file: not opened', not Nd2.Open(ADir + 'none.nd2'));
  finally
    Nd2.Free;
  end;
end;

procedure TestIds;
var
  F: Integer;
  S: Boolean;
begin
  WriteLn('Entry ids');
  Check('Frame03 -> 2', Nd2FrameOfId('Frame03', 14, F, S) and (F = 2) and not S);
  Check('Frame014 (100+ frames) -> 13', Nd2FrameOfId('Frame014', 140, F, S) and (F = 13));
  Check('Frame15 of 14: no', not Nd2FrameOfId('Frame15', 14, F, S));
  Check('Frame00: no', not Nd2FrameOfId('Frame00', 14, F, S));
  Check('Stack -> projection', Nd2FrameOfId('Stack', 5, F, S) and (F = -1));
  Check('Stack|#t05 -> 4', Nd2FrameOfId('Stack|#t05', 5, F, S) and (F = 4) and S);
  Check('Series009: no', not Nd2FrameOfId('Series009', 5, F, S));
end;

{ ---- the user's files ---- }

type
  TReference = record
    FileName: string;
    Frames: Integer;
    Frame: Integer;
    Sum: Int64;
    First, Middle, Last: Word;   { (0,0), (1234,1000), (2559,2159) }
  end;

const
  References: array[0..6] of TReference = (
    (FileName: 'soybean001.nd2'; Frames: 14; Frame: 0; Sum: 840728399; First: 108; Middle: 390; Last: 103),
    (FileName: 'soybean001.nd2'; Frames: 14; Frame: 4; Sum: 11708046859; First: 119; Middle: 2189; Last: 111),
    (FileName: 'soybean001.nd2'; Frames: 14; Frame: 13; Sum: 1086602659; First: 107; Middle: 149; Last: 104),
    (FileName: 'ecoli004.nd2'; Frames: 16; Frame: 0; Sum: 7981051573; First: 112; Middle: 1541; Last: 104),
    (FileName: 'ecoli004.nd2'; Frames: 16; Frame: 15; Sum: 12641864277; First: 117; Middle: 2253; Last: 104),
    (FileName: 'archaeallipids.nd2'; Frames: 30; Frame: 0; Sum: 754845889; First: 107; Middle: 107; Last: 109),
    (FileName: 'archaeallipids.nd2'; Frames: 30; Frame: 29; Sum: 1953241643; First: 113; Middle: 1536; Last: 101));

procedure TestUserFiles;
var
  Dir, FileName, Last: string;
  Nd2: TNd2File;
  R: Integer;
  Plane: TWordArrayNd2;
  Sum: Int64;
  I: Integer;
  Entries: TContainerEntryArray;
  T0: QWord;
  CW, CH: Integer;
  Cover: TBytes;
  Err: string;
begin
  WriteLn('The user''s Ti files (if present)');
  Dir := ExtractFilePath(ParamStr(0)) + 'images' + PathDelim + 'Microscope images' + PathDelim;
  Last := '';
  Nd2 := TNd2File.Create;
  try
    for R := 0 to High(References) do
    begin
      FileName := Dir + References[R].FileName;
      if not FileExists(FileName) then
      begin
        WriteLn('  (', References[R].FileName, ' not there: skipped)');
        Continue;
      end;
      if FileName <> Last then
      begin
        T0 := GetTickCount64;
        Check(References[R].FileName + ' opens', Nd2.Open(FileName), Nd2.ErrorText);
        WriteLn('         (', GetTickCount64 - T0, ' ms)');
        Last := FileName;
        Check('  2560 x 2160, 12 bit, ' + IntToStr(References[R].Frames) + ' frames',
          (Nd2.Width = 2560) and (Nd2.Height = 2160) and (Nd2.BitsSignificant = 12)
          and (Nd2.FrameCount = References[R].Frames), IntToStr(Nd2.FrameCount));
        Check('  0.1083 µm, Achromat 60x NA 0.80', Near(Nd2.PixelSize, 0.108333333333333)
          and (Nd2.Objective = 'Achromat 60x') and Near(Nd2.ObjectiveNA, 0.8));
        Check('  Andor Zyla on a Nikon Ti', (Pos('Andor Zyla', Nd2.Camera) = 1) and (Nd2.Microscope = 'Nikon Ti'),
          Nd2.Camera + ' / ' + Nd2.Microscope);
        Check('  separate pictures (custom loop)', (Nd2.Arrangement = naPictures)
          and (Nd2.LoopCount = 1) and (Nd2.LoopTypes[0] = 7));
        Check('  stage positions', Nd2.Frames[0].HasPosition);
        Check('  as many entries as frames', ListContainerEntries(FileName, Entries)
          and (Length(Entries) = References[R].Frames));
        for I := 0 to High(Nd2.Lines) do
          WriteLn('         ', Nd2.Lines[I]);
        T0 := GetTickCount64;
        Check('  cover: 320 x 270', DecodeContainerCover(FileName, nil, CW, CH, Cover, Err)
          and (CW = 320) and (CH = 270), Format('%d x %d %s', [CW, CH, Err]));
        WriteLn('         (', GetTickCount64 - T0, ' ms)');
      end;
      Check(Format('  frame %d: pixel sum and three pixels', [References[R].Frame + 1]),
        Nd2.ReadChannelPlane(References[R].Frame, 0, Plane), Nd2.ErrorText);
      if Length(Plane) = 2560 * 2160 then
      begin
        Sum := 0;
        for I := 0 to High(Plane) do
          Inc(Sum, Plane[I]);
        Check('    sum', Sum = References[R].Sum, IntToStr(Sum));
        Check('    pixels', (Plane[0] = References[R].First) and (Plane[1000 * 2560 + 1234] = References[R].Middle)
          and (Plane[High(Plane)] = References[R].Last),
          Format('%d %d %d', [Plane[0], Plane[1000 * 2560 + 1234], Plane[High(Plane)]]));
      end;
    end;
  finally
    Nd2.Free;
  end;
end;

var
  TempDir: string;
begin
  PassCount := 0;
  FailCount := 0;
  WriteLn('Versarite Image Lab .nd2 reader test (M4)');
  TempDir := IncludeTrailingPathDelimiter(GetTempDir) + 'mviewlab_nd2_test' + PathDelim;
  ForceDirectories(TempDir);
  TestSmallStack(TempDir);
  TestSmallPictures(TempDir);
  TestDamaged(TempDir);
  TestIds;
  TestUserFiles;
  WriteLn;
  WriteLn(Format('%d passed, %d failed', [PassCount, FailCount]));
  if FailCount > 0 then
    ExitCode := 1;
end.
