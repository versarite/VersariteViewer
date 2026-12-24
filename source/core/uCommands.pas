unit uCommands;

{
  Unit: uCommands

  Purpose
  -------
  Everything the user can make MView do is a TCommand (spec §2.3,
  §9.1). Keyboard, mouse, gestures and later the scripting language
  only produce commands; TMView carries them out.

  Some commands carry values (TCommandArgs): where the mouse is, how
  far it moved, how many wheel notches. The mouse language (Phase F)
  will produce the same commands with the same values.

  Owns
  ----
  - Nothing: type declarations, the NoArgs constant and CommandArgs.

  Knows
  -----
  - Nothing else.

  Responsibilities
  ----------------
  - Declare TCommand, the full list of commands (navigation, view,
    window, images, mouse language feedback, debugging, planned).
  - Declare TCommandArgs, and CommandArgs / NoArgs to build one.
  - Declare TInputMode (what the wheel does while a mode is on) and
    TCommandEvent, the event through which input hands on commands.

  Does NOT
  --------
  - Carry out commands. See TMView.Execute.
  - Turn keys or mouse input into commands (uMouseEngine).

  Threads
  -------
  No state and no running code apart from CommandArgs, which is safe
  on any thread.

  Uses (MView units)
  ------------------
  None: depends only on the libraries below.

  Used by
  -------
  uGLMediaView, uInputHandler, uMView, uMainForm, uMediaView,
  uMouseEngine, uMousePage, uRenderer
}

{$mode ObjFPC}{$H+}

interface

type
  TCommand = (
    cmdNone,

    { Navigation }
    cmdNextImage,
    cmdPreviousImage,
    cmdNextDirectory,
    cmdPreviousDirectory,
    cmdToggleSortMode,
    cmdSortByDate,
    cmdSortByName,
    { Day 31 (user): random order, kept as it is when it is random already
      (a zone set to "random"; the menu's entry shuffles again). }
    cmdSortRandomKeep,
    { Day 40 (user): the order last chosen from the context menu in this
      zone (Value = Ord(TMouseZone); a zone set to "context menu"). }
    cmdSortForZone,
    cmdParentDirectory,  { browse from the parent of the opened folder }
    cmdRescan,

    { View }
    cmdZoomIn,
    cmdZoomOut,
    cmdFitToScreen,
    cmdOriginalSize,
    cmdRotateLeft,
    cmdRotateRight,

    { View, with values (TCommandArgs) }
    cmdZoomAt,           { X, Y: fixed point on screen; Value: wheel notches (+ = in) }
    cmdPanBy,            { X, Y: movement in screen pixels }
    cmdRotateBy,         { Value: degrees, + = clockwise }
    cmdToggleFit,        { fit <-> 100 % (centred in the window; X, Y not used) }
    cmdOriginalSizeAt,   { 100 %, centred in the window (X, Y not used) }
    cmdInputMode,        { Value: Ord(TInputMode); only shown on screen }

    { Window }
    cmdToggleInfo,
    cmdToggleDiagnostics,
    cmdToggleFullscreen,
    cmdShowMenu,         { X, Y: where (surface pixels); the form shows it }
    cmdBack,             { leave edit mode, else exit }
    cmdExit,

    { Images }
    cmdPaste,            { the clipboard's image is shown, can be saved }
    cmdCopyImage,        { the image, at its own resolution, to the clipboard (Day 25) }
    cmdSaveImage,        { the image as PNG into the save folder }
    cmdEditMode,         { edit mode on / off: left drag selects an area }
    cmdEditModeOn,
    cmdEditModeOff,
    cmdCropSelection,    { the selected area becomes the image shown (can be saved) }
    cmdDragStart,        { X, Y: where a left-button drag started (surface pixels) }
    cmdDragPoint,        { X, Y: where the drag is now (with every cmdPanBy) }

    { Mouse language feedback (Phase F) }
    cmdShowZone,         { Value: Ord(TMouseZone): show the zone's name }
    cmdGesturePreview,   { X: Ord(TMouseZone); Value: Ord(TMouseEvent) + 1, 0 = none }

    { Sorting into folders (Phase G) }
    cmdSortPanel,        { open the sort panel (else the edge opens it) }
    cmdDeleteImage,      { move the image into the deleted-files folder }
    cmdUndo,             { take back the last copy / move / delete }
    cmdRedo,             { the image Undo took back, again (Dec 23 2026) }
    cmdSideBySide,       { MView left, Total Commander right (the form does it);
                           Value 1 (1.4): side by side, both back to the halves }

    { Looking closer (Phase H) }
    cmdFilterPanel,      { open / close the filter panel (else the left edge opens it) }
    cmdLockFilters,      { "Lock filters" on / off: keep them for the next images }
    cmdResetFilters,     { all filters back to neutral }
    cmdAutoLevels,       { black / white point from the histogram, once }
    cmdAutoLevelsMode,   { Auto for every image on / off }
    cmdApplyFilters,     { a new image with the filters applied (like Crop) }
    cmdResizeToShown,    { a new image at the size shown on screen (like Crop) }

    { Debugging }
    cmdSaveDebug,        { the decoded image and a picture of the window }

    { Looking closer (Phase H): the magnifier on / off }
    cmdMagnifier,

    { Rapid Selection (Day 27, testers): on / off; a digit key moves the
      image into its folder (Value: the digit 0 .. 9). }
    cmdRapidSelection,
    cmdRapidKey,

    { The preview strip (Day 27, testers): Value 0 = open / close (a
      command), 1 = opened by the mouse resting at the top edge. }
    cmdPreviewStrip,

    { The Total Commander dir preview's time per image (1.1, user): Value
      +1 = longer, -1 = shorter, by [Sort] DirPreviewStepMs. }
    cmdDirPreviewDelay,

    { [Sort] TCSlideShowMode on / off (Day 29, user): the dir preview keeps
      playing with the viewer in front. }
    cmdTCSlideShow,

    { Day 29 (user): the Total Commander dir preview on / off (as the
      menu), and the slide show of the current folder on / off. }
    cmdDirPreviewOnOff,
    cmdSlideShow,

    { 1.3 (user): "Open file ..." - a file dialog (the form shows it). }
    cmdOpenFile,

    { 1.4 (user, Double Commander's cm_RemoteSendFolderToInactive): this
      image's folder into the file manager's inactive panel. }
    cmdFolderToFM,
    { 1.4 (user, cm_RemoteCreateSortFromSubdirs): a new folder list of the
      first-level subfolders of the folder under the file manager's
      cursor; Value 1: that folder itself first. }
    cmdSortFromSubdirs
  );

  TCommandArgs = record
    X: Double;
    Y: Double;
    Value: Double;
  end;

  { What the mouse wheel does while a mode is switched on (ZoomMode /
    RotateMode in the mouse profile); imBrowse = the profile decides. }
  TInputMode = (imBrowse, imZoom, imRotate);

  TCommandEvent = procedure(Sender: TObject; ACommand: TCommand;
    const AArgs: TCommandArgs) of object;

  { Mouse input offered to something drawn over the image (the sort
    panel, Phase G) before the mouse engine sees it. The handler returns
    True if it took the event (for a press: the release goes to it too,
    and the engine sees neither). Moves are offered too (hover, the
    edge timer); omLeave: the mouse left the view. ADouble: the second
    press of a double-click. }
  TOverlayMouseKind = (omDown, omMove, omUp, omWheel, omLeave);
  TOverlayButton = (obLeft, obRight, obMiddle, obOther);
  TOverlayMouseEvent = function(AKind: TOverlayMouseKind; AButton: TOverlayButton;
    AX, AY, AWheel: Integer; AButtonDown, ADouble: Boolean): Boolean of object;

function CommandArgs(AX: Double = 0; AY: Double = 0; AValue: Double = 0): TCommandArgs;

const
  NoArgs: TCommandArgs = (X: 0; Y: 0; Value: 0);

implementation

function CommandArgs(AX: Double; AY: Double; AValue: Double): TCommandArgs;
begin
  Result.X := AX;
  Result.Y := AY;
  Result.Value := AValue;
end;

end.
