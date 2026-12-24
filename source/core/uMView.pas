unit uMView;

{
  Unit: uMView

  Purpose
  -------
  Central application controller. TMView represents the application;
  the Windows GUI is represented by TMainForm (spec §4.1).

  Owns
  ----
  TConfig, TNavigator, TMediaLoader, TImageCache, TJobScheduler,
  TDirectoryScanner, TRenderer, and the current IDecodedImage.
  In detail:
  - FConfig (TConfig): loaded in Initialize, saved in the destructor.
  - FNavigator, FMediaLoader, FCache, FScheduler (with its decode
    workers), FScanner (the scanner thread).
  - FRenderer: a TCpuRenderer from the start, so it is never nil;
    replaced by the one the form attaches (AttachView), which is then
    owned here too.
  - FMouseProfile (TMouseProfile): the mouse profile file, read in
    Initialize (the surfaces get a copy).
  - FAbandonedScanners: scanners stuck in the file system, never
    freed (only the list is).
  - FSaveThread (TImageSaveThread): a "Save image" in progress.
  - Animation playback: FAnimTimer (TTimer), FAnimCursor, FAnimClock.
  - 3D models (1.3, .stl): FStlSection (their controls in the filter
    panel, owned by uExtensions' registry), FStlTimer; the rotate mode
    turns a model (StlTurn) instead of the picture, a left drag turns
    and tilts it (StlOrbit) instead of moving the picture; every change is
    drawn again (RenderStlImage), quickly at once, sharp a moment
    later.
  - The lists FNoRoom and FNoPreview (TStringList).
  - Sorting (Phase G): FPanel (TSortPanel, the panel at the right
    edge), FMover (TFileMover, its worker thread; made at the first
    copy / move / delete), the undo list FUndo (up to 50 entries) and
    FMoves (moves under way). The file sorting.log next to MView.exe
    (the mover appends to it).
  - Stage 2: FIcons (TSortIcons: the buttons' icons and the missing-
    folder check, read on its own thread when the panel opens), the
    making of an icon from the image (MakeIconFromImage, written by the
    mover), sorting a pasted or cropped image (saved into the folder by
    the save thread), a swipe / wheel click into a slot's folder, and
    the paste from the settings screen (StartWithPaste).
  - Looking closer (Phase H): FFilterPanel (TFilterPanel, the panel at
    the left edge) and the display filters FFilters, handed to the
    renderer. Unlocked, a new image starts unfiltered; "Lock filters"
    keeps them. A crop keeps them (the same image, closer).
  - The files startup.csv and timing.csv next to MView.exe (appended
    to with [Debug] TimingLog=1). It also writes the mouse profile
    file with the built-in profile if it isn't there yet.
  If a decode worker is stuck (abandoned), the scheduler and the
  media loader are not freed at the end: the worker may still use
  them.

  Knows
  -----
  The drawing surface (TMediaView or TGLMediaView, to ask for a
  repaint). The renderer (TCpuRenderer or TGLRenderer) is owned here;
  the form chooses which one (AttachView).
  - OnExitRequest, OnToggleFullscreen, OnSettingsRequest: the form's
    handlers for window actions.
  - The global IOGate (uIOGate), released at shutdown so the scanner
    doesn't wait.
  - The clipboard (paste) and the save folder of TConfig.
  - TConfig.SortFolders (the slots, changed by the form's slot menu or
    a drop), SortEdgeDelayMs, SortPinned, DeletedFilesFolder.
  - OnSortMenu: the form's slot menu.

  Responsibilities
  ----------------
  - Create the subsystems, and shut them down in the right order
    (spec §5.8).
  - Carry out commands (Execute).
  - Start up from the command line or the last session (spec §11).
  - Connect navigation, cache, scheduler, scanner and renderer.
  - Decide what should be decoded (UpdateWanted), switch Browse /
    Skim, and allow the Full quality after RefineDelayMs.
  - Put results into the cache and on screen; play animations.
  - Watch for stuck reads (workers and scanner) and replace them.
  - Info and diagnostics lines, timing.csv and startup.csv.
  - Paste from the clipboard, edit mode (selection, crop), save the
    image (on a save thread), sort order, parent folder.
  - Show the zone name and the gesture preview of the mouse language
    (only with the diagnostics line on).
  - Sorting (Phase G, G1): the panel's mouse (hover, edge opening, the
    wheel scrolls, left click on a button = copy, right click = move,
    pin, bottom line = undo); copy / move / delete on the mover's
    thread; a moved or deleted image leaves the lists at once and the
    next one shows (back if the move fails); a copy or move into a
    browsed folder shows up there; Undo (a copy goes into the
    deleted-files folder, a moved or deleted file back to its folder).
    Nothing is ever really deleted and nothing overwritten (_1).
  - Keep the settings that change while viewing (info line,
    diagnostics line, sort mode, last folder and file) and save them
    first on shutdown.

  Does NOT
  --------
  - Draw, decode or scan directories itself.
  - Handle raw input.
  - Depend on the form. Window actions (exit, fullscreen) are
    requested through events that the form connects.
  - Show the menu (the main form does, on cmdShowMenu), nor the slot
    menu or folder dialogs (the form, through OnSortMenu).
  - Touch the disk for sorting on the window thread (the mover does;
    only SortStartFolder checks a few folders, when a dialog opens).

  Threads
  -------
  UI thread. Results from the decode workers (HandleImageReady) and
  the scanner thread (HandleStartReady, HandleTreeReady) arrive
  through TThread.Queue and so also run on the UI thread;
  PumpDeliveries (the form's 50 ms timer) picks up any that wait
  (CheckSynchronize). The save thread only writes its file; its
  result is read in PumpDeliveries once it has finished. The
  animation runs on a UI-thread TTimer. The file mover's results
  arrive through TThread.Queue as well (HandleFileJobDone). No locks of
  its own.

  Uses (MView units)
  ------------------
  interface:      uTypes, uCommands, uConfig, uDirectoryTree,
                  uNavigator, uDecodedImage, uMediaLoader,
                  uImageCache, uJobScheduler, uDirectoryScanner,
                  uRenderer, uAnimation, uMouseProfile, uJobQueue,
                  uIOGate, uMemoryGuard, uImageSaver, uStopwatch,
                  uSortFolders, uSortPanel, uFileMover, uFilters,
                  uFilterImage, uFilterPanel, uFileManager, uImageFormats
  implementation: uMouseEngine, uIconFile, uExtensions
                  (the edition's layers: repaint, mouse)
  Libraries:      Classes, SysUtils, Math, Controls, ExtCtrls,
                  Graphics, Clipbrd, BGRABitmap, BGRABitmapTypes,
                  Forms (implementation: Screen, for the DPI)

  Used by
  -------
  uMainForm

  Flow (Phase C)
  --------------
  Navigation changes the current file at once (UI thread, cheap).
  ShowCurrent shows it from the cache if it is there; otherwise the
  previous image stays on screen and the info line says "loading".

  Either way UpdateWanted then tells the scheduler what should exist
  (the wanted set, spec §5.3):
    - the current image at Preview quality (its EXIF thumbnail, P0),
      if nothing is cached and the file may have one;
    - the current image at Screen quality (P0), unless only a preview
      is wanted (Skim);
    - the current image at Full quality (P1), once Screen is there
      and the image has been shown for RefineDelayMs (or the user
      zoomed in / chose 100 %);
    - previews of the next PreviewAhead images (P2): tiny and read
      from the start of the file only;
    - PreloadCount images ahead in the direction of travel (P2) and
      PreloadBehind images behind (P3), at Screen quality.
  The same list, current first, is the cache's eviction window.

  Browse and Skim (Phase E, spec §6)
  ----------------------------------
  An average of SkimRate or more images per second over the last
  SkimEnterMs switches to Skim (short pauses don't reset it): only
  previews are wanted (the current one and those ahead), no Screen or
  Full decodes, no Screen preloads. Files
  without a preview still get a Screen decode, which the next step
  cancels. SkimExitMs without navigation (checked in PumpDeliveries)
  switches back to Browse: the Screen version of the image the user
  stopped at is decoded at once, Full after RefineDelayMs as usual.
  So holding the wheel never queues up work, and the disk only reads
  file headers while skimming.

  Every result (HandleImageReady) goes into the cache. If it is the
  current file it goes on screen: a new image resets the view, a
  better version of the one shown (Screen -> Full) keeps zoom and pan.
  Then UpdateWanted runs again, because the cache has changed.

  The directory tree comes from the scanner thread (HandleTreeReady).
  Until then, browsing works inside the start folder.

  Animated GIF (Day 19, spec §8.7): the Screen quality of a GIF is its
  first frame, Full has every frame (after the usual RefineDelayMs
  pause). When an image with frames is displayed, a UI-thread timer
  plays it: TFrameClock says which frame is due, the animation's
  cursor builds it, and it goes to the renderer as the same image in
  a new version (the view stays). Not while skimming; stops when
  another image is displayed. Plays as often as the file says (loop
  extension; without one: once), then stays on the last frame.

  Measurements (spec §12)
  -----------------------
  A navigation command records its time (FCommandMs). When the image
  is handed to the renderer, the renderer measures the latency up to
  its first paint and reports it through OnImagePainted. The
  diagnostics line (D key, [Debug] ShowFPS) shows decode, screen copy,
  cache, latency and paint times; [Debug] TimingLog=1 writes one line
  per displayed image to timing.csv next to MView.exe (width and height
  are those of the original image; quality says which version was
  shown first).

  Disk trouble (Day 19)
  ---------------------
  The UI thread never reads the disk for images or folders (it only
  reads and writes its own small files: MView.ini, Default.mouse,
  timing.csv, startup.csv): the
  scanner resolves what to open and lists every folder (OpenMedia ->
  HandleStartReady -> HandleTreeReady), the navigator works on those
  lists only (ReadsDisk = False), and the cache is asked by file name
  (GetByName), not by a key read from the disk. A failing or hung
  disk can therefore only stall a worker or the scanner:
  - a decode worker that hasn't come back for StuckReadMs is abandoned
    and replaced (TJobScheduler.CheckStuck); its file gets an error
    placeholder "Disk not responding" and browsing goes on;
  - a scanner that hangs is replaced when the user opens something
    else; meanwhile the info line says the disk isn't responding.
  Opening (and F5) clears the cache: the new lists may name other file
  versions.

  Delivery safety net
  -------------------
  Results from the worker and scanner threads arrive through
  TThread.Queue; the LCL runs them when the main thread wakes up. When
  a wake-up gets lost (seen after fast scrolling through large images:
  the name of the new image showed, its picture never came until the
  next key press), the result waits in the queue. The form therefore
  calls PumpDeliveries on a short timer; it runs whatever is waiting.
  The diagnostics line counts these late pickups ("timer pickups").
}

{$mode ObjFPC}{$H+}

interface

uses
  Classes,
  SysUtils,
  Math,
  uTypes,
  uCommands,
  uExifRotate,
  uConfig,
  uDirectoryTree,
  uNavigator,
  uDecodedImage,
  uMediaLoader,
  uImageCache,
  uJobScheduler,
  uDirectoryScanner,
  uRenderer,
  Controls,
  ExtCtrls,
  Graphics,
  Clipbrd,
  BGRABitmap,
  BGRABitmapTypes,
  uAnimation,
  uMouseProfile,
  uJobQueue,
  uIOGate,
  uMemoryGuard,
  uImageSaver,
  uStopwatch,
  uSortFolders,
  uSortPanel,
  uPreviewStrip,
  uFolderThumbs,
  uSortIcons,
  uContainers,
  uContainerThumbs,
  uDirectoryImages,
  uFileMover,
  uFilters,
  uFilterImage,
  uFilterPanel,
  uFileManager,
  uDirPeek,
  uExifOrientation,
  uImageFormats,
  uStlModel,
  uStlPanel,
  uGifJoin,
  uTutorView,    { tutor mode (Dec 4 2026) }
  uArchiveBar,   { Archive mode (Dec 23 2026) }
  uArchiveFolder,
  uExtensions;   { TBurnInMap (1.1: the figure source) }

type

  { Sorting (Phase G): one copy / move / delete that can be taken back. }
  TUndoEntry = record
    Id: Integer;
    Kind: TFileJobKind;      { fjSort or fjDelete }
    Action: TFileAction;     { faCopy: a copy was made; faMove: the file went }
    Original: string;        { where the file was (is, for a copy) }
    Placed: string;          { the copy, or where the file went }
    Caption: string;         { the slot's name, or 'deleted files' }
    Pending: Boolean;        { its undo is under way }
    Stamp: Int64;            { uExtensions' NextUndoStamp: against the edition's undo (Day 28) }
  end;

  { Day 31 (user): an edition's image shown in place of another (Fiji's
    result, ShowEditionImage) can be taken back by Undo: what was shown
    before comes back - the file (Prev = nil) or the earlier unsaved image
    (a crop, a frame, Fiji's previous result). }
  TImageUndoEntry = record
    Stamp: Int64;
    Shown: IDecodedImage;    { the image it put on screen }
    Prev: IDecodedImage;     { what was there; nil = the current file }
    PrevTitle, PrevPrefix, PrevSavedAs: string;
    Caption: string;
    { For Redo (Dec 23 2026): the shown image's title, file name start
      and saved name; the file current then (Prev nil: Redo only from
      it); the filters kept across (a crop, a resize). }
    ShownTitle, ShownPrefix, ShownSavedAs: string;
    BaseFile: string;
    KeepFilters: Boolean;
  end;

  { A move under way: the file left the lists at once; if the move
    fails it comes back. }
  TMoveUnderWay = record
    JobId: Integer;
    Source: string;
    Key: TImageKey;          { its size and date, as listed }
    FollowedBy: string;      { the file current after it left }
  end;

  { The panel's "..." corner of slot ASlot, or its "+" (ASlot = -1):
    the form shows the folder menu / dialog at AScreen. }
  TSortMenuEvent = procedure(ASlot: Integer; const AScreen: TPoint) of object;

  { A folder in the list overview, as on the side panel (Dec 16 2026):
    copy / move the image there, go into it, its menu. }
  TListSlotAction = (lsaCopy, lsaMove, lsaOpen, lsaMenu);
  { 1.4 (Day 40): run a mouse / key action by its name; False: unknown. }
  TNamedActionEvent = function(const AName: string): Boolean of object;


  TMView = class(TObject)
  private
    FConfig: TConfig;
    FNavigator: TNavigator;
    FMediaLoader: TMediaLoader;
    FCache: TImageCache;
    FScheduler: TJobScheduler;
    FScanner: TDirectoryScanner;
    FRenderer: TRenderer;
    FSurface: TWinControl;
    FCurrentImage: IDecodedImage;

    FScanGeneration: Cardinal;   { latest scanner request }
    FAbandonedScanners: TFPList; { stuck scanners, never freed }
    FScannerReplacements: Integer;
    FScannerNoteShown: Boolean;
    { A damaged ini was restored (1.1): said once the first image is up
      (FIniNoteAtMs), so the start's own messages don't cover it. }
    FIniNote: string;
    FIniNoteWarns: Boolean;
    FIniNoteAtMs: Double;
    FLastStuckCheckMs: Double;
    FPendingFile: string;        { requested, not yet delivered }
    FPreviewWidth: Integer;      { screen size, for the worker's copy }
    FPreviewHeight: Integer;

    { Measurements }
    FCommandMs: Double;          { NowMs of the last navigation; 0 = used }
    FLastWasHit: Boolean;        { current image came from the cache }
    FDirection: Integer;         { +1 forward, -1 backward (preloading) }
    FTypicalBytes: Int64;        { size of a recent preloaded image }
    FNoRoom: TStringList;        { preloads that didn't fit, this step }
    FTimerPickups: Integer;      { deliveries that only the timer found }

    { Phase E: previews and Skim mode. }
    FNoPreview: TStringList;     { files known to have no preview }
    FSkim: Boolean;
    FLastNavMs: Double;          { NowMs of the last navigation step; 0 = none }
    FStepTimes: array[0..63] of Double;   { NowMs of the latest steps (ring) }
    FStepHead: Integer;          { next slot to write }
    FStepCount: Integer;         { slots in use }

    { Debugging: "Save current image" (context menu). }
    FSaveThread: TImageSaveThread;
    FStatusNote: string;         { shown at the end of the info line }
    FStatusUntilMs: Double;      { 0 = until replaced }
    FViewNote: string;           { window picture result, while the image is still saving }

    { Mouse language (Phase F): the profile (Default.mouse), and until
      when the zone's name stays on screen. }
    FMouseProfile: TMouseProfile;
    FZoneLabelUntilMs: Double;

    { An image pasted from the clipboard is shown instead of the
      current file until the next step (Day 19). }
    FShowingPaste: Boolean;      { a pasted or cropped image is shown }
    FPasteSavedAs: string;
    FSavingPaste: Boolean;
    FScratchTitle: string;       { 'Clipboard image', 'Cropped from x.jpg' }
    FCopyWanted: string;         { copy this file once its full image is there (Day 25) }
    FScratchPrefix: string;      { file name start when saved }
    { The leave-guard (Day 29): when a step away from an unsaved image was
      held back first, and the last one held back (NowMs; 0 = none). }
    FGuardFirstMs: Double;
    FGuardLastMs: Double;
    FSaveAsDir: string;          { "Save image as": the folder last chosen (session) }

    { Edit mode: left drag selects an area of the image, which "Crop
      selection" makes the image shown. The anchor is where the drag
      started, in original image pixels. }
    FEditMode: Boolean;
    FSelAnchorX, FSelAnchorY: Double;
    FSelAnchorValid: Boolean;
    FSelAngle: Double;           { the selection's turn (Day 26), from its start }
    { A selection being dragged, and its drag just ended (Day 26, user:
      Auto for every image re-levels on the mouse up, not live). }
    FSelDragging: Boolean;
    FSelDragDone: Boolean;
    { The aiming loupe (Day 28, user: "rest to show"): an edition's tool
      aims (its last word, OnAimLoupe), the point aimed at (the loupe's
      middle, surface pixels), where the mouse came to rest and when,
      its last move (for its speed), armed (a rest may show it: the
      mouse moved since it last went), a button down, and when it goes
      (1 s after the release; 0 = not set). }
    FAimTool: Boolean;
    FAimTX, FAimTY: Double;
    FAimRestX, FAimRestY: Double;
    FAimRestTick: QWord;
    FAimMoveX, FAimMoveY: Double;
    FAimMoveTick: QWord;
    FAimArmed: Boolean;
    FAimDown: Boolean;
    FAimHideAt: QWord;

    { Start-up measurement (startup.csv). }
    FStartupWindowMs: Double;
    FStartupViewReadyMs: Double;
    FStartupViewSetupMs: Double;
    FStartupLogged: Boolean;

    { Full quality of the current image only after a pause (or zoom). }
    FShownFile: string;          { current file the pause is timed for }
    FShownSinceMs: Double;       { NowMs when it became current }
    FFullAllowed: Boolean;       { the pause is over, or the user zoomed }

    { Window size changed: quick views are remade once it is stable. }
    FSizeChanged: Boolean;
    FSizeChangedMs: Double;

    { Skipping undecodable files (PlaceholderForBadImages = 0) }
    FLastStep: TCommand;
    FSkipCount: Integer;
    FSkipStartFile: string;

    { Files deleted or moved by another program (Dec 15 2026, user: DC /
      TC deletes left "not found" entries). No watching: a file found
      missing when it is loaded is dropped from the lists, the step goes
      on, and the folders are scanned again once, in the background.
      FMissingCount: dropped since the last refresh; FMissingRescan: a
      refresh asked for and its tree not back yet (FMissingRescanMs: when);
      FQuietRescan: that refresh's start is still to come (no "opening"
      message, the current image stays). }
    FMissingCount: Integer;
    { "Make icon from this image" (Dec 15 2026): the folder (on disk) the
      icon being written is for; its buttons take it (HandleIconWritten). }
    FIconForFolder: string;
    FMissingRescan: Boolean;
    FMissingRescanMs: Double;
    FQuietRescan: Boolean;

    FOnExitRequest: TNotifyEvent;
    FOnToggleFullscreen: TNotifyEvent;
    FOnSettingsRequest: TNotifyEvent;

    { Animation playback (Day 19, spec §8.7): the image playing, the
      cursor that builds its frames, the clock that says which frame is
      due, and a UI-thread timer. }
    FAnimImage: IDecodedImage;
    FAnimCursor: TAnimationCursor;
    FAnimClock: TFrameClock;
    FAnimTimer: TTimer;

    { Sorting (Phase G, G1): the panel at the right edge, the file mover
      (made at the first copy / move / delete: nothing at start-up), the
      undo list (newest last) and the moves under way. }
    FPanel: TSortPanel;
    { The preview strip (Day 27, testers) and its thumbnails' thread;
      FStripKey: the folder / count the strip's list was made from;
      FStripPress: the file pressed on (-1 = none). }
    FStrip: TPreviewStrip;
    { [View] PreviewStrip (1.1): the pinned strip of the last session was
      opened again (with the first image). }
    FStripRestored: Boolean;
    FStripThumbs: TFolderThumbs;
    FStripKey: string;
    FStripPress: Integer;
    { 1.4: the folder whose strip thumbnails were asked for ahead (the
      strip hidden): folder | count | sort order. }
    FStripPreloadKey: string;
    { 1.4: the folder last shown in the file manager by a sort button,
      and when (ShowSortFolderInFM). }
    FFMShownFolder: string;
    FFMShownMs: Double;
    FMover: TFileMover;
    FUndo: array of TUndoEntry;
    FImageUndo: array of TImageUndoEntry;
    { What Undo took back, newest last (Dec 23 2026: Redo, to compare an
      image before and after a treatment). A new treatment clears it. }
    FImageRedo: array of TImageUndoEntry;
    { Archive mode (Dec 23 2026, user): a series of images noted while
      browsing, then moved / copied into a new numbered folder in
      ArchiveDir (Double Commander makes it). }
    FArchiveOn: Boolean;          { the mode (its bar shown) }
    FArchiveCopy: Boolean;        { Copy instead of Move }
    FArchiveSelecting: Boolean;   { On: each image shown is noted }
    FArchivePaused: Boolean;
    { Dec 24 2026 (user): the trail of the images shown since On, in the
      order seen; Objects <> nil = noted (not during Pause). Going back
      to an image of it drops the ones after it: the series always ends
      at the image on screen. }
    FArchiveList: TStringList;
    FArchiveIds: array of Integer;   { the jobs of the last Off still running }
    FArchiveFolder: string;
    FArchiveTime: TArchiveTime;
    FArchiveDone, FArchiveFailed: Integer;
    FArchiveVerb: string;
    FArchiveNote: string;         { said when the refresh after it is done }
    FNextUndoId: Integer;
    FNextJobId: Integer;
    FJobsInFlight: Integer;      { copies / moves / deletes not reported yet }
    FMoves: array of TMoveUnderWay;
    FPanelPress: TPanelHit;      { where a button went down on the panel }
    FPanelPressX, FPanelPressY: Integer;
    FPanelReserve: Integer;          { room left under the sort panel for the badge }
    { 1.4 (Day 40, user): no file manager traffic while the sort panel is
      clicked (each question to Double Commander holds the window for a
      moment: a double-click's second click came too late, a press and
      release were read as a swipe). Until then; and the folder a click
      shows in the file manager, sent once that is over. }
    FPanelQuietUntil: Double;
    FFMShowSlot: Integer;
    { Copy / move need a double click on a button (user, Day 21: single
      clicks sorted too easily): the first click of the pair. }
    FSlotClickSlot: Integer;     { -1 = none }
    FSlotClickButton: TOverlayButton;
    FSlotClickMs: Double;
    FSlotClickX, FSlotClickY: Integer;
    FDoubleClickMs: Integer;
    { A pasted or cropped image being saved into a sort folder (Day 21):
      its slot (-1 = none) and whether it was a "move". }
    FSortSaveSlot: Integer;
    FSortSaveImage: IDecodedImage;   { ... the image (shown again if a "move" failed) }
    FSortSaveTitle, FSortSavePrefix: string;
    FSortSaveMove: Boolean;
    { Pasted from the settings screen: the last session opens behind it
      without replacing it. }
    FKeepScratch: Boolean;
    { Climbing (Day 22, [Navigation] ClimbUp): the step that ran into the
      end of the tree, done again once the parent's tree has arrived. }
    FClimbing: Boolean;
    { The next OpenMedia without subfolders (Start with AFlat: MView's own
      folder or the welcome picture, Day 24). }
    FOpenFlat: Boolean;
    FClimbStep: TCommand;
    FClimbGeneration: Cardinal;
    FClimbSinceMs: Double;
    { 1.1 (user): a climb out of a folder without images (no image to
      come back to): the step starts from this folder in the larger
      tree, not from its top. '' = from the current image. }
    FClimbFrom: string;
    FPanelPressButton: TOverlayButton;
    { The layer (uExtensions' TOverlayLayer) that took a button press: it
      alone gets the release, wherever it is (M0). }
    FLayerCapture: TObject;
    { Containers in the side panel (M2c; the microscopy edition only):
      the one the wheel is in (transient, Day 25; '' = none), the
      thumbnail maker and its results (virtual name -> TThumbPair). }
    FPanelContainer: string;
    FPanelFolderList: string;     { the folder's containers shown (Dec 4 2026) }
    FThumbs: TContainerThumbs;
    FThumbCache: TStringList;
    { The stack whose frames the panel lists (Day 26; '' = the .lif's
      images or the buttons), and the info line's note (one cached). }
    FFramesOf: string;
    FNoteName: string;
    FNoteText: string;
    { The details over an entry's large picture (one kept). }
    FDetailsName: string;
    FDetailsLines: TStringArray;
    { A stack played (Day 26, user: right double-click): its frames read
      one per timer tick (the window stays alive), then shown as an
      animation like a crop. FPlayStack: being read; FPlayingStack: on
      screen. }
    FPlayStack: string;
    FPlayingStack: string;
    FPlayStartCurrent: string;    { the navigator's image when reading began }
    FPlayNames: TStringArray;
    FPlayTimes: array of Double;
    FPlayFrames: array of TBGRABitmap;
    FPlayIndex: Integer;
    FPlayFullW, FPlayFullH: Integer;
    FPlayScale: Double;
    FPlayTimer: TTimer;
    FPanelViewW, FPanelViewH: Integer;
    FPanelScale: Double;
    FOnSortMenu: TSortMenuEvent;
    { The list overview (Dec 15 2026): told after every list change and
      when icons arrive. }
    FOnSortListsChanged: TNotifyEvent;
    { Lists that follow a folder (Dec 15 2026): the root last matched by
      the image's folder ('' = none). A list is shown when the match
      changes, so a list chosen by hand stays until another root is
      entered. }
    FFollowRoot: string;
    FFollowChecked: Boolean;
    { Day 32 (user): after a copy / move the zoom / rotate mode ends (the
      mouse engine's, the main form's business). }
    FOnEndModes: TNotifyEvent;
    FOnNamedAction: TNamedActionEvent;
    { 1.4 (user): commands that are the main form's business (its menu,
      side by side). }
    FOnFormCommand: TCommandEvent;
    { 1.4 (user): a right click on the file manager badge opens the menu
      only once the double-click time is over (FBadgeMenuAtMs, 0 = none
      waiting); a second right click before that puts both windows back
      to the halves of side by side. }
    FBadgeMenuAtMs: Double;
    FBadgeMenuX, FBadgeMenuY: Integer;
    { Dec 16 2026 (user): a right double-click on the sort panel's title
      opens the list overview; a single right click opens the list's menu
      once the double-click time is over (FTitleMenuAtMs, 0 = none
      waiting; FTitleMenuPos: where). }
    FTitleMenuAtMs: Double;
    FTitleMenuPos: TPoint;
    { Dec 19 2026 (user): a single left click on the title opens the list
      picker beside the panel (the form's, slot -4) once the double-click
      time is over - a double-click still switches dynamic sorting. }
    FTitlePickAtMs: Double;
    FTitlePickPos: TPoint;
    FBadgeRightDown: Boolean;
    { 1.4 (user): the run of files sorted one after the other into one
      folder - a dynamic list moves that folder up once per run, for
      copies (you step to the next file yourself) and moves (it comes by
      itself) alike. FSortRunNext: the files next to the last one sorted;
      the run goes on when one of them is sorted into the same folder. }
    FSortRunFolder: string;
    FSortRunList: Integer;
    FSortRunNext: array of string;
    { Stage 2: the buttons' icons and the missing-folder check (read on
      their own thread), and whether the panel was open at the last
      UpdatePanel (opening reads the icon folder again). }
    FIcons: TSortIcons;
    FPanelWasVisible: Boolean;
    { Looking closer (Phase H): the filter panel, the display filters,
      "Lock filters", the file they were set for (a new file resets them
      unless locked), a crop keeping them, and a press on the panel. }
    FFilterPanel: TFilterPanel;
    FFilters: TFilterSettings;
    FFiltersLocked: Boolean;
    FFilterFile: string;
    FKeepFilters: Boolean;
    FFilterPress: Boolean;
    FFilterExtraPress: Integer;   { the edition's row pressed in the filter panel; -1 none }
    { A slider row of a panel section being dragged (1.3): the row
      (all sections counted; -1 none), where the drag started. }
    FFilterExtraDrag: Integer;
    FFilterExtraDragX: Integer;
    FFilterExtraDragPos: Double;
    { 1.4: a drag in the filter panel, coalesced (X11 delivers every
      motion event, Windows only the latest position): the newest point,
      applied once the waiting events are through (ApplyFilterMove). }
    FFilterMoveX, FFilterMoveY: Integer;
    FFilterMoveQueued: Boolean;

    { A 3D model shown (1.3, .stl): its file, its controls in the
      filter panel (FStlSection; the view is kept there), the info
      line's text. FStlOwn: drawn here as set (not the loader's start
      view). FStlTimer: a change is drawn quickly at once (stage 1),
      sharp a moment later (stage 2). }
    FStlActive: Boolean;
    FStlKey: TImageKey;
    FStlSection: TStlSection;
    FStlInfo: string;
    FStlOwn: Boolean;
    FStlTimer: TTimer;
    FStlStage: Integer;
    { 1.3: the renderer draws the model live (the graphics card); the
      sharp picture of it (for copy, save, the magnifier ...) is made by
      a thread meanwhile (TStlPictureThread), FStlRedo: again when it is
      done (the view changed while it ran). }
    FStlThread: TThread;
    FStlRedo: Boolean;
    { Combine GIFs on a thread (1.3): the thread, the two GIFs' sizes and
      frames for the note, how it was asked, when the progress was last
      said. }
    FGifThread: TThread;
    FGifJoinL, FGifJoinR: TGifInfo;
    FGifJoinSize: TGifJoinSize;
    FGifJoinNoteMs: Double;
    { The panel's Elevation row follows a drag at most this often (1.3,
      speed); the last value when the model rests (FStlPanelLate). }
    FStlPanelMs: Double;
    FStlPanelLate: Boolean;
    { 1.3: the next OpenMedia's scan is urgent (ClimbUp: the new image
      waits for the tree; the scan must not give way to the old one). }
    FUrgentScan: Boolean;
    { 1.3 (user: after "Not found" and while "scanning folders" the
      gestures did nothing): FRequested: the last path asked for (the
      parent gesture's start when nothing could be opened); FNotFound:
      the path that wasn't there - its parents are tried one by one
      (FTryingParent: OpenMedia keeps FNotFound for that); FTreeStep: a
      step that came while the folders were still being read, done
      when they are. }
    FRequested: string;
    FNotFound: string;
    FTryingParent: Boolean;
    FTreeStep: TCommand;
    FTreeStepWaiting: Boolean;
    { Esc to the settings (Day 25): BeginClose saved the settings (the
      destructor doesn't again: the settings screen may have written
      them since) and released the read gate once the workers were back. }
    FSettingsSaved: Boolean;
    FGateReleased: Boolean;
    { Step 2: Auto for every image (double-click on Auto), and the
      histogram of what is on screen (or of the edit-mode selection),
      made again only when that changes (FHistKey). }
    FAutoOn: Boolean;
    FHist: THistogram;
    FHistValid: Boolean;
    FHistROI: Boolean;
    FHistKey: string;
    FHistGen: Cardinal;          { counts Display calls: part of FHistKey }
    { Locked filters set aside while a filtered copy is shown (it has them
      in its pixels); back with the next file. }
    FRestoreFilters: TFilterSettings;
    FRestorePending: Boolean;
    FNoShaderNoteShown: Boolean; { "filters not available" said once }
    { Follow Total Commander (Day 23): asked every PollMs; what it showed
      last (a change is acted on, not the state: MView's own browsing is
      never pulled back). Primed: the first answer is only noted.
      1.4: asked through the file manager (uFileManager.FileManager). }
    FFollowMode: Integer;        { 0 off, 1 folder, 2 folder and cursor }
    { Tutor mode (Dec 4 2026, user): on after a double tap on Alt. FTutorText: what the popup
      shows (drawn again only when it changes); the pictures are ours. }
    FTutorOn: Boolean;
    FTutorText: string;
    FTutorPopup: TBGRABitmap;
    FTutorBar: TBGRABitmap;
    FTutorBarWidth: Integer;
    FTutorVersion: Cardinal;
    FTutorX, FTutorY: Integer;
    FFollowFolder: string;
    FFollowFile: string;
    FFollowPrimed: Boolean;
    FFollowPollMs: Double;
    FFollowNoteShown: Boolean;
    { 1.4 (user): messages Double Commander sends on its own (cm_SendTree),
      fetched twice a second whatever the follow mode. }
    FFMEventPollMs: Double;
    { 1.4 (user, Day 40): VV -> Double Commander while following. }
    FSyncSeenFile: string;           { the image shown, and since when }
    FSyncSeenMs: Double;
    FSyncSentFile: string;           { the last one put under its cursor }
    FSortSentMode: Integer;          { VV's order sent (-1: none yet) }
    FFMSetupNoteMs: Double;          { the "needs its program" notice, last shown }
    FSyncIOMs: Double;               { Double Commander asked last (4 times a second at most) }
    FSyncHoldMs: Double;             { until then its cursor is noted, not followed }
    { 1.4 (user): the image that follows one VV moved / deleted - put
      under the file manager's cursor at once, so its cursor doesn't go to
      the next file in its own order (any order other than natural). }
    FSyncPushFile: string;
    FFollowLastOn: Integer;          { the last follow mode other than off (1 / 2) }
    { A folder being opened for it: the image its cursor moves to
      meanwhile is shown when the folder is ready (not opened again). }
    FFollowOpening: Boolean;
    { Total Commander dir preview (1.1, testers): on; the follow mode
      before it was switched on; the folder under the cursor being
      played (''), its next step, which of its first images is shown,
      its counts for the info line. }
    FDirPreview: Boolean;
    FDirPrevFollow: Integer;
    FDirFolder: string;
    FDirNextMs: Double;
    FDirIndex: Integer;
    FDirCounts: string;
    FDirPeek: TDirPeek;
    { The slide show of the current folder (Day 29, user): on; when the
      next image is due (NowMs; 0 = from the image now on screen). }
    FSlideShow: Boolean;
    FSlideNextMs: Double;
    FFollowWanted: string;
    { Total Commander answered the last poll: MView follows it now
      ("[TC]" in the info line; subfolders off). }
    FFollowing: Boolean;
    { A notice flashing in the middle of the view (FlashNotice); 0 =
      none. }
    FNoticeStartMs: Double;
    { A hint notice (Day 27): steady, no flashes, FNoticeLastMs long. }
    FNoticeSteady: Boolean;
    FNoticeLastMs: Double;
    FDiskCheckMs: Double;
    FDiskWarnMs: Double;
    { Rapid Selection (Day 27): the pin before it was switched on. }
    FRapidPrevPinned: Boolean;
    { The magnifier (Phase H, G6): its state is the renderer's (Lens);
      a left drag in progress (magnification sideways, size up / down)
      starts from these. }
    FLensDragging: Boolean;
    FLensDragX, FLensDragY: Integer;
    FLensDragMag, FLensDragRadius: Double;
    FLensWheel: Integer;         { wheel parts not yet a notch (fine wheels) }

    procedure ShowCurrent;
    procedure UpdateWanted;
    procedure SaveCurrentImage;
    procedure SaveImageOnly;
    function ImageToSave: IDecodedImage;
    procedure StartSave(const AImage: IDecodedImage; const AFileName, AFallbackDir: string);
    procedure SaveScale(const AImage: IDecodedImage; out AUmX, AUmY: Double);
    procedure PasteFromClipboard;
    { Copy image (Day 25, a user's wish): the image at its own size
      (not the screen's) to the clipboard; a JPEG shown at screen size
      is read in full first. }
    procedure CopyImage(const AImage: IDecodedImage);
    procedure CopyToClipboard;
    procedure ShowScratch(const AImage: IDecodedImage; const ATitle, APrefix: string);
    { A step to another image may leave what is shown: False while an
      unsaved crop / paste / copy is held (the first step, and the wheel
      still turning), [Navigation] GuardUnsavedCopy. }
    function LeaveScratchAllowed: Boolean;
    procedure SetEditMode(AOn: Boolean);
    procedure ClearSelection;
    procedure DragSelection(AX, AY: Double; AStart: Boolean);
    { The aiming loupe (Day 28, user): in edit mode and while an
      edition's tool places a point (measuring line, reference
      measurement, scale bar), resting the mouse [Magnifier] AimRestMs shows a small
      lens centred on the point, a cross on it (the pointer hidden); it
      follows the mouse; it goes AimHideMs after a button's release, when
      the mouse moves on fast (button up), leaves the view or goes over
      a panel. [Magnifier] AimLoupe=0: never. Not with the magnifier on. }
    function AimWanted: Boolean;
    function AimShown: Boolean;
    procedure AimMouse(AKind: TOverlayMouseKind; AX, AY: Integer);
    procedure AimTick;
    procedure AimReleased(ANow: QWord);
    procedure PlaceAim;
    procedure HideAim;
    { uExtensions' OnAimLoupe: an edition's tool aims at (AX, AY) (AOn),
      or no longer aims. }
    procedure HandleAimLoupe(AOn: Boolean; AX, AY, AFromX, AFromY: Double);
    procedure CropSelection;
    procedure GoBack;
    procedure ParentFolder;
    function TryParentOf(const APath: string): Boolean;
    { While MView follows Total Commander, Total Commander decides the
      folder: steps to other folders are refused (user, Day 24). }
    function TCFolderLock: Boolean;
    { No image on screen (an empty folder): the folder shown opened again,
      with or without subfolders as UseRecursive says now (1.3). }
    procedure ReopenEmptyFolder;
    { A short notice in the middle of the view, flashing twice, then
      steady; gone after NoticeMs. }
    procedure FlashNotice(const AText: string; AStyle: Integer = 0);
    { The panel's hints (a new folder list, Rapid selection; Day 27): only
      with [Sort] ShowDirectoryHint=1; steady for 3 s, no flashes. }
    procedure DirectoryHint(const AText: string);
    { Day 27 (testers): a drive in use (the image's, the sort folders',
      the deleted-files and the Documents folder's) with less than
      DiskLowBytes free: a red notice, again every DiskWarnEveryMs. }
    procedure CheckDiskSpace;
    procedure CycleSortList(ADir: Integer);
    { Day 32: a dynamic list's used folders go up, once the mouse has
      left the panel (never under a resting mouse). }
    procedure ApplySortUse;
    procedure SetPreviewStrip(AShow, AByEdge: Boolean);
    { [View] PreviewStrip (1.1): written when the pinned strip changed. }
    procedure RememberPreviewStrip;
    procedure SyncStrip(AForce: Boolean = False);
    procedure UpdateStrip(ARequest: Boolean = True);
    procedure PreloadStrip;
    procedure HandleStripThumb(const AFileName: string; ABitmap: TBGRABitmap);
    function HandleStripMouse(AKind: TOverlayMouseKind; AButton: TOverlayButton;
      AX, AY, AWheel: Integer): Boolean;
    procedure RapidKey(ADigit: Integer);
    procedure TCFolderLocked;
    procedure SetSort(AMode: TSortMode);
    { ARemember = False: a zone's order while browsing from it; the
      chosen order ([Navigation] SortMode) stays as it is. }
    procedure ApplySort(AMode: TSortMode; ARemember: Boolean);
    procedure ShowZone(AZone: Integer);
    procedure ShowGesturePreview(AZone, AValue: Integer);
    procedure LoadMouseProfile;
    procedure AppendStartupRow(AFirstImageMs: Double);
    procedure ShowStatus(const AText: string; ADurationMs: Double);
    procedure AllowFull;
    function UpdateSkim: Boolean;
    procedure LeaveSkim;
    procedure Display(const AImage: IDecodedImage; AUpgrade: Boolean = False);
    procedure StartAnimation(const AImage: IDecodedImage);
    procedure StopAnimation;
    procedure HandleAnimationTimer(Sender: TObject);
    { 3D models (1.3). }
    procedure StlNewImage(const AImage: IDecodedImage);
    procedure StlRender(AQuality: Boolean);
    procedure StlViewChanged;
    procedure StlTurn(ADegrees: Double);
    procedure StlOrbit(ADX, ADY: Double);
    procedure HandleStlSectionChange(Sender: TObject);
    procedure HandleStlTimer(Sender: TObject);
    procedure StartStlPicture;
    procedure PollStlPicture;
    procedure StopStlPicture;
    procedure PollGifJoin;
    function StopGifJoin(AWait: Boolean): Boolean;
    function AnimationDelay(AIndex: Integer): Integer;
    procedure SkipBadImage;
    procedure HandleMissingFile(const AFileName: string);
    procedure FollowSortList;
    function SlotIconFileOf(const ASlot: TSortSlot): string;
    procedure MissingRescan(AData: PtrInt);
    procedure Navigate(ACommand: TCommand);
    procedure HandleImageReady(const AImage: IDecodedImage);
    procedure HandleTreeReady(ATree: TDirectoryTree; AGeneration: Cardinal);
    procedure HandleStartReady(AStart: TScanStart);
    function CreateScanner: TDirectoryScanner;
    procedure ReplaceScanner;
    procedure CheckStuckReads;
    function IsDiskError(const AImage: IDecodedImage): Boolean;
    procedure HandleImagePainted(ALatencyMs, APaintMs: Double);
    procedure AppendTimingRow(ALatencyMs, APaintMs: Double);
    procedure ShowMessageText(const AText: string);
    procedure UpdateInfo;
    procedure UpdateDiagnostics;
    procedure Refresh;
    { Sorting }
    function Mover: TFileMover;
    procedure SyncPanelLayout;
    procedure UpdatePanel;
    procedure PanelClick(const AHit: TPanelHit; AButton: TOverlayButton);
    function CanSortCurrent(out AFileName: string): Boolean;
    procedure SortScratch(ASlot: Integer; AMove: Boolean);
    procedure SortScratchSaved;
    procedure OpenSlotFolder(ASlot: Integer);
    procedure ClimbUp(ACommand: TCommand);
    function SecondSlotClick(ASlot: Integer; AButton: TOverlayButton): Boolean;
    procedure QueueJob(var AJob: TFileJob);
    { AShow: the next image shown at once (Archive mode moves many and
      shows once). }
    procedure StartMove(var AJob: TFileJob; AShow: Boolean = True);
    procedure HandleFileJobDone(const AResult: TFileJobResult);
    procedure AddUndo(const AJob: TFileJob; const APlaced: string);
    function UndoIndex(AId: Integer): Integer;
    function LastUndo: Integer;
    { The image undo (Day 31): only the chain that leads to the image on
      screen is kept (the rest freed); its newest entry, -1 = none. }
    procedure PruneImageUndo;
    function ImageUndoIndex: Integer;
    procedure ImageUndo(AIndex: Integer);
    { A treated image (a Fiji result, filters applied, a crop, a resize)
      about to be shown: Undo brings back what is shown now, Redo is
      cleared (Dec 23 2026). }
    procedure PushImageUndo(const AImage: IDecodedImage; const ATitle, APrefix: string;
      AKeepFilters: Boolean);
    { Redo can go: what it would bring back follows what is shown. }
    function RedoReady: Boolean;
    procedure DeleteUndo(AIndex: Integer);
    procedure SortNote(const AStatus, AFooter: string; ADurationMs: Double);
    { Icons (stage 2). }
    procedure RequestIcons(AForce: Boolean);
    procedure HandleIconsChanged(Sender: TObject);
    { The edition's overlay layers (uExtensions, M0). }
    procedure HandleOverlayLayerChanged(Sender: TObject);
    function HandleLayerMouse(AKind: TOverlayMouseKind; AButton: TOverlayButton;
      AX, AY, AWheel: Integer): Boolean;
    function PanelSlotIcon(ASlot, ASize: Integer): TBGRABitmap;
    function PanelSlotPreview(ASlot, AMaxSize: Integer; out ACaption: string): TBGRABitmap;
    function PanelSlotMissing(ASlot: Integer): Boolean;
    { Containers in the side panel (M2c). }
    procedure RefreshPanelContainers;
    procedure LeaveContainerInView;
    procedure EnterContainer(AIndex: Integer);
    procedure EnterFrames(const AStack: string);
    procedure ShowContainerFrame(AEntry: Integer);
    function ItemNote(const AName: string): string;
    procedure PlayStack(const AStack: string);
    procedure CancelStackLoad;
    procedure HandlePlayTimer(Sender: TObject);
    procedure FinishStackLoad;
    procedure LeaveContainer;
    procedure OpenContainerInView(AIndex: Integer);
    procedure HandleThumbsListed(const AContainer: string; const AEntries: TContainerEntryArray);
    procedure HandleThumbReady(const AVirtualName: string; ASmall, ALarge: TBGRABitmap);
    function PanelEntryThumb(AEntry, ASize: Integer): TBGRABitmap;
    function PanelEntryPreview(AEntry, AMaxSize: Integer; out ACaption: string): TBGRABitmap;
    function PanelEntryDetails(AEntry: Integer): TStringArray;
    procedure HandleIconWritten(const AResult: TFileJobResult);
    { Filters (Phase H). }
    procedure UpdateFilterPanel;
    procedure ApplyFilterMove;
    procedure AsyncFilterMove(AData: PtrInt);
    procedure FiltersForNewImage(const AImage: IDecodedImage);
    function FilterMark: string;
    function ColourMark: string;
    procedure UpdateFollowBadge;
    function RefreshHistogram: Boolean;
    procedure ApplyAuto(AReport: Boolean);
    procedure PollTotalCommander;
    procedure PollFileManagerEvents;
    { 1.4 (user): this image's folder into the file manager's inactive
      panel (cmdFolderToFM). }
    procedure SendFolderToFM;
    { 1.4 (user): a new folder list of the first-level subfolders of the
      folder under the file manager's cursor; AWithFolder: that folder
      first (cmdSortFromSubdirs). }
    procedure SortListFromSubdirs(AWithFolder: Boolean);
    procedure FormCommand(ACommand: TCommand; AX, AY, AValue: Double);
    function ContinuesSortRun(const AFileName, AFolder: string): Boolean;
    procedure SyncFileManager;
    procedure AddTreeToSortList(const AFields: TStringArray);
    procedure StartDirPreview(const AFolder: string);
    procedure StopDirPreview;
    { cmdDirPreviewDelay: DirPreviewDelayMs one DirPreviewStepMs longer
      (ADir > 0) or shorter, written to the ini at once. }
    procedure StepDirPreviewDelay(ADir: Integer);
    { [FileManager] DirPreviewSlideShow on / off (cmdTCSlideShow), written at once. }
    procedure SetTCSlideShow(AOn: Boolean);
    procedure StepDirPreview;
    procedure StepSlideShow;
    function DirPreviewQuick: Boolean;
    function DirPreviewPaused: Boolean;
    function DirPreviewPlaysGif: Boolean;
    procedure HandleDirPeek(const AFolder: string; AImages, AFolders: Integer);
    function HandleLensMouse(AKind: TOverlayMouseKind; AButton: TOverlayButton;
      AX, AY, AWheel: Integer; AButtonDown: Boolean): Boolean;
    procedure SetLens(const ALens: TLensState);
    procedure KeepLensSettings;
    { [Navigation] Recursive, except while following Total Commander
      (user, Day 23: then always just the folder). }
    function UseRecursive: Boolean;
    { The file manager is there and running (1.4). }
    function FileManagerRunning: Boolean;
    procedure UserFilters(const AFilters: TFilterSettings);
    function BestPixels: IDecodedImage;
    { The filters, mirror and turn into a copy of AImg's pixels (as on
      screen); AMap: image pixels -> the copy's; AFullW / AFullH: the
      image's full size in, the copy's out (1.1: shared by "Apply filters
      to a copy" and the SVG figure). }
    function BuildTurnedCopy(const AImg: IDecodedImage; AAngle: Double; out AMap: TBurnInMap;
      var AFullW, AFullH: Integer): TBGRABitmap;
    { uExtensions' image pixels source (1.1: "Open in Fiji"): the pixels
      as decoded, no filter, no turn. }
    { uExtensions' ShowImageInViewer (Day 28: Fiji's result): ABitmap as a
      new image, as a crop (the view's turn kept). }
    function ShowEditionImage(ABitmap: TBGRABitmap; const AName, ATitle,
      ASaveName: string): Boolean;
    function PixelsSource(out ABitmap: TBGRABitmap; out AImageName, ASourceName, AFolder,
      AError: string; out AFullWidth, AFullHeight: Integer; out AQuick: Boolean): Boolean;
    { uExtensions' figure source (1.1). }
    function FigureSource(out ABitmap: TBGRABitmap; out AMap: TBurnInMap;
      out AImageName, ASourceName, AFolder, AError: string; out AQuick: Boolean): Boolean;
    function HandleFilterMouse(AKind: TOverlayMouseKind; AButton: TOverlayButton;
      AX, AY, AWheel: Integer; AButtonDown, ADouble: Boolean): Boolean;
    { Tutor mode (Dec 4 2026). }
    function TutorInfoAt(AX, AY: Integer): TTutorInfo;
    procedure TutorImageInfo(var AInfo: TTutorInfo; AX, AY: Integer);
    procedure TutorUpdate(AX, AY: Integer);
    procedure TutorPlace;
  public
    constructor Create;
    destructor Destroy; override;

    procedure Initialize;
    { The order of the images (Day 27, testers: the right-click menu);
      Random again shuffles anew. }
    procedure SetSortOrder(AMode: TSortMode);
    { From the context menu; AZone: where the mouse was (-1: zones off). }
    procedure SetSortOrderFromMenu(AMode: TSortMode; AZone: Integer);
    function SortOrder: TSortMode;
    { The drawing surface and its renderer, chosen by the form. TMView
      takes over the renderer (and frees the default CPU one). }
    procedure AttachView(ASurface: TWinControl; ARenderer: TRenderer);

    { The size of the screen, used for the screen-size copy that the
      worker makes of large images. }
    procedure SetDisplaySize(AWidth, AHeight: Integer);

    { Startup (spec §11): AParam is the first command line argument,
      a file or a folder. Empty: resume the last session. }
    { AFlat: without subfolders (MView's own folder, the welcome picture:
      a recursive start would scan the folder above it). }
    procedure Start(const AParam: string; AFlat: Boolean = False);

    { Opens a file or a folder (through the scanner). ASelectFile: a
      file inside the folder to start on (resuming the last session). }
    { AKeepCache: the same files seen from a folder higher up (Parent
      folder, climbing): the decoded images stay usable. }
    procedure OpenMedia(const APath: string; const ASelectFile: string = '';
      AKeepCache: Boolean = False);

    { UI thread, called by the form's timer: runs queued deliveries
      from the worker and scanner threads that are still waiting. }
    procedure PumpDeliveries;

    procedure Execute(ACommand: TCommand); overload;
    procedure Execute(ACommand: TCommand; const AArgs: TCommandArgs); overload;

    { Stops the worker and scanner threads (spec §5.8). Called by the
      destructor; the form may call it earlier. Safe to call twice. }
    procedure Shutdown;
    { Esc to the settings (user, Day 25: "put everything into the
      background"): the settings saved now, every thread told to stop,
      nothing delivered to the viewer any more - without waiting. The
      form shows the settings at once and frees the viewer when
      CloseFinished (its destructor then waits for nothing). }
    procedure BeginClose;
    function CloseFinished: Boolean;
    { The current folder on disk: the navigator's, or, inside a container
      (.lif, M2b), the folder the container lies in. }
    function FolderOnDisk: string;

    property Config: TConfig read FConfig;
    property Navigator: TNavigator read FNavigator;
    property Renderer: TRenderer read FRenderer;
    { The mouse profile, read by Initialize (the surfaces get a copy). }
    property MouseProfile: TMouseProfile read FMouseProfile;
    { Edit mode is on and an area is selected (the menu's "Crop
      selection"). }
    function CanCrop: Boolean;
    property EditMode: Boolean read FEditMode;
    { Lossless rotation (1.1, user): the JPEG on screen turned or mirrored
      by its EXIF orientation tag (uExifRotate); the pixels stay as they
      are, the file keeps its date. }
    function CanRotateLossless: Boolean;
    procedure RotateLossless(AOp: TOrientOp);

    { Start-up times from the main form, in ms since the process
      started: window created, drawing surface ready; and how long the
      surface took (OpenGL set-up). Logged with the first image. }
    procedure NoteStartup(AWindowMs, AViewReadyMs, AViewSetupMs: Double);
    { A viewer opened again from the settings screen (after Esc): not a
      program start, no row in startup.csv. }
    procedure SkipStartupLog;
    property OnExitRequest: TNotifyEvent read FOnExitRequest write FOnExitRequest;
    property OnToggleFullscreen: TNotifyEvent read FOnToggleFullscreen write FOnToggleFullscreen;
    { Esc while viewing (no mode on): back to the settings editor, as if
      started without an image. The form does it (later, not inside the
      key handler). }
    property OnSettingsRequest: TNotifyEvent read FOnSettingsRequest write FOnSettingsRequest;

    { "Save image as" (menu, Phase F): the form asks for a file name with
      a save dialog. CanSaveImage: there is something to save (and no
      save running). SaveAsSuggestion: the folder to start in and a file
      name. SaveImageAs: writes the PNG (".png" is added if missing). }
    function CanSaveImage: Boolean;
    procedure SaveAsSuggestion(out ADirectory, AFileName: string);
    procedure SaveImageAs(const AFileName: string);

    { Sorting (Phase G, G1, spec §15). The surfaces offer every mouse
      event to HandleOverlayMouse first (their OnOverlayMouse); True =
      the panel took it. }
    function HandleOverlayMouse(AKind: TOverlayMouseKind; AButton: TOverlayButton;
      AX, AY, AWheel: Integer; AButtonDown, ADouble: Boolean): Boolean;
    { Copy (AMove False) or move the current image into slot ASlot. }
    procedure SortCurrent(ASlot: Integer; AMove: Boolean);
    { Moves the current image into the deleted-files folder. MView never
      really deletes. }
    procedure DeleteCurrent;
    { Takes back the newest copy / move / delete not yet taken back. }
    procedure UndoLast;
    { Day 28: the edition's undo (marks) before the newest file undo. }
    function EditionUndoFirst: Boolean;
    { The menu's text for Undo; '' = nothing to take back. }
    function UndoCaption: string;
    { Dec 23 2026: the image Undo took back, again; the menu's text for
      it ('' = nothing to redo). }
    procedure RedoLast;
    function RedoCaption: string;
    { Archive mode (Dec 23 2026): on / off (right-click menu); possible
      only with Double Commander as the file manager. }
    function ArchiveMode: Boolean;
    function CanArchive: Boolean;
    procedure SetArchiveMode(AOn: Boolean);
    procedure HandleArchiveButton(AButton: TArchiveButton);
    { The bar's state and the filter panel's room for it. }
    procedure ArchiveBarChanged;
    { A new image shown: noted while On (not paused). }
    procedure ArchiveNoteShown(const AFileName: string);
    { Off: the folder, the moves / copies. }
    procedure ArchiveFinish;
    { The images noted (the trail's noted ones, in order). }
    function ArchiveCount: Integer;
    procedure ArchiveNotedFiles(AFiles: TStrings);
    procedure ArchiveMark(AIndex: Integer; ANoted: Boolean);
    function TakeArchiveJob(AId: Integer): Boolean;
    procedure ArchiveBatchDone;
    { The panel opened by the menu or a key (stays until the mouse has
      been on it), or closed. }
    procedure ShowSortPanel(AShow: Boolean);
    { Rapid Selection (Day 27, testers): ten fixed folders Selection1 ..
      Selection0 in [Sort] DefaultImageFolder, the panel open and pinned;
      keys 1 .. 0 move the image there. Off: the list and pin before. }
    procedure SetRapidSelection(AOn: Boolean);
    function RapidSelection: Boolean;
    { Dynamic sorting of the folder list shown (Day 32, user). }
    function SortListDynamic: Boolean;
    procedure SetSortListDynamic(AOn: Boolean);
    { The scan bar is open (the menu ticks it, Day 27). }
    function PreviewStripVisible: Boolean;
    { Opened from the menu / a key: stays when the mouse leaves. }
    function PreviewStripPinned: Boolean;
    { A short line in the info bar for ADurationMs (the form's slot
      menu, Day 27). }
    procedure StatusNote(const AText: string; ADurationMs: Double);
    function SortPanelVisible: Boolean;
    { The slots changed (the form's folder menu, a drop): save [Sort]
      and redraw the panel. }
    { ARevealSlot: a slot to scroll into sight (one just added). }
    procedure SortFoldersChanged(ARevealSlot: Integer = -1);
    { A container file (.lif) dropped on the side panel: opened in the
      view (its first image), so it shows on top of the panel while the
      wheel is in it. Never kept (Day 25, user: containers are transient). }
    procedure OpenDroppedContainer(const AFileName: string);
    { The part of the panel at a point of the view (a drop). }
    function SortPanelHit(AX, AY: Integer): TPanelHit;
    { The window lost the focus / the mouse left: no hover, no edge timer. }
    procedure SortPanelMouseGone;
    { Tutor mode (Dec 4 2026): on (ADown; Dec 7 2026: the form saw a
      double tap on Alt) or off (Alt again, another key, the focus gone).
      Nothing with [Mouse] TutorMode=0. }
    procedure TutorKey(ADown: Boolean);
    property TutorShown: Boolean read FTutorOn;
    { A note in the info line (the main form's window actions). }
    procedure ShowNote(const AText: string; ADurationMs: Double);
    { "Combine GIFs" (1.3, user; the menu, side by side with Total
      Commander): the animated GIFs under the cursors of Total
      Commander's left and right panel into one - left first, a short
      pause, right, a short pause - saved in the folder shown here as
      "<left>_<right>.gif" and shown. Two that are not animated GIFs, or
      the same: nothing done, a note says why. }
    procedure CombineGifs(ASize: TGifJoinSize = gjOriginal);
    { The settings screen's Ctrl+V with an image in the clipboard: the
      viewer starts with it (the last session opens behind it). }
    procedure StartWithPaste;
    { Browse slot ASlot's folder (a swipe left or right over its button,
      a wheel click on it, or its "..." menu). }
    procedure OpenSortFolder(ASlot: Integer);
    { 1.4: a sort button clicked: its folder shown in the file manager
      ([Sort] ShowInFileManager). }
    procedure ShowSortFolderInFM(ASlot: Integer);
    { A copy, move or delete (or undo) is waiting or running: shutting
      down waits for the one running (the form allows it more time). }
    function FileJobsBusy: Boolean;
    { The folder a new slot's dialog starts in (slot folder, else the
      parent of the last folder chosen, else the image's folder's parent,
      else Documents). ASlot -1: a new slot. }
    function SortStartFolder(ASlot: Integer): string;
    property OnSortMenu: TSortMenuEvent read FOnSortMenu write FOnSortMenu;
    property OnSortListsChanged: TNotifyEvent read FOnSortListsChanged write FOnSortListsChanged;
    property OnEndModes: TNotifyEvent read FOnEndModes write FOnEndModes;
    { Double Commander's cm_ViewerCommand (Day 40): the form runs it on
      the view's mouse engine. }
    property OnNamedAction: TNamedActionEvent read FOnNamedAction write FOnNamedAction;
    { 1.4: the main form's commands (cmdShowMenu, cmdSideBySide) asked by
      the view itself (the badge's right click). }
    property OnFormCommand: TCommandEvent read FOnFormCommand write FOnFormCommand;

    { Icons (stage 2, spec §9.7). SlotIconFile: the icon file slot ASlot
      uses: its own (Slot<n>Icon, a name in the icon folder or a full
      path), else the one named like its folder (Good.ico / Good.png for
      ...\Good) if the icon folder has it; '' = none (the coloured
      folder; Slot<n>Icon=- asks for that). }
    function SlotIconFile(ASlot: Integer): string;
    { Any list's button (the list overview, Dec 15 2026): its icon at
      ASize (kept by the icons, don't free), nil = none / not read yet. }
    function SlotRecordIcon(const ASlot: TSortSlot; ASize: Integer): TBGRABitmap;
    { Shows list AList in the panel (the list overview). }
    procedure ShowSortList(AList: Integer);
    { The large preview of any list's button (the list overview's hover):
      the icon at its own size, at least 128, at most AMaxSize; nil = none. }
    function SlotRecordPreview(const ASlot: TSortSlot; AMaxSize: Integer): TBGRABitmap;
    { Button ASlot of list AList, as on the side panel: that list is
      shown in the panel, then the image copied / moved there, its
      folder opened, or its menu shown (at the mouse). }
    procedure ListSlotAction(AList, ASlot: Integer; AAction: TListSlotAction);
    { The icons read (the form's slot menu shows the icon folder's). }
    property SortIcons: TSortIcons read FIcons;
    { Read the icon folder again (after the form changed it). }
    procedure ReloadIcons;
    { "Make icon from this image": the edit-mode selection, else the
      middle of what is on screen, as a square; 16 .. 256 px PNG
      pictures in one .ico named after the current image's folder, into
      the icon folder (an older one becomes <name>_previous.ico). }
    function CanMakeIcon: Boolean;
    procedure MakeIconFromImage;

    { Looking closer (Phase H, spec §9.8): the display filters. SetFilters
      shows them (display only; the image is not changed). }
    procedure SetFilters(const AFilters: TFilterSettings);
    property Filters: TFilterSettings read FFilters;
    { "Lock filters": they stay for the next images. }
    { ASource: who asked ('panel click', 'menu', 'mouse profile'); kept
      for debugging, not shown. }
    procedure SetFiltersLocked(AValue: Boolean; const ASource: string = '');
    property FiltersLocked: Boolean read FFiltersLocked;
    { The filter panel opened by the menu (stays until the mouse has been
      on it), or closed. }
    procedure ShowFilterPanel(AShow: Boolean);
    function FilterPanelVisible: Boolean;
    { Step 2: Auto for every image on / off (black / white point from
      each image's histogram, or the selection's). }
    procedure SetAutoOn(AValue: Boolean);
    property AutoOn: Boolean read FAutoOn;
    { "Apply filters to a copy": a new image (like Crop) with the filters
      in its pixels, named after them; then Save or the sort panel. }
    function CanApplyFilters: Boolean;
    { The view is turned (the copy of "Apply filters to a copy" takes it). }
    function ViewRotated: Boolean;
    { An edition's layer goes into the copy too (Day 26: the measuring
      line, uExtensions' burn-in). }
    function CopyBurnsIn: Boolean;
    procedure ApplyFiltersToCopy;
    { "Resize to the size shown" (user, Day 22: copy / move / save always
      wrote the original size): a new image (like Crop) at the size it has
      on screen (the info line's W x H); Save / Save as / the sort panel
      then write it. ShownSizeText: "1997 x 1331", '' if none. }
    function CanResizeToShown: Boolean;
    function ShownSizeText: string;
    procedure ResizeToShown;

    { Follow the file manager (Day 23, [FileManager] FollowDirManager): 0 =
      off, 1 = its active panel's folder, 2 = and the image under its
      cursor (MView as its viewer). Saved at once. }
    procedure SetFollowMode(AMode: Integer);
    property FollowMode: Integer read FFollowMode;
    { Total Commander dir preview (1.1): with its cursor on a folder, the
      folder's first images play (Follow switched to "file under cursor"
      while it is on; back as it was when off). }
    procedure SetDirPreview(AOn: Boolean);
    property DirPreview: Boolean read FDirPreview;
    { The slide show (Day 29, user): the current folder's images one after
      another, round and round, each [Sort] DirPreviewDelayMs (the
      commands DirPreviewLonger / -Shorter change it while it runs). Esc,
      the command or the menu end it; it waits while an unsaved image or
      edit mode is on, and gives way to the Total Commander dir preview
      while that plays a folder. }
    procedure SetSlideShow(AOn: Boolean);
    property SlideShow: Boolean read FSlideShow;

    { The magnifier (Phase H, G6; user, Day 21 / 23): a round lens that
      follows the mouse; left drag sideways = magnification (relative to
      the screen), up / down = size; wheel = sharpening off / low / high;
      wheel click = lock it where it is (the mouse is free); Esc or the
      menu = off. Settings from [Magnifier], kept on exit. }
    procedure SetMagnifier(AOn: Boolean);
    function MagnifierOn: Boolean;
    { The view's mouse cursor: a cross while the lens follows it. }
    function ViewCursor: TCursor;
  end;

implementation

uses
  {$IFNDEF WINDOWS}
  Unix,         { statfs: the free space on Linux (1.4) }
  {$ENDIF}
  LCLIntf,      { GetKeyState: the aiming loupe sees a release (Day 28) }
  LCLType,
  Forms,
  uNaturalSort,       { the subfolders of a new folder list (1.4) }
  uMouseEngine,
  uIconFile,
  uImageScaling,
  uClipboardImage,
  uSafeFile,
  uEdition,
  uDriveHealth,       { a failing drive: no preloads from it, a notice (1.4) }
  uZipContainer;      { ZIP / CBZ as containers (1.1): registers itself }

type
  { Combine GIFs (1.3), on its own thread: scaling a long animation takes
    a while. Done / Frames: how far (read by the UI thread; whole
    numbers, a moment's lag is fine); CancelWanted stops it. }
  TGifJoinThread = class(TThread)
  private
    procedure Progress(ADone, AFrames: Integer; var ACancel: Boolean);
  protected
    procedure Execute; override;
  public
    Left, Right, Output: string;
    PauseMs: Integer;
    Size: TGifJoinSize;
    Ok: Boolean;
    Error: string;
    Done, Frames: Integer;
    CancelWanted: Boolean;
    constructor Create(const ALeft, ARight, AOutput: string; APauseMs: Integer;
      ASize: TGifJoinSize);
  end;

constructor TGifJoinThread.Create(const ALeft, ARight, AOutput: string; APauseMs: Integer;
  ASize: TGifJoinSize);
begin
  Left := ALeft;
  Right := ARight;
  Output := AOutput;
  PauseMs := APauseMs;
  Size := ASize;
  FreeOnTerminate := False;
  inherited Create(False);
end;

procedure TGifJoinThread.Progress(ADone, AFrames: Integer; var ACancel: Boolean);
begin
  Done := ADone;
  Frames := AFrames;
  ACancel := CancelWanted or Terminated;
end;

procedure TGifJoinThread.Execute;
begin
  try
    Ok := JoinGifs(Left, Right, Output, PauseMs, Size, Error, @Progress);
  except
    on E: Exception do
    begin
      Ok := False;
      Error := E.Message;
    end;
  end;
end;

type
  { The sharp picture of a 3D model as set (1.3), drawn in software while
    the graphics card shows the model live: what copy, save, the
    magnifier and the filters' copy use. Cancelled when the view changes
    again (a newer one is made then). }
  TStlPictureThread = class(TThread)
  private
    FCancelled: Boolean;
    function IsCancelled: Boolean;
  protected
    procedure Execute; override;
  public
    Key: TImageKey;
    View: TStlView;
    Width, Height: Integer;
    Picture: IDecodedImage;      { set when done; nil or an error: none }
    constructor Create(const AKey: TImageKey; const AView: TStlView; AWidth, AHeight: Integer);
    procedure Cancel;
  end;

constructor TStlPictureThread.Create(const AKey: TImageKey; const AView: TStlView;
  AWidth, AHeight: Integer);
begin
  Key := AKey;
  View := AView;
  Width := AWidth;
  Height := AHeight;
  FreeOnTerminate := False;
  inherited Create(False);
end;

function TStlPictureThread.IsCancelled: Boolean;
begin
  Result := FCancelled or Terminated;
end;

procedure TStlPictureThread.Cancel;
begin
  FCancelled := True;
end;

procedure TStlPictureThread.Execute;
begin
  try
    Picture := RenderStlImage(Key, View, Width, Height, True, @IsCancelled);
  except
    Picture := nil;
  end;
end;

const
  { Upper limit for skipping undecodable files in one go (only used
    when PlaceholderForBadImages is off). }
  MaxSkippedFiles = 1000;

  { How long the window size must stay unchanged before quick views
    are remade for it. }
  WindowSettleMs = 400;

  { Room assumed for an EXIF thumbnail not yet read (160 x 120 is
    77 KB; some cameras store larger ones). }
  PreviewEstimateBytes = 256 * 1024;

  { FNoPreview is only a hint; forget it before it grows large. }
  MaxNoPreviewNames = 20000;

  { A decode worker that hasn't come back from the file system for this
    long is taken as stuck (legitimate decodes check in every few
    hundred ms at most). The scanner likewise. }
  StuckReadMs = 20000;
  ScannerStuckMs = 20000;
  MaxScannerReplacements = 4;
  DiskNotRespondingText = 'Disk not responding';

  { Animation: while the previous frame is still being uploaded, look
    again this soon. }
  AnimationRetryMs = 10;

  { How long the zone's name stays on screen (mouse language). }
  ZoneLabelMs = 1500;

  { A notice in the middle (FlashNotice): this long, flashing at first. }
  NoticeMs = 1800;
  DirectoryHintMs = 3000;
  { A drive almost full (Day 27, testers): below this, checked so often,
    the warning again so often. }
  DiskLowBytes = Int64(100) * 1024 * 1024;
  DiskCheckEveryMs = 5000;
  DiskWarnEveryMs = 20000;

  { Sort panel: a swipe left or right over a button opens its folder; at
    least this far (px at 96 dpi). }
  SwipePx = 20;

  { A restored ini (1.1): the notice stays this long. }
  IniNoteMs = 8000;

  NoStartMessage =
    'No image or folder given.   Start VersariteViewer with:   VersariteViewer.exe <image file or folder>';

constructor TMView.Create;
begin
  inherited Create;
  FConfig := TConfig.Create;
  FNavigator := TNavigator.Create;
  FMediaLoader := TMediaLoader.Create;
  { A CPU renderer until the form attaches the real one (AttachView),
    so FRenderer is never nil. }
  FRenderer := TCpuRenderer.Create;
  { Cache, scheduler and scanner need the configuration: Initialize. }
  FCurrentImage := nil;
  FPreviewWidth := 1920;
  FPreviewHeight := 1080;
  FLastStep := cmdNextImage;
  FDirection := 1;
  FSortSentMode := -1;           { VV's order not sent to Double Commander yet }
  FFMShowSlot := -1;
  FTypicalBytes := 0;
  FNoRoom := TStringList.Create;
  FNoRoom.CaseSensitive := False;
  FNoRoom.Sorted := True;
  FNoRoom.Duplicates := dupIgnore;
  FNoPreview := TStringList.Create;
  FNoPreview.CaseSensitive := False;
  FNoPreview.Sorted := True;
  FNoPreview.Duplicates := dupIgnore;
  FAbandonedScanners := TFPList.Create;
  FMouseProfile := TMouseProfile.Create;
  FMouseProfile.LoadDefaults;
  FFilterExtraPress := -1;
  FFilterExtraDrag := -1;
  { The controls of a 3D model, in the filter panel (1.3); the
    registry owns them. }
  FStlSection := TStlSection.Create;
  FStlSection.OnChange := @HandleStlSectionChange;
  RegisterPanelSection(FStlSection);
  { Archive mode (Dec 23 2026). }
  FArchiveList := TStringList.Create;
  if ArchiveBar <> nil then
    ArchiveBar.OnButton := @HandleArchiveButton;
end;

destructor TMView.Destroy;
begin
  { A coalesced filter drag still queued (1.4). }
  Application.RemoveAsyncCalls(Self);
  { Tutor mode's pictures (Dec 4 2026): the renderer lets go first. }
  if Assigned(FRenderer) then
  begin
    FRenderer.SetTutorPopup(nil, 0, 0, 0);
    FRenderer.SetTutorBar(nil, 0, 0, 0);
  end;
  FreeAndNil(FTutorPopup);
  FreeAndNil(FTutorBar);
  { Settings first: if a worker hangs in the shutdown below, the
    watchdog may end the process (uWatchdog), and they are saved. Not
    again after BeginClose: the settings screen may have saved since. }
  if not FSettingsSaved then
  begin
    FConfig.ShowInfo := FRenderer.ShowInfo;
    FConfig.ShowDiagnostics := FRenderer.ShowDiagnostics;
    KeepLensSettings;
    { SortMode: kept up to date by SetSort (a zone's order of the
      moment is not saved). }
    FConfig.Save;
  end;

  { No layer repaints a viewer that is going; no figure from it. }
  if (ArchiveBar <> nil) and (TMethod(ArchiveBar.OnButton).Data = Pointer(Self)) then
  begin
    ArchiveBar.OnButton := nil;
    ArchiveBar.SetState(False, False, False, False, 0);
  end;
  FreeAndNil(FArchiveList);
  OnOverlayChanged := nil;
  OnViewerNote := nil;
  OnAimLoupe := nil;
  UnregisterFigureSource(Self);
  UnregisterImagePixelsSource(Self);
  UnregisterShowImage(Self);

  Shutdown;

  { Reverse order of creation. The threads are stopped already, except
    any stuck in the file system: those are left alone (and whatever
    they may still use, the scheduler, is not freed). }
  FCurrentImage := nil;
  FAnimTimer.Free;
  FStlTimer.Free;
  FStlSection.OnChange := nil;
  FStlSection.Active := False;
  CancelStackLoad;
  FPlayTimer.Free;
  FScanner.Free;
  FAbandonedScanners.Free;
  FCache.Free;
  FRenderer.Free;
  if not FScheduler.HasAbandonedWorkers then
  begin
    FScheduler.Free;
    FMediaLoader.Free;
  end;
  FNavigator.Free;
  FNoRoom.Free;
  FNoPreview.Free;
  FMouseProfile.Free;
  FThumbs.Free;
  FThumbCache.Free;
  FStripThumbs.Free;
  FStrip.Free;
  FPanel.Free;
  FFilterPanel.Free;
  FDirPeek.Free;
  FIcons.Free;
  FConfig.Free;
  inherited Destroy;
end;

procedure TMView.BeginClose;
begin
  if not FSettingsSaved then
  begin
    FConfig.ShowInfo := FRenderer.ShowInfo;
    FConfig.ShowDiagnostics := FRenderer.ShowDiagnostics;
    KeepLensSettings;
    { SortMode: kept up to date by SetSort (a zone's order of the
      moment is not saved). }
    FConfig.Save;
    FSettingsSaved := True;
  end;
  { No layer repaints a viewer that is going; no figure from it. }
  OnOverlayChanged := nil;
  OnViewerNote := nil;
  OnAimLoupe := nil;
  UnregisterFigureSource(Self);
  UnregisterImagePixelsSource(Self);
  UnregisterShowImage(Self);
  StopAnimation;
  CancelStackLoad;
  if Assigned(FIcons) then
    FIcons.OnChanged := nil;
  { A copy or move under way is finished; those not started are dropped. }
  if Assigned(FMover) then
  begin
    FMover.OnDone := nil;
    FMover.DropWaiting;
  end;
  if Assigned(FScanner) then
    FScanner.BeginShutdown;
  if Assigned(FScheduler) then
    FScheduler.BeginShutdown;
  if Assigned(FThumbs) then
    FThumbs.BeginShutdown;
end;

function TMView.CloseFinished: Boolean;
begin
  Result := False;
  if Assigned(FSaveThread) and not FSaveThread.Finished then
    Exit;
  if Assigned(FMover) and FMover.Working then
    Exit;
  if Assigned(FScheduler) and not FScheduler.WorkersStopped then
    Exit;
  { The workers are back: no read can be under way; don't let the
    scanner wait at the gate (as Shutdown does). }
  if not FGateReleased then
  begin
    IOGate.Release;
    FGateReleased := True;
  end;
  if Assigned(FScanner) and not FScanner.Finished then
    Exit;
  if Assigned(FThumbs) and not FThumbs.Stopped then
    Exit;
  Result := True;
end;

procedure TMView.Shutdown;
begin
  StopAnimation;

  { The waits below run queued calls: an icon load delivered now must
    not reach the panel (the view may be gone already). }
  if Assigned(FIcons) then
    FIcons.OnChanged := nil;

  { A copy or move being done is finished (never half a file); those
    not started yet are dropped: the files stay where they are. }
  if Assigned(FMover) then
  begin
    FMover.OnDone := nil;
    FreeAndNil(FMover);
  end;

  { A save still running: let it finish (it only writes a file). }
  if Assigned(FSaveThread) then
  begin
    FSaveThread.WaitFor;
    FreeAndNil(FSaveThread);
  end;
  { A 3D model's picture being drawn: cancelled (1.3). }
  StopStlPicture;
  { GIFs being combined: cancelled (1.3). }
  StopGifJoin(True);

  { Waiting for the threads below runs queued calls; they must not
    reach the viewer any more. (The scheduler clears its own event.) }
  if Assigned(FScanner) then
  begin
    FScanner.OnTreeReady := nil;
    FScanner.OnStartReady := nil;
  end;
  { Threads first: after this no delivery can arrive any more. (Stuck
    workers are not waited for, see TJobScheduler.Shutdown.) }
  if Assigned(FScheduler) then
    FScheduler.Shutdown;
  { No read can be under way any more; don't let the scanner wait. }
  IOGate.Release;
  if Assigned(FScanner) then
  begin
    { A scanner that hasn't come back from the disk for a second may
      be stuck: don't wait for it. (One that has finished - after
      BeginClose - is simply waited for: it isn't stuck.) }
    if (not FScanner.Finished) and (FScanner.LastAliveAgeMs > 1000) then
    begin
      FScanner.Abandon;
      FAbandonedScanners.Add(FScanner);
      FScanner := nil;
    end
    else
      FScanner.Shutdown;
  end;
end;

function TMView.CreateScanner: TDirectoryScanner;
begin
  Result := TDirectoryScanner.Create;
  Result.OnStartReady := @HandleStartReady;
  Result.OnTreeReady := @HandleTreeReady;
end;

{ The scanner hangs in the file system and the user wants something
  else: leave it (it can't be stopped) and start a new one. }
procedure TMView.ReplaceScanner;
begin
  if FScannerReplacements >= MaxScannerReplacements then
    Exit;
  Inc(FScannerReplacements);
  FScanner.Abandon;
  FAbandonedScanners.Add(FScanner);
  FScanner := CreateScanner;
  FScannerNoteShown := False;
end;

{ VV's commands as the file manager's buttons can send them (Double
  Commander's cm_ViewerCommand cmd=<name>): TAB-separated name=caption,
  in the order of the Mouse & keys page; RapidKey (needs a digit key) left
  out. Day 40. }
function CommandFieldsForFM: string;
var
  A: TMouseAction;
  Caption: string;
begin
  Result := '';
  for A := Succ(Low(TMouseAction)) to High(TMouseAction) do
  begin
    if A = maRapidKey then
      Continue;
    Caption := StringReplace(MouseActionCaption(A), 'Total Commander', FMName, [rfReplaceAll]);
    Caption := StringReplace(StringReplace(Caption, #9, ' ', [rfReplaceAll]), '=', '-', [rfReplaceAll]);
    if Result <> '' then
      Result := Result + #9;
    Result := Result + MouseActionName(A) + '=' + Caption;
  end;
end;

procedure TMView.Initialize;
var
  CacheMB, Workers: Integer;
begin
  FConfig.Load;
  LoadMouseProfile;

  FNavigator.Recursive := FConfig.Recursive;
  FNavigator.WrapAround := FConfig.WrapAround;
  FNavigator.WrapScope := FConfig.WrapScope;
  FNavigator.ClimbUp := FConfig.ClimbUp;
  FNavigator.SetSortMode(FConfig.SortMode);

  FRenderer.ZoomStepPercent := FConfig.ZoomStepPercent;
  FRenderer.SmallImageZoom := FConfig.SmallImageZoom;
  { Before the scheduler starts its workers, which read it. }
  FMediaLoader.AutoRotate := FConfig.AutoRotate;
  FMediaLoader.UseWic := FConfig.UseWic;
  FMediaLoader.UseWicQuickView := FConfig.UseWicQuickView;
  FRenderer.ShowInfo := FConfig.ShowInfo;
  FRenderer.ShowDiagnostics := FConfig.ShowDiagnostics;
  FRenderer.OverlaySolid := FConfig.OverlaySolid;
  FRenderer.SetOverlayColorName(FConfig.OverlayColor);
  FRenderer.InfoFontName := FConfig.InfoFont;
  FRenderer.InfoFontSize := FConfig.InfoFontSize;
  FRenderer.OnImagePainted := @HandleImagePainted;
  FRenderer.SetMessage('');

  CacheMB := FConfig.CacheSizeMB;
  if CacheMB <= 0 then
    CacheMB := AutomaticCacheSizeMB;
  FCache := TImageCache.Create(CacheMB);

  Workers := FConfig.DecodeThreads;
  if Workers <= 0 then
    Workers := AutomaticWorkerCount;
  FScheduler := TJobScheduler.Create(FMediaLoader, Workers);
  FScheduler.DecodeDelayMs := FConfig.DecodeDelayMs;
  FScheduler.OnImageReady := @HandleImageReady;

  { Folders come only from the scanner (Day 19). }
  FNavigator.ReadsDisk := False;
  FScanner := CreateScanner;

  { The preview strip (Day 27): drawn only when it is open. }
  FStrip := TPreviewStrip.Create;
  FStripThumbs := TFolderThumbs.Create;
  FDirPeek := TDirPeek.Create;
  FDirPeek.OnResult := @HandleDirPeek;
  FStripThumbs.OnThumb := @HandleStripThumb;
  FStripPress := -1;
  { The sort panel (Phase G): drawn only when it is open. }
  FPanel := TSortPanel.Create(FConfig.SortFolders);
  FPanel.EdgeDelayMs := FConfig.SortEdgeDelayMs;
  FPanel.EdgeWidth := FConfig.SortEdgeWidth;
  FPanel.Lines := FConfig.SortPanelLines;
  FPanel.Pinned := FConfig.SortPinned;
  FPanel.FooterText := 'double-click:' + LineEnding + 'left = copy,  right = move';
  FPanelPress.Part := ppNone;
  FPanelPress.Slot := -1;
  FSortSaveSlot := -1;
  FSlotClickSlot := -1;
  FDoubleClickMs := SystemDoubleClickMs;
  { Icons: read when the panel first opens, not at start-up. }
  FIcons := TSortIcons.Create;
  FIcons.OnChanged := @HandleIconsChanged;
  FPanel.OnSlotIcon := @PanelSlotIcon;
  FPanel.OnSlotPreview := @PanelSlotPreview;
  FPanel.OnSlotMissing := @PanelSlotMissing;
  FPanel.OnEntryThumb := @PanelEntryThumb;
  FPanel.OnEntryPreview := @PanelEntryPreview;
  FPanel.OnEntryDetails := @PanelEntryDetails;
  { The edition's overlay layers repaint the view (uExtensions, M0). }
  OnOverlayChanged := @HandleOverlayLayerChanged;
  OnAimLoupe := @HandleAimLoupe;
  RegisterFigureSource(@FigureSource);
  RegisterImagePixelsSource(@PixelsSource);
  RegisterShowImage(@ShowEditionImage);
  OnViewerNote := @StatusNote;
  if FPanel.Pinned then
    FPanel.Show;

  { The filter panel (Phase H), at the left edge; the same edge timing. }
  FFilters := NeutralFilters;
  FFilterPanel := TFilterPanel.Create;
  FFilterPanel.EdgeDelayMs := FConfig.SortEdgeDelayMs;
  FFilterPanel.EdgeWidth := FConfig.SortEdgeWidth;
  FFilterPanel.Pinned := FConfig.FilterPinned;
  if FFilterPanel.Pinned then
    FFilterPanel.Show;
  PanelOpacityPercent := FConfig.PanelOpacity;
  ArchivesEnabled := FConfig.Archives;
  { VV's commands for the file manager's buttons (Day 40). }
  SetFileManagerCommands(CommandFieldsForFM);
  FFollowMode := FConfig.FollowTotalCommander;
  if FileManager = nil then
    FFollowMode := 0;            { no file manager chosen (DirManager=0) }
  if FFollowMode > 0 then
    FFollowLastOn := FFollowMode;
  UpdateFollowBadge;    { there from the start, see-through until it follows }
  { [Filters] AutoFilter: Auto for every image from the start. }
  FAutoOn := FConfig.AutoFilter;
  FFilterPanel.AutoOn := FAutoOn;
  { A damaged ini was restored (1.1): said once, a moment after the
    start (PumpDeliveries). }
  FIniNoteWarns := IniNoteWarns;
  FIniNote := TakeIniNote;
  FIniNoteAtMs := NowMs + 1500;
end;

procedure TMView.AttachView(ASurface: TWinControl; ARenderer: TRenderer);
begin
  FSurface := ASurface;
  FPanelViewW := 0;    { the panel's layout follows the new surface }
  if (ARenderer = nil) or (ARenderer = FRenderer) then
    Exit;
  ARenderer.ZoomStepPercent := FRenderer.ZoomStepPercent;
  ARenderer.SmallImageZoom := FRenderer.SmallImageZoom;
  ARenderer.ShowInfo := FRenderer.ShowInfo;
  ARenderer.ShowDiagnostics := FRenderer.ShowDiagnostics;
  ARenderer.OverlaySolid := FConfig.OverlaySolid;
  ARenderer.SetOverlayColorName(FConfig.OverlayColor);
  ARenderer.InfoFontName := FConfig.InfoFont;
  ARenderer.InfoFontSize := FConfig.InfoFontSize;
  ARenderer.EditMode := FRenderer.EditMode;
  ARenderer.SetFilters(FFilters);
  ARenderer.Lens := FRenderer.Lens;
  ARenderer.SetBadge(FRenderer.BadgeText, FRenderer.BadgeStyle);
  ARenderer.BadgeOn := FRenderer.BadgeOn;
  FLensDragging := False;
  if ARenderer.Lens.Active then
    ASurface.Cursor := crCross;
  ARenderer.OnImagePainted := @HandleImagePainted;
  ARenderer.SetMessage('');
  FRenderer.Free;
  FRenderer := ARenderer;
  UpdatePanel;
  UpdateFilterPanel;
end;

procedure TMView.SetDisplaySize(AWidth, AHeight: Integer);
begin
  if (AWidth <= 0) or (AHeight <= 0) then
    Exit;
  if (AWidth = FPreviewWidth) and (AHeight = FPreviewHeight) then
    Exit;
  FPreviewWidth := AWidth;
  FPreviewHeight := AHeight;
  { Cached quick views were made for the old size. Remade once the
    size has been stable for a moment (PumpDeliveries), not for every
    step of a drag. }
  FSizeChanged := True;
  FSizeChangedMs := NowMs;
end;

procedure TMView.Start(const AParam: string; AFlat: Boolean);
begin
  FOpenFlat := AFlat;
  if AParam <> '' then
    OpenMedia(AParam)
  else if FConfig.LastDirectory <> '' then
    OpenMedia(FConfig.LastDirectory, FConfig.LastFile)   { the scanner says if it's gone }
  else
  begin
    { No last session (the settings editor's "View images" on a new
      installation). }
    FOpenFlat := False;
    ShowMessageText(EditionText(NoStartMessage));
  end;
end;

{ APath opens a drive root (a folder like C:\ or \\server\share, or an
  image directly in one). By the name only: no disk access here. }
function OpensDriveRoot(const APath: string): Boolean;
var
  P, D: string;

  function IsRoot(const AFolder: string): Boolean;
  begin
    Result := (AFolder <> '')
      and SameText(ExcludeTrailingPathDelimiter(ExtractFileDrive(AFolder)), AFolder);
  end;

begin
  P := ExcludeTrailingPathDelimiter(TNavigator.FullPath(APath));
  if IsRoot(P) then
    Exit(True);
  D := ExcludeTrailingPathDelimiter(ExtractFileDir(P));
  Result := IsRoot(D) and IsSupportedImageFile(P);
end;

{ Spec §11: the first image has priority over everything, including
  knowing the rest of the tree. The scanner resolves the path and
  lists the start folder first (HandleStartReady: the first image goes
  to a worker at once), then scans the tree (HandleTreeReady). Nothing
  here touches the disk (Day 19). }
procedure TMView.OpenMedia(const APath: string; const ASelectFile: string;
  AKeepCache: Boolean);
var
  Recurse: Boolean;
begin
  FKeepScratch := False;   { StartWithPaste sets it again, after this }
  FClimbing := False;      { ClimbUp sets it again, after this }
  FClimbFrom := '';
  FRequested := APath;
  if not FTryingParent then
    FNotFound := '';
  FTryingParent := False;
  FTreeStepWaiting := False;   { a step for the old tree }
  { The scanner is stuck in an earlier request: a new one wouldn't be
    looked at. }
  if FScanner.LastAliveAgeMs > ScannerStuckMs then
    ReplaceScanner;

  FCommandMs := NowMs;
  FDirection := 1;
  FNoRoom.Clear;
  FSkim := False;
  FLastNavMs := 0;
  FStepCount := 0;
  { New lists may name other versions of the files. }
  if not AKeepCache then
    FCache.Clear;
  { Following Total Commander: its folder only, no subfolders. A drive
    root: without them too, unless [Navigation] RecurseFromDriveRoot
    (user, Day 24). }
  Recurse := UseRecursive and (FConfig.RecurseFromRoot or not OpensDriveRoot(APath))
    and not FOpenFlat;
  FOpenFlat := False;
  FNavigator.Recursive := Recurse;
  FScanGeneration := FScanner.Request(APath, ASelectFile, Recurse, FUrgentScan);
  FUrgentScan := False;

  if not FQuietRescan then
    ShowStatus('opening ' + APath + ' ...', 0);
  if not FNavigator.HasCurrentImage then
  begin
    FRenderer.SetMessage('Opening   ' + APath + '  ...');
    Refresh;
  end;
end;

{ UI thread: the scanner has resolved what to open and listed its
  folder. Takes ownership of AStart. }
procedure TMView.HandleStartReady(AStart: TScanStart);
var
  I: Integer;
  FromFollow, Quiet: Boolean;
  QuietFile: string;
begin
  try
    if AStart.Generation <> FScanGeneration then
      Exit;   { from an older request }
    { Following Total Commander: the folder asked for is answered (also
      when it wasn't found). }
    FromFollow := FFollowOpening;
    FFollowOpening := False;
    ShowStatus('', 0);
    { The background refresh after a missing file (Dec 15 2026): the
      image on screen now stays (the user may have stepped on meanwhile). }
    Quiet := FQuietRescan;
    FQuietRescan := False;
    QuietFile := '';
    if Quiet then
      QuietFile := FNavigator.CurrentFileName;
    if not AStart.Found then
    begin
      FClimbing := False;
      { 1.3 (user: the last session's folder was gone - "Not found" and
        nothing worked): the nearest folder above that is there. Not for
        Total Commander's folder (it decides) or a pasted image. }
      if not (FKeepScratch and FShowingPaste) and not FromFollow
        and TryParentOf(AStart.RequestedPath) then
        Exit;
      if FNotFound = '' then
        FNotFound := AStart.RequestedPath;
      if FKeepScratch and FShowingPaste then
        ShowStatus('not found: ' + FNotFound, 6000)
      else
        ShowMessageText('Not found:   ' + FNotFound);
      FNotFound := '';
      FKeepScratch := False;
      Exit;
    end;

    FNavigator.OpenListed(AStart.Root, AStart.TargetDirectory, AStart.Listing,
      AStart.TargetFile);
    if Quiet then
    begin
      if QuietFile <> '' then
        FNavigator.SelectFile(QuietFile);
      { Archive mode's refresh (Dec 23 2026): its own note. }
      if FArchiveNote <> '' then
        ShowStatus(FArchiveNote + '  (folder refreshed)', 6000)
      else if FMissingCount = 1 then
        ShowStatus('folder refreshed (1 missing file dropped)', 5000)
      else
        ShowStatus(Format('folder refreshed (%d missing files dropped)', [FMissingCount]), 5000);
      FMissingCount := 0;
      FArchiveNote := '';
    end;
    if FNotFound <> '' then
    begin
      ShowStatus('not found: ' + FNotFound + '   - browsing ' + AStart.Root + ' instead', 8000);
      FNotFound := '';
    end;
    { Following Total Commander: its cursor moved on meanwhile. }
    if (FFollowWanted <> '') and not SameText(FFollowWanted, FNavigator.CurrentFileName) then
      FNavigator.SelectFile(FFollowWanted);
    FFollowWanted := '';
    { Moves still under way (sorting): listed before they happened. }
    for I := 0 to High(FMoves) do
      FNavigator.RemoveFile(FMoves[I].Source);
    FConfig.LastDirectory := FNavigator.RootDirectory;
    FLastStep := cmdNextImage;
    FSkipCount := 0;
    FSkipStartFile := FNavigator.CurrentFileName;
    { Pasted on the settings screen: the image stays; the files are
      there for the next step. }
    if FKeepScratch and FShowingPaste then
    begin
      FKeepScratch := False;
      UpdateWanted;
      UpdateInfo;
      Refresh;
    end
    else
    begin
      FKeepScratch := False;
      ShowCurrent;
    end;
  finally
    AStart.Free;
  end;
end;

{ "3 videos" (the info line, an empty folder; Day 24). }
function VideoCountText(ACount: Integer): string;
begin
  if ACount = 1 then
    Result := '1 video'
  else
    Result := IntToStr(ACount) + ' videos';
end;

{ Shows the navigator's current file: from the cache if possible,
  otherwise keeps the previous image on screen until it arrives. }
procedure TMView.ShowCurrent;
var
  FileName: string;
  Cached: IDecodedImage;
begin
  if not FNavigator.HasCurrentImage then
  begin
    FPendingFile := '';
    StopAnimation;
    FShowingPaste := False;
    FCurrentImage := nil;
    FShownFile := '';
    UpdateWanted;               { nothing wanted: stops all jobs }
    FRenderer.SetImage(nil);
    if FNavigator.TreeReady then
    begin
      { A folder of videos only: say so, not just "nothing" (Day 24). }
      if FNavigator.VideoCount > 0 then
        FRenderer.SetMessage('No images found in   ' + FNavigator.RootDirectory
          + '   -   ' + VideoCountText(FNavigator.VideoCount) + ' (' + EditionTitle + ' shows images only)')
      else
        FRenderer.SetMessage('No images found in   ' + FNavigator.RootDirectory);
    end
    else
      FRenderer.SetMessage('Looking for images in   ' + FNavigator.RootDirectory + '  ...');
    UpdateInfo;
    Refresh;
    Exit;
  end;

  FileName := FNavigator.CurrentFileName;
  FConfig.LastFile := FileName;
  { A pasted image gives way to the file (the next step). }
  FShowingPaste := False;
  PruneImageUndo;           { the unsaved images' undo goes with them }

  { Another file: the animation shown stops (its last frame stays until
    the new image arrives) and no longer holds its frames in memory. }
  if Assigned(FAnimImage) and not SameText(FAnimImage.Key.FileName, FileName) then
    StopAnimation;

  { A new current image: the pause before its full-size decode starts
    now (see UpdateWanted, PumpDeliveries). }
  if not SameText(FileName, FShownFile) then
  begin
    FShownFile := FileName;
    FShownSinceMs := NowMs;
    { The magnifier wants the real pixels at once. }
    FFullAllowed := (FConfig.RefineDelayMs <= 0) or MagnifierOn;
    { Archive mode (Dec 23 2026): noted while On. }
    ArchiveNoteShown(FileName);
  end;

  { Lists that follow a folder (Dec 15 2026). }
  FollowSortList;

  Cached := FCache.GetByName(FileName);
  { Only the thumbnail was readable, the file itself failed: show the
    failure (and skip it if placeholders are off), not the thumbnail. }
  if (Cached <> nil) and (not Cached.IsError) and (Cached.Quality < qlScreen)
    and FCache.HasError(FileName) and (FCache.ErrorOf(FileName) <> nil) then
    Cached := FCache.ErrorOf(FileName);
  FLastWasHit := Cached <> nil;
  { A preview is shown at once, but the real image is still to come. }
  if (Cached <> nil) and (Cached.IsError or (Cached.Quality >= qlScreen)
    or FCache.HasError(FileName)) then
    FPendingFile := ''
  else
    FPendingFile := FileName;

  { The wanted set first: it also sets the cache's eviction window. }
  UpdateWanted;

  if Cached <> nil then
    Display(Cached)
  else
  begin
    UpdateInfo;
    UpdateDiagnostics;
    Refresh;
  end;
end;

{ Tells the scheduler what should exist now (spec §5.3), and the cache
  which files matter most. Cheap enough to run after every step and
  every delivery. }
procedure TMView.UpdateWanted;
var
  Wanted: TWantedItems;
  Window, Ahead, Behind, Neighbors, PreviewFiles: TStringArray;
  NeighborPriority: array of TJobPriority;
  Current, Name: string;
  Cached: IDecodedImage;
  I, N, A, B, W: Integer;
  Room, Size, Estimate: Int64;
  CanPreview, NeedsScreen: Boolean;

  function InWindow(const AName: string): Boolean;
  var
    K: Integer;
  begin
    Result := False;
    for K := 0 to W - 1 do
      if SameText(Window[K], AName) then
        Exit(True);
  end;

  procedure Want(const AFileName: string; AQuality: TQualityLevel; APriority: TJobPriority);
  begin
    SetLength(Wanted, N + 1);
    Wanted[N].FileName := AFileName;
    Wanted[N].Quality := AQuality;
    Wanted[N].Priority := APriority;
    Inc(N);
  end;

begin
  Wanted := nil;
  N := 0;

  if not FNavigator.HasCurrentImage then
  begin
    Window := nil;
    FCache.SetWindow(Window);
    FScheduler.Reconcile(Wanted, FPreviewWidth, FPreviewHeight);
    Exit;
  end;

  Current := FNavigator.CurrentFileName;
  Room := FCache.BudgetBytes - FCache.BytesOf(Current);

  { The current image: Preview, Screen, then Full (spec §7.1). A
    decode that failed (e.g. Full out of memory) is not retried. Room
    is kept for the Full version before any neighbour gets some. }
  Cached := FCache.GetByName(Current);
  CanPreview := MayHavePreview(Current) and (FNoPreview.IndexOf(Current) < 0);
  if Cached = nil then
  begin
    { The thumbnail is read in a millisecond or two; the Screen decode
      runs next to it (or, with one worker, right after it). Skim:
      the thumbnail only, if there is one. }
    if CanPreview then
      Want(Current, qlPreview, jpDisplay);
    if not (FSkim and CanPreview) then
      Want(Current, qlScreen, jpDisplay);
  end
  else if (not Cached.IsError) and not FCache.HasError(Current) then
  begin
    if Cached.Quality = qlPreview then
    begin
      if not FSkim then
        Want(Current, qlScreen, jpDisplay);
    end
    { Full only after a short pause on this image, or when the user
      zooms in (RefineDelayMs): while browsing, the quick view is all
      that is seen, and a 100 MP decode would only keep a worker busy. }
    else if (Cached.Quality < qlFull) and FFullAllowed and not FSkim then
      Want(Current, qlFull, jpRefine);
    { The room is kept free for the full size (and its screen copy)
      either way, and for the Screen version still to come. }
    if Cached.Quality < qlFull then
      Dec(Room, Int64(Cached.FullWidth) * Int64(Cached.FullHeight) * 4
        + Int64(FPreviewWidth) * Int64(FPreviewHeight) * 4);
    if Cached.Quality = qlPreview then
      Dec(Room, Int64(FPreviewWidth) * Int64(FPreviewHeight) * 4);
  end;

  { Previews ahead: tiny, from the start of the file only. First in
    the queue among the neighbours, so the next steps show at least a
    thumbnail at once. }
  PreviewFiles := nil;
  if FConfig.PreviewAhead > 0 then
    PreviewFiles := FNavigator.FilesAhead(FConfig.PreviewAhead, FDirection);
  for I := 0 to High(PreviewFiles) do
  begin
    Name := PreviewFiles[I];
    if MayHavePreview(Name) and (FNoPreview.IndexOf(Name) < 0)
      and not FCache.Contains(Name) and (FNoRoom.IndexOf(Name) < 0) then
      Want(Name, qlPreview, jpAhead);
  end;

  { Neighbours in order of importance: a step behind counts as two
    steps ahead (a1, a2, b1, a3, a4, b2, ...). }
  { Skim: no Screen preloads, the user is past them before they are
    done. }
  if FSkim then
  begin
    Ahead := nil;
    Behind := nil;
  end
  else
  begin
    Ahead := FNavigator.FilesAhead(FConfig.PreloadCount, FDirection);
    Behind := FNavigator.FilesAhead(FConfig.PreloadBehind, -FDirection);
  end;
  SetLength(Neighbors, Length(Ahead) + Length(Behind));
  SetLength(NeighborPriority, Length(Neighbors));
  A := 0;
  B := 0;
  W := 0;
  while (A < Length(Ahead)) or (B < Length(Behind)) do
  begin
    if (A < Length(Ahead)) and ((B >= Length(Behind)) or (A + 1 <= 2 * (B + 1))) then
    begin
      Neighbors[W] := Ahead[A];
      NeighborPriority[W] := jpAhead;
      Inc(A);
    end
    else
    begin
      Neighbors[W] := Behind[B];
      NeighborPriority[W] := jpBehind;
      Inc(B);
    end;
    Inc(W);
  end;

  { Only as many neighbours as fit in the cache next to the current
    image (spec §13, "effective preload count"). Otherwise a preloaded
    image would push out another one, which would then be wanted and
    decoded again, forever. }
  Estimate := FTypicalBytes;
  if Estimate <= 0 then
    Estimate := Int64(FPreviewWidth) * Int64(FPreviewHeight) * 4;

  SetLength(Window, 1 + Length(Neighbors) + Length(PreviewFiles));
  Window[0] := Current;
  W := 1;
  for I := 0 to High(Neighbors) do
  begin
    Name := Neighbors[I];
    { Only a preview (or nothing) cached: the Screen version is still
      to come, count its size. }
    NeedsScreen := (FCache.BestQuality(Name) < qlScreen) and not FCache.HasError(Name);
    if NeedsScreen then
      Size := Max(FCache.BytesOf(Name), Estimate)
    else
      Size := FCache.BytesOf(Name);
    if Size > Room then
      Break;
    Dec(Room, Size);
    Window[W] := Name;
    Inc(W);

    if NeedsScreen and (FNoRoom.IndexOf(Name) < 0) then
      Want(Name, qlScreen, NeighborPriority[I]);
  end;
  { The previews ahead stay in the cache too, behind the neighbours. }
  for I := 0 to High(PreviewFiles) do
  begin
    Name := PreviewFiles[I];
    if InWindow(Name) then
      Continue;
    if FCache.Contains(Name) then
      Size := FCache.BytesOf(Name)
    else
      Size := PreviewEstimateBytes;
    if Size > Room then
      Break;
    Dec(Room, Size);
    Window[W] := Name;
    Inc(W);
  end;
  SetLength(Window, W);
  FCache.SetWindow(Window);

  FScheduler.Reconcile(Wanted, FPreviewWidth, FPreviewHeight);
end;

{ AUpgrade: a better version of the image already shown; keep the
  view, and it doesn't count as a new image for the measurements. }
procedure TMView.Display(const AImage: IDecodedImage; AUpgrade: Boolean);
begin
  { A 3D model turned or cut here (1.3): a better version of its file
    is the start view; the model is drawn again as it is set (for the
    window's new size, say). }
  if AUpgrade and FStlActive and FStlOwn and Assigned(AImage)
    and SameImageKey(AImage.Key, FStlKey) then
  begin
    StlViewChanged;
    Exit;
  end;
  FCurrentImage := AImage;
  if not AUpgrade then
    StlNewImage(AImage);
  Inc(FHistGen);
  { Another file: unfiltered again, unless the filters are locked. }
  if not AUpgrade then
    FiltersForNewImage(AImage);
  FRenderer.SetImage(AImage, AUpgrade);
  if (FCommandMs > 0) and not AUpgrade then
  begin
    FRenderer.StartLatency(FCommandMs);
    FCommandMs := 0;
  end;
  { Another image: the selection was for the old one. (A better version
    of the same image keeps it: the same original pixels.) }
  if not AUpgrade then
    ClearSelection;
  { Auto for every image: this image's own black / white point (also
    when its better version arrives). }
  if FAutoOn and Assigned(AImage) and not AImage.IsError then
    ApplyAuto(False);
  { The preview strip pinned in the last session (1.1): open again with
    the first image of the folder. }
  if (not FStripRestored) and FNavigator.HasCurrentImage and Assigned(FSurface) then
  begin
    FStripRestored := True;
    if FConfig.PreviewStrip then
      SetPreviewStrip(True, False);
  end;
  { Animated: play (not while skimming past it). }
  if Assigned(AImage) and (AImage.Animation <> nil) and not FSkim then
    StartAnimation(AImage)
  else
    StopAnimation;
  UpdateInfo;
  UpdateDiagnostics;
  Refresh;

  if (not AUpgrade) and AImage.IsError and not FConfig.PlaceholderForBadImages then
    SkipBadImage;
end;

{ ---- 3D models (1.3) ---- }

{ Another image on screen: a model gets its controls (the start view),
  anything else none. }
procedure TMView.StlNewImage(const AImage: IDecodedImage);
var
  Model: IStlModel;
begin
  if Assigned(FStlTimer) then
    FStlTimer.Enabled := False;
  FStlStage := 0;
  FStlOwn := False;
  FStlInfo := '';
  FStlActive := Assigned(AImage) and not AImage.IsError and not FShowingPaste
    and IsStlFileName(AImage.Key.FileName);
  if FStlActive then
  begin
    FStlKey := AImage.Key;
    FStlSection.View := FStlSection.StartView;
    try
      Model := StlModelFor(FStlKey);
      FStlInfo := Format('%d triangles   %s', [Model.TriangleCount, Model.SizeText]);
    except
      FStlInfo := '';
    end;
  end;
  FStlSection.Active := FStlActive;
  FRenderer.ModelShown := FStlActive;
  FRenderer.ModelTurn := FStlSection.View.Turn;
  { Drawn live by the graphics card, if it can (1.3). }
  if FStlActive then
    FRenderer.Model := Model
  else
  begin
    FRenderer.Model := nil;
    StopStlPicture;
  end;
  FRenderer.ModelView := FStlSection.View;
end;

{ The model drawn as set, in place of the picture shown (the zoom and
  the place stay). AQuality: sharp (twice the size); else quick. }
procedure TMView.StlRender(AQuality: Boolean);
var
  Img: IDecodedImage;
begin
  if not FStlActive then
    Exit;
  Img := RenderStlImage(FStlKey, FStlSection.View, FPreviewWidth, FPreviewHeight, AQuality);
  if Img.IsError then
  begin
    ShowStatus('3D model: ' + Img.ErrorMessage, 4000);
    Exit;
  end;
  FStlOwn := True;
  FCurrentImage := Img;
  Inc(FHistGen);
  FRenderer.SetImage(Img, True);
  UpdateInfo;
  UpdateDiagnostics;
  Refresh;
end;

{ The view changed: drawn quickly as soon as the pending input is
  through (many wheel notches: one picture), sharp a moment later. }
procedure TMView.StlViewChanged;
begin
  if not FStlActive then
    Exit;
  FRenderer.ModelTurn := FStlSection.View.Turn;
  FRenderer.ModelView := FStlSection.View;
  { 1.3: the graphics card draws the model as set at the next frame;
    the picture (stage 2, a moment later) is made by a thread. }
  if FRenderer.DrawsModel and (FRenderer.Model <> nil) then
  begin
    FStlOwn := True;
    if FStlThread <> nil then
      TStlPictureThread(FStlThread).Cancel;
  end;
  { The panel (open: drawn again for a changed row) at most every 150 ms
    while the model is being turned. }
  if NowMs - FStlPanelMs >= 150 then
  begin
    FStlPanelMs := NowMs;
    FStlPanelLate := False;
    UpdateFilterPanel;
  end
  else
    FStlPanelLate := True;
  if FStlTimer = nil then
  begin
    FStlTimer := TTimer.Create(nil);
    FStlTimer.Enabled := False;
    FStlTimer.OnTimer := @HandleStlTimer;
  end;
  FStlStage := 1;
  FStlTimer.Enabled := False;
  FStlTimer.Interval := 1;
  FStlTimer.Enabled := True;
  Refresh;
end;

procedure TMView.HandleStlTimer(Sender: TObject);
var
  Live: Boolean;
begin
  FStlTimer.Enabled := False;
  { Drawn live (1.3): no quick picture; the sharp one by a thread. }
  Live := FRenderer.DrawsModel and (FRenderer.Model <> nil);
  if FStlPanelLate and (NowMs - FStlPanelMs >= 150) then
  begin
    FStlPanelMs := NowMs;
    FStlPanelLate := False;
    UpdateFilterPanel;
  end;
  case FStlStage of
    1:
      begin
        if not Live then
          StlRender(False);
        FStlStage := 2;
        { Live: the sharp picture is only for copy / save / the filters'
          copy - made once the model has rested a while, so it doesn't
          take a processor core between two turns (speed, user). }
        if Live then
          FStlTimer.Interval := 1500
        else
          FStlTimer.Interval := 400;
        FStlTimer.Enabled := True;
      end;
    2:
      begin
        FStlStage := 0;
        if FStlPanelLate then
        begin
          FStlPanelLate := False;
          UpdateFilterPanel;
        end;
        if Live then
          StartStlPicture
        else
          StlRender(True);
      end;
  end;
end;

{ The sharp picture of the model as set, by a thread (1.3); one at a
  time: a running one is cancelled and this one follows when it ends. }
procedure TMView.StartStlPicture;
begin
  if not FStlActive then
    Exit;
  if FStlThread <> nil then
  begin
    TStlPictureThread(FStlThread).Cancel;
    FStlRedo := True;
    Exit;
  end;
  FStlRedo := False;
  FStlThread := TStlPictureThread.Create(FStlKey, FStlSection.View, FPreviewWidth, FPreviewHeight);
end;

{ The delivery pump: the picture done? It becomes the image (not seen:
  the model is drawn live over it), if it still shows the model as set. }
procedure TMView.PollStlPicture;
var
  T: TStlPictureThread;
  Img: IDecodedImage;
begin
  { The card could not draw it after all: pictures, as on the CPU. }
  if FRenderer.ModelFallback then
  begin
    FRenderer.ModelFallback := False;
    if FStlActive then
    begin
      ShowStatus('3D model: drawn in software (' + FRenderer.Description + ')', 4000);
      StlRender(True);
    end;
  end;
  if (FStlThread = nil) or not FStlThread.Finished then
    Exit;
  T := TStlPictureThread(FStlThread);
  FStlThread := nil;
  T.WaitFor;
  Img := T.Picture;
  if FStlActive and Assigned(Img) and not Img.IsError and SameImageKey(T.Key, FStlKey)
    and SameStlView(T.View, FStlSection.View) then
  begin
    FCurrentImage := Img;
    Inc(FHistGen);
    { Drawn live: the card shows the model anyway; the picture is not
      uploaded (a 4K picture's upload made the next turn stutter). }
    if not (FRenderer.DrawsModel and (FRenderer.Model <> nil)) then
    begin
      FRenderer.SetImage(Img, True);
      Refresh;
    end;
    UpdateInfo;
  end;
  T.Free;
  if FStlRedo then
    StartStlPicture;
end;

procedure TMView.StopStlPicture;
begin
  FStlRedo := False;
  if FStlThread = nil then
    Exit;
  TStlPictureThread(FStlThread).Cancel;
  FStlThread.WaitFor;
  FreeAndNil(FStlThread);
end;

{ The rotate mode turns the model around its vertical axis: + =
  clockwise, seen from above. }
procedure TMView.StlTurn(ADegrees: Double);
var
  View: TStlView;
begin
  View := FStlSection.View;
  View.Turn := View.Turn - ADegrees;
  while View.Turn > 180 do
    View.Turn := View.Turn - 360;
  while View.Turn <= -180 do
    View.Turn := View.Turn + 360;
  FStlSection.View := View;
  StlViewChanged;
end;

{ A drag with the left button (user): left / right turns the model
  around its vertical axis, up / down tilts it (the elevation), half a
  degree per pixel - the STL viewer's left drag. }
procedure TMView.StlOrbit(ADX, ADY: Double);
var
  View: TStlView;
begin
  View := FStlSection.View;
  View.Turn := View.Turn + ADX * 0.5;
  while View.Turn > 180 do
    View.Turn := View.Turn - 360;
  while View.Turn <= -180 do
    View.Turn := View.Turn + 360;
  View.Tilt := EnsureRange(View.Tilt + ADY * 0.5, -90, 90);
  if SameStlView(View, FStlSection.View) then
    Exit;
  FStlSection.View := View;
  StlViewChanged;
end;

procedure TMView.HandleStlSectionChange(Sender: TObject);
begin
  FStlPanelMs := 0;      { a row changed by the user: the panel at once }
  StlViewChanged;
end;

{ Plays an animated image from its first frame (which is on screen
  already: it is the image's Bitmap). }
procedure TMView.StartAnimation(const AImage: IDecodedImage);
begin
  StopAnimation;
  if (AImage = nil) or AImage.IsError or (AImage.Animation = nil)
    or (AImage.FrameCount < 2) then
    Exit;
  FAnimImage := AImage;
  FAnimCursor := AImage.Animation.CreateCursor;
  FAnimClock := TFrameClock.Create(AImage.FrameCount, @AnimationDelay,
    AImage.Animation.PlayCount);
  FAnimClock.Start(NowMs);
  if FAnimTimer = nil then
  begin
    FAnimTimer := TTimer.Create(nil);
    FAnimTimer.Enabled := False;
    FAnimTimer.OnTimer := @HandleAnimationTimer;
  end;
  FAnimTimer.Interval := Max(1, Round(FAnimClock.MsUntilNext(NowMs)));
  FAnimTimer.Enabled := True;
  { The dir preview (1.1): the GIF's time starts when it starts playing,
    not when its first frame came. }
  if (FDirFolder <> '') and (FDirNextMs <> 0) then
    FDirNextMs := NowMs + FConfig.DirPreviewDelayMs;
end;

procedure TMView.StopAnimation;
begin
  if Assigned(FAnimTimer) then
    FAnimTimer.Enabled := False;
  { The cursor reads the animation: free it first. }
  FreeAndNil(FAnimCursor);
  FreeAndNil(FAnimClock);
  FAnimImage := nil;
end;

function TMView.AnimationDelay(AIndex: Integer): Integer;
begin
  if Assigned(FAnimImage) then
    Result := FAnimImage.FrameDelayMs(AIndex)
  else
    Result := 100;
end;

{ The next frame, if one is due. The frame is a new bitmap handed to
  the renderer as "the same image, keep the view", so zoom, pan and
  rotation stay. While the renderer is still uploading the previous
  frame (a large GIF), nothing is built: the clock then skips frames
  instead of queueing them. }
procedure TMView.HandleAnimationTimer(Sender: TObject);
var
  Bmp: TBGRABitmap;
  Frame: IDecodedImage;
begin
  if (FAnimImage = nil) or (FAnimClock = nil) or (FAnimCursor = nil) then
  begin
    if Assigned(FAnimTimer) then
      FAnimTimer.Enabled := False;
    Exit;
  end;
  if FAnimImage <> FCurrentImage then
  begin
    StopAnimation;
    Exit;
  end;
  if FRenderer.IsUploading then
  begin
    FAnimTimer.Interval := AnimationRetryMs;
    Exit;
  end;

  if FAnimClock.Advance(NowMs) then
  begin
    Bmp := FAnimCursor.Frame(FAnimClock.Index);
    Frame := TDecodedImage.Create(FAnimImage.Key, FAnimImage.Quality, Bmp, nil,
      FAnimImage.DecodeMs, 0, FAnimImage.FullWidth, FAnimImage.FullHeight);
    FRenderer.SetImage(Frame, True);
    UpdateDiagnostics;
    Refresh;
  end;
  { Played as often as the file says: the last frame stays. }
  if FAnimClock.Finished then
  begin
    FAnimTimer.Enabled := False;
    UpdateDiagnostics;
    Refresh;
    Exit;
  end;
  FAnimTimer.Interval := Max(1, Round(FAnimClock.MsUntilNext(NowMs)));
end;

{ The current file can't be decoded and placeholders are off: move on
  in the direction of the last navigation. Each step decodes on the
  worker again, so this runs step by step, never in a blocking loop. }
procedure TMView.SkipBadImage;
var
  Moved: Boolean;
  Cached: IDecodedImage;
begin
  Inc(FSkipCount);
  if FSkipCount >= MaxSkippedFiles then
    Exit;

  if FLastStep = cmdPreviousImage then
    Moved := FNavigator.PreviousImage
  else
    Moved := FNavigator.NextImage;

  if not Moved then
    Exit;

  if not SameText(FNavigator.CurrentFileName, FSkipStartFile) then
    ShowCurrent
  else
  begin
    { Back where the user started. If that file is fine (the user came
      from it), show it; if it is bad too, every file failed: stop. }
    Cached := FCache.GetByName(FSkipStartFile);
    if (Cached = nil) or not Cached.IsError then
      ShowCurrent;
  end;
end;

{ A file found missing when it was loaded (Dec 15 2026, user): deleted
  or moved by another program (Double Commander, Total Commander, ...).
  No folder watching, no repeated scans: the file leaves the lists and
  the cache, the current image moves on in the direction of the last
  step, a message says so, and the folders are scanned again once in the
  background (more missing files meanwhile join that refresh). }
procedure TMView.HandleMissingFile(const AFileName: string);
var
  WasCurrent: Boolean;
begin
  FCache.DropFile(AFileName);
  WasCurrent := (not FShowingPaste) and SameText(AFileName, FNavigator.CurrentFileName);
  if WasCurrent then
    StopAnimation;
  FNavigator.RemoveFile(AFileName);
  { RemoveFile lands on the one after it: going backwards, the one before. }
  if WasCurrent and (FLastStep = cmdPreviousImage) and FNavigator.HasCurrentImage then
    FNavigator.PreviousImage;
  Inc(FMissingCount);
  ShowStatus('missing: ' + ExtractFileName(AFileName)
    + '  (deleted or moved by another program?) - skipped, the folder is being refreshed', 6000);
  { One refresh at a time; a lost one (no tree after 30 s) may be asked again. }
  if (not FMissingRescan) or (NowMs - FMissingRescanMs > 30000) then
  begin
    FMissingRescan := True;
    FMissingRescanMs := NowMs;
    { Not from inside the scheduler's delivery: next time round. }
    Application.QueueAsyncCall(@MissingRescan, 0);
  end;
  if WasCurrent then
    ShowCurrent
  else
  begin
    UpdateWanted;
    UpdateInfo;
    Refresh;
  end;
end;

{ The background refresh (cmdRescan, quietly): the cache is kept, the
  image on screen stays. }
procedure TMView.MissingRescan(AData: PtrInt);
begin
  { Shutting down (Shutdown has unhooked the scanner), a pasted image, nothing open. }
  if (FScanner = nil) or not Assigned(FScanner.OnStartReady) or FShowingPaste
    or (FNavigator.RootDirectory = '') then
  begin
    FMissingRescan := False;
    Exit;
  end;
  FQuietRescan := True;
  OpenMedia(FNavigator.RootDirectory, FNavigator.CurrentFileName, True);
end;

{ True if AImage holds the original's pixels (not a screen-size decode). }
function IsFullSize(const AImage: IDecodedImage): Boolean;
begin
  Result := (AImage <> nil) and not AImage.IsError
    and ((AImage.Quality = qlFull)
      or ((AImage.FullWidth <= 0) or (AImage.Bitmap = nil))
      or ((AImage.Bitmap.Width >= AImage.FullWidth) and (AImage.Bitmap.Height >= AImage.FullHeight)));
end;

{ UI thread, called by the scheduler when a decode has finished. }
procedure TMView.HandleImageReady(const AImage: IDecodedImage);
var
  SameFileShown: Boolean;
begin
  { A preload skipped because its drive has read errors (1.4, Day 40):
    not an error of the file, nothing kept; asked for again later. }
  if AImage.IsError and (AImage.ErrorMessage = DriveSkippedMessage) then
    Exit;

  { The file is gone (deleted / moved by another program, Dec 15 2026):
    out of the lists, on to the next one, the folders refreshed. }
  if AImage.IsError and (AImage.ErrorMessage = FileNotFoundMessage) then
  begin
    HandleMissingFile(AImage.Key.FileName);
    Exit;
  end;

  { A preview request for a file without a thumbnail: not an error of
    the file, just "don't ask again". The Screen decode follows. }
  if AImage.IsError and (AImage.ErrorMessage = NoPreviewMessage) then
  begin
    if FNoPreview.Count >= MaxNoPreviewNames then
      FNoPreview.Clear;
    FNoPreview.Add(AImage.Key.FileName);
    UpdateWanted;
    UpdateDiagnostics;
    Refresh;
    Exit;
  end;

  { The disk answers again for a file taken as stuck: forget that
    error, the real image counts. }
  if (not AImage.IsError) and IsDiskError(FCache.ErrorOf(AImage.Key.FileName)) then
    FCache.DropError(AImage.Key.FileName);

  { A preload that was pushed out again at once doesn't fit: don't ask
    for it again until the next step (see UpdateWanted). }
  if not FCache.Put(AImage) then
    FNoRoom.Add(AImage.Key.FileName);

  { Remember how big preloads are, for the room estimate. Reacts to
    larger images at once, to smaller ones slowly. }
  if (not AImage.IsError) and (AImage.Quality >= qlScreen)
    and ((AImage.Quality = qlScreen) or (AImage.Preview = nil))
    and not SameText(AImage.Key.FileName, FNavigator.CurrentFileName) then
  begin
    if AImage.SizeInBytes > FTypicalBytes then
      FTypicalBytes := AImage.SizeInBytes
    else
      FTypicalBytes := (3 * FTypicalBytes + AImage.SizeInBytes) div 4;
  end;

  { A pasted image is shown: the file's results only go to the cache. }
  if (not FShowingPaste) and SameText(AImage.Key.FileName, FNavigator.CurrentFileName) then
  begin
    if AImage.IsError or (AImage.Quality >= qlScreen) then
      FPendingFile := '';
    SameFileShown := Assigned(FCurrentImage)
      and SameText(FCurrentImage.Key.FileName, AImage.Key.FileName);
    if not SameFileShown then
      Display(AImage)                        { the image the user is waiting for }
    else if (AImage.Quality > FCurrentImage.Quality)
      and ((not FCurrentImage.IsError) or IsDiskError(FCurrentImage)) then
    begin
      FLastWasHit := False;
      Display(AImage, True);                 { Preview -> Screen -> Full: keep the view }
    end
    else if AImage.IsError and (FCurrentImage.Quality = qlPreview) then
      Display(AImage)                        { only the thumbnail was readable }
    else
      UpdateInfo;                            { "loading" may be over }
    { else: a late, smaller version of what is shown; cache only }
  end;

  { Copy image waited for the full picture (Day 25): only for the image
    still shown. }
  if (FCopyWanted <> '') and SameText(AImage.Key.FileName, FCopyWanted) then
  begin
    if not SameText(FCopyWanted, FNavigator.CurrentFileName) then
      FCopyWanted := ''
    else if AImage.IsError then
    begin
      FCopyWanted := '';
      ShowStatus('could not copy: ' + AImage.ErrorMessage, 5000);
    end
    else if IsFullSize(AImage) then
    begin
      FCopyWanted := '';
      CopyImage(AImage);
    end;
  end;

  { The cache changed: the next thing to decode may be different
    (Full of the current image, the next preload). }
  UpdateWanted;
  UpdateDiagnostics;
  Refresh;
end;

{ UI thread, called by the scanner when the tree is ready. }
procedure TMView.HandleTreeReady(ATree: TDirectoryTree; AGeneration: Cardinal);
begin
  if AGeneration <> FScanGeneration then
  begin
    ATree.Free;   { from an older request }
    Exit;
  end;
  { Every folder listed afresh: the next missing file may ask again. }
  FMissingRescan := False;

  { Climbing out of a folder without images (1.1): the step goes on from
    that folder's place in the new tree. Not shown in between: SetTree
    moves an empty start on to the first folder with images, which is not
    where the step should land. }
  if FClimbing and (AGeneration = FClimbGeneration) and (FClimbFrom <> '')
    and not FShowingPaste then
  begin
    FNavigator.SetTree(ATree);
    FNavigator.EnterDirectory(FClimbFrom);
    FClimbFrom := '';
    FClimbing := False;
    FConfig.LastDirectory := FNavigator.RootDirectory;
    ShowStatus('browsing from ' + FNavigator.RootDirectory + '  (one level up)', 4000);
    Navigate(FClimbStep);
    { Nothing found and no further climb: "No images found". }
    if (not FClimbing) and not FNavigator.HasCurrentImage then
      ShowCurrent;
    Exit;
  end;

  { The scanner may have chosen another root. A pasted or cropped image
    on screen stays. }
  if FNavigator.SetTree(ATree) and not FShowingPaste then
  begin
    FConfig.LastDirectory := FNavigator.RootDirectory;
    ShowCurrent;                { an empty start folder moved on }
  end
  else if (not FNavigator.HasCurrentImage) and not FShowingPaste then
    ShowCurrent                 { still nothing: "No images found" }
  else
  begin
    UpdateWanted;               { neighbour folders are known now }
    UpdateInfo;
    Refresh;
  end;

  { Climbing: the step that ran into the end, now in the larger tree. }
  if FClimbing and (AGeneration = FClimbGeneration) then
  begin
    FClimbing := False;
    ShowStatus('browsing from ' + FNavigator.RootDirectory + '  (one level up)', 4000);
    Navigate(FClimbStep);
  end
  else if FTreeStepWaiting then
  begin
    { A step made while the folders were being read (1.3). }
    FTreeStepWaiting := False;
    ShowStatus('', 0);
    Navigate(FTreeStep);
  end;
end;

{ "Not found" (1.3): the folder above APath is asked for instead (not for
  Total Commander's folder: it decides); True if there is one to try. Each step up goes through the scanner (no disk
  access here); the first path missing is said when one is found. }
function TMView.TryParentOf(const APath: string): Boolean;
var
  Path, Parent: string;
begin
  Result := False;
  Path := ExcludeTrailingPathDelimiter(APath);
  if IsVirtualName(Path) then
    Exit;
  Parent := ExtractFileDir(Path);
  if (Parent = '') or SameText(ExcludeTrailingPathDelimiter(Parent), Path) then
    Exit;
  if FNotFound = '' then
    FNotFound := APath;
  FTryingParent := True;
  ShowStatus('not found: ' + FNotFound + '   - trying ' + Parent + ' ...', 0);
  OpenMedia(Parent, '', True);
  Result := True;
end;

procedure TMView.Navigate(ACommand: TCommand);
var
  Moved, SkimEnded: Boolean;
begin
  { A step by hand during the slide show: the new image gets its full
    time (Day 29). }
  if FSlideShow then
    FSlideNextMs := 0;
  { Climbing: the folder above is being read. Steps meanwhile are not
    done in the old tree (they would climb again and again); the last
    one is done once the new tree is there. }
  if FClimbing and (NowMs - FClimbSinceMs > ScannerStuckMs) then
    FClimbing := False;      { the folder above never came: step as usual }
  if FClimbing then
  begin
    FClimbStep := ACommand;
    Exit;
  end;
  { Following Total Commander: it decides the folder. }
  if (ACommand in [cmdNextDirectory, cmdPreviousDirectory]) and TCFolderLock then
  begin
    TCFolderLocked;
    Exit;
  end;
  { In Total Commander's folder the image steps wrap around inside it
    instead of climbing out (user, Day 24: "very convenient & free"). }
  FNavigator.ClimbUp := FConfig.ClimbUp and not TCFolderLock;
  FCommandMs := NowMs;
  FLastStep := ACommand;
  if ACommand in [cmdPreviousImage] then
    FDirection := -1
  else
    FDirection := 1;
  FNoRoom.Clear;
  FSkipCount := 0;
  FSkipStartFile := FNavigator.CurrentFileName;
  SkimEnded := UpdateSkim;
  { A slow step ends Skim; it is left properly (Screen wanted again)
    whether or not the step moves. }
  if SkimEnded then
    FSkim := False;

  case ACommand of
    cmdNextImage:         Moved := FNavigator.NextImage;
    cmdPreviousImage:     Moved := FNavigator.PreviousImage;
    cmdNextDirectory:     Moved := FNavigator.NextDirectory;
    cmdPreviousDirectory: Moved := FNavigator.PreviousDirectory;
  else
    Moved := False;
  end;

  { 1.3 (user: while "scanning folders ..." the gestures did nothing):
    the folders around aren't known yet; the step is done when they
    are. }
  if (not Moved) and (not FNavigator.TreeReady) and (FNavigator.RootDirectory <> '') then
  begin
    FTreeStep := ACommand;
    FTreeStepWaiting := True;
    ShowStatus('the folders are still being read: the step follows', 0);
    if SkimEnded then
      LeaveSkim;
    Exit;
  end;

  { The end of the tree with ClimbUp: one level up, and the same step
    there once its tree is known (Day 22). Also without ClimbUp when
    there is nothing at all to step to (1.1, user: a deep folder with no
    images under it was a dead end; only "up" got out): the whole tree
    has no image. Not while following Total Commander (it decides the
    folder) and not without subfolders (the parent's tree would be
    flat as well). }
  if (not Moved) and (FNavigator.ClimbWanted
    or ((not FNavigator.HasCurrentImage) and FNavigator.TreeReady
      and FNavigator.CanClimbUp and not TCFolderLock)) then
  begin
    if SkimEnded then
      LeaveSkim;
    ClimbUp(ACommand);
    Exit;
  end;

  if Moved then
    ShowCurrent
  else if SkimEnded then
    LeaveSkim;
end;

{ The root's parent becomes the root (the current image stays on
  screen); when its tree arrives, ACommand is done again from there: the
  next / previous folder is then a neighbour of the old root. Repeats by
  itself if that is the end again (up to one level below the drive). }
procedure TMView.ClimbUp(ACommand: TCommand);
var
  Root, Parent: string;
begin
  Root := ExcludeTrailingPathDelimiter(FNavigator.RootDirectory);
  Parent := ExcludeTrailingPathDelimiter(ExtractFileDir(Root));
  if (Parent = '') or SameText(Parent, Root) then
    Exit;
  FUrgentScan := True;
  OpenMedia(Parent, FNavigator.CurrentFileName, True);
  { No image to come back to: remember where we are (OpenMedia cleared
    it), so the step goes on from this folder, not from the parent's top. }
  if not FNavigator.HasCurrentImage then
    FClimbFrom := ExcludeTrailingPathDelimiter(FNavigator.CurrentDirectory);
  FClimbing := True;
  FClimbSinceMs := NowMs;
  FClimbStep := ACommand;
  FClimbGeneration := FScanGeneration;
  ShowStatus('end of ' + Root + ': one level up, reading ' + Parent + ' ...', 0);
end;

{ Phase E (spec §6): called for every navigation step, before the
  step. Skim while the steps of the last SkimEnterMs average at least
  SkimRate per second; it ends when they don't any more, or after
  SkimExitMs without a step (PumpDeliveries). True if this step ended
  Skim: the caller must then make sure LeaveSkim runs. }
function TMView.UpdateSkim: Boolean;
var
  NowTime: Double;
  Needed, Count, I, Idx: Integer;
begin
  Result := False;
  NowTime := NowMs;
  FStepTimes[FStepHead] := NowTime;
  FStepHead := (FStepHead + 1) mod Length(FStepTimes);
  if FStepCount < Length(FStepTimes) then
    Inc(FStepCount);
  FLastNavMs := NowTime;

  if FConfig.SkimEnterMs <= 0 then
  begin
    Result := FSkim;   { never skim }
    Exit;
  end;

  { The average rate over the last SkimEnterMs: at least SkimRate
    steps per second. Short pauses (moving the finger on the wheel)
    don't reset it, as a run of uninterrupted fast steps did (Day 19:
    Skim came too rarely). }
  Needed := EnsureRange(Round(FConfig.SkimRate * FConfig.SkimEnterMs / 1000),
    2, Length(FStepTimes));
  Count := 0;
  for I := 0 to FStepCount - 1 do
  begin
    Idx := (FStepHead - 1 - I + 2 * Length(FStepTimes)) mod Length(FStepTimes);
    if NowTime - FStepTimes[Idx] > FConfig.SkimEnterMs then
      Break;
    Inc(Count);
  end;

  if Count >= Needed then
    FSkim := True
  else
    Result := FSkim;   { below the rate: Skim ends (the caller leaves it) }
end;

{ Browsing has stopped: back to Browse. The image the user stopped at
  gets its Screen decode now, and its Full one after RefineDelayMs
  from now (not counted from while it was skimmed past). }
procedure TMView.LeaveSkim;
begin
  FSkim := False;
  FShownSinceMs := NowMs;
  FFullAllowed := FConfig.RefineDelayMs <= 0;
  { An animation that was only skimmed past: play it now. }
  if Assigned(FCurrentImage) and (FCurrentImage.Animation <> nil) and (FAnimImage = nil) then
    StartAnimation(FCurrentImage);
  UpdateWanted;
  UpdateInfo;
  UpdateDiagnostics;
  Refresh;
end;

procedure TMView.Execute(ACommand: TCommand);
begin
  Execute(ACommand, NoArgs);
end;

procedure TMView.Execute(ACommand: TCommand; const AArgs: TCommandArgs);
var
  Zone: Integer;
  ZoneSort: TSortMode;
  HaveZoneSort: Boolean;
begin
  { Day 29 (user): an unsaved image is not lost to a wheel turned by
    accident. }
  if (ACommand in [cmdNextImage, cmdPreviousImage, cmdNextDirectory, cmdPreviousDirectory,
    cmdParentDirectory]) and not LeaveScratchAllowed then
  begin
    Refresh;
    Exit;
  end;
  case ACommand of
    cmdNextImage,
    cmdPreviousImage,
    cmdNextDirectory,
    cmdPreviousDirectory:
      begin
        Navigate(ACommand);
        Exit;   { ShowCurrent refreshes }
      end;

    cmdToggleSortMode:
      begin
        FNavigator.ToggleSortMode;
        FConfig.SortMode := FNavigator.SortMode;
        UpdateWanted;             { other neighbours now }
        UpdateInfo;
      end;

    cmdRescan:
      if FNavigator.RootDirectory <> '' then
      begin
        OpenMedia(FNavigator.RootDirectory, FNavigator.CurrentFileName);
        Exit;
      end;

    cmdZoomIn:
      begin
        FRenderer.ZoomIn;
        AllowFull;              { details wanted: full size now }
      end;
    cmdZoomOut:      FRenderer.ZoomOut;
    cmdFitToScreen:  FRenderer.FitToScreen;
    cmdOriginalSize:
      begin
        FRenderer.OriginalSize;
        AllowFull;
      end;
    { A 3D model (1.3): turned, not the picture. }
    cmdRotateLeft:
      if FStlActive then
        StlTurn(-90)
      else
        FRenderer.Rotate(-1);
    cmdRotateRight:
      if FStlActive then
        StlTurn(90)
      else
        FRenderer.Rotate(1);

    cmdZoomAt:
      begin
        { Value: wheel notches; the same step as the + key. }
        FRenderer.ZoomAt(Power(1.0 + FRenderer.ZoomStepPercent / 100.0, AArgs.Value),
          AArgs.X, AArgs.Y);
        if AArgs.Value > 0 then
          AllowFull;
      end;

    cmdPanBy:
      { Edit mode: the drag selects instead (cmdDragPoint). A 3D model
        (user, 1.3): the drag turns it, as in the STL viewer. }
      if FEditMode then
        Exit
      { Ctrl + left drag (Dec 7 2026, user): moves the model's picture
        (pan), as for an image. }
      else if FStlActive and (GetKeyState(VK_CONTROL) >= 0) then
        StlOrbit(AArgs.X, AArgs.Y)
      else
        FRenderer.PanBy(AArgs.X, AArgs.Y);

    cmdRotateBy:
      if FStlActive then
        StlTurn(AArgs.Value)
      else
        FRenderer.RotateBy(AArgs.Value);

    cmdToggleFit:
      { A container's item (Dec 4 2026): the double-click opens it (its
        small first image needs no 100 %). }
      if FNavigator.HasCurrentImage and not FShowingPaste
        and IsContainerName(FNavigator.CurrentFileName) then
        OpenMedia(FNavigator.CurrentFileName)
      { 100 % centred in the window, not at the mouse (user, Day 23: a
        small image went to the top left corner, a large one was hard
        to find). }
      else if FRenderer.IsFitView then
      begin
        FRenderer.OriginalSize;
        AllowFull;
      end
      else
        FRenderer.FitToScreen;

    cmdInputMode:
      FRenderer.InputMode := TInputMode(EnsureRange(Round(AArgs.Value),
        Ord(Low(TInputMode)), Ord(High(TInputMode))));

    cmdToggleInfo:
      FRenderer.ShowInfo := not FRenderer.ShowInfo;

    cmdToggleDiagnostics:
      begin
        FRenderer.ShowDiagnostics := not FRenderer.ShowDiagnostics;
        { The zone names belong to the diagnostics (user: distracting
          otherwise). }
        if not FRenderer.ShowDiagnostics then
          FRenderer.ZoneLabel := '';
        UpdateDiagnostics;
      end;

    cmdToggleFullscreen:
      if Assigned(FOnToggleFullscreen) then
        FOnToggleFullscreen(Self);

    cmdSortByDate:
      SetSort(smDateDescending);
    cmdSortByName:
      SetSort(smFileNameAscending);
    cmdSortRandomKeep:
      if FNavigator.SortMode <> smRandom then
        SetSort(smRandom);
    { Browsing from a zone with an order (by date / by name / random /
      context menu): that order for now, not remembered as the chosen
      order, so with the zones off (and after a restart) the order from
      the context menu counts again. Random stays as it is (no new
      shuffle on every step). }
    cmdSortForZone:
      begin
        Zone := Round(AArgs.Value);
        if (Zone >= Ord(Low(TMouseZone))) and (Zone <= Ord(High(TMouseZone))) then
        begin
          HaveZoneSort := True;
          case FMouseProfile.ZoneOrder(TMouseZone(Zone)) of
            zoDate: ZoneSort := smDateDescending;
            zoName: ZoneSort := smFileNameAscending;
            zoRandom: ZoneSort := smRandom;
            zoMenu: ZoneSort := FConfig.ZoneMenuSort(Zone);
          else
            HaveZoneSort := False;
          end;
          if HaveZoneSort and not ((ZoneSort = smRandom)
            and (FNavigator.SortMode = smRandom)) then
            ApplySort(ZoneSort, False);
        end;
      end;

    cmdParentDirectory:
      begin
        ParentFolder;
        Exit;
      end;

    cmdOriginalSizeAt:
      begin
        { Centred too (user, Day 23: only the zoom mode zooms at the
          mouse). }
        FRenderer.OriginalSize;
        AllowFull;
      end;

    cmdPaste:
      begin
        PasteFromClipboard;
        Exit;
      end;

    cmdCopyImage:
      begin
        CopyToClipboard;
        Exit;
      end;

    cmdSaveImage:
      SaveImageOnly;

    cmdSaveDebug:
      SaveCurrentImage;

    cmdEditMode:
      SetEditMode(not FEditMode);
    cmdEditModeOn:
      SetEditMode(True);
    cmdEditModeOff:
      SetEditMode(False);
    cmdCropSelection:
      begin
        CropSelection;
        Exit;
      end;
    cmdDragStart:
      if FEditMode then
        DragSelection(AArgs.X, AArgs.Y, True)
      else
        Exit;
    cmdDragPoint:
      if FEditMode then
        DragSelection(AArgs.X, AArgs.Y, False)
      else
        Exit;
    cmdBack:
      begin
        GoBack;
        Exit;
      end;

    cmdShowZone:
      ShowZone(Round(AArgs.Value));

    cmdGesturePreview:
      ShowGesturePreview(Round(AArgs.X), Round(AArgs.Value));

    cmdShowMenu:
      ;   { the main form shows it }

    cmdSortPanel:
      ShowSortPanel(not SortPanelVisible);
    cmdDeleteImage:
      begin
        DeleteCurrent;
        Exit;
      end;
    cmdUndo:
      begin
        UndoLast;
        Exit;
      end;
    cmdRedo:
      begin
        RedoLast;
        Exit;
      end;
    cmdSideBySide:
      ;   { the main form does it (windows are its business) }

    cmdFilterPanel:
      ShowFilterPanel(not FilterPanelVisible);
    cmdLockFilters:
      { Value 1: the right-click menu; else the mouse profile / a key. }
      if AArgs.Value = 1 then
        SetFiltersLocked(not FFiltersLocked, 'menu')
      else
        SetFiltersLocked(not FFiltersLocked, 'mouse profile');
    cmdResetFilters:
      UserFilters(NeutralFilters);
    cmdAutoLevels:
      ApplyAuto(True);
    cmdAutoLevelsMode:
      SetAutoOn(not FAutoOn);
    cmdApplyFilters:
      ApplyFiltersToCopy;
    cmdResizeToShown:
      ResizeToShown;
    cmdMagnifier:
      SetMagnifier(not MagnifierOn);
    cmdRapidSelection:
      SetRapidSelection(not RapidSelection);
    cmdRapidKey:
      RapidKey(Round(AArgs.Value));
    { Value 1: the mouse rests at the top edge (opens, closes again when
      the mouse leaves); 0 (the menu, a key): pinned on / off (1.1, user:
      it stays until switched off; one opened at the edge becomes
      pinned). }
    cmdPreviewStrip:
      if Round(AArgs.Value) = 1 then
        SetPreviewStrip(True, True)
      else
      begin
        if FStrip.Visible and not FStrip.Pinned then
          FStrip.Pinned := True
        else
          SetPreviewStrip(not FStrip.Visible, False);
        RememberPreviewStrip;
      end;

    cmdDirPreviewDelay:
      StepDirPreviewDelay(Sign(Round(AArgs.Value)));
    cmdTCSlideShow:
      SetTCSlideShow(not FConfig.TCSlideShowMode);
    cmdDirPreviewOnOff:
      SetDirPreview(not FDirPreview);
    cmdSlideShow:
      SetSlideShow(not FSlideShow);
    cmdFolderToFM:
      SendFolderToFM;
    cmdSortFromSubdirs:
      SortListFromSubdirs(Round(AArgs.Value) = 1);

    cmdExit:
      begin
        if Assigned(FOnExitRequest) then
          FOnExitRequest(Self);
        Exit;
      end;
  end;

  Refresh;
end;

procedure TMView.ShowMessageText(const AText: string);
begin
  FPendingFile := '';
  StopAnimation;
  FShowingPaste := False;
  FCurrentImage := nil;
  FRenderer.SetImage(nil);
  FRenderer.SetMessage(AText);
  FRenderer.InfoText := '';
  Refresh;
end;

{ The size in the file (the full image), not of a quick view. }
function ImageWidth(const AImage: IDecodedImage): Integer;
begin
  Result := AImage.FullWidth;
  if Result <= 0 then
    Result := AImage.Width;
end;

function ImageHeight(const AImage: IDecodedImage): Integer;
begin
  Result := AImage.FullHeight;
  if Result <= 0 then
    Result := AImage.Height;
end;

{ The info line: its parts in the order [InfoLine] gives, the ones set to
  0 left out (user, Day 24). The zoom is the renderer's (it changes with
  every zoom step): a marker (InfoZoomMarker) says where it goes. }
procedure TMView.UpdateInfo;
var
  Text, FileName, Part, Message: string;
  Items: TInfoItems;
  I, ShownW, ShownH: Integer;
  Paste: Boolean;
begin
  { The preview strip follows the image shown (Day 27). }
  if Assigned(FStrip) and FStrip.Visible then
  begin
    SyncStrip;
    UpdateStrip;
  end;
  RefreshPanelContainers;    { M2c: the .lif the wheel is in; nothing in MView }
  { The image shown, for the edition's panel rows and menu tests (M3b);
    its rows drawn again when they changed. }
  if Assigned(FCurrentImage) and not FCurrentImage.IsError then
  begin
    ShownW := FCurrentImage.FullWidth;
    ShownH := FCurrentImage.FullHeight;
    if (ShownW <= 0) or (ShownH <= 0) then
    begin
      ShownW := FCurrentImage.Width;
      ShownH := FCurrentImage.Height;
    end;
    SetShownImage(FCurrentImage.Key.FileName, ShownW, ShownH);
  end
  else
    SetShownImage('', 0, 0);
  if (FFilterPanel <> nil) and FFilterPanel.ExtrasChanged then
    UpdateFilterPanel;
  Paste := FShowingPaste and Assigned(FCurrentImage);
  { Nothing open (and no pasted image): no line - but a message (Day 31:
    "Slide show: no images here" was never seen). }
  if (not Paste) and not FNavigator.HasCurrentImage then
  begin
    FRenderer.InfoText := FStatusNote;
    Exit;
  end;
  if Paste then
    FileName := ''
  else
    FileName := FNavigator.CurrentFileName;

  Text := '';
  Message := '';
  Items := FConfig.InfoItems;
  for I := 0 to High(Items) do
  begin
    Part := '';
    case Items[I] of
      iiFileName:
        if Paste then
          Part := FScratchTitle
        else
        begin
          Part := DisplayItemName(FileName);      { 'sample.lif › Series009' inside a .lif }
          { A stack's note (Day 26): 't 11 × 2.6 s (projection)'. }
          if ItemNote(FileName) <> '' then
            Part := Part + '   ' + ItemNote(FileName);
        end;
      iiDimensions:
        if Paste then
          Part := Format('%d x %d', [FCurrentImage.Width, FCurrentImage.Height])
        else if FStlActive and (FStlInfo <> '') and SameText(FStlKey.FileName, FileName) then
          Part := FStlInfo          { a 3D model: triangles and size (1.3) }
        else if Assigned(FCurrentImage) and not FCurrentImage.IsError
          and SameText(FCurrentImage.Key.FileName, FileName) then
          Part := Format('%d x %d', [ImageWidth(FCurrentImage), ImageHeight(FCurrentImage)]);
      iiFolder:
        if not Paste then
          Part := RealFolderOf(FileName);
      iiPosition:
        if not Paste then
        begin
          Part := Format('%d / %d', [FNavigator.CurrentIndex + 1, FNavigator.ImageCount]);
          { The dir preview's folder: its counts (1.1). }
          if FSlideShow and (FConfig.DirPreviewDelayMs = 0) then
            Part := Part + '   (slide show, paused)'
          else if FSlideShow then
            Part := Part + Format('   (slide show, %.1f s)', [FConfig.DirPreviewDelayMs / 1000])
          else if (FDirFolder <> '') and (FDirCounts <> '') then
            Part := Part + '   (' + FDirCounts + ')';
        end;
      iiVideos:
        { Videos in this folder: counted, never shown (user, Day 24). }
        if (not Paste) and (FNavigator.VideoCount > 0) then
          Part := VideoCountText(FNavigator.VideoCount);
      iiSorting:
        if not Paste then
        begin
          { Day 27: all five orders named. }
          case FNavigator.SortMode of
            smFileNameAscending: Part := 'by name';
            smFileNameDescending: Part := 'by name (Z-A)';
            smDateAscending: Part := 'by date (oldest first)';
            smRandom: Part := 'random';
          else
            Part := 'by date';
          end;
        end;
      iiZoom:
        Part := InfoZoomMarker;
      iiState:
        if Paste then
        begin
          if FPasteSavedAs <> '' then
            Part := 'saved as ' + FPasteSavedAs
          else
            Part := 'not saved (menu: Save image)';
        end
        else
        begin
          if FSkim then
            Part := 'skimming'
          else if FPendingFile <> '' then
            Part := 'loading ...';
          if not FNavigator.TreeReady then
          begin
            if Part <> '' then
              Part := Part + '     ';
            Part := Part + 'scanning folders ...';
          end;
        end;
      iiAnimation:
        if Assigned(FCurrentImage) and (FCurrentImage.FrameCount > 1) then
          Part := Format('animated, %d frames', [FCurrentImage.FrameCount]);
      iiFilters:
        Part := Trim(FilterMark);
      iiMessages:
        begin
          { Day 31 (user): on a line of its own, above the others (at
            the end of a long line it was cut off or went unnoticed). }
          Message := FStatusNote;
          Continue;
        end;
    end;
    if Part = '' then
      Continue;
    if Text <> '' then
      Text := Text + '     ';
    Text := Text + Part;
  end;
  if Message <> '' then
  begin
    if Text <> '' then
      Text := Message + #10 + Text
    else
      Text := Message;
  end;

  FRenderer.InfoText := Text;
end;

{ The part of the diagnostics line that the renderer can't know. }
procedure TMView.UpdateDiagnostics;
var
  Text: string;
  Waiting, Running: Integer;
begin
  Text := '';
  if Assigned(FCurrentImage) then
  begin
    case FCurrentImage.Quality of
      qlPreview: Text := 'preview';
      qlScreen:  Text := 'screen';
      qlFull:    Text := 'full';
    else
      Text := 'error';
    end;
    if FCurrentImage.IsError then
      Text := 'error';
    if FLastWasHit then
      Text := Text + ' from cache'
    else
      Text := Text + Format(' decode %d ms', [Round(FCurrentImage.DecodeMs)]);
    if FCurrentImage.PreviewMs > 0 then
      Text := Text + Format('     screen copy %d ms', [Round(FCurrentImage.PreviewMs)]);
    if not FCurrentImage.IsError then
      Text := Text + Format('     %d x %d', [FCurrentImage.FullWidth, FCurrentImage.FullHeight]);
    if Assigned(FAnimClock) and (FAnimImage = FCurrentImage) then
    begin
      Text := Text + Format('     frame %d / %d, %d skipped',
        [FAnimClock.Index + 1, FAnimClock.FrameCount, FAnimClock.Skipped]);
      if FAnimClock.Finished then
        Text := Text + ', done';
    end;
    if (FCurrentImage.Animation <> nil) and (FCurrentImage.Animation.Note <> '') then
      Text := Text + '     ' + FCurrentImage.Animation.Note;
  end;

  Text := Text + Format('     cache %d / %d MB',
    [FCache.UsedBytes div (1024 * 1024), FCache.BudgetMB]);

  FScheduler.GetCounts(Waiting, Running);
  Text := Text + Format('     jobs %d waiting, %d of %d workers busy',
    [Waiting, Running, FScheduler.WorkerCount]);

  if FSkim then
    Text := Text + '     SKIM'
  else
    Text := Text + '     browse';

  if FTimerPickups > 0 then
    Text := Text + Format('     timer pickups %d', [FTimerPickups]);

  if FConfig.DecodeDelayMs > 0 then
    Text := Text + Format('     (+%d ms simulated delay)', [FConfig.DecodeDelayMs]);

  { Following Total Commander: what it answered last. }
  if (FFollowMode > 0) and Assigned(FileManager) and (FileManager.Info <> '') then
    Text := Text + '     TC ' + FileManager.Info;

  FRenderer.DiagnosticsText := Text;
end;

{ UI thread: the renderer painted a new image for the first time. }
procedure TMView.HandleImagePainted(ALatencyMs, APaintMs: Double);
begin
  if FConfig.TimingLog then
  begin
    AppendTimingRow(ALatencyMs, APaintMs);
    if not FStartupLogged then
      AppendStartupRow(ProcessAgeMs);
  end;
  FStartupLogged := True;
end;

procedure TMView.NoteStartup(AWindowMs, AViewReadyMs, AViewSetupMs: Double);
begin
  FStartupWindowMs := AWindowMs;
  FStartupViewReadyMs := AViewReadyMs;
  FStartupViewSetupMs := AViewSetupMs;
end;

procedure TMView.SkipStartupLog;
begin
  FStartupLogged := True;
end;

{ One line per start in startup.csv next to MView.exe (TimingLog=1):
  where the time from the double-click to the first image goes. Any
  file error is ignored. }
procedure TMView.AppendStartupRow(AFirstImageMs: Double);
var
  LogFile: TextFile;
  LogName, ExeName, FirstFile: string;
  IsNew: Boolean;
  Info: TSearchRec;
  ExeMB: Double;
begin
  LogName := ExtractFilePath(ParamStr(0)) + 'startup.csv';
  IsNew := not FileExists(LogName);
  ExeName := ParamStr(0);
  ExeMB := 0;
  if FindFirst(ExeName, faAnyFile, Info) = 0 then
  begin
    ExeMB := Info.Size / (1024 * 1024);
    FindClose(Info);
  end;
  if Assigned(FCurrentImage) then
    FirstFile := FCurrentImage.Key.FileName
  else
    FirstFile := '';
  try
    AssignFile(LogFile, LogName);
    if IsNew then
      Rewrite(LogFile)
    else
      Append(LogFile);
    try
      if IsNew then
      begin
        WriteLn(LogFile, 'sep=;');
        WriteLn(LogFile, 'time;exe_mb;to_window_ms;view_setup_ms;to_view_ready_ms;'
          + 'to_first_image_ms;renderer;first_file');
      end;
      WriteLn(LogFile, Format('%s;%d;%d;%d;%d;%d;"%s";"%s"',
        [FormatDateTime('yyyy-mm-dd hh:nn:ss', Now), Round(ExeMB),
         Round(FStartupWindowMs), Round(FStartupViewSetupMs), Round(FStartupViewReadyMs),
         Round(AFirstImageMs), FRenderer.Description, FirstFile]));
    finally
      CloseFile(LogFile);
    end;
  except
    { logging must never disturb viewing }
  end;
end;

{ Default.mouse (or [Mouse] Profile) next to MView.ini; written with
  the built-in profile if it isn't there yet, so it can be edited.
  Problems in the file are shown in the info line (the rest of the
  file still counts). }
procedure TMView.LoadMouseProfile;
var
  FileName: string;
  Lines: TStringList;
begin
  FileName := FConfig.MouseProfileFileName;
  try
    if FileExists(FileName) then
      FMouseProfile.LoadFromFile(FileName)
    else
    begin
      FMouseProfile.LoadDefaults;
      Lines := TStringList.Create;
      try
        Lines.Text := DefaultProfileText;
        try
          WriteTextFileSafe(FileName, Lines.Text);
        except
          { read-only folder: the built-in profile is used }
        end;
      finally
        Lines.Free;
      end;
    end;
    if FMouseProfile.Errors.Count > 0 then
      ShowStatus(Format('%s: %d problem(s), e.g. %s', [ExtractFileName(FileName),
        FMouseProfile.Errors.Count, FMouseProfile.Errors[0]]), 20000);
  except
    on E: Exception do
    begin
      FMouseProfile.LoadDefaults;
      ShowStatus('mouse profile not readable, the built-in one is used: ' + E.Message, 20000);
    end;
  end;
end;

procedure TMView.SetSortOrder(AMode: TSortMode);
begin
  SetSort(AMode);
end;

{ Day 40 (user): picked from the context menu with the mouse in a zone
  set to "context menu": that zone keeps it for its browsing. }
procedure TMView.SetSortOrderFromMenu(AMode: TSortMode; AZone: Integer);
begin
  SetSort(AMode);
  if (AZone >= Ord(Low(TMouseZone))) and (AZone <= Ord(High(TMouseZone)))
    and (FMouseProfile.ZoneOrder(TMouseZone(AZone)) = zoMenu) then
  begin
    FConfig.SetZoneMenuSort(AZone, AMode);
    ShowStatus('this zone browses in this order from now on', 3000);
  end;
end;

function TMView.SortOrder: TSortMode;
begin
  Result := FNavigator.SortMode;
end;

procedure TMView.SetSort(AMode: TSortMode);
begin
  ApplySort(AMode, True);
end;

procedure TMView.ApplySort(AMode: TSortMode; ARemember: Boolean);
begin
  { The chosen order, also when the list already is in it (a zone's
    order of the moment). }
  if ARemember then
    FConfig.SortMode := AMode;
  { Random again: a new shuffle (Day 27). }
  if (AMode = smRandom) and (FNavigator.SortMode = smRandom) then
  begin
    NewRandomSortOrder;
    FNavigator.Resort;
    UpdateWanted;
    UpdateInfo;
    ShowStatus('shuffled again', 2000);
    Exit;
  end;
  if FNavigator.SortMode = AMode then
    Exit;
  FNavigator.SetSortMode(AMode);
  UpdateWanted;                 { other neighbours now }
  UpdateInfo;
end;

{ Browse from the parent of the opened folder: the current image stays
  (it is inside), the folders around it join the tree. }
function TMView.TCFolderLock: Boolean;
begin
  Result := (FFollowMode > 0) and FFollowing;
end;

procedure TMView.ReopenEmptyFolder;
var
  Folder: string;
begin
  Folder := FNavigator.CurrentDirectory;
  if Folder = '' then
    Folder := FNavigator.RootDirectory;
  if Folder = '' then
    Exit;
  { A drive's root keeps its backslash ("C:" alone is the drive's
    current folder). }
  if Length(ExcludeTrailingPathDelimiter(Folder)) > 2 then
    Folder := ExcludeTrailingPathDelimiter(Folder);
  OpenMedia(Folder, '', True);
end;

procedure TMView.TCFolderLocked;
begin
  FlashNotice('TC connection: directory change disabled!');
end;

procedure TMView.FlashNotice(const AText: string; AStyle: Integer);
var
  Style: Integer;
begin
  { In the TC label's colour: light blue (its folder) or amber (also its
    cursor); AStyle 3: red (a warning). }
  if AStyle <> 0 then
    Style := AStyle
  else if FFollowMode = 1 then
    Style := 1
  else
    Style := 2;
  FRenderer.SetNotice(AText, Style);
  FRenderer.NoticeOn := True;
  FNoticeStartMs := Max(1.0, NowMs);
  FNoticeSteady := False;
  FNoticeLastMs := NoticeMs;
  Refresh;
end;

procedure TMView.DirectoryHint(const AText: string);
begin
  if not FConfig.ShowDirectoryHint then
    Exit;
  FlashNotice(AText);
  FNoticeSteady := True;
  FNoticeLastMs := DirectoryHintMs;
end;

{$IFNDEF WINDOWS}
{ The bytes free for this user in AFolder's file system; -1 = unknown
  or a network file system (NFS, SMB / CIFS, SSHFS). }
function UnixFreeBytes(const AFolder: string): Int64;
const
  NfsMagic = $6969;
  SmbMagic = $517B;
  CifsMagic = LongInt($FF534D42);
  Smb2Magic = LongInt($FE534D42);
  FuseMagic = $65735546;
var
  Info: TStatFS;
begin
  Result := -1;
  FillChar(Info, SizeOf(Info), 0);
  if FpStatFS(PChar(AFolder), @Info) <> 0 then
    Exit;
  case LongInt(Info.fstype) of
    NfsMagic, SmbMagic, CifsMagic, Smb2Magic, FuseMagic:
      Exit;
  end;
  Result := Int64(Info.bavail) * Int64(Info.bsize);
end;
{$ENDIF}

{$IFDEF WINDOWS}
function MViewGetDriveTypeW(lpRootPathName: PWideChar): LongWord; stdcall;
  external 'kernel32.dll' name 'GetDriveTypeW';
function MViewGetDiskFreeSpaceExW(lpDirectoryName: PWideChar; out FreeToCaller, Total,
  TotalFree: QWord): LongBool; stdcall; external 'kernel32.dll' name 'GetDiskFreeSpaceExW';
function MViewSetErrorMode(uMode: LongWord): LongWord; stdcall;
  external 'kernel32.dll' name 'SetErrorMode';
{$ENDIF}

{ The bytes free on AFolder's drive for this user; -1 = unknown, or not a
  local drive (a network drive is never asked: it may hang). ADrive: its
  name ("D:"). }
function LocalFreeBytes(const AFolder: string; out ADrive: string): Int64;
{$IFDEF WINDOWS}
const
  DRIVE_REMOVABLE = 2;
  DRIVE_FIXED = 3;
  SEM_FAILCRITICALERRORS = $0001;
  SEM_NOOPENFILEERRORBOX = $8000;
var
  Root: UnicodeString;
  Kind, OldMode: LongWord;
  FreeToCaller, Total, TotalFree: QWord;
{$ENDIF}
begin
  Result := -1;
  ADrive := ExtractFileDrive(AFolder);
  {$IFDEF WINDOWS}
  if (Length(ADrive) <> 2) or (ADrive[2] <> ':') then
    Exit;                       { a UNC path: a network share }
  Root := UnicodeString(ADrive + '\');
  Kind := MViewGetDriveTypeW(PWideChar(Root));
  if (Kind <> DRIVE_FIXED) and (Kind <> DRIVE_REMOVABLE) then
    Exit;
  { An empty card reader must not bring up Windows' "no disk" box. }
  OldMode := MViewSetErrorMode(SEM_FAILCRITICALERRORS or SEM_NOOPENFILEERRORBOX);
  try
    if MViewGetDiskFreeSpaceExW(PWideChar(Root), FreeToCaller, Total, TotalFree) then
      Result := Int64(FreeToCaller);
  finally
    MViewSetErrorMode(OldMode);
  end;
  {$ELSE}
  { 1.4, Linux: statfs(2) of the folder; the drive's name is the folder
    itself (there are no drive letters). A network file system is not
    asked (it may hang), as on Windows. }
  ADrive := AFolder;
  Result := UnixFreeBytes(AFolder);
  {$ENDIF}
end;

{ The drive a folder is on, for the free space: "D:" on Windows; on
  Linux (1.4) the folder itself (statfs answers for its file system). }
function DiskOf(const AFolder: string): string;
begin
  {$IFDEF WINDOWS}
  Result := ExtractFileDrive(AFolder);
  {$ELSE}
  Result := ExcludeTrailingPathDelimiter(AFolder);
  {$ENDIF}
end;

procedure TMView.CheckDiskSpace;
var
  Folders: TStringList;
  I: Integer;
  Drive, WorstDrive: string;
  FreeB, Worst: Int64;
begin
  Folders := TStringList.Create;
  try
    Folders.Sorted := True;
    Folders.Duplicates := dupIgnore;
    Folders.CaseSensitive := False;
    { Each drive once. }
    if FNavigator.HasCurrentImage then
      Folders.Add(DiskOf(RealFolderOf(FNavigator.CurrentFileName)));
    for I := 0 to FConfig.SortFolders.Count - 1 do
      Folders.Add(DiskOf(FConfig.SortFolders.Slot(I).Folder));
    Folders.Add(DiskOf(FConfig.DeletedFilesFolder));
    Folders.Add(DiskOf(UserDocumentsDirectory));
    Worst := -1;
    WorstDrive := '';
    for I := 0 to Folders.Count - 1 do
    begin
      if Folders[I] = '' then
        Continue;
      FreeB := LocalFreeBytes(IncludeTrailingPathDelimiter(Folders[I]), Drive);
      if (FreeB >= 0) and (FreeB < DiskLowBytes) and ((Worst < 0) or (FreeB < Worst)) then
      begin
        Worst := FreeB;
        WorstDrive := Drive;
      end;
    end;
  finally
    Folders.Free;
  end;
  if Worst < 0 then
  begin
    FDiskWarnMs := 0;
    Exit;
  end;
  if (FDiskWarnMs = 0) or (NowMs - FDiskWarnMs >= DiskWarnEveryMs) then
  begin
    FDiskWarnMs := Max(1.0, NowMs);
    FlashNotice(Format('Drive %s is almost full: %d MB free', [WorstDrive, Worst div (1024 * 1024)]), 3);
    ShowStatus(Format('drive %s is almost full (%d MB free): copying, moving and saving may fail',
      [WorstDrive, Worst div (1024 * 1024)]), 10000);
  end;
end;

{ An image (or, in the microscopy edition, a container) directly in
  AFolder - not in its subfolders. Stops at the first one. }
function FolderHasImages(const AFolder: string): Boolean;
var
  SearchRec: TSearchRec;
begin
  Result := False;
  if FindFirst(IncludeTrailingPathDelimiter(AFolder) + '*', faAnyFile, SearchRec) <> 0 then
    Exit;
  try
    repeat
      if (SearchRec.Attr and faDirectory) <> 0 then
        Continue;
      if IsSupportedImageFile(SearchRec.Name)
        or IsContainerName(IncludeTrailingPathDelimiter(AFolder) + SearchRec.Name) then
        Exit(True);
    until FindNext(SearchRec) <> 0;
  finally
    FindClose(SearchRec);
  end;
end;

procedure TMView.ParentFolder;
var
  Root, Parent: string;
begin
  if TCFolderLock then
  begin
    TCFolderLocked;
    Exit;
  end;
  Root := ExcludeTrailingPathDelimiter(FNavigator.RootDirectory);
  { Inside an opened container (Dec 4 2026): out to its folder, on its
    item. }
  if IsContainerName(Root) then
  begin
    LeaveContainerInView;
    Exit;
  end;
  { Nothing open (a folder that wasn't found, 1.3): up from there. }
  if Root = '' then
    Root := ExcludeTrailingPathDelimiter(FRequested);
  if Root = '' then
    Exit;
  Parent := ExtractFileDir(Root);
  if (Parent = '') or SameText(ExcludeTrailingPathDelimiter(Parent), Root) then
  begin
    ShowStatus('already at the top: ' + Root, 3000);
    Exit;
  end;
  { Day 25 (user: the old "widen the tree, keep the image" was not
    intuitive): up into the parent folder, on its own first image
    (siblings are skipped). A parent without images of its own: said so;
    the browsing still starts there (the next gesture up climbs on), the
    image stays. }
  if FolderHasImages(Parent) then
  begin
    ShowStatus('up to ' + Parent, 3000);
    OpenMedia(Parent, '', True);
  end
  else
  begin
    ShowStatus('no images in ' + Parent + '   (browsing from there; the image stays)', 4000);
    OpenMedia(Parent, FNavigator.CurrentFileName, True);
  end;
end;

procedure TMView.ShowZone(AZone: Integer);
begin
  if (AZone < Ord(Low(TMouseZone))) or (AZone > Ord(High(TMouseZone))) then
    Exit;
  { Only with the diagnostics line (D): otherwise distracting. }
  if not FRenderer.ShowDiagnostics then
    Exit;
  FRenderer.ZoneLabel := FMouseProfile.ZoneTitle(TMouseZone(AZone));
  FRenderer.ZoneCorner := AZone;
  FZoneLabelUntilMs := NowMs + ZoneLabelMs;
end;

{ AValue: Ord(TMouseEvent) + 1 of the gesture being made, 0 = none. }
procedure TMView.ShowGesturePreview(AZone, AValue: Integer);
var
  Event: TMouseEvent;
  Zone: TMouseZone;
  Actions: TActionList;
begin
  if (AValue <= 0) or (AValue - 1 > Ord(High(TMouseEvent)))
    or (AZone < Ord(Low(TMouseZone))) or (AZone > Ord(High(TMouseZone))) then
  begin
    FRenderer.GestureText := '';
    Exit;
  end;
  Event := TMouseEvent(AValue - 1);
  Zone := TMouseZone(AZone);
  { What the engine will run: with the zones off, the Anywhere entry. }
  if FConfig.ZonesEnabled then
    Actions := FMouseProfile.ActionsFor(Zone, Event)
  else
    Actions := FMouseProfile.AnywhereActionsFor(Event);
  FRenderer.GestureText := MouseEventCaption(Event) + ':   ' + ActionListCaption(Actions);
end;

{ The clipboard's image (a screenshot, a picture copied in another
  program) is shown instead of the current file, until the next step;
  "Save image" writes it to the save folder. }
procedure TMView.PasteFromClipboard;
var
  Pic: TPicture;
  Stream: TMemoryStream;
  Bmp: TBGRABitmap;
  Img: IDecodedImage;
  Key: TImageKey;
  P: PBGRAPixel;
  I: Integer;
  AnyAlpha: Boolean;
begin
  Bmp := nil;
  Pic := TPicture.Create;
  Stream := TMemoryStream.Create;
  try
    try
      Pic.Assign(Clipboard);
      if (Pic.Graphic = nil) or (Pic.Width <= 0) or (Pic.Height <= 0) then
        raise Exception.Create('the clipboard holds no image');
      { Through a stream in the graphic's own format (BMP, PNG, ...):
        BGRABitmap reads that whatever the graphic class. }
      Pic.Graphic.SaveToStream(Stream);
      Stream.Position := 0;
      Bmp := TBGRABitmap.Create;
      Bmp.LoadFromStream(Stream);
      if (Bmp.Width <= 0) or (Bmp.Height <= 0) then
        raise Exception.Create('the clipboard image is empty');
      { Screenshots often come without alpha (all 0): make them opaque. }
      AnyAlpha := False;
      P := Bmp.Data;
      for I := 0 to Bmp.NbPixels - 1 do
      begin
        if P^.alpha <> 0 then
        begin
          AnyAlpha := True;
          Break;
        end;
        Inc(P);
      end;
      if not AnyAlpha then
      begin
        P := Bmp.Data;
        for I := 0 to Bmp.NbPixels - 1 do
        begin
          P^.alpha := 255;
          Inc(P);
        end;
        Bmp.InvalidateBitmap;
      end;
    except
      on E: Exception do
      begin
        FreeAndNil(Bmp);
        ShowStatus('paste: ' + E.Message, 5000);
        Exit;
      end;
    end;
  finally
    Stream.Free;
    Pic.Free;
  end;

  Key.FileName := 'Clipboard';
  Key.FileSize := 0;
  Key.FileTime := Now;
  Img := TDecodedImage.Create(Key, qlFull, Bmp);
  ShowScratch(Img, 'Clipboard image', 'clipboard');
end;

function TMView.ShowEditionImage(ABitmap: TBGRABitmap; const AName, ATitle,
  ASaveName: string): Boolean;
var
  Key: TImageKey;
  Img: IDecodedImage;
  Angle: Double;
begin
  Result := False;
  if ABitmap = nil then
    Exit;
  Key.FileName := AName;
  Key.FileSize := 0;
  Key.FileTime := Now;
  Img := TDecodedImage.Create(Key, qlFull, ABitmap);
  { Day 31 (user): Undo brings back what is shown now. }
  PushImageUndo(Img, ATitle, ASaveName, False);
  { The same way round as the image it came from. }
  Angle := FRenderer.View.Angle;
  ShowScratch(Img, ATitle, ASaveName);
  if Angle <> 0 then
    FRenderer.RotateBy(Angle);
  UpdateInfo;
  Refresh;
  Result := True;
end;

{ A pasted or cropped image, shown instead of the current file until
  the next step; "Save image" writes it. }
procedure TMView.ShowScratch(const AImage: IDecodedImage; const ATitle, APrefix: string);
begin
  { Something else shown (a paste, a crop, a frame): a stack still being
    read for playing is not played any more (Day 26). }
  if FPlayStack <> '' then
    CancelStackLoad;
  FShowingPaste := True;
  FGuardFirstMs := 0;
  FScratchTitle := ATitle;
  FScratchPrefix := APrefix;
  FPasteSavedAs := '';
  { A save of an earlier one may still be running: its result is not
    this image's. }
  FSavingPaste := False;
  FPendingFile := '';
  FCommandMs := 0;
  Display(AImage);
end;

const
  { The leave-guard: a step counts as "leave it" after the wheel rested
    this long, and within this time of the first step held back. }
  GuardPauseMs = 600;
  GuardWindowMs = 6000;

function TMView.LeaveScratchAllowed: Boolean;
var
  Now_: Double;
begin
  Result := True;
  if not (FConfig.GuardUnsavedCopy and FShowingPaste and (FPasteSavedAs = '')
    and not FSavingPaste) then
  begin
    FGuardFirstMs := 0;
    Exit;
  end;
  Now_ := NowMs;
  { The second step, after a pause: leave it. }
  if (FGuardFirstMs > 0) and (Now_ - FGuardFirstMs < GuardWindowMs)
    and (Now_ - FGuardLastMs >= GuardPauseMs) then
  begin
    FGuardFirstMs := 0;
    Exit;
  end;
  if (FGuardFirstMs = 0) or (Now_ - FGuardFirstMs >= GuardWindowMs) then
  begin
    FGuardFirstMs := Now_;
    ShowStatus('kept - the wheel again leaves it unsaved', GuardWindowMs);
  end;
  { Still turning: the pause starts again. }
  FGuardLastMs := Now_;
  Result := False;
end;

function TMView.CanRotateLossless: Boolean;
var
  Ext: string;
begin
  Result := False;
  if not FNavigator.HasCurrentImage or FShowingPaste then
    Exit;
  if IsVirtualName(FNavigator.CurrentFileName) then
    Exit;
  Ext := LowerCase(ExtractFileExt(FNavigator.CurrentFileName));
  Result := (Ext = '.jpg') or (Ext = '.jpeg') or (Ext = '.jpe') or (Ext = '.jfif');
end;

procedure TMView.RotateLossless(AOp: TOrientOp);
var
  FileName, Text, Why: string;
  Data: TBytes;
  Old, New: Integer;
  Age: Int64;
  HasAge: Boolean;
begin
  if not CanRotateLossless then
  begin
    ShowStatus('turn losslessly: JPEG files only', 4000);
    Exit;
  end;
  FileName := FNavigator.CurrentFileName;
  if not ReadTextFile(FileName, Text) or (Text = '') then
  begin
    ShowStatus('turn losslessly: ' + ExtractFileName(FileName) + ' could not be read', 5000);
    Exit;
  end;
  SetLength(Data, Length(Text));
  Move(Text[1], Data[0], Length(Text));
  Old := ReadExifOrientation(@Data[0], Length(Data));
  New := OrientationAfter(Old, AOp);
  if not SetJpegOrientation(Data, New, Why) then
  begin
    ShowStatus('not turned: ' + Why, 5000);
    Exit;
  end;
  { Its date stays (sorting by date keeps its place). }
  HasAge := GetFileWriteTime(FileName, Age);
  SetLength(Text, Length(Data));
  if Length(Data) > 0 then
    Move(Data[0], Text[1], Length(Data));
  if not WriteTextFileSafely(FileName, Text, Why) then
  begin
    ShowStatus('not turned: ' + Why, 6000);
    Exit;
  end;
  if HasAge then
    SetFileWriteTime(FileName, Age);
  StopAnimation;
  FCache.DropFile(FileName);
  FStripThumbs.Forget;
  { The same file again: shown as a new one (a result of the same
    quality as the one on screen would only go to the cache). }
  FCurrentImage := nil;
  ShowCurrent;
  if FConfig.AutoRotate then
    ShowStatus('turned losslessly (the file''s orientation tag; the pixels are unchanged)', 3000)
  else
    ShowStatus('turned losslessly - but [View] AutoRotate=0: shown unturned here', 6000);
end;

function TMView.CanCrop: Boolean;
begin
  Result := FEditMode and FRenderer.Selection.Active and Assigned(FCurrentImage)
    and not FCurrentImage.IsError;
end;

procedure TMView.SetEditMode(AOn: Boolean);
begin
  if AOn = FEditMode then
    Exit;
  FEditMode := AOn;
  FRenderer.EditMode := AOn;
  ClearSelection;
  { Cropping wants the real pixels: the full image now. }
  if AOn then
    AllowFull;
  UpdateInfo;
  Refresh;
end;

procedure TMView.ClearSelection;
var
  Sel: TImageRect;
begin
  FSelAnchorValid := False;
  FSelDragging := False;
  FSelDragDone := False;
  HideAim;
  Sel := FRenderer.Selection;
  if not Sel.Active then
    Exit;
  Sel.Active := False;
  FRenderer.Selection := Sel;
end;

{ AX, AY: surface pixels. The selection runs from where the drag
  started to where it is, in original image pixels, inside the image.
  On a turned image (Day 26, user) it is upright on the screen: its
  rectangle lies in the image's pixels turned by the selection's angle
  (TImageRect), inside the turned image's bounds. }
procedure TMView.DragSelection(AX, AY: Double; AStart: Boolean);
var
  IX, IY, W, H, TX, TY, Rad, C, S, HalfW, HalfH: Double;
  Sel: TImageRect;
begin
  if (FCurrentImage = nil) or FCurrentImage.IsError then
    Exit;
  if not FRenderer.ScreenToImage(AX, AY, IX, IY) then
    Exit;
  W := FCurrentImage.FullWidth;
  H := FCurrentImage.FullHeight;
  if (W <= 0) or (H <= 0) then
  begin
    W := FCurrentImage.Width;
    H := FCurrentImage.Height;
  end;
  FSelDragging := True;
  if AStart or not FSelAnchorValid then
    FSelAngle := FRenderer.SelectionAngle;
  if Abs(FSelAngle) < 1e-9 then
  begin
    { Not turned: the image's own pixels, as always. }
    TX := EnsureRange(IX, 0.0, W);
    TY := EnsureRange(IY, 0.0, H);
  end
  else
  begin
    { Turned clockwise about the middle; kept inside the turned image's
      bounds (an oblique turn's corners are black in a crop). }
    Rad := DegToRad(FSelAngle);
    C := Cos(Rad);
    S := Sin(Rad);
    TX := W / 2 + (IX - W / 2) * C - (IY - H / 2) * S;
    TY := H / 2 + (IX - W / 2) * S + (IY - H / 2) * C;
    HalfW := (Abs(W * C) + Abs(H * S)) / 2;
    HalfH := (Abs(W * S) + Abs(H * C)) / 2;
    TX := EnsureRange(TX, W / 2 - HalfW, W / 2 + HalfW);
    TY := EnsureRange(TY, H / 2 - HalfH, H / 2 + HalfH);
  end;
  if AStart or not FSelAnchorValid then
  begin
    FSelAnchorX := TX;
    FSelAnchorY := TY;
    FSelAnchorValid := True;
    if AStart then
      Exit;
  end;
  Sel.X0 := Min(FSelAnchorX, TX);
  Sel.X1 := Max(FSelAnchorX, TX);
  Sel.Y0 := Min(FSelAnchorY, TY);
  Sel.Y1 := Max(FSelAnchorY, TY);
  Sel.Angle := FSelAngle;
  Sel.Active := (Sel.X1 - Sel.X0 >= 1) and (Sel.Y1 - Sel.Y0 >= 1);
  FRenderer.Selection := Sel;
end;

const
  { The aiming loupe (Day 28, user: "just large enough to aim"; "rest to
    show"): its radius at 96 dpi, its magnification relative to the
    screen; the rest that shows it (and how far the mouse may drift
    meanwhile), how long it stays after a release, and the speed of a
    move that sends it away (button up). }
  AimRadius96 = 40;
  AimMag = 4.0;
  AimRestPx = 4;
  AimHideMs = 1000;
  AimLeavePxPerS = 1500;

function TMView.AimWanted: Boolean;
begin
  Result := FConfig.AimLoupe and (FEditMode or FAimTool) and not MagnifierOn
    and Assigned(FSurface) and Assigned(FCurrentImage) and not FCurrentImage.IsError;
end;

function TMView.AimShown: Boolean;
begin
  Result := (FRenderer <> nil) and FRenderer.Aim.Active;
end;

{ Every mouse event over the view, before anyone else (HandleOverlayMouse):
  the rest, the speed, the buttons; in edit mode the point is the mouse
  (an edition's tool says its own point, OnAimLoupe, in this same event
  later). }
procedure TMView.AimMouse(AKind: TOverlayMouseKind; AX, AY: Integer);
var
  Now_, Dt: QWord;
  D: Double;
begin
  Now_ := GetTickCount64;
  { Over a panel: not aiming at the image. }
  if (Assigned(FPanel) and FPanel.Contains(AX, AY))
    or (Assigned(FFilterPanel) and FFilterPanel.Contains(AX, AY)) then
  begin
    FAimArmed := False;
    HideAim;
    Exit;
  end;
  case AKind of
    omMove:
      begin
        Dt := Now_ - FAimMoveTick;
        D := Hypot(AX - FAimMoveX, AY - FAimMoveY);
        FAimMoveX := AX;
        FAimMoveY := AY;
        FAimMoveTick := Now_;
        { Moved on from the resting place: a new rest is timed (and may
          show it). }
        if Hypot(AX - FAimRestX, AY - FAimRestY) > AimRestPx then
        begin
          FAimRestX := AX;
          FAimRestY := AY;
          FAimRestTick := Now_;
          FAimArmed := True;
        end;
        if not FAimTool then
        begin
          FAimTX := AX + 0.5;
          FAimTY := AY + 0.5;
        end;
        if AimShown then
        begin
          { Off quickly, no button: done aiming here. }
          if (not FAimDown) and (Dt > 0) and (Dt < 200)
            and (D * 1000 / Dt > AimLeavePxPerS) then
            HideAim
          else if not FAimTool then
            PlaceAim;   { follows the mouse (a tool's point: in its event) }
        end;
      end;
    omDown:
      begin
        FAimDown := True;
        FAimHideAt := 0;
      end;
    omUp:
      AimReleased(Now_);
  end;
end;

{ A button came up (the view tells only a release an overlay took the
  press for, so AimTick also asks the buttons): the point is set - the
  loupe goes a second later; a new rest after a move brings it back. }
procedure TMView.AimReleased(ANow: QWord);
begin
  FAimDown := False;
  FAimArmed := False;
  if AimShown then
    FAimHideAt := ANow + AimHideMs;
end;

{ The form's 50 ms timer (PumpDeliveries): show after a rest, go after
  the release's second, go when not wanted or the mouse left the view. }
procedure TMView.AimTick;
var
  Now_: QWord;
  P: TPoint;
  Inside, Down: Boolean;
begin
  Now_ := GetTickCount64;
  { The buttons as they are (a release the view didn't pass on) - on
    every tick, also while nothing aims: a press from before (the right
    click that opened the menu) must not count as an aim's release when
    a tool starts. }
  Down := (GetKeyState(VK_LBUTTON) < 0) or (GetKeyState(VK_RBUTTON) < 0)
    or (GetKeyState(VK_MBUTTON) < 0);
  if FAimDown and not Down then
    AimReleased(Now_)
  else if Down and not FAimDown then
  begin
    FAimDown := True;
    FAimHideAt := 0;
  end;
  if not AimWanted then
  begin
    HideAim;
    Exit;
  end;
  P := FSurface.ScreenToClient(Mouse.CursorPos);
  Inside := (P.X >= 0) and (P.Y >= 0) and (P.X < FSurface.ClientWidth)
    and (P.Y < FSurface.ClientHeight);
  if AimShown then
  begin
    if not Inside then
    begin
      FAimHideAt := 0;
      FAimArmed := False;
      HideAim;
    end
    else if (FAimHideAt <> 0) and (Now_ >= FAimHideAt) then
    begin
      { A second after the release. Moved on since (towards a line's
        second point): a new rest from now brings it back; not moved (a
        frame done): it stays away. }
      FAimHideAt := 0;
      FAimRestTick := Now_;
      HideAim;
    end;
    Exit;
  end;
  { [Magnifier] AimRestMs (Day 29, user; default 500). }
  if FAimArmed and Inside and (Now_ - FAimRestTick >= FConfig.AimRestMs) then
  begin
    FAimArmed := False;
    FAimHideAt := 0;
    PlaceAim;
  end;
end;

{ The loupe on the point aimed at, centred; the pointer hidden (the
  cross is the pointer). }
procedure TMView.PlaceAim;
var
  A: TLensState;
  WasShown: Boolean;
begin
  if not AimWanted then
  begin
    HideAim;
    Exit;
  end;
  WasShown := AimShown;
  A := Default(TLensState);
  A.Active := True;
  A.X := FAimTX;
  A.Y := FAimTY;
  A.Radius := AimRadius96 * Max(1.0, Screen.PixelsPerInch / 96);
  A.Mag := AimMag;
  A.Sharpen := 0;          { the pixels as they are, for aiming }
  A.Cross := True;
  FRenderer.Aim := A;
  if not WasShown then
    FSurface.Cursor := crNone;
  Refresh;
end;

procedure TMView.HideAim;
var
  A: TLensState;
begin
  if not AimShown then
    Exit;
  A := FRenderer.Aim;
  A.Active := False;
  FRenderer.Aim := A;
  if Assigned(FSurface) then
    FSurface.Cursor := ViewCursor;
  Refresh;
end;

procedure TMView.HandleAimLoupe(AOn: Boolean; AX, AY, AFromX, AFromY: Double);
begin
  if AOn then
  begin
    FAimTool := True;
    FAimTX := AX;
    FAimTY := AY;
    if AimShown then
      PlaceAim;
  end
  else
  begin
    FAimTool := False;
    if not FEditMode then
      HideAim;
  end;
end;

{ The selected area becomes the image shown, fitted to the screen (same
  rotation); "Save image" writes it. From the best version in memory:
  the full image if it is there, else the quick view (said so). }
procedure TMView.CropSelection;
var
  Img, Cropped: IDecodedImage;
  Src, Bmp: TBGRABitmap;
  Sel: TImageRect;
  FullW, FullH, BX0, BY0, BX1, BY1, W, H, Row: Integer;
  FX, FY, Angle, Rad, OffX, OffY, SelDeg: Double;
  Key: TImageKey;
  Reason, SourceName, Note: string;
  Turned: TBGRABitmap;
  OldCursor: TCursor;
begin
  if not CanCrop then
  begin
    if FEditMode then
      ShowStatus('nothing selected: drag over the image first', 4000)
    else
      ShowStatus('crop: switch edit mode on (Edit zone) and drag over the image first', 5000);
    Exit;
  end;
  Sel := FRenderer.Selection;

  { The pixels: while an animation plays, the frame on screen; a pasted
    or cropped image as it is; a file: its best version in memory. }
  if Assigned(FAnimImage) and Assigned(FRenderer.Image) then
    Img := FRenderer.Image
  else if FShowingPaste then
    Img := FCurrentImage
  else
  begin
    Img := FCache.Get(FCurrentImage.Key);
    if (Img = nil) or Img.IsError or (Img.Quality < FCurrentImage.Quality) then
      Img := FCurrentImage;
  end;
  Src := Img.Bitmap;
  if (Src = nil) or (Src.Width <= 0) or (Src.Height <= 0) then
  begin
    ShowStatus('crop: the image is not in memory (yet)', 4000);
    Exit;
  end;
  FullW := Img.FullWidth;
  FullH := Img.FullHeight;
  if (FullW <= 0) or (FullH <= 0) then
  begin
    FullW := Src.Width;
    FullH := Src.Height;
  end;

  { Original pixels -> pixels of the bitmap at hand (smaller for a quick
    view). }
  FX := Src.Width / FullW;
  FY := Src.Height / FullH;
  Turned := nil;
  { A selection upright on a turned image (Day 26): cut from the image
    turned as it was then (as "Apply filters to a copy" turns it; an
    oblique turn's corners are black). Its pixels: the selection's. }
  if Abs(Sel.Angle) >= 1e-9 then
  begin
    Rad := DegToRad(Sel.Angle);
    if not DecodeFits(Ceil(Abs(Src.Width * Cos(Rad)) + Abs(Src.Height * Sin(Rad))),
      Ceil(Abs(Src.Width * Sin(Rad)) + Abs(Src.Height * Cos(Rad))), 0, Reason) then
    begin
      ShowStatus('crop: ' + Reason, 6000);
      Exit;
    end;
    OldCursor := Screen.Cursor;
    Screen.Cursor := crHourGlass;
    try
      Turned := RotatedBitmap(Src, Sel.Angle, BGRABlack);
    finally
      Screen.Cursor := OldCursor;
    end;
    { The selection's pixels (turned about the middle) in the turned
      bitmap (its middle the source's). }
    OffX := Turned.Width / 2 - FullW / 2 * FX;
    OffY := Turned.Height / 2 - FullH / 2 * FY;
    Src := Turned;
  end
  else
  begin
    OffX := 0;
    OffY := 0;
  end;
  try
    BX0 := EnsureRange(Floor(Sel.X0 * FX + OffX), 0, Src.Width - 1);
    BY0 := EnsureRange(Floor(Sel.Y0 * FY + OffY), 0, Src.Height - 1);
    BX1 := EnsureRange(Ceil(Sel.X1 * FX + OffX), BX0 + 1, Src.Width);
    BY1 := EnsureRange(Ceil(Sel.Y1 * FY + OffY), BY0 + 1, Src.Height);
    W := BX1 - BX0;
    H := BY1 - BY0;
    if not DecodeFits(W, H, 0, Reason) then
    begin
      ShowStatus('crop: ' + Reason, 6000);
      Exit;
    end;

    Bmp := TBGRABitmap.Create(W, H);
    for Row := 0 to H - 1 do
      Move((Src.ScanLine[BY0 + Row] + BX0)^, Bmp.ScanLine[Row]^, W * SizeOf(TBGRAPixel));
    Bmp.InvalidateBitmap;
  finally
    Turned.Free;
  end;

  if FShowingPaste then
    SourceName := FScratchPrefix
  else
    SourceName := ItemBaseName(FCurrentImage.Key.FileName);
  Key.FileName := SourceName + '_crop';
  Key.FileSize := 0;
  Key.FileTime := Now;
  { Its size in original pixels, so 100 % still means one original
    pixel per screen pixel when it came from the quick view. }
  Cropped := TDecodedImage.Create(Key, qlFull, Bmp, nil, 0, 0,
    Max(1, Round(W / FX)), Max(1, Round(H / FY)));

  Note := '';
  if Img.Quality < qlFull then
    Note := '  (from the quick view: the full image wasn''t loaded yet)';
  { The crop has the selection's turn in its pixels (Day 26): shown
    turned by the rest - the view's angle less the one it was drawn at
    (none, unless the view was turned after selecting). The selection's
    angle is the draw angle's negative when mirrored. Not turned: the
    view's angle, as always. }
  SelDeg := Sel.Angle;
  if FFilters.Mirror then
    SelDeg := -SelDeg;
  Angle := FRenderer.View.Angle - SelDeg;
  { Its scale is the parent's (Day 26, user; the edition keeps it). }
  NoteDerivedImage(Key.FileName, FCurrentImage.Key.FileName, 'crop', FullW, FullH, 1, 1,
    Sel.Angle);
  { The same image, closer: the filters stay (Phase H). }
  PushImageUndo(Cropped, 'Cropped from ' + SourceName + Note, SourceName + '_crop', True);
  FKeepFilters := True;
  try
    ShowScratch(Cropped, 'Cropped from ' + SourceName + Note, SourceName + '_crop');
  finally
    FKeepFilters := False;
  end;
  { The same way round as before, fitted to the screen. }
  if Angle <> 0 then
    FRenderer.RotateBy(Angle);
  UpdateInfo;
  Refresh;
end;

{ Esc (Back), hard-wired (user, 2026-09-27; order Day 26, user): the
  magnifier goes, then an open filter panel closes, then edit mode ends,
  then an open sort panel closes; otherwise back to the settings editor
  (the start screen). Only there does Esc end MView. (A zoom / rotate
  mode is ended by the engine.) }
procedure TMView.GoBack;
begin
  { The order (Day 26, user): the magnifier, the filter panel (open only
    now and then), edit mode, the sort panel (open most of the time),
    then the settings screen (where Esc ends the program). The preview
    strip (Day 27) is gone in a second anyway: before all of them. A cut
    button (1.1) is cancelled first of all. }
  { GIFs being combined (1.3): Esc stops that first. }
  if StopGifJoin(False) then
    ShowStatus('Combine GIFs: cancelling ...', 0)
  else if FConfig.SortFolders.ClipIsCut then
  begin
    FConfig.SortFolders.CancelCut;
    SortFoldersChanged;
    ShowNote('cut cancelled', 2000);
  end
  { The slide show (Day 29) ends first: Esc is how a show is stopped. }
  else if FSlideShow then
    SetSlideShow(False)
  else if Assigned(FStrip) and FStrip.Visible then
  begin
    SetPreviewStrip(False, False);
    RememberPreviewStrip;
  end
  else if MagnifierOn then
    SetMagnifier(False)
  else if Assigned(FFilterPanel) and FFilterPanel.Visible then
    ShowFilterPanel(False)
  else if FEditMode then
    SetEditMode(False)
  else if Assigned(FPanel) and FPanel.Visible then
    ShowSortPanel(False)
  else if Assigned(FOnSettingsRequest) then
    FOnSettingsRequest(Self)
  else if Assigned(FOnExitRequest) then
    FOnExitRequest(Self);
end;

{ "Save image": the image as PNG into the save folder (Documents the
  first time, see TConfig.SaveDirectory). If that folder can't be used
  (a wrong path in MView.ini, a missing drive), the file goes to the
  Documents folder instead and the status line says so (Day 20). }
procedure TMView.SaveImageOnly;
var
  Img: IDecodedImage;
  FileName: string;
begin
  if Assigned(FSaveThread) then
  begin
    ShowStatus('still saving the previous image ...', 3000);
    Exit;
  end;
  Img := ImageToSave;
  if Img = nil then
  begin
    ShowStatus('nothing to save', 3000);
    Exit;
  end;
  if FShowingPaste then
    FileName := FConfig.SaveDirectory + FScratchPrefix + '_'
      + FormatDateTime('yyyymmdd-hhnnss', Now) + '.png'
  else
    FileName := SavedImageFileName(FConfig.SaveDirectory, Img);
  StartSave(Img, FileName, UserDocumentsDirectory);
end;

{ The best version in memory of what is shown: the full image if it is
  there; a pasted or cropped image as it is. nil: nothing to save. }
procedure TMView.CopyToClipboard;
var
  Img: IDecodedImage;
begin
  Img := ImageToSave;
  if (Img = nil) or (Img.Bitmap = nil) then
  begin
    ShowStatus('nothing to copy', 3000);
    Exit;
  end;
  { A pasted or cropped image as it is; a file at its own resolution:
    read in full first if only the screen's size is there. }
  if (not FShowingPaste) and not IsFullSize(Img) then
  begin
    FCopyWanted := FNavigator.CurrentFileName;
    ShowStatus('copying: reading the full image ...', 0);
    AllowFull;
    Exit;
  end;
  FCopyWanted := '';
  CopyImage(Img);
end;

procedure TMView.CopyImage(const AImage: IDecodedImage);
var
  Window: THandle;
  Reason: string;
begin
  { A standard Windows bitmap (CF_DIB), not the LCL's Clipboard.Assign:
    other programs didn't take that (user, Day 25). }
  Window := 0;
  if Assigned(Application.MainForm) then
    Window := Application.MainForm.Handle;
  try
    if CopyBitmapToClipboard(AImage.Bitmap, Window, Reason) then
      ShowStatus(Format('copied to the clipboard: %d x %d', [AImage.Bitmap.Width,
        AImage.Bitmap.Height]), 3000)
    else
      ShowStatus('could not copy: ' + Reason, 5000);
  except
    on E: Exception do
      ShowStatus('could not copy: ' + E.Message, 5000);
  end;
end;

function TMView.ImageToSave: IDecodedImage;
begin
  Result := nil;
  if (FCurrentImage = nil) or FCurrentImage.IsError then
    Exit;
  if FShowingPaste then
    Exit(FCurrentImage);
  { A 3D model turned or cut (1.3): as it is set, not the file's start
    view in the cache. }
  if FStlActive and FStlOwn then
    Exit(FCurrentImage);
  Result := FCache.Get(FCurrentImage.Key);
  if (Result = nil) or Result.IsError or (Result.Quality < FCurrentImage.Quality) then
    Result := FCurrentImage;
end;

{ AFallbackDir: where the file goes if its folder can't be used; '' =
  nowhere (Save as: the user chose that folder, so say it failed). }
{ AImage's scale for its file (Day 26: a saved crop keeps its µm): µm
  per pixel of its bitmap (a quick view is smaller than the original);
  0 = none. }
procedure TMView.SaveScale(const AImage: IDecodedImage; out AUmX, AUmY: Double);
var
  FullW, FullH: Integer;
begin
  AUmX := 0;
  AUmY := 0;
  if (AImage = nil) or AImage.IsError or (AImage.Bitmap = nil) or (AImage.Bitmap.Width <= 0)
    or (AImage.Bitmap.Height <= 0) then
    Exit;
  FullW := AImage.FullWidth;
  FullH := AImage.FullHeight;
  if (FullW <= 0) or (FullH <= 0) then
  begin
    FullW := AImage.Bitmap.Width;
    FullH := AImage.Bitmap.Height;
  end;
  if QueryImageScale(AImage.Key.FileName, FullW, FullH, AUmX, AUmY) then
  begin
    AUmX := AUmX * FullW / AImage.Bitmap.Width;
    AUmY := AUmY * FullH / AImage.Bitmap.Height;
  end;
end;

procedure TMView.StartSave(const AImage: IDecodedImage; const AFileName, AFallbackDir: string);
var
  UmX, UmY: Double;
begin
  FSavingPaste := FShowingPaste;
  SaveScale(AImage, UmX, UmY);
  FSaveThread := TImageSaveThread.Create(AImage, AFileName, AFallbackDir, False, UmX, UmY);
  ShowStatus('saving ' + ExtractFileName(AFileName) + ' ...', 0);
end;

function TMView.CanSaveImage: Boolean;
begin
  Result := (FSaveThread = nil) and (ImageToSave <> nil);
end;

procedure TMView.SaveAsSuggestion(out ADirectory, AFileName: string);
begin
  { Not FConfig.SaveDirectory: that writes MView.ini the first time,
    and a dialog that is cancelled should change nothing. }
  if FSaveAsDir <> '' then
    ADirectory := FSaveAsDir
  else if Trim(FConfig.SaveImageDirectory) <> '' then
    ADirectory := IncludeTrailingPathDelimiter(Trim(FConfig.SaveImageDirectory))
  else
    ADirectory := UserDocumentsDirectory;
  if FShowingPaste then
    AFileName := FScratchPrefix + '_' + FormatDateTime('yyyymmdd-hhnnss', Now) + '.png'
  else if Assigned(FCurrentImage) then
    AFileName := ItemBaseName(FCurrentImage.Key.FileName) + '.png'
  else
    AFileName := 'image.png';
end;

procedure TMView.SaveImageAs(const AFileName: string);
var
  Img: IDecodedImage;
  FileName, Ext: string;
begin
  if Assigned(FSaveThread) then
  begin
    ShowStatus('still saving the previous image ...', 3000);
    Exit;
  end;
  Img := ImageToSave;
  if (Img = nil) or (Trim(AFileName) = '') then
  begin
    ShowStatus('nothing to save', 3000);
    Exit;
  end;
  { MView writes PNG or (Day 26) TIFF: the name says so ("cell.jpg" ->
    "cell.png"; another ending, e.g. "cell.v2", is kept: "cell.v2.png").
    A TIFF carries the scale ImageJ's way (Fiji reads it in µm). }
  FileName := AFileName;
  Ext := LowerCase(ExtractFileExt(FileName));
  if (Ext = '.tif') or (Ext = '.tiff') then
    { kept }
  else if (Ext = '.jpg') or (Ext = '.jpeg') or (Ext = '.jpe') or (Ext = '.bmp')
    or (Ext = '.gif') or (Ext = '.stl') then
    FileName := ChangeFileExt(FileName, '.png')
  else if Ext <> '.png' then
    FileName := FileName + '.png';
  FSaveAsDir := IncludeTrailingPathDelimiter(ExtractFileDir(FileName));
  StartSave(Img, FileName, '');
end;

{ One line per displayed image in timing.csv next to MView.exe.
  The first line "sep=;" tells Excel the separator, whatever the
  regional settings. Whole milliseconds only, so no decimal separator
  question arises. Logging must never disturb viewing, so any file
  error is ignored. }
procedure TMView.AppendTimingRow(ALatencyMs, APaintMs: Double);
var
  LogFile: TextFile;
  LogName, Source, Outcome, QualityName: string;
  IsNew: Boolean;
begin
  if FCurrentImage = nil then
    Exit;

  LogName := ExtractFilePath(ParamStr(0)) + 'timing.csv';
  IsNew := not FileExists(LogName);

  if FLastWasHit then
    Source := 'cache'
  else
    Source := 'decoded';
  if FCurrentImage.IsError then
    Outcome := 'error'
  else
    Outcome := 'ok';
  case FCurrentImage.Quality of
    qlPreview: QualityName := 'preview';
    qlScreen:  QualityName := 'screen';
    qlFull:    QualityName := 'full';
  else
    QualityName := '';
  end;

  try
    AssignFile(LogFile, LogName);
    if IsNew then
      Rewrite(LogFile)
    else
      Append(LogFile);
    try
      if IsNew then
      begin
        WriteLn(LogFile, 'sep=;');
        WriteLn(LogFile, 'time;file;width;height;file_kb;decode_ms;screen_copy_ms;'
          + 'latency_ms;paint_ms;source;result;simulated_delay_ms;quality');
      end;
      WriteLn(LogFile, Format('%s;"%s";%d;%d;%d;%d;%d;%d;%d;%s;%s;%d;%s',
        [FormatDateTime('yyyy-mm-dd hh:nn:ss', Now),
         FCurrentImage.Key.FileName,
         FCurrentImage.FullWidth,
         FCurrentImage.FullHeight,
         FCurrentImage.Key.FileSize div 1024,
         Round(FCurrentImage.DecodeMs),
         Round(FCurrentImage.PreviewMs),
         Round(ALatencyMs),
         Round(APaintMs),
         Source,
         Outcome,
         FConfig.DecodeDelayMs,
         QualityName]));
    finally
      CloseFile(LogFile);
    end;
  except
    { ignore: a locked or read-only file must not stop the viewer }
  end;
end;

{ Debugging aid: the best decoded version of the current image (as
  PNG, on a background thread) and a picture of the window, both into
  [Debug] SaveImageDirectory. }
procedure TMView.SaveCurrentImage;
var
  Img: IDecodedImage;
  UmX, UmY: Double;
begin
  if Assigned(FSaveThread) then
  begin
    ShowStatus('still saving the previous image ...', 3000);
    Exit;
  end;
  if (FCurrentImage = nil) or FCurrentImage.IsError then
  begin
    ShowStatus('nothing to save', 3000);
    Exit;
  end;

  { The best version in memory: the full image if it is there. }
  Img := FCache.Get(FCurrentImage.Key);
  if (Img = nil) or Img.IsError or (Img.Quality < FCurrentImage.Quality) then
    Img := FCurrentImage;

  SaveScale(Img, UmX, UmY);
  FSaveThread := TImageSaveThread.Create(Img,
    SavedImageFileName(FConfig.SaveDirectory, Img), UserDocumentsDirectory, False, UmX, UmY);
  FSavingPaste := False;
  FRenderer.RequestScreenshot(SavedViewFileName(FConfig.SaveDirectory, Img));
  ShowStatus('saving ' + ExtractFileName(FSaveThread.FileName) + ' ...', 0);
end;

procedure TMView.ShowStatus(const AText: string; ADurationMs: Double);
begin
  FStatusNote := AText;
  if ADurationMs > 0 then
    FStatusUntilMs := NowMs + ADurationMs
  else
    FStatusUntilMs := 0;
  UpdateInfo;
  Refresh;
end;

procedure TMView.PumpDeliveries;
var
  Shot: string;
  NoticeT: Double;
  NoticeShown: Boolean;
  TroubleDrive, TroubleWhat: string;
begin
  AimTick;
  PollStlPicture;
  PollGifJoin;
  { Debugging saves: report when done. }
  Shot := FRenderer.TakeScreenshotResult;
  if Shot <> '' then
  begin
    if Assigned(FSaveThread) then
    begin
      { The image is still being written: show both. }
      FViewNote := Shot;
      ShowStatus(Shot + '     saving image ...', 0);
    end
    else
      ShowStatus(Shot, 6000);
  end;
  if Assigned(FSaveThread) and FSaveThread.Finished then
  begin
    if FViewNote <> '' then
      ShowStatus(FSaveThread.ResultText + '     ' + FViewNote, 8000)
    else
      ShowStatus(FSaveThread.ResultText, 8000);
    FViewNote := '';
    { A pasted image: the info line says where it went. }
    if FSavingPaste and (FSaveThread.SavedFileName <> '') then
      FPasteSavedAs := FSaveThread.SavedFileName;
    FSavingPaste := False;
    if FSortSaveSlot >= 0 then
      SortScratchSaved;
    FreeAndNil(FSaveThread);
    UpdateInfo;
  end;
  if (FStatusNote <> '') and (FStatusUntilMs > 0) and (NowMs > FStatusUntilMs) then
    ShowStatus('', 0);

  { CheckSynchronize runs every queued call and reports whether there
    was one. Normally the queue is already empty here. }
  if CheckSynchronize(0) then
  begin
    Inc(FTimerPickups);
    UpdateDiagnostics;
    Refresh;
  end;

  { The window size has settled: quick views of other files are made
    again for it (the current one gets its full size soon anyway). }
  if FSizeChanged and (NowMs - FSizeChangedMs >= WindowSettleMs) then
  begin
    FSizeChanged := False;
    if Assigned(FCache) then
    begin
      FCache.DropQuality(qlScreen, FNavigator.CurrentFileName);
      if FNavigator.HasCurrentImage then
        UpdateWanted;
    end;
  end;

  { The zone's name has been shown long enough. }
  if (FRenderer.ZoneLabel <> '') and (NowMs > FZoneLabelUntilMs) then
  begin
    FRenderer.ZoneLabel := '';
    Refresh;
  end;

  { Skimming has stopped. }
  if FSkim and (NowMs - FLastNavMs >= FConfig.SkimExitMs) then
    LeaveSkim;

  { Tiles of a large image still going to the GPU: keep painting (safety
    net; the renderer asks for the next frame itself, Day 22). }
  if FRenderer.IsUploading then
    Refresh;

  { Reads that don't come back (Day 19). }
  if NowMs - FLastStuckCheckMs >= 500 then
  begin
    FLastStuckCheckMs := NowMs;
    CheckStuckReads;
  end;

  { The sort panel: follows the view's size; opens at the edge, closes
    when the mouse has left it (unpinned). }
  if Assigned(FPanel) then
  begin
    SyncPanelLayout;
    if FPanel.Tick(NowMs) then
      UpdatePanel;
  end;
  if Assigned(FFilterPanel) then
  begin
    { A GPU without shaders finds out at its first filtered paint. }
    if FFilterPanel.Available <> FRenderer.FiltersAvailable then
    begin
      FFilterPanel.Available := FRenderer.FiltersAvailable;
      UpdateFilterPanel;
      if not FFilterPanel.Available and not ColourNeutral(FFilters) then
        ShowStatus(EditionText('filters: not available with this graphics driver (UseGPU=0 in VersariteViewer.ini shows them)'), 6000);
    end;
    if FFilterPanel.Tick(NowMs) then
      UpdateFilterPanel;
    { The histogram follows the image and the selection (while it is
      seen, or Auto is on: then the points follow too - for a selection
      when its drag ends, Day 26, user: "on mouse up"). }
    if (FFilterPanel.Visible or FAutoOn) and RefreshHistogram then
    begin
      if FAutoOn and not FSelDragging then
        ApplyAuto(False);
      UpdateFilterPanel;
    end;
    if FSelDragDone then
    begin
      FSelDragDone := False;
      if FAutoOn then
      begin
        ApplyAuto(False);
        UpdateFilterPanel;
      end;
    end;
  end;

  { The preview strip: closes 1 s after the mouse left it. Hidden: its
    thumbnails made ahead (1.4). }
  if Assigned(FStrip) and FStrip.Visible then
  begin
    if FStrip.Tick(NowMs) then
      UpdateStrip(False);
  end
  else
    PreloadStrip;

  { A drive with read errors (1.4, Day 40, a user's memory stick): said
    once per drive and trouble, in red like a full drive. }
  if TakeDriveNotice(TroubleDrive, TroubleWhat) then
  begin
    FlashNotice(Format('Drive %s has read errors: copy the images off it, then check it (chkdsk)',
      [TroubleDrive]), 3);
    ShowStatus(Format('drive %s: %s - no more preloading from it for %d s',
      [TroubleDrive, TroubleWhat, BackOffMs div 1000]), 15000);
  end;

  { A drive almost full (Day 27): checked every few seconds. }
  if FConfig.DiskWarning and (NowMs - FDiskCheckMs >= DiskCheckEveryMs) then
  begin
    FDiskCheckMs := NowMs;
    CheckDiskSpace;
  end;

  { The notice in the middle: two short flashes, then steady, then gone. }
  if FNoticeStartMs > 0 then
  begin
    NoticeT := NowMs - FNoticeStartMs;
    if NoticeT >= FNoticeLastMs then
    begin
      FNoticeStartMs := 0;
      FRenderer.NoticeOn := False;
      FRenderer.SetNotice('');
      Refresh;
    end
    else
    begin
      NoticeShown := FNoticeSteady or not (((NoticeT >= 180) and (NoticeT < 300))
        or ((NoticeT >= 480) and (NoticeT < 600)));
      if NoticeShown <> FRenderer.NoticeOn then
      begin
        FRenderer.NoticeOn := NoticeShown;
        Refresh;
      end;
    end;
  end;

  { Follow Total Commander: a few times a second. }
  if (FFollowMode > 0) and (NowMs - FFollowPollMs >= 200) and (NowMs >= FPanelQuietUntil) then
  begin
    FFollowPollMs := NowMs;
    PollTotalCommander;
  end;

  { The folder of the sort button clicked, in the file manager - once the
    clicking is over (Day 40). }
  if (FFMShowSlot >= 0) and (NowMs >= FPanelQuietUntil) then
  begin
    ShowSortFolderInFM(FFMShowSlot);
    FFMShowSlot := -1;
  end;

  { The badge's single right click (1.4): the menu, now that no second
    click came. }
  if (FBadgeMenuAtMs > 0) and (NowMs >= FBadgeMenuAtMs) then
  begin
    FBadgeMenuAtMs := 0;
    FormCommand(cmdShowMenu, FBadgeMenuX, FBadgeMenuY, 0);
  end;

  { The sort list title's single right click (Dec 16 2026): its menu,
    now that no second click came. }
  if (FTitleMenuAtMs > 0) and (NowMs >= FTitleMenuAtMs) then
  begin
    FTitleMenuAtMs := 0;
    if Assigned(FOnSortMenu) then
      FOnSortMenu(-2, FTitleMenuPos);
  end;

  { The title's single left click (Dec 19 2026): the list picker. }
  if (FTitlePickAtMs > 0) and (NowMs >= FTitlePickAtMs) then
  begin
    FTitlePickAtMs := 0;
    if Assigned(FOnSortMenu) then
      FOnSortMenu(-4, FTitlePickPos);
  end;

  { 1.4: Double Commander's own messages (its cm_SendTree button). }
  if (NowMs - FFMEventPollMs >= 500) and (NowMs >= FPanelQuietUntil) then
  begin
    FFMEventPollMs := NowMs;
    PollFileManagerEvents;
  end;

  { 1.4 (Day 40): VV's image and order to Double Commander, its start
    settings, or the notice that it needs its program. }
  if NowMs >= FPanelQuietUntil then
    SyncFileManager;

  { The slide show's next image (Day 29); it overrides the dir preview
    (1.3, user: with both on, nothing played - the dir preview waits
    while VersariteViewer is in front, and the slide show waited for it). }
  if FSlideShow then
    StepSlideShow
  { The dir preview's (1.1). }
  else if FDirFolder <> '' then
    StepDirPreview;

  { The pause before the full-size decode is over (the dir preview:
    quick views only, unless it plays everything slowly). }
  if (not FFullAllowed) and (FShownFile <> '') and FNavigator.HasCurrentImage
    and (NowMs - FShownSinceMs >= FConfig.RefineDelayMs) and not DirPreviewQuick then
    AllowFull;
  { A GIF in a slow dir preview (1.1): its frames at once, without the
    pause (they have only DirPreviewDelayMs). }
  if (not FFullAllowed) and (FShownFile <> '') and FNavigator.HasCurrentImage
    and DirPreviewPlaysGif then
    AllowFull;
end;

function TMView.IsDiskError(const AImage: IDecodedImage): Boolean;
begin
  Result := (AImage <> nil) and AImage.IsError
    and (Pos(DiskNotRespondingText, AImage.ErrorMessage) = 1);
end;

{ Workers stuck in a read are replaced by the scheduler; their files
  get an error placeholder, so the viewer moves on. }
procedure TMView.CheckStuckReads;
var
  Files: TStringArray;
  FileName: string;
  Key: TImageKey;
  Err: IDecodedImage;
  I: Integer;
begin
  Files := FScheduler.CheckStuck(StuckReadMs);
  for I := 0 to High(Files) do
  begin
    FileName := Files[I];
    if not FNavigator.ListedKey(FileName, Key) then
    begin
      Key.FileName := FileName;
      Key.FileSize := 0;
      Key.FileTime := 0;
    end;
    Err := TDecodedImage.CreateError(Key, Format('%s (no answer for %d s): %s',
      [DiskNotRespondingText, StuckReadMs div 1000, FileName]));
    FCache.Put(Err);
    { 1.4 (Day 40): its drive is in trouble - the replacement worker
      must not go on with the next preload from it. }
    NoteDriveTrouble(FileName, Format('no answer for %d s reading %s',
      [StuckReadMs div 1000, ExtractFileName(FileName)]));
    ShowStatus('disk not responding: ' + ExtractFileName(FileName), 10000);

    if SameText(FileName, FNavigator.CurrentFileName) then
    begin
      FPendingFile := '';
      { Nothing shown for it yet, or only its thumbnail: show why. }
      if (not FShowingPaste) and ((FCurrentImage = nil)
        or not SameText(FCurrentImage.Key.FileName, FileName)
        or (FCurrentImage.Quality < qlScreen)) then
        Display(Err);
    end;
  end;
  if Length(Files) > 0 then
  begin
    UpdateWanted;
    UpdateDiagnostics;
    Refresh;
  end;

  if Assigned(FScanner) and (FScanner.LastAliveAgeMs > ScannerStuckMs)
    and not FScannerNoteShown then
  begin
    FScannerNoteShown := True;
    ShowStatus('reading folders: the disk is not responding', 0);
  end;

  if (FIniNote <> '') and (NowMs >= FIniNoteAtMs) then
  begin
    { In the middle, red, steady (as the disk warning). }
    if FIniNoteWarns then
      FlashNotice(FIniNote, 3)
    else
      FlashNotice(FIniNote);
    FNoticeSteady := True;
    FNoticeLastMs := IniNoteMs;
    FIniNote := '';
  end;
end;

procedure TMView.AllowFull;
begin
  if FFullAllowed then
    Exit;
  FFullAllowed := True;
  UpdateWanted;
  UpdateDiagnostics;
end;

procedure TMView.Refresh;
begin
  if Assigned(FSurface) then
    FSurface.Invalidate;
end;

{ ---- Sorting (Phase G, G1) ------------------------------------------- }

const
  MaxUndoEntries = 50;
  SortNoteMs = 5000;

function TMView.Mover: TFileMover;
begin
  if FMover = nil then
  begin
    FMover := TFileMover.Create(ExtractFilePath(ParamStr(0)) + 'sorting.log');
    FMover.OnDone := @HandleFileJobDone;
  end;
  Result := FMover;
end;

{ The panel's layout follows the view (elastic): checked on the timer
  and before mouse events, laid out again only when the size changed. }
procedure TMView.SyncPanelLayout;
var
  W, H, Reserve: Integer;
  Scale: Double;
begin
  if (FPanel = nil) or (FSurface = nil) then
    Exit;
  W := FSurface.ClientWidth;
  H := FSurface.ClientHeight;
  Scale := Screen.PixelsPerInch / 96;
  { 1.4 (user, Day 40): the sort panel ends above the file manager badge
    (bottom right), which stays visible and clickable. }
  Reserve := FRenderer.BadgeReserve;
  if (W = FPanelViewW) and (H = FPanelViewH) and (Scale = FPanelScale)
    and (Reserve = FPanelReserve) then
    Exit;
  FPanelViewW := W;
  FPanelViewH := H;
  FPanelScale := Scale;
  FPanelReserve := Reserve;
  FPanel.SetViewSize(W, Max(0, H - Reserve), Scale);
  UpdatePanel;
  if ArchiveBar <> nil then
    ArchiveBar.SetViewSize(W, H, Scale);
  if Assigned(FFilterPanel) then
  begin
    FFilterPanel.SetViewSize(W, H, Scale);
    if ArchiveBar <> nil then
      FFilterPanel.SetTopReserve(ArchiveBar.ReservedHeight);
    UpdateFilterPanel;
  end;
end;

{ Hands the panel's picture (or none, while closed) to the renderer. }
procedure TMView.UpdatePanel;
var
  Bmp: TBGRABitmap;
begin
  if FPanel = nil then
    Exit;
  { The panel has just opened: the icon folder and the sort folders are
    looked at again (a new icon, a folder made meanwhile). }
  if FPanel.Visible and not FPanelWasVisible then
    RequestIcons(False);
  FPanelWasVisible := FPanel.Visible;
  Bmp := FPanel.Bitmap;
  if Bmp = nil then
    FRenderer.SetPanel(nil, 0, 0, 0)
  else
    FRenderer.SetPanel(Bmp, FPanel.Left, FPanel.Top, FPanel.Version);
  Refresh;
end;

function TMView.HandleOverlayMouse(AKind: TOverlayMouseKind; AButton: TOverlayButton;
  AX, AY, AWheel: Integer; AButtonDown, ADouble: Boolean): Boolean;
var
  Hit: TPanelHit;
  Notches: Integer;
  LayerTook: Boolean;
begin
  Result := False;
  { A selection's drag ends with the button's release (wherever it is):
    Auto for every image re-levels then (Day 26). }
  { The aiming loupe sees every mouse event over the view (Day 28). }
  AimMouse(AKind, AX, AY);
  { Tutor mode (Dec 4 2026): the popup follows the mouse; the mouse
    still works as usual. }
  if FTutorOn and (AKind = omMove) then
    TutorUpdate(AX, AY);
  if (AKind = omUp) and FSelDragging then
  begin
    FSelDragging := False;
    FSelDragDone := True;
  end;
  if FPanel = nil then
    Exit;
  SyncPanelLayout;
  { The "TC" label (bottom right): a click cycles following Total
    Commander off / its folder / and its cursor (user, Day 23). }
  { Not where the open sort panel lies over it (1.4, Day 40): a click on a
    sort button there switched following on. }
  if (AKind = omDown) and (AButton = obLeft) and FRenderer.BadgeHit(AX, AY)
    and not (FPanel.Visible and FPanel.Contains(AX, AY)) then
  begin
    SetFollowMode((FFollowMode + 1) mod 3);
    Exit(True);
  end;
  { A right double-click there (1.4, user): side by side, both windows
    back to the halves. A single right click still opens the menu, once
    the double-click time is over (PumpDeliveries). }
  if (AKind = omDown) and (AButton = obRight) and FRenderer.BadgeHit(AX, AY)
    and not (FPanel.Visible and FPanel.Contains(AX, AY)) then
  begin
    FBadgeRightDown := True;
    if FBadgeMenuAtMs > 0 then
    begin
      FBadgeMenuAtMs := 0;
      FormCommand(cmdSideBySide, 0, 0, 1);
    end
    else
    begin
      FBadgeMenuAtMs := NowMs + FDoubleClickMs;
      FBadgeMenuX := AX;
      FBadgeMenuY := AY;
    end;
    Exit(True);
  end;
  if (AKind = omUp) and (AButton = obRight) and FBadgeRightDown then
  begin
    FBadgeRightDown := False;
    Exit(True);
  end;
  { The preview strip (top, Day 27) and the filter panel (left edge)
    first. }
  if HandleStripMouse(AKind, AButton, AX, AY, AWheel) then
    Exit(True);
  if HandleFilterMouse(AKind, AButton, AX, AY, AWheel, AButtonDown, ADouble) then
    Exit(True);
  { The magnifier (not over the open sort panel). }
  if HandleLensMouse(AKind, AButton, AX, AY, AWheel, AButtonDown) then
    Exit(True);
  { The edition's layers (uExtensions, M0): over the view, not over the
    open sort panel. A move they take still reaches the panel (its edge
    must keep opening it). }
  LayerTook := HandleLayerMouse(AKind, AButton, AX, AY, AWheel);
  if LayerTook and not (AKind in [omMove, omLeave]) then
    Exit(True);
  Result := LayerTook;
  case AKind of
    omMove:
      begin
        if FPanel.NoteMouse(AX, AY, AButtonDown, NowMs) then
          UpdatePanel;
        { Off the panel: a dynamic list's used folders go up (Day 32). }
        if FConfig.SortFolders.HasUse and not FPanel.MouseOnPanel then
          ApplySortUse;
      end;

    omLeave:
      begin
        FPanel.MouseGone(NowMs);
        if FPanel.Visible then
          UpdatePanel;
        if FConfig.SortFolders.HasUse then
          ApplySortUse;
      end;

    omWheel:
      if FPanel.Contains(AX, AY) then
      begin
        Result := True;
        Notches := AWheel div 120;
        if Notches = 0 then
          Notches := Sign(AWheel);
        if FPanel.Scroll(Notches) then
          UpdatePanel;
      end;

    omDown:
      if FPanel.Contains(AX, AY) then
      begin
        Result := True;
        FPanelPress := FPanel.HitTest(AX, AY);
        FPanelPressButton := AButton;
        FPanelPressX := AX;
        FPanelPressY := AY;
        FPanelQuietUntil := NowMs + 30000;     { until released }
      end;

    omUp:
      begin
        Result := True;
        { Quiet for a double-click's second click (and its release). }
        FPanelQuietUntil := NowMs + FDoubleClickMs + 200;
        { A swipe over a button, to the right (Day 21, user) or to the
          left (Day 24, user): into its folder. Else it acts on release,
          where it was pressed (like a button). }
        Hit := FPanel.HitTest(AX, AY);
        if (FPanelPress.Part in [ppSlot, ppSlotMenu, ppContainer])
          and (Abs(AX - FPanelPressX) >= Round(SwipePx * Max(1.0, FPanelScale)))
          and (Abs(AY - FPanelPressY) < Abs(AX - FPanelPressX)) then
        begin
          if FPanelPress.Part = ppContainer then
            OpenContainerInView(FPanelPress.Slot)     { a .lif (M2c) }
          else
          begin
            OpenSlotFolder(FPanelPress.Slot);
            FFMShowSlot := FPanelPress.Slot;   { shown there afterwards }
          end;
        end
        else if (FPanelPress.Part <> ppNone) and (Hit.Part = FPanelPress.Part)
          and (Hit.Slot = FPanelPress.Slot) then
          PanelClick(Hit, FPanelPressButton);
        FPanelPress.Part := ppNone;
        FPanelPress.Slot := -1;
      end;
  end;
end;

procedure TMView.PanelClick(const AHit: TPanelHit; AButton: TOverlayButton);
var
  P: TPoint;
begin
  { 1.4 (user): any click on a sort button shows its folder in the file
    manager too ([Sort] ShowInFileManager). }
  if AHit.Part = ppSlot then
    FFMShowSlot := AHit.Slot;     { sent when the clicking is over (timer) }
  case AHit.Part of
    ppSlot:
      if AButton = obMiddle then
        OpenSlotFolder(AHit.Slot)          { wheel click: into the folder }
      else if (AButton in [obLeft, obRight]) and not SecondSlotClick(AHit.Slot, AButton) then
      begin
        { The first click only says what a double click does. }
        FPanel.FooterText := 'double-click:' + LineEnding + 'left = copy,  right = move';
        UpdatePanel;
      end
      else if AButton in [obLeft, obRight] then
      begin
        { A double click copies / moves: not a visit, so the file manager
          isn't sent there either (Day 40, user). }
        FFMShowSlot := -1;
        SortCurrent(AHit.Slot, AButton = obRight);
        { Unpinned: closes after each action (user), once its flash has
          been seen. }
        FPanel.CloseAfterAction(NowMs);
        UpdatePanel;
      end;

    ppSlotMenu, ppAdd:
      if Assigned(FOnSortMenu) and Assigned(FSurface) then
      begin
        P := FSurface.ClientToScreen(Point(FPanel.PanelLeft, 0));
        P.Y := Mouse.CursorPos.Y;
        if AHit.Part = ppAdd then
          FOnSortMenu(-1, P)
        else
          FOnSortMenu(AHit.Slot, P);
      end;

    ppListPrev:
      CycleSortList(-1);
    ppListNext:
      CycleSortList(1);

    { The title (Day 32, user): a double-click switches dynamic sorting. }
    ppTitle:
      { Right double-click (Dec 16 2026): the list overview at once (the
        form's, slot -3). Right click (Dec 15 2026): the list's menu -
        name, overview, follow a folder (slot -2), once the double-click
        time is over (PumpDeliveries). }
      if (AButton = obRight) and Assigned(FOnSortMenu) and Assigned(FSurface) then
      begin
        if FTitleMenuAtMs > 0 then
        begin
          FTitleMenuAtMs := 0;
          FOnSortMenu(-3, Mouse.CursorPos);
        end
        else
        begin
          P := FSurface.ClientToScreen(Point(FPanel.PanelLeft, 0));
          P.Y := Mouse.CursorPos.Y;
          FTitleMenuPos := P;
          FTitleMenuAtMs := NowMs + FDoubleClickMs;
        end;
      end
      else if AButton = obLeft then
      begin
        if SecondSlotClick(-5000, AButton) then
        begin
          FTitlePickAtMs := 0;          { a double-click: no picker }
          SetSortListDynamic(not SortListDynamic);
        end
        else
        begin
          FPanel.FooterText := 'double-click the title:' + LineEnding + 'dynamic sorting on / off';
          UpdatePanel;
          { A single click (Dec 19 2026): all lists beside the panel, to
            switch to one - once no second click came. }
          if Assigned(FOnSortMenu) and Assigned(FSurface) and (not FConfig.SortFolders.Rapid)
            and (FConfig.SortFolders.ListCount > 1) then
          begin
            P := FSurface.ClientToScreen(Point(FPanel.PanelLeft, 0));
            P.Y := Mouse.CursorPos.Y;
            FTitlePickPos := P;
            FTitlePickAtMs := NowMs + FDoubleClickMs;
          end;
        end;
      end;

    ppPin:
      begin
        FPanel.Pinned := not FPanel.Pinned;
        FConfig.SortPinned := FPanel.Pinned;
        FConfig.SaveSort;
        UpdatePanel;
      end;

    ppFooter:
      UndoLast;

    { Containers (M2c; never in MView). }
    { A double-click opens it in the view, left or right (Dec 4 2026,
      user: nothing is moved or copied into a container, so the right
      double-click's "move" is free here); the open one lists its
      images again. }
    ppContainer:
      if AButton = obMiddle then
        OpenContainerInView(AHit.Slot)
      else if (AButton in [obLeft, obRight]) and SecondSlotClick(-1000 - AHit.Slot, AButton) then
      begin
        if SameText(FPanel.Container(AHit.Slot).Path, FPanelContainer) then
          EnterContainer(AHit.Slot)
        else
          OpenContainerInView(AHit.Slot);
      end
      else if AButton in [obLeft, obRight] then
      begin
        FPanel.FooterText := 'double-click: open it';
        UpdatePanel;
      end;

    ppContainerMenu:
      ;                                    { no pinned containers any more (Day 25) }

    ppBack:
      if AButton = obLeft then
      begin
        { From a stack's frames back to its .lif's images (Day 26); from
          a container's images back to its folder, on its item (Dec 4
          2026). }
        if (FFramesOf <> '') and (FPanel.ContainerCount > 0) then
          EnterContainer(0)
        else
          LeaveContainerInView;
      end;

    ppEntry:
      if (AButton = obLeft) and (AHit.Slot >= 0) and (AHit.Slot < FPanel.EntryCount) then
      begin
        if FFramesOf <> '' then
          ShowContainerFrame(AHit.Slot)               { a stack's frame (Day 26) }
        else if FPanel.Entry(AHit.Slot).Frames > 1 then
        begin
          { A stack: a click shows its projection, a double-click lists its
            frames (user, Day 25). }
          if SecondSlotClick(-2000 - AHit.Slot, AButton) then
            EnterFrames(FPanel.Entry(AHit.Slot).VirtualName)
          else
          begin
            { Shown already: not opened again (a rescan would bring the
              projection back over a frame clicked meanwhile). }
            if FShowingPaste or not FNavigator.HasCurrentImage
              or not SameText(FPanel.Entry(AHit.Slot).VirtualName, FNavigator.CurrentFileName) then
              OpenMedia(FPanel.Entry(AHit.Slot).VirtualName);
            FPanel.FooterText := 'double-click: its frames';
            UpdatePanel;
          end;
        end
        else
          OpenMedia(FPanel.Entry(AHit.Slot).VirtualName);
      end
      else if (AButton = obRight) and (AHit.Slot >= 0) and (AHit.Slot < FPanel.EntryCount)
        and ((FFramesOf <> '') or (FPanel.Entry(AHit.Slot).Frames > 1)) then
      begin
        { A stack (or one of its frames): a right double-click plays it in
          the view, again stops it (user, Day 25: nothing can be moved
          into a stack, the right double-click is free there). }
        if SecondSlotClick(-3000 - AHit.Slot, AButton) then
        begin
          if FFramesOf <> '' then
            PlayStack(FFramesOf)
          else
            PlayStack(FPanel.Entry(AHit.Slot).VirtualName);
        end
        else
        begin
          FPanel.FooterText := 'right double-click: play it';
          UpdatePanel;
        end;
      end;
  end;
end;

{ The file shown can be sorted: a file (not a pasted or cropped image). }
{ A click on a button (released there): True if it is the second of a
  double click (same button, same mouse button, within the system's
  double-click time, hardly moved); then the pair is used up. Otherwise
  it is remembered as a first click. }
function TMView.SecondSlotClick(ASlot: Integer; AButton: TOverlayButton): Boolean;
var
  NowTime: Double;
  Near: Integer;
begin
  NowTime := NowMs;
  Near := Round(6 * Max(1.0, FPanelScale));
  Result := (FSlotClickSlot = ASlot) and (FSlotClickButton = AButton)
    and (NowTime - FSlotClickMs <= FDoubleClickMs)
    and (Abs(FPanelPressX - FSlotClickX) <= Near) and (Abs(FPanelPressY - FSlotClickY) <= Near);
  if Result then
    FSlotClickSlot := -1
  else
  begin
    FSlotClickSlot := ASlot;
    FSlotClickButton := AButton;
    FSlotClickMs := NowTime;
    FSlotClickX := FPanelPressX;
    FSlotClickY := FPanelPressY;
  end;
end;

{ Into slot ASlot's folder, from the panel (closes it, unpinned). }
procedure TMView.OpenSlotFolder(ASlot: Integer);
begin
  OpenSortFolder(ASlot);
  if Assigned(FPanel) then
  begin
    FPanel.CloseAfterAction(NowMs);
    UpdatePanel;
  end;
end;

{ 1.4 (user): a click on a sort button shows its folder in the file
  manager ([Sort] ShowInFileManager: which panel; 0 = off). Only in
  follow mode (1 or 2) and while it runs (it isn't started for this), quietly: the click goes on to do
  what it does. The same folder again within FMShowRepeatMs (the two
  clicks of a double click) is not sent twice. }
procedure TMView.ShowSortFolderInFM(ASlot: Integer);
const
  FMShowRepeatMs = 1500;
  PanelOf: array[1..2] of TFMPanel = (fpInactive, fpActive);
var
  FM: TFileManager;
  Folder: string;
begin
  if (FConfig.ShowInFileManager < 1) or (FConfig.ShowInFileManager > 2) then
    Exit;
  { Only while VV follows the file manager (user, Day 40): with follow
    off the two stay independent. }
  if FFollowMode = 0 then
    Exit;
  if (ASlot < 0) or (ASlot >= FConfig.SortFolders.Count) then
    Exit;
  FM := FileManager;
  if (FM = nil) or not FM.CanShowFolder or not FM.IsRunning then
    Exit;
  Folder := FConfig.SortFolders.Slot(ASlot).Folder;
  if (Folder = '') or not DirectoryExists(Folder) then
    Exit;
  if (Folder = FFMShownFolder) and (NowMs - FFMShownMs < FMShowRepeatMs) then
    Exit;
  { Day 40 (user: in follow mode, a copy / move by double click still took
    VV into the sort folder): what the file manager shows after VV sent
    it there is noted, not followed - VV sent it, VV doesn't go along. }
  FSyncHoldMs := NowMs + 2000;
  if FM.ShowFolder(Folder, PanelOf[FConfig.ShowInFileManager]) then
  begin
    FFMShownFolder := Folder;
    FFMShownMs := NowMs;
    FSyncHoldMs := NowMs + 2000;
  end;
end;

procedure TMView.OpenSortFolder(ASlot: Integer);
var
  Slot: TSortSlot;
begin
  if (ASlot < 0) or (ASlot >= FConfig.SortFolders.Count) then
    Exit;
  Slot := FConfig.SortFolders.Slot(ASlot);
  if Assigned(FPanel) then
  begin
    { A folder known to be missing: red, nothing opened. }
    if PanelSlotMissing(ASlot) then
    begin
      FPanel.Flash(ASlot, False, NowMs);
      SortNote('folder not found: ' + Slot.Folder, 'folder not found', SortNoteMs);
      Exit;
    end;
    FPanel.Flash(ASlot, True, NowMs);
  end;
  { The scanner says "Not found" if it has gone meanwhile. }
  OpenMedia(Slot.Folder);
  if FShowingPaste and (FPasteSavedAs = '') then
    SortNote('opening ' + Slot.Folder + ' ...   (the pasted / cropped image was not saved)',
      'opened ' + Slot.Name, 8000)
  else
    SortNote('opening ' + Slot.Folder + ' ...', 'opened ' + Slot.Name, SortNoteMs);
end;

function TMView.CanSortCurrent(out AFileName: string): Boolean;
begin
  AFileName := '';
  if FShowingPaste then
  begin
    ShowStatus('a pasted or cropped image is not a file yet: save it first', 5000);
    Exit(False);
  end;
  if not FNavigator.HasCurrentImage then
  begin
    ShowStatus('no image to sort', 3000);
    Exit(False);
  end;
  AFileName := FNavigator.CurrentFileName;
  { An image inside a container (.lif, M2b) is no file of its own. }
  if IsVirtualName(AFileName) then
  begin
    ShowStatus('an image inside ' + ExtractFileName(ContainerFileOf(AFileName))
      + ' can''t be copied, moved or deleted on its own', 5000);
    AFileName := '';
    Exit(False);
  end;
  Result := True;
end;

function TMView.FolderOnDisk: string;
begin
  Result := FNavigator.CurrentDirectory;
  if IsContainerName(ExcludeTrailingPathDelimiter(Result))
    and FileExists(ExcludeTrailingPathDelimiter(Result)) then
    Result := ExtractFileDir(ExcludeTrailingPathDelimiter(Result));
end;

{ Status line and panel footer together. }
procedure TMView.SortNote(const AStatus, AFooter: string; ADurationMs: Double);
begin
  if Assigned(FPanel) then
  begin
    FPanel.FooterText := AFooter;
    FPanel.Busy := Assigned(FMover) and FMover.Busy;
  end;
  ShowStatus(AStatus, ADurationMs);
  UpdatePanel;
end;

{ A move: the file leaves the lists at once and the next image shows
  (no waiting for the disk); it comes back if the move fails. }
{ Every job gets a number (to match its result); copies, moves and
  deletes are counted until reported (Undo waits for them). }
procedure TMView.QueueJob(var AJob: TFileJob);
begin
  Inc(FNextJobId);
  AJob.Id := FNextJobId;
  if AJob.Kind in [fjSort, fjDelete] then
    Inc(FJobsInFlight);
  Mover.Add(AJob);
end;

procedure TMView.StartMove(var AJob: TFileJob; AShow: Boolean);
var
  M: TMoveUnderWay;
begin
  M.Source := AJob.Source;
  if not FNavigator.ListedKey(AJob.Source, M.Key) then
  begin
    M.Key.FileName := AJob.Source;
    M.Key.FileSize := 0;
    M.Key.FileTime := 0;
  end;
  StopAnimation;
  FNavigator.RemoveFile(AJob.Source);
  FCache.DropFile(AJob.Source);
  M.FollowedBy := FNavigator.CurrentFileName;
  { Following the file manager's cursor (mode 2), 1.4 (user): the file
    leaves its panel too, and its cursor goes to the next file in ITS
    order. VV leads here: that move is noted, not followed, and VV's next
    image goes under its cursor at once (SyncFileManager). }
  if FFollowMode = 2 then
  begin
    FSyncHoldMs := NowMs + 3000;
    FSyncPushFile := M.FollowedBy;
  end;
  QueueJob(AJob);
  M.JobId := AJob.Id;
  SetLength(FMoves, Length(FMoves) + 1);
  FMoves[High(FMoves)] := M;
  if AShow then
    ShowCurrent;
end;

procedure TMView.SortCurrent(ASlot: Integer; AMove: Boolean);
var
  FileName, Verb: string;
  Slot: TSortSlot;
  Job: TFileJob;
begin
  if (FPanel = nil) or (ASlot < 0) or (ASlot >= FConfig.SortFolders.Count) then
    Exit;
  { A pasted or cropped image: saved into the folder (Day 21, user). }
  if FShowingPaste then
  begin
    SortScratch(ASlot, AMove);
    Exit;
  end;
  if not CanSortCurrent(FileName) then
  begin
    FPanel.Flash(ASlot, False, NowMs);
    UpdatePanel;
    Exit;
  end;
  Slot := FConfig.SortFolders.Slot(ASlot);
  if SameText(ExcludeTrailingPathDelimiter(ExtractFileDir(FileName)), Slot.Folder) then
  begin
    FPanel.Flash(ASlot, False, NowMs);
    SortNote(ExtractFileName(FileName) + ' is already in ' + Slot.Name,
      'already in ' + Slot.Name, SortNoteMs);
    Exit;
  end;

  Job := Default(TFileJob);
  if AMove then
    Job.Action := faMove
  else
    Job.Action := faCopy;
  Job.Kind := fjSort;
  Job.Source := FileName;
  Job.TargetDir := Slot.Folder;
  Job.CreateTarget := False;   { a missing folder is reported, not made }
  Job.Slot := ASlot;
  Job.Caption := Slot.Name;
  Job.UndoOf := -1;
  { Day 32 (user): the same image there already (same name, identical
    bytes) is not copied again; a move puts this one into the
    deleted-files folder as dup1_<name> instead. }
  Job.DuplicateDir := FConfig.DeletedFilesFolder;
  Job.SameRun := ContinuesSortRun(FileName, Slot.Folder);

  { Day 32 (user): sorting goes on at once - the magnifier and the zoom /
    rotate mode end, and the slide show / dir preview counts the next
    image's time afresh. }
  SetMagnifier(False);
  if Assigned(FOnEndModes) then
    FOnEndModes(Self);
  FSlideNextMs := 0;
  FDirNextMs := 0;

  FPanel.JobStarted(ASlot);
  if AMove then
  begin
    Verb := 'moving';
    StartMove(Job);
  end
  else
  begin
    Verb := 'copying';
    QueueJob(Job);
  end;
  SortNote(Verb + ' ' + ExtractFileName(FileName) + ' to ' + Slot.Name + ' ...',
    Verb + ' to ' + Slot.Name + ' ...', 0);
end;

procedure TMView.DeleteCurrent;
var
  FileName: string;
  Job: TFileJob;
begin
  { A pasted or cropped image is no file: "deleting" it closes it. }
  if FShowingPaste then
  begin
    ShowStatus('closed the pasted / cropped image (it was not saved)', 5000);
    ShowCurrent;
    Exit;
  end;
  if not CanSortCurrent(FileName) then
    Exit;
  if SameText(ExcludeTrailingPathDelimiter(ExtractFileDir(FileName)),
    ExcludeTrailingPathDelimiter(FConfig.DeletedFilesFolder)) then
  begin
    SortNote(ExtractFileName(FileName) + ' is in the deleted-files folder already',
      'already deleted', SortNoteMs);
    Exit;
  end;
  Job := Default(TFileJob);
  Job.Action := faMove;
  Job.Kind := fjDelete;
  Job.Source := FileName;
  Job.TargetDir := FConfig.DeletedFilesFolder;
  Job.CreateTarget := True;
  Job.Slot := -1;
  Job.Caption := FolderDisplayName(Job.TargetDir);
  Job.UndoOf := -1;
  StartMove(Job);
  SortNote('deleting ' + ExtractFileName(FileName) + ' ...', 'deleting ...', 0);
end;

function TMView.UndoIndex(AId: Integer): Integer;
var
  I: Integer;
begin
  for I := 0 to High(FUndo) do
    if FUndo[I].Id = AId then
      Exit(I);
  Result := -1;
end;

{ The newest entry whose undo is not already under way; -1 = none. }
function TMView.LastUndo: Integer;
var
  I: Integer;
begin
  for I := High(FUndo) downto 0 do
    if not FUndo[I].Pending then
      Exit(I);
  Result := -1;
end;

procedure TMView.PruneImageUndo;
var
  Keep: array of TImageUndoEntry;
  Want: IDecodedImage;
  I, N: Integer;
begin
  if Length(FImageUndo) = 0 then
    Exit;
  Keep := nil;
  N := 0;
  if FShowingPaste then
    Want := FCurrentImage
  else
    Want := nil;
  { From the newest: the entry that put the image shown there, then the
    one that put its predecessor there, and so on. }
  for I := High(FImageUndo) downto 0 do
    if (Want <> nil) and (FImageUndo[I].Shown = Want) then
    begin
      SetLength(Keep, N + 1);
      Keep[N] := FImageUndo[I];
      Inc(N);
      Want := FImageUndo[I].Prev;
    end;
  { Oldest first again. }
  SetLength(FImageUndo, N);
  for I := 0 to N - 1 do
    FImageUndo[I] := Keep[N - 1 - I];
end;

function TMView.ImageUndoIndex: Integer;
begin
  PruneImageUndo;
  Result := High(FImageUndo);
end;

procedure TMView.ImageUndo(AIndex: Integer);
var
  E: TImageUndoEntry;
  Angle: Double;
begin
  E := FImageUndo[AIndex];
  Delete(FImageUndo, AIndex, Length(FImageUndo) - AIndex);
  { For Redo (Dec 23 2026): the image as it is now (saved or not). }
  E.ShownSavedAs := FPasteSavedAs;
  if Length(FImageRedo) >= 10 then
    Delete(FImageRedo, 0, 1);
  SetLength(FImageRedo, Length(FImageRedo) + 1);
  FImageRedo[High(FImageRedo)] := E;
  Angle := FRenderer.View.Angle;
  FKeepFilters := E.KeepFilters;
  try
    if E.Prev <> nil then
    begin
      ShowScratch(E.Prev, E.PrevTitle, E.PrevPrefix);
      FPasteSavedAs := E.PrevSavedAs;
      if Angle <> 0 then
        FRenderer.RotateBy(Angle);
    end
    else
      ShowCurrent;            { the file, as before (the unsaved image goes) }
  finally
    FKeepFilters := False;
  end;
  ShowStatus(E.Caption + ' - done (R or Ctrl+Y: redo)', 3000);
  UpdateInfo;
  Refresh;
end;

procedure TMView.PushImageUndo(const AImage: IDecodedImage; const ATitle, APrefix: string;
  AKeepFilters: Boolean);
begin
  PruneImageUndo;
  FImageRedo := nil;              { a new treatment: nothing to redo }
  if Length(FImageUndo) >= 10 then
    Delete(FImageUndo, 0, 1);
  SetLength(FImageUndo, Length(FImageUndo) + 1);
  with FImageUndo[High(FImageUndo)] do
  begin
    Stamp := NextUndoStamp;
    Shown := AImage;
    ShownTitle := ATitle;
    ShownPrefix := APrefix;
    ShownSavedAs := '';
    KeepFilters := AKeepFilters;
    BaseFile := '';
    if FShowingPaste and Assigned(FCurrentImage) then
    begin
      Prev := FCurrentImage;
      PrevTitle := FScratchTitle;
      PrevPrefix := FScratchPrefix;
      PrevSavedAs := FPasteSavedAs;
    end
    else
    begin
      Prev := nil;
      PrevTitle := '';
      PrevPrefix := '';
      PrevSavedAs := '';
      if FNavigator.HasCurrentImage then
        BaseFile := FNavigator.CurrentFileName;
    end;
    Caption := 'Undo ' + ATitle;
  end;
end;

function TMView.RedoReady: Boolean;
var
  E: TImageUndoEntry;
begin
  Result := False;
  if Length(FImageRedo) = 0 then
    Exit;
  E := FImageRedo[High(FImageRedo)];
  if E.Prev <> nil then
    Result := FShowingPaste and (FCurrentImage = E.Prev)
  else
    Result := (not FShowingPaste) and FNavigator.HasCurrentImage
      and SameText(FNavigator.CurrentFileName, E.BaseFile);
  { Something else on screen since: what Undo took back is gone. }
  if not Result then
    FImageRedo := nil;
end;

function TMView.RedoCaption: string;
var
  T: string;
begin
  Result := '';
  if not RedoReady then
    Exit;
  T := FImageRedo[High(FImageRedo)].Caption;
  if Copy(T, 1, 5) = 'Undo ' then
    Delete(T, 1, 5);
  Result := 'Redo ' + T;
end;

procedure TMView.RedoLast;
var
  E: TImageUndoEntry;
  Angle: Double;
begin
  if not RedoReady then
  begin
    ShowStatus('nothing to redo', 2000);
    Exit;
  end;
  E := FImageRedo[High(FImageRedo)];
  SetLength(FImageRedo, Length(FImageRedo) - 1);
  { Back onto the undo list (Undo goes back again: before / after). }
  PruneImageUndo;
  if Length(FImageUndo) >= 10 then
    Delete(FImageUndo, 0, 1);
  E.Stamp := NextUndoStamp;
  SetLength(FImageUndo, Length(FImageUndo) + 1);
  FImageUndo[High(FImageUndo)] := E;
  Angle := FRenderer.View.Angle;
  FKeepFilters := E.KeepFilters;
  try
    ShowScratch(E.Shown, E.ShownTitle, E.ShownPrefix);
  finally
    FKeepFilters := False;
  end;
  FPasteSavedAs := E.ShownSavedAs;
  if Angle <> 0 then
    FRenderer.RotateBy(Angle);
  ShowStatus('Redo ' + Copy(E.Caption, 6, MaxInt) + ' (Ctrl+Z: undo)', 3000);
  UpdateInfo;
  Refresh;
end;

procedure TMView.DeleteUndo(AIndex: Integer);
var
  I: Integer;
begin
  if (AIndex < 0) or (AIndex > High(FUndo)) then
    Exit;
  for I := AIndex to High(FUndo) - 1 do
    FUndo[I] := FUndo[I + 1];
  SetLength(FUndo, Length(FUndo) - 1);
end;

procedure TMView.AddUndo(const AJob: TFileJob; const APlaced: string);
var
  E: TUndoEntry;
begin
  Inc(FNextUndoId);
  E.Id := FNextUndoId;
  E.Kind := AJob.Kind;
  E.Action := AJob.Action;
  E.Original := AJob.Source;
  E.Placed := APlaced;
  E.Caption := AJob.Caption;
  E.Pending := False;
  E.Stamp := NextUndoStamp;
  if Length(FUndo) >= MaxUndoEntries then
    DeleteUndo(0);
  SetLength(FUndo, Length(FUndo) + 1);
  FUndo[High(FUndo)] := E;
end;

{ The edition's undo (the Lab's marks, Day 28) is the one to take back:
  it has one, newer than the newest file undo. }
function TMView.EditionUndoFirst: Boolean;
var
  I: Integer;
begin
  Result := False;
  if EditionUndoCaption = '' then
    Exit;
  I := LastUndo;
  Result := (I < 0) or (EditionUndoStamp > FUndo[I].Stamp);
end;

function TMView.UndoCaption: string;
var
  I: Integer;
begin
  Result := '';
  { The image undo, when it is the newest of all (Day 31). }
  I := ImageUndoIndex;
  if (I >= 0) and not ((EditionUndoCaption <> '') and (EditionUndoStamp > FImageUndo[I].Stamp))
    and not ((LastUndo >= 0) and (FUndo[LastUndo].Stamp > FImageUndo[I].Stamp)) then
    Exit(FImageUndo[I].Caption);
  if EditionUndoFirst then
    Exit(EditionUndoCaption);
  I := LastUndo;
  if I < 0 then
    Exit;
  case FUndo[I].Kind of
    fjDelete: Result := 'Undo delete of ' + ExtractFileName(FUndo[I].Original);
  else
    if FUndo[I].Action = faCopy then
      Result := 'Undo copy of ' + ExtractFileName(FUndo[I].Original) + ' to ' + FUndo[I].Caption
    else
      Result := 'Undo move of ' + ExtractFileName(FUndo[I].Original) + ' to ' + FUndo[I].Caption;
  end;
end;

{ Undo, never a real delete: a copy goes into the deleted-files folder;
  a moved or deleted file goes back to its folder (under its old name,
  or with _1 if that is taken now). }
procedure TMView.UndoLast;
var
  I: Integer;
  Job: TFileJob;
begin
  { The image undo (Day 31) when it is the newest of all. }
  I := ImageUndoIndex;
  if (I >= 0) and not ((EditionUndoCaption <> '') and (EditionUndoStamp > FImageUndo[I].Stamp))
    and not ((LastUndo >= 0) and (FUndo[LastUndo].Stamp > FImageUndo[I].Stamp)) then
  begin
    ImageUndo(I);
    Exit;
  end;
  { The edition's (a mark) when it is the newer: at once, no file job. }
  if EditionUndoFirst then
  begin
    EditionUndo;
    Refresh;
    Exit;
  end;
  { A copy / move still under way would be the one to take back: wait
    for it. }
  if FJobsInFlight > 0 then
  begin
    SortNote('still copying / moving: undo when it is done', 'still working ...', 3000);
    Exit;
  end;
  I := LastUndo;
  if I < 0 then
  begin
    SortNote('nothing to undo', 'nothing to undo', 3000);
    Exit;
  end;
  Job := Default(TFileJob);
  Job.Action := faMove;
  Job.Kind := fjUndo;
  Job.Source := FUndo[I].Placed;
  Job.Slot := -1;
  Job.Caption := FUndo[I].Caption;
  Job.UndoOf := FUndo[I].Id;
  Job.CreateTarget := True;
  if FUndo[I].Action = faCopy then
    Job.TargetDir := FConfig.DeletedFilesFolder
  else
  begin
    Job.TargetDir := ExtractFileDir(FUndo[I].Original);
    Job.TargetName := ExtractFileName(FUndo[I].Original);
  end;
  FUndo[I].Pending := True;
  QueueJob(Job);
  SortNote('undoing ...', 'undoing ...', 0);
end;

{ UI thread: a job of the mover is done. }
procedure TMView.HandleFileJobDone(const AResult: TFileJobResult);
var
  J, AsCopy: TFileJob;
  Name, Status, Footer, NewName, DeletedDir: string;
  I, U: Integer;
  M: TMoveUnderWay;
  Entry: TUndoEntry;
  HadMove, Changed, BackHome, IsArchive: Boolean;
begin
  J := AResult.Job;
  if J.Kind = fjIcon then
  begin
    HandleIconWritten(AResult);
    Exit;
  end;
  IsArchive := TakeArchiveJob(J.Id);
  Name := ExtractFileName(J.Source);
  Changed := False;
  if (J.Kind in [fjSort, fjDelete]) and (FJobsInFlight > 0) then
    Dec(FJobsInFlight);

  { This job's move under way (matched by its number): done now. }
  HadMove := False;
  M := Default(TMoveUnderWay);
  for I := 0 to High(FMoves) do
    if FMoves[I].JobId = J.Id then
    begin
      M := FMoves[I];
      HadMove := True;
      for U := I to High(FMoves) - 1 do
        FMoves[U] := FMoves[U + 1];
      SetLength(FMoves, Length(FMoves) - 1);
      Break;
    end;

  NewName := '';
  if AResult.OK and not SameText(ExtractFileName(AResult.ResultFile), Name)
    and (J.Kind <> fjUndo) then
    NewName := ' as ' + ExtractFileName(AResult.ResultFile);

  if J.Kind in [fjSort, fjDelete] then
  begin
    if AResult.OK then
      { Into a folder that is browsed too: it shows up there. }
      FNavigator.AddFile(AResult.ResultFile, AResult.Size, AResult.Modified);

    if AResult.OK and AResult.KeptSource and (J.Kind = fjDelete) then
    begin
      { A delete that only copied: the file is still there (in use).
        Nothing to undo; the extra copy in the deleted-files folder is
        harmless. }
      if HadMove then
      begin
        FNavigator.AddFile(M.Key.FileName, M.Key.FileSize, M.Key.FileTime);
        if SameText(FNavigator.CurrentFileName, M.FollowedBy)
          and FNavigator.SelectFile(M.Key.FileName) then
          Changed := True;
      end;
      Status := 'could not delete ' + Name + ': it is in use (a copy went into '
        + J.TargetDir + ')';
      Footer := 'not deleted:' + LineEnding + 'in use';
    end
    else if AResult.OK and AResult.KeptSource then
    begin
      { Moved to another drive, but the original was in use and stays:
        it is a copy. The original is listed again. }
      if HadMove then
      begin
        FNavigator.AddFile(M.Key.FileName, M.Key.FileSize, M.Key.FileTime);
        if SameText(FNavigator.CurrentFileName, M.FollowedBy)
          and FNavigator.SelectFile(M.Key.FileName) then
          Changed := True;
      end;
      AsCopy := J;
      AsCopy.Action := faCopy;
      AddUndo(AsCopy, AResult.ResultFile);
      Status := 'copied ' + Name + ' to ' + J.Caption + NewName
        + ', but the original could not be removed (in use)';
      Footer := 'copied only (in use)' + LineEnding + 'click here: undo';
    end
    else if AResult.OK and AResult.Duplicate and (J.Action = faCopy) then
    begin
      { Day 32: the identical image is there already: nothing copied,
        nothing to undo. }
      Status := Name + ' is already in ' + J.Caption + ' (identical): not copied again';
      Footer := 'already in ' + J.Caption + LineEnding + '(identical): not copied';
    end
    else if AResult.OK and AResult.Duplicate then
    begin
      { A move: this one went into the deleted-files folder as dupN_. }
      AddUndo(J, AResult.ResultFile);
      Status := Name + ' is already in ' + J.Caption + ' (identical): this one went to '
        + ExtractFileDir(AResult.ResultFile) + ' as ' + ExtractFileName(AResult.ResultFile);
      Footer := 'already in ' + J.Caption + ':' + LineEnding + 'this one to deleted files'
        + LineEnding + 'click here: undo';
    end
    else if AResult.OK then
    begin
      AddUndo(J, AResult.ResultFile);
      if J.Kind = fjDelete then
      begin
        Status := 'deleted ' + Name + ' (moved to ' + J.TargetDir + ')';
        Footer := 'deleted ' + Name;
      end
      else if J.Action = faCopy then
      begin
        Status := 'copied ' + Name + ' to ' + J.Caption + NewName;
        Footer := 'copied to ' + J.Caption;
      end
      else
      begin
        Status := 'moved ' + Name + ' to ' + J.Caption + NewName;
        Footer := 'moved to ' + J.Caption;
      end;
      Footer := Footer + LineEnding + 'click here: undo';
    end
    else
    begin
      { The move failed: the file is back in the lists; still where it
        was if the user hasn't gone on. }
      if HadMove then
      begin
        FNavigator.AddFile(M.Key.FileName, M.Key.FileSize, M.Key.FileTime);
        if SameText(FNavigator.CurrentFileName, M.FollowedBy)
          and FNavigator.SelectFile(M.Key.FileName) then
          Changed := True;
      end;
      if J.Kind = fjDelete then
        Status := 'could not delete ' + Name + ': ' + AResult.Message
      else if J.Action = faCopy then
        Status := 'could not copy ' + Name + ' to ' + J.Caption + ': ' + AResult.Message
      else
        Status := 'could not move ' + Name + ' to ' + J.Caption + ': ' + AResult.Message;
      Footer := 'failed:' + LineEnding + AResult.Message;
    end;
  end
  else
  begin
    { Undo. What was taken back decides what follows: a copy went into
      the deleted-files folder, a moved or deleted file is back home. }
    U := UndoIndex(J.UndoOf);
    BackHome := True;
    if U >= 0 then
    begin
      Entry := FUndo[U];
      BackHome := Entry.Action = faMove;
    end;
    if AResult.OK then
    begin
      if U >= 0 then
        DeleteUndo(U);
      { The copy / the moved file left its place ... }
      if FNavigator.RemoveFile(J.Source) then
        Changed := True;
      FCache.DropFile(J.Source);
      { ... and is where it goes now (shown again if that is the folder
        being browsed). }
      FNavigator.AddFile(AResult.ResultFile, AResult.Size, AResult.Modified);
      if BackHome and FNavigator.SelectFile(AResult.ResultFile) then
        Changed := True;
      if BackHome then
        Status := 'undone: ' + ExtractFileName(AResult.ResultFile) + ' is back in '
          + ExtractFileDir(AResult.ResultFile)
      else
      begin
        DeletedDir := ExtractFileDir(AResult.ResultFile);
        Status := 'undone: the copy ' + Name + ' went into ' + DeletedDir;
      end;
      if AResult.KeptSource then
        Status := Status + ' (the other one could not be removed: in use)';
      Footer := 'undone';
    end
    else
    begin
      if U >= 0 then
        FUndo[U].Pending := False;
      Status := 'could not undo: ' + AResult.Message;
      Footer := 'undo failed:' + LineEnding + AResult.Message;
    end;
  end;

  { The confirmation: the button flashes in its colour (red: failed);
    delete and undo: the bottom line. }
  { A dynamic list (Day 32): the folder goes up, once the mouse has left
    the panel. }
  if (J.Kind = fjSort) and AResult.OK and not J.SameRun then
  begin
    FConfig.SortFolders.NoteUsed(J.TargetDir);
    if Assigned(FPanel) and not FPanel.MouseOnPanel then
      ApplySortUse;
  end;
  { A failed one ends the run: the next file counts afresh (1.4). }
  if (J.Kind = fjSort) and not AResult.OK then
    FSortRunFolder := '';
  if Assigned(FPanel) then
  begin
    if J.Kind = fjSort then
      FPanel.JobDone(J.Slot, AResult.OK, NowMs)
    else
      FPanel.JobDone(-1, AResult.OK and not ((J.Kind = fjDelete) and AResult.KeptSource), NowMs);
  end;

  if Changed then
    ShowCurrent
  else
    UpdateInfo;
  { Archive mode (Dec 23 2026): one note for the whole series (a failure
    at once). }
  if IsArchive then
  begin
    if AResult.OK then
      Inc(FArchiveDone)
    else
    begin
      Inc(FArchiveFailed);
      SortNote(Status, Footer, 10000);
    end;
    if Length(FArchiveIds) = 0 then
      ArchiveBatchDone;
    Exit;
  end;
  if AResult.OK then
    SortNote(Status, Footer, SortNoteMs)
  else
    SortNote(Status, Footer, 10000);
end;

{ ---- Archive mode (Dec 23 2026, user request) ------------------------

  Right-click menu "Archive mode": a bar at the top left (uArchiveBar).
  On notes the image shown and every image viewed after it; Pause /
  Paused stops and resumes noting; Off makes the next numbered folder
  (00001 ...) in [Directories] ArchiveDir through Double Commander (its
  remote control: cm_MakeDir), gives it the first image's date, and moves
  (or copies) the images into it as sort jobs (each one undoable); a move
  goes on to the next image. When all are done: one note, the folder
  shown is scanned again quietly, the sort panel looked at again, and
  Double Commander's inactive panel shows ArchiveDir while VV follows it
  (FollowDirManager). Cancel drops the list. Only with Double Commander:
  there the folders are renamed, moved and sent to a sort list. }

function TMView.ArchiveMode: Boolean;
begin
  Result := FArchiveOn;
end;

function TMView.CanArchive: Boolean;
var
  FM: TFileManager;
begin
  FM := FileManager;
  Result := (FM <> nil) and FM.CanMakeFolder;
end;

procedure TMView.ArchiveBarChanged;
begin
  if ArchiveBar = nil then
    Exit;
  ArchiveBar.SetState(FArchiveOn, FArchiveCopy, FArchiveSelecting, FArchivePaused,
    ArchiveCount);
  if Assigned(FFilterPanel) then
  begin
    FFilterPanel.SetTopReserve(ArchiveBar.ReservedHeight);
    UpdateFilterPanel;
  end;
  Refresh;
end;

procedure TMView.SetArchiveMode(AOn: Boolean);
begin
  if AOn = FArchiveOn then
    Exit;
  if AOn and not CanArchive then
  begin
    ShowNote('Archive mode works with Double Commander only ([FileManager] DirManager=1, '
      + '[Directories] DoubleCommander=)', 6000);
    Exit;
  end;
  if (not AOn) and (ArchiveCount > 0) then
    StatusNote('Archive mode off: the ' + IntToStr(ArchiveCount)
      + ' images noted were dropped (nothing moved)', 5000)
  else if AOn then
    StatusNote('Archive mode: On notes the images you view, Off ' + LowerCase(ArchiveBar.Caption(abMoveCopy))
      + 's them into a new folder in ' + FConfig.ArchiveDir, 5000)
  else
    StatusNote('Archive mode off', 2000);
  FArchiveOn := AOn;
  FArchiveSelecting := False;
  FArchivePaused := False;
  FArchiveList.Clear;
  { The bar's size (the view may not have been laid out yet). }
  if ArchiveBar <> nil then
    ArchiveBar.SetViewSize(FPanelViewW, FPanelViewH, Max(FPanelScale, 0.5));
  ArchiveBarChanged;
end;

function TMView.ArchiveCount: Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := 0 to FArchiveList.Count - 1 do
    if FArchiveList.Objects[I] <> nil then
      Inc(Result);
end;

procedure TMView.ArchiveNotedFiles(AFiles: TStrings);
var
  I: Integer;
begin
  AFiles.Clear;
  for I := 0 to FArchiveList.Count - 1 do
    if FArchiveList.Objects[I] <> nil then
      AFiles.Add(FArchiveList[I]);
end;

procedure TMView.ArchiveMark(AIndex: Integer; ANoted: Boolean);
begin
  if ANoted then
    FArchiveList.Objects[AIndex] := TObject(PtrInt(1))
  else
    FArchiveList.Objects[AIndex] := nil;
end;

{ The image shown while On (Dec 24 2026, user): a new one joins the
  trail (noted unless paused); one already in it - the user went back -
  ends the trail there (not while paused: then the series stays as it
  is), so the series is always the sequence up to the image on screen. }
procedure TMView.ArchiveNoteShown(const AFileName: string);
var
  I: Integer;
begin
  if not (FArchiveOn and FArchiveSelecting) then
    Exit;
  if (AFileName = '') or IsVirtualName(AFileName) then
    Exit;
  I := FArchiveList.IndexOf(AFileName);
  if I >= 0 then
  begin
    if FArchivePaused then
      Exit;
    while FArchiveList.Count > I + 1 do
      FArchiveList.Delete(FArchiveList.Count - 1);
  end
  else
  begin
    FArchiveList.Add(AFileName);
    ArchiveMark(FArchiveList.Count - 1, not FArchivePaused);
  end;
  ArchiveBarChanged;
end;

procedure TMView.HandleArchiveButton(AButton: TArchiveButton);
var
  Name: string;
  I: Integer;
begin
  case AButton of
    abMoveCopy:
      FArchiveCopy := not FArchiveCopy;
    abOnOff:
      if FArchiveSelecting then
      begin
        ArchiveFinish;
        Exit;
      end
      else
      begin
        FArchiveSelecting := True;
        FArchivePaused := False;
        FArchiveList.Clear;
        Name := '';
        if FNavigator.HasCurrentImage and not FShowingPaste then
          Name := FNavigator.CurrentFileName;
        ArchiveNoteShown(Name);
        StatusNote('Archive: noting the images you view (Off: ' + LowerCase(ArchiveBar.Caption(abMoveCopy))
          + ' them into a new folder)', 3000);
      end;
    abPause:
      if FArchiveSelecting then
      begin
        FArchivePaused := not FArchivePaused;
        { Going on (Dec 24 2026, user): from the image shown, every image
          noted so far kept (the image shown noted, wherever it is). }
        if (not FArchivePaused) and FNavigator.HasCurrentImage and not FShowingPaste then
        begin
          Name := FNavigator.CurrentFileName;
          if not IsVirtualName(Name) then
          begin
            I := FArchiveList.IndexOf(Name);
            if I < 0 then
            begin
              FArchiveList.Add(Name);
              I := FArchiveList.Count - 1;
            end;
            ArchiveMark(I, True);
          end;
        end;
      end;
    abCancel:
      begin
        if ArchiveCount > 0 then
          StatusNote('Archive: the list (' + IntToStr(ArchiveCount) + ' images) dropped', 3000);
        FArchiveSelecting := False;
        FArchivePaused := False;
        FArchiveList.Clear;
      end;
  end;
  ArchiveBarChanged;
end;

procedure TMView.ArchiveFinish;
var
  FM: TFileManager;
  Base, Name, FileName: string;
  Files: TStringList;
  Job: TFileJob;
  I, Missing: Integer;
  Moving: Boolean;
begin
  if ArchiveCount = 0 then
  begin
    FArchiveList.Clear;
    FArchiveSelecting := False;
    FArchivePaused := False;
    ArchiveBarChanged;
    StatusNote('Archive: no images noted', 3000);
    Exit;
  end;
  if Length(FArchiveIds) > 0 then
  begin
    ShowNote('Archive: the last series is still being ' + FArchiveVerb + ' - Off again in a moment', 4000);
    Exit;
  end;
  FM := FileManager;
  if (FM = nil) or not FM.CanMakeFolder then
  begin
    ShowNote('Archive mode works with Double Commander only - the list is kept', 6000);
    Exit;
  end;
  if not FM.IsRunning then
  begin
    ShowNote('Double Commander is not running - start it and click Off again (the list of '
      + IntToStr(ArchiveCount) + ' images is kept)', 8000);
    Exit;
  end;
  Base := ExcludeTrailingPathDelimiter(FConfig.ArchiveDir);
  if (Base = '') or (not DirectoryExists(Base) and not FM.MakeFolder(Base)
    and not ForceDirectories(Base)) then
  begin
    ShowNote('Archive: the folder ' + Base + ' ([Directories] ArchiveDir) can''t be made', 8000);
    Exit;
  end;
  Name := NextArchiveName(Base);
  FArchiveFolder := IncludeTrailingPathDelimiter(Base) + Name;
  if not FM.MakeFolder(FArchiveFolder) then
  begin
    ShowNote('Double Commander could not make ' + FArchiveFolder + ': ' + FM.Info
      + ' (the list is kept)', 8000);
    Exit;
  end;
  { The folder dated as its first image. }
  Files := TStringList.Create;
  ArchiveNotedFiles(Files);
  FArchiveTime := ReadArchiveTime(Files[0]);
  ApplyArchiveTime(FArchiveFolder, FArchiveTime);

  Moving := not FArchiveCopy;
  if Moving then
    FArchiveVerb := 'moved'
  else
    FArchiveVerb := 'copied';
  FArchiveDone := 0;
  FArchiveFailed := 0;
  FArchiveIds := nil;
  Missing := 0;
  try
    { The list is closed: the next images are not noted. }
    FArchiveList.Clear;
    FArchiveSelecting := False;
    FArchivePaused := False;
    if Moving then
    begin
      StopAnimation;
      SetMagnifier(False);
    end;
    for I := 0 to Files.Count - 1 do
    begin
      FileName := Files[I];
      if not FileExists(FileName) then
      begin
        Inc(Missing);
        Continue;
      end;
      Job := Default(TFileJob);
      if Moving then
        Job.Action := faMove
      else
        Job.Action := faCopy;
      Job.Kind := fjSort;
      Job.Source := FileName;
      Job.TargetDir := FArchiveFolder;
      Job.CreateTarget := True;
      Job.Slot := -1;
      Job.Caption := 'archive ' + Name;
      Job.UndoOf := -1;
      Job.SameRun := True;          { no sort list moves its folder up }
      if Moving then
        StartMove(Job, False)
      else
        QueueJob(Job);
      SetLength(FArchiveIds, Length(FArchiveIds) + 1);
      FArchiveIds[High(FArchiveIds)] := Job.Id;
    end;
  finally
    Files.Free;
  end;
  ArchiveBarChanged;
  { A move: on to the next image (once). }
  if Moving then
    ShowCurrent;
  { Double Commander's other panel: the archive, while VV follows it. }
  if FFollowMode > 0 then
    FM.ShowFolder(Base, fpInactive);
  if Length(FArchiveIds) = 0 then
  begin
    StatusNote('Archive: the images noted are gone (' + IntToStr(Missing) + ' missing) - '
      + Name + ' stays empty', 6000);
    Exit;
  end;
  if Missing > 0 then
    StatusNote(Format('archiving %d images into %s ... (%d no longer there)',
      [Length(FArchiveIds), Name, Missing]), 4000)
  else
    StatusNote(Format('archiving %d images into %s ...', [Length(FArchiveIds), Name]), 4000);
end;

function TMView.TakeArchiveJob(AId: Integer): Boolean;
var
  I: Integer;
begin
  Result := False;
  for I := 0 to High(FArchiveIds) do
    if FArchiveIds[I] = AId then
    begin
      Delete(FArchiveIds, I, 1);
      Exit(True);
    end;
end;

procedure TMView.ArchiveBatchDone;
var
  Text: string;
begin
  { The date again (elsewhere than Windows the folder's time is its
    modification time, which the files just changed). }
  ApplyArchiveTime(FArchiveFolder, FArchiveTime);
  Text := Format('archived: %d images %s into %s', [FArchiveDone, FArchiveVerb, FArchiveFolder]);
  if FArchiveFailed > 0 then
    Text := Text + Format('  (%d failed)', [FArchiveFailed]);
  SortNote(Text, 'archived ' + IntToStr(FArchiveDone) + LineEnding + ExtractFileName(FArchiveFolder),
    SortNoteMs * 2);
  FArchiveNote := Text;
  { The folder shown and the sort panel's folders looked at again, quietly. }
  if (not FMissingRescan) or (NowMs - FMissingRescanMs > 30000) then
  begin
    FMissingRescan := True;
    FMissingRescanMs := NowMs;
    Application.QueueAsyncCall(@MissingRescan, 0);
  end;
  RequestIcons(False);
  UpdatePanel;
end;

procedure TMView.ShowSortPanel(AShow: Boolean);
begin
  if FPanel = nil then
    Exit;
  SyncPanelLayout;
  if AShow then
    FPanel.Show(True)
  else
    FPanel.Hide;
  UpdatePanel;
end;

function TMView.SortPanelVisible: Boolean;
begin
  Result := Assigned(FPanel) and FPanel.Visible;
end;

{ ---- The preview strip (Day 27, testers) ---- }

procedure TMView.SetPreviewStrip(AShow, AByEdge: Boolean);
begin
  if FStrip = nil then
    Exit;
  if AShow = FStrip.Visible then
    Exit;
  if AShow then
  begin
    if not FNavigator.HasCurrentImage or (FSurface = nil) then
      Exit;
    { Its size first: the current image goes in the middle. }
    FStrip.SetViewSize(FSurface.ClientWidth, FSurface.ClientHeight, Screen.PixelsPerInch / 96);
    SyncStrip(True);
    FStrip.Show(AByEdge, not AByEdge);
  end
  else
    FStrip.Hide;
  UpdateStrip;
end;

procedure TMView.RememberPreviewStrip;
begin
  if FConfig.PreviewStrip = PreviewStripPinned then
    Exit;
  FConfig.PreviewStrip := PreviewStripPinned;
  FConfig.SavePreviewStrip;
end;

{ The strip's list follows the folder and the image shown: the list is
  made again only when the folder or its count changed. }
procedure TMView.SyncStrip(AForce: Boolean);
var
  Key: string;
  Files: TStringArray;
begin
  if (FStrip = nil) or not (AForce or FStrip.Visible) then
    Exit;
  Key := FNavigator.CurrentDirectory + '|' + IntToStr(FNavigator.ImageCount) + '|'
    + IntToStr(Ord(FNavigator.SortMode));
  if AForce or (Key <> FStripKey) then
  begin
    if Key <> FStripKey then
      FStripThumbs.Forget;
    FStripKey := Key;
    Files := FNavigator.CurrentFiles;
    FStrip.SetItems(Files, FNavigator.CurrentIndex);
  end
  else
    FStrip.SetCurrent(FNavigator.CurrentIndex);
end;

{ The scan bar's picture to the renderer; ARequest: its thumbnails
  asked for (the image under the mouse changed). }
procedure TMView.UpdateStrip(ARequest: Boolean);
var
  Bmp: TBGRABitmap;
begin
  if (FStrip = nil) or (FSurface = nil) then
    Exit;
  FStrip.SetViewSize(FSurface.ClientWidth, FSurface.ClientHeight, Screen.PixelsPerInch / 96);
  FStrip.OutlineColor := BGRA(FRenderer.OverlayRed, FRenderer.OverlayGreen, FRenderer.OverlayBlue, 255);
  { The info line's font for the name under the preview. }
  if FRenderer.InfoFontSize > 0 then
    FStrip.SetTextFont(FRenderer.InfoFontName, Round(FRenderer.InfoFontSize * Screen.PixelsPerInch / 72))
  else
    FStrip.SetTextFont(FRenderer.InfoFontName, 13);
  Bmp := FStrip.Bitmap;
  if Bmp = nil then
    FRenderer.SetStrip(nil, 0, 0, 0)
  else
  begin
    FRenderer.SetStrip(Bmp, FStrip.Left, FStrip.Top, FStrip.Version);
    if ARequest then
      FStripThumbs.Request(FStrip.WantedFiles, FStrip.ThumbSize);
  end;
  Refresh;
end;

{ 1.4 (user: on Linux the strip's thumbnails came only once the mouse
  was over it): while the strip is hidden, a folder's thumbnails are
  asked for once the user has rested on it StripPreloadDelayMs, so the
  strip has them when it opens. The thumbnail thread gives way to the
  image on screen (I/O gate) and a newer list replaces this one. }
procedure TMView.PreloadStrip;
const
  StripPreloadDelayMs = 1500;
var
  Key: string;
begin
  if (FStrip = nil) or FStrip.Visible or (FSurface = nil) then
    Exit;
  if (not FNavigator.HasCurrentImage) or FSkim or FSlideShow then
    Exit;
  if NowMs - FCommandMs < StripPreloadDelayMs then
    Exit;
  Key := FNavigator.CurrentDirectory + '|' + IntToStr(FNavigator.ImageCount) + '|'
    + IntToStr(Ord(FNavigator.SortMode));
  if Key = FStripPreloadKey then
    Exit;
  FStripPreloadKey := Key;
  FStrip.SetViewSize(FSurface.ClientWidth, FSurface.ClientHeight, Screen.PixelsPerInch / 96);
  SyncStrip(True);
  FStripThumbs.Request(FStrip.WantedFiles, FStrip.ThumbSize);
end;

procedure TMView.HandleStripThumb(const AFileName: string; ABitmap: TBGRABitmap);
begin
  if FStrip = nil then
  begin
    ABitmap.Free;
    Exit;
  end;
  FStrip.SetThumb(AFileName, ABitmap);
  if FStrip.Visible then
    UpdateStrip(False);
end;

{ The mouse over the strip: hover, a click opens the image, the wheel
  scrolls. Moves elsewhere still count (closing it 1 s after leaving). }
function TMView.HandleStripMouse(AKind: TOverlayMouseKind; AButton: TOverlayButton;
  AX, AY, AWheel: Integer): Boolean;
var
  Idx: Integer;
  F: string;
begin
  Result := False;
  if (FStrip = nil) or not FStrip.Visible then
    Exit;
  case AKind of
    omMove:
      begin
        if FStrip.NoteMouse(AX, AY, NowMs) then
          UpdateStrip;
        Result := FStrip.Contains(AX, AY);
      end;
    omLeave:
      begin
        FStrip.MouseGone(NowMs);
        UpdateStrip;
      end;
    omWheel:
      if FStrip.Contains(AX, AY) then
      begin
        Result := True;
        if FStrip.Scroll(Sign(AWheel)) then
          UpdateStrip;
      end;
    omDown:
      if FStrip.Contains(AX, AY) then
      begin
        Result := True;
        if AButton = obLeft then
          FStripPress := FStrip.HitTest(AX, AY)
        else
          FStripPress := -1;
      end;
    omUp:
      if FStrip.Contains(AX, AY) or (FStripPress >= 0) then
      begin
        Result := FStrip.Contains(AX, AY);
        Idx := FStrip.HitTest(AX, AY);
        if (AButton = obLeft) and (Idx >= 0) and (Idx = FStripPress) then
        begin
          F := FStrip.FileAt(Idx);
          FCommandMs := NowMs;
          if (F <> '') and FNavigator.SelectFile(F) then
            ShowCurrent;
        end;
        FStripPress := -1;
      end;
  end;
end;

procedure TMView.CycleSortList(ADir: Integer);
var
  Folders: TSortFolders;
begin
  Folders := FConfig.SortFolders;
  Folders.CycleList(ADir);
  if Assigned(FPanel) then
    FPanel.ScrollToTop;
  SortFoldersChanged;
  { The panel's title says which list; a new one says so in the middle. }
  if Folders.Count = 0 then
    DirectoryHint('New folder list: add folders with "+"');
end;

procedure TMView.ApplySortUse;
begin
  if FConfig.SortFolders.ApplyUse then
    SortFoldersChanged;
end;

function TMView.SortListDynamic: Boolean;
begin
  Result := FConfig.SortFolders.Dynamic;
end;

procedure TMView.SetSortListDynamic(AOn: Boolean);
var
  Folders: TSortFolders;
begin
  Folders := FConfig.SortFolders;
  if Folders.Rapid then
  begin
    ShowStatus('Rapid sorting has a fixed order (no dynamic sorting)', 3000);
    Exit;
  end;
  Folders.SetDynamic(AOn);
  SortFoldersChanged;
  if AOn then
    SortNote('dynamic sorting on: a folder used goes up one place (pinned ones stay on top)',
      'dynamic sorting on', 5000)
  else
    SortNote('dynamic sorting off: the list keeps its order', 'dynamic sorting off', 4000);
end;

procedure TMView.StatusNote(const AText: string; ADurationMs: Double);
begin
  ShowStatus(AText, ADurationMs);
  Refresh;
end;

function TMView.PreviewStripVisible: Boolean;
begin
  Result := Assigned(FStrip) and FStrip.Visible;
end;

function TMView.PreviewStripPinned: Boolean;
begin
  Result := Assigned(FStrip) and FStrip.Visible and FStrip.Pinned;
end;

function TMView.RapidSelection: Boolean;
begin
  Result := FConfig.SortFolders.Rapid;
end;

procedure TMView.SetRapidSelection(AOn: Boolean);
var
  Folders: TSortFolders;
  I, Made: Integer;
  Paths: array[0..9] of string;
  FirstMade: string;
begin
  FirstMade := '';
  Folders := FConfig.SortFolders;
  if AOn = Folders.Rapid then
    Exit;
  if AOn then
  begin
    { [Sort] RapidFolder1 .. RapidFolder0 (1.1, user), else Selection<n>
      in DefaultImageFolder. }
    for I := 0 to High(Paths) do
      Paths[I] := FConfig.RapidFolder(I);
    Folders.SetRapid(True, Paths);
    { The folders are made where they are missing (a rare, user-made
      action: the disk is asked here). }
    Made := 0;
    for I := 0 to Folders.Count - 1 do
      if (Folders.Slot(I).Folder <> '') and not DirectoryExists(Folders.Slot(I).Folder) then
        if ForceDirectories(Folders.Slot(I).Folder) then
        begin
          if Made = 0 then
            FirstMade := Folders.Slot(I).Folder;
          Inc(Made);
        end;
    if Assigned(FPanel) then
    begin
      FRapidPrevPinned := FPanel.Pinned;
      FPanel.ShowSlots;
      FPanel.ScrollToTop;
      FPanel.Pinned := True;
    end;
    SortFoldersChanged;
    ShowSortPanel(True);
    DirectoryHint('Rapid sorting: keys 1 .. 0 move the image');
    if Made > 0 then
      if Made = 1 then
        ShowStatus('Rapid sorting folder made: ' + FirstMade, 4000)
      else
        ShowStatus(Format('%d rapid sorting folders made', [Made]), 4000);
  end
  else
  begin
    Folders.SetRapid(False, []);
    if Assigned(FPanel) then
    begin
      FPanel.Pinned := FRapidPrevPinned;
      FPanel.ScrollToTop;
    end;
    SortFoldersChanged;
    DirectoryHint('Rapid sorting off');
  end;
end;

{ A digit key: 1 .. 9 = the first nine slots, 0 = the tenth; the image
  is moved (Undo takes it back). }
procedure TMView.RapidKey(ADigit: Integer);
var
  Slot: Integer;
begin
  if (ADigit < 0) or (ADigit > 9) then
    Exit;
  if not RapidSelection then
  begin
    DirectoryHint('Keys 1 .. 0: switch on Rapid sorting (right-click menu)');
    Exit;
  end;
  Slot := (ADigit + 9) mod 10;
  if Assigned(FPanel) and not FPanel.Visible then
    ShowSortPanel(True);
  SortCurrent(Slot, True);
end;

procedure TMView.SortFoldersChanged(ARevealSlot: Integer);
begin
  FConfig.SaveSort;
  RequestIcons(True);
  if Assigned(FPanel) then
  begin
    FPanel.Changed;
    FPanel.RevealSlot(ARevealSlot);
    UpdatePanel;
  end;
  if Assigned(FOnSortListsChanged) then
    FOnSortListsChanged(Self);
end;

function TMView.SlotRecordPreview(const ASlot: TSortSlot; AMaxSize: Integer): TBGRABitmap;
const
  IconPreviewMin = 128;
var
  Path: string;
begin
  Result := nil;
  if (FIcons = nil) or not FIcons.Loaded then
    Exit;
  Path := SlotIconFileOf(ASlot);
  if (Path = '') or not FIcons.Has(Path) then
    Exit;
  Result := FIcons.Bitmap(Path, Min(Max(FIcons.NativeSize(Path), IconPreviewMin), AMaxSize));
end;

procedure TMView.ListSlotAction(AList, ASlot: Integer; AAction: TListSlotAction);
var
  Folders: TSortFolders;
begin
  Folders := FConfig.SortFolders;
  if Folders.Rapid then
  begin
    ShowStatus('Rapid sorting is on: switch it off to use the folder lists', 4000);
    Exit;
  end;
  if AList <> Folders.ListIndex then
  begin
    if not Folders.ShowList(AList) then
      Exit;
    if Assigned(FPanel) then
      FPanel.ScrollToTop;
    SortFoldersChanged;
  end;
  if (ASlot < 0) or (ASlot >= Folders.Count) then
    Exit;
  case AAction of
    lsaCopy, lsaMove:
      begin
        FFMShowSlot := -1;
        SortCurrent(ASlot, AAction = lsaMove);
      end;
    lsaOpen:
      begin
        OpenSortFolder(ASlot);
        FFMShowSlot := ASlot;     { shown in the file manager afterwards }
      end;
    lsaMenu:
      if Assigned(FOnSortMenu) then
        FOnSortMenu(ASlot, Mouse.CursorPos);
  end;
end;

procedure TMView.ShowSortList(AList: Integer);
begin
  if FConfig.SortFolders.Rapid then
  begin
    ShowStatus('Rapid sorting is on: switch it off to show another list', 4000);
    Exit;
  end;
  if not FConfig.SortFolders.ShowList(AList) then
    Exit;
  if Assigned(FPanel) then
    FPanel.ScrollToTop;
  SortFoldersChanged;
  ShowSortPanel(True);
end;

{ Lists that follow a folder (Dec 15 2026, user): the image's folder is
  in a list's root (the longest one wins): that list is shown - once per
  change of the root matched, so a list chosen by hand meanwhile stays. }
procedure TMView.FollowSortList;
var
  Folders: TSortFolders;
  L: Integer;
  Root: string;
begin
  Folders := FConfig.SortFolders;
  if Folders.Rapid or FShowingPaste or not FNavigator.HasCurrentImage then
    Exit;
  L := Folders.ListForFolder(FolderOnDisk);
  if L >= 0 then
    Root := Folders.ListRoot(L)
  else
    Root := '';
  if FFollowChecked and SameText(Root, FFollowRoot) then
    Exit;
  FFollowChecked := True;
  FFollowRoot := Root;
  if (L < 0) or (L = Folders.ListIndex) then
    Exit;
  if Folders.ShowList(L) then
  begin
    if Assigned(FPanel) then
      FPanel.ScrollToTop;
    SortFoldersChanged;
    ShowStatus('folder list "' + Folders.ListTitle(L) + '"  (it follows ' + Root + ')', 4000);
  end;
end;

function TMView.SortPanelHit(AX, AY: Integer): TPanelHit;
begin
  if FPanel = nil then
  begin
    Result.Part := ppNone;
    Result.Slot := -1;
    Exit;
  end;
  SyncPanelLayout;
  Result := FPanel.HitTest(AX, AY);
end;

{ ---- Tutor mode (Dec 4 2026, user) -----------------------------------

  A double tap on Alt (Dec 7 2026; was: Alt held, which also came with
  switching windows): a popup beside the mouse says what the mouse does
  there, and a white line at the bottom (instead of the info line) says
  "TUTOR MODE" and how to change the assignments. Alt again, another
  key or the focus gone: off. The mouse works as usual meanwhile.
  [Mouse] TutorMode=0: never. The taps are counted in TMainForm. }

const
  TutorLead = 'TUTOR MODE';

procedure TMView.TutorKey(ADown: Boolean);
var
  P: TPoint;
begin
  if ADown then
  begin
    if FTutorOn or not FConfig.TutorMode or (FSurface = nil) then
      Exit;
    FTutorOn := True;
    FTutorText := #0;              { drawn anew }
    FTutorBarWidth := -1;
    FRenderer.TutorOn := True;
    P := FSurface.ScreenToClient(Mouse.CursorPos);
    TutorUpdate(P.X, P.Y);
  end
  else
  begin
    if not FTutorOn then
      Exit;
    FTutorOn := False;
    FRenderer.TutorOn := False;
    FRenderer.SetTutorPopup(nil, 0, 0, 0);
    FRenderer.SetTutorBar(nil, 0, 0, 0);
    FreeAndNil(FTutorPopup);
    FreeAndNil(FTutorBar);
    FTutorText := '';
    UpdateInfo;
    Refresh;
  end;
end;

{ The popup beside the mouse (below right; left / above where there is
  no room), clear of the bottom line. }
procedure TMView.TutorPlace;
var
  W, H, Gap, Bottom, X, Y: Integer;
begin
  if (FTutorPopup = nil) or (FSurface = nil) then
    Exit;
  W := FSurface.ClientWidth;
  H := FSurface.ClientHeight;
  Gap := Round(20 * Max(1.0, FPanelScale));
  Bottom := H;
  if FTutorBar <> nil then
    Dec(Bottom, FTutorBar.Height);
  X := FTutorX + Gap;
  if X + FTutorPopup.Width > W then
    X := FTutorX - Gap - FTutorPopup.Width;
  Y := FTutorY + Gap;
  if Y + FTutorPopup.Height > Bottom then
    Y := FTutorY - Gap div 2 - FTutorPopup.Height;
  X := Max(0, Min(X, W - FTutorPopup.Width));
  Y := Max(0, Min(Y, Bottom - FTutorPopup.Height));
  FRenderer.SetTutorPopup(FTutorPopup, X, Y, FTutorVersion);
end;

procedure TMView.TutorUpdate(AX, AY: Integer);
var
  Info: TTutorInfo;
  Text, Ini: string;
  W: Integer;
begin
  if not FTutorOn or (FSurface = nil) then
    Exit;
  FTutorX := AX;
  FTutorY := AY;
  { The bottom line: anew when the width changes. }
  W := Max(1, FSurface.ClientWidth - FRenderer.BadgeRoom);
  { Not over the open sort panel: its bottom line (undo) stays seen. }
  if Assigned(FPanel) and FPanel.Visible and (FPanel.PanelLeft > 0) then
    W := Max(1, Min(W, FPanel.PanelLeft));
  if W <> FTutorBarWidth then
  begin
    FTutorBarWidth := W;
    FreeAndNil(FTutorBar);
    Ini := ExtractFileName(EditionIniFileName);
    FTutorBar := MakeTutorBar(W, FPanelScale, TutorLead,
      'Point at something.   Alt: off.   Change what the mouse and the keys do in the picture: '
      + 'Esc (settings screen), tab "Mouse & keys".   Panels and buttons work as shown.   '
      + 'Off: [Mouse] TutorMode=0 in ' + Ini);
    Inc(FTutorVersion);
    FRenderer.SetTutorBar(FTutorBar, 0, FSurface.ClientHeight - FTutorBar.Height, FTutorVersion);
    FTutorText := #0;
  end;
  Info := TutorInfoAt(AX, AY);
  Text := TutorInfoText(Info);
  if Text <> FTutorText then
  begin
    FTutorText := Text;
    FreeAndNil(FTutorPopup);
    FTutorPopup := MakeTutorPopup(Info, FPanelScale,
      Max(Round(320 * Max(1.0, FPanelScale)), FSurface.ClientWidth * 3 div 4));
    Inc(FTutorVersion);
  end;
  if FTutorPopup = nil then
    FRenderer.SetTutorPopup(nil, 0, 0, 0)
  else
    TutorPlace;
  Refresh;
end;

function TMView.TutorInfoAt(AX, AY: Integer): TTutorInfo;
var
  Ph: TPanelHit;
  Fh: TFilterHit;
  Section: TPanelSection;
  LocalRow, I: Integer;
  Text, Name: string;
  OverPanel: Boolean;
begin
  TutorClear(Result);
  OverPanel := Assigned(FPanel) and FPanel.Visible and FPanel.Contains(AX, AY);

  { The corner button (following the file manager). }
  if FRenderer.BadgeHit(AX, AY) and not OverPanel then
  begin
    Result.Title := 'Corner button: following ' + FMName;
    TutorAdd(Result, 'Left click', 'following: off / its folder / its folder and cursor');
    TutorAdd(Result, 'Right double-click', 'side by side again (both windows back to the halves)');
    TutorAdd(Result, 'Right click', 'the menu');
    Exit;
  end;

  { The preview strip (top). }
  if Assigned(FStrip) and FStrip.Visible and FStrip.Contains(AX, AY) then
  begin
    Result.Title := 'Preview strip: this folder''s images';
    TutorAdd(Result, 'Left click', 'show this image');
    TutorAdd(Result, 'Wheel', 'scroll the strip');
    TutorNote(Result, 'Opens when the mouse rests at the top edge.');
    Exit;
  end;

  { The filter panel (left). }
  if Assigned(FFilterPanel) and FFilterPanel.Visible and FFilterPanel.Contains(AX, AY) then
  begin
    Fh := FFilterPanel.HitTest(AX, AY);
    case Fh.Part of
      fpRow:
        begin
          Result.Title := 'Filter: ' + FilterName(Fh.Kind);
          if IsToggleFilter(Fh.Kind) then
            TutorAdd(Result, 'Left click', 'on / off')
          else
          begin
            TutorAdd(Result, 'Left drag', 'along the bar: more / less');
            TutorAdd(Result, 'Wheel', 'a step (up = more)');
            TutorAdd(Result, 'Left double-click', 'back to neutral');
          end;
        end;
      fpAuto:
        begin
          Result.Title := 'Auto levels';
          TutorAdd(Result, 'Left click', 'once, for this image');
          TutorAdd(Result, 'Left double-click', 'for every image: on / off');
        end;
      fpReset:
        begin
          Result.Title := 'Reset all';
          TutorAdd(Result, 'Left click', 'every filter back to neutral');
        end;
      fpLock:
        begin
          Result.Title := 'Lock';
          TutorAdd(Result, 'Left click', 'keep the filters for the next images: on / off');
        end;
      fpPin:
        begin
          Result.Title := 'Pin';
          TutorAdd(Result, 'Left click', 'the panel stays open / closes when the mouse leaves');
        end;
      fpExtra:
        if PanelSectionAt(Fh.Extra, Section, LocalRow) then
        begin
          Text := '';
          try
            Text := Section.Hint(LocalRow);
            case Section.RowKind(LocalRow) of
              srkSlider:
                begin
                  TutorAdd(Result, 'Left drag', 'along the bar');
                  TutorAdd(Result, 'Wheel', 'a step');
                  TutorAdd(Result, 'Left double-click', 'back to its start value');
                end;
              srkToggle:
                TutorAdd(Result, 'Left click', 'on / off');
            else
              TutorAdd(Result, 'Click', 'do it');
            end;
          except
          end;
          if Text = '' then
            Text := 'Panel row';
          Result.Title := Text;
        end;
    end;
    if Result.Title = '' then
    begin
      Result.Title := 'Filter panel';
      TutorNote(Result, 'Only the picture on screen changes, never the file.');
    end;
    TutorNote(Result, 'Opens when the mouse rests at the left edge.');
    Exit;
  end;

  { The magnifier. }
  if FRenderer.Lens.Active and not OverPanel then
  begin
    Result.Title := 'Magnifier';
    if FRenderer.Lens.Locked then
      TutorAdd(Result, 'Wheel click', 'follow the mouse again')
    else
    begin
      TutorAdd(Result, 'Left drag', 'sideways: magnification,  up / down: size');
      TutorAdd(Result, 'Wheel', 'sharpening (three steps)');
      TutorAdd(Result, 'Wheel click', 'leave it here (locked)');
    end;
    TutorAdd(Result, 'Right click', 'the menu (Magnifier: off)');
    Exit;
  end;

  { The edition's layers (measuring, scale bar, labels). }
  if not OverPanel then
    for I := 0 to OverlayLayerCount - 1 do
    begin
      try
        Text := OverlayLayer(I).TutorText(FRenderer, AX, AY);
      except
        Text := '';
      end;
      if Text <> '' then
      begin
        Result := TutorInfoFromText(Text);
        Exit;
      end;
    end;

  { The sort panel (right). }
  if OverPanel then
  begin
    Ph := FPanel.HitTest(AX, AY);
    case Ph.Part of
      ppSlot:
        begin
          Name := '';
          if (Ph.Slot >= 0) and (Ph.Slot < FConfig.SortFolders.Count) then
            Name := FConfig.SortFolders.Slot(Ph.Slot).Name;
          Result.Title := 'Sort button ' + Name;
          TutorAdd(Result, 'Left double-click', 'copy the image into its folder');
          TutorAdd(Result, 'Right double-click', 'move the image there');
          TutorAdd(Result, 'Wheel click', 'go to its folder');
          TutorAdd(Result, 'Swipe sideways', 'go to its folder');
          TutorAdd(Result, 'Wheel', 'scroll the list');
        end;
      ppSlotMenu:
        begin
          Result.Title := 'This button''s menu';
          TutorAdd(Result, 'Click', 'its folder, name, place in the list ...');
        end;
      ppAdd:
        begin
          Result.Title := 'Add a sort button';
          TutorAdd(Result, 'Click', 'choose a folder for a new button');
        end;
      ppPin:
        begin
          Result.Title := 'Pin';
          TutorAdd(Result, 'Click', 'the panel stays open / closes after each action');
        end;
      ppFooter:
        begin
          Result.Title := 'Bottom line';
          TutorAdd(Result, 'Click', 'undo the last copy / move / delete');
        end;
      ppContainer:
        begin
          Name := '';
          if (Ph.Slot >= 0) and (Ph.Slot < FPanel.ContainerCount) then
            Name := FPanel.Container(Ph.Slot).Name;
          Result.Title := 'Container ' + Name;
          TutorAdd(Result, 'Double-click', 'open it (left or right)');
          TutorAdd(Result, 'Wheel click', 'open it');
          TutorAdd(Result, 'Swipe sideways', 'open it');
        end;
      ppBack:
        begin
          Result.Title := 'Back';
          TutorAdd(Result, 'Left click', 'back to the folder (or to the stack''s file)');
        end;
      ppEntry:
        begin
          Result.Title := 'Image in the container';
          if (FFramesOf = '') and (Ph.Slot >= 0) and (Ph.Slot < FPanel.EntryCount)
            and (FPanel.Entry(Ph.Slot).Frames > 1) then
          begin
            Result.Title := 'Stack ' + FPanel.Entry(Ph.Slot).Name;
            TutorAdd(Result, 'Left click', 'show its projection');
            TutorAdd(Result, 'Left double-click', 'list its frames');
            TutorAdd(Result, 'Right double-click', 'play it / stop');
          end
          else if FFramesOf <> '' then
          begin
            Result.Title := 'Frame of the stack';
            TutorAdd(Result, 'Left click', 'show this frame');
            TutorAdd(Result, 'Right double-click', 'play the stack / stop');
          end
          else
            TutorAdd(Result, 'Left click', 'show it');
          TutorAdd(Result, 'Wheel', 'scroll the list');
        end;
      ppListPrev, ppListNext:
        begin
          Result.Title := 'Folder lists';
          TutorAdd(Result, 'Click', 'the previous / next list of sort buttons');
        end;
      ppTitle:
        begin
          Result.Title := 'List title';
          TutorAdd(Result, 'Left click', 'all lists beside the panel: click one to switch to it');
          TutorAdd(Result, 'Left double-click', 'dynamic sorting on / off (used folders go up)');
          TutorAdd(Result, 'Right double-click', 'all lists at a glance (right drag down there: close)');
          TutorAdd(Result, 'Right click', 'name the list, follow a folder, new list');
        end;
    else
      begin
        Result.Title := 'Sort panel';
        TutorAdd(Result, 'Wheel', 'scroll the list');
      end;
    end;
    TutorNote(Result, 'Opens when the mouse rests at the right edge.');
    Exit;
  end;

  TutorImageInfo(Result, AX, AY);
end;

{ The picture itself: what the mouse profile binds in this zone. }
procedure TMView.TutorImageInfo(var AInfo: TTutorInfo; AX, AY: Integer);
var
  Zone: TMouseZone;
  Ev: TMouseEvent;
  Acts: TActionList;
  Keys: TWordArray;
  KeyText: string;
  I, Edge: Integer;
begin
  Zone := ZoneAt(AX, AY, Max(1, FSurface.ClientWidth), Max(1, FSurface.ClientHeight),
    mzTopLeft, False);
  if FConfig.ZonesEnabled then
  begin
    AInfo.Title := 'Picture - ' + MouseZoneCaption(Zone) + ' zone';
    if FMouseProfile.ZoneTitle(Zone) <> '' then
      AInfo.Title := AInfo.Title + ': ' + FMouseProfile.ZoneTitle(Zone);
  end
  else
    AInfo.Title := 'Picture (zones off)';
  for Ev := Low(TMouseEvent) to High(TMouseEvent) do
  begin
    { The wheel belongs to a zoom / rotate mode while it is on. }
    if (Ev in [meWheelUp, meWheelDown]) and (FRenderer.InputMode <> imBrowse) then
      Continue;
    if FConfig.ZonesEnabled then
      Acts := FMouseProfile.ActionsFor(Zone, Ev)
    else
      Acts := FMouseProfile.AnywhereActionsFor(Ev);
    if Length(Acts) > 0 then
      TutorAdd(AInfo, MouseEventCaption(Ev), ActionListCaption(Acts));
  end;
  case FRenderer.InputMode of
    imZoom:
      TutorAdd(AInfo, 'Wheel', 'zoom (zoom mode is on; Esc ends it)');
    imRotate:
      TutorAdd(AInfo, 'Wheel', 'turn (rotate mode is on; Esc ends it)');
  end;
  if FRenderer.EditMode then
    TutorAdd(AInfo, 'Left drag', 'select an area (edit mode)')
  else if FStlActive then
  begin
    TutorAdd(AInfo, 'Left drag', 'turn and tilt the model');
    TutorAdd(AInfo, 'Ctrl + left drag', 'move the model (pan)');
  end
  else
    TutorAdd(AInfo, 'Left drag', 'move the picture');
  TutorAdd(AInfo, 'Right drag', 'a gesture: left / right / up / down');
  { Keys: the same everywhere. }
  Keys := FMouseProfile.BoundKeys;
  for I := 0 to Min(High(Keys), 5) do
    TutorAdd(AInfo, 'Key ' + KeyCodeName(Keys[I]),
      ActionListCaption(FMouseProfile.KeyActionsFor(Keys[I])));
  if Length(Keys) > 6 then
  begin
    KeyText := Format('%d more keys: see "Mouse & keys"', [Length(Keys) - 6]);
    TutorNote(AInfo, KeyText);
  end;
  TutorAdd(AInfo, 'Arrow keys', 'next / previous image (down / up), folder (right / left)');
  { The edges. }
  Edge := Round(24 * Max(1.0, FPanelScale));
  if AX >= FSurface.ClientWidth - Edge then
    TutorNote(AInfo, 'Rest the mouse at this edge: the sort panel opens.')
  else if AX < Edge then
    TutorNote(AInfo, 'Rest the mouse at this edge: the filter panel opens.')
  else if AY < Edge then
    TutorNote(AInfo, 'Rest the mouse at this edge: the preview strip opens.');
end;

procedure TMView.SortPanelMouseGone;
begin
  if Assigned(FFilterPanel) then
  begin
    FFilterPanel.MouseGone(NowMs);
    if FFilterPanel.Visible then
      UpdateFilterPanel;
  end;
  if FPanel = nil then
    Exit;
  FPanel.MouseGone(NowMs);
  if FPanel.Visible then
    UpdatePanel;
  if FConfig.SortFolders.HasUse then
    ApplySortUse;
end;

{ ---- Looking closer (Phase H): the display filters ------------------- }

procedure TMView.SetFilters(const AFilters: TFilterSettings);
var
  WasNeutral: Boolean;
begin
  WasNeutral := ColourNeutral(FFilters);
  FFilters := AFilters;
  FRenderer.SetFilters(FFilters);
  if Assigned(FFilterPanel) then
  begin
    FFilterPanel.SetFilters(FFilters);
    UpdateFilterPanel;
  end;
  if WasNeutral and not ColourNeutral(FFilters) and not FRenderer.FiltersAvailable
    and not FNoShaderNoteShown then
  begin
    FNoShaderNoteShown := True;
    ShowStatus(EditionText('filters: not available with this graphics driver (UseGPU=0 in VersariteViewer.ini shows them)'), 6000);
  end;
  UpdateInfo;
  UpdateDiagnostics;
  Refresh;
end;

procedure TMView.SetFiltersLocked(AValue: Boolean; const ASource: string);
begin
  FFiltersLocked := AValue;
  if Assigned(FFilterPanel) then
  begin
    FFilterPanel.Locked := AValue;
    UpdateFilterPanel;
  end;
  if AValue then
    ShowStatus('filters locked: they stay for the next images', 3000)
  else
    ShowStatus('filters unlocked: the next image starts unfiltered', 3000);
  UpdateInfo;
  Refresh;
end;

procedure TMView.ShowFilterPanel(AShow: Boolean);
begin
  if FFilterPanel = nil then
    Exit;
  SyncPanelLayout;
  if AShow then
    FFilterPanel.Show(True)
  else
    FFilterPanel.Hide;
  UpdateFilterPanel;
end;

function TMView.FilterPanelVisible: Boolean;
begin
  Result := Assigned(FFilterPanel) and FFilterPanel.Visible;
end;

{ Hands the filter panel's picture (or none) to the renderer. }
procedure TMView.UpdateFilterPanel;
var
  Bmp: TBGRABitmap;
begin
  if FFilterPanel = nil then
    Exit;
  Bmp := FFilterPanel.Bitmap;
  if Bmp = nil then
    FRenderer.SetFilterPanel(nil, 0, 0, 0)
  else
    FRenderer.SetFilterPanel(Bmp, FFilterPanel.Left, FFilterPanel.Top, FFilterPanel.Version);
  Refresh;
end;

{ A new file on screen: the filters go back to neutral, unless they are
  locked or a crop keeps them. The quick view, screen copy and full
  image of one file count as one. }
procedure TMView.FiltersForNewImage(const AImage: IDecodedImage);
var
  Name: string;
begin
  if AImage = nil then
    Exit;
  Name := AImage.Key.FileName;
  if SameText(Name, FFilterFile) then
    Exit;
  FFilterFile := Name;
  { Leaving a filtered copy: the locked filters come back. }
  if FRestorePending and not FKeepFilters then
  begin
    FRestorePending := False;
    if FFiltersLocked then
    begin
      FFilters := FRestoreFilters;
      FRenderer.SetFilters(FFilters);
      if Assigned(FFilterPanel) then
      begin
        FFilterPanel.SetFilters(FFilters);
        UpdateFilterPanel;
      end;
      Exit;
    end;
  end;
  if FKeepFilters or FFiltersLocked or FiltersNeutral(FFilters) then
    Exit;
  FFilters := NeutralFilters;
  FRenderer.SetFilters(FFilters);
  if Assigned(FFilterPanel) then
  begin
    FFilterPanel.SetFilters(FFilters);
    UpdateFilterPanel;
  end;
end;

function TMView.ShownSizeText: string;
var
  W, H: Integer;
begin
  Result := '';
  if Assigned(FCurrentImage) and not FCurrentImage.IsError and FRenderer.ShownSize(W, H) then
    Result := Format('%d x %d', [W, H]);
end;

function TMView.CanResizeToShown: Boolean;
var
  W, H: Integer;
  Img: IDecodedImage;
begin
  Img := FCurrentImage;
  Result := Assigned(Img) and not Img.IsError and FRenderer.ShownSize(W, H)
    and ((W <> ImageWidth(Img)) or (H <> ImageHeight(Img)));
end;

{ A copy at the size on screen (whole image, not just the visible part;
  not turned, the filters stay on the display as for a crop). }
procedure TMView.ResizeToShown;
var
  Img, Resized: IDecodedImage;
  Src, Bmp: TBGRABitmap;
  W, H, ParentW, ParentH: Integer;
  Angle: Double;
  Key: TImageKey;
  Reason, SourceName, Note: string;
  Mode: TResampleMode;
  OldCursor: TCursor;
begin
  if not CanResizeToShown then
  begin
    ShowStatus('resize: the image is shown at its own size already', 3000);
    Exit;
  end;
  FRenderer.ShownSize(W, H);
  Img := BestPixels;
  if Img = nil then
  begin
    ShowStatus('resize: the image is not in memory (yet)', 4000);
    Exit;
  end;
  if not DecodeFits(W, H, 0, Reason) then
  begin
    ShowStatus('resize: ' + Reason, 6000);
    Exit;
  end;
  Src := Img.Bitmap;
  { Smooth both ways: no aliasing when smaller, no blocks when larger. }
  Mode := rmFineResample;
  OldCursor := Screen.Cursor;
  Screen.Cursor := crHourGlass;
  try
    if (W = Src.Width) and (H = Src.Height) then
      Bmp := Src.Duplicate as TBGRABitmap
    else
      Bmp := Src.Resample(W, H, Mode) as TBGRABitmap;
  finally
    Screen.Cursor := OldCursor;
  end;

  if FShowingPaste then
    SourceName := FScratchPrefix
  else
    SourceName := ItemBaseName(FCurrentImage.Key.FileName);
  Key.FileName := SourceName + Format('_%dx%d', [W, H]);
  Key.FileSize := 0;
  Key.FileTime := Now;
  Resized := TDecodedImage.Create(Key, qlFull, Bmp, nil, 0, 0, W, H);
  { Its scale: the parent's, by the size change (Day 26). }
  ParentW := Img.FullWidth;
  ParentH := Img.FullHeight;
  if (ParentW <= 0) or (ParentH <= 0) then
  begin
    ParentW := Src.Width;
    ParentH := Src.Height;
  end;
  NoteDerivedImage(Key.FileName, FCurrentImage.Key.FileName, 'resized', ParentW, ParentH,
    ParentW / W, ParentH / H, 0);
  Note := '';
  if (Img.Quality < qlFull) and ((W > Src.Width) or (H > Src.Height)) then
    Note := '  (from the quick view: the full image wasn''t loaded yet)';
  Angle := FRenderer.View.Angle;
  { The same image, another size: the filters stay (as for a crop). }
  PushImageUndo(Resized, Format('Resized to %d x %d: ', [W, H]) + SourceName + Note,
    SourceName + Format('_%dx%d', [W, H]), True);
  FKeepFilters := True;
  try
    ShowScratch(Resized, Format('Resized to %d x %d: ', [W, H]) + SourceName + Note,
      SourceName + Format('_%dx%d', [W, H]));
  finally
    FKeepFilters := False;
  end;
  if Angle <> 0 then
    FRenderer.RotateBy(Angle);
  UpdateInfo;
  Refresh;
end;

{ ---- The magnifier (Phase H, G6) --------------------------------------- }

const
  { Typed: Min / Max / EnsureRange then pick the Double versions. }
  LensMinMag: Double = 1.25;
  LensMaxMag: Double = 32.0;
  LensMinRadius: Double = 40;
  { Left drag: this many px sideways double / halve the magnification. }
  LensMagDragPx: Double = 150;

function TMView.MagnifierOn: Boolean;
begin
  Result := FRenderer.Lens.Active;
end;

function TMView.ViewCursor: TCursor;
begin
  if AimShown then
    Result := crNone        { the aiming loupe's cross is the pointer }
  else if MagnifierOn and not FRenderer.Lens.Locked then
    Result := crCross
  else
    Result := crDefault;
end;

procedure TMView.SetLens(const ALens: TLensState);
begin
  FRenderer.Lens := ALens;
  UpdateInfo;
  Refresh;
end;

{ The lens' magnification, size and sharpening into [Magnifier] (saved
  with the other settings on exit). }
procedure TMView.KeepLensSettings;
var
  L: TLensState;
begin
  L := FRenderer.Lens;
  if L.Mag <= 0 then
    Exit;     { never switched on: as read }
  FConfig.LensMagPercent := Round(L.Mag * 100);
  FConfig.LensSize := Round(2 * L.Radius);
  FConfig.LensSharpen := L.Sharpen;
end;

procedure TMView.SetMagnifier(AOn: Boolean);
var
  L: TLensState;
  P: TPoint;
begin
  L := FRenderer.Lens;
  if AOn = L.Active then
    Exit;
  FLensDragging := False;
  if AOn then
  begin
    if L.Mag <= 0 then
    begin
      { First time: as left last time ([Magnifier]). }
      L.Mag := EnsureRange(FConfig.LensMagPercent / 100, LensMinMag, LensMaxMag);
      L.Radius := Max(LensMinRadius, FConfig.LensSize / 2);
      { Not larger than the window. }
      if Assigned(FSurface) then
        L.Radius := Min(L.Radius, Max(LensMinRadius,
          Min(FSurface.ClientWidth, FSurface.ClientHeight) / 2));
      L.Sharpen := EnsureRange(FConfig.LensSharpen, 0, 2);
    end;
    L.Active := True;
    L.Locked := False;
    { Where the mouse is (or the middle). }
    if Assigned(FSurface) then
    begin
      P := FSurface.ScreenToClient(Mouse.CursorPos);
      if (P.X < 0) or (P.Y < 0) or (P.X >= FSurface.ClientWidth)
        or (P.Y >= FSurface.ClientHeight) then
        P := Point(FSurface.ClientWidth div 2, FSurface.ClientHeight div 2);
      L.X := P.X;
      L.Y := P.Y;
      FSurface.Cursor := crCross;
    end;
    { The real pixels: the full image now. }
    AllowFull;
    ShowStatus('magnifier: left drag <-> magnification, up / down size; wheel: sharpen; '
      + 'wheel click: lock; Esc: off', 6000);
  end
  else
  begin
    L.Active := False;
    if Assigned(FSurface) then
      FSurface.Cursor := crDefault;
    ShowStatus('', 0);
  end;
  SetLens(L);
  KeepLensSettings;
end;

{ The mouse while the lens is on: True = taken. Over the open sort panel
  the panel has it. Right button: the menu, as always. Locked: only the
  wheel click (unlock) and the wheel. }
function TMView.HandleLensMouse(AKind: TOverlayMouseKind; AButton: TOverlayButton;
  AX, AY, AWheel: Integer; AButtonDown: Boolean): Boolean;
var
  L: TLensState;
  MaxRadius: Double;
  P: TPoint;
begin
  Result := False;
  L := FRenderer.Lens;
  if not L.Active then
    Exit;
  { A drag goes on wherever the mouse goes, until the left button is
    released (or found up: the release got lost, e.g. Alt+Tab). Other
    presses meanwhile are taken and ignored. }
  if FLensDragging then
  begin
    case AKind of
      omDown:
        Result := True;
      omMove:
        if not AButtonDown then
          FLensDragging := False
        else
        begin
          Result := True;
          MaxRadius := 2000;
          if Assigned(FSurface) then
            MaxRadius := Max(LensMinRadius, Min(FSurface.ClientWidth, FSurface.ClientHeight) / 2);
          L.Mag := EnsureRange(FLensDragMag * Power(2, (AX - FLensDragX) / LensMagDragPx),
            LensMinMag, LensMaxMag);
          { Up = larger. }
          L.Radius := EnsureRange(FLensDragRadius - (AY - FLensDragY), LensMinRadius, MaxRadius);
          SetLens(L);
        end;
      omUp:
        if AButton <> obLeft then
          Result := True
        else
        begin
          Result := True;
          FLensDragging := False;
          { The mouse back to the lens' centre, so it doesn't jump. }
          if Assigned(FSurface) then
          begin
            P := FSurface.ClientToScreen(Point(Round(L.X), Round(L.Y)));
            Mouse.CursorPos := P;
          end;
          KeepLensSettings;
        end;
    end;
    Exit;
  end;

  { The open panels keep their own mouse (the lens stays where it was). }
  if (Assigned(FPanel) and FPanel.Contains(AX, AY))
    or (Assigned(FFilterPanel) and FFilterPanel.Contains(AX, AY)) then
    Exit;

  case AKind of
    omMove:
      if not L.Locked then
      begin
        L.X := AX;
        L.Y := AY;
        SetLens(L);
        { Not taken: the engine may still show zones etc. }
      end;

    omWheel:
      { The wheel: sharpening (user: "the lens is not a casual gimmick,
        its use is focused"). Not the tilt (AWheel 0: folder steps), and
        not in the zoom / rotate modes (theirs). A notch at a time (fine
        wheels send parts). }
      if (AWheel <> 0) and (FRenderer.InputMode = imBrowse) then
      begin
        Result := True;
        if (FLensWheel <> 0) and (Sign(FLensWheel) <> Sign(AWheel)) then
          FLensWheel := 0;
        Inc(FLensWheel, AWheel);
        if Abs(FLensWheel) >= 120 then
        begin
          if FLensWheel > 0 then
            L.Sharpen := (L.Sharpen + 1) mod 3
          else
            L.Sharpen := (L.Sharpen + 2) mod 3;
          FLensWheel := 0;
          SetLens(L);
          KeepLensSettings;
        end;
      end;

    omDown:
      case AButton of
        obMiddle:
          begin
            { Wheel click: lock where it is / follow the mouse again. }
            Result := True;
            L.Locked := not L.Locked;
            if not L.Locked then
            begin
              L.X := AX;
              L.Y := AY;
            end;
            SetLens(L);
            if Assigned(FSurface) then
              FSurface.Cursor := ViewCursor;
          end;
        obLeft:
          if not L.Locked then
          begin
            Result := True;
            FLensDragging := True;
            FLensDragX := AX;
            FLensDragY := AY;
            FLensDragMag := L.Mag;
            FLensDragRadius := L.Radius;
          end;
      end;
  end;
end;

{ Subfolders off only while MView really follows Total Commander: the
  setting is on and Total Commander runs (user, Day 23: with it set but
  Total Commander not in use, "the recursion does not work" with no way
  to see why). Asked now (a cheap window lookup), so a start from Total
  Commander, before the first poll, already counts. }
function TMView.UseRecursive: Boolean;
begin
  Result := FConfig.Recursive
    and not ((FFollowMode > 0) and FileManagerRunning);
end;

function TMView.FileManagerRunning: Boolean;
begin
  Result := (FileManager <> nil) and FileManager.IsRunning;
end;

procedure TMView.SetFollowMode(AMode: Integer);
var
  WasRecursive: Boolean;
  Note: string;
begin
  { No file manager chosen (DirManager=0, Day 40): nothing to follow. }
  if (AMode > 0) and (FileManager = nil) then
  begin
    ShowNote(EditionText(NoFileManagerNote), 6000);
    Exit;
  end;
  if (AMode < 0) or (AMode > 2) then
    AMode := 1;
  WasRecursive := UseRecursive;
  FFollowMode := AMode;
  if AMode > 0 then
    FFollowLastOn := AMode;
  FFollowing := FileManagerRunning;   { the label's colour at once }
  UpdateFollowBadge;
  { Subfolders on / off with it: the image's folder again, now. Also an
    empty folder (no image on screen): it stayed flat, and with following
    off the folder steps and "up" found nothing to go to (user, 1.3: an
    empty subfolder, TC interaction switched off, the swipes did nothing). }
  if (UseRecursive <> WasRecursive) and not FShowingPaste then
  begin
    if FNavigator.HasCurrentImage then
      OpenMedia(FNavigator.CurrentFileName, '', True)
    else
      ReopenEmptyFolder;
  end;
  FFollowPrimed := False;      { start from what it shows now }
  FFollowNoteShown := False;
  if FileManager <> nil then
    FileManager.Restart;       { asks afresh (e.g. whether it knows the cursor) }
  FConfig.FollowTotalCommander := AMode;
  FConfig.SaveSort;
  case AMode of
    0: Note := 'Follow ' + FMName + ': off';
    1: Note := 'Follow ' + FMName + ': its folder';
  else
    Note := 'Follow ' + FMName + ': its folder and the image under its cursor';
  end;
  if (AMode > 0) and not FileManagerRunning then
    Note := Note + '   (' + FMName + ' isn''t running)';
  ShowStatus(Note, 4000);
end;

{ Asks Total Commander what it shows (uTCFollow) and follows a change:
  another folder is opened (the scanner checks it); in mode 2 the image
  under its cursor is shown (from the lists when it is in the folder
  shown, else opened with its folder). }
{ 1.4 (user): one message from the file manager per call (only Double
  Commander sends any). }
{ 1.4 (user, Day 40), from the timer:
  - Double Commander chosen but no program configured ([FileManager]
    DoubleCommander= empty or not there): VV doesn't connect at all and
    shows a notice, like the one for a full drive (every 20 s while the
    sort panel or following would want it; at the start once).
  - A freshly started Double Commander: thumbnails per DCThumbnails, and
    VV's order again.
  - Following it: VV's order (name / date; Random has no match there)
    goes to its active panel when it changes; in follow mode 2 the image
    VV shows goes under its cursor once it has stayed CursorSyncMs (no skimming), not
    during the slide show or the dir preview. What is sent is noted as
    what Double Commander shows, so following doesn't take it for a move
    of its own. }
procedure TMView.SyncFileManager;
const
  SetupNoteEveryMs = 20000;
var
  FM: TFileManager;
  Cur: string;
  Mode: TSortMode;
  Sent, CursorDue, Urgent: Boolean;
begin
  FM := FileManager;
  if FM = nil then
    Exit;
  if not FM.IsConfigured then
  begin
    if (FFMSetupNoteMs = 0) or ((FFollowMode > 0) and (NowMs - FFMSetupNoteMs >= SetupNoteEveryMs)) then
    begin
      FFMSetupNoteMs := Max(1.0, NowMs);
      FlashNotice(EditionText(FMName + ' needs its path: VersariteViewer.ini, [FileManager] '
        + StringReplace(FMName, ' ', '', [rfReplaceAll]) + '='), 3);
      { Steady, 3 s (user, Day 40: flashing it was too short to read). }
      FNoticeSteady := True;
      FNoticeLastMs := 3000;
      ShowStatus(FMName + ': ' + FM.Info, 10000);
    end;
    Exit;
  end;

  { The image shown, and since when (every tick: skimming resets it). }
  if FNavigator.HasCurrentImage then
    Cur := FNavigator.CurrentFileName
  else
    Cur := '';
  if not SameText(Cur, FSyncSeenFile) then
  begin
    FSyncSeenFile := Cur;
    FSyncSeenMs := NowMs;
  end;

  { Double Commander is asked 4 times a second at most - except for the
    image that has just become due (Day 40, user: the cursor came up to
    a quarter second late on top of CursorSyncMs). }
  { The image after one VV moved / deleted (StartMove): at once, without
    the CursorSyncMs wait; gone when another image is shown. }
  if (FSyncPushFile <> '') and not SameText(Cur, FSyncPushFile) then
    FSyncPushFile := '';
  Urgent := (FSyncPushFile <> '') and (FFollowMode = 2) and (FConfig.CursorSyncMs > 0);
  CursorDue := Urgent or ((FFollowMode = 2) and (FConfig.CursorSyncMs > 0) and (Cur <> '')
    and (NowMs - FSyncSeenMs >= FConfig.CursorSyncMs) and not SameText(Cur, FSyncSentFile));
  if (NowMs - FSyncIOMs < 250) and not CursorDue then
    Exit;
  FSyncIOMs := NowMs;

  if FM.TakeFreshStart then
  begin
    FSortSentMode := -1;
    if FConfig.DCThumbnails > 0 then
      FM.SetThumbnails(FConfig.DCThumbnails);
  end;

  if FFollowMode = 0 then
    Exit;

  Mode := FNavigator.SortMode;
  if (Ord(Mode) <> FSortSentMode) and (Mode <> smRandom) then
  begin
    case Mode of
      smDateDescending:     Sent := FM.SetSort('date', True);
      smDateAscending:      Sent := FM.SetSort('date', False);
      smFileNameAscending:  Sent := FM.SetSort('name', False);
      smFileNameDescending: Sent := FM.SetSort('name', True);
    else
      Sent := False;
    end;
    if Sent then
      FSortSentMode := Ord(Mode);
  end;

  { The image under Double Commander's cursor: only in follow mode 2
    (folder and cursor; user, Day 40) - mode 1 follows the folder only. }
  if (FFollowMode <> 2) or (FConfig.CursorSyncMs <= 0) or FSlideShow or FDirPreview
    or (FDirFolder <> '') or (Cur = '') then
    Exit;
  if not Urgent and ((NowMs - FSyncSeenMs < FConfig.CursorSyncMs) or SameText(Cur, FSyncSentFile)) then
    Exit;
  FSyncSentFile := Cur;
  FSyncPushFile := '';
  { Already there (VV followed it to this image), or not a file on disk
    (inside a container): nothing to send. After a move the file
    manager's cursor is still on the moved file, so it is sent anyway. }
  if (not Urgent and SameText(Cur, FFollowFile)) or not FileExists(Cur) then
    Exit;
  if FM.SetCursor(Cur) then
  begin
    FFollowFile := Cur;
    FFollowFolder := ExcludeTrailingPathDelimiter(ExtractFilePath(Cur));
    { Another folder loads in Double Commander for a moment (its cursor
      may sit on another file meanwhile): not followed for that time. }
    FSyncHoldMs := NowMs + 1000;
  end;
end;

procedure TMView.PollFileManagerEvents;
var
  FM: TFileManager;
  F: TStringArray;
begin
  FM := FileManager;
  if (FM = nil) or not FM.NextEvent(F) then
    Exit;
  if (Length(F) >= 2) and SameText(F[0], 'TREE') then
    AddTreeToSortList(F)
  { Double Commander's cm_ViewerFollowModeOn / Off buttons (Day 40):
    on = the last mode VV followed with (none yet: folder and image). }
  { cm_ViewerCommand cmd=<name> (Day 40): any action of the mouse / key
    settings, by its name. }
  else if (Length(F) >= 2) and SameText(F[0], 'COMMAND') then
  begin
    if not (Assigned(FOnNamedAction) and FOnNamedAction(F[1])) then
      ShowStatus(FMName + ' sent an unknown command: ' + F[1]
        + '   (the names of the "Mouse & keys" page, e.g. NextImage, SlideShow)', 6000);
  end
  else if (Length(F) >= 2) and SameText(F[0], 'FOLLOW') then
  begin
    if SameText(F[1], 'off') then
    begin
      if FFollowMode > 0 then
        SetFollowMode(0);
    end
    else if (F[1] = '1') or (F[1] = '2') then
      SetFollowMode(StrToInt(F[1]))
    else if FFollowMode = 0 then
    begin
      if FFollowLastOn in [1, 2] then
        SetFollowMode(FFollowLastOn)
      else
        SetFollowMode(2);
    end;
  end;
end;

{ The run (1.4, user): sorting AFileName into AFolder goes on from the
  last sort - the same folder and list, and AFileName one of the files
  next to the last one sorted (a move shows the next one by itself; for
  copies you step there). Notes this sort as the run's latest. }
function TMView.ContinuesSortRun(const AFileName, AFolder: string): Boolean;
var
  Ahead, Behind: TStringArray;
  I: Integer;
begin
  Result := False;
  if SameText(ExcludeTrailingPathDelimiter(AFolder), FSortRunFolder)
    and (FSortRunList = FConfig.SortFolders.ListIndex) then
    for I := 0 to High(FSortRunNext) do
      if SameText(FSortRunNext[I], AFileName) then
      begin
        Result := True;
        Break;
      end;
  FSortRunFolder := ExcludeTrailingPathDelimiter(AFolder);
  FSortRunList := FConfig.SortFolders.ListIndex;
  Ahead := FNavigator.FilesAhead(1, 1);
  Behind := FNavigator.FilesAhead(1, -1);
  FSortRunNext := nil;
  if Length(Ahead) > 0 then
  begin
    SetLength(FSortRunNext, Length(FSortRunNext) + 1);
    FSortRunNext[High(FSortRunNext)] := Ahead[0];
  end;
  if Length(Behind) > 0 then
  begin
    SetLength(FSortRunNext, Length(FSortRunNext) + 1);
    FSortRunNext[High(FSortRunNext)] := Behind[0];
  end;
end;

procedure TMView.FormCommand(ACommand: TCommand; AX, AY, AValue: Double);
var
  Args: TCommandArgs;
begin
  if not Assigned(FOnFormCommand) then
    Exit;
  Args.X := AX;
  Args.Y := AY;
  Args.Value := AValue;
  FOnFormCommand(Self, ACommand, Args);
end;

{ cm_RemoteSendFolderToInactive (1.4, user): the file manager's inactive
  panel goes to this image's folder (Double Commander: cm_ChangeDir
  inactivepath=). }
procedure TMView.SendFolderToFM;
var
  FM: TFileManager;
  Folder: string;
begin
  FM := FileManager;
  if FM = nil then
  begin
    ShowNote(EditionText(NoFileManagerNote), 6000);
    Exit;
  end;
  if not FM.CanShowFolder then
  begin
    ShowNote(FMName + ' can''t be told a folder', 5000);
    Exit;
  end;
  Folder := '';
  if FNavigator.HasCurrentImage then
    Folder := FolderOnDisk;
  if Folder = '' then
  begin
    ShowNote('No folder shown to send to ' + FMName, 4000);
    Exit;
  end;
  if not FM.IsRunning then
  begin
    ShowNote(FMName + ' is not running', 4000);
    Exit;
  end;
  if FM.ShowFolder(Folder, fpInactive) then
    StatusNote(FMName + '''s other panel: ' + Folder, 4000)
  else
    ShowNote(FMName + ' could not show ' + Folder + ': ' + FM.Info, 6000);
end;

{ cm_RemoteCreateSortFromSubdirs (1.4, user): a new folder list (a new
  tab of the sort panel) of the first-level subfolders of the folder
  under the file manager's cursor, in natural order; hidden and system
  folders left out. AWithFolder: that folder itself first. }
procedure TMView.SortListFromSubdirs(AWithFolder: Boolean);
var
  FM: TFileManager;
  Folders: TSortFolders;
  Names: TStringList;
  SR: TSearchRec;
  PanelFolder, Cursor, Note: string;
  I, Added, Left: Integer;
begin
  FM := FileManager;
  if FM = nil then
  begin
    ShowNote(EditionText(NoFileManagerNote), 6000);
    Exit;
  end;
  Folders := FConfig.SortFolders;
  if Folders.Rapid then
  begin
    ShowNote('Switch Rapid selection off to make a new folder list', 5000);
    Exit;
  end;
  if not (FM.IsRunning and FM.Poll(True, PanelFolder, Cursor)) then
  begin
    ShowNote(FMName + ' did not answer: is it running, with its remote control on?', 6000);
    Exit;
  end;
  Cursor := ExcludeTrailingPathDelimiter(Cursor);
  if (Cursor = '') or not DirectoryExists(Cursor) then
  begin
    ShowNote('Put ' + FMName + '''s cursor on a folder first', 5000);
    Exit;
  end;

  Names := TStringList.Create;
  try
    if FindFirst(IncludeTrailingPathDelimiter(Cursor) + AllFilesMask,
      {$IFDEF WINDOWS}faDirectory or faHidden or faSysFile{$ELSE}faDirectory{$ENDIF}, SR) = 0 then
    try
      repeat
        if ((SR.Attr and faDirectory) = 0) or (SR.Name = '.') or (SR.Name = '..') then
          Continue;
        {$IFDEF WINDOWS}
        if (SR.Attr and (faHidden or faSysFile)) <> 0 then
          Continue;
        {$ELSE}
        if (SR.Name <> '') and (SR.Name[1] = '.') then
          Continue;
        {$ENDIF}
        Names.Add(SR.Name);
      until FindNext(SR) <> 0;
    finally
      FindClose(SR);
    end;
    Names.CustomSort(@NaturalCompareStringList);
    for I := 0 to Names.Count - 1 do
      Names[I] := IncludeTrailingPathDelimiter(Cursor) + Names[I];
    if AWithFolder then
      Names.Insert(0, Cursor);
    if Names.Count = 0 then
    begin
      ShowNote(FolderDisplayName(Cursor) + ' has no subfolders', 4000);
      Exit;
    end;
    if not Folders.NewList then
    begin
      ShowNote(Format('No room for another folder list (%d at most)', [MaxSortLists]), 5000);
      Exit;
    end;
    Added := 0;
    Left := 0;
    for I := 0 to Names.Count - 1 do
      if Folders.SetFolder(Folders.Count, Names[I]) >= 0 then
        Inc(Added)
      else
      begin
        Left := Names.Count - I;     { the list is full }
        Break;
      end;
  finally
    Names.Free;
  end;

  if Assigned(FPanel) then
  begin
    if not FPanel.Visible then
      ShowSortPanel(True);
    FPanel.ScrollToTop;
  end;
  SortFoldersChanged(0);
  Note := Format('New folder list: %d folders of %s', [Added, FolderDisplayName(Cursor)]);
  if Left > 0 then
    Note := Note + Format(', %d not (the list is full)', [Left]);
  StatusNote(Note, 5000);
end;

{ TREE <folder> <subfolder> ... (Double Commander's cm_SendTree, 1.4,
  user): the subfolders are added to the list shown in the sort panel
  (an empty new list: they make it), the ones it has already are left;
  the panel comes up on the first one added. }
procedure TMView.AddTreeToSortList(const AFields: TStringArray);

  function SameFolder(const A, B: string): Boolean;
  begin
    {$IFDEF WINDOWS}
    Result := SameText(ExcludeTrailingPathDelimiter(A), ExcludeTrailingPathDelimiter(B));
    {$ELSE}
    Result := ExcludeTrailingPathDelimiter(A) = ExcludeTrailingPathDelimiter(B);
    {$ENDIF}
  end;

var
  Folders: TSortFolders;
  I, J, Index, Added, Known, Left, First: Integer;
  Found: Boolean;
  Note: string;
begin
  Folders := FConfig.SortFolders;
  if Folders.Rapid then
  begin
    StatusNote(Format('%s sent %d folders: switch Rapid selection off to add them',
      [FMName, Length(AFields) - 2]), 6000);
    Exit;
  end;
  Added := 0;
  Known := 0;
  Left := 0;
  First := -1;
  for I := 2 to High(AFields) do
  begin
    if Trim(AFields[I]) = '' then
      Continue;
    Found := False;
    for J := 0 to Folders.Count - 1 do
      if SameFolder(Folders.Slot(J).Folder, AFields[I]) then
      begin
        Found := True;
        Break;
      end;
    if Found then
    begin
      Inc(Known);
      Continue;
    end;
    Index := Folders.SetFolder(Folders.Count, ExcludeTrailingPathDelimiter(AFields[I]));
    if Index < 0 then
    begin
      Left := High(AFields) - I + 1;     { the list is full }
      Break;
    end;
    if First < 0 then
      First := Index;
    Inc(Added);
  end;
  if Added > 0 then
  begin
    if Assigned(FPanel) and not FPanel.Visible then
      ShowSortPanel(True);
    SortFoldersChanged(First);
  end;
  Note := Format('%s: %d folders of %s added', [FMName, Added, FolderDisplayName(AFields[1])]);
  if Known > 0 then
    Note := Note + Format(', %d were in the list', [Known]);
  if Left > 0 then
    Note := Note + Format(', %d not (the list is full)', [Left]);
  StatusNote(Note, 5000);
end;

procedure TMView.PollTotalCommander;
var
  Folder, F, OldInfo: string;
  First, Answered: Boolean;
  FM: TFileManager;
begin
  FM := FileManager;
  if FM = nil then
    Exit;
  OldInfo := FM.Info;
  Answered := FM.Poll(FFollowMode = 2, Folder, F);
  { The "TC" badge while it is followed (Total Commander runs; a busy
    moment or an archive doesn't count as gone). }
  if FM.IsRunning <> FFollowing then
  begin
    FFollowing := not FFollowing;
    UpdateFollowBadge;
  end;
  { The D line shows how Total Commander answers (testing). }
  if FRenderer.ShowDiagnostics and (FM.Info <> OldInfo) then
  begin
    UpdateDiagnostics;
    Refresh;
  end;
  if not Answered then
    Exit;
  { Just told where to go (SyncFileManager, Day 40): what it shows is
    noted, not followed, until it has settled. }
  if NowMs < FSyncHoldMs then
  begin
    FFollowFolder := Folder;
    FFollowFile := F;
    FFollowPrimed := True;
    Exit;
  end;
  if (FFollowMode = 2) and not FM.CursorSupported and not FFollowNoteShown then
  begin
    FFollowNoteShown := True;
    ShowStatus(FMName + ' doesn''t say which file its cursor is on: following its folder only',
      8000);
  end;

  First := not FFollowPrimed;
  FFollowPrimed := True;
  if not SameText(Folder, FFollowFolder) then
  begin
    FFollowFolder := Folder;
    FFollowFile := F;
    if First then
      Exit;              { what it showed when following started: noted }
    FFollowWanted := '';
    { The dir preview: the cursor on a folder plays it (1.1) - not while
      the slide show runs (it overrides, 1.3). }
    if FDirPreview and not FSlideShow and (F <> '') and DirectoryExists(F) then
    begin
      StartDirPreview(F);
      Exit;
    end;
    StopDirPreview;
    { The image under its cursor; or a container (.lif, .nd2) there:
      its item in its folder (Dec 4 2026; a double-click opens it). }
    if (F <> '') and IsContainerName(F) then
    begin
      OpenMedia(F, F);
      FFollowOpening := True;
    end
    else if (F <> '') and IsSupportedImageFile(F) then
    begin
      OpenMedia(F);
      FFollowOpening := True;
    end
    else if not (FNavigator.HasCurrentImage and SameText(
      IncludeTrailingPathDelimiter(FNavigator.CurrentDirectory), Folder)) then
    begin
      { A drive's root keeps its backslash ("C:" alone is the drive's
        current folder). }
      if Length(Folder) > 3 then
        OpenMedia(ExcludeTrailingPathDelimiter(Folder))
      else
        OpenMedia(Folder);
      FFollowOpening := True;
    end;
    Exit;
  end;

  if (FFollowMode = 2) and not SameText(F, FFollowFile) then
  begin
    FFollowFile := F;
    { The dir preview (1.1): a folder under the cursor plays; anything
      else ends it. }
    if FDirPreview and not FSlideShow and not First and (F <> '') and DirectoryExists(F) then
    begin
      StartDirPreview(F);
      Exit;
    end;
    if FDirFolder <> '' then
    begin
      StopDirPreview;
      { Back to Total Commander's folder for its files. }
      if (F <> '') and IsContainerName(F) then
      begin
        OpenMedia(F, F, True);
        FFollowOpening := True;
      end
      else if (F <> '') and IsSupportedImageFile(F) then
      begin
        OpenMedia(F, '', True);
        FFollowOpening := True;
      end;
      Exit;
    end;
    if First or (F = '') or not (IsSupportedImageFile(F) or IsContainerName(F))
      or SameText(F, FNavigator.CurrentFileName) then
      Exit;
    { Its folder still being opened: shown when it is ready. }
    if FFollowOpening then
    begin
      FFollowWanted := F;
      Exit;
    end;
    FCommandMs := NowMs;
    if FNavigator.SelectFile(F) then
      ShowCurrent
    else
    begin
      OpenMedia(F, '', True);
      FFollowOpening := True;
    end;
  end;
end;

{ ---- Total Commander dir preview (1.1, testers) ---- }

procedure TMView.SetDirPreview(AOn: Boolean);
begin
  if AOn = FDirPreview then
    Exit;
  if AOn and (FileManager = nil) then
  begin
    ShowNote(EditionText(NoFileManagerNote), 6000);
    Exit;
  end;
  if AOn then
  begin
    FDirPrevFollow := FFollowMode;
    if FFollowMode <> 2 then
      SetFollowMode(2);
    FDirPreview := True;
    if FConfig.DirPreviewFiles = 0 then
      ShowStatus(FMName + ' dir preview: on (a folder under its cursor plays all its images)', 5000)
    else
      ShowStatus(Format(FMName + ' dir preview: on (a folder under its cursor plays its '
        + 'first %d images)', [FConfig.DirPreviewFiles]), 5000);
  end
  else
  begin
    FDirPreview := False;
    StopDirPreview;
    if FDirPrevFollow <> 2 then
      SetFollowMode(FDirPrevFollow);
    ShowStatus(FMName + ' dir preview: off', 3000);
  end;
end;

procedure TMView.StartDirPreview(const AFolder: string);
var
  Dir: string;
begin
  Dir := ExcludeTrailingPathDelimiter(AFolder);
  if SameText(Dir, FDirFolder) then
    Exit;
  FDirFolder := Dir;
  FDirIndex := 0;
  FDirNextMs := 0;              { from the first image on screen }
  FDirCounts := '';
  FDirPeek.Request(Dir);
  { The folder opens as Follow opens one: its first image in the order
    of the images. }
  FCommandMs := NowMs;
  if Length(Dir) > 2 then
    OpenMedia(Dir)
  else
    OpenMedia(IncludeTrailingPathDelimiter(Dir));
  FFollowOpening := True;
end;

procedure TMView.StopDirPreview;
begin
  if FDirFolder = '' then
    Exit;
  FDirFolder := '';
  FDirCounts := '';
  FDirPeek.Cancel;
  UpdateInfo;
end;

{ 1.1 (user): a key or mouse button (DirPreviewLonger / DirPreviewShorter)
  changes the time per image while the dir preview is on. }
procedure TMView.StepDirPreviewDelay(ADir: Integer);
var
  Old, New: Integer;
  Text: string;
begin
  if ADir = 0 then
    Exit;
  if not (FDirPreview or FSlideShow) then
  begin
    ShowStatus('No slide show or dir preview is running (right-click menu)', 3000);
    Exit;
  end;
  Old := FConfig.DirPreviewDelayMs;
  FConfig.SetDirPreviewDelayMs(Old + ADir * FConfig.DirPreviewStepMs);
  New := FConfig.DirPreviewDelayMs;
  if New <> Old then
  begin
    FConfig.SaveSort;
    { The image shown keeps the time it had, changed by the step. }
    if FDirNextMs <> 0 then
      FDirNextMs := Max(NowMs, FDirNextMs + (New - Old));
    if FSlideNextMs <> 0 then
      FSlideNextMs := Max(NowMs, FSlideNextMs + (New - Old));
  end;
  if FSlideShow then
    Text := 'Slide show: '
  else
    Text := 'Dir preview: ';
  { Day 31 (user): down to 0 = paused (not ended); longer goes on. }
  if New = 0 then
    Text := Text + 'paused (0 ms; "each image longer" goes on)'
  else
  begin
    Text := Text + Format('%d ms per image', [New]);
    if Old = 0 then
      Text := Text + ' - goes on'
    else if (New = Old) and (ADir > 0) then
      Text := Text + ' (the longest)';
  end;
  if New <> Old then
    UpdateInfo;
  ShowStatus(Text, 2500);
end;

function TMView.DirPreviewQuick: Boolean;
begin
  { Paused at 0 ms (Day 31): the image stays, so its full version. }
  Result := (FDirFolder <> '') and not DirPreviewPaused and (FConfig.DirPreviewDelayMs > 0)
    and not ((FConfig.DirPreviewFiles = 0) and (FConfig.DirPreviewDelayMs > 1000));
end;

{ 1.1 (user): with VersariteViewer's own window in front (it has the
  focus, not Total Commander), the dir preview waits: no slide show, and
  the image shown gets its full version as usual, so a GIF plays. Total
  Commander in front again: the preview goes on. Day 29 (user):
  [FileManager] DirPreviewSlideShow=1 - it plays on (a slide show). }
function TMView.DirPreviewPaused: Boolean;
begin
  Result := (FDirFolder <> '') and Application.Active and not FConfig.TCSlideShowMode;
end;

procedure TMView.SetTCSlideShow(AOn: Boolean);
begin
  FConfig.TCSlideShowMode := AOn;
  FConfig.SaveSort;
  if AOn then
    ShowStatus('Slide show mode: on - the dir preview plays on with ' + EditionTitle
      + ' in front', 4000)
  else
    ShowStatus('Slide show mode: off - the dir preview waits while ' + EditionTitle
      + ' has the focus', 4000);
  UpdateInfo;
end;

{ 1.1 (user): DirPreviewDelayMs above 1000 ms: an animated GIF in the
  preview plays (its frames come with the full version) for that time,
  instead of showing only its first frame. }
function TMView.DirPreviewPlaysGif: Boolean;
begin
  Result := (FDirFolder <> '') and (FConfig.DirPreviewDelayMs > 1000)
    and SameText(ExtractFileExt(FShownFile), '.gif');
end;

{ PumpDeliveries: the next of the folder's first images, round and round,
  once the one shown has been there DirPreviewDelayMs. }
procedure TMView.StepDirPreview;
var
  Files: TStringArray;
  N: Integer;
begin
  if not FNavigator.HasCurrentImage
    or not SameText(ExcludeTrailingPathDelimiter(FNavigator.CurrentDirectory), FDirFolder) then
    Exit;                       { still opening }
  { VersariteViewer in front: the slide show waits, and starts its time
    afresh when Total Commander is in front again. }
  if DirPreviewPaused then
  begin
    if FDirNextMs <> 0 then
      FDirNextMs := NowMs + FConfig.DirPreviewDelayMs;
    Exit;
  end;
  { Day 31 (user): 0 ms = paused; the time starts afresh when it is
    longer again, then the folder's next image. }
  if (FConfig.DirPreviewDelayMs = 0)
    or (Assigned(FPanel) and FPanel.MouseOnPanel) then   { sorting (Day 32) }
  begin
    FDirNextMs := 0;
    Exit;
  end;
  if FDirNextMs = 0 then
  begin
    FDirNextMs := NowMs + FConfig.DirPreviewDelayMs;
    UpdateInfo;
    Exit;
  end;
  if NowMs < FDirNextMs then
    Exit;
  FDirNextMs := NowMs + FConfig.DirPreviewDelayMs;
  Files := FNavigator.CurrentFiles;
  N := Length(Files);
  if (FConfig.DirPreviewFiles > 0) and (N > FConfig.DirPreviewFiles) then
    N := FConfig.DirPreviewFiles;
  if N <= 1 then
    Exit;
  FDirIndex := (FDirIndex + 1) mod N;
  if FNavigator.SelectFile(Files[FDirIndex]) then
    ShowCurrent;
end;

procedure TMView.SetSlideShow(AOn: Boolean);
begin
  if AOn = FSlideShow then
    Exit;
  if AOn and not FNavigator.HasCurrentImage then
  begin
    ShowStatus('Slide show: no images here', 3000);
    Exit;
  end;
  FSlideShow := AOn;
  FSlideNextMs := 0;
  { 1.3 (user): the slide show overrides the dir preview - a folder being
    previewed is now played by the slide show (the dir preview stays on
    and takes the next folder under Total Commander's cursor after the
    show). }
  if AOn and (FDirFolder <> '') then
    StopDirPreview;
  { The show over, the dir preview takes up the folder under Total
    Commander's cursor again (asked afresh at the next poll). }
  if (not AOn) and FDirPreview then
    FFollowFile := '';
  if AOn then
    if FConfig.DirPreviewDelayMs = 0 then
      ShowStatus('Slide show: on, paused (0 ms per image; "each image longer" goes on; '
        + 'Esc ends it)', 5000)
    else
      ShowStatus(Format('Slide show: on (%d ms per image; Esc ends it)',
        [FConfig.DirPreviewDelayMs]), 4000)
  else
    ShowStatus('Slide show: off', 2500);
  UpdateInfo;
  Refresh;
end;

{ PumpDeliveries: the next image of the current folder, round and round,
  once the one shown has been there DirPreviewDelayMs (counted from when
  it is on screen). }
procedure TMView.StepSlideShow;
var
  Files: TStringArray;
  I, N, Here: Integer;
  Name: string;
begin
  if not FNavigator.HasCurrentImage then
    Exit;
  { Waits: an unsaved image is shown (it would be lost), edit mode is on,
    or the image is still coming. Its time starts afresh after. }
  { Day 32 (user): also while the mouse is on the sort panel - the
    image being sorted stays; its time starts afresh after. }
  if FShowingPaste or FEditMode or (FPendingFile <> '')
    or (FConfig.DirPreviewDelayMs = 0)   { 0 ms = paused (Day 31) }
    or (Assigned(FPanel) and FPanel.MouseOnPanel) then
  begin
    FSlideNextMs := 0;
    Exit;
  end;
  if FSlideNextMs = 0 then
  begin
    FSlideNextMs := NowMs + FConfig.DirPreviewDelayMs;
    Exit;
  end;
  if NowMs < FSlideNextMs then
    Exit;
  FSlideNextMs := 0;
  Files := FNavigator.CurrentFiles;
  N := Length(Files);
  if N <= 1 then
    Exit;
  Name := FNavigator.CurrentFileName;
  Here := -1;
  for I := 0 to N - 1 do
    if SameText(Files[I], Name) then
    begin
      Here := I;
      Break;
    end;
  FCommandMs := NowMs;
  if FNavigator.SelectFile(Files[(Here + 1) mod N]) then
    ShowCurrent;
end;

procedure TMView.HandleDirPeek(const AFolder: string; AImages, AFolders: Integer);
begin
  if not SameText(AFolder, FDirFolder) then
    Exit;
  if AImages = 1 then
    FDirCounts := '1 image'
  else
    FDirCounts := Format('%d images', [AImages]);
  if AFolders = 1 then
    FDirCounts := FDirCounts + ', 1 subfolder'
  else
    FDirCounts := FDirCounts + Format(', %d subfolders', [AFolders]);
  UpdateInfo;
  Refresh;
end;

{ The info line's mark: the picture on screen is filtered. }
function TMView.FilterMark: string;
begin
  { (Following Total Commander has its own badge: UpdateFollowBadge.) }
  Result := ColourMark;
end;

{ The "TC" badge (bold, steady; user, Day 23: "[TC]" in the info line
  was not enough, blinking too much), bottom right. }
procedure TMView.UpdateFollowBadge;
var
  Style: Integer;
begin
  { Always there (user, Day 23): see-through when MView doesn't follow
    Total Commander (off, or it isn't running), light blue while it
    follows its folder, amber while it also follows its cursor. }
  if (FFollowMode > 0) and FFollowing then
    Style := FFollowMode
  else
    Style := 0;
  { None chosen (DirManager=0, Day 40): no badge. }
  if FileManager = nil then
  begin
    FRenderer.BadgeOn := False;
    Refresh;
    Exit;
  end;
  { "TC" / "DC" (1.4): the file manager's initials. }
  if SameText(FMName, 'Double Commander') then
    FRenderer.SetBadge('DC', Style)
  else
    FRenderer.SetBadge('TC', Style);
  FRenderer.BadgeOn := True;
  Refresh;
end;

{ The filters' part of the info line's mark. }
function TMView.ColourMark: string;
begin
  Result := '';
  if not ColourNeutral(FFilters) then
    Result := 'filtered';
  if FFilters.Mirror then
  begin
    if Result <> '' then
      Result := Result + ', ';
    Result := Result + 'mirrored';
  end;
  if FAutoOn then
  begin
    if Result <> '' then
      Result := Result + ', ';
    Result := Result + 'auto';
  end;
  if Result = '' then
    Exit;
  if FFiltersLocked and not FiltersNeutral(FFilters) then
    Result := Result + ', locked';
  Result := '     [' + Result + ']';
  if (not ColourNeutral(FFilters)) and not FRenderer.FiltersAvailable then
    Result := Result + ' (not shown)';
end;

{ The histogram of what is on screen, or of the edit-mode selection,
  made again only when that changed. True if it was made again. }
function TMView.RefreshHistogram: Boolean;
var
  Img: IDecodedImage;
  Src: TBGRABitmap;
  Sel: TImageRect;
  R: TRect;
  FullW, FullH: Integer;
  FX, FY: Double;
  ROI: Boolean;
  Key: string;
  CXs, CYs: array[0..3] of Double;
begin
  Result := False;
  { An animation: its first frame (the frames come and go). }
  if Assigned(FAnimImage) then
    Img := FAnimImage
  else
    Img := FRenderer.Image;
  if (Img = nil) or Img.IsError or (Img.Bitmap = nil) or (Img.Bitmap.Width <= 0)
    or (Img.Bitmap.Height <= 0) then
  begin
    if FHistKey <> '' then
    begin
      FHistKey := '';
      FHistValid := False;
      if Assigned(FFilterPanel) then
        FFilterPanel.SetHistogram(FHist, False, False);
      Result := True;
    end;
    Exit;
  end;
  Src := Img.Bitmap;
  FullW := Img.FullWidth;
  FullH := Img.FullHeight;
  if (FullW <= 0) or (FullH <= 0) then
  begin
    FullW := Src.Width;
    FullH := Src.Height;
  end;
  Sel := FRenderer.Selection;
  ROI := FEditMode and Sel.Active and (Sel.X1 - Sel.X0 >= 1) and (Sel.Y1 - Sel.Y0 >= 1);
  { Upright on a turned image (Day 26): the image's own pixels around it
    (its bounding box). }
  if ROI and (Abs(Sel.Angle) >= 1e-9) and FRenderer.SelectionImageCorners(Sel, CXs, CYs) then
  begin
    Sel.X0 := Max(0.0, MinValue(CXs));
    Sel.X1 := Min(Double(FullW), MaxValue(CXs));
    Sel.Y0 := Max(0.0, MinValue(CYs));
    Sel.Y1 := Min(Double(FullH), MaxValue(CYs));
    ROI := (Sel.X1 - Sel.X0 >= 1) and (Sel.Y1 - Sel.Y0 >= 1);
  end;
  if ROI then
  begin
    { Original pixels -> pixels of the bitmap at hand (a quick view is
      smaller). }
    FX := Src.Width / FullW;
    FY := Src.Height / FullH;
    R := Rect(Floor(Sel.X0 * FX), Floor(Sel.Y0 * FY), Ceil(Sel.X1 * FX), Ceil(Sel.Y1 * FY));
    { A selection just started (a few pixels): the whole image still. }
    if (R.Right - R.Left < 4) or (R.Bottom - R.Top < 4) then
      ROI := False;
  end;
  if not ROI then
    R := Rect(0, 0, Src.Width, Src.Height);
  Key := IntToStr(FHistGen) + '|' + Img.Key.FileName + '|'
    + IntToStr(Src.Width) + 'x' + IntToStr(Src.Height) + '|'
    + Format('%d,%d,%d,%d', [R.Left, R.Top, R.Right, R.Bottom]);
  if Key = FHistKey then
    Exit;
  FHistKey := Key;
  FHistValid := ImageHistogram(Src, R, FHist) > 0;
  FHistROI := ROI;
  if Assigned(FFilterPanel) then
    FFilterPanel.SetHistogram(FHist, FHistValid, FHistROI);
  Result := True;
end;

{ Auto: black and white point from the histogram (Fiji's way, 0.35 %
  saturated), of the selection if there is one. }
procedure TMView.ApplyAuto(AReport: Boolean);
var
  B, W: Double;
  F: TFilterSettings;
  Where: string;
begin
  RefreshHistogram;
  if (not FHistValid) or not AutoLevels(FHist, B, W) then
  begin
    if AReport then
      ShowStatus('auto: nothing to stretch (hardly any range in the image)', 4000);
    { Auto for every image: not the previous image's points. }
    if FAutoOn and ((FFilters.Black <> 0) or (FFilters.White <> 1)) then
    begin
      F := FFilters;
      F.Black := 0;
      F.White := 1;
      SetFilters(F);
    end;
    Exit;
  end;
  F := FFilters;
  F.Black := B;
  F.White := W;
  if not SameFilters(F, FFilters) then
    SetFilters(F);
  if AReport then
  begin
    if FHistROI then
      Where := ' (from the selection)'
    else
      Where := '';
    ShowStatus(Format('auto: black point %d, white point %d', [Round(B * 255), Round(W * 255)])
      + Where, 3000);
  end;
end;

procedure TMView.SetAutoOn(AValue: Boolean);
begin
  if FAutoOn = AValue then
    Exit;
  FAutoOn := AValue;
  if Assigned(FFilterPanel) then
  begin
    FFilterPanel.AutoOn := AValue;
    UpdateFilterPanel;
  end;
  if AValue then
  begin
    ApplyAuto(False);
    ShowStatus('auto on: every image gets its own black / white point', 4000);
  end
  else
    ShowStatus('auto off: the black / white point stays as it is', 3000);
  UpdateInfo;
  Refresh;
end;

{ A change made by the user (panel, command): moving the black or white
  point by hand ends Auto for every image. }
procedure TMView.UserFilters(const AFilters: TFilterSettings);
begin
  if FAutoOn and ((Abs(AFilters.Black - FFilters.Black) > 1e-9)
    or (Abs(AFilters.White - FFilters.White) > 1e-9)) then
    SetAutoOn(False);
  SetFilters(AFilters);
end;

{ The best version of the current image's pixels: while an animation
  plays, the frame on screen; a pasted or cropped image as it is; a
  file: its best version in memory. nil if there are none. }
function TMView.BestPixels: IDecodedImage;
begin
  Result := nil;
  if Assigned(FAnimImage) and Assigned(FRenderer.Image) then
    Result := FRenderer.Image
  else if FShowingPaste then
    Result := FCurrentImage
  else if Assigned(FCurrentImage) then
  begin
    Result := FCache.Get(FCurrentImage.Key);
    if (Result = nil) or Result.IsError or (Result.Quality < FCurrentImage.Quality) then
      Result := FCurrentImage;
  end;
  if Assigned(Result) and (Result.IsError or (Result.Bitmap = nil)
    or (Result.Bitmap.Width <= 0) or (Result.Bitmap.Height <= 0)) then
    Result := nil;
end;

function TMView.CanApplyFilters: Boolean;
begin
  { Filters, or a turn only (Day 24: the copy takes the rotation too). }
  Result := ((not FiltersNeutral(FFilters)) or ViewRotated or CopyBurnsIn)
    and Assigned(FCurrentImage) and not FCurrentImage.IsError;
end;

function TMView.CopyBurnsIn: Boolean;
begin
  Result := Assigned(FCurrentImage) and not FCurrentImage.IsError
    and OverlayCanBurnIn(FCurrentImage.Key.FileName);
end;

function TMView.ViewRotated: Boolean;
begin
  Result := FRenderer.View.Angle <> 0;
end;

{ The filters into the pixels of a copy, shown like a crop (Save / Save
  as / the sort panel write it); the file is never changed. The copy is
  shown unfiltered (it has them already). }
function TMView.BuildTurnedCopy(const AImg: IDecodedImage; AAngle: Double; out AMap: TBurnInMap;
  var AFullW, AFullH: Integer): TBGRABitmap;
var
  Turned: TBGRABitmap;
  SrcW, SrcH: Integer;
  SX0, SY0, SX1, SY1: Double;
begin
  Result := AImg.Bitmap.Duplicate as TBGRABitmap;
  ApplyFiltersToBitmap(Result, FFilters, True);
  { The way from the image's pixels to the copy's (the measuring line
    is kept in full-size pixels), before AFullW / AFullH turn. }
  AMap.ScaleX := Result.Width / AFullW;
  AMap.ScaleY := Result.Height / AFullH;
  AMap.SourceWidth := Result.Width;
  AMap.SourceHeight := Result.Height;
  AMap.Mirror := FFilters.Mirror;
  AMap.Angle := AAngle;
  { The zoom now: screen pixels per copy pixel (Day 28: the marks burned
    in at the size they have on screen). A turn keeps the size. }
  FRenderer.ImageToScreen(0, 0, SX0, SY0);
  FRenderer.ImageToScreen(1, 0, SX1, SY1);
  if AMap.ScaleX > 0 then
    AMap.ViewScale := Hypot(SX1 - SX0, SY1 - SY0) / AMap.ScaleX
  else
    AMap.ViewScale := 0;
  { The rotation too (user, Day 24), after the mirror, as on screen;
    the corners of an oblique turn black. }
  if AAngle <> 0 then
  begin
    SrcW := Result.Width;
    SrcH := Result.Height;
    Turned := RotatedBitmap(Result, AAngle, BGRABlack);
    Result.Free;
    Result := Turned;
    if Abs(AAngle - 90.0 * Round(AAngle / 90.0)) < 0.01 then
    begin
      { A quarter turn: the full size exactly (swapped if odd). }
      if Odd(Round(AAngle / 90.0)) then
      begin
        SrcW := AFullW;
        AFullW := AFullH;
        AFullH := SrcW;
      end;
    end
    else
    begin
      { Oblique: the full size grows with the picture (a quick view is
        smaller than the full image). }
      AFullW := Max(1, Round(Result.Width * AFullW / SrcW));
      AFullH := Max(1, Round(Result.Height * AFullH / SrcH));
    end;
  end;
  AMap.Width := Result.Width;
  AMap.Height := Result.Height;
end;

function TMView.PixelsSource(out ABitmap: TBGRABitmap; out AImageName, ASourceName, AFolder,
  AError: string; out AFullWidth, AFullHeight: Integer; out AQuick: Boolean): Boolean;
var
  Img: IDecodedImage;
  Reason: string;
begin
  Result := False;
  ABitmap := nil;
  AImageName := '';
  ASourceName := '';
  AFolder := '';
  AError := '';
  AFullWidth := 0;
  AFullHeight := 0;
  AQuick := False;
  if (FCurrentImage = nil) or FCurrentImage.IsError then
  begin
    AError := 'no image is shown';
    Exit;
  end;
  Img := BestPixels;
  if Img = nil then
  begin
    AError := 'the image is not in memory (yet)';
    Exit;
  end;
  if not DecodeFits(Img.Bitmap.Width, Img.Bitmap.Height, 0, Reason) then
  begin
    AError := Reason;
    Exit;
  end;
  AFullWidth := Img.FullWidth;
  AFullHeight := Img.FullHeight;
  if (AFullWidth <= 0) or (AFullHeight <= 0) then
  begin
    AFullWidth := Img.Bitmap.Width;
    AFullHeight := Img.Bitmap.Height;
  end;
  ABitmap := TBGRABitmap(Img.Bitmap.Duplicate);
  AImageName := FCurrentImage.Key.FileName;
  AQuick := Img.Quality < qlFull;
  if FShowingPaste then
    ASourceName := FScratchPrefix
  else
  begin
    ASourceName := ItemBaseName(AImageName);
    AFolder := ItemDirectory(AImageName);
  end;
  if (AFolder = '') or not DirectoryExists(AFolder) then
    AFolder := FConfig.SaveDirectory;
  Result := True;
end;

function TMView.FigureSource(out ABitmap: TBGRABitmap; out AMap: TBurnInMap;
  out AImageName, ASourceName, AFolder, AError: string; out AQuick: Boolean): Boolean;
var
  Img: IDecodedImage;
  FullW, FullH: Integer;
  Reason: string;
  OldCursor: TCursor;
begin
  Result := False;
  ABitmap := nil;
  AImageName := '';
  ASourceName := '';
  AFolder := '';
  AError := '';
  AQuick := False;
  if (FCurrentImage = nil) or FCurrentImage.IsError then
  begin
    AError := 'no image is shown';
    Exit;
  end;
  Img := BestPixels;
  if Img = nil then
  begin
    AError := 'the image is not in memory (yet)';
    Exit;
  end;
  if not DecodeFits(Img.Bitmap.Width, Img.Bitmap.Height, 0, Reason) then
  begin
    AError := Reason;
    Exit;
  end;
  FullW := Img.FullWidth;
  FullH := Img.FullHeight;
  if (FullW <= 0) or (FullH <= 0) then
  begin
    FullW := Img.Bitmap.Width;
    FullH := Img.Bitmap.Height;
  end;
  OldCursor := Screen.Cursor;
  Screen.Cursor := crHourGlass;
  try
    ABitmap := BuildTurnedCopy(Img, FRenderer.View.Angle, AMap, FullW, FullH);
  finally
    Screen.Cursor := OldCursor;
  end;
  AImageName := FCurrentImage.Key.FileName;
  AQuick := Img.Quality < qlFull;
  if FShowingPaste then
  begin
    ASourceName := FScratchPrefix;
    AFolder := '';
  end
  else
  begin
    ASourceName := ItemBaseName(AImageName);
    AFolder := ItemDirectory(AImageName);
  end;
  { A pasted or derived image, or a folder that is gone: the save folder. }
  if (AFolder = '') or not DirectoryExists(AFolder) then
    AFolder := FConfig.SaveDirectory;
  Result := True;
end;

procedure TMView.ApplyFiltersToCopy;
var
  Img, Copied: IDecodedImage;
  Bmp: TBGRABitmap;
  FullW, FullH: Integer;
  Angle: Double;
  Key: TImageKey;
  Reason, SourceName, Suffix, Note, LayerName, BurnName: string;
  OldCursor: TCursor;
  BurnIn: Boolean;
  Map: TBurnInMap;
  ParentW, ParentH: Integer;
begin
  if not CanApplyFilters then
  begin
    ShowStatus('apply filters: no filter is set, the image is not turned, and nothing is measured',
      3000);
    Exit;
  end;
  Img := BestPixels;
  if Img = nil then
  begin
    ShowStatus('apply filters: the image is not in memory (yet)', 4000);
    Exit;
  end;
  if not DecodeFits(Img.Bitmap.Width, Img.Bitmap.Height, 0, Reason) then
  begin
    ShowStatus('apply filters: ' + Reason, 6000);
    Exit;
  end;
  FullW := Img.FullWidth;
  FullH := Img.FullHeight;
  if (FullW <= 0) or (FullH <= 0) then
  begin
    FullW := Img.Bitmap.Width;
    FullH := Img.Bitmap.Height;
  end;

  Angle := FRenderer.View.Angle;
  ParentW := FullW;
  ParentH := FullH;
  { The layers know the image by the name it is shown under. }
  LayerName := FCurrentImage.Key.FileName;
  BurnIn := OverlayCanBurnIn(LayerName);
  BurnName := '';
  { A large image takes a second or so (every pixel). }
  OldCursor := Screen.Cursor;
  Screen.Cursor := crHourGlass;
  try
    Bmp := BuildTurnedCopy(Img, Angle, Map, FullW, FullH);
    { Last: the edition's layers (the measuring line) upright on the
      finished copy, as on screen (Day 26, user). }
    if BurnIn then
    begin
      Map.Width := Bmp.Width;
      Map.Height := Bmp.Height;
      { An edition's layer failing costs its drawing, not the copy. }
      try
        BurnName := OverlayBurnIn(Bmp, LayerName, Map);
      except
        BurnName := '';
      end;
      Bmp.InvalidateBitmap;
    end;
  finally
    Screen.Cursor := OldCursor;
  end;

  if FShowingPaste then
    SourceName := FScratchPrefix
  else
    SourceName := ItemBaseName(FCurrentImage.Key.FileName);
  Suffix := FilterSuffix(FFilters);
  if Angle <> 0 then
    Suffix := Suffix + Format('_rot%d', [Round(Angle)]);
  if BurnIn then
  begin
    if BurnName = '' then
      BurnName := 'measured';
    Suffix := Suffix + '_' + BurnName;
  end;
  Key.FileName := SourceName + Suffix;
  Key.FileSize := 0;
  Key.FileTime := Now;
  Copied := TDecodedImage.Create(Key, qlFull, Bmp, nil, 0, 0, FullW, FullH);
  { Its scale: the parent's, turned with it (Day 26). }
  NoteDerivedImage(Key.FileName, LayerName, 'copy', ParentW, ParentH, 1, 1, Angle);
  Note := '';
  if Img.Quality < qlFull then
    Note := '  (from the quick view: the full image wasn''t loaded yet)';
  { The copy has the filters in its pixels: shown without them (Auto
    ends; locked filters come back with the next file). }
  if FAutoOn then
  begin
    FAutoOn := False;
    if Assigned(FFilterPanel) then
      FFilterPanel.AutoOn := False;
  end;
  PushImageUndo(Copied, 'Filters applied to ' + SourceName + ' (' + Copy(Suffix, 2, MaxInt) + ')'
    + Note, SourceName + Suffix, False);
  ShowScratch(Copied, 'Filters applied to ' + SourceName + ' (' + Copy(Suffix, 2, MaxInt) + ')'
    + Note, SourceName + Suffix);
  if FFiltersLocked then
  begin
    FRestoreFilters := FFilters;
    FRestorePending := True;
  end;
  SetFilters(NeutralFilters);
  { The copy has the turn in its pixels: shown unturned. }
  if BurnIn then
    ShowStatus('measurement burned into a copy (with the filters and rotation): Save image or '
      + 'the sort panel writes it', 6000)
  else if Angle <> 0 then
    ShowStatus('filters and rotation applied to a copy (shown unfiltered and upright now): '
      + 'Save image or the sort panel writes it', 6000)
  else
    ShowStatus('filters applied to a copy (shown unfiltered now): Save image or the sort panel '
      + 'writes it', 6000);
  UpdateInfo;
  Refresh;
end;

{ The mouse over the filter panel: True = taken. A press on it is kept
  until the button goes up (a drag along a row may leave the panel). }
{ 1.4: the drag's newest point applied (see FFilterMoveQueued). }
procedure TMView.ApplyFilterMove;
var
  F: TFilterSettings;
  Section: TPanelSection;
  LocalRow, AX: Integer;
begin
  FFilterMoveQueued := False;
  if (FFilterPanel = nil) or not FFilterPress then
    Exit;
  AX := FFilterMoveX;
  F := FFilters;
  if FFilterPanel.Dragging and FFilterPanel.DragTo(AX, F) then
    UserFilters(F);
  { A section's slider (1.3): relative, as the filters; a click alone
    changes nothing. }
  if (FFilterExtraDrag >= 0) and (AX <> FFilterExtraDragX)
    and PanelSectionAt(FFilterExtraDrag, Section, LocalRow) then
    try
      Section.SetSliderPos(LocalRow, FFilterExtraDragPos
        + (AX - FFilterExtraDragX) / FFilterPanel.BarWidth);
    except
    end;
end;

procedure TMView.AsyncFilterMove(AData: PtrInt);
begin
  { Already applied (by the release) or the drag is over: nothing. }
  if FFilterMoveQueued then
    ApplyFilterMove;
end;

function TMView.HandleFilterMouse(AKind: TOverlayMouseKind; AButton: TOverlayButton;
  AX, AY, AWheel: Integer; AButtonDown, ADouble: Boolean): Boolean;
var
  Hit: TFilterHit;
  F: TFilterSettings;
  Notches: Double;
  ExtraRow, LocalRow: Integer;
  Section: TPanelSection;
begin
  Result := False;
  if FFilterPanel = nil then
    Exit;
  case AKind of
    omMove:
      begin
        if FFilterPanel.NoteMouse(AX, AY, AButtonDown, NowMs) then
          UpdateFilterPanel;
        if FFilterPress then
        begin
          Result := True;
          { 1.4: only the newest point counts; applied after the motion
            events already waiting (one filter pass and one panel
            picture per round, not per event). }
          FFilterMoveX := AX;
          FFilterMoveY := AY;
          if not FFilterMoveQueued then
          begin
            FFilterMoveQueued := True;
            Application.QueueAsyncCall(@AsyncFilterMove, 0);
          end;
        end;
      end;

    omLeave:
      begin
        FFilterPanel.MouseGone(NowMs);
        if FFilterPanel.Visible then
          UpdateFilterPanel;
      end;

    omWheel:
      if FFilterPanel.Contains(AX, AY) then
      begin
        Result := True;
        Hit := FFilterPanel.HitTest(AX, AY);
        if (Hit.Part = fpExtra) and (AWheel <> 0)
          and PanelSectionAt(Hit.Extra, Section, LocalRow) then
        begin
          Notches := AWheel / 120;
          if Abs(Notches) < 1 then
            Notches := Sign(AWheel);
          try
            if Section.RowKind(LocalRow) = srkSlider then
              Section.Wheel(LocalRow, Notches);
          except
          end;
        end
        else if (Hit.Part = fpRow) and (AWheel <> 0) then
        begin
          { Wheel up (away) = more. }
          Notches := AWheel / 120;
          if Abs(Notches) < 1 then
            Notches := Sign(AWheel);
          F := FFilters;
          StepFilter(F, Hit.Kind, Notches);
          if not SameFilters(F, FFilters) then
            UserFilters(F);
        end;
      end;

    omDown:
      if FFilterPanel.Contains(AX, AY) then
      begin
        Result := True;
        FFilterPress := True;
        FFilterExtraPress := -1;
        FFilterExtraDrag := -1;
        Hit := FFilterPanel.HitTest(AX, AY);
        { The edition's rows (M3b): any button, acted on at the release.
          1.3: a slider is dragged (double-click: its start value); an
          on / off box leaves out the second click of a double-click. }
        if Hit.Part = fpExtra then
        begin
          if PanelSectionAt(Hit.Extra, Section, LocalRow) then
            try
              case Section.RowKind(LocalRow) of
                srkSlider:
                  begin
                    if ADouble then
                      Section.ResetRow(LocalRow)
                    else if AButton = obLeft then
                    begin
                      FFilterExtraDrag := Hit.Extra;
                      FFilterExtraDragX := AX;
                      FFilterExtraDragPos := Section.SliderPos(LocalRow);
                    end;
                    Exit;
                  end;
                srkToggle:
                  if ADouble then
                    Exit;
              end;
            except
              Exit;
            end;
          FFilterExtraPress := Hit.Extra;
          Exit;
        end;
        if AButton <> obLeft then
          Exit;
        F := FFilters;
        case Hit.Part of
          fpRow:
            if IsToggleFilter(Hit.Kind) then
            begin
              { Invert, Mirror: click = on / off (the second click of a
                double-click doesn't switch it back). }
              if not ADouble then
              begin
                SetFilter(F, Hit.Kind, 1 - GetFilter(F, Hit.Kind));
                UserFilters(F);
              end;
            end
            else if ADouble then
            begin
              { Double-click: this filter back to neutral. }
              SetFilter(F, Hit.Kind, FilterNeutral(Hit.Kind));
              UserFilters(F);
            end
            else
              FFilterPanel.BeginDrag(Hit.Kind, AX);
          fpReset:
            UserFilters(NeutralFilters);
          fpAuto:
            { Click: once; double-click: for every image on / off. }
            if ADouble then
              SetAutoOn(not FAutoOn)
            else
              ApplyAuto(True);
          fpLock:
            SetFiltersLocked(not FFiltersLocked, Format('panel click at %d, %d', [AX, AY]));
          fpPin:
            begin
              FFilterPanel.Pinned := not FFilterPanel.Pinned;
              FConfig.FilterPinned := FFilterPanel.Pinned;
              FConfig.SaveFilters;
              UpdateFilterPanel;
            end;
        end;
      end;

    omUp:
      if FFilterPress then
      begin
        Result := True;
        { The last point of the drag first (1.4). }
        if FFilterMoveQueued then
          ApplyFilterMove;
        FFilterPress := False;
        FFilterPanel.EndDrag;
        FFilterExtraDrag := -1;
        { An edition's row: clicked if released where it was pressed. }
        if FFilterExtraPress >= 0 then
        begin
          ExtraRow := FFilterExtraPress;
          FFilterExtraPress := -1;
          Hit := FFilterPanel.HitTest(AX, AY);
          if (Hit.Part = fpExtra) and (Hit.Extra = ExtraRow) and Assigned(FSurface)
            and PanelSectionAt(ExtraRow, Section, LocalRow) then
            try
              Section.Click(LocalRow, AButton, FSurface.ClientToScreen(Point(AX, AY)));
            except
              { An edition's fault never reaches the viewer. }
            end;
        end;
        UpdateFilterPanel;
      end;
  end;
end;

procedure TMView.ShowNote(const AText: string; ADurationMs: Double);
begin
  ShowStatus(AText, ADurationMs);
end;

procedure TMView.CombineGifs(ASize: TGifJoinSize);
const
  PauseMs = 500;
  NoteMs = 8000;
var
  Left, Right, Folder, Base, Output: string;
  InfoL, InfoR: TGifInfo;
  N: Integer;

  function Animated(const AFile: string; out AInfo: TGifInfo): Boolean;
  begin
    Result := SameText(ExtractFileExt(AFile), '.gif') and FileExists(AFile)
      and ReadGifInfo(AFile, AInfo) and (AInfo.Frames >= 2);
  end;


begin
  if FGifThread <> nil then
  begin
    ShowStatus('Combine GIFs: still combining the last two (Esc: cancel)', 4000);
    Exit;
  end;
  if (FileManager = nil) or not FileManager.PanelItems(Left, Right) then
  begin
    ShowStatus('Combine GIFs: ' + FMName + ' is not running', NoteMs);
    Exit;
  end;
  if (Left = '') or (Right = '') then
  begin
    ShowStatus('Combine GIFs: cancelled - put ' + FMName + '''s cursor on an animated GIF '
      + 'in each panel', NoteMs);
    Exit;
  end;
  if not Animated(Left, InfoL) then
  begin
    ShowStatus('Combine GIFs: cancelled - ' + ExtractFileName(Left)
      + ' (left) is not an animated GIF', NoteMs);
    Exit;
  end;
  if not Animated(Right, InfoR) then
  begin
    ShowStatus('Combine GIFs: cancelled - ' + ExtractFileName(Right)
      + ' (right) is not an animated GIF', NoteMs);
    Exit;
  end;
  if SameText(ExpandFileName(Left), ExpandFileName(Right)) or SameFileContent(Left, Right) then
  begin
    ShowStatus('Combine GIFs: cancelled - the two GIFs are the same', NoteMs);
    Exit;
  end;
  { Into the folder shown here (where the GIFs usually are). }
  Folder := '';
  if FNavigator.HasCurrentImage then
    Folder := FolderOnDisk;
  if (Folder = '') or not DirectoryExists(Folder) then
  begin
    ShowStatus('Combine GIFs: cancelled - no folder open here to save into', NoteMs);
    Exit;
  end;
  Folder := IncludeTrailingPathDelimiter(Folder);
  Base := ChangeFileExt(ExtractFileName(Left), '') + '_' + ChangeFileExt(ExtractFileName(Right), '');
  Output := Folder + Base + '.gif';
  N := 1;
  while FileExists(Output) do
  begin
    Output := Folder + Base + '_' + IntToStr(N) + '.gif';
    Inc(N);
  end;
  { 1.3 (user: "Scaled to largest GIF" hung the program): the joining
    runs on a thread; PollGifJoin shows how far it is and the result. }
  FGifJoinL := InfoL;
  FGifJoinR := InfoR;
  FGifJoinSize := ASize;
  FGifJoinNoteMs := 0;
  FGifThread := TGifJoinThread.Create(Left, Right, Output, PauseMs, ASize);
  if ASize = gjScaleToLarger then
    ShowStatus('Combine GIFs: scaling ...', 0)
  else
    ShowStatus('Combine GIFs: joining ...', 0);
end;

{ The delivery pump: the GIFs being combined (1.3) - how far, and when
  done the note and the new GIF on screen. }
procedure TMView.PollGifJoin;
const
  NoteMs = 8000;
var
  T: TGifJoinThread;
  Output: string;

  { The size of the larger picture (by area; equal: the left one), which
    the other one is scaled to fit. }
  function LargerGifSize(const A, B: TGifInfo): string;
  begin
    if Int64(A.Width) * A.Height >= Int64(B.Width) * B.Height then
      Result := Format('%d x %d', [A.Width, A.Height])
    else
      Result := Format('%d x %d', [B.Width, B.Height]);
  end;

begin
  if FGifThread = nil then
    Exit;
  T := TGifJoinThread(FGifThread);
  if not T.Finished then
  begin
    if (T.Frames > 0) and (NowMs - FGifJoinNoteMs >= 250) then
    begin
      FGifJoinNoteMs := NowMs;
      ShowStatus(Format('Combine GIFs: scaling frame %d / %d ...   (Esc: cancel)',
        [T.Done + 1, T.Frames]), 0);
    end;
    Exit;
  end;
  FGifThread := nil;
  T.WaitFor;
  Output := T.Output;
  if not T.Ok then
  begin
    if T.Error = 'Cancelled' then
      ShowStatus('Combine GIFs: cancelled', 4000)
    else
      ShowStatus('Combine GIFs: failed - ' + T.Error, NoteMs);
    T.Free;
    Exit;
  end;
  T.Free;
  if (FGifJoinSize = gjScaleToLarger) and ((FGifJoinL.Width <> FGifJoinR.Width)
    or (FGifJoinL.Height <> FGifJoinR.Height)) then
    ShowStatus(Format('Combined: %s  (%d + %d frames; scaled to %s)', [ExtractFileName(Output),
      FGifJoinL.Frames, FGifJoinR.Frames, LargerGifSize(FGifJoinL, FGifJoinR)]), NoteMs)
  else
    ShowStatus(Format('Combined: %s  (%d + %d frames)', [ExtractFileName(Output),
      FGifJoinL.Frames, FGifJoinR.Frames]), NoteMs);
  OpenMedia(Output);
end;

{ Esc, or the viewer closing: a combining under way stops (the half
  file is not left). True if one was running. }
function TMView.StopGifJoin(AWait: Boolean): Boolean;
begin
  Result := FGifThread <> nil;
  if not Result then
    Exit;
  TGifJoinThread(FGifThread).CancelWanted := True;
  if AWait then
  begin
    FGifThread.WaitFor;
    FreeAndNil(FGifThread);
  end;
end;

function TMView.FileJobsBusy: Boolean;
begin
  Result := Assigned(FMover) and FMover.Busy;
end;

function TMView.SortStartFolder(ASlot: Integer): string;
var
  Candidate: string;
begin
  Result := '';
  if (ASlot >= 0) and (ASlot < FConfig.SortFolders.Count) then
  begin
    Candidate := FConfig.SortFolders.Slot(ASlot).Folder;
    if DirectoryExists(Candidate) then
      Exit(Candidate);
  end;
  { Sort folders are usually side by side: next to the last one chosen. }
  if FConfig.SortFolders.Recent.Count > 0 then
  begin
    Candidate := ExtractFileDir(ExcludeTrailingPathDelimiter(FConfig.SortFolders.Recent[0]));
    if (Candidate <> '') and DirectoryExists(Candidate) then
      Exit(Candidate);
  end;
  if FNavigator.HasCurrentImage then
  begin
    Candidate := ExtractFileDir(ExcludeTrailingPathDelimiter(FolderOnDisk));
    if (Candidate <> '') and DirectoryExists(Candidate) then
      Exit(Candidate);
  end;
  Result := ExcludeTrailingPathDelimiter(UserDocumentsDirectory);
end;

{ ---- Icons (Phase G, G1 stage 2) ---------------------------------------- }

const
  IconReloadMs = 3000;           { opening the panel reads the icon folder again after this }
  IconSizes: array[0..6] of Integer = (16, 24, 32, 48, 64, 128, 256);

function IsFullPath(const APath: string): Boolean;
begin
  Result := ExtractFileDrive(APath) <> '';
  {$IFDEF UNIX}
  Result := Result or ((APath <> '') and (APath[1] = '/'));   { 1.4 }
  {$ENDIF}
end;

function TMView.SlotIconFile(ASlot: Integer): string;
begin
  Result := '';
  if (ASlot < 0) or (ASlot >= FConfig.SortFolders.Count) then
    Exit;
  Result := SlotIconFileOf(FConfig.SortFolders.Slot(ASlot));
end;

function TMView.SlotRecordIcon(const ASlot: TSortSlot; ASize: Integer): TBGRABitmap;
begin
  Result := nil;
  if (FIcons = nil) or not FIcons.Loaded then
    Exit;
  Result := FIcons.Bitmap(SlotIconFileOf(ASlot), ASize);
end;

function TMView.SlotIconFileOf(const ASlot: TSortSlot): string;
var
  Slot: TSortSlot;
  Base: string;
begin
  Result := '';
  Slot := ASlot;
  if Slot.Icon = '-' then
    Exit;
  if Slot.Icon <> '' then
  begin
    if IsFullPath(Slot.Icon) then
      Result := Slot.Icon
    else
      Result := FConfig.IconFilesFolder + Slot.Icon;
    Exit;
  end;
  { By name: Good.ico (or .png) for ...\Good. }
  if FIcons = nil then
    Exit;
  Base := FConfig.IconFilesFolder + IconBaseName(Slot.Folder);
  if FIcons.Has(Base + '.ico') then
    Result := Base + '.ico'
  else if FIcons.Has(Base + '.png') then
    Result := Base + '.png';
end;

procedure TMView.RequestIcons(AForce: Boolean);
var
  Extra, Folders: TStringList;
  I, L, J: Integer;
  Slot: TSortSlot;
  Base: string;
  Slots: TSortSlots;

  { Every icon a slot may show is read by name. }
  procedure AddIconsOf(const ASlot: TSortSlot);
  begin
    if ASlot.Icon = '-' then
      Exit;
    if ASlot.Icon <> '' then
    begin
      if IsFullPath(ASlot.Icon) then
        Extra.Add(ASlot.Icon)
      else
        Extra.Add(FConfig.IconFilesFolder + ASlot.Icon);
    end
    else
    begin
      Base := FConfig.IconFilesFolder + IconBaseName(ASlot.Folder);
      Extra.Add(Base + '.ico');
      Extra.Add(Base + '.png');
    end;
  end;

begin
  if FIcons = nil then
    Exit;
  if (not AForce) and FIcons.Loaded and (FIcons.LoadedAgoMs(NowMs) < IconReloadMs) then
    Exit;
  Extra := TStringList.Create;
  Folders := TStringList.Create;
  try
    for I := 0 to FConfig.SortFolders.Count - 1 do
    begin
      Slot := FConfig.SortFolders.Slot(I);
      Folders.Add(Slot.Folder);
      { Every icon a slot may show is read by name (Dec 15 2026, user: a
        new folder icon didn't show - the icon folder's listing is read
        only so far). See SlotIconFile. }
      AddIconsOf(Slot);
    end;
    { The other lists' too, for the list overview (Dec 15 2026). }
    Extra.Sorted := True;
    Extra.Duplicates := dupIgnore;
    for L := 0 to FConfig.SortFolders.ListCount - 1 do
      if (L <> FConfig.SortFolders.ListIndex) or FConfig.SortFolders.Rapid then
      begin
        Slots := FConfig.SortFolders.ListSlots(L);
        for J := 0 to High(Slots) do
          AddIconsOf(Slots[J]);
      end;
    FIcons.Load(FConfig.IconFilesFolder, Extra, Folders, NowMs);
  finally
    Extra.Free;
    Folders.Free;
  end;
end;

procedure TMView.ReloadIcons;
begin
  RequestIcons(True);
end;

procedure TMView.HandleIconsChanged(Sender: TObject);
begin
  if Assigned(FOnSortListsChanged) then
    FOnSortListsChanged(Self);
  if FPanel = nil then
    Exit;
  FPanel.Changed;
  UpdatePanel;
end;

procedure TMView.HandleOverlayLayerChanged(Sender: TObject);
begin
  { The edition's panel rows may have changed too (a calibration chosen). }
  if (FFilterPanel <> nil) and FFilterPanel.ExtrasChanged then
    UpdateFilterPanel;
  Refresh;
end;

function TMView.HandleLayerMouse(AKind: TOverlayMouseKind; AButton: TOverlayButton;
  AX, AY, AWheel: Integer): Boolean;
var
  LayerIndex: Integer;
  Layer: TOverlayLayer;
begin
  Result := False;
  if OverlayLayerCount = 0 then
    Exit;
  { A release goes to the layer that took the press, wherever it is, and
    to no other (a press the panel took is the panel's). }
  if AKind = omUp then
  begin
    if FLayerCapture = nil then
      Exit;
    Layer := TOverlayLayer(FLayerCapture);
    FLayerCapture := nil;
    try
      Result := Layer.HandleMouse(FRenderer, AKind, AButton, AX, AY, AWheel);
    except
      Result := True;
    end;
    Exit;
  end;
  { Over the open sort panel the panel has the mouse; a layer still
    hears that the mouse left. }
  if (AKind <> omLeave) and FPanel.Contains(AX, AY) then
    Exit;
  for LayerIndex := 0 to OverlayLayerCount - 1 do
  begin
    Layer := OverlayLayer(LayerIndex);
    if Layer = nil then
      Continue;
    try
      if Layer.HandleMouse(FRenderer, AKind, AButton, AX, AY, AWheel) then
      begin
        if AKind = omDown then
          FLayerCapture := Layer;
        Exit(True);
      end;
    except
      { A layer's fault never reaches the mouse language. }
    end;
  end;
end;

function TMView.PanelSlotIcon(ASlot, ASize: Integer): TBGRABitmap;
begin
  Result := nil;
  if (FIcons = nil) or not FIcons.Loaded then
    Exit;
  Result := FIcons.Bitmap(SlotIconFile(ASlot), ASize);
end;

{ The large preview beside the panel (user, Day 24): the icon at its own
  size, at least IconPreviewMin (a small icon is shown enlarged), at most
  AMaxSize; nil if the slot has no icon. }
function TMView.PanelSlotPreview(ASlot, AMaxSize: Integer; out ACaption: string): TBGRABitmap;
const
  IconPreviewMin = 128;
var
  Path: string;
  Native, Size: Integer;
begin
  Result := nil;
  ACaption := '';
  if (FIcons = nil) or not FIcons.Loaded then
    Exit;
  Path := SlotIconFile(ASlot);
  if (Path = '') or not FIcons.Has(Path) then
    Exit;
  Native := FIcons.NativeSize(Path);
  Size := Min(Max(Native, IconPreviewMin), AMaxSize);
  Result := FIcons.Bitmap(Path, Size);
  if Result = nil then
    Exit;
  { The picture alone, no caption (user, Day 24). }
end;

function TMView.PanelSlotMissing(ASlot: Integer): Boolean;
begin
  Result := Assigned(FIcons) and (ASlot >= 0) and (ASlot < FConfig.SortFolders.Count)
    and FIcons.FolderMissing(FConfig.SortFolders.Slot(ASlot).Folder);
end;

{ ---- Containers in the side panel (M2c, the microscopy edition) ---- }

type
  { A container image's thumbnails: as made (Small, Large) and scaled to
    the size last asked for. }
  TThumbPair = class
  public
    Small, Large: TBGRABitmap;
    SmallFit, LargeFit: TBGRABitmap;
    SmallFitSize, LargeFitSize: Integer;
    destructor Destroy; override;
  end;

destructor TThumbPair.Destroy;
begin
  Small.Free;
  Large.Free;
  SmallFit.Free;
  LargeFit.Free;
  inherited Destroy;
end;

{ ABitmap fitted into ASize x ASize: ABitmap itself if it fits, else a
  copy kept in AFit (made again when ASize changes). }
function FittedThumb(ABitmap: TBGRABitmap; ASize: Integer; var AFit: TBGRABitmap;
  var AFitSize: Integer): TBGRABitmap;
var
  W, H: Integer;
begin
  Result := ABitmap;
  if (ABitmap = nil) or (ASize <= 0) then
    Exit;
  if (ABitmap.Width <= ASize) and (ABitmap.Height <= ASize) then
    Exit;
  if (AFit = nil) or (AFitSize <> ASize) then
  begin
    FreeAndNil(AFit);
    FitSize(ABitmap.Width, ABitmap.Height, ASize, ASize, W, H);
    AFit := ShrinkToSize(ABitmap, Max(1, W), Max(1, H));
    AFitSize := ASize;
  end;
  Result := AFit;
end;

{ The panel's container group (user, Day 25): only the container the
  wheel is in, on top of the panel, opened there (its images listed); a
  click on one shows it. When the wheel leaves it, it goes. Transient:
  never pinned, never written to the ini. Asked after every step (from
  UpdateInfo); acts only when the container changes, so "back" in the
  panel stays back while the wheel walks on inside the same file. }
{ A container file's row in the side panel: a microscope's file (.lif,
  .nd2) amber, anything else violet. }
function PanelContainerItem(const APath: string): TPanelContainer;
begin
  Result.Path := APath;
  Result.Name := ExtractFileName(APath);
  if SameText(ExtractFileExt(APath), '.lif') or SameText(ExtractFileExt(APath), '.nd2') then
    Result.Kind := 0
  else
    Result.Kind := 2;
  Result.Pinned := False;
end;

{ The side panel's containers (M2c; Dec 4 2026, user): in a folder,
  every container in it (the sort buttons stay; a double-click on one
  opens it in the view); inside a container, that one, its images
  listed. }
procedure TMView.RefreshPanelContainers;
var
  Path: string;
  Items: array of TPanelContainer;
  Folder: TStringArray;
  I: Integer;
begin
  if (ContainerReaderCount = 0) or (FPanel = nil) then
    Exit;                           { MView: no containers, ever }
  Path := '';
  if FNavigator.HasCurrentImage and IsVirtualName(FNavigator.CurrentFileName) then
    Path := ContainerFileOf(FNavigator.CurrentFileName);
  { The image shown: yellow in the panel's list (user, Day 25). }
  if Path = '' then
  begin
    if FPanel.SetCurrentEntry('') and FPanel.Visible then
      UpdatePanel;
  end
  else if FShowingPaste and Assigned(FCurrentImage) and IsVirtualName(FCurrentImage.Key.FileName) then
  begin
    { A stack's frame shown (Day 26): yellow in the frames' list. }
    if FPanel.SetCurrentEntry(FCurrentImage.Key.FileName) and FPanel.Visible then
      UpdatePanel;
  end
  else if FPanel.SetCurrentEntry(FNavigator.CurrentFileName) and FPanel.Visible then
    UpdatePanel;
  Items := nil;
  if Path = '' then
  begin
    { In a folder: its containers (SetContainers ignores the same list). }
    if FPanelContainer <> '' then
    begin
      FPanelContainer := '';
      LeaveContainer;
      if FThumbCache <> nil then
        FThumbCache.Clear;
    end;
    Folder := FNavigator.FolderContainers;
    if string.Join('|', Folder) = FPanelFolderList then
      Exit;
    FPanelFolderList := string.Join('|', Folder);
    SetLength(Items, Length(Folder));
    for I := 0 to High(Folder) do
      Items[I] := PanelContainerItem(Folder[I]);
    FPanel.SetContainers(Items);
    if FPanel.Visible then
      UpdatePanel;
    Exit;
  end;
  if SameText(Path, FPanelContainer) then
    Exit;
  { Out of the old one: its list and thumbnails go. }
  if FPanelContainer <> '' then
  begin
    FPanelContainer := '';
    LeaveContainer;
    if FThumbCache <> nil then
      FThumbCache.Clear;
  end;
  { Into a new one: on top of the panel, and open there. }
  FPanelContainer := Path;
  FPanelFolderList := #0;           { the folder's list, again when back }
  SetLength(Items, 1);
  Items[0] := PanelContainerItem(Path);
  FPanel.SetContainers(Items);
  EnterContainer(0);
end;

{ Out of the opened container (Dec 4 2026): back to its folder, on its
  item ("back" in the side panel). }
procedure TMView.LeaveContainerInView;
var
  Path: string;
begin
  Path := '';
  if FNavigator.HasCurrentImage and IsVirtualName(FNavigator.CurrentFileName) then
    Path := ContainerFileOf(FNavigator.CurrentFileName)
  else if IsContainerName(FNavigator.CurrentDirectory) then
    Path := FNavigator.CurrentDirectory;
  if Path = '' then
  begin
    LeaveContainer;
    Exit;
  end;
  { The container with itself selected: its item in its folder. }
  OpenMedia(Path, Path);
end;

procedure TMView.OpenDroppedContainer(const AFileName: string);
begin
  if IsContainerName(AFileName) and FileExists(AFileName) then
    OpenMedia(AFileName);
end;

{ Swipe or wheel click: the container in the view (its folder, on its
  first image). }
procedure TMView.OpenContainerInView(AIndex: Integer);
begin
  if (AIndex < 0) or (AIndex >= FPanel.ContainerCount) then
    Exit;
  OpenMedia(FPanel.Container(AIndex).Path);
end;

{ Double-click: the panel lists the container's images. The list and
  the thumbnails come from a thread of their own (uContainerThumbs). }
procedure TMView.EnterContainer(AIndex: Integer);
var
  Path: string;
begin
  if (AIndex < 0) or (AIndex >= FPanel.ContainerCount) then
    Exit;
  Path := FPanel.Container(AIndex).Path;
  FFramesOf := '';
  if FThumbCache = nil then
  begin
    FThumbCache := TStringList.Create;
    FThumbCache.OwnsObjects := True;
    FThumbCache.CaseSensitive := False;
    FThumbCache.Sorted := True;
    FThumbCache.Duplicates := dupIgnore;
  end;
  { Another container: the old thumbnails go (back from a stack's frames:
    the same file, they stay). }
  if (FThumbs = nil) or not SameText(ContainerFileOf(FThumbs.Container), Path) then
    FThumbCache.Clear;
  if FThumbs = nil then
  begin
    FThumbs := TContainerThumbs.Create;
    FThumbs.OnListed := @HandleThumbsListed;
    FThumbs.OnThumb := @HandleThumbReady;
  end;
  FPanel.ShowContents(ExtractFileName(Path), []);
  FPanel.FooterText := 'reading ' + ExtractFileName(Path) + ' ...';
  FThumbs.Request(Path, Round(32 * Max(1.0, FPanelScale)), Round(256 * Max(1.0, FPanelScale)));
  if FPanel.Visible then
    UpdatePanel;
end;

{ Left double-click on a stack in the .lif's list (user, Day 25): the
  panel lists its frames, each with its thumbnail; "back" returns to the
  .lif's images. }
procedure TMView.EnterFrames(const AStack: string);
begin
  if (FThumbs = nil) or (FThumbCache = nil) or not IsVirtualName(AStack) then
    Exit;
  FFramesOf := AStack;
  FPanel.ShowContents(DisplayItemName(AStack), []);
  FPanel.FooterText := 'reading ' + DisplayItemName(AStack) + ' ...';
  FThumbs.Request(AStack, Round(32 * Max(1.0, FPanelScale)), Round(256 * Max(1.0, FPanelScale)));
  if FPanel.Visible then
    UpdatePanel;
end;

{ A frame of the listed stack, shown (Day 26): read at once (one plane
  per channel), shown like a crop - Save image or the sort panel write
  it ('sample_Series009_#t03'); the wheel goes on from the stack. Its
  name stays the frame's virtual name, so the stack's scale measures
  it. }
procedure TMView.ShowContainerFrame(AEntry: Integer);
var
  Name, Error, Title: string;
  W, H: Integer;
  RGBA: TBytes;
  Bmp: TBGRABitmap;
  Key: TImageKey;
  Img: IDecodedImage;
  OldCursor: TCursor;
  Ok: Boolean;
begin
  if (AEntry < 0) or (AEntry >= FPanel.EntryCount) then
    Exit;
  Name := FPanel.Entry(AEntry).VirtualName;
  OldCursor := Screen.Cursor;
  Screen.Cursor := crHourGlass;
  try
    Ok := DecodeContainerEntry(Name, nil, W, H, RGBA, Error) and (W > 0) and (H > 0);
  finally
    Screen.Cursor := OldCursor;
  end;
  if not Ok then
  begin
    ShowStatus('could not read ' + DisplayItemName(Name) + ': ' + Error, 6000);
    Exit;
  end;
  Bmp := RGBAToBitmap(RGBA, W, H);
  RGBA := nil;
  Key.FileName := Name;
  Key.FileSize := 0;
  Key.FileTime := Now;
  Img := TDecodedImage.Create(Key, qlFull, Bmp, nil, 0, 0, W, H);
  Title := DisplayItemName(FFramesOf) + ' › ' + FPanel.Entry(AEntry).Name;
  ShowScratch(Img, Title, ItemBaseName(Name));
  UpdateInfo;
  Refresh;
end;

const
  { Stack playback (Day 26): the frames held at most this much (larger:
    shrunk to fit); a frame of a time series shown about this long
    (faster than real time, never slower); a depth stack's frames. }
  StackPlayBudget = Int64(512) * 1024 * 1024;
  StackPlayTargetMs = 200;
  StackPlayDepthMs = 150;

procedure TMView.CancelStackLoad;
var
  I: Integer;
begin
  if Assigned(FPlayTimer) then
    FPlayTimer.Enabled := False;
  for I := 0 to High(FPlayFrames) do
    FPlayFrames[I].Free;
  FPlayFrames := nil;
  FPlayNames := nil;
  FPlayTimes := nil;
  FPlayStack := '';
end;

{ Right double-click on a stack: its usable frames read (one per tick),
  then played in the view; again (or while reading): stopped, the stack
  shown as before. }
procedure TMView.PlayStack(const AStack: string);
var
  Entries: TContainerEntryArray;
  I: Integer;
begin
  if (FPlayStack <> '') and SameText(FPlayStack, AStack) then
  begin
    CancelStackLoad;
    ShowStatus('playing cancelled', 2000);
    Exit;
  end;
  if FShowingPaste and Assigned(FAnimImage) and SameText(FPlayingStack, AStack)
    and SameText(FAnimImage.Key.FileName, AStack) then
  begin
    FPlayingStack := '';
    StopAnimation;
    ShowCurrent;
    Exit;
  end;
  CancelStackLoad;
  if not ListContainerEntries(AStack, Entries) or (Length(Entries) < 2) then
  begin
    ShowStatus('nothing to play in ' + DisplayItemName(AStack), 4000);
    Exit;
  end;
  FPlayStack := AStack;
  if FNavigator.HasCurrentImage then
    FPlayStartCurrent := FNavigator.CurrentFileName
  else
    FPlayStartCurrent := '';
  SetLength(FPlayNames, Length(Entries));
  SetLength(FPlayTimes, Length(Entries));
  for I := 0 to High(Entries) do
  begin
    FPlayNames[I] := MakeVirtualName(ContainerFileOf(AStack), Entries[I].Id);
    FPlayTimes[I] := Entries[I].Time;
  end;
  SetLength(FPlayFrames, 0);
  FPlayIndex := 0;
  FPlayScale := 1;
  if FPlayTimer = nil then
  begin
    FPlayTimer := TTimer.Create(nil);
    FPlayTimer.Enabled := False;
    FPlayTimer.Interval := 1;
    FPlayTimer.OnTimer := @HandlePlayTimer;
  end;
  FPlayTimer.Enabled := True;
  ShowStatus(Format('reading %d frames of %s ...', [Length(FPlayNames), DisplayItemName(AStack)]), 0);
end;

{ One frame per tick. }
procedure TMView.HandlePlayTimer(Sender: TObject);
var
  W, H, NW, NH: Integer;
  RGBA: TBytes;
  Error: string;
  Bmp, Small: TBGRABitmap;
  Bytes: Double;
begin
  FPlayTimer.Enabled := False;
  if FPlayStack = '' then
    Exit;
  { Moved on meanwhile (another image): not played. }
  if FNavigator.HasCurrentImage and not SameText(FNavigator.CurrentFileName, FPlayStartCurrent) then
  begin
    CancelStackLoad;
    ShowStatus('', 0);
    Exit;
  end;
  if not DecodeContainerEntry(FPlayNames[FPlayIndex], nil, W, H, RGBA, Error)
    or (W <= 0) or (H <= 0) then
  begin
    ShowStatus('could not read ' + DisplayItemName(FPlayNames[FPlayIndex]) + ': ' + Error, 6000);
    CancelStackLoad;
    Exit;
  end;
  Bmp := nil;
  try
  Bmp := RGBAToBitmap(RGBA, W, H);
  RGBA := nil;
  if FPlayIndex = 0 then
  begin
    FPlayFullW := W;
    FPlayFullH := H;
    { All frames in memory: shrunk when they wouldn't fit the budget
      (the view's size is what is played; the scale stays right: the
      original size is kept). }
    Bytes := Double(W) * H * 4 * Length(FPlayNames);
    if Bytes > StackPlayBudget then
      FPlayScale := Sqrt(StackPlayBudget / Bytes)
    else
      FPlayScale := 1;
  end;
  if FPlayScale < 1 then
  begin
    NW := Max(1, Round(FPlayFullW * FPlayScale));
    NH := Max(1, Round(FPlayFullH * FPlayScale));
    Small := ShrinkToSize(Bmp, NW, NH);
    Bmp.Free;
    Bmp := Small;
  end
  else if (W <> FPlayFullW) or (H <> FPlayFullH) then
  begin
    { A frame of another size (never in a .lif stack): fitted. }
    Small := Bmp.Resample(FPlayFullW, FPlayFullH, rmFineResample) as TBGRABitmap;
    Bmp.Free;
    Bmp := Small;
  end;
  SetLength(FPlayFrames, Length(FPlayFrames) + 1);
  FPlayFrames[High(FPlayFrames)] := Bmp;
  except
    on E: Exception do
    begin
      { Out of memory, or a picture that can't be made: not played. }
      Bmp.Free;
      ShowStatus('could not play ' + DisplayItemName(FPlayStack) + ': ' + E.Message, 6000);
      CancelStackLoad;
      Exit;
    end;
  end;
  Inc(FPlayIndex);
  if FPlayIndex >= Length(FPlayNames) then
    FinishStackLoad
  else
  begin
    ShowStatus(Format('reading frames %d / %d of %s ...', [FPlayIndex, Length(FPlayNames),
      DisplayItemName(FPlayStack)]), 0);
    FPlayTimer.Enabled := True;
  end;
end;

{ All frames read: the delays (a time series at its pace, sped up to
  about StackPlayTargetMs per frame; a depth stack StackPlayDepthMs),
  then shown as an animation, like a crop (its name is the stack's: its
  scale measures it). }
procedure TMView.FinishStackLoad;
var
  Delays: array of Integer;
  Steps: array of Double;
  I, N, J: Integer;
  Median, Speed, T: Double;
  Timed: Boolean;
  Anim: TBitmapListAnimation;
  Key: TImageKey;
  Img: IDecodedImage;
  First: TBGRABitmap;
  Title, Stack: string;
begin
  N := Length(FPlayFrames);
  SetLength(Delays, N);
  Timed := N >= 2;
  for I := 0 to N - 1 do
    if FPlayTimes[I] < 0 then
      Timed := False;
  for I := 1 to N - 1 do
    if Timed and (FPlayTimes[I] <= FPlayTimes[I - 1]) then
      Timed := False;
  Speed := 1;
  if Timed then
  begin
    { The median step (sorted copy). }
    SetLength(Steps, N - 1);
    for I := 1 to N - 1 do
      Steps[I - 1] := FPlayTimes[I] - FPlayTimes[I - 1];
    for I := 1 to High(Steps) do
    begin
      T := Steps[I];
      J := I - 1;
      while (J >= 0) and (Steps[J] > T) do
      begin
        Steps[J + 1] := Steps[J];
        Dec(J);
      end;
      Steps[J + 1] := T;
    end;
    Median := Steps[Length(Steps) div 2];
    Speed := Max(1.0, Median * 1000 / StackPlayTargetMs);
    for I := 0 to N - 2 do
      Delays[I] := EnsureRange(Round((FPlayTimes[I + 1] - FPlayTimes[I]) * 1000 / Speed), 20, 5000);
    Delays[N - 1] := EnsureRange(Round(Median * 1000 / Speed), 20, 5000);
  end
  else
    for I := 0 to N - 1 do
      Delays[I] := StackPlayDepthMs;
  Title := Format('%s › playing %d frames', [DisplayItemName(FPlayStack), N]);
  if Timed and (Speed > 1.05) then
    Title := Title + Format(' (%.0fx real time)', [Speed])
  else if Timed then
    Title := Title + ' (real time)';
  if FPlayScale < 1 then
    Title := Title + ' - shrunk to fit in memory';
  First := FPlayFrames[0].Duplicate as TBGRABitmap;
  Anim := TBitmapListAnimation.Create(FPlayFrames, Delays, '');
  { The frames are the animation's now. }
  FPlayFrames := nil;
  Stack := FPlayStack;
  Key.FileName := Stack;
  Key.FileSize := 0;
  Key.FileTime := Now;
  Img := TDecodedImage.Create(Key, qlFull, First, nil, 0, 0, FPlayFullW, FPlayFullH, Anim);
  CancelStackLoad;
  FPlayingStack := Stack;
  ShowStatus('', 0);
  FKeepFilters := True;
  try
    ShowScratch(Img, Title, ItemBaseName(Stack) + '_play');
  finally
    FKeepFilters := False;
  end;
  UpdateInfo;
  Refresh;
end;

{ The reader's note on an image inside a container (one kept: the info
  line asks often). An empty answer is asked again next time (the reader
  answers '' while its file is busy elsewhere, rather than wait). }
function TMView.ItemNote(const AName: string): string;
begin
  { A container's item in its folder (Dec 4 2026). }
  if IsContainerName(AName) then
    Exit('double-click: open it');
  if not IsVirtualName(AName) then
    Exit('');
  if (AName <> FNoteName) or (FNoteText = '') then
  begin
    FNoteName := AName;
    FNoteText := ContainerEntryNote(AName);
  end;
  Result := FNoteText;
end;

procedure TMView.LeaveContainer;
begin
  FFramesOf := '';
  if FThumbs <> nil then
    FThumbs.Cancel;
  FPanel.ShowSlots;
  { Its own notes go; the last action's line (undo) stays. }
  if (Copy(FPanel.FooterText, 1, 8) = 'reading ') or (Copy(FPanel.FooterText, 1, 10) = 'no images ') then
    FPanel.FooterText := '';
  if FPanel.Visible then
    UpdatePanel;
end;

procedure TMView.HandleThumbsListed(const AContainer: string; const AEntries: TContainerEntryArray);
var
  Items: array of TPanelEntry;
  I: Integer;
begin
  if FPanel.Mode <> pmContents then
    Exit;
  SetLength(Items, Length(AEntries));
  for I := 0 to High(AEntries) do
  begin
    Items[I].Name := AEntries[I].Name;
    { The entries' ids are the container file's (a stack's frames too). }
    Items[I].VirtualName := MakeVirtualName(ContainerFileOf(AContainer), AEntries[I].Id);
    Items[I].Frames := AEntries[I].Frames;
  end;
  FPanel.ShowContents(DisplayItemName(AContainer), Items);
  if Length(Items) = 0 then
    FPanel.FooterText := 'no images in ' + DisplayItemName(AContainer)
  else
    FPanel.FooterText := '';
  if FPanel.Visible then
    UpdatePanel;
end;

procedure TMView.HandleThumbReady(const AVirtualName: string; ASmall, ALarge: TBGRABitmap);
var
  Pair: TThumbPair;
  Index: Integer;
begin
  if FThumbCache = nil then
  begin
    ASmall.Free;
    ALarge.Free;
    Exit;
  end;
  Index := FThumbCache.IndexOf(AVirtualName);
  if Index >= 0 then
    FThumbCache.Delete(Index);
  Pair := TThumbPair.Create;
  Pair.Small := ASmall;
  Pair.Large := ALarge;
  FThumbCache.AddObject(AVirtualName, Pair);
  if FPanel.Mode = pmContents then
  begin
    FPanel.ThumbsChanged;
    if FPanel.Visible then
      UpdatePanel;
  end;
end;

function TMView.PanelEntryThumb(AEntry, ASize: Integer): TBGRABitmap;
var
  Index: Integer;
  Pair: TThumbPair;
begin
  Result := nil;
  if (FThumbCache = nil) or (AEntry < 0) or (AEntry >= FPanel.EntryCount) then
    Exit;
  Index := FThumbCache.IndexOf(FPanel.Entry(AEntry).VirtualName);
  if Index < 0 then
    Exit;
  Pair := TThumbPair(FThumbCache.Objects[Index]);
  Result := FittedThumb(Pair.Small, ASize, Pair.SmallFit, Pair.SmallFitSize);
end;

{ The microscope's details of an entry (user, Day 26), from the
  edition's metadata reader (the .lif's description: pixel size, stack,
  channels, system, objective, zoom, pinhole, scan, detectors, time);
  one kept, the panel draws often. Nothing in MView (no readers). }
function TMView.PanelEntryDetails(AEntry: Integer): TStringArray;
var
  Name: string;
  Meta: TImageMetadata;
begin
  Result := nil;
  if (AEntry < 0) or (AEntry >= FPanel.EntryCount) then
    Exit;
  Name := FPanel.Entry(AEntry).VirtualName;
  if Name <> FDetailsName then
  begin
    FDetailsName := Name;
    FDetailsLines := nil;
    if (MetadataReaderCount > 0) and ReadImageMetadata(Name, Meta) then
      FDetailsLines := Copy(Meta.Lines);
  end;
  Result := FDetailsLines;
end;

function TMView.PanelEntryPreview(AEntry, AMaxSize: Integer; out ACaption: string): TBGRABitmap;
var
  Index: Integer;
  Pair: TThumbPair;
  Name: string;
begin
  Result := nil;
  ACaption := '';
  if (AEntry < 0) or (AEntry >= FPanel.EntryCount) then
    Exit;
  Name := FPanel.Entry(AEntry).VirtualName;
  ACaption := FPanel.Entry(AEntry).Name;
  if FThumbCache <> nil then
  begin
    Index := FThumbCache.IndexOf(Name);
    if Index >= 0 then
    begin
      Pair := TThumbPair(FThumbCache.Objects[Index]);
      Result := FittedThumb(Pair.Large, AMaxSize, Pair.LargeFit, Pair.LargeFitSize);
      Exit;
    end;
  end;
  { Not made yet: this one next. }
  if FThumbs <> nil then
    FThumbs.Prefer(Name);
end;


function TMView.CanMakeIcon: Boolean;
begin
  Result := ImageToSave <> nil;
end;

procedure TMView.MakeIconFromImage;
var
  Img: IDecodedImage;
  Src, Square, Sized: TBGRABitmap;
  FullW, FullH, ViewW, ViewH, BX, BY, BS, I: Integer;
  CX, CY, Side, X1, Y1, Scale, FX, FY: Double;
  Sel: TImageRect;
  CXs, CYs: array[0..3] of Double;
  Pictures: array of TBytes;
  Pixels: TIconPixels;
  P: PBGRAPixel;
  PX, PY: Integer;
  Ico: TMemoryStream;
  Job: TFileJob;
  Name, FromWhere: string;
begin
  Img := ImageToSave;
  if (Img = nil) or (Img.Bitmap = nil) or (Img.Bitmap.Width <= 0) then
  begin
    ShowStatus('make icon: no image to make it from', 4000);
    Exit;
  end;
  Src := Img.Bitmap;
  FullW := Img.FullWidth;
  FullH := Img.FullHeight;
  if (FullW <= 0) or (FullH <= 0) then
  begin
    FullW := Src.Width;
    FullH := Src.Height;
  end;

  { The square, in original pixels: the selection's middle, or the
    middle of the view; as large as the selection's shorter side, or the
    view's. }
  if CanCrop then
  begin
    Sel := FRenderer.Selection;
    CX := (Sel.X0 + Sel.X1) / 2;
    CY := (Sel.Y0 + Sel.Y1) / 2;
    Side := Min(Sel.X1 - Sel.X0, Sel.Y1 - Sel.Y0);
    { Upright on a turned image (Day 26): its middle in the image's own
      pixels (the icon's square stays in the image's axes). }
    if (Abs(Sel.Angle) >= 1e-9) and FRenderer.SelectionImageCorners(Sel, CXs, CYs) then
    begin
      CX := (CXs[0] + CXs[1] + CXs[2] + CXs[3]) / 4;
      CY := (CYs[0] + CYs[1] + CYs[2] + CYs[3]) / 4;
    end;
    FromWhere := 'the selection';
  end
  else
  begin
    ViewW := FPreviewWidth;
    ViewH := FPreviewHeight;
    if Assigned(FSurface) and (FSurface.ClientWidth > 0) and (FSurface.ClientHeight > 0) then
    begin
      ViewW := FSurface.ClientWidth;
      ViewH := FSurface.ClientHeight;
    end;
    if FRenderer.ScreenToImage(ViewW / 2, ViewH / 2, CX, CY)
      and FRenderer.ScreenToImage(ViewW / 2 + 100, ViewH / 2, X1, Y1) then
    begin
      Scale := Hypot(X1 - CX, Y1 - CY) / 100;    { original pixels per screen pixel }
      Side := Min(ViewW, ViewH) * Scale;
    end
    else
    begin
      CX := FullW / 2;
      CY := FullH / 2;
      Side := Min(FullW, FullH);
    end;
    FromWhere := 'the middle of the screen';
  end;
  if (Side < 1) or (Side > Min(FullW, FullH)) then
    Side := Min(FullW, FullH);
  CX := EnsureRange(CX, Side / 2, FullW - Side / 2);
  CY := EnsureRange(CY, Side / 2, FullH - Side / 2);

  { Original pixels -> pixels of the bitmap in memory (a quick view is
    smaller). }
  FX := Src.Width / FullW;
  FY := Src.Height / FullH;
  BS := Max(1, Min(Round(Side * Min(FX, FY)), Min(Src.Width, Src.Height)));
  BX := EnsureRange(Round((CX - Side / 2) * FX), 0, Src.Width - BS);
  BY := EnsureRange(Round((CY - Side / 2) * FY), 0, Src.Height - BS);

  Square := nil;
  Ico := nil;
  try
    Square := Src.GetPart(Rect(BX, BY, BX + BS, BY + BS)) as TBGRABitmap;
    SetLength(Pictures, Length(IconSizes));
    for I := 0 to High(IconSizes) do
    begin
      Sized := Square.Resample(IconSizes[I], IconSizes[I], rmFineResample) as TBGRABitmap;
      try
        Pixels.Width := Sized.Width;
        Pixels.Height := Sized.Height;
        SetLength(Pixels.Data, Sized.Width * Sized.Height);
        for PY := 0 to Sized.Height - 1 do
        begin
          P := Sized.ScanLine[PY];
          for PX := 0 to Sized.Width - 1 do
          begin
            Pixels.Data[PY * Sized.Width + PX] := (LongWord(P^.alpha) shl 24)
              or (LongWord(P^.red) shl 16) or (LongWord(P^.green) shl 8) or P^.blue;
            Inc(P);
          end;
        end;
        { 1.1: old-style DIBs up to 128 px, a PNG with alpha for 256 px
          (Windows refuses PNG entries without an alpha channel). }
        if IconSizes[I] >= 256 then
          Pictures[I] := IconPngEntry(Pixels)
        else
          Pictures[I] := IconDibEntry(Pixels);
      finally
        Sized.Free;
      end;
    end;
    Ico := TMemoryStream.Create;
    WriteIconFile(Ico, Pictures, IconSizes);

    if FNavigator.HasCurrentImage then
      Name := IconBaseName(ExcludeTrailingPathDelimiter(FolderOnDisk))
    else
      Name := 'icon';
    Job := Default(TFileJob);
    Job.Action := faWrite;
    Job.Kind := fjIcon;
    Job.TargetDir := ExcludeTrailingPathDelimiter(FConfig.IconFilesFolder);
    Job.TargetName := Name + '.ico';
    Job.CreateTarget := True;
    Job.Slot := -1;
    Job.Caption := Name;
    Job.UndoOf := -1;
    if FNavigator.HasCurrentImage then
      FIconForFolder := ExcludeTrailingPathDelimiter(FolderOnDisk)
    else
      FIconForFolder := '';
    SetLength(Job.Data, Ico.Size);
    if Ico.Size > 0 then
      Move(Ico.Memory^, Job.Data[0], Ico.Size);
    QueueJob(Job);
    if Img.Quality < qlFull then
      FromWhere := FromWhere + ', from the quick view (the full image wasn''t loaded yet)';
    ShowStatus('making icon ' + Job.TargetName + ' from ' + FromWhere + ' ...', 0);
  except
    on E: Exception do
      ShowStatus('make icon: ' + E.Message, 8000);
  end;
  Square.Free;
  Ico.Free;
end;

{ UI thread: the icon file is written. }
procedure TMView.HandleIconWritten(const AResult: TFileJobResult);
var
  Status: string;
  I, Shown: Integer;
  Slot: TSortSlot;
  Reset: Boolean;
begin
  if not AResult.OK then
  begin
    FIconForFolder := '';
    ShowStatus('could not make the icon: ' + AResult.Message, 10000);
    Exit;
  end;
  { Dec 15 2026 (user: the new icon never showed): the buttons of the
    folder it was made for take it, also those that had an icon chosen
    from their menu (it would win over the one by name) or "coloured
    folder". Others of the same name that take theirs by name get it as
    before. }
  Reset := False;
  Shown := 0;
  for I := 0 to FConfig.SortFolders.Count - 1 do
  begin
    Slot := FConfig.SortFolders.Slot(I);
    { Not in Rapid Selection: its numbered buttons never show icons. }
    if (FIconForFolder <> '') and (Slot.Icon <> '') and not FConfig.SortFolders.Rapid
      and SameText(ExcludeTrailingPathDelimiter(Slot.Folder), FIconForFolder) then
    begin
      FConfig.SortFolders.SetIcon(I, '');
      Reset := True;
      Slot := FConfig.SortFolders.Slot(I);
    end;
    if (Slot.Icon = '') and SameText(IconBaseName(Slot.Folder), AResult.Job.Caption) then
      Inc(Shown);
  end;
  FIconForFolder := '';
  if Reset then
    FConfig.SaveSort;
  Status := 'icon made: ' + AResult.ResultFile;
  if AResult.RenamedTo <> '' then
    Status := Status + '   (the one before is now ' + ExtractFileName(AResult.RenamedTo) + ')';
  if Shown = 0 then
    Status := Status + '   - no button in this list shows it (add the folder to the panel)';
  ShowStatus(Status, 8000);
  RequestIcons(True);
  { The buttons that take it by name light up once it is read. }
  if Assigned(FPanel) then
    for I := 0 to FConfig.SortFolders.Count - 1 do
      if (FConfig.SortFolders.Slot(I).Icon = '')
        and SameText(IconBaseName(FConfig.SortFolders.Slot(I).Folder), AResult.Job.Caption) then
        FPanel.Flash(I, True, NowMs);
  UpdatePanel;
end;

{ ---- Sorting pasted / cropped images, paste from the settings screen (Day 21) ---- }

{ The pasted or cropped image is saved into the slot's folder as PNG
  (never over another file: _1 ...). Left click: it stays on screen;
  right click ("move"): the file shown before comes back at once. }
procedure TMView.SortScratch(ASlot: Integer; AMove: Boolean);
var
  Img: IDecodedImage;
  UmX, UmY: Double;
  Slot: TSortSlot;
  FileName: string;
begin
  Slot := FConfig.SortFolders.Slot(ASlot);
  if Assigned(FSaveThread) then
  begin
    FPanel.Flash(ASlot, False, NowMs);
    SortNote('still saving the previous image ...', 'still saving ...', 3000);
    Exit;
  end;
  Img := ImageToSave;
  if Img = nil then
  begin
    FPanel.Flash(ASlot, False, NowMs);
    SortNote('nothing to save', 'nothing to save', 3000);
    Exit;
  end;
  FileName := IncludeTrailingPathDelimiter(Slot.Folder) + FScratchPrefix + '_'
    + FormatDateTime('yyyymmdd-hhnnss', Now) + '.png';
  if PanelSlotMissing(ASlot) then
  begin
    FPanel.Flash(ASlot, False, NowMs);
    SortNote('folder not found: ' + Slot.Folder, 'folder not found', SortNoteMs);
    Exit;
  end;
  FSavingPaste := True;
  FSortSaveSlot := ASlot;
  FSortSaveImage := Img;
  FSortSaveTitle := FScratchTitle;
  FSortSavePrefix := FScratchPrefix;
  FSortSaveMove := AMove;
  SaveScale(Img, UmX, UmY);
  FSaveThread := TImageSaveThread.Create(Img, FileName, '', True, UmX, UmY);
  Inc(FJobsInFlight);        { Undo waits for it }
  FPanel.JobStarted(ASlot);
  if AMove then
  begin
    SortNote('saving the image into ' + Slot.Name + ' ...',
      'saving into ' + Slot.Name + ' ...', 0);
    { The thread holds the image: the file comes back on screen now. }
    if FNavigator.HasCurrentImage then
      ShowCurrent;
  end
  else
    SortNote('saving into ' + Slot.Name + ' ...', 'saving into ' + Slot.Name + ' ...', 0);
end;

{ PumpDeliveries: the save for a sort folder has finished. }
procedure TMView.SortScratchSaved;
var
  Slot, SavedName: string;
  E: TFileJob;
begin
  if (FSortSaveSlot >= 0) and (FSortSaveSlot < FConfig.SortFolders.Count) then
    Slot := FConfig.SortFolders.Slot(FSortSaveSlot).Name
  else
    Slot := '';
  SavedName := FSaveThread.SavedFileName;
  if FJobsInFlight > 0 then
    Dec(FJobsInFlight);
  if Assigned(FPanel) then
    FPanel.JobDone(FSortSaveSlot, SavedName <> '', NowMs);
  if SavedName <> '' then
  begin
    { Shows up if that folder is browsed; Undo moves it into the
      deleted-files folder, as for a copy. }
    FNavigator.AddFile(SavedName, 0, Now);
    E := Default(TFileJob);
    E.Action := faCopy;
    E.Kind := fjSort;
    E.Source := SavedName;
    E.Caption := Slot;
    E.Slot := FSortSaveSlot;
    AddUndo(E, SavedName);
    SortNote('saved into ' + Slot + ': ' + ExtractFileName(SavedName),
      'saved into ' + Slot + LineEnding + 'click here: undo', SortNoteMs);
  end
  else
  begin
    { A "move" that failed: the image is not lost, it comes back. }
    if FSortSaveMove and Assigned(FSortSaveImage) and not FShowingPaste then
      ShowScratch(FSortSaveImage, FSortSaveTitle, FSortSavePrefix);
    SortNote(FSaveThread.ResultText, 'failed:' + LineEnding + FSaveThread.ResultText, 10000);
  end;
  FSortSaveSlot := -1;
  FSortSaveImage := nil;
end;

procedure TMView.StartWithPaste;
begin
  { The last session behind it (opening shows "Opening ..." until the
    image is on screen). }
  if FConfig.LastDirectory <> '' then
  begin
    OpenMedia(FConfig.LastDirectory, FConfig.LastFile);
    FKeepScratch := True;
  end;
  PasteFromClipboard;
  if not FShowingPaste then
  begin
    { No image after all: the last session as usual. }
    FKeepScratch := False;
    if FConfig.LastDirectory = '' then
      ShowMessageText(EditionText(NoStartMessage));
    Exit;
  end;
  FRenderer.SetMessage('');
  Refresh;
end;

end.
