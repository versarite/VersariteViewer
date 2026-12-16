unit uNd2File;

{
  Unit: uNd2File

  Purpose
  -------
  Reads Nikon NIS-Elements .nd2 files (version 3, NIS-Elements 4 and
  later; M4, Dec 4 2026): what a file holds (its frames, how they were
  taken), what the microscope says about it (pixel size, objective,
  camera, channels, per-frame time and stage position), and its pixels:
  one channel of one frame, or a frame / a maximum projection as RGBA.

  The file
  --------
  - Every part is a chunk: uint32 $0ABECEDA, uint32 n, uint64 size, the
    name (n bytes, ending in '!'), then size bytes of data. The first
    chunk is 'ND2 FILE SIGNATURE CHUNK NAME01!' with 'Ver3.0'.
  - The file ends with the chunk map: 'ND2 CHUNK MAP SIGNATURE
    0000001!' and the map chunk's offset (uint64) in the last 40 bytes;
    the map lists name, offset, size of every chunk, ending with the
    signature again.
  - Metadata chunks are in Nikon's "LV" binary format: items of byte
    type, byte n, name (n UTF-16 characters with the 0), value. Types:
    1 byte, 2 int32, 3 uint32, 4 int64, 5 uint64, 6 double, 7 pointer
    (uint64), 8 UTF-16 string ending in 0, 9 byte array (uint64 size,
    then the bytes), 11 a level: uint32 count, uint64 length (from the
    level item's first byte to the end of its items), the items, then
    count uint64 offsets.
    - ImageAttributesLV!: width, height, components, bits in memory /
      significant, row bytes, frame count, compression (0 lossless =
      zlib, 1 lossy, 2 none).
    - ImageCalibrationLV|0!: dCalibration (µm per pixel), sObjective.
    - ImageMetadataLV!: the experiment, its loops (eType 1 time,
      2 XY positions, 4 z, 7 custom = frames captured one by one,
      8 time (NE), 10 z (accurate); uLoopPars/uiCount; nested levels
      under ppNextLevelEx).
    - ImageMetadataSeqLV|0!: the first frame's picture: its planes
      (channels: sDescription, uiColor as 00BBGGRR, the filters'
      wavelengths), camera, objective (name, NA, magnification),
      microscope, start time (dTimeAbsolute, a Julian day number).
  - Frames: 'ImageDataSeq|<n>!', a double (ms since the start), then
    the pixels: rows of uiWidthBytes bytes, each pixel uiComp samples of
    8 or 16 bits, little-endian (zlib-packed after the double when
    lossless).
  - 'CustomData|X!' / '|Y!' / '|Z!': the stage position of each frame
    (doubles, µm); 'CustomDataVar|AppInfo_V1_0!': the software (XML).
  Checked on the user's Ti files (Andor Zyla, 2560 x 2160, 12 bit):
  pixel sums agree with a Python reference reader.

  Owns
  ----
  - The chunk map, the metadata facts and the per-frame times and
    positions. Pixels are read on request, from the file, and not kept.

  Knows
  -----
  - Nothing of MView: no LCL, no BGRABitmap (TestNd2 builds with plain
    fpc).

  Responsibilities
  ----------------
  - Open: signature, chunk map, the metadata chunks (a few small reads
    at the start and the end of the file; the pixel data is skipped).
    False and ErrorText for anything else (the older JPEG 2000 .nd2 of
    NIS-Elements 3 included: not supported, said so).
  - ReadChannelPlane: one channel of one frame, as Words.
  - RenderFrameRGBA / RenderProjectionRGBA: one frame / the maximum of
    several, each channel stretched from its 0.1 % to its 99.9 % value
    (12-bit fluorescence is near black when only shifted to 8 bits),
    one channel in grey, several in their colours.
  - What the frames are (Arrangement): separate pictures (a custom loop,
    XY positions, nested loops) or one stack along z or t.
  - IsNd2File: by extension and the first bytes.

  Does NOT
  --------
  - Lossy (JPEG) compressed frames, float pixels, the old JPEG 2000
    files. Tiles / stitched large images are read as one plane.
  - Apply NIS-Elements' saved display settings (LUTs).
  - Know a frame's channel when the frames differ: the file keeps the
    first frame's description only (the user's files mix brightfield
    and Cy5 under one 'Cy5'), so a single channel is shown in grey.

  Threads
  -------
  A TNd2File is used by one thread at a time; separate instances on
  separate threads are fine (each reads the file on its own).

  Uses (MView units)
  ------------------
  (none)
  Libraries:      Classes, SysUtils, Math, zstream (paszlib)

  Used by
  -------
  uNd2Container; test\TestNd2.lpr
}

{$mode ObjFPC}{$H+}

interface

uses
  Classes,
  SysUtils;

type
  TWordArrayNd2 = array of Word;

  TNd2Channel = record
    Name: string;             { 'Cy5' }
    Red, Green, Blue: Byte;   { its colour at full value }
    Excitation: Double;       { nm; 0 = unknown }
    Emission: Double;
  end;

  { What the frames are. }
  TNd2Arrangement = (naPictures, naDepth, naTime);

  TNd2Frame = record
    TimeMs: Double;           { since the first frame; -1 = unknown }
    X, Y, Z: Double;          { stage, µm }
    HasPosition: Boolean;
  end;

  TNd2Cancel = function: Boolean of object;

  TNd2File = class
  private
    FFileName: string;
    FErrorText: string;
    FChunkNames: TStringList;     { name -> index into FChunkOffsets }
    FChunkOffsets: array of Int64;
    FChunkSizes: array of Int64;
    FWidth, FHeight: Integer;
    FComponents: Integer;
    FBitsInMemory: Integer;
    FBitsSignificant: Integer;
    FRowBytes: Integer;
    FFrameCount: Integer;
    FCompression: Integer;
    FPixelType: Integer;
    FPixelSize: Double;
    FObjective: string;
    FObjectiveNA: Double;
    FObjectiveMag: Double;
    FImmersionIndex: Double;
    FMicroscope: string;
    FCamera: string;
    FSoftware: string;
    FLightSource: string;
    FExposureMs: Double;
    FAcquired: TDateTime;
    FLoopTypes: array of Integer;
    FLoopCounts: array of Integer;
    FArrangement: TNd2Arrangement;
    FZStep: Double;
    FChannels: array of TNd2Channel;
    FFrames: array of TNd2Frame;
    FLines: TStringArray;
    function ChunkIndex(const AName: string): Integer;
    function ReadChunk(const AName: string; out AData: TBytes; AMaxSize: Int64 = 64 * 1024 * 1024): Boolean;
    function ReadChunkMap(AStream: TStream): Boolean;
    procedure ReadMetadata;
    procedure ReadFramePositions;
    procedure DecideArrangement;
    procedure MakeLines;
    function GetChannel(AIndex: Integer): TNd2Channel;
    function GetFrame(AIndex: Integer): TNd2Frame;
    function GetLoopType(AIndex: Integer): Integer;
    function GetLoopCount(AIndex: Integer): Integer;
    function ReadFrameData(AFrame: Integer; out APixels: TBytes; out ATimeMs: Double): Boolean;
    function RenderPlanes(const AFrames: array of Integer; out AWidth, AHeight: Integer;
      out ARGBA: TBytes; ACancel: TNd2Cancel): Boolean;
  public
    constructor Create;
    destructor Destroy; override;
    function Open(const AFileName: string): Boolean;
    { One channel of one frame, rows top down, AWidth x AHeight Words
      (0 .. 2^BitsSignificant - 1). }
    function ReadChannelPlane(AFrame, AChannel: Integer; out APlane: TWordArrayNd2): Boolean;
    { One frame as RGBA (R G B A per pixel). }
    function RenderFrameRGBA(AFrame: Integer; out AWidth, AHeight: Integer;
      out ARGBA: TBytes; ACancel: TNd2Cancel): Boolean;
    { The maximum over all frames (a z stack's projection). }
    function RenderProjectionRGBA(out AWidth, AHeight: Integer;
      out ARGBA: TBytes; ACancel: TNd2Cancel): Boolean;
    { 'Frame 3: +19.8 s, stage X 58262.3 Y -3893.4 Z 2170.68 µm' }
    function FrameLine(AFrame: Integer): string;
    { 'z 12 × 0.5 µm' / 't 30 × 21.3 s' / '14 pictures' }
    function Summary: string;
    function LoopCount: Integer;
    function ChannelCount: Integer;
    property FileName: string read FFileName;
    property ErrorText: string read FErrorText;
    property Width: Integer read FWidth;
    property Height: Integer read FHeight;
    property Components: Integer read FComponents;
    property BitsInMemory: Integer read FBitsInMemory;
    property BitsSignificant: Integer read FBitsSignificant;
    property FrameCount: Integer read FFrameCount;
    property Compression: Integer read FCompression;
    property PixelSize: Double read FPixelSize;           { µm; 0 = unknown }
    property Objective: string read FObjective;
    property ObjectiveNA: Double read FObjectiveNA;
    property ObjectiveMag: Double read FObjectiveMag;
    property Microscope: string read FMicroscope;
    property Camera: string read FCamera;
    property Software: string read FSoftware;
    property LightSource: string read FLightSource;
    property ExposureMs: Double read FExposureMs;
    property Acquired: TDateTime read FAcquired;          { local time of the first frame; 0 = unknown }
    property Arrangement: TNd2Arrangement read FArrangement;
    property ZStep: Double read FZStep;                   { µm, a z stack; 0 = unknown }
    property Channels[AIndex: Integer]: TNd2Channel read GetChannel;
    property Frames[AIndex: Integer]: TNd2Frame read GetFrame;
    property LoopTypes[AIndex: Integer]: Integer read GetLoopType;
    property LoopCounts[AIndex: Integer]: Integer read GetLoopCount;
    { For the metadata panel: 'Objective: Achromat 60x, NA 0.80' }
    property Lines: TStringArray read FLines;
  end;

function IsNd2File(const AFileName: string): Boolean;
{ 'custom', 'time', 'z' ...: an experiment loop's type, for the panel. }
function Nd2LoopName(AType: Integer): string;

implementation

uses
  Math,
  StrUtils,
  zstream;

const
  ChunkMagic = $0ABECEDA;
  FileSignature = 'ND2 FILE SIGNATURE CHUNK NAME01!';
  MapSignature = 'ND2 CHUNK MAP SIGNATURE 0000001!';
  { Julian day number of 1899-12-30, TDateTime's day 0. }
  JdnOfDateZero = 2415018.5;

  LoopTime = 1;
  LoopXY = 2;
  LoopZ = 4;
  LoopCustom = 7;
  LoopTimeNE = 8;
  LoopZAccurate = 10;

{ ---- small helpers ---- }

function PointFormat: TFormatSettings;
begin
  Result := DefaultFormatSettings;
  Result.DecimalSeparator := '.';
  Result.ThousandSeparator := #0;
end;

function FloatText(AValue: Double; ADigits: Integer): string;
begin
  Result := FloatToStrF(AValue, ffFixed, 15, ADigits, PointFormat);
end;

function ClampByte(AValue: LongInt): Byte; inline;
begin
  if AValue < 0 then
    Result := 0
  else if AValue > 255 then
    Result := 255
  else
    Result := AValue;
end;

function Nd2LoopName(AType: Integer): string;
begin
  case AType of
    LoopTime, LoopTimeNE: Result := 'time';
    LoopXY: Result := 'XY positions';
    3: Result := 'XY discrete';
    LoopZ, LoopZAccurate: Result := 'z';
    5: Result := 'polar';
    6: Result := 'spectral';
    LoopCustom: Result := 'custom (captured one by one)';
    9: Result := 'manual switch';
  else
    Result := 'type ' + IntToStr(AType);
  end;
end;

function IsNd2File(const AFileName: string): Boolean;
var
  S: TFileStream;
  Head: array[0..47] of Byte;
  Sig: string;
begin
  Result := False;
  if not SameText(ExtractFileExt(AFileName), '.nd2') then
    Exit;
  try
    S := TFileStream.Create(AFileName, fmOpenRead or fmShareDenyNone);
    try
      if S.Read(Head, SizeOf(Head)) <> SizeOf(Head) then
        Exit;
    finally
      S.Free;
    end;
  except
    Exit;
  end;
  if PLongWord(@Head[0])^ <> ChunkMagic then
    Exit;
  SetString(Sig, PAnsiChar(@Head[16]), 32);
  Result := Sig = FileSignature;
end;

{ ---- the LV format, flattened ----
  Every value becomes a line 'path=value' in AList, the path the names
  of its levels joined by '/': 'SLxImageAttributes/uiWidth=2560'. A
  name met twice in a level gets '#2', '#3' ... Byte arrays: their size
  ('<bytes 1234>'). }

function Utf16Text(const AData: TBytes; AStart, AChars: Int64): string;
var
  U: UnicodeString;
begin
  Result := '';
  if AChars <= 0 then
    Exit;
  SetLength(U, AChars);
  Move(AData[AStart], U[1], AChars * 2);
  Result := UTF8Encode(U);
end;

procedure ParseLV(const AData: TBytes; AStart, AEnd: Int64; ACount: Integer;
  const APrefix: string; AList: TStringList);
var
  P, ItemStart, E: Int64;
  T, NameChars, N, K: Integer;
  Name, Path, Value: string;
  Count: LongWord;
  Len, Size: QWord;
  Seen: TStringList;

  function Need(ABytes: Int64): Boolean;
  begin
    Result := (P + ABytes <= AEnd) and (P + ABytes <= Length(AData));
  end;

begin
  P := AStart;
  N := 0;
  Seen := TStringList.Create;
  try
    Seen.CaseSensitive := True;
    while (P + 2 <= AEnd) and ((ACount < 0) or (N < ACount)) do
    begin
      ItemStart := P;
      T := AData[P];
      NameChars := AData[P + 1];
      Inc(P, 2);
      if (T = 0) or not Need(NameChars * 2) then
        Exit;                       { padding, or broken: stop here }
      { The name without its ending 0. }
      if NameChars > 0 then
        Name := Utf16Text(AData, P, NameChars - 1)
      else
        Name := '';
      Inc(P, NameChars * 2);
      { The same name again in this level: '#2' ... }
      K := Seen.IndexOf(Name);
      if K < 0 then
        Seen.AddObject(Name, TObject(PtrInt(1)))
      else
      begin
        Seen.Objects[K] := TObject(PtrInt(Seen.Objects[K]) + 1);
        Name := Name + '#' + IntToStr(PtrInt(Seen.Objects[K]));
      end;
      if APrefix <> '' then
        Path := APrefix + '/' + Name
      else
        Path := Name;
      Value := '';
      case T of
        1:
          begin
            if not Need(1) then Exit;
            Value := IntToStr(AData[P]);
            Inc(P, 1);
          end;
        2:
          begin
            if not Need(4) then Exit;
            Value := IntToStr(PLongInt(@AData[P])^);
            Inc(P, 4);
          end;
        3:
          begin
            if not Need(4) then Exit;
            Value := IntToStr(PLongWord(@AData[P])^);
            Inc(P, 4);
          end;
        4:
          begin
            if not Need(8) then Exit;
            Value := IntToStr(PInt64(@AData[P])^);
            Inc(P, 8);
          end;
        5, 7:
          begin
            if not Need(8) then Exit;
            Value := IntToStr(PQWord(@AData[P])^);
            Inc(P, 8);
          end;
        6:
          begin
            if not Need(8) then Exit;
            Value := FloatToStr(PDouble(@AData[P])^, PointFormat);
            Inc(P, 8);
          end;
        8:
          begin
            E := P;
            while (E + 1 < AEnd) and ((AData[E] <> 0) or (AData[E + 1] <> 0)) do
              Inc(E, 2);
            if E + 1 >= AEnd then Exit;
            Value := Utf16Text(AData, P, (E - P) div 2);
            P := E + 2;
          end;
        9, 10:
          begin
            if not Need(8) then Exit;
            Size := PQWord(@AData[P])^;
            Inc(P, 8);
            if not Need(Size) then Exit;
            Value := '<bytes ' + IntToStr(Size) + '>';
            Inc(P, Size);
          end;
        11:
          begin
            if not Need(12) then Exit;
            Count := PLongWord(@AData[P])^;
            Len := PQWord(@AData[P + 4])^;
            Inc(P, 12);
            if (ItemStart + Int64(Len) > AEnd) or (Len < P - ItemStart) then
              Exit;
            ParseLV(AData, P, ItemStart + Int64(Len), Count, Path, AList);
            P := ItemStart + Int64(Len) + Int64(Count) * 8;
            Inc(N);
            Continue;               { a level is no value line }
          end;
      else
        Exit;                       { unknown type: what follows can't be read }
      end;
      AList.Add(Path + '=' + Value);
      Inc(N);
    end;
  finally
    Seen.Free;
  end;
end;

{ The value of the first line whose path ends in ASuffix ('/uiWidth'),
  or is it; '' if none. }
function FindValue(AList: TStringList; const ASuffix: string): string;
var
  I, L: Integer;
  Path: string;
begin
  Result := '';
  L := Length(ASuffix);
  for I := 0 to AList.Count - 1 do
  begin
    Path := AList.Names[I];
    if (Path = ASuffix) or ((Length(Path) > L) and (Copy(Path, Length(Path) - L + 1, L) = ASuffix)
      and (Path[Length(Path) - L] = '/')) then
      Exit(AList.ValueFromIndex[I]);
  end;
end;

function FindInt(AList: TStringList; const ASuffix: string; ADefault: Int64 = 0): Int64;
begin
  Result := StrToInt64Def(FindValue(AList, ASuffix), ADefault);
end;

function FindFloat(AList: TStringList; const ASuffix: string; ADefault: Double = 0): Double;
begin
  Result := StrToFloatDef(FindValue(AList, ASuffix), ADefault, PointFormat);
end;

{ ---- TNd2File ---- }

constructor TNd2File.Create;
begin
  inherited Create;
  FChunkNames := TStringList.Create;
  FChunkNames.CaseSensitive := True;
  FChunkNames.Sorted := True;
  FChunkNames.Duplicates := dupIgnore;
end;

destructor TNd2File.Destroy;
begin
  FChunkNames.Free;
  inherited Destroy;
end;

function TNd2File.GetChannel(AIndex: Integer): TNd2Channel;
begin
  Result := FChannels[AIndex];
end;

function TNd2File.GetFrame(AIndex: Integer): TNd2Frame;
begin
  Result := FFrames[AIndex];
end;

function TNd2File.GetLoopType(AIndex: Integer): Integer;
begin
  Result := FLoopTypes[AIndex];
end;

function TNd2File.GetLoopCount(AIndex: Integer): Integer;
begin
  Result := FLoopCounts[AIndex];
end;

function TNd2File.LoopCount: Integer;
begin
  Result := Length(FLoopTypes);
end;

function TNd2File.ChannelCount: Integer;
begin
  Result := Length(FChannels);
end;

function TNd2File.ChunkIndex(const AName: string): Integer;
var
  K: Integer;
begin
  K := FChunkNames.IndexOf(AName);
  if K < 0 then
    Result := -1
  else
    Result := PtrInt(FChunkNames.Objects[K]);
end;

{ A chunk's data (after its header), checked against the map. }
function TNd2File.ReadChunk(const AName: string; out AData: TBytes; AMaxSize: Int64): Boolean;
var
  S: TFileStream;
  K: Integer;
  Magic, NameLen: LongWord;
  Size: QWord;
begin
  Result := False;
  AData := nil;
  K := ChunkIndex(AName);
  if K < 0 then
    Exit;
  try
    S := TFileStream.Create(FFileName, fmOpenRead or fmShareDenyNone);
    try
      S.Position := FChunkOffsets[K];
      Magic := 0;
      NameLen := 0;
      Size := 0;
      S.ReadBuffer(Magic, 4);
      S.ReadBuffer(NameLen, 4);
      S.ReadBuffer(Size, 8);
      if (Magic <> ChunkMagic) or (NameLen > 4096) or (Int64(Size) > AMaxSize)
        or (FChunkOffsets[K] + 16 + NameLen + Int64(Size) > S.Size) then
        Exit;
      S.Seek(NameLen, soCurrent);
      SetLength(AData, Size);
      if Size > 0 then
        S.ReadBuffer(AData[0], Size);
      Result := True;
    finally
      S.Free;
    end;
  except
    AData := nil;
    Result := False;
  end;
end;

function TNd2File.ReadChunkMap(AStream: TStream): Boolean;
var
  Tail: array[0..39] of Byte;
  Sig, Name: string;
  MapOffset: QWord;
  Magic, NameLen: LongWord;
  Size: QWord;
  Map: TBytes;
  P, E: Integer;
  Off, Len: QWord;
begin
  Result := False;
  if AStream.Size < 112 + 40 then
    Exit;
  AStream.Position := AStream.Size - 40;
  AStream.ReadBuffer(Tail, 40);
  SetString(Sig, PAnsiChar(@Tail[0]), 32);
  if Sig <> MapSignature then
  begin
    FErrorText := 'no chunk map at the end (cut off?)';
    Exit;
  end;
  MapOffset := PQWord(@Tail[32])^;
  if Int64(MapOffset) + 16 > AStream.Size then
  begin
    FErrorText := 'the chunk map is outside the file';
    Exit;
  end;
  AStream.Position := MapOffset;
  Magic := 0;
  NameLen := 0;
  Size := 0;
  AStream.ReadBuffer(Magic, 4);
  AStream.ReadBuffer(NameLen, 4);
  AStream.ReadBuffer(Size, 8);
  if (Magic <> ChunkMagic) or (NameLen > 65536) or (Size > 64 * 1024 * 1024)
    or (Int64(MapOffset) + 16 + NameLen + Int64(Size) > AStream.Size) then
  begin
    FErrorText := 'the chunk map is damaged';
    Exit;
  end;
  AStream.Seek(NameLen, soCurrent);
  SetLength(Map, Size);
  if Size > 0 then
    AStream.ReadBuffer(Map[0], Size);
  P := 0;
  while P < Length(Map) do
  begin
    E := P;
    while (E < Length(Map)) and (Map[E] <> Ord('!')) do
      Inc(E);
    if E >= Length(Map) then
      Break;
    SetString(Name, PAnsiChar(@Map[P]), E - P + 1);
    P := E + 1;
    if Name = MapSignature then
      Break;
    if P + 16 > Length(Map) then
      Break;
    Off := PQWord(@Map[P])^;
    Len := PQWord(@Map[P + 8])^;
    Inc(P, 16);
    if Int64(Off) >= AStream.Size then
      Continue;
    SetLength(FChunkOffsets, Length(FChunkOffsets) + 1);
    SetLength(FChunkSizes, Length(FChunkSizes) + 1);
    FChunkOffsets[High(FChunkOffsets)] := Off;
    FChunkSizes[High(FChunkSizes)] := Len;
    FChunkNames.AddObject(Name, TObject(PtrInt(High(FChunkOffsets))));
  end;
  Result := FChunkNames.Count > 0;
  if not Result then
    FErrorText := 'the chunk map is empty';
end;

{ 00BBGGRR -> the channel's colour; white (or nothing) stays white. }
procedure ColorOf(AValue: Int64; var AChannel: TNd2Channel);
begin
  AChannel.Red := AValue and $FF;
  AChannel.Green := (AValue shr 8) and $FF;
  AChannel.Blue := (AValue shr 16) and $FF;
  if (AChannel.Red = 0) and (AChannel.Green = 0) and (AChannel.Blue = 0) then
  begin
    AChannel.Red := 255;
    AChannel.Green := 255;
    AChannel.Blue := 255;
  end;
end;

procedure TNd2File.ReadMetadata;
var
  Data: TBytes;
  L: TStringList;
  I, K, N: Integer;
  Prefix, Key, Xml, V: string;
  Ch: TNd2Channel;
  Start: Double;

  { 'CameraUserName" value="Andor Zyla"' in AppInfo-style XML. }
  function XmlValue(const AText, AName: string): string;
  var
    P, Q: Integer;
  begin
    Result := '';
    P := Pos('<' + AName + ' ', AText);
    if P = 0 then
      Exit;
    P := PosEx('value="', AText, P);
    if P = 0 then
      Exit;
    Inc(P, 7);
    Q := PosEx('"', AText, P);
    if Q > P then
      Result := Copy(AText, P, Q - P);
  end;

begin
  L := TStringList.Create;
  try
    { The attributes: size and samples. }
    if ReadChunk('ImageAttributesLV!', Data) then
    begin
      ParseLV(Data, 0, Length(Data), -1, '', L);
      FWidth := FindInt(L, 'uiWidth');
      FHeight := FindInt(L, 'uiHeight');
      FComponents := FindInt(L, 'uiComp', 1);
      FBitsInMemory := FindInt(L, 'uiBpcInMemory', 16);
      FBitsSignificant := FindInt(L, 'uiBpcSignificant', FBitsInMemory);
      FRowBytes := FindInt(L, 'uiWidthBytes');
      FFrameCount := FindInt(L, 'uiSequenceCount');
      FCompression := FindInt(L, 'eCompression', 2);
      FPixelType := FindInt(L, 'ePixelType', 1);
    end;
    { The calibration. }
    L.Clear;
    if ReadChunk('ImageCalibrationLV|0!', Data) then
    begin
      ParseLV(Data, 0, Length(Data), -1, '', L);
      if FindInt(L, 'bValid', 1) <> 0 then
        FPixelSize := FindFloat(L, 'dCalibration');
      FObjective := FindValue(L, 'sObjective');
    end;
    { The experiment: its loops, outermost first. }
    L.Clear;
    if ReadChunk('ImageMetadataLV!', Data) then
    begin
      ParseLV(Data, 0, Length(Data), -1, '', L);
      Prefix := 'SLxExperiment';
      for N := 0 to 7 do
      begin
        if FindValue(L, Prefix + '/eType') = '' then
          Break;
        { Only this level's own lines: the exact path. }
        K := L.IndexOfName(Prefix + '/eType');
        if K < 0 then
          Break;
        SetLength(FLoopTypes, Length(FLoopTypes) + 1);
        SetLength(FLoopCounts, Length(FLoopCounts) + 1);
        FLoopTypes[High(FLoopTypes)] := StrToIntDef(L.ValueFromIndex[K], 0);
        K := L.IndexOfName(Prefix + '/uLoopPars/uiCount');
        if K >= 0 then
          FLoopCounts[High(FLoopCounts)] := StrToIntDef(L.ValueFromIndex[K], 0)
        else
          FLoopCounts[High(FLoopCounts)] := 0;
        { A z loop's step. }
        if FLoopTypes[High(FLoopTypes)] in [LoopZ, LoopZAccurate] then
        begin
          K := L.IndexOfName(Prefix + '/uLoopPars/dZStep');
          if K >= 0 then
            FZStep := Abs(StrToFloatDef(L.ValueFromIndex[K], 0, PointFormat));
        end;
        K := L.IndexOfName(Prefix + '/uiNextLevelCount');
        if (K < 0) or (StrToIntDef(L.ValueFromIndex[K], 0) < 1) then
          Break;
        Prefix := Prefix + '/ppNextLevelEx/i0000000000';
      end;
    end;
    { The first frame's picture: channels, camera, objective, start. }
    L.Clear;
    if ReadChunk('ImageMetadataSeqLV|0!', Data) then
    begin
      ParseLV(Data, 0, Length(Data), -1, '', L);
      I := 0;
      while True do
      begin
        Key := 'SLxPictureMetadata/sPicturePlanes/sPlaneNew/a' + IntToStr(I);
        K := L.IndexOfName(Key + '/sDescription');
        if K < 0 then
          Break;
        Ch := Default(TNd2Channel);
        Ch.Name := L.ValueFromIndex[K];
        K := L.IndexOfName(Key + '/uiColor');
        if K >= 0 then
          ColorOf(StrToInt64Def(L.ValueFromIndex[K], $FFFFFF), Ch)
        else
          ColorOf($FFFFFF, Ch);
        { The first filter's excitation and emission points. }
        for N := 0 to L.Count - 1 do
        begin
          V := L.Names[N];
          if (Pos(Key + '/pFilterPath/', V) = 1) then
          begin
            if (Ch.Excitation = 0) and (Pos('m_ExcitationSpectrum/pPoint/Point0/dWavelength', V) > 0) then
              Ch.Excitation := StrToFloatDef(L.ValueFromIndex[N], 0, PointFormat)
            else if (Ch.Emission = 0) and (Pos('m_EmissionSpectrum/pPoint/Point0/dWavelength', V) > 0) then
              Ch.Emission := StrToFloatDef(L.ValueFromIndex[N], 0, PointFormat);
          end;
        end;
        SetLength(FChannels, Length(FChannels) + 1);
        FChannels[High(FChannels)] := Ch;
        Inc(I);
      end;
      FCamera := FindValue(L, 'CameraUserName');
      FExposureMs := FindFloat(L, 'PropertiesQuality/Exposure');
      if FindValue(L, 'wsObjectiveName') <> '' then
        FObjective := FindValue(L, 'wsObjectiveName');
      FObjectiveNA := FindFloat(L, 'pObjectiveSetting/dObjectiveNA');
      if FObjectiveNA = 0 then
        FObjectiveNA := FindFloat(L, 'dObjectiveNA');
      FObjectiveMag := FindFloat(L, 'pObjectiveSetting/dObjectiveMag');
      FImmersionIndex := FindFloat(L, 'pObjectiveSetting/dRefractIndex');
      FMicroscope := FindValue(L, 'm_sMicroscopePhysFullName');
      FLightSource := FindValue(L, 'm_sMultiLaserPhysFullName0');
      if FLightSource = '' then
        FLightSource := FindValue(L, 'm_sShutterPhysFullName0');
      if FLightSource = '' then
        FLightSource := FindValue(L, 'ExcitationSourceName');
      Start := FindFloat(L, 'SLxPictureMetadata/dTimeAbsolute');
      if Start > JdnOfDateZero then
        { NIS-Elements writes the local time (as its own display shows). }
        FAcquired := Start - JdnOfDateZero;
    end;
    { The software. }
    if ReadChunk('CustomDataVar|AppInfo_V1_0!', Data, 1024 * 1024) then
    begin
      SetString(Xml, PAnsiChar(@Data[0]), Length(Data));
      FSoftware := Trim(XmlValue(Xml, 'm_SWNameString') + ' ' + XmlValue(Xml, 'm_VersionString'));
    end;
  finally
    L.Free;
  end;
  if FComponents < 1 then
    FComponents := 1;
  { No plane descriptions: grey channels, numbered. }
  if Length(FChannels) <> FComponents then
  begin
    SetLength(FChannels, FComponents);
    for I := 0 to FComponents - 1 do
      if FChannels[I].Name = '' then
      begin
        FChannels[I].Name := 'Channel ' + IntToStr(I + 1);
        ColorOf($FFFFFF, FChannels[I]);
      end;
  end;
end;

procedure TNd2File.ReadFramePositions;
const
  Names: array[0..2] of string = ('CustomData|X!', 'CustomData|Y!', 'CustomData|Z!');
var
  Data: TBytes;
  I, Axis: Integer;
  Have: array[0..2] of Boolean;
  Times: TBytes;
begin
  SetLength(FFrames, FFrameCount);
  for I := 0 to FFrameCount - 1 do
  begin
    FFrames[I] := Default(TNd2Frame);
    FFrames[I].TimeMs := -1;
  end;
  for Axis := 0 to 2 do
  begin
    Have[Axis] := ReadChunk(Names[Axis], Data, 64 * 1024 * 1024)
      and (Length(Data) >= FFrameCount * 8);
    if Have[Axis] then
      for I := 0 to FFrameCount - 1 do
        case Axis of
          0: FFrames[I].X := PDouble(@Data[I * 8])^;
          1: FFrames[I].Y := PDouble(@Data[I * 8])^;
          2: FFrames[I].Z := PDouble(@Data[I * 8])^;
        end;
  end;
  for I := 0 to FFrameCount - 1 do
    FFrames[I].HasPosition := Have[0] and Have[1];
  { The times: NIS-Elements' cache of them (each frame's own double is
    read with its pixels). }
  if ReadChunk('CustomData|AcqTimesCache!', Times, 64 * 1024 * 1024)
    and (Length(Times) >= FFrameCount * 8) then
    for I := 0 to FFrameCount - 1 do
      FFrames[I].TimeMs := PDouble(@Times[I * 8])^;
end;

{ A single z or time loop is one stack; anything else (custom, XY
  positions, nested loops) is a set of separate pictures. }
procedure TNd2File.DecideArrangement;
var
  I: Integer;
  Zs: array of Double;
begin
  FArrangement := naPictures;
  if (FFrameCount < 2) or (Length(FLoopTypes) <> 1) then
    Exit;
  case FLoopTypes[0] of
    LoopZ, LoopZAccurate: FArrangement := naDepth;
    LoopTime, LoopTimeNE: FArrangement := naTime;
  end;
  { A z stack without its step: from the stage. }
  if (FArrangement = naDepth) and (FZStep = 0) and (FFrameCount > 1) and FFrames[0].HasPosition then
  begin
    SetLength(Zs, FFrameCount);
    for I := 0 to FFrameCount - 1 do
      Zs[I] := FFrames[I].Z;
    FZStep := Abs(Zs[FFrameCount - 1] - Zs[0]) / (FFrameCount - 1);
  end;
end;

procedure TNd2File.MakeLines;

  procedure Add(const AText: string);
  begin
    SetLength(FLines, Length(FLines) + 1);
    FLines[High(FLines)] := AText;
  end;

var
  S: string;
  I: Integer;
begin
  FLines := nil;
  if FMicroscope <> '' then
  begin
    S := 'Microscope: ' + FMicroscope;
    if FSoftware <> '' then
      S := S + ', ' + FSoftware;
    Add(S);
  end
  else if FSoftware <> '' then
    Add('Software: ' + FSoftware);
  if FObjective <> '' then
  begin
    S := 'Objective: ' + FObjective;
    if FObjectiveNA > 0 then
      S := S + ', NA ' + FloatText(FObjectiveNA, 2);
    if FImmersionIndex > 1.01 then
      S := S + ', n ' + FloatText(FImmersionIndex, 3);
    Add(S);
  end;
  if FPixelSize > 0 then
    Add('Pixel size: ' + FloatText(FPixelSize, 4) + ' µm');
  if FCamera <> '' then
  begin
    S := 'Camera: ' + FCamera + ', ' + IntToStr(FBitsSignificant) + ' bit';
    if FExposureMs > 0 then
      S := S + ', ' + FloatText(FExposureMs, 1) + ' ms';
    Add(S);
  end;
  if FLightSource <> '' then
    Add('Light: ' + FLightSource);
  for I := 0 to High(FChannels) do
  begin
    S := 'Channel: ' + FChannels[I].Name;
    if (FChannels[I].Excitation > 0) and (FChannels[I].Emission > 0) then
      S := S + ' (ex ' + FloatText(FChannels[I].Excitation, 0) + ' / em '
        + FloatText(FChannels[I].Emission, 0) + ' nm)';
    if (FArrangement = naPictures) and (FFrameCount > 1) then
      S := S + ', as set for the first frame';
    Add(S);
  end;
  if Length(FLoopTypes) > 0 then
  begin
    S := 'Experiment: ';
    for I := 0 to High(FLoopTypes) do
    begin
      if I > 0 then
        S := S + ' › ';
      S := S + Nd2LoopName(FLoopTypes[I]) + ' ' + IntToStr(FLoopCounts[I]);
    end;
    Add(S);
  end;
  if FAcquired > 0 then
    Add('Started: ' + FormatDateTime('yyyy-mm-dd hh:nn:ss', FAcquired));
end;

function TNd2File.Open(const AFileName: string): Boolean;
var
  S: TFileStream;
  Head: array[0..111] of Byte;
  Sig, Ver: string;
begin
  Result := False;
  FFileName := AFileName;
  FErrorText := '';
  FChunkNames.Clear;
  FChunkOffsets := nil;
  FChunkSizes := nil;
  FChannels := nil;
  FFrames := nil;
  FLoopTypes := nil;
  FLoopCounts := nil;
  FLines := nil;
  FWidth := 0;
  FHeight := 0;
  FFrameCount := 0;
  FPixelSize := 0;
  FZStep := 0;
  FAcquired := 0;
  try
    S := TFileStream.Create(AFileName, fmOpenRead or fmShareDenyNone);
    try
      if S.Read(Head, SizeOf(Head)) <> SizeOf(Head) then
      begin
        FErrorText := 'too short for an .nd2';
        Exit;
      end;
      { NIS-Elements 3 wrote JPEG 2000 boxes. }
      if (Head[4] = Ord('j')) and (Head[5] = Ord('P')) then
      begin
        FErrorText := 'an older (JPEG 2000) .nd2: not supported yet';
        Exit;
      end;
      SetString(Sig, PAnsiChar(@Head[16]), 32);
      if (PLongWord(@Head[0])^ <> ChunkMagic) or (Sig <> FileSignature) then
      begin
        FErrorText := 'not an .nd2 file';
        Exit;
      end;
      SetString(Ver, PAnsiChar(@Head[48]), 6);
      if Copy(Ver, 1, 4) <> 'Ver3' then
      begin
        FErrorText := 'an .nd2 of version ' + Trim(Ver) + ': not supported yet';
        Exit;
      end;
      if not ReadChunkMap(S) then
        Exit;
    finally
      S.Free;
    end;
  except
    on E: Exception do
    begin
      FErrorText := E.Message;
      Exit;
    end;
  end;
  ReadMetadata;
  if (FWidth <= 0) or (FHeight <= 0) then
  begin
    FErrorText := 'no image size in the file';
    Exit;
  end;
  if FRowBytes <= 0 then
    FRowBytes := FWidth * FComponents * ((FBitsInMemory + 7) div 8);
  if (FBitsInMemory <> 8) and (FBitsInMemory <> 16) then
  begin
    FErrorText := IntToStr(FBitsInMemory) + '-bit samples: not supported yet';
    Exit;
  end;
  if FCompression = 1 then
  begin
    FErrorText := 'lossy (JPEG) compressed frames: not supported yet';
    Exit;
  end;
  { The frames actually there (a capture stopped early writes fewer). }
  while (FFrameCount > 0) and (ChunkIndex('ImageDataSeq|' + IntToStr(FFrameCount - 1) + '!') < 0) do
    Dec(FFrameCount);
  if FFrameCount = 0 then
  begin
    FErrorText := 'no frames in the file';
    Exit;
  end;
  ReadFramePositions;
  DecideArrangement;
  MakeLines;
  Result := True;
end;

{ One frame's pixels (unpacked), and its time. }
function TNd2File.ReadFrameData(AFrame: Integer; out APixels: TBytes; out ATimeMs: Double): Boolean;
var
  Data: TBytes;
  Need: Int64;
  Input: TBytesStream;
  Unzip: TDecompressionStream;
begin
  Result := False;
  APixels := nil;
  ATimeMs := -1;
  if (AFrame < 0) or (AFrame >= FFrameCount) then
  begin
    FErrorText := 'no frame ' + IntToStr(AFrame + 1);
    Exit;
  end;
  Need := Int64(FRowBytes) * FHeight;
  if not ReadChunk('ImageDataSeq|' + IntToStr(AFrame) + '!', Data, Need + 1024 * 1024 + 8)
    or (Length(Data) < 8) then
  begin
    FErrorText := 'frame ' + IntToStr(AFrame + 1) + ' can''t be read';
    Exit;
  end;
  ATimeMs := PDouble(@Data[0])^;
  if FCompression = 0 then
  begin
    { zlib after the time. }
    SetLength(APixels, Need);
    try
      Input := TBytesStream.Create(Copy(Data, 8, Length(Data) - 8));
      try
        Unzip := TDecompressionStream.Create(Input);
        try
          Unzip.ReadBuffer(APixels[0], Need);
        finally
          Unzip.Free;
        end;
      finally
        Input.Free;
      end;
    except
      FErrorText := 'frame ' + IntToStr(AFrame + 1) + ': damaged (zlib)';
      APixels := nil;
      Exit;
    end;
  end
  else
  begin
    if Length(Data) - 8 < Need then
    begin
      FErrorText := 'frame ' + IntToStr(AFrame + 1) + ' is cut off';
      Exit;
    end;
    APixels := Copy(Data, 8, Need);
  end;
  Result := True;
end;

function TNd2File.ReadChannelPlane(AFrame, AChannel: Integer; out APlane: TWordArrayNd2): Boolean;
var
  Pixels: TBytes;
  TimeMs: Double;
  X, Y, Step, I: Integer;
  Row: PByte;
begin
  Result := False;
  APlane := nil;
  if (AChannel < 0) or (AChannel >= FComponents) then
    Exit;
  if not ReadFrameData(AFrame, Pixels, TimeMs) then
    Exit;
  SetLength(APlane, FWidth * FHeight);
  I := 0;
  if FBitsInMemory = 16 then
  begin
    Step := FComponents * 2;
    for Y := 0 to FHeight - 1 do
    begin
      Row := @Pixels[Int64(Y) * FRowBytes + AChannel * 2];
      for X := 0 to FWidth - 1 do
      begin
        APlane[I] := PWord(Row)^;   { little-endian, as the file }
        Inc(Row, Step);
        Inc(I);
      end;
    end;
  end
  else
  begin
    Step := FComponents;
    for Y := 0 to FHeight - 1 do
    begin
      Row := @Pixels[Int64(Y) * FRowBytes + AChannel];
      for X := 0 to FWidth - 1 do
      begin
        APlane[I] := Row^;
        Inc(Row, Step);
        Inc(I);
      end;
    end;
  end;
  Result := True;
end;

{ The values at 0.1 % and 99.9 % of a plane (its display range). }
procedure StretchRange(const APlane: TWordArrayNd2; out ALow, AHigh: Integer);
var
  Hist: array of LongWord;
  I, Count, Cut: Integer;
  Sum: Int64;
begin
  SetLength(Hist, 65536);
  for I := 0 to High(APlane) do
    Inc(Hist[APlane[I]]);
  Count := Length(APlane);
  Cut := Count div 1000;
  ALow := 0;
  Sum := 0;
  for I := 0 to 65535 do
  begin
    Inc(Sum, Hist[I]);
    if Sum > Cut then
    begin
      ALow := I;
      Break;
    end;
  end;
  AHigh := 65535;
  Sum := 0;
  for I := 65535 downto 0 do
  begin
    Inc(Sum, Hist[I]);
    if Sum > Cut then
    begin
      AHigh := I;
      Break;
    end;
  end;
  if AHigh <= ALow then
    AHigh := ALow + 1;
end;

function TNd2File.RenderPlanes(const AFrames: array of Integer; out AWidth, AHeight: Integer;
  out ARGBA: TBytes; ACancel: TNd2Cancel): Boolean;
var
  Sums: array of LongWord;
  Best, Plane: TWordArrayNd2;
  Ch, F, I, Count, Lo, Hi: Integer;
  V: LongInt;
  R, G, B: Byte;
begin
  Result := False;
  AWidth := 0;
  AHeight := 0;
  ARGBA := nil;
  if Length(AFrames) = 0 then
    Exit;
  if Int64(FWidth) * FHeight > High(Integer) div 4 then
  begin
    FErrorText := 'too large to show at once';
    Exit;
  end;
  Count := FWidth * FHeight;
  SetLength(Sums, Count * 3);
  for Ch := 0 to FComponents - 1 do
  begin
    Best := nil;
    for F := 0 to High(AFrames) do
    begin
      if Assigned(ACancel) and ACancel() then
        Exit;
      if not ReadChannelPlane(AFrames[F], Ch, Plane) then
        Exit;
      if Best = nil then
        Best := Plane
      else
        for I := 0 to Count - 1 do
          if Plane[I] > Best[I] then
            Best[I] := Plane[I];
    end;
    { One channel: grey (the file's colour is the first frame's only). }
    if FComponents = 1 then
    begin
      R := 255;
      G := 255;
      B := 255;
    end
    else
    begin
      R := FChannels[Ch].Red;
      G := FChannels[Ch].Green;
      B := FChannels[Ch].Blue;
    end;
    StretchRange(Best, Lo, Hi);
    for I := 0 to Count - 1 do
    begin
      V := ClampByte(((LongInt(Best[I]) - Lo) * 255) div (Hi - Lo));
      Inc(Sums[I * 3], V * R div 255);
      Inc(Sums[I * 3 + 1], V * G div 255);
      Inc(Sums[I * 3 + 2], V * B div 255);
    end;
  end;
  SetLength(ARGBA, Count * 4);
  for I := 0 to Count - 1 do
  begin
    ARGBA[I * 4] := ClampByte(Sums[I * 3]);
    ARGBA[I * 4 + 1] := ClampByte(Sums[I * 3 + 1]);
    ARGBA[I * 4 + 2] := ClampByte(Sums[I * 3 + 2]);
    ARGBA[I * 4 + 3] := 255;
  end;
  AWidth := FWidth;
  AHeight := FHeight;
  Result := True;
end;

function TNd2File.RenderFrameRGBA(AFrame: Integer; out AWidth, AHeight: Integer;
  out ARGBA: TBytes; ACancel: TNd2Cancel): Boolean;
begin
  Result := RenderPlanes([AFrame], AWidth, AHeight, ARGBA, ACancel);
end;

function TNd2File.RenderProjectionRGBA(out AWidth, AHeight: Integer;
  out ARGBA: TBytes; ACancel: TNd2Cancel): Boolean;
var
  All: array of Integer;
  I: Integer;
begin
  SetLength(All, FFrameCount);
  for I := 0 to FFrameCount - 1 do
    All[I] := I;
  Result := RenderPlanes(All, AWidth, AHeight, ARGBA, ACancel);
end;

function TNd2File.FrameLine(AFrame: Integer): string;
var
  F: TNd2Frame;
begin
  Result := '';
  if (AFrame < 0) or (AFrame >= FFrameCount) then
    Exit;
  F := FFrames[AFrame];
  Result := 'Frame ' + IntToStr(AFrame + 1) + ' of ' + IntToStr(FFrameCount);
  if F.TimeMs >= 0 then
    Result := Result + ': +' + FloatText(F.TimeMs / 1000, 1) + ' s';
  if F.HasPosition then
    Result := Result + ', stage X ' + FloatText(F.X, 1) + ' Y ' + FloatText(F.Y, 1)
      + ' Z ' + FloatText(F.Z, 2) + ' µm';
end;

function TNd2File.Summary: string;
var
  Span: Double;
begin
  case FArrangement of
    naDepth:
      begin
        Result := 'z ' + IntToStr(FFrameCount);
        if FZStep > 0 then
          Result := Result + ' × ' + FloatText(FZStep, 2) + ' µm';
      end;
    naTime:
      begin
        Result := 't ' + IntToStr(FFrameCount);
        if (FFrameCount > 1) and (FFrames[FFrameCount - 1].TimeMs > 0) then
        begin
          Span := FFrames[FFrameCount - 1].TimeMs / 1000 / (FFrameCount - 1);
          Result := Result + ' × ' + FloatText(Span, 1) + ' s';
        end;
      end;
  else
    if FFrameCount = 1 then
      Result := '1 picture'
    else
      Result := IntToStr(FFrameCount) + ' pictures';
  end;
end;

end.
