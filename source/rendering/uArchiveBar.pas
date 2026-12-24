unit uArchiveBar;

{
  Unit: uArchiveBar

  Purpose
  -------
  The button bar of Archive mode (Dec 23 2026, user request): a series of
  images is picked "silently" while browsing and then moved or copied,
  all at once, into a new numbered folder (Double Commander makes it).
  The bar sits at the top of the left edge, where the filter panel starts
  (under the mode line, which stays readable); the filter panel moves
  down below it. Header "Archiving" (with the count), then four buttons:

    [Move] / [Copy]     what [Off] does with the files (default Move)
    [On]  / [Off]       On: the image shown and every image viewed after
                        it are noted; Off: the list is closed and archived
    [Pause] / [Paused]  Pause: the images noted stay, the next ones are
                        not noted; Paused (amber): noting goes on, from
                        the image shown
    [Cancel]            the list is dropped (Archive mode stays on)

  A layer of uExtensions (TOverlayLayer): drawn over the image by both
  renderers, its clicks taken before the mouse language.

  Owns
  ----
  The picture (redrawn when something changes), the state shown, the
  button under the mouse.

  Knows
  -----
  Nothing of the files: TMView keeps the list and acts (OnButton).

  Threads
  -------
  UI thread.

  Uses (MView units)
  ------------------
  interface:      uExtensions, uCommands
  implementation: uTypes
  Libraries:      Classes, SysUtils, Math, Types, BGRABitmap, BGRABitmapTypes

  Used by
  -------
  uMView (creates it, registers it as a layer, sets its state and size)
}

{$mode ObjFPC}{$H+}

interface

uses
  Classes,
  SysUtils,
  Math,
  Types,
  BGRABitmap,
  BGRABitmapTypes,
  uCommands,
  uExtensions;

type
  TArchiveButton = (abNone, abMoveCopy, abOnOff, abPause, abCancel);
  TArchiveButtonEvent = procedure(AButton: TArchiveButton) of object;

  TArchiveBar = class(TOverlayLayer)
  private
    FVisible: Boolean;
    FCopy: Boolean;              { Copy instead of Move }
    FSelecting: Boolean;         { On: images are being noted }
    FPaused: Boolean;
    FCount: Integer;             { images noted }
    FViewW, FViewH: Integer;
    FScale: Double;
    FLeft, FTop, FWidth, FHeight, FHeaderH: Integer;
    FHover: TArchiveButton;
    FBitmap: TBGRABitmap;
    FDirty: Boolean;
    FVersion: Cardinal;
    FOnButton: TArchiveButtonEvent;
    procedure Changed;
    procedure Redraw;
    function ButtonRect(AButton: TArchiveButton): TRect;
    function Enabled(AButton: TArchiveButton): Boolean;
  public
    constructor Create;
    destructor Destroy; override;
    { The view's size and DPI scale (as the filter panel's). }
    procedure SetViewSize(AWidth, AHeight: Integer; AScale: Double);
    procedure SetState(AVisible, ACopy, ASelecting, APaused: Boolean; ACount: Integer);
    property Visible: Boolean read FVisible;
    { What the filter panel leaves free above itself (0 = hidden). }
    function ReservedHeight: Integer;
    function Contains(AX, AY: Integer): Boolean;
    function HitTest(AX, AY: Integer): TArchiveButton;
    function Caption(AButton: TArchiveButton): string;
    property OnButton: TArchiveButtonEvent read FOnButton write FOnButton;
    { TOverlayLayer }
    function Picture(AView: TObject; AWidth, AHeight: Integer; out ALeft, ATop: Integer): TBGRABitmap; override;
    function Version: Cardinal; override;
    function HandleMouse(AView: TObject; AKind: TOverlayMouseKind; AButton: TOverlayButton;
      AX, AY, AWheel: Integer): Boolean; override;
    function TutorText(AView: TObject; AX, AY: Integer): string; override;
  end;

{ The one bar (made and registered at the start). }
function ArchiveBar: TArchiveBar;

implementation

uses
  uTypes;

var
  TheBar: TArchiveBar = nil;

function ArchiveBar: TArchiveBar;
begin
  Result := TheBar;
end;

function ScaleI(AValue: Integer; AScale: Double): Integer;
begin
  Result := Max(1, Round(AValue * AScale));
end;

constructor TArchiveBar.Create;
begin
  inherited Create;
  FScale := 1;
  FHover := abNone;
  FDirty := True;
end;

destructor TArchiveBar.Destroy;
begin
  FBitmap.Free;
  inherited Destroy;
end;

procedure TArchiveBar.Changed;
begin
  FDirty := True;
  Inc(FVersion);
end;

procedure TArchiveBar.SetViewSize(AWidth, AHeight: Integer; AScale: Double);
begin
  if AScale <= 0 then
    AScale := 1;
  if (AWidth = FViewW) and (AHeight = FViewH) and (AScale = FScale) then
    Exit;
  FViewW := Max(0, AWidth);
  FViewH := Max(0, AHeight);
  FScale := AScale;
  { As the filter panel: under the mode line at the top, its width. }
  FLeft := 0;
  FTop := Min(ScaleI(28, FScale), FViewH div 4);
  FWidth := Min(ScaleI(230, FScale), Max(ScaleI(120, FScale), FViewW div 2));
  FHeaderH := ScaleI(24, FScale);
  FHeight := FHeaderH + ScaleI(36, FScale);
  Changed;
end;

procedure TArchiveBar.SetState(AVisible, ACopy, ASelecting, APaused: Boolean; ACount: Integer);
begin
  if (AVisible = FVisible) and (ACopy = FCopy) and (ASelecting = FSelecting)
    and (APaused = FPaused) and (ACount = FCount) then
    Exit;
  FVisible := AVisible;
  FCopy := ACopy;
  FSelecting := ASelecting;
  FPaused := APaused;
  FCount := ACount;
  if not FVisible then
    FHover := abNone;
  Changed;
end;

function TArchiveBar.ReservedHeight: Integer;
begin
  if FVisible then
    Result := FHeight + ScaleI(4, FScale)
  else
    Result := 0;
end;

function TArchiveBar.Contains(AX, AY: Integer): Boolean;
begin
  Result := FVisible and (AX >= FLeft) and (AX < FLeft + FWidth)
    and (AY >= FTop) and (AY < FTop + FHeight);
end;

{ The four buttons side by side under the header (view coordinates). }
function TArchiveBar.ButtonRect(AButton: TArchiveButton): TRect;
var
  Pad, Gap, W, I: Integer;
begin
  Result := Rect(0, 0, 0, 0);
  if AButton = abNone then
    Exit;
  Pad := ScaleI(6, FScale);
  Gap := ScaleI(4, FScale);
  W := (FWidth - 2 * Pad - 3 * Gap) div 4;
  I := Ord(AButton) - Ord(abMoveCopy);
  Result.Left := FLeft + Pad + I * (W + Gap);
  Result.Right := Result.Left + W;
  Result.Top := FTop + FHeaderH;
  Result.Bottom := FTop + FHeight - ScaleI(6, FScale);
end;

function TArchiveBar.Enabled(AButton: TArchiveButton): Boolean;
begin
  case AButton of
    abPause: Result := FSelecting;
    abCancel: Result := FSelecting or (FCount > 0);
  else
    Result := AButton <> abNone;
  end;
end;

function TArchiveBar.HitTest(AX, AY: Integer): TArchiveButton;
var
  B: TArchiveButton;
begin
  Result := abNone;
  if not Contains(AX, AY) then
    Exit;
  for B := abMoveCopy to abCancel do
    if PtInRect(ButtonRect(B), Point(AX, AY)) then
      Exit(B);
end;

function TArchiveBar.Caption(AButton: TArchiveButton): string;
begin
  case AButton of
    abMoveCopy:
      if FCopy then
        Result := 'Copy'
      else
        Result := 'Move';
    abOnOff:
      if FSelecting then
        Result := 'Off'
      else
        Result := 'On';
    abPause:
      if FPaused then
        Result := 'Paused'
      else
        Result := 'Pause';
    abCancel: Result := 'Cancel';
  else
    Result := '';
  end;
end;

procedure TArchiveBar.Redraw;
var
  Text, Dim, Lit, Rec, Amber, Fill, Col: TBGRAPixel;
  B: TArchiveButton;
  R: TRect;
  S, State: string;
  Sz: TSize;
  Pad: Integer;
begin
  FDirty := False;
  if (FWidth <= 0) or (FHeight <= 0) then
    Exit;
  if FBitmap = nil then
    FBitmap := TBGRABitmap.Create(FWidth, FHeight)
  else
    FBitmap.SetSize(FWidth, FHeight);
  FBitmap.FontQuality := fqSystem;
  FBitmap.Fill(BGRA(12, 12, 16, PanelAlpha(205)));
  FBitmap.Rectangle(0, 0, FWidth, FHeight, BGRA(255, 255, 255, 60), dmDrawWithTransparency);
  Text := BGRA(235, 235, 235, 255);
  Dim := BGRA(160, 160, 160, 255);
  Lit := BGRA(255, 190, 60, 255);
  Rec := BGRA(235, 70, 60, 255);
  Amber := BGRA(230, 150, 30, 255);
  Pad := ScaleI(8, FScale);

  { Header: "Archiving", the state and the count. }
  FBitmap.FontHeight := ScaleI(14, FScale);
  Sz := FBitmap.TextSize('Archiving');
  FBitmap.TextOut(Pad, (FHeaderH - Sz.cy) div 2, 'Archiving', Dim);
  if FSelecting and not FPaused then
  begin
    { A red dot: images are being noted. }
    FBitmap.FillEllipseAntialias(Pad + Sz.cx + ScaleI(10, FScale), FHeaderH / 2,
      ScaleI(4, FScale), ScaleI(4, FScale), Rec);
    State := '';
  end
  else if FSelecting then
    State := 'paused'
  else
    State := '';
  if FCount = 1 then
    S := '1 image'
  else
    S := IntToStr(FCount) + ' images';
  if State <> '' then
    S := State + '  ' + S;
  FBitmap.FontHeight := ScaleI(12, FScale);
  Sz := FBitmap.TextSize(S);
  if FSelecting and FPaused then
    Col := Amber
  else if FCount > 0 then
    Col := Lit
  else
    Col := Dim;
  FBitmap.TextOut(FWidth - Pad - Sz.cx, (FHeaderH - Sz.cy) div 2, S, Col);

  { The buttons. }
  FBitmap.FontHeight := ScaleI(13, FScale);
  for B := abMoveCopy to abCancel do
  begin
    R := ButtonRect(B);
    OffsetRect(R, -FLeft, -FTop);
    Fill := BGRA(255, 255, 255, 28);
    Col := Text;
    if not Enabled(B) then
      Col := BGRA(110, 110, 110, 255)
    else if (B = abPause) and FPaused then
    begin
      Fill := BGRA(230, 150, 30, 200);       { Paused: amber }
      Col := BGRA(20, 20, 20, 255);
    end
    else if (B = abOnOff) and FSelecting then
    begin
      Fill := BGRA(200, 55, 45, 190);        { noting: Off ends it }
      Col := BGRA(255, 255, 255, 255);
    end
    else if (B = abMoveCopy) and FCopy then
      Col := Lit;
    if (B = FHover) and Enabled(B) then
      Fill.alpha := Min(255, Fill.alpha + 40);
    FBitmap.FillRoundRectAntialias(R.Left, R.Top, R.Right, R.Bottom, ScaleI(4, FScale),
      ScaleI(4, FScale), Fill);
    FBitmap.RoundRectAntialias(R.Left, R.Top, R.Right, R.Bottom, ScaleI(4, FScale),
      ScaleI(4, FScale), BGRA(255, 255, 255, 70), 1);
    S := Caption(B);
    Sz := FBitmap.TextSize(S);
    FBitmap.TextOut((R.Left + R.Right - Sz.cx) div 2, (R.Top + R.Bottom - Sz.cy) div 2, S, Col);
  end;
end;

function TArchiveBar.Picture(AView: TObject; AWidth, AHeight: Integer; out ALeft, ATop: Integer): TBGRABitmap;
begin
  ALeft := FLeft;
  ATop := FTop;
  Result := nil;
  if not FVisible then
    Exit;
  if FDirty or (FBitmap = nil) then
    Redraw;
  Result := FBitmap;
end;

function TArchiveBar.Version: Cardinal;
begin
  Result := FVersion;
end;

function TArchiveBar.HandleMouse(AView: TObject; AKind: TOverlayMouseKind; AButton: TOverlayButton;
  AX, AY, AWheel: Integer): Boolean;
var
  B: TArchiveButton;
begin
  Result := False;
  if not FVisible then
    Exit;
  B := HitTest(AX, AY);
  case AKind of
    omLeave:
      begin
        if FHover <> abNone then
        begin
          FHover := abNone;
          Changed;
          OverlayChanged(Self);
        end;
        Exit;
      end;
    omMove:
      begin
        if B <> FHover then
        begin
          FHover := B;
          Changed;
          OverlayChanged(Self);
        end;
        Result := Contains(AX, AY);
      end;
    omDown:
      begin
        { The right button still opens the menu. }
        if AButton <> obLeft then
          Exit(False);
        Result := Contains(AX, AY);
        if Result and (B <> abNone) and Enabled(B) and Assigned(FOnButton) then
          FOnButton(B);
      end;
    omUp: Result := Contains(AX, AY);
    omWheel: Result := Contains(AX, AY);
  end;
end;

function TArchiveBar.TutorText(AView: TObject; AX, AY: Integer): string;
var
  Verb: string;
begin
  Result := '';
  if not Contains(AX, AY) then
    Exit;
  if FCopy then
    Verb := 'copied'
  else
    Verb := 'moved';
  { All four buttons (user: the tutor explains them), left to right. }
  Result := 'Archive mode: a series of images into a new folder (right-click menu: Archive mode)'
    + LineEnding + 'Move / Copy'#9'what Off does with the images noted (now: ' + LowerCase(Caption(abMoveCopy))
    + '; default Move)'
    + LineEnding + 'On / Off'#9'On: the image shown and every image viewed after it are noted, '
    + 'silently, as you browse (red dot). Off: the list closes, Double Commander makes the next '
    + 'numbered folder (00001 ...) in [Directories] ArchiveDir, dated as the first image, and the '
    + 'images are ' + Verb + ' into it; a move shows the next image'
    + LineEnding + 'Pause / Paused'#9'Pause: the images noted stay, the next ones are not noted. '
    + 'Paused (amber): noting goes on, from the image shown'
    + LineEnding + 'Cancel'#9'the list is dropped, nothing moved (Archive mode stays on)'
    + LineEnding + 'Then rename, move or send the folders to a sort list in Double Commander. '
    + 'Undo takes back the moves one by one.';
end;

initialization
  TheBar := TArchiveBar.Create;
  { The layers are freed at the end (uExtensions). }
  RegisterOverlayLayer(TheBar);

end.
