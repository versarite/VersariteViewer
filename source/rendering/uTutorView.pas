unit uTutorView;

{
  Unit: uTutorView

  Purpose
  -------
  Tutor mode (Dec 4 2026, user: VV and the Lab are hard to learn): while
  it is on (a double tap on Alt, Dec 7 2026), a popup beside the mouse says what the mouse does there
  (click, double-click, wheel, drag), and a white line at the bottom,
  instead of the info line, says "TUTOR MODE" in a bright colour and
  how to change the assignments. This unit only draws the two pictures;
  what to say comes from TMView (and the edition's layers, TutorText).

  Owns
  ----
  - Nothing: the pictures it makes belong to the caller.

  Knows
  -----
  - TTutorInfo: a title and lines (gesture, what it does; a line without
    a gesture is a note).

  Responsibilities
  ----------------
  - Parse the layers' text form (TutorInfoFromText: first line the
    title, then "gesture<Tab>what it does" or a note).
  - Draw the popup (MakeTutorPopup) and the bottom line (MakeTutorBar),
    sized for the screen's scale.

  Does NOT
  --------
  - Watch Alt or the mouse, or decide where the popup goes (TMView).

  Threads
  -------
  UI thread only.

  Uses (MView units)
  ------------------
  None.
  Libraries:      Classes, SysUtils, Math, Graphics, BGRABitmap,
                  BGRABitmapTypes

  Used by
  -------
  uMView
}

{$mode ObjFPC}{$H+}

interface

uses
  Classes,
  SysUtils,
  Math,
  Graphics,
  BGRABitmap,
  BGRABitmapTypes;

type
  TTutorLine = record
    Gesture: string;     { '' = a note }
    Action: string;
  end;

  TTutorInfo = record
    Title: string;
    Lines: array of TTutorLine;
  end;

procedure TutorClear(out AInfo: TTutorInfo);
procedure TutorAdd(var AInfo: TTutorInfo; const AGesture, AAction: string);
procedure TutorNote(var AInfo: TTutorInfo; const AText: string);
{ First line: the title; each further line "gesture<Tab>what it does",
  or a note (no Tab). }
function TutorInfoFromText(const AText: string): TTutorInfo;
function TutorInfoText(const AInfo: TTutorInfo): string;

{ The popup; nil if AInfo has no title. AMaxWidth > 0: long texts are
  wrapped to stay within it. The caller frees it. }
function MakeTutorPopup(const AInfo: TTutorInfo; AScale: Double;
  AMaxWidth: Integer = 0): TBGRABitmap;
{ The bottom line, AWidth wide: ALead in a bright colour, then AText
  (black, on white), wrapped onto more lines where it doesn't fit. The
  caller frees it. }
function MakeTutorBar(AWidth: Integer; AScale: Double; const ALead, AText: string): TBGRABitmap;

implementation

function ScaleI(AValue: Integer; AScale: Double): Integer;
begin
  Result := Max(1, Round(AValue * Max(1.0, AScale)));
end;

procedure TutorClear(out AInfo: TTutorInfo);
begin
  AInfo.Title := '';
  AInfo.Lines := nil;
end;

procedure TutorAdd(var AInfo: TTutorInfo; const AGesture, AAction: string);
var
  N: Integer;
begin
  N := Length(AInfo.Lines);
  SetLength(AInfo.Lines, N + 1);
  AInfo.Lines[N].Gesture := AGesture;
  AInfo.Lines[N].Action := AAction;
end;

procedure TutorNote(var AInfo: TTutorInfo; const AText: string);
begin
  TutorAdd(AInfo, '', AText);
end;

function TutorInfoFromText(const AText: string): TTutorInfo;
var
  L: TStringList;
  I, P: Integer;
begin
  TutorClear(Result);
  L := TStringList.Create;
  try
    L.Text := AText;
    for I := 0 to L.Count - 1 do
    begin
      if I = 0 then
      begin
        Result.Title := L[0];
        Continue;
      end;
      if Trim(L[I]) = '' then
        Continue;
      P := Pos(#9, L[I]);
      if P > 0 then
        TutorAdd(Result, Copy(L[I], 1, P - 1), Copy(L[I], P + 1, MaxInt))
      else
        TutorNote(Result, L[I]);
    end;
  finally
    L.Free;
  end;
end;

function TutorInfoText(const AInfo: TTutorInfo): string;
var
  I: Integer;
begin
  Result := AInfo.Title;
  for I := 0 to High(AInfo.Lines) do
    if AInfo.Lines[I].Gesture <> '' then
      Result := Result + LineEnding + AInfo.Lines[I].Gesture + #9 + AInfo.Lines[I].Action
    else
      Result := Result + LineEnding + AInfo.Lines[I].Action;
end;


{ AText in lines no wider than AMaxWidth (ABitmap's font), broken at
  spaces; a single word wider than that stays whole. }
function WrapText(ABitmap: TBGRABitmap; const AText: string; AMaxWidth: Integer): TStringArray;
var
  Words: TStringArray;
  Line, Test: string;
  I: Integer;
begin
  Result := nil;
  if (AMaxWidth <= 0) or (ABitmap.TextSize(AText).cx <= AMaxWidth) then
  begin
    SetLength(Result, 1);
    Result[0] := AText;
    Exit;
  end;
  Words := AText.Split([' ']);
  Line := '';
  for I := 0 to High(Words) do
  begin
    if Line = '' then
      Test := Words[I]
    else
      Test := Line + ' ' + Words[I];
    if (Line <> '') and (ABitmap.TextSize(Test).cx > AMaxWidth) then
    begin
      SetLength(Result, Length(Result) + 1);
      Result[High(Result)] := Line;
      Line := Words[I];
    end
    else
      Line := Test;
  end;
  if Line <> '' then
  begin
    SetLength(Result, Length(Result) + 1);
    Result[High(Result)] := Line;
  end;
end;

function PopupBack: TBGRAPixel; begin Result := BGRA(255, 250, 228, 248); end;
function PopupRim: TBGRAPixel; begin Result := BGRA(60, 60, 60, 255); end;
function TitleColour: TBGRAPixel; begin Result := BGRA(200, 60, 0, 255); end;
function GestureColour: TBGRAPixel; begin Result := BGRA(0, 50, 140, 255); end;
function TextColour: TBGRAPixel; begin Result := BGRA(20, 20, 20, 255); end;
function NoteColour: TBGRAPixel; begin Result := BGRA(90, 90, 90, 255); end;
function LeadBack: TBGRAPixel; begin Result := BGRA(255, 70, 0, 255); end;
function BarBack: TBGRAPixel; begin Result := BGRA(255, 255, 255, 255); end;
function BarRim: TBGRAPixel; begin Result := BGRA(160, 160, 160, 255); end;

function MakeTutorPopup(const AInfo: TTutorInfo; AScale: Double;
  AMaxWidth: Integer): TBGRABitmap;
type
  TRow = record
    Gesture: string;      { '' = a note, or a further line of an action }
    Text: string;
    Note: Boolean;
  end;
var
  Bmp: TBGRABitmap;
  Rows: array of TRow;
  Parts: TStringArray;
  Pad, Gap, LineH, TitleH, GestW, TextW, W, H, Y, I, J, N, FontPx, Room: Integer;
begin
  Result := nil;
  if AInfo.Title = '' then
    Exit;
  FontPx := ScaleI(14, AScale);
  Pad := ScaleI(9, AScale);
  Gap := ScaleI(14, AScale);
  Rows := nil;
  Bmp := TBGRABitmap.Create(1, 1);
  try
    Bmp.FontQuality := fqSystemClearType;
    Bmp.FontHeight := FontPx;
    Bmp.FontStyle := [fsBold];
    TitleH := Bmp.TextSize(AInfo.Title).cy;
    GestW := 0;
    for I := 0 to High(AInfo.Lines) do
      if AInfo.Lines[I].Gesture <> '' then
        GestW := Max(GestW, Bmp.TextSize(AInfo.Lines[I].Gesture).cx);
    Bmp.FontStyle := [];
    LineH := Bmp.TextSize('Ag').cy;
    { The rows, wrapped. }
    for I := 0 to High(AInfo.Lines) do
    begin
      if AInfo.Lines[I].Gesture <> '' then
      begin
        Room := 0;
        if AMaxWidth > 0 then
          Room := Max(ScaleI(120, AScale), AMaxWidth - 2 * Pad - GestW - Gap);
        Parts := WrapText(Bmp, AInfo.Lines[I].Action, Room);
      end
      else
      begin
        Room := 0;
        if AMaxWidth > 0 then
          Room := Max(ScaleI(120, AScale), AMaxWidth - 2 * Pad);
        Bmp.FontStyle := [fsItalic];
        Parts := WrapText(Bmp, AInfo.Lines[I].Action, Room);
        Bmp.FontStyle := [];
      end;
      for J := 0 to High(Parts) do
      begin
        N := Length(Rows);
        SetLength(Rows, N + 1);
        Rows[N].Note := AInfo.Lines[I].Gesture = '';
        if J = 0 then
          Rows[N].Gesture := AInfo.Lines[I].Gesture
        else
          Rows[N].Gesture := '';
        Rows[N].Text := Parts[J];
      end;
    end;
    { The width. }
    Bmp.FontStyle := [fsBold];
    W := Bmp.TextSize(AInfo.Title).cx;
    for I := 0 to High(Rows) do
    begin
      if Rows[I].Note then
      begin
        Bmp.FontStyle := [fsItalic];
        TextW := Bmp.TextSize(Rows[I].Text).cx;
      end
      else
      begin
        Bmp.FontStyle := [];
        TextW := GestW + Gap + Bmp.TextSize(Rows[I].Text).cx;
      end;
      W := Max(W, TextW);
    end;
  finally
    Bmp.Free;
  end;
  Inc(W, 2 * Pad);
  H := 2 * Pad + TitleH;
  if Length(Rows) > 0 then
    Inc(H, Pad div 2 + Length(Rows) * LineH);

  Result := TBGRABitmap.Create(W, H, BGRAPixelTransparent);
  Result.FontQuality := fqSystemClearType;
  Result.FontHeight := FontPx;
  Result.FillRoundRectAntialias(0.5, 0.5, W - 1.5, H - 1.5, Pad, Pad, PopupBack);
  Result.RoundRectAntialias(0.5, 0.5, W - 1.5, H - 1.5, Pad, Pad, PopupRim, Max(1, Round(AScale)));
  Result.FontStyle := [fsBold];
  Result.TextOut(Pad, Pad, AInfo.Title, TitleColour);
  Y := Pad + TitleH + Pad div 2;
  for I := 0 to High(Rows) do
  begin
    if Rows[I].Note then
    begin
      Result.FontStyle := [fsItalic];
      Result.TextOut(Pad, Y, Rows[I].Text, NoteColour);
    end
    else
    begin
      if Rows[I].Gesture <> '' then
      begin
        Result.FontStyle := [fsBold];
        Result.TextOut(Pad, Y, Rows[I].Gesture, GestureColour);
      end;
      Result.FontStyle := [];
      Result.TextOut(Pad + GestW + Gap, Y, Rows[I].Text, TextColour);
    end;
    Inc(Y, LineH);
  end;
end;

function MakeTutorBar(AWidth: Integer; AScale: Double; const ALead, AText: string): TBGRABitmap;
var
  Pad, H, LeadW, LineH, FontPx, I: Integer;
  Lines: TStringArray;
  Sz: TSize;
begin
  FontPx := ScaleI(14, AScale);
  Pad := ScaleI(6, AScale);
  AWidth := Max(1, AWidth);
  Result := TBGRABitmap.Create(AWidth, 1);
  Result.FontQuality := fqSystemClearType;
  Result.FontHeight := FontPx;
  Result.FontStyle := [fsBold];
  Sz := Result.TextSize(ALead);
  LeadW := Sz.cx + 2 * Pad;
  LineH := Sz.cy;
  Result.FontStyle := [];
  Lines := WrapText(Result, AText, Max(ScaleI(80, AScale), AWidth - LeadW - 2 * Pad));
  H := Length(Lines) * LineH + Pad;
  Result.SetSize(AWidth, H);
  Result.Fill(BarBack);
  Result.DrawHorizLine(0, 0, AWidth - 1, BarRim);
  { The lead on its bright patch. }
  Result.FillRect(0, 1, LeadW, H, LeadBack, dmSet);
  Result.FontStyle := [fsBold];
  Result.TextOut(Pad, Pad div 2, ALead, BGRAWhite);
  Result.FontStyle := [];
  for I := 0 to High(Lines) do
    Result.TextOut(LeadW + Pad, Pad div 2 + I * LineH, Lines[I], TextColour);
end;

end.
