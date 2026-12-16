unit uListOverview;

{
  Unit: uListOverview

  Purpose
  -------
  The folder lists at a glance (Dec 15 2026, user: "so many lists that I
  cannot keep track of them by the list number"): a floating window, one
  column per sort list - its name (or "List <n>") and the folder it
  follows on top, its buttons below (icon or colour, name). Opened from
  the panel header's right-click menu.

  Owns
  ----
  - Its controls (a paint box, a horizontal scroll bar, a popup menu, an
    edge-scroll timer) and the picture they are drawn into.

  Knows
  -----
  - The TMView (its config's TSortFolders, the icons, SortFoldersChanged).

  Responsibilities
  ----------------
  - Click a column's header: that list is shown in the panel (the window
    stays open). Double-click it: rename. Drag it sideways: reorder the
    lists. Right-click it: rename, follow this image's folder / another
    folder / stop following, show it.
  - Drag a button onto another column (or within its own): it moves
    there, before the button it is dropped on; Ctrl held when dropped: a
    copy. A folder a list has already, or a full list, is refused with
    the reason on the window's bottom line.
  - The wheel over a column scrolls it; over the headers (or with Shift)
    the columns scroll sideways, as does the scroll bar and a drag near
    the window's edge.
  - Close button, Esc, and the "down" gesture (Dec 16 2026, user: as in
    the viewer - right button held, a drag of 40 px mostly downwards):
    hidden (kept for the next time). The right-click menu therefore opens
    when the right button comes up without a gesture.
  - Changed: drawn again (TMView tells the form after every list change
    and when icons arrive).

  Also here: the list operations both this window and the panel header's
  menu use (RenameSortList, FollowSortListDialog).

  Does NOT
  --------
  - Write the ini (TMView.SortFoldersChanged does), read the disk (only
    the folder dialog does).

  Threads
  -------
  UI thread only.

  Uses (MView units)
  ------------------
  uMView, uSortFolders
  Libraries:      Classes, SysUtils, Math, Types, Forms, Controls,
                  Graphics, ExtCtrls, StdCtrls, Menus, Dialogs, LCLType,
                  BGRABitmap

  Used by
  -------
  umainform
}

{$mode ObjFPC}{$H+}

interface

uses
  Classes,
  SysUtils,
  Math,
  Types,
  Forms,
  Controls,
  Graphics,
  ExtCtrls,
  StdCtrls,
  Menus,
  Dialogs,
  LCLType,
  BGRABitmap,
  uSortFolders,
  uMView;

type

  TOverviewPart = (opNone, opHeader, opSlot, opColumn);

  TOverviewHit = record
    Part: TOverviewPart;
    List: Integer;      { the column's list, -1 = none }
    Slot: Integer;      { opSlot: the button; opColumn: below the last one }
  end;

  { TListOverview }

  TListOverview = class(TForm)
  private
    FMView: TMView;
    FBox: TPaintBox;
    FBar: TScrollBar;
    FMenu: TPopupMenu;
    FEdgeTimer: TTimer;
    FBuffer: TBitmap;
    FScale: Double;
    FColW, FHeaderH, FRowH, FIconS, FStatusH, FPad: Integer;
    FScrollX: Integer;
    FColScroll: array of Integer;   { per list: rows scrolled away }
    { Pressing and dragging. }
    FPress: TOverviewHit;
    FPressPt: TPoint;
    FDragging: Boolean;
    FDropList, FDropSlot: Integer;  { where a drop would go }
    FMouse: TPoint;
    { The right button (Dec 16 2026): held since FRightPt; FGestureDown:
      the drag so far is the "down" gesture (release: close). }
    FRightDown: Boolean;
    FRightPt: TPoint;
    FGestureDown: Boolean;
    FMenuList: Integer;             { the column the popup menu is for }
    FNote: string;                  { the bottom line: a message ... }
    FNoteUntil: QWord;              { ... until then (GetTickCount64) }

    function Folders: TSortFolders;
    function Sc(AValue: Integer): Integer;
    function ColumnCount: Integer;
    function ColumnLeft(AList: Integer): Integer;
    function ContentHeight: Integer;
    function RowsFit: Integer;
    function HitTest(AX, AY: Integer): TOverviewHit;
    procedure SyncScroll;
    procedure ScrollColumns(ADelta: Integer);
    procedure ShowNote(const AText: string);
    procedure DrawAll;
    procedure DrawColumn(ACanvas: TCanvas; AList: Integer);
    procedure DropTarget(AX, AY: Integer);
    procedure FinishDrag(ACopy: Boolean);

    procedure BoxPaint(Sender: TObject);
    procedure BoxMouseDown(Sender: TObject; Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
    procedure BoxMouseMove(Sender: TObject; Shift: TShiftState; X, Y: Integer);
    procedure BoxMouseUp(Sender: TObject; Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
    procedure BoxMouseLeave(Sender: TObject);
    procedure FormWheel(Sender: TObject; Shift: TShiftState; WheelDelta: Integer;
      MousePos: TPoint; var Handled: Boolean);
    procedure FormKey(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure FormCloseQuery(Sender: TObject; var CloseAction: TCloseAction);
    procedure FormResized(Sender: TObject);
    procedure BarScroll(Sender: TObject; ScrollCode: TScrollCode; var ScrollPos: Integer);
    procedure EdgeTick(Sender: TObject);

    procedure MenuShowClick(Sender: TObject);
    procedure MenuRenameClick(Sender: TObject);
    procedure MenuFollowImageClick(Sender: TObject);
    procedure MenuFollowChooseClick(Sender: TObject);
    procedure MenuFollowStopClick(Sender: TObject);
    procedure MenuNewClick(Sender: TObject);
    procedure OpenMenu(AList: Integer; const AScreen: TPoint);
  public
    constructor CreateFor(AOwner: TComponent; AMView: TMView);
    destructor Destroy; override;
    { The lists changed (or icons arrived): drawn again. }
    procedure Changed;
    { Shown, the current list's column in sight. }
    procedure ShowOverview;
  end;

{ Shared with the panel header's menu (umainform). True if changed. }
function RenameSortList(AMView: TMView; AList: Integer): Boolean;
{ ARoot = '' : a folder dialog (from the list's root or the image's
  folder). Sets list AList's root; True if changed. }
function FollowSortListFolder(AMView: TMView; AList: Integer; const ARoot: string): Boolean;
function FollowSortListDialog(AMView: TMView; AList: Integer): Boolean;

implementation

const
  { Colours as the sort panel's (dark). }
  BackColor    = $00202020;
  ColumnColor  = $002A2A2A;
  HeaderColor  = $00383838;
  CurrentColor = $00684A28;     { the shown list's header (blue-ish) }
  HoverColor   = $00444444;
  TextColor    = $00EBEBEB;
  DimColor     = $00A0A0A0;
  DropColor    = $0040C8FF;     { the drop mark (orange) }
  NoteColor    = $00303030;
  EdgeZone     = 32;            { px (scaled) at the sides: a drag scrolls }
  { The "down" gesture, as the viewer's mouse engine has it. }
  GestureMinDistance = 40;      { px (scaled) }
  GestureDominance = 1.5;       { the main direction x the other }

function RenameSortList(AMView: TMView; AList: Integer): Boolean;
var
  Folders: TSortFolders;
  NewName: string;
begin
  Result := False;
  if AMView = nil then
    Exit;
  Folders := AMView.Config.SortFolders;
  if (AList < 0) or (AList >= Folders.ListCount) then
    Exit;
  NewName := Folders.ListName(AList);
  if not InputQuery('Name of the folder list',
    'Name for list ' + IntToStr(AList + 1) + ' (empty = "List ' + IntToStr(AList + 1) + '"):',
    NewName) then
    Exit;
  Folders.SetListName(AList, NewName);
  AMView.SortFoldersChanged;
  Result := True;
end;

function FollowSortListFolder(AMView: TMView; AList: Integer; const ARoot: string): Boolean;
var
  Folders: TSortFolders;
begin
  Result := False;
  if AMView = nil then
    Exit;
  Folders := AMView.Config.SortFolders;
  if (AList < 0) or (AList >= Folders.ListCount) then
    Exit;
  Folders.SetListRoot(AList, ARoot);
  AMView.SortFoldersChanged;
  if ARoot = '' then
    AMView.StatusNote('"' + Folders.ListTitle(AList) + '" follows no folder any more', 4000)
  else
    AMView.StatusNote('"' + Folders.ListTitle(AList) + '" is shown while an image in '
      + ARoot + ' (or below) is', 6000);
  Result := True;
end;

function FollowSortListDialog(AMView: TMView; AList: Integer): Boolean;
var
  Dialog: TSelectDirectoryDialog;
  Folders: TSortFolders;
begin
  Result := False;
  if AMView = nil then
    Exit;
  Folders := AMView.Config.SortFolders;
  if (AList < 0) or (AList >= Folders.ListCount) then
    Exit;
  Dialog := TSelectDirectoryDialog.Create(nil);
  try
    Dialog.Title := 'Folder that "' + Folders.ListTitle(AList) + '" follows';
    if Folders.ListRoot(AList) <> '' then
      Dialog.InitialDir := Folders.ListRoot(AList)
    else if AMView.Navigator.HasCurrentImage then
      Dialog.InitialDir := AMView.FolderOnDisk;
    Dialog.Options := Dialog.Options + [ofPathMustExist];
    if Dialog.Execute then
      Result := FollowSortListFolder(AMView, AList, Dialog.FileName);
  finally
    Dialog.Free;
  end;
end;

{ TListOverview }

constructor TListOverview.CreateFor(AOwner: TComponent; AMView: TMView);
begin
  inherited CreateNew(AOwner);
  FMView := AMView;
  FScale := Max(1.0, Screen.PixelsPerInch / 96);
  FColW := Sc(200);
  FHeaderH := Sc(42);
  FRowH := Sc(24);
  FIconS := Sc(20);
  FStatusH := Sc(22);
  FPad := Sc(6);
  FPress.Part := opNone;
  FDropList := -1;
  FDropSlot := -1;
  FMenuList := -1;

  Caption := 'Folder lists';
  BorderStyle := bsSizeToolWin;
  Position := poDesigned;
  Width := Sc(860);
  Height := Sc(520);
  if AOwner is TCustomForm then
  begin
    Left := TCustomForm(AOwner).Left + Sc(40);
    Top := TCustomForm(AOwner).Top + Sc(60);
    PopupMode := pmExplicit;
    PopupParent := TCustomForm(AOwner);
  end;
  KeyPreview := True;
  Color := BackColor;
  OnKeyDown := @FormKey;
  OnMouseWheel := @FormWheel;
  OnClose := @FormCloseQuery;
  OnResize := @FormResized;

  FBar := TScrollBar.Create(Self);
  FBar.Parent := Self;
  FBar.Kind := sbHorizontal;
  FBar.Align := alBottom;
  FBar.OnScroll := @BarScroll;

  FBox := TPaintBox.Create(Self);
  FBox.Parent := Self;
  FBox.Align := alClient;
  FBox.OnPaint := @BoxPaint;
  FBox.OnMouseDown := @BoxMouseDown;
  FBox.OnMouseMove := @BoxMouseMove;
  FBox.OnMouseUp := @BoxMouseUp;
  FBox.OnMouseLeave := @BoxMouseLeave;

  FMenu := TPopupMenu.Create(Self);

  FEdgeTimer := TTimer.Create(Self);
  FEdgeTimer.Enabled := False;
  FEdgeTimer.Interval := 40;
  FEdgeTimer.OnTimer := @EdgeTick;

  FBuffer := TBitmap.Create;
end;

destructor TListOverview.Destroy;
begin
  FBuffer.Free;
  inherited Destroy;
end;

function TListOverview.Folders: TSortFolders;
begin
  Result := FMView.Config.SortFolders;
end;

function TListOverview.Sc(AValue: Integer): Integer;
begin
  Result := Round(AValue * FScale);
end;

function TListOverview.ColumnCount: Integer;
begin
  Result := Folders.ListCount;
end;

function TListOverview.ColumnLeft(AList: Integer): Integer;
begin
  Result := FPad + AList * (FColW + FPad) - FScrollX;
end;

function TListOverview.ContentHeight: Integer;
begin
  Result := Max(0, FBox.Height - FStatusH);
end;

function TListOverview.RowsFit: Integer;
begin
  Result := Max(1, (ContentHeight - FHeaderH - FPad) div FRowH);
end;

procedure TListOverview.SyncScroll;
var
  Total, View: Integer;
begin
  if Length(FColScroll) <> ColumnCount then
    SetLength(FColScroll, ColumnCount);
  Total := FPad + ColumnCount * (FColW + FPad);
  View := Max(1, FBox.Width);
  FScrollX := EnsureRange(FScrollX, 0, Max(0, Total - View));
  FBar.Enabled := Total > View;
  FBar.Min := 0;
  FBar.PageSize := 0;               { set after Max, LCL checks the range }
  FBar.Max := Max(View, Total);
  FBar.PageSize := View;
  FBar.SmallChange := FColW div 4;
  FBar.LargeChange := Max(1, View - FColW);
  FBar.Position := FScrollX;
end;

procedure TListOverview.ScrollColumns(ADelta: Integer);
begin
  FScrollX := FScrollX + ADelta;
  SyncScroll;
  FBox.Invalidate;
end;

procedure TListOverview.ShowNote(const AText: string);
begin
  FNote := AText;
  FNoteUntil := GetTickCount64 + 6000;
  FBox.Invalidate;
end;

function TListOverview.HitTest(AX, AY: Integer): TOverviewHit;
var
  L, Row: Integer;
  X0: Integer;
begin
  Result.Part := opNone;
  Result.List := -1;
  Result.Slot := -1;
  if (AY < 0) or (AY >= ContentHeight) then
    Exit;
  for L := 0 to ColumnCount - 1 do
  begin
    X0 := ColumnLeft(L);
    if (AX < X0) or (AX >= X0 + FColW) then
      Continue;
    Result.List := L;
    if AY < FPad + FHeaderH then
    begin
      Result.Part := opHeader;
      Exit;
    end;
    Row := (AY - FPad - FHeaderH) div FRowH;
    if L <= High(FColScroll) then
      Row := Row + FColScroll[L];
    if Row < Length(Folders.ListSlots(L)) then
    begin
      Result.Part := opSlot;
      Result.Slot := Row;
    end
    else
    begin
      Result.Part := opColumn;
      Result.Slot := Length(Folders.ListSlots(L));
    end;
    Exit;
  end;
end;

{ ---- drawing ---- }

procedure TListOverview.DrawColumn(ACanvas: TCanvas; AList: Integer);
var
  X0, Y, I, First, TextY: Integer;
  Slots: TSortSlots;
  Title, Sub: string;
  R: TRect;
  Pic: TBGRABitmap;
  Hover: TOverviewHit;
begin
  X0 := ColumnLeft(AList);
  if (X0 + FColW < 0) or (X0 > FBox.Width) then
    Exit;
  Hover := HitTest(FMouse.X, FMouse.Y);
  { The column. }
  ACanvas.Brush.Color := ColumnColor;
  ACanvas.FillRect(Rect(X0, FPad, X0 + FColW, ContentHeight - FPad));
  { The header: name (bold), the folder it follows (small). }
  R := Rect(X0, FPad, X0 + FColW, FPad + FHeaderH);
  if AList = Folders.ListIndex then
    ACanvas.Brush.Color := CurrentColor
  else if (Hover.Part = opHeader) and (Hover.List = AList) and not FDragging then
    ACanvas.Brush.Color := HoverColor
  else
    ACanvas.Brush.Color := HeaderColor;
  ACanvas.FillRect(R);
  if FDragging and (FPress.Part = opHeader) and (FPress.List = AList) then
  begin
    ACanvas.Pen.Color := DropColor;
    ACanvas.Frame(R);
  end;
  Title := IntToStr(AList + 1) + '  ' + Folders.ListTitle(AList);
  if Folders.ListName(AList) = '' then
    Title := Folders.ListTitle(AList);
  if Folders.ListDynamic(AList) then
    Title := '* ' + Title;
  ACanvas.Font.Color := TextColor;
  ACanvas.Font.Style := [fsBold];
  ACanvas.Font.Height := -Sc(14);
  ACanvas.Brush.Style := bsClear;
  ACanvas.TextRect(Rect(R.Left + FPad, R.Top, R.Right - FPad, R.Top + FHeaderH div 2 + Sc(4)),
    R.Left + FPad, R.Top + Sc(4), Title);
  ACanvas.Font.Style := [];
  ACanvas.Font.Height := -Sc(11);
  ACanvas.Font.Color := DimColor;
  Slots := Folders.ListSlots(AList);
  if Folders.ListRoot(AList) <> '' then
    Sub := 'follows ' + Folders.ListRoot(AList)
  else if Length(Slots) = 1 then
    Sub := '1 folder'
  else
    Sub := IntToStr(Length(Slots)) + ' folders';
  ACanvas.TextRect(Rect(R.Left + FPad, R.Top + FHeaderH div 2, R.Right - FPad, R.Bottom),
    R.Left + FPad, R.Top + FHeaderH div 2 + Sc(2), Sub);

  { The buttons. }
  First := 0;
  if AList <= High(FColScroll) then
  begin
    FColScroll[AList] := EnsureRange(FColScroll[AList], 0, Max(0, Length(Slots) - RowsFit));
    First := FColScroll[AList];
  end;
  ACanvas.Font.Height := -Sc(13);
  for I := First to High(Slots) do
  begin
    Y := FPad + FHeaderH + (I - First) * FRowH;
    if Y + FRowH > ContentHeight - FPad then
      Break;
    R := Rect(X0, Y, X0 + FColW, Y + FRowH);
    if FDragging and (FPress.Part = opSlot) and (FPress.List = AList) and (FPress.Slot = I) then
    begin
      ACanvas.Brush.Style := bsSolid;
      ACanvas.Brush.Color := HoverColor;
      ACanvas.FillRect(R);
    end
    else if (not FDragging) and (Hover.Part = opSlot) and (Hover.List = AList) and (Hover.Slot = I) then
    begin
      ACanvas.Brush.Style := bsSolid;
      ACanvas.Brush.Color := HoverColor;
      ACanvas.FillRect(R);
    end;
    { The icon, or the button's colour. }
    Pic := FMView.SlotRecordIcon(Slots[I], FIconS);
    if Pic <> nil then
      Pic.Draw(ACanvas, X0 + FPad, Y + (FRowH - FIconS) div 2, False)
    else
    begin
      ACanvas.Brush.Style := bsSolid;
      ACanvas.Brush.Color := TColor(SlotColorValue(Slots[I].Color));
      ACanvas.FillRect(Rect(X0 + FPad + Sc(2), Y + (FRowH - FIconS) div 2 + Sc(3),
        X0 + FPad + FIconS - Sc(2), Y + (FRowH + FIconS) div 2 - Sc(3)));
    end;
    ACanvas.Brush.Style := bsClear;
    if Slots[I].Pinned then
      ACanvas.Font.Color := $0060C8FF
    else
      ACanvas.Font.Color := TextColor;
    TextY := Y + (FRowH - ACanvas.TextHeight('Ag')) div 2;
    ACanvas.TextRect(Rect(X0 + FPad * 2 + FIconS, Y, X0 + FColW - FPad, Y + FRowH),
      X0 + FPad * 2 + FIconS, TextY, Slots[I].Name);
  end;
  if Length(Slots) - First > RowsFit then
  begin
    ACanvas.Font.Color := DimColor;
    ACanvas.Font.Height := -Sc(11);
    ACanvas.TextOut(X0 + FColW - FPad - ACanvas.TextWidth('more ...'),
      ContentHeight - FPad - Sc(14), 'more ...');
  end;
  ACanvas.Brush.Style := bsSolid;

  { The drop mark: a line where the button would go. }
  if FDragging and (FPress.Part = opSlot) and (FDropList = AList) and (FDropSlot >= 0) then
  begin
    Y := FPad + FHeaderH + (Min(FDropSlot, Length(Slots)) - First) * FRowH;
    Y := EnsureRange(Y, FPad + FHeaderH, ContentHeight - FPad);
    ACanvas.Brush.Color := DropColor;
    ACanvas.FillRect(Rect(X0 + Sc(2), Y - Sc(2), X0 + FColW - Sc(2), Y + Sc(1)));
  end;
end;

procedure TListOverview.DrawAll;
var
  C: TCanvas;
  L, X: Integer;
  Line: string;
begin
  if (FBox.Width <= 0) or (FBox.Height <= 0) then
    Exit;
  FBuffer.SetSize(FBox.Width, FBox.Height);
  C := FBuffer.Canvas;
  C.Brush.Style := bsSolid;
  C.Brush.Color := BackColor;
  C.FillRect(Rect(0, 0, FBuffer.Width, FBuffer.Height));
  for L := 0 to ColumnCount - 1 do
    DrawColumn(C, L);
  { Reordering: a line between the columns where it would go. }
  if FDragging and (FPress.Part = opHeader) and (FDropList >= 0) then
  begin
    X := ColumnLeft(FDropList) - FPad div 2;
    C.Brush.Color := DropColor;
    C.FillRect(Rect(X - Sc(2), FPad, X + Sc(2), ContentHeight - FPad));
  end;
  { The bottom line: a message, or what the mouse does. }
  C.Brush.Color := NoteColor;
  C.FillRect(Rect(0, ContentHeight, FBuffer.Width, FBuffer.Height));
  C.Font.Height := -Sc(11);
  C.Font.Style := [];
  if (FNote <> '') and (GetTickCount64 < FNoteUntil) then
  begin
    Line := FNote;
    C.Font.Color := DropColor;
  end
  else
  begin
    if FGestureDown then
      Line := 'release the right button: close'
    else if FDragging and (FPress.Part = opSlot) then
      Line := 'drop on a list: move it there  -  hold Ctrl: copy  -  Esc: cancel'
    else if FDragging then
      Line := 'drop between two lists: the list goes there  -  Esc: cancel'
    else
      Line := 'click a title: show that list  -  double-click: rename  -  drag a title: reorder'
        + '  -  drag a folder: move it (Ctrl: copy)  -  right-click: more'
        + '  -  right drag down / Esc: close';
    C.Font.Color := DimColor;
  end;
  C.Brush.Style := bsClear;
  C.TextOut(FPad, ContentHeight + (FStatusH - C.TextHeight('Ag')) div 2, Line);
  C.Brush.Style := bsSolid;
end;

procedure TListOverview.BoxPaint(Sender: TObject);
begin
  if Length(FColScroll) <> ColumnCount then
    SyncScroll;
  DrawAll;
  FBox.Canvas.Draw(0, 0, FBuffer);
end;

{ ---- mouse ---- }

procedure TListOverview.DropTarget(AX, AY: Integer);
var
  Hit: TOverviewHit;
  L, Row, Rows: Integer;
begin
  FDropList := -1;
  FDropSlot := -1;
  if FPress.Part = opHeader then
  begin
    { The gap nearest to the mouse: 0 .. ColumnCount. }
    L := Round((AX + FScrollX - FPad div 2) / (FColW + FPad));
    FDropList := EnsureRange(L, 0, ColumnCount);
    Exit;
  end;
  Hit := HitTest(AX, AY);
  if Hit.List < 0 then
    Exit;
  FDropList := Hit.List;
  Rows := Length(Folders.ListSlots(Hit.List));
  if Hit.Part = opHeader then
    FDropSlot := 0                       { on the title: on top }
  else
  begin
    { Between rows: the upper or lower half of the row under the mouse. }
    Row := (AY - FPad - FHeaderH + FRowH div 2) div FRowH;
    if Hit.List <= High(FColScroll) then
      Row := Row + FColScroll[Hit.List];
    FDropSlot := EnsureRange(Row, 0, Rows);
  end;
end;

procedure TListOverview.FinishDrag(ACopy: Boolean);
var
  Reason, SlotName: string;
  ToList: Integer;
begin
  FEdgeTimer.Enabled := False;
  if FPress.Part = opHeader then
  begin
    if FDropList >= 0 then
    begin
      ToList := FDropList;
      if ToList > FPress.List then
        Dec(ToList);                     { the gap after it: one place less }
      if ToList <> FPress.List then
      begin
        Folders.MoveList(FPress.List, ToList);
        FMView.SortFoldersChanged;
      end;
    end;
  end
  else if (FPress.Part = opSlot) and (FDropList >= 0) and (FDropSlot >= 0) then
  begin
    SlotName := Folders.ListSlots(FPress.List)[FPress.Slot].Name;
    if Folders.TransferSlot(FPress.List, FPress.Slot, FDropList, FDropSlot, ACopy, Reason) then
    begin
      FMView.SortFoldersChanged;
      if FDropList <> FPress.List then
        if ACopy then
          ShowNote(SlotName + ' copied to "' + Folders.ListTitle(FDropList) + '"')
        else
          ShowNote(SlotName + ' moved to "' + Folders.ListTitle(FDropList) + '"');
    end
    else if Reason <> '' then
      ShowNote(Reason);
  end;
  FDragging := False;
  FPress.Part := opNone;
  FDropList := -1;
  FDropSlot := -1;
  Cursor := crDefault;
  FBox.Cursor := crDefault;
  FBox.Invalidate;
end;

procedure TListOverview.BoxMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
var
  Hit: TOverviewHit;
begin
  Hit := HitTest(X, Y);
  { Right button: a gesture or (on release) the menu. }
  if Button = mbRight then
  begin
    FRightDown := True;
    FRightPt := Point(X, Y);
    FGestureDown := False;
    Exit;
  end;
  if Button <> mbLeft then
    Exit;
  if (ssDouble in Shift) and (Hit.Part = opHeader) then
  begin
    FPress.Part := opNone;
    RenameSortList(FMView, Hit.List);
    Exit;
  end;
  FPress := Hit;
  FPressPt := Point(X, Y);
  FDragging := False;
end;

procedure TListOverview.BoxMouseMove(Sender: TObject; Shift: TShiftState; X, Y: Integer);
var
  DX, DY: Integer;
  Was: Boolean;
begin
  FMouse := Point(X, Y);
  if FRightDown and (ssRight in Shift) then
  begin
    DX := Abs(X - FRightPt.X);
    DY := Y - FRightPt.Y;
    Was := FGestureDown;
    FGestureDown := (DY >= Sc(GestureMinDistance)) and (DY >= GestureDominance * DX);
    if FGestureDown <> Was then
      FBox.Invalidate;
    Exit;
  end;
  if (FPress.Part in [opHeader, opSlot]) and (ssLeft in Shift) then
  begin
    if (not FDragging) and (Max(Abs(X - FPressPt.X), Abs(Y - FPressPt.Y)) >= Sc(6)) then
      FDragging := True;
    if FDragging then
    begin
      DropTarget(X, Y);
      if (FPress.Part = opSlot) and (ssCtrl in Shift) then
        FBox.Cursor := crMultiDrag
      else
        FBox.Cursor := crDrag;
      FEdgeTimer.Enabled := (X < Sc(EdgeZone)) or (X > FBox.Width - Sc(EdgeZone));
    end;
  end;
  FBox.Invalidate;
end;

procedure TListOverview.BoxMouseUp(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
var
  Hit: TOverviewHit;
begin
  if Button = mbRight then
  begin
    if not FRightDown then
      Exit;
    FRightDown := False;
    if FGestureDown then
    begin
      FGestureDown := False;
      FBox.Invalidate;
      Close;                          { the "down" gesture }
    end
    else if Max(Abs(X - FRightPt.X), Abs(Y - FRightPt.Y)) < Sc(GestureMinDistance) then
      OpenMenu(HitTest(FRightPt.X, FRightPt.Y).List, FBox.ClientToScreen(FRightPt));
    Exit;
  end;
  if Button <> mbLeft then
    Exit;
  if FDragging then
  begin
    DropTarget(X, Y);
    FinishDrag(ssCtrl in Shift);
    Exit;
  end;
  Hit := HitTest(X, Y);
  { A click on a title: that list in the panel. }
  if (FPress.Part = opHeader) and (Hit.Part = opHeader) and (Hit.List = FPress.List) then
    FMView.ShowSortList(Hit.List);
  FPress.Part := opNone;
  FBox.Invalidate;
end;

procedure TListOverview.BoxMouseLeave(Sender: TObject);
begin
  FMouse := Point(-1, -1);
  if not FDragging then
    FBox.Invalidate;
end;

procedure TListOverview.EdgeTick(Sender: TObject);
var
  P: TPoint;
begin
  if not FDragging then
  begin
    FEdgeTimer.Enabled := False;
    Exit;
  end;
  P := FBox.ScreenToClient(Mouse.CursorPos);
  if P.X < Sc(EdgeZone) then
    ScrollColumns(-Sc(24))
  else if P.X > FBox.Width - Sc(EdgeZone) then
    ScrollColumns(Sc(24))
  else
    FEdgeTimer.Enabled := False;
  DropTarget(P.X, P.Y);
end;

procedure TListOverview.FormWheel(Sender: TObject; Shift: TShiftState;
  WheelDelta: Integer; MousePos: TPoint; var Handled: Boolean);
var
  P: TPoint;
  Hit: TOverviewHit;
  Notches: Integer;
begin
  Handled := True;
  P := FBox.ScreenToClient(Mouse.CursorPos);
  Notches := WheelDelta div 120;
  if Notches = 0 then
    Notches := Sign(WheelDelta);
  Hit := HitTest(P.X, P.Y);
  if (ssShift in Shift) or (Hit.Part in [opHeader, opNone]) then
    ScrollColumns(-Notches * (FColW div 2))
  else if (Hit.List >= 0) and (Hit.List <= High(FColScroll)) then
  begin
    FColScroll[Hit.List] := EnsureRange(FColScroll[Hit.List] - Notches * 3, 0,
      Max(0, Length(Folders.ListSlots(Hit.List)) - RowsFit));
    FBox.Invalidate;
  end;
end;

procedure TListOverview.FormKey(Sender: TObject; var Key: Word; Shift: TShiftState);
begin
  if Key = VK_ESCAPE then
  begin
    Key := 0;
    if FDragging then
    begin
      { Cancel the drag. }
      FDragging := False;
      FPress.Part := opNone;
      FDropList := -1;
      FEdgeTimer.Enabled := False;
      FBox.Cursor := crDefault;
      FBox.Invalidate;
    end
    else
      Close;
  end
  else if Key in [VK_LEFT, VK_RIGHT] then
  begin
    if Key = VK_LEFT then
      ScrollColumns(-FColW)
    else
      ScrollColumns(FColW);
    Key := 0;
  end;
end;

procedure TListOverview.FormCloseQuery(Sender: TObject; var CloseAction: TCloseAction);
begin
  CloseAction := caHide;     { kept for the next time }
end;

procedure TListOverview.FormResized(Sender: TObject);
begin
  SyncScroll;
  FBox.Invalidate;
end;

procedure TListOverview.BarScroll(Sender: TObject; ScrollCode: TScrollCode;
  var ScrollPos: Integer);
begin
  FScrollX := ScrollPos;
  FBox.Invalidate;
end;

{ ---- the popup menu ---- }

procedure TListOverview.OpenMenu(AList: Integer; const AScreen: TPoint);

  function Add(const ACaption: string; AHandler: TNotifyEvent): TMenuItem;
  begin
    Result := TMenuItem.Create(FMenu);
    Result.Caption := ACaption;
    Result.OnClick := AHandler;
    FMenu.Items.Add(Result);
  end;

var
  Item: TMenuItem;
  Dir: string;
begin
  FMenuList := AList;
  FMenu.Items.Clear;
  if AList >= 0 then
  begin
    Item := Add(Folders.ListTitle(AList), nil);
    Item.Enabled := False;
    Add('Show this list', @MenuShowClick);
    Add('Rename ...', @MenuRenameClick);
    Add('-', nil);
    if FMView.Navigator.HasCurrentImage then
    begin
      Dir := ExcludeTrailingPathDelimiter(FMView.FolderOnDisk);
      Add('Follow this image''s folder:  ' + StringReplace(Dir, '&', '&&', [rfReplaceAll]),
        @MenuFollowImageClick);
    end;
    Add('Follow a folder ...', @MenuFollowChooseClick);
    if Folders.ListRoot(AList) <> '' then
      Add('Stop following  (' + StringReplace(Folders.ListRoot(AList), '&', '&&', [rfReplaceAll])
        + ')', @MenuFollowStopClick);
    Add('-', nil);
  end;
  Add('New list', @MenuNewClick);
  FMenu.PopUp(AScreen.X, AScreen.Y);
end;

procedure TListOverview.MenuShowClick(Sender: TObject);
begin
  FMView.ShowSortList(FMenuList);
end;

procedure TListOverview.MenuRenameClick(Sender: TObject);
begin
  RenameSortList(FMView, FMenuList);
end;

procedure TListOverview.MenuFollowImageClick(Sender: TObject);
begin
  if FMView.Navigator.HasCurrentImage then
    FollowSortListFolder(FMView, FMenuList, ExcludeTrailingPathDelimiter(FMView.FolderOnDisk));
end;

procedure TListOverview.MenuFollowChooseClick(Sender: TObject);
begin
  FollowSortListDialog(FMView, FMenuList);
end;

procedure TListOverview.MenuFollowStopClick(Sender: TObject);
begin
  FollowSortListFolder(FMView, FMenuList, '');
end;

procedure TListOverview.MenuNewClick(Sender: TObject);
begin
  if Folders.Rapid then
  begin
    ShowNote('Rapid sorting is on: no new list');
    Exit;
  end;
  if Folders.NewList then
  begin
    FMView.SortFoldersChanged;
    RenameSortList(FMView, Folders.ListIndex);
    ScrollColumns(MaxInt div 4);     { the new one, at the end }
  end
  else
    ShowNote(Format('no new list: there are %d lists already', [MaxSortLists]));
end;

{ ---- public ---- }

procedure TListOverview.Changed;
begin
  if not Visible then
    Exit;
  SyncScroll;
  FBox.Invalidate;
end;

procedure TListOverview.ShowOverview;
var
  X: Integer;
begin
  Show;
  SyncScroll;
  { The shown list's column in sight. }
  X := FPad + Folders.ListIndex * (FColW + FPad);
  if (X < FScrollX) or (X + FColW > FScrollX + FBox.Width) then
  begin
    FScrollX := X - (FBox.Width - FColW) div 2;
    SyncScroll;
  end;
  FBox.Invalidate;
  BringToFront;
end;

end.
