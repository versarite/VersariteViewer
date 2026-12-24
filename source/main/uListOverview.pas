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
  - Every folder as on the side panel (Dec 16 2026, user): left
    double-click copies the image there, right double-click moves it, a
    wheel click or a sideways swipe within its column goes into the
    folder (the window closes), a right click its menu (once the
    double-click time is over); the mouse on it: its icon enlarged
    beside the column. That list is shown in the panel first.
  - A title dragged to the right within its own column (Dec 16 2026):
    the window closes and the panel shows that list. (A drag released
    over another column still moves the folder / the list there.)
  - Folders dropped from a file manager: new buttons of the list they
    are dropped on, before the folder they land on.
  - See-through by [Sort] manager_transparency (%); in full screen it
    opens in the middle of the screen.
  - Close button, Esc, and the "down" gesture (Dec 16 2026, user: as in
    the viewer - right button held, a drag of 40 px mostly downwards):
    hidden (kept for the next time). The right-click menu therefore opens
    when the right button comes up without a gesture.
  - Changed: drawn again (TMView tells the form after every list change
    and when icons arrive).

  Also here: the list operations both this window and the panel header's
  menu use (RenameSortList, FollowSortListDialog), and TListPicker - the
  small window left of the side panel that a left click on its title
  opens (Dec 19 2026): every list's title on a row of its own soft
  colour, the shown one marked; a click shows that list and closes it.
  See-through as the side panel ([View] PanelOpacity).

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

  { What a left drag released now would do besides moving (Dec 16 2026):
    go into the folder (a swipe within its column), show the list and
    close (a title dragged right within its column). }
  TDragIntent = (diNone, diSwipeOpen, diFlickShow);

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
    { A right click on a folder waits for a second one (move) before its
      menu opens (Dec 16 2026). }
    FRightTimer: TTimer;
    FRightPending: Boolean;
    FRightTarget: TOverviewHit;
    FDoubleMs: Integer;
    FIntent: TDragIntent;
    FMenuList: Integer;             { the column the popup menu is for }
    { Dec 24 2026 (user): several folders of one list selected - Shift +
      left click (on / off each), or both buttons held while the mouse
      goes over them; a drag of one of them moves (Ctrl: copies) them all.
      Kept by folder path (the list may reorder: pinned ones first). }
    FSelList: Integer;              { -1 = nothing selected }
    FSelFolders: TStringList;
    FSweep: Boolean;                { both buttons held: selecting }
    FSelectClickMs: QWord;          { the last Shift + click: no double-click with it }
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
    { Selection (Dec 24 2026). }
    function IsSelected(AList, ASlot: Integer): Boolean;
    procedure SelectSlot(AList, ASlot: Integer; AOn, AToggle: Boolean);
    procedure ClearSelection;
    procedure SelectionNote;
    { The selected folders onto AToList before its folder AToSlot (Length:
      at the end), in their order; the number done. }
    function TransferSelection(AToList, AToSlot: Integer; ACopy: Boolean; out AReason: string): Integer;
    procedure FinishDrag(ACopy: Boolean);
    procedure ResetDrag;
    function DragIntent(AX, AY: Integer): TDragIntent;
    procedure DrawPreview(ACanvas: TCanvas);
    procedure RightTick(Sender: TObject);
    procedure FormDropFiles(Sender: TObject; const FileNames: array of string);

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
    procedure MenuNewRightClick(Sender: TObject);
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
    { Shown, the current list's column in sight; ACenter: in the middle
      of the main window's screen (full screen). }
    procedure ShowOverview(ACenter: Boolean = False);
  end;

  { TListPicker: all lists, to switch quickly (Dec 19 2026, user: the
    right double-click on the title was too slow for that). }

  TListPicker = class(TForm)
  private
    FMView: TMView;
    FScale: Double;
    FRowH, FPad: Integer;
    FHover: Integer;           { row under the mouse, -1 = none }
    FFirst: Integer;           { rows scrolled away }
    FRows: Integer;            { list rows + the overview row }
    FOnOverview: TNotifyEvent;
    FOnClosed: TNotifyEvent;
    function Sc(AValue: Integer): Integer;
    function RowAt(AY: Integer): Integer;
    function VisibleRows: Integer;
    procedure PickerPaint(Sender: TObject);
    procedure PickerMouseMove(Sender: TObject; Shift: TShiftState; X, Y: Integer);
    procedure PickerMouseUp(Sender: TObject; Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
    procedure PickerMouseLeave(Sender: TObject);
    procedure PickerWheel(Sender: TObject; Shift: TShiftState; WheelDelta: Integer;
      MousePos: TPoint; var Handled: Boolean);
    procedure PickerKey(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure PickerDeactivate(Sender: TObject);
  public
    constructor CreateFor(AOwner: TComponent; AMView: TMView);
    { Shown with its right edge at ARightX (the panel's left), its top
      near AY (screen). }
    procedure ShowAt(ARightX, AY: Integer);
    procedure ClosePicker;
    { The last row: the list overview. }
    property OnOverview: TNotifyEvent read FOnOverview write FOnOverview;
    property OnClosed: TNotifyEvent read FOnClosed write FOnClosed;
  end;

{ Shared with the panel header's menu (umainform). True if changed. }
function RenameSortList(AMView: TMView; AList: Integer): Boolean;
{ ARoot = '' : a folder dialog (from the list's root or the image's
  folder). Sets list AList's root; True if changed. }
function FollowSortListFolder(AMView: TMView; AList: Integer; const ARoot: string): Boolean;
function FollowSortListDialog(AMView: TMView; AList: Integer): Boolean;

implementation

uses
  uMouseEngine;

const
  { Colours as the sort panel's (dark). }
  BackColor    = $00202020;
  ColumnColor  = $002A2A2A;
  HeaderColor  = $00383838;
  CurrentColor = $00684A28;     { the shown list's header (blue-ish) }
  HoverColor   = $00444444;
  SelectColor  = $00805A2C;     { selected folders (Dec 24 2026; blue) }
  TextColor    = $00EBEBEB;
  DimColor     = $00A0A0A0;
  DropColor    = $0040C8FF;     { the drop mark (orange) }
  NoteColor    = $00303030;
  EdgeZone     = 32;            { px (scaled) at the sides: a drag scrolls }
  { The "down" gesture, as the viewer's mouse engine has it. }
  GestureMinDistance = 40;      { px (scaled) }
  GestureDominance = 1.5;       { the main direction x the other }
  SwipePx = 20;                 { a folder swiped this far sideways: into it }
  FlickPx = 40;                 { a title dragged this far right: show, close }
  PreviewMax = 256;             { the enlarged icon, at most (scaled) }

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
  AllowDropFiles := True;
  OnDropFiles := @FormDropFiles;
  FDoubleMs := SystemDoubleClickMs;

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
  FSelList := -1;
  FSelFolders := TStringList.Create;
  FSelFolders.CaseSensitive := False;

  FEdgeTimer := TTimer.Create(Self);
  FEdgeTimer.Enabled := False;
  FEdgeTimer.Interval := 40;
  FEdgeTimer.OnTimer := @EdgeTick;

  FRightTimer := TTimer.Create(Self);
  FRightTimer.Enabled := False;
  FRightTimer.OnTimer := @RightTick;

  FBuffer := TBitmap.Create;
end;

destructor TListOverview.Destroy;
begin
  FBuffer.Free;
  FSelFolders.Free;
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
    if IsSelected(AList, I) then
    begin
      ACanvas.Brush.Style := bsSolid;
      ACanvas.Brush.Color := SelectColor;
      ACanvas.FillRect(R);
    end
    else if FDragging and (FPress.Part = opSlot) and (FPress.List = AList) and (FPress.Slot = I) then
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
  DrawPreview(C);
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
    else if FIntent = diSwipeOpen then
      Line := 'release: go into this folder (the window closes)'
    else if FIntent = diFlickShow then
      Line := 'release: show this list in the panel (the window closes)'
    else if FDragging and (FPress.Part = opSlot) and IsSelected(FPress.List, FPress.Slot)
      and (FSelFolders.Count > 1) then
      Line := Format('drop on a list: the %d selected folders move there  -  hold Ctrl: copy  -  Esc: cancel',
        [FSelFolders.Count])
    else if FDragging and (FPress.Part = opSlot) then
      Line := 'drop on a list: move it there  -  hold Ctrl: copy  -  Esc: cancel'
    else if FDragging then
      Line := 'drop between two lists: the list goes there  -  Esc: cancel'
    else
      { What the mouse does where it is (Dec 16 2026: all of it was too
        long for one line). }
      case HitTest(FMouse.X, FMouse.Y).Part of
        opSlot:
          Line := 'double-click: left = copy, right = move  -  swipe / wheel click: go into it'
            + '  -  drag onto a list: move (Ctrl: copy)  -  Shift+click or both buttons: select several'
            + '  -  right click: menu';
        opHeader:
          Line := 'click: show this list  -  drag right: show it and close  -  drag onto another place:'
            + ' reorder  -  double-click: rename  -  right click: more';
      else
        Line := 'drop folders from a file manager onto a list  -  right drag down / Esc: close';
      end;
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
  Reason, SlotName, Verb, Line: string;
  ToList, N: Integer;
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
        ClearSelection;           { its list number changes }
        Folders.MoveList(FPress.List, ToList);
        FMView.SortFoldersChanged;
      end;
    end;
  end
  else if (FPress.Part = opSlot) and (FDropList >= 0) and (FDropSlot >= 0)
    and IsSelected(FPress.List, FPress.Slot) and (FSelFolders.Count > 1) then
  begin
    { Several (Dec 24 2026): all selected ones. }
    N := TransferSelection(FDropList, FDropSlot, ACopy, Reason);
    if N > 0 then
    begin
      FMView.SortFoldersChanged;
      if ACopy then
        Verb := 'copied'
      else
        Verb := 'moved';
      if FDropList <> FPress.List then
        Line := Format('%d folders %s to "%s"', [N, Verb, Folders.ListTitle(FDropList)])
      else
        Line := Format('%d folders moved', [N]);
      if Reason <> '' then
        Line := Line + '  (' + Reason + ')';
      ShowNote(Line);
      ClearSelection;
    end
    else if Reason <> '' then
      ShowNote(Reason);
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
  ResetDrag;
end;

{ ---- Several folders (Dec 24 2026, user) ---- }

function TListOverview.IsSelected(AList, ASlot: Integer): Boolean;
var
  Slots: TSortSlots;
begin
  Result := False;
  if (AList <> FSelList) or (FSelFolders.Count = 0) then
    Exit;
  Slots := Folders.ListSlots(AList);
  if (ASlot < 0) or (ASlot > High(Slots)) then
    Exit;
  Result := FSelFolders.IndexOf(Slots[ASlot].Folder) >= 0;
end;

{ AOn: selected (AToggle: switched instead). Another list's folder: the
  selection starts again there. }
procedure TListOverview.SelectSlot(AList, ASlot: Integer; AOn, AToggle: Boolean);
var
  Slots: TSortSlots;
  I: Integer;
begin
  Slots := Folders.ListSlots(AList);
  if (ASlot < 0) or (ASlot > High(Slots)) then
    Exit;
  if AList <> FSelList then
  begin
    FSelFolders.Clear;
    FSelList := AList;
  end;
  I := FSelFolders.IndexOf(Slots[ASlot].Folder);
  if AToggle then
    AOn := I < 0;
  if AOn and (I < 0) then
    FSelFolders.Add(Slots[ASlot].Folder)
  else if (not AOn) and (I >= 0) then
    FSelFolders.Delete(I);
  if FSelFolders.Count = 0 then
    FSelList := -1;
  SelectionNote;
  FBox.Invalidate;
end;

procedure TListOverview.ClearSelection;
begin
  if FSelFolders.Count = 0 then
    Exit;
  FSelFolders.Clear;
  FSelList := -1;
  FBox.Invalidate;
end;

procedure TListOverview.SelectionNote;
begin
  if FSelFolders.Count = 1 then
    ShowNote('1 folder selected  -  Shift + click: more  -  drag it onto a list: move (Ctrl: copy)')
  else if FSelFolders.Count > 1 then
    ShowNote(Format('%d folders selected  -  drag one of them onto a list: all move (Ctrl: copy)'
      + '  -  click elsewhere / Esc: none', [FSelFolders.Count]))
  else
    ShowNote('nothing selected');
end;

{ One at a time, each before the same folder of the target (the one at
  AToSlot now, not selected itself), so they keep their order; by path,
  since the list reorders (pinned folders first). }
function TListOverview.TransferSelection(AToList, AToSlot: Integer; ACopy: Boolean;
  out AReason: string): Integer;
var
  Src, Dst: TSortSlots;
  Order: TStringList;
  Anchor, Why: string;
  I, J, From, ToIdx: Integer;

  function IndexOfFolder(const ASlots: TSortSlots; const AFolder: string): Integer;
  var
    K: Integer;
  begin
    for K := 0 to High(ASlots) do
      if SameText(ASlots[K].Folder, AFolder) then
        Exit(K);
    Result := -1;
  end;

begin
  Result := 0;
  AReason := '';
  if (FSelList < 0) or (AToList < 0) then
    Exit;
  if (AToList = FSelList) and ACopy then
  begin
    AReason := 'they are in this list already';
    Exit;
  end;
  { The selected ones in the list's order. }
  Order := TStringList.Create;
  try
    Src := Folders.ListSlots(FSelList);
    for I := 0 to High(Src) do
      if FSelFolders.IndexOf(Src[I].Folder) >= 0 then
        Order.Add(Src[I].Folder);
    { The target's folder they go in front of: the first one from AToSlot
      on that isn't selected ('' = the end). }
    Dst := Folders.ListSlots(AToList);
    Anchor := '';
    for J := Max(0, AToSlot) to High(Dst) do
      if (AToList <> FSelList) or (FSelFolders.IndexOf(Dst[J].Folder) < 0) then
      begin
        Anchor := Dst[J].Folder;
        Break;
      end;
    for I := 0 to Order.Count - 1 do
    begin
      From := IndexOfFolder(Folders.ListSlots(FSelList), Order[I]);
      if From < 0 then
        Continue;
      Dst := Folders.ListSlots(AToList);
      if Anchor = '' then
        ToIdx := Length(Dst)
      else
      begin
        ToIdx := IndexOfFolder(Dst, Anchor);
        if ToIdx < 0 then
          ToIdx := Length(Dst);
      end;
      if Folders.TransferSlot(FSelList, From, AToList, ToIdx, ACopy, Why) then
        Inc(Result)
      else if Why <> '' then
        AReason := Why;
    end;
  finally
    Order.Free;
  end;
end;

procedure TListOverview.ResetDrag;
begin
  FEdgeTimer.Enabled := False;
  FDragging := False;
  FIntent := diNone;
  FPress.Part := opNone;
  FDropList := -1;
  FDropSlot := -1;
  Cursor := crDefault;
  FBox.Cursor := crDefault;
  FBox.Invalidate;
end;

function TListOverview.DragIntent(AX, AY: Integer): TDragIntent;
var
  Hit: TOverviewHit;
  DX, DY: Integer;
begin
  Result := diNone;
  if not FDragging then
    Exit;
  DX := AX - FPressPt.X;
  DY := AY - FPressPt.Y;
  if Abs(DY) >= Abs(DX) then
    Exit;
  { Only within its own column: over another one it is a move. }
  Hit := HitTest(AX, AY);
  if Hit.List <> FPress.List then
    Exit;
  if (FPress.Part = opSlot) and (Abs(DX) >= Sc(SwipePx)) then
    Result := diSwipeOpen
  else if (FPress.Part = opHeader) and (DX >= Sc(FlickPx)) then
    Result := diFlickShow;
end;

{ The folder under the mouse: its icon enlarged beside its column (as the
  side panel's preview). }
procedure TListOverview.DrawPreview(ACanvas: TCanvas);
var
  Hit: TOverviewHit;
  Slots: TSortSlots;
  Pic: TBGRABitmap;
  X, Y, First, B: Integer;
begin
  if FDragging or FRightDown then
    Exit;
  Hit := HitTest(FMouse.X, FMouse.Y);
  if Hit.Part <> opSlot then
    Exit;
  Slots := Folders.ListSlots(Hit.List);
  if (Hit.Slot < 0) or (Hit.Slot > High(Slots)) then
    Exit;
  Pic := FMView.SlotRecordPreview(Slots[Hit.Slot], Min(Sc(PreviewMax),
    Max(16, ContentHeight - 2 * FPad)));
  if Pic = nil then
    Exit;
  First := 0;
  if Hit.List <= High(FColScroll) then
    First := FColScroll[Hit.List];
  B := Sc(4);
  X := ColumnLeft(Hit.List) + FColW + FPad + B;
  if X + Pic.Width + B > FBox.Width then
    X := ColumnLeft(Hit.List) - FPad - B - Pic.Width;
  X := Max(B, X);
  Y := FPad + FHeaderH + (Hit.Slot - First) * FRowH + FRowH div 2 - Pic.Height div 2;
  Y := EnsureRange(Y, FPad + B, Max(FPad + B, ContentHeight - Pic.Height - FPad - B));
  ACanvas.Brush.Style := bsSolid;
  ACanvas.Brush.Color := HeaderColor;
  ACanvas.Pen.Color := DimColor;
  ACanvas.Rectangle(X - B, Y - B, X + Pic.Width + B, Y + Pic.Height + B);
  Pic.Draw(ACanvas, X, Y, False);
end;

procedure TListOverview.RightTick(Sender: TObject);
begin
  FRightTimer.Enabled := False;
  if not FRightPending then
    Exit;
  FRightPending := False;
  if FRightTarget.Part = opSlot then
    FMView.ListSlotAction(FRightTarget.List, FRightTarget.Slot, lsaMenu);
end;

{ Folders from a file manager: new buttons of the list under the mouse,
  before the folder they land on (on a title: on top). }
procedure TListOverview.FormDropFiles(Sender: TObject; const FileNames: array of string);
var
  P: TPoint;
  Hit: TOverviewHit;
  I, Index, Added: Integer;
  Reason, Last: string;
begin
  if Length(FileNames) = 0 then
    Exit;
  P := FBox.ScreenToClient(Mouse.CursorPos);
  Hit := HitTest(P.X, P.Y);
  if Hit.List < 0 then
  begin
    ShowNote('drop folders on a list');
    Exit;
  end;
  case Hit.Part of
    opSlot: Index := Hit.Slot;
    opHeader: Index := 0;
  else
    Index := Length(Folders.ListSlots(Hit.List));
  end;
  Added := 0;
  Last := '';
  for I := 0 to High(FileNames) do
  begin
    { A drop is rare and made by hand: asking the disk here is fine. }
    if not DirectoryExists(FileNames[I]) then
    begin
      Last := ExtractFileName(ExcludeTrailingPathDelimiter(FileNames[I])) + ' is not a folder';
      Continue;
    end;
    if Folders.InsertFolder(Hit.List, Index + Added, FileNames[I], Reason) then
      Inc(Added)
    else
      Last := Reason;
  end;
  if Added > 0 then
  begin
    FMView.SortFoldersChanged;
    if Added = 1 then
      ShowNote('1 folder added to "' + Folders.ListTitle(Hit.List) + '"')
    else
      ShowNote(Format('%d folders added to "%s"', [Added, Folders.ListTitle(Hit.List)]));
  end
  else if Last <> '' then
    ShowNote(Last);
  BringToFront;
end;

procedure TListOverview.BoxMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
var
  Hit: TOverviewHit;
begin
  Hit := HitTest(X, Y);
  { Both buttons held (Dec 24 2026, user): the folders the mouse goes over
    are selected; nothing else happens until both are up. }
  if ((Button = mbRight) and (ssLeft in Shift)) or ((Button = mbLeft) and (ssRight in Shift)) then
  begin
    FSweep := True;
    FRightDown := False;
    FGestureDown := False;
    FRightPending := False;
    FRightTimer.Enabled := False;
    if FDragging then
      ResetDrag;
    FPress.Part := opNone;
    if Hit.Part = opSlot then
      SelectSlot(Hit.List, Hit.Slot, True, False);
    Exit;
  end;
  { Right button: a gesture or (on release) the menu. }
  if Button = mbRight then
  begin
    FRightDown := True;
    FRightPt := Point(X, Y);
    FGestureDown := False;
    Exit;
  end;
  { A wheel click on a folder: into it (as on the side panel). }
  if (Button = mbMiddle) and (Hit.Part = opSlot) then
  begin
    FMView.ListSlotAction(Hit.List, Hit.Slot, lsaOpen);
    Close;
    Exit;
  end;
  if Button <> mbLeft then
    Exit;
  { A press soon after a Shift + click (selecting, then dragging) is no
    double-click: it would copy the image there. }
  if (ssDouble in Shift) and ((ssShift in Shift)
    or (GetTickCount64 - FSelectClickMs < QWord(Max(100, FDoubleMs)) + 100)) then
    Exclude(Shift, ssDouble);
  if (ssDouble in Shift) and (Hit.Part = opHeader) then
  begin
    FPress.Part := opNone;
    RenameSortList(FMView, Hit.List);
    Exit;
  end;
  { A left double-click on a folder: the image copied there. }
  if (ssDouble in Shift) and (Hit.Part = opSlot) then
  begin
    FPress.Part := opNone;
    FMView.ListSlotAction(Hit.List, Hit.Slot, lsaCopy);
    FBox.Invalidate;
    Exit;
  end;
  FPress := Hit;
  FPressPt := Point(X, Y);
  FDragging := False;
  { The selection stays for now: this press may become the start of a
    two-button selection, or a drag of a selected folder. }
end;

procedure TListOverview.BoxMouseMove(Sender: TObject; Shift: TShiftState; X, Y: Integer);
var
  DX, DY: Integer;
  Was: Boolean;
  Hit: TOverviewHit;
begin
  FMouse := Point(X, Y);
  if FSweep then
  begin
    if (ssLeft in Shift) and (ssRight in Shift) then
    begin
      Hit := HitTest(X, Y);
      if (Hit.Part = opSlot) and ((FSelList < 0) or (Hit.List = FSelList))
        and not IsSelected(Hit.List, Hit.Slot) then
        SelectSlot(Hit.List, Hit.Slot, True, False);
    end;
    FBox.Invalidate;
    Exit;
  end;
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
    begin
      FDragging := True;
      { Dragging another folder (or a title): the selection goes. }
      if not ((FPress.Part = opSlot) and IsSelected(FPress.List, FPress.Slot)) then
        ClearSelection;
    end;
    if FDragging then
    begin
      DropTarget(X, Y);
      FIntent := DragIntent(X, Y);
      if FIntent <> diNone then
      begin
        FDropList := -1;          { no move mark: it would do something else }
        FDropSlot := -1;
      end;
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
  { Selecting with both buttons: over when both are up. }
  if FSweep then
  begin
    if not ((ssLeft in Shift) or (ssRight in Shift)) then
      FSweep := False;
    if (Button = mbLeft) and not (ssRight in Shift) then
      FSweep := False;
    if (Button = mbRight) and not (ssLeft in Shift) then
      FSweep := False;
    FPress.Part := opNone;
    FSelectClickMs := GetTickCount64;
    FBox.Invalidate;
    Exit;
  end;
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
    begin
      Hit := HitTest(FRightPt.X, FRightPt.Y);
      if Hit.Part = opSlot then
      begin
        { A folder: a second right click moves the image there; else its
          menu, once the double-click time is over (RightTick). }
        if FRightPending and (FRightTarget.Part = opSlot) and (FRightTarget.List = Hit.List)
          and (FRightTarget.Slot = Hit.Slot) then
        begin
          FRightTimer.Enabled := False;
          FRightPending := False;
          FMView.ListSlotAction(Hit.List, Hit.Slot, lsaMove);
          FBox.Invalidate;
        end
        else
        begin
          FRightTarget := Hit;
          FRightPending := True;
          FRightTimer.Enabled := False;
          FRightTimer.Interval := Max(100, FDoubleMs);
          FRightTimer.Enabled := True;
        end;
      end
      else
        OpenMenu(Hit.List, FBox.ClientToScreen(FRightPt));
    end;
    Exit;
  end;
  if Button <> mbLeft then
    Exit;
  if FDragging then
  begin
    case DragIntent(X, Y) of
      diSwipeOpen:
        begin
          Hit := FPress;
          ResetDrag;
          FMView.ListSlotAction(Hit.List, Hit.Slot, lsaOpen);
          Close;
        end;
      diFlickShow:
        begin
          Hit := FPress;
          ResetDrag;
          FMView.ShowSortList(Hit.List);
          Close;
        end;
    else
      begin
        DropTarget(X, Y);
        FinishDrag(ssCtrl in Shift);
      end;
    end;
    Exit;
  end;
  Hit := HitTest(X, Y);
  { Shift + click on a folder (Dec 24 2026): selected / not selected. }
  if (ssShift in Shift) and (FPress.Part = opSlot) and (Hit.Part = opSlot)
    and (Hit.List = FPress.List) and (Hit.Slot = FPress.Slot) then
  begin
    SelectSlot(Hit.List, Hit.Slot, True, True);
    FSelectClickMs := GetTickCount64;
    FPress.Part := opNone;
    Exit;
  end;
  { A plain click: the selection goes. }
  if not (ssShift in Shift) then
    ClearSelection;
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
    else if FSelFolders.Count > 0 then
    begin
      ClearSelection;
      ShowNote('nothing selected');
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
    { Dec 24 2026 (user): a new list as the next column. }
    Add('Add new sort list  (right of this one)', @MenuNewRightClick);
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

{ Dec 24 2026 (user): a new, empty list right of the column clicked,
  shown, named at once (as "New list"). }
procedure TListOverview.MenuNewRightClick(Sender: TObject);
begin
  if Folders.Rapid then
  begin
    ShowNote('Rapid sorting is on: no new list');
    Exit;
  end;
  if Folders.NewListAfter(FMenuList) then
  begin
    FMView.SortFoldersChanged;
    RenameSortList(FMView, Folders.ListIndex);
  end
  else
    ShowNote(Format('no new list: there are %d lists already', [MaxSortLists]));
end;

{ ---- TListPicker ---- }

const
  { Soft row colours (TColor = $BBGGRR), dark enough for light text;
    repeated when there are more lists. }
  PickerColors: array[0..7] of TColor = (
    $00684E3C,   { blue }
    $00466048,   { green }
    $00405A6E,   { ochre }
    $005E4466,   { violet }
    $00585A3A,   { teal }
    $0044466A,   { rust }
    $00664E5A,   { plum }
    $004E5E5E);  { olive grey }
  PickerOverviewColor = $00303030;

constructor TListPicker.CreateFor(AOwner: TComponent; AMView: TMView);
begin
  inherited CreateNew(AOwner);
  FMView := AMView;
  FScale := Max(1.0, Screen.PixelsPerInch / 96);
  FRowH := Sc(30);
  FPad := Sc(10);
  FHover := -1;
  BorderStyle := bsNone;
  FormStyle := fsStayOnTop;
  ShowInTaskBar := stNever;
  Color := $00100C0C;            { the side panel's (12, 12, 16) }
  KeyPreview := True;
  OnPaint := @PickerPaint;
  OnMouseMove := @PickerMouseMove;
  OnMouseUp := @PickerMouseUp;
  OnMouseLeave := @PickerMouseLeave;
  OnMouseWheel := @PickerWheel;
  OnKeyDown := @PickerKey;
  OnDeactivate := @PickerDeactivate;
end;

function TListPicker.Sc(AValue: Integer): Integer;
begin
  Result := Round(AValue * FScale);
end;

function TListPicker.VisibleRows: Integer;
begin
  Result := Max(1, ClientHeight div FRowH);
end;

function TListPicker.RowAt(AY: Integer): Integer;
begin
  Result := -1;
  if (AY < 0) or (AY >= ClientHeight) then
    Exit;
  Result := AY div FRowH + FFirst;
  if Result >= FRows then
    Result := -1;
end;

procedure TListPicker.ShowAt(ARightX, AY: Integer);
var
  Folders: TSortFolders;
  I, W, MaxH: Integer;
  R: TRect;
  Line: string;
begin
  Folders := FMView.Config.SortFolders;
  FRows := Folders.ListCount + 1;
  FFirst := 0;
  FHover := -1;
  { As see-through as the side panel ([View] PanelOpacity, %). }
  AlphaBlend := FMView.Config.PanelOpacity < 100;
  AlphaBlendValue := Round(255 * EnsureRange(FMView.Config.PanelOpacity, 20, 100) / 100);
  { Wide enough for the longest title. }
  Canvas.Font.Height := -Sc(14);
  Canvas.Font.Style := [fsBold];
  W := Sc(160);
  for I := 0 to Folders.ListCount - 1 do
  begin
    Line := IntToStr(I + 1) + '   ' + Folders.ListTitle(I) + '  *';
    W := Max(W, Canvas.TextWidth(Line) + 3 * FPad);
  end;
  W := Min(W, Sc(420));
  R := Screen.MonitorFromPoint(Point(ARightX, AY)).WorkareaRect;
  MaxH := Max(FRowH, ((R.Bottom - R.Top) div FRowH) * FRowH);
  SetBounds(ARightX - W, 0, W, Min(FRows * FRowH, MaxH));
  Top := EnsureRange(AY, R.Top, Max(R.Top, R.Bottom - Height));
  Left := Max(R.Left, Left);
  { The shown list in sight. }
  if Folders.ListIndex >= VisibleRows then
    FFirst := Folders.ListIndex - VisibleRows + 1;
  Show;
  SetFocus;
  Invalidate;
end;

procedure TListPicker.ClosePicker;
begin
  if not Visible then
    Exit;
  Hide;
  if Assigned(FOnClosed) then
    FOnClosed(Self);
end;

procedure TListPicker.PickerPaint(Sender: TObject);
var
  Folders: TSortFolders;
  I, Row, Y: Integer;
  R: TRect;
  C: TColor;
  Line: string;
begin
  Folders := FMView.Config.SortFolders;
  Canvas.Brush.Style := bsSolid;
  Canvas.Brush.Color := Color;
  Canvas.FillRect(ClientRect);
  Canvas.Font.Height := -Sc(14);
  for Row := FFirst to FRows - 1 do
  begin
    Y := (Row - FFirst) * FRowH;
    if Y >= ClientHeight then
      Break;
    R := Rect(0, Y, ClientWidth, Y + FRowH);
    if Row < Folders.ListCount then
      C := PickerColors[Row mod Length(PickerColors)]
    else
      C := PickerOverviewColor;
    if Row = FHover then
      { Lighter under the mouse. }
      C := RGBToColor(Min(255, Red(C) + 40), Min(255, Green(C) + 40), Min(255, Blue(C) + 40));
    Canvas.Brush.Color := C;
    Canvas.FillRect(Rect(R.Left, R.Top + 1, R.Right, R.Bottom - 1));
    Canvas.Brush.Style := bsClear;
    if Row < Folders.ListCount then
    begin
      I := Row;
      { The shown list: a bright bar at the left, bold. }
      if I = Folders.ListIndex then
      begin
        Canvas.Brush.Style := bsSolid;
        Canvas.Brush.Color := $0040C8FF;
        Canvas.FillRect(Rect(R.Left, R.Top + 1, R.Left + Sc(4), R.Bottom - 1));
        Canvas.Brush.Style := bsClear;
        Canvas.Font.Style := [fsBold];
      end
      else
        Canvas.Font.Style := [];
      Canvas.Font.Color := $00EBEBEB;
      Line := IntToStr(I + 1) + '   ' + Folders.ListTitle(I);
      Canvas.TextRect(Rect(R.Left + FPad, R.Top, R.Right - FPad, R.Bottom), R.Left + FPad,
        R.Top + (FRowH - Canvas.TextHeight('Ag')) div 2, Line);
      { Dynamic: the side panel's red star. }
      if Folders.ListDynamic(I) then
      begin
        Canvas.Font.Color := $005A5AFF;
        Canvas.TextOut(Min(R.Right - FPad - Canvas.TextWidth('*'),
          R.Left + FPad + Canvas.TextWidth(Line) + Sc(6)),
          R.Top + (FRowH - Canvas.TextHeight('Ag')) div 2, '*');
      end;
    end
    else
    begin
      Canvas.Font.Style := [];
      Canvas.Font.Color := $00B0B0B0;
      Canvas.TextOut(R.Left + FPad, R.Top + (FRowH - Canvas.TextHeight('Ag')) div 2,
        'All folder lists ...');
    end;
    Canvas.Brush.Style := bsSolid;
  end;
end;

procedure TListPicker.PickerMouseMove(Sender: TObject; Shift: TShiftState; X, Y: Integer);
var
  Row: Integer;
begin
  Row := RowAt(Y);
  if Row <> FHover then
  begin
    FHover := Row;
    Invalidate;
  end;
end;

procedure TListPicker.PickerMouseLeave(Sender: TObject);
begin
  if FHover <> -1 then
  begin
    FHover := -1;
    Invalidate;
  end;
end;

procedure TListPicker.PickerMouseUp(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
var
  Row: Integer;
begin
  if Button <> mbLeft then
  begin
    ClosePicker;
    Exit;
  end;
  Row := RowAt(Y);
  if Row < 0 then
    Exit;
  ClosePicker;
  if Row < FMView.Config.SortFolders.ListCount then
    FMView.ShowSortList(Row)
  else if Assigned(FOnOverview) then
    FOnOverview(Self);
end;

procedure TListPicker.PickerWheel(Sender: TObject; Shift: TShiftState;
  WheelDelta: Integer; MousePos: TPoint; var Handled: Boolean);
begin
  Handled := True;
  FFirst := EnsureRange(FFirst - Sign(WheelDelta), 0, Max(0, FRows - VisibleRows));
  FHover := RowAt(ScreenToClient(Mouse.CursorPos).Y);
  Invalidate;
end;

procedure TListPicker.PickerKey(Sender: TObject; var Key: Word; Shift: TShiftState);
begin
  if Key = VK_ESCAPE then
  begin
    Key := 0;
    ClosePicker;
  end;
end;

procedure TListPicker.PickerDeactivate(Sender: TObject);
begin
  { A click elsewhere: gone. }
  ClosePicker;
end;

{ ---- public ---- }

procedure TListOverview.Changed;
begin
  if not Visible then
    Exit;
  SyncScroll;
  FBox.Invalidate;
end;

procedure TListOverview.ShowOverview(ACenter: Boolean);
var
  X, T: Integer;
  R: TRect;
begin
  { See-through ([Sort] manager_transparency, %; read each time). }
  T := EnsureRange(FMView.Config.ManagerTransparency, 0, 80);
  AlphaBlend := T > 0;
  AlphaBlendValue := Round(255 * (100 - T) / 100);
  { Full screen: in the middle of that screen. }
  if ACenter and (Owner is TCustomForm) and (TCustomForm(Owner).Monitor <> nil) then
  begin
    R := TCustomForm(Owner).Monitor.BoundsRect;
    Left := R.Left + (R.Right - R.Left - Width) div 2;
    Top := R.Top + (R.Bottom - R.Top - Height) div 2;
  end;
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
