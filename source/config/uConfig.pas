unit uConfig;

{
  Unit: uConfig

  Purpose
  -------
  Reads and writes VersariteViewer.ini (formerly MView.ini; taken over
  at the first start) and provides the settings as typed
  properties. Only TConfig reads and writes the settings (spec §14);
  the settings editor (uIniEditor) edits MView.ini as text, including
  the [Mouse] ZonesEnabled line.

  Owns
  ----
  Nothing but its own fields. (A TMemIniFile lives only inside Load
  and the Save routines: read from the file's text, written back with
  uSafeFile.)

  Knows
  -----
  - The ini file name: MView.ini next to MView.exe (ParamStr(0)).
  - The string conversions of the sort mode and wrap scope (uTypes).
  - Windows only: SHGetFolderPathW (shell32.dll) for the user's
    Documents folder.

  Responsibilities
  ----------------
  - Start from built-in defaults, then read MView.ini on top of them.
    A key missing from the ini keeps its default.
  - First run (no MView.ini): write a complete ini with the defaults.
  - Keep the ini safe (1.1, a tester's ini was lost): every write goes
    through uSafeFile (a .tmp, then one replace: never half written);
    each start keeps a copy of a complete ini as MView.ini.bak; an ini
    found empty or cut short is restored from it (the damaged one kept
    as MView.ini.damaged), never silently replaced by defaults.
    TakeIniNote says so once. Cut short: no [Startup] or [Sort], no line
    end at the end, or no end line (IniEndLine, written last by every
    save) while the backup has one.
  - Validate values.
  - Write the settings back on shutdown.
  - Write only the window place (SaveWindowBounds), and the save
    folder the first time it is chosen (SaveDirectory).
  - Name the mouse profile file (MouseProfileFileName).
  - One line of help per key for the settings editor (ConfigKeyHelp).

  Does NOT
  --------
  - Load media, navigate directories or render images.
  - Read the mouse profile file (TMView, uMousePage).
  - Edit the ini as text (uIniEditor).

  Threads
  -------
  UI thread only. No locking.

  Uses (MView units)
  ------------------
  interface:      uTypes, uSortFolders
  implementation: uEdition, uSafeFile
  Libraries:      Classes, SysUtils, Graphics, IniFiles

  Used by
  -------
  uIniEditor, uMView, uMainForm

  Notes
  -----
  MView.ini lives next to MView.exe. Keys that TConfig doesn't know are
  left alone when it saves, because only the keys it writes change in
  the ini read from the file.
}

{$mode ObjFPC}{$H+}

interface

uses
  Classes,
  SysUtils,
  Graphics,
  IniFiles,
  uTypes,
  uSortFolders;

type

  { The parts of the info line (status line), [InfoLine] (user, Day 24):
    each on (1) or off (0); shown in the order of their lines in the ini. }
  TInfoItem = (iiFileName, iiDimensions, iiFolder, iiPosition, iiVideos, iiSorting,
    iiZoom, iiState, iiAnimation, iiFilters, iiMessages);
  TInfoItems = array of TInfoItem;

const
  { Their keys in [InfoLine], in the default order. }
  InfoItemKeys: array[TInfoItem] of string = ('FileName', 'Dimensions', 'Folder',
    'Position', 'Videos', 'Sorting', 'Zoom', 'State', 'Animation', 'Filters', 'Messages');

type

  TConfig = class(TObject)
  private

    { Startup }

    FOpenLastSession : Boolean;
    FLastDirectory   : string;
    FLastFile        : string;
    FStartMode       : Integer;
    FOnlyOneInstance : Boolean;

    { Window }

    FLeft            : Integer;
    FTop             : Integer;
    FWidth           : Integer;
    FHeight          : Integer;
    FTopMost         : Boolean;

    { View }

    FBackgroundColor : TColor;
    FFitMode         : TFitMode;
    FRememberZoom    : Boolean;
    FRememberRotation: Boolean;
    FShowInfo        : Boolean;
    FAutoRotate      : Boolean;
    FDiskWarning     : Boolean;
    FPanelOpacity    : Integer;
    FOverlaySolid    : Boolean;
    FOverlayColor    : string;
    FPreviewStrip    : Boolean;
    FSmallImageZoom  : Integer;

    { Navigation }

    FSortMode        : TSortMode;
    FRecursive       : Boolean;
    FWrapAround      : Boolean;
    FClimbUp         : Boolean;
    FRecurseFromRoot : Boolean;
    FGuardUnsaved    : Boolean;   { [Navigation] GuardUnsavedCopy (Day 29) }
    FWrapScope       : TWrapScope;
    FPlaceholderForBadImages: Boolean;
    FArchives        : Boolean;

    { Performance }

    FPreloadCount    : Integer;
    FPreloadBehind   : Integer;
    FDecodeThreads   : Integer;
    FUseWic          : Boolean;
    FUseWicQuickView : Boolean;
    FRefineDelayMs   : Integer;
    FCacheSizeMB     : Integer;
    FBackgroundScan  : Boolean;
    FPreviewAhead    : Integer;
    FSkimEnterMs     : Integer;
    FSkimRate        : Integer;
    FSkimExitMs      : Integer;

    { Mouse }

    FMouseProfile    : string;
    FMouseHideTime   : Integer;
    FZonesEnabled    : Boolean;
    FTutorMode       : Boolean;   { Dec 4 2026: Alt (Dec 7: tapped twice) explains the mouse }
    FEdgeWidth       : Integer;
    FZoneMenuSort    : string;    { Day 40: per zone, the context menu entry 1..5 }
    FBottomEdgeMs    : Integer;
    FTopEdgeMs       : Integer;

    { Renderer }

    FInterpolation   : TInterpolationMode;
    FUseMipMaps      : Boolean;
    FUseGPU          : Boolean;
    FZoomStepPercent : Double;

    { Debug }

    FDecodeDelayMs   : Integer;
    FShowDiagnostics : Boolean;
    FTimingLog       : Boolean;
    FSaveImageDir    : string;
    FArchiveDir      : string;     { [Directories] ArchiveDir (Dec 23 2026) }

    { Internal }

    FIniFileName     : string;

    { Sort (Phase G) }

    FSortFolders     : TSortFolders;
    FSortEdgeDelayMs : Integer;
    FSortEdgeWidth   : Integer;
    FSortPanelLines  : Integer;
    FSortPinned      : Boolean;
    FManagerTransparency: Integer;   { [Sort] manager_transparency, % }
    FDeletedFolder   : string;
    FIconFolder      : string;
    FImageFolder     : string;
    FShowDirHint     : Boolean;
    FTotalCommander  : string;
    FDoubleCommander : string;    { [Sort] DoubleCommander (1.4) }
    FDirManager      : Integer;   { [Sort] DirManager (1.4) }
    FFollowTC        : Integer;
    FShowInFM        : Integer;   { [FileManager] ShowInFileManager (1.4) }
    FDCThumbnails    : Integer;   { [FileManager] DCThumbnails (1.4, Day 40) }
    FCursorSyncMs    : Integer;   { [FileManager] CursorSyncMs (1.4, Day 40) }
    FDirPreviewFiles : Integer;
    FDirPreviewDelay : Integer;
    FDirPreviewStep  : Integer;
    FTCSlideShow     : Boolean;   { [FileManager] DirPreviewSlideShow (Day 29; 1.4: was TCSlideShowMode) }
    { [Sort] RapidFolder1 .. RapidFolder0 (1.1, user), by slot (0 = key 1
      .. 9 = key 0): as written; '' = Selection<digit>. }
    FRapidFolders    : array[0..9] of string;
    FCloseMinimizes  : Boolean;
    FSideScreens     : Integer;   { [Window] SideBySideScreens (Day 31) }

    { Filters (Phase H) }

    FFilterPinned    : Boolean;
    FAutoFilter      : Boolean;

    { Magnifier (Phase H) }

    FLensMagPercent  : Integer;
    FLensSize        : Integer;
    FLensSharpen     : Integer;
    FAimLoupe        : Boolean;   { the aiming loupe (Day 28) }
    FAimRestMs       : Integer;   { [Magnifier] AimRestMs (Day 29) }

    { Info line (Day 24) }

    FInfoFont        : string;
    FInfoFontSize    : Integer;
    FInfoAll         : TInfoItems;           { every part, in the ini's order }
    FInfoOn          : array[TInfoItem] of Boolean;

    procedure LoadDefaults;
    procedure ReadInfoLine(AIni: TCustomIniFile);
    procedure WriteDirectories(AIni: TCustomIniFile);
    procedure WriteSort(AIni: TCustomIniFile);
    procedure Validate;

  public

    constructor Create;
    destructor Destroy; override;

    procedure Load;
    procedure Save;
    { Writes only [Window] Left/Top/Width/Height (other keys, and any
      unsaved text in the settings editor, stay as they are). }
    procedure SaveWindowBounds;
    { Writes only [View] PreviewStrip (1.1). }
    procedure SavePreviewStrip;

    { Full path of MView.ini (next to MView.exe). }
    property IniFileName: string read FIniFileName;

    { Startup }

    property OpenLastSession : Boolean read FOpenLastSession;
    property LastDirectory   : string  read FLastDirectory write FLastDirectory;
    property LastFile        : string  read FLastFile write FLastFile;
    { How MView starts (Day 24, a user's request; replaces
      StartFullscreen): 0 = as before: without a file the settings
      screen, with one the viewer in a window; 1 = the viewer fullscreen,
      without a file in the last session's folder (none: the program's own
      folder); 2 = the same, side by side with Total Commander. }
    property StartMode       : Integer read FStartMode;
    { The viewer starts fullscreen (StartMode 1). }
    function StartFullscreen: Boolean;
    { Started without a file, the viewer comes first (StartMode 1, 2). }
    function StartsViewer: Boolean;
    { A second MView hands its file or folder to the one running and ends
      (user, Day 23: opening from Total Commander). }
    property OnlyOneInstance : Boolean read FOnlyOneInstance;

    { Window }

    { The window's place when not fullscreen (settings editor and
      viewer); Width = 0: not stored yet. }
    property Left            : Integer read FLeft write FLeft;
    property Top             : Integer read FTop write FTop;
    property Width           : Integer read FWidth write FWidth;
    property Height          : Integer read FHeight write FHeight;
    property TopMost         : Boolean read FTopMost;

    { View }

    property BackgroundColor : TColor  read FBackgroundColor;
    property FitMode         : TFitMode  read FFitMode write FFitMode;
    property RememberZoom    : Boolean read FRememberZoom;
    property RememberRotation: Boolean read FRememberRotation;
    property ShowInfo        : Boolean read FShowInfo write FShowInfo;
    { Turn photos upright by their EXIF orientation tag. }
    property AutoRotate      : Boolean read FAutoRotate;
    { [View] DiskWarning (Day 27): the red "drive almost full" notice. }
    property DiskWarning     : Boolean read FDiskWarning;
    { [View] PanelOpacity: the panels' background, percent (1.1). }
    property PanelOpacity    : Integer read FPanelOpacity;
    { Info and diagnostics lines on a solid black bar instead of
      straight over the image. }
    property OverlaySolid    : Boolean read FOverlaySolid;
    { Colour of the texts over the image: White, Yellow or Red. }
    property OverlayColor    : string  read FOverlayColor;
    { [View] PreviewStrip (1.1, user): the preview strip at the top is
      pinned open; written when it is switched on / off. }
    property PreviewStrip    : Boolean read FPreviewStrip write FPreviewStrip;
    { [View] SmallImageZoom (1.4, user: icons looked lost at 100 % and
      blocky filling the screen): an image smaller than this percentage
      of the window's height opens at it; 0 = off (fill the window). }
    property SmallImageZoom  : Integer read FSmallImageZoom;

    { Navigation }

    property SortMode        : TSortMode  read FSortMode write FSortMode;
    property Recursive       : Boolean    read FRecursive;
    property WrapAround      : Boolean    read FWrapAround;
    { Day 22 (user): at the end of the folder tree, browse on one level
      higher instead of wrapping around (up to one level below the
      drive). }
    property ClimbUp         : Boolean    read FClimbUp;
    { Day 24 (user): with Recursive, a drive root (C:\) is opened with its
      subfolders only if this is on; off = the root's own images only
      (a whole drive would be scanned otherwise). }
    property RecurseFromRoot : Boolean    read FRecurseFromRoot;
    { [Navigation] GuardUnsavedCopy (Day 29, user): an unsaved crop, paste
      or copy is not left by the first step to the next image (the wheel
      turned by accident); a second step after a short pause leaves it. }
    property GuardUnsavedCopy: Boolean    read FGuardUnsaved;
    property WrapScope       : TWrapScope read FWrapScope;
    property PlaceholderForBadImages: Boolean read FPlaceholderForBadImages;
    { [Navigation] Archives (1.1): .zip / .cbz browsed like folders. }
    property Archives: Boolean read FArchives;

    { Performance }

    { Images preloaded ahead in the direction of travel, and behind. }
    property PreloadCount    : Integer read FPreloadCount;
    property PreloadBehind   : Integer read FPreloadBehind;
    { Decode worker threads; 0 = automatic (cores - 1, 1..4). }
    property DecodeThreads   : Integer read FDecodeThreads;
    { Full-size JPEGs with the Windows Imaging Component. }
    property UseWic          : Boolean read FUseWic;
    { Quick views of JPEGs scaled inside the WIC codec. }
    property UseWicQuickView : Boolean read FUseWicQuickView;
    { The full-size version of the current image is decoded only after
      it has been shown this long (or at once on zoom in / 100 %).
      0 = at once. }
    property RefineDelayMs   : Integer read FRefineDelayMs;
    { Image cache budget; 0 = automatic (25 % of RAM, 256..4096 MB). }
    property CacheSizeMB     : Integer read FCacheSizeMB;
    property BackgroundScan  : Boolean read FBackgroundScan;
    { Embedded thumbnails (Preview quality) read ahead of the current
      image, in the direction of travel. 0 = none. }
    property PreviewAhead    : Integer read FPreviewAhead;
    { Skim mode (spec §6): an average of SkimRate images per second or
      more over the last SkimEnterMs switches to previews only;
      SkimExitMs without navigation switches back. }
    property SkimEnterMs     : Integer read FSkimEnterMs;
    property SkimRate        : Integer read FSkimRate;
    property SkimExitMs      : Integer read FSkimExitMs;

    { Mouse }

    property MouseProfile    : string  read FMouseProfile;
    property MouseHideTime   : Integer read FMouseHideTime;
    { The zones of the mouse profile; off = only [Anywhere] counts. }
    property ZonesEnabled    : Boolean read FZonesEnabled;
    { Tutor mode (Dec 4 2026, user): a double tap on Alt (Dec 7 2026)
      shows what the mouse does where it is. [Mouse] TutorMode=0 switches
      it off. }
    property TutorMode       : Boolean read FTutorMode;
    { [Mouse] EdgeWidth / BottomEdgeMs / TopEdgeMs (Day 27, testers): the
      mouse resting at the bottom edge (zones off) switches zoom mode,
      at the top edge it opens the preview strip; 0 ms = off. }
    property EdgeWidth       : Integer read FEdgeWidth;
    { Day 40 (user): a zone set to "context menu" browses in the order last
      picked from the context menu there. AZone: 0..3 (top left, top right,
      bottom left, bottom right). }
    function ZoneMenuSort(AZone: Integer): TSortMode;
    procedure SetZoneMenuSort(AZone: Integer; AMode: TSortMode);
    property BottomEdgeMs    : Integer read FBottomEdgeMs;
    property TopEdgeMs       : Integer read FTopEdgeMs;

    { Renderer }

    property Interpolation   : TInterpolationMode  read FInterpolation write FInterpolation;
    property UseMipMaps      : Boolean read FUseMipMaps;
    { Draw with OpenGL (spec §8.5); 0 = always the CPU renderer. }
    property UseGPU          : Boolean read FUseGPU;
    property ZoomStepPercent : Double read FZoomStepPercent;

    { Debug }

    { Every decode waits this long first. Only for testing how MView
      behaves with slow files. 0 = off. }
    property DecodeDelayMs   : Integer read FDecodeDelayMs;

    { The diagnostics line (spec §12). Stored as ShowFPS. }
    property ShowDiagnostics : Boolean read FShowDiagnostics write FShowDiagnostics;

    { Append one line per displayed image to timing.csv next to
      MView.exe. }
    property TimingLog       : Boolean read FTimingLog;
    { Where "Save image" (context menu) writes its PNG files. '' = not
      chosen yet: SaveDirectory then picks the Documents folder. }
    property SaveImageDirectory: string read FSaveImageDir;
    { Archive mode (Dec 23 2026): where its numbered folders are made;
      default the Pictures folder. }
    property ArchiveDir: string read FArchiveDir;

    { The folder for saved images, with a trailing delimiter. The first
      time nothing is set, the user's Documents folder, which is then
      written to MView.ini (only that key). }
    function SaveDirectory: string;
    { The mouse profile file: MouseProfile, next to MView.ini unless it
      has a folder of its own. }
    function MouseProfileFileName: string;

    { Sort (Phase G, [Sort]) }

    { The sort panel's folders (slots, recent folders). Changed by the
      viewer; SaveSort writes them. }
    property SortFolders     : TSortFolders read FSortFolders;
    { ms the mouse rests at the right edge until the sort panel opens;
      0 = never (the menu and the SortPanel command still open it). }
    property SortEdgeDelayMs : Integer read FSortEdgeDelayMs;
    { How close to the right edge the mouse must rest, in pixels at 96
      dpi (scaled for the screen). A window's edge is hard to hit
      exactly (user, Day 21): 12 by default. }
    property SortEdgeWidth   : Integer read FSortEdgeWidth;
    { [Sort] PanelLines (Day 27, testers): the rows the sort panel is laid
      out for (larger rows, the wheel scrolls the rest); 0 = elastic. }
    property SortPanelLines  : Integer read FSortPanelLines;
    { The panel's pin: stays open after a copy / move. }
    property SortPinned      : Boolean read FSortPinned write FSortPinned;
    { The folder lists window: percent see-through, 0..80 (Dec 16 2026). }
    property ManagerTransparency: Integer read FManagerTransparency write FManagerTransparency;
    { Where "Delete" moves files. '' = <Documents>\MView deleted files. }
    property DeletedFolder   : string read FDeletedFolder;
    { Where the slot icons are. '' = the icons folder next to MView.exe. }
    property IconFolder      : string read FIconFolder;
    { [Sort] DefaultImageFolder (Day 27): where Rapid Selection's folders
      are; empty in the file = the user's Pictures folder (written back). }
    property ImageFolder     : string read FImageFolder;
    { [Sort] ShowDirectoryHint (Day 27, user): the panel's hints in the
      middle of the view (a new list, Rapid selection); default off. }
    property ShowDirectoryHint: Boolean read FShowDirHint;
    { TOTALCMD64.EXE for "side by side"; '' = find it (registry). }
    property TotalCommander  : string read FTotalCommander;
    { [Sort] DoubleCommander (1.4): doublecmd(.exe); '' = find it. }
    property DoubleCommander : string read FDoubleCommander;
    { [Sort] DirManager (1.4, user): the file manager VersariteViewer works
      with, 0 = Double Commander (default), 1 = Total Commander (Windows
      only). Taken at the start (uFileManager.SelectFileManager). }
    property DirManager      : Integer read FDirManager;
    { Dec 4 2026: chosen from the menu when none is (each program has its
      own: the Lab's ini doesn't know VV's choice). Written with Save;
      it takes effect at the next start. }
    procedure SetDirManager(AValue: Integer);
    { The configured program of the file manager in use. }
    function FileManagerProgram: string;
    { [Sort] ShowInFileManager (1.4, user): a click on a sort button
      shows its folder in the file manager (Double Commander): 0 = no,
      1 = its other (inactive) panel (default), 2 = its active panel. }
    property ShowInFileManager: Integer read FShowInFM;
    { [FileManager] DCThumbnails (1.4, user): Double Commander's thumbnail
      view switched on once when a freshly started one connects: 0 = no
      (default), 1 = its inactive panel, 2 = its active panel. }
    property DCThumbnails: Integer read FDCThumbnails;
    { [FileManager] CursorSyncMs (1.4, user): following Double Commander,
      the image VV shows goes under its cursor once it has stayed this
      long (no skimming); 0 = never, else 100..3000. Default 300 (was 700). }
    property CursorSyncMs: Integer read FCursorSyncMs;
    { [FileManager] FollowDirManager (Day 23; 1.4: was FollowTotalCommander),
      the file manager in use: 0 = no, 1 = its active panel's
      folder, 2 = and the file under its cursor. }
    property FollowTotalCommander: Integer read FFollowTC write FFollowTC;
    { Total Commander dir preview (1.1): the folder under its cursor plays
      its first DirPreviewFiles images (0 = all), each DirPreviewDelayMs. }
    property DirPreviewFiles: Integer read FDirPreviewFiles;
    property DirPreviewDelayMs: Integer read FDirPreviewDelay;
    { [Sort] DirPreviewStepMs (1.1, user): how much the commands
      DirPreviewLonger / DirPreviewShorter change DirPreviewDelayMs
      (default 100). }
    property DirPreviewStepMs: Integer read FDirPreviewStep;
    { [FileManager] DirPreviewSlideShow (Day 29, user): 1 = the dir preview keeps
      playing with VersariteViewer in front (a slide show, until the dir
      preview is switched off); 0 = it waits while VersariteViewer has the
      focus (default). The command SlideShowMode switches it (SaveSort
      writes it). }
    property TCSlideShowMode: Boolean read FTCSlideShow write FTCSlideShow;
    { DirPreviewDelayMs changed by a command (kept in 0 .. 60000; 0 =
      paused (Day 31, user); the caller saves it with SaveSort). }
    procedure SetDirPreviewDelayMs(AMs: Integer);
    { Rapid sorting's folder for slot ASlot (0 = key 1 .. 9 = key 0),
      without trailing delimiter: [Sort] RapidFolder<digit> - a full path,
      or a name in DefaultImageFolder; empty = Selection<digit> there. }
    function RapidFolder(ASlot: Integer): string;
    { [Window] CloseButtonMinimizes (1.1, testers): 1 = the window's X
      button (and Alt+F4) sends the window to the taskbar; Exit in the
      menu (or the mouse profile's Exit) still ends VersariteViewer. }
    property CloseButtonMinimizes: Boolean read FCloseMinimizes;
    { [Window] SideBySideScreens (Day 31, user): "Side by side with
      Total Commander" with a second screen: 0 = both on one screen, in
      halves (default, as before); 1 = Total Commander goes to another
      screen, VersariteViewer stays as it is; 2 = VersariteViewer goes to
      another screen, Total Commander stays. Window sizes are kept. With
      one screen: halves. }
    property SideBySideScreens: Integer read FSideScreens;

    { The folder "Delete" moves to, without trailing delimiter. }
    function DeletedFilesFolder: string;
    { The icon folder, with trailing delimiter. }
    function IconFilesFolder: string;
    { Writes only the [Sort] section (slots, recent folders, pin); other
      keys, and unsaved text in the settings editor, stay as they are. }
    procedure SaveSort;

    { Filters (Phase H, [Filters]) }

    { The filter panel's pin (left edge): stays open. }
    property FilterPinned    : Boolean read FFilterPinned write FFilterPinned;
    { Writes only [Filters] Pinned. }
    procedure SaveFilters;
    { Auto black / white point for every image from the start (user,
      Day 22: "incredible ... it could be a default setting"). }
    property AutoFilter      : Boolean read FAutoFilter;

    { Magnifier (Phase H, [Magnifier]): how it was left (written on
      exit). Magnification in percent of the screen (300 = 3 x), size =
      the lens' diameter in px, sharpen 0 off, 1 low, 2 high. }
    property LensMagPercent  : Integer read FLensMagPercent write FLensMagPercent;
    property LensSize        : Integer read FLensSize write FLensSize;
    property LensSharpen     : Integer read FLensSharpen write FLensSharpen;
    { [Magnifier] AimLoupe (Day 28, user): the small lens that appears
      when the mouse rests while a frame, a measuring line or a scale
      bar is placed; 0 = never. }
    property AimLoupe        : Boolean read FAimLoupe write FAimLoupe;
    { [Magnifier] AimRestMs (Day 29, user): how long the mouse rests until
      the aiming loupe shows (default 500, 100 .. 3000). }
    property AimRestMs       : Integer read FAimRestMs;

    { Info line ([InfoLine], Day 24) }

    { The parts shown, in their order (the ini's lines; =0 left out). }
    function InfoItems: TInfoItems;
    { The info line's font: '' = the standard one; size in points, 0 =
      the standard size. }
    property InfoFont        : string read FInfoFont;
    property InfoFontSize    : Integer read FInfoFontSize;

  end;

{ One line of help for a key, for the settings editor. '' if the key
  is unknown. ASection without brackets. }
function ConfigKeyHelp(const ASection, AKey: string): string;

{ The user's Documents folder, with a trailing delimiter (also when it
  was moved). The fallback when the save folder can't be used. }
function UserDocumentsDirectory: string;
{ The user's Pictures folder, with a trailing delimiter (Day 27). }
function UserPicturesDirectory: string;

{ What happened to a damaged ini at the start ('' = nothing); cleared
  by the call (shown once: the viewer's info line, or the settings
  screen). }
function TakeIniNote: string;
{ The note is a warning (a damaged ini), not news (settings taken over). }
function IniNoteWarns: Boolean;


implementation

uses
  Math,
  uEdition,
  uFileManager,
  uSafeFile;

const

  { Sections }
  SEC_STARTUP     = 'Startup';
  SEC_WINDOW      = 'Window';
  SEC_VIEW        = 'View';
  SEC_NAVIGATION  = 'Navigation';
  SEC_PERFORMANCE = 'Performance';
  SEC_MOUSE       = 'Mouse';
  SEC_RENDERER    = 'Renderer';
  SEC_DEBUG       = 'Debug';

  { Keys }
  KEY_OPEN_LAST_SESSION = 'OpenLastSession';
  KEY_LAST_DIRECTORY    = 'LastDirectory';
  KEY_LAST_FILE         = 'LastFile';
  KEY_START_FULLSCREEN  = 'StartFullscreen';   { before Day 24; read once, then removed }
  KEY_START_MODE        = 'Mode';
  KEY_ONLY_ONE_INSTANCE = 'OnlyOneInstance';
  KEY_LEFT              = 'Left';
  KEY_TOP               = 'Top';
  KEY_WIDTH             = 'Width';
  KEY_HEIGHT            = 'Height';
  KEY_SHOW_INFO         = 'ShowInfo';
  KEY_AUTO_ROTATE       = 'AutoRotate';
  KEY_DISK_WARNING      = 'DiskWarning';
  KEY_PANEL_OPACITY     = 'PanelOpacity';
  KEY_OVERLAY_SOLID     = 'OverlaySolid';
  KEY_OVERLAY_COLOR     = 'OverlayColor';
  KEY_PREVIEW_STRIP     = 'PreviewStrip';
  KEY_SMALL_IMAGE_ZOOM  = 'SmallImageZoom';
  KEY_ZONES_ENABLED     = 'ZonesEnabled';
  KEY_EDGE_WIDTH        = 'EdgeWidth';
  KEY_ZONE_MENU_SORT    = 'ZoneMenuSort';
  { Context menu entry 3 (by name, A - Z) in every zone. }
  DefaultZoneMenuSort   = '3333';
  KEY_BOTTOM_EDGE_MS    = 'BottomEdgeMs';
  KEY_TOP_EDGE_MS       = 'TopEdgeMs';
  KEY_TUTOR_MODE        = 'TutorMode';
  KEY_SORT_MODE         = 'SortMode';
  KEY_RECURSIVE         = 'Recursive';
  KEY_WRAP_AROUND       = 'WrapAround';
  KEY_WRAP_SCOPE        = 'WrapScope';
  KEY_PLACEHOLDER       = 'PlaceholderForBadImages';
  KEY_ARCHIVES          = 'Archives';
  KEY_CLIMB_UP          = 'ClimbUp';
  KEY_RECURSE_FROM_ROOT = 'RecurseFromDriveRoot';
  KEY_GUARD_UNSAVED     = 'GuardUnsavedCopy';
  KEY_PRELOAD_COUNT     = 'PreloadCount';
  KEY_PRELOAD_BEHIND    = 'PreloadBehind';
  KEY_DECODE_THREADS    = 'DecodeThreads';
  KEY_USE_WIC           = 'UseWIC';
  KEY_USE_WIC_QUICK     = 'UseWICQuickView';
  KEY_REFINE_DELAY      = 'RefineDelayMs';
  KEY_CACHE_SIZE_MB     = 'CacheSizeMB';
  KEY_BACKGROUND_SCAN   = 'BackgroundScan';
  KEY_PREVIEW_AHEAD     = 'PreviewAhead';
  KEY_SKIM_ENTER        = 'SkimEnterMs';
  KEY_SKIM_RATE         = 'SkimRate';
  KEY_SKIM_EXIT         = 'SkimExitMs';
  KEY_MOUSE_PROFILE     = 'Profile';
  KEY_MOUSE_HIDE_TIME   = 'MouseCursorHideTime';
  KEY_USE_MIPMAPS       = 'UseMipMaps';
  KEY_USE_GPU           = 'UseGPU';
  KEY_ZOOM_STEP         = 'ZoomStepPercent';
  KEY_DECODE_DELAY      = 'DecodeDelayMs';
  KEY_SHOW_FPS          = 'ShowFPS';
  KEY_TIMING_LOG        = 'TimingLog';
  KEY_SAVE_IMAGE_DIR    = 'SaveImageDirectory';   { before Dec 23 2026, in [Debug] }
  { Dec 23 2026 (user): the folders and programs in one section at the
    top of the ini: [Directories] DoubleCommander, TotalCommander,
    DeletedFolder, IconFolder, DefaultImageFolder, DebugImageDirectory
    (was [Debug] SaveImageDirectory), ArchiveDir (Archive mode). An older
    ini's keys are read where they were and moved at the next write. }
  DirectoriesSection    = 'Directories';
  KEY_DEBUG_IMAGE_DIR   = 'DebugImageDirectory';
  KEY_ARCHIVE_DIR       = 'ArchiveDir';

const
  KEY_SORT_EDGE_DELAY   = 'EdgeDelayMs';
  KEY_SORT_EDGE_WIDTH   = 'EdgeWidth';
  KEY_SORT_PANEL_LINES  = 'PanelLines';
  KEY_SORT_PINNED       = 'Pinned';
  { [Sort] (Dec 16 2026, user's key name): how see-through the folder
    lists window is, in percent (0 = opaque). }
  KEY_MANAGER_TRANSPARENCY = 'manager_transparency';
  KEY_DELETED_FOLDER    = 'DeletedFolder';
  KEY_ICON_FOLDER       = 'IconFolder';
  KEY_IMAGE_FOLDER      = 'DefaultImageFolder';
  KEY_SHOW_DIR_HINT     = 'ShowDirectoryHint';
  KEY_TOTAL_COMMANDER   = 'TotalCommander';
  KEY_DOUBLE_COMMANDER  = 'DoubleCommander';
  KEY_DIR_MANAGER       = 'DirManager';
  KEY_FOLLOW_TC         = 'FollowDirManager';       { 1.4 (user); before: FollowTotalCommander }
  KEY_FOLLOW_TC_OLD     = 'FollowTotalCommander';
  KEY_SHOW_IN_FM        = 'ShowInFileManager';
  KEY_DC_THUMBNAILS     = 'DCThumbnails';
  KEY_CURSOR_SYNC       = 'CursorSyncMs';
  KEY_DIR_PREVIEW_FILES = 'DirPreviewFiles';
  KEY_DIR_PREVIEW_DELAY = 'DirPreviewDelayMs';
  KEY_DIR_PREVIEW_STEP  = 'DirPreviewStepMs';
  KEY_TC_SLIDE_SHOW     = 'DirPreviewSlideShow';    { 1.4; before: TCSlideShowMode }
  KEY_TC_SLIDE_SHOW_OLD = 'TCSlideShowMode';
  { 1.4 (user, Day 39): the file manager's keys in a section of their
    own, high up in the ini (before: in [Sort]; read from there while an
    older ini has them, moved at the next write). }
  FileManagerSection    = 'FileManager';
  KEY_RAPID_FOLDER      = 'RapidFolder';        { + the digit: RapidFolder1 .. RapidFolder0 }
  KEY_CLOSE_MINIMIZES   = 'CloseButtonMinimizes';
  KEY_SIDE_SCREENS      = 'SideBySideScreens';
  SEC_FILTERS           = 'Filters';
  KEY_FILTER_PINNED     = 'Pinned';
  KEY_AUTO_FILTER       = 'AutoFilter';
  SEC_INFOLINE          = 'InfoLine';
  KEY_INFO_FONT         = 'Font';
  KEY_INFO_FONT_SIZE    = 'FontSize';
  SEC_MAGNIFIER         = 'Magnifier';
  KEY_LENS_MAG          = 'MagnificationPercent';
  KEY_LENS_SIZE         = 'Size';
  KEY_LENS_SHARPEN      = 'Sharpen';
  KEY_AIM_LOUPE         = 'AimLoupe';
  KEY_AIM_REST          = 'AimRestMs';

var
  IniNote: string;
  IniNoteWarning: Boolean = True;

function IniNoteWarns: Boolean;
begin
  Result := IniNoteWarning;
end;

function TakeIniNote: string;
begin
  Result := IniNote;
  IniNote := '';
end;

{ Where a file manager key is read from: [FileManager], or [Sort] in an
  ini from before 1.4. }
function FMSection(AIni: TCustomIniFile; const AKey: string): string;
begin
  if AIni.ValueExists(FileManagerSection, AKey) then
    Result := FileManagerSection
  else
    Result := SortSection;
end;

{ A renamed key (1.4): its new name, else its old name ([FileManager] or
  [Sort]); ADefault if neither is there. }
function ReadRenamed(AIni: TCustomIniFile; const ANew, AOld, ADefault: string): string;
begin
  if AIni.ValueExists(FileManagerSection, ANew) then
    Result := AIni.ReadString(FileManagerSection, ANew, ADefault)
  else
    Result := AIni.ReadString(FMSection(AIni, AOld), AOld, ADefault);
end;

{ Dec 23 2026: a folder / program key from [Directories]; an older ini's
  from where it was ([Sort], [FileManager], [Debug]). }
function ReadDirKey(AIni: TCustomIniFile; const AKey, AOldSection, AOldKey, ADefault: string): string;
begin
  if AIni.ValueExists(DirectoriesSection, AKey) then
    Result := AIni.ReadString(DirectoriesSection, AKey, ADefault)
  else
    Result := AIni.ReadString(AOldSection, AOldKey, ADefault);
end;

{ 1.4 (user, Day 39): the ini in a fixed order, the same at every write.
  Sections (Dec 23 2026, user): [Directories], [Startup], [FileManager],
  [Window], [View], [Navigation], [Filters], [Magnifier], [InfoLine],
  [Mouse], [Renderer], [Performance], then any other (an edition's own,
  one VV doesn't know) as they were, [Debug], and last [Sort] with
  [DirList1] ... [DirListN] (before: [Sort] after [Navigation]). Keys: [FileManager]
  and [Sort] in the order below (any other key after them, as it was);
  the other sections as written (their order is Save's, or the user's:
  [InfoLine]). Blank lines between sections; comments in the file are
  not kept (VV writes none). }
procedure TidyIni(AIni: TMemIniFile);
const
  FirstSections: array[0..5] of string = (
    DirectoriesSection, 'Startup', FileManagerSection, 'Window', 'View', 'Navigation');
  MiddleSections: array[0..5] of string = (
    'Filters', 'Magnifier', 'InfoLine', 'Mouse', 'Renderer', 'Performance');
  LastSections: array[0..0] of string = ('Debug');
  { [Directories] (Dec 23 2026): programs, then the folders. }
  DirectoryKeys: array[0..6] of string = (
    KEY_DOUBLE_COMMANDER, KEY_TOTAL_COMMANDER, KEY_DELETED_FOLDER, KEY_ICON_FOLDER,
    KEY_IMAGE_FOLDER, KEY_DEBUG_IMAGE_DIR, KEY_ARCHIVE_DIR);
  { The manager first, then each one's program and its settings, then
    what both use. }
  FileManagerKeys: array[0..8] of string = (
    KEY_DIR_MANAGER,
    KEY_SHOW_IN_FM, KEY_DC_THUMBNAILS, KEY_CURSOR_SYNC,
    KEY_FOLLOW_TC, KEY_DIR_PREVIEW_FILES, KEY_DIR_PREVIEW_DELAY,
    KEY_DIR_PREVIEW_STEP, KEY_TC_SLIDE_SHOW);
  { The list shown, the panel, its folders; Rapid sorting; recent ones. }
  SortKeys: array[0..7] of string = (
    'List', KEY_SORT_EDGE_DELAY, KEY_SORT_EDGE_WIDTH, KEY_SORT_PANEL_LINES,
    KEY_SORT_PINNED, KEY_MANAGER_TRANSPARENCY, KEY_SHOW_DIR_HINT, '');
var
  Sections, Order, Keys, Done, Lines: TStringList;
  I, J, N: Integer;
  S: string;

  function IndexOfText(AList: TStringList; const AName: string): Integer;
  var
    K: Integer;
  begin
    for K := 0 to AList.Count - 1 do
      if SameText(AList[K], AName) then
        Exit(K);
    Result := -1;
  end;

  procedure TakeSection(const AName: string);
  var
    K: Integer;
  begin
    K := IndexOfText(Sections, AName);
    if (K >= 0) and (IndexOfText(Order, Sections[K]) < 0) then
      Order.Add(Sections[K]);
  end;

  function DirListNumber(const AName: string): Integer;
  begin
    if SameText(Copy(AName, 1, 7), 'DirList') then
      Result := StrToIntDef(Copy(AName, 8, MaxInt), -1)
    else
      Result := -1;
  end;

  procedure AddKey(const ASection, AKey: string);
  begin
    if (IndexOfText(Done, AKey) < 0) and AIni.ValueExists(ASection, AKey) then
    begin
      Lines.Add(AKey + '=' + AIni.ReadString(ASection, AKey, ''));
      Done.Add(AKey);
    end;
  end;

begin
  Sections := TStringList.Create;
  Order := TStringList.Create;
  Keys := TStringList.Create;
  Done := TStringList.Create;
  Lines := TStringList.Create;
  try
    AIni.ReadSections(Sections);
    for S in FirstSections do
      TakeSection(S);
    { Dec 23 2026 (user): [Filters] and what follows above [Sort], so the
      long folder lists come last. }
    for S in MiddleSections do
      TakeSection(S);
    for I := 0 to Sections.Count - 1 do
      if (IndexOfText(Order, Sections[I]) < 0) and not SameText(Sections[I], LastSections[0])
        and not SameText(Sections[I], SortSection) and (DirListNumber(Sections[I]) < 0) then
        Order.Add(Sections[I]);
    for S in LastSections do
      TakeSection(S);
    TakeSection(SortSection);
    { [DirList1] ... in their numbers' order. }
    for N := 1 to 999 do
      for I := 0 to Sections.Count - 1 do
        if DirListNumber(Sections[I]) = N then
          TakeSection(Sections[I]);
    { Anything left (a DirList beyond 999). }
    for I := 0 to Sections.Count - 1 do
      if IndexOfText(Order, Sections[I]) < 0 then
        Order.Add(Sections[I]);

    for I := 0 to Order.Count - 1 do
    begin
      if Lines.Count > 0 then
        Lines.Add('');
      Lines.Add('[' + Order[I] + ']');
      Done.Clear;
      if SameText(Order[I], DirectoriesSection) then
        for S in DirectoryKeys do
          AddKey(Order[I], S)
      else if SameText(Order[I], FileManagerSection) then
        for S in FileManagerKeys do
          AddKey(Order[I], S)
      else if SameText(Order[I], SortSection) then
      begin
        for S in SortKeys do
          if S <> '' then
            AddKey(Order[I], S);
        for J := 1 to 10 do
          AddKey(Order[I], KEY_RAPID_FOLDER + IntToStr(J mod 10));
        for J := 1 to 99 do
          AddKey(Order[I], 'Recent' + IntToStr(J));
      end;
      { The rest as it was. }
      Keys.Clear;
      AIni.ReadSection(Order[I], Keys);
      for J := 0 to Keys.Count - 1 do
        AddKey(Order[I], Keys[J]);
    end;
    AIni.Clear;
    AIni.SetStrings(Lines);
  finally
    Lines.Free;
    Done.Free;
    Keys.Free;
    Order.Free;
    Sections.Free;
  end;
end;

{ The ini in memory, read from AFileName (none: empty). Written back
  only with CommitIni. }
function OpenIniFile(const AFileName: string): TMemIniFile;
var
  Text: string;
  Lines: TStringList;
begin
  Result := TMemIniFile.Create('');
  try
    if FileExists(AFileName) then
    begin
      if not ReadTextFile(AFileName, Text) then
        raise EInOutError.Create('could not read ' + AFileName);
      Lines := TStringList.Create;
      try
        Lines.Text := IniTextWithoutEndLine(Text);
        Result.SetStrings(Lines);
      finally
        Lines.Free;
      end;
    end;
  except
    Result.Free;
    raise;
  end;
end;

{ AIni written to AFileName, safely (uSafeFile); with AOnlyIfChanged
  only if its text differs from the file's. Raises on failure. }
procedure CommitIni(AIni: TMemIniFile; const AFileName: string; AOnlyIfChanged: Boolean);
var
  NewText, OldText: TStringList;
  Old: string;
begin
  NewText := TStringList.Create;
  OldText := TStringList.Create;
  try
    { VV's own ini (it has [Startup]): in its fixed order (1.4). }
    if AIni.SectionExists('Startup') then
      TidyIni(AIni);
    AIni.GetStrings(NewText);
    NewText.Text := IniTextWithEndLine(NewText.Text);
    if AOnlyIfChanged and FileExists(AFileName) and ReadTextFile(AFileName, Old) then
    begin
      OldText.Text := Old;
      if NewText.Text = OldText.Text then
        Exit;
    end;
    WriteTextFileSafe(AFileName, NewText.Text);
  finally
    OldText.Free;
    NewText.Free;
  end;
end;

{ A complete ini: MView always writes [Startup] and [Sort], ends every
  line, and (since 1.1) ends with IniEndLine; an ini from before has
  none, so it counts only once the backup has one (ABakText). }
function IniTextComplete(const AText, ABakText: string): Boolean;
var
  Ini: TMemIniFile;
  Lines: TStringList;
begin
  if (AText = '') or not (AText[Length(AText)] in [#10, #13]) then
    Exit(False);
  if not HasEndLine(AText) and HasEndLine(ABakText) then
    Exit(False);
  Ini := TMemIniFile.Create('');
  Lines := TStringList.Create;
  try
    Lines.Text := IniTextWithoutEndLine(AText);
    Ini.SetStrings(Lines);
    Result := Ini.SectionExists('Startup') and Ini.SectionExists(SortSection);
  finally
    Lines.Free;
    Ini.Free;
  end;
end;

constructor TConfig.Create;
begin
  inherited Create;
  { MView.ini, or the edition's own (uEdition, M0). }
  FIniFileName := EditionIniFileName;
  FSortFolders := TSortFolders.Create;
  LoadDefaults;
end;

destructor TConfig.Destroy;
begin
  FSortFolders.Free;
  inherited Destroy;
end;

procedure TConfig.LoadDefaults;
var
  It: TInfoItem;
  I: Integer;
begin
  FOpenLastSession := True;
  FLastDirectory   := '';
  FLastFile        := '';
  FStartMode       := 1;      { Day 24 (user): fullscreen viewer by default }
  FOnlyOneInstance := True;

  FLeft := 0;
  FTop := 0;
  FWidth := 0;       { not stored: the form's own size }
  FHeight := 0;

  FBackgroundColor := clBlack;
  FFitMode         := fmFitWindow;
  FShowInfo        := True;
  FAutoRotate      := True;
  FDiskWarning     := True;
  FPanelOpacity    := 80;
  FOverlaySolid    := False;
  FOverlayColor    := 'White';
  FPreviewStrip    := False;
  FSmallImageZoom  := 33;
  FZonesEnabled    := True;
  FTutorMode       := True;
  FEdgeWidth       := 12;
  FZoneMenuSort    := DefaultZoneMenuSort;
  FBottomEdgeMs    := 1000;
  FTopEdgeMs       := 500;

  FSortMode        := smDateDescending;
  FRecursive       := True;
  FWrapAround      := True;
  FClimbUp         := False;
  FRecurseFromRoot := False;
  FGuardUnsaved    := True;
  FWrapScope       := wsTree;
  FPlaceholderForBadImages := True;
  FArchives := True;

  FPreloadCount    := 5;
  FPreloadBehind   := 2;
  FDecodeThreads   := 0;
  FUseWic          := True;
  FUseWicQuickView := True;
  FRefineDelayMs   := 250;
  FCacheSizeMB     := 0;
  FBackgroundScan  := True;
  FPreviewAhead    := 10;
  FSkimEnterMs     := 1500;
  FSkimRate        := 4;
  FSkimExitMs      := 250;

  FMouseProfile    := 'Default.mouse';
  FMouseHideTime   := 3000;

  FInterpolation   := imLinear;
  FUseMipMaps      := True;
  FUseGPU          := True;
  FZoomStepPercent := 20.0;

  FDecodeDelayMs   := 0;
  FShowDiagnostics := False;
  FTimingLog       := False;
  { Not chosen: the Documents folder at the first save (SaveDirectory). }
  FSaveImageDir    := '';
  FArchiveDir      := '';

  FSortEdgeDelayMs := 500;     { user, Day 21: 0.5 s }
  FSortEdgeWidth   := 12;
  FSortPanelLines  := 0;
  FSortPinned      := False;
  FManagerTransparency := 15;
  FDeletedFolder   := '';
  FIconFolder      := '';
  FImageFolder     := '';
  FShowDirHint     := False;
  FTotalCommander  := '';
  FDoubleCommander := '';
  FDirManager      := dmNone; { Day 40 (user): none unless chosen }
  FFollowTC        := 0;      { Day 24 (user): off by default }
  FShowInFM        := 1;      { 1.4 (user): on by default, the other panel }
  FDCThumbnails    := 0;
  FCursorSyncMs    := 300;
  FDirPreviewFiles := 3;
  FDirPreviewDelay := 1000;
  FDirPreviewStep  := 100;
  FTCSlideShow     := False;
  for I := 0 to High(FRapidFolders) do
    FRapidFolders[I] := '';
  FCloseMinimizes  := True;
  FSideScreens     := 0;
  FFilterPinned    := False;
  FAutoFilter      := True;
  FLensMagPercent  := 300;
  FLensSize        := 300;
  FLensSharpen     := 0;      { user: off by default }
  FAimLoupe        := True;
  FAimRestMs       := 500;
  FInfoFont        := '';
  FInfoFontSize    := 0;
  SetLength(FInfoAll, 0);
  for It := Low(TInfoItem) to High(TInfoItem) do
  begin
    SetLength(FInfoAll, Length(FInfoAll) + 1);
    FInfoAll[High(FInfoAll)] := It;
    FInfoOn[It] := True;
  end;
  { The slots are not defaults: an empty list. }
  FSortFolders.Clear;
end;

procedure TConfig.Load;
var
  Ini: TMemIniFile;
  Text, BakText, BakName, DamagedName, Error: string;
  Lines: TStringList;
  I: Integer;
begin
  LoadDefaults;

  { 1.1, the rename: the settings of MView.ini (MViewLab.ini) are taken
    over once (the old file stays where it is). }
  if not FileExists(FIniFileName) and (FIniFileName = EditionIniFileName)
    and FileExists(EditionOldIniFileName) and ReadTextFile(EditionOldIniFileName, Text)
    and (Trim(Text) <> '') then
  begin
    if WriteTextFileSafely(FIniFileName, Text, Error) then
    begin
      IniNote := Format('Settings taken over from %s', [ExtractFileName(EditionOldIniFileName)]);
      IniNoteWarning := False;
    end;
  end;

  { First run: write a complete ini with the defaults. }
  if not FileExists(FIniFileName) then
  begin
    Save;
    Exit;
  end;

  if not ReadTextFile(FIniFileName, Text) then
    raise EInOutError.Create('could not read ' + FIniFileName);
  BakName := FIniFileName + '.bak';
  DamagedName := FIniFileName + '.damaged';
  if not (FileExists(BakName) and ReadTextFile(BakName, BakText)) then
    BakText := '';
  if IniTextComplete(Text, BakText) then
  begin
    { The copy of the last complete ini (once per change). }
    if BakText <> Text then
      WriteTextFileSafely(BakName, Text, Error);
  end
  else
  begin
    { Empty or cut short (1.1, a tester's: MView was ended while it
      wrote the ini). Never defaults over it without a word. }
    WriteTextFileSafely(DamagedName, Text, Error);
    if IniTextComplete(BakText, '') then
    begin
      WriteTextFileSafely(FIniFileName, BakText, Error);
      IniNoteWarning := True;
      IniNote := Format('%s was damaged: restored from its backup of %s', [ExtractFileName(FIniFileName),
        FormatDateTime('yyyy-mm-dd hh:nn', FileDateToDateTime(FileAge(BakName)))]);
      Text := BakText;
    end
    else if Trim(Text) = '' then
    begin
      IniNoteWarning := True;
      IniNote := Format('%s was empty and there is no backup: default settings',
        [ExtractFileName(FIniFileName)]);
      Save;
      Exit;
    end
    else
      IniNoteWarning := True;
      IniNote := Format('%s seems cut short and there is no backup: the rest has defaults',
        [ExtractFileName(FIniFileName)]);
  end;

  Ini := TMemIniFile.Create('');
  Lines := TStringList.Create;
  try
    Lines.Text := IniTextWithoutEndLine(Text);
    Ini.SetStrings(Lines);
  finally
    Lines.Free;
  end;
  try
    FOpenLastSession := Ini.ReadBool(SEC_STARTUP, KEY_OPEN_LAST_SESSION, FOpenLastSession);
    FLastDirectory   := Ini.ReadString(SEC_STARTUP, KEY_LAST_DIRECTORY, FLastDirectory);
    FLastFile        := Ini.ReadString(SEC_STARTUP, KEY_LAST_FILE, FLastFile);
    { Mode replaces StartFullscreen: an old StartFullscreen=1 becomes
      Mode=1 (the key goes at the next save). }
    if Ini.ValueExists(SEC_STARTUP, KEY_START_MODE) then
      FStartMode := Ini.ReadInteger(SEC_STARTUP, KEY_START_MODE, FStartMode)
    else if Ini.ReadBool(SEC_STARTUP, KEY_START_FULLSCREEN, False) then
      FStartMode := 1;
    if (FStartMode < 0) or (FStartMode > 2) then
      FStartMode := 0;
    FOnlyOneInstance := Ini.ReadBool(SEC_STARTUP, KEY_ONLY_ONE_INSTANCE, FOnlyOneInstance);

    FLeft   := Ini.ReadInteger(SEC_WINDOW, KEY_LEFT, FLeft);
    FTop    := Ini.ReadInteger(SEC_WINDOW, KEY_TOP, FTop);
    FWidth  := Ini.ReadInteger(SEC_WINDOW, KEY_WIDTH, FWidth);
    FHeight := Ini.ReadInteger(SEC_WINDOW, KEY_HEIGHT, FHeight);
    FCloseMinimizes := Ini.ReadBool(SEC_WINDOW, KEY_CLOSE_MINIMIZES, FCloseMinimizes);
    FSideScreens := EnsureRange(Ini.ReadInteger(SEC_WINDOW, KEY_SIDE_SCREENS, FSideScreens), 0, 2);

    FShowInfo        := Ini.ReadBool(SEC_VIEW, KEY_SHOW_INFO, FShowInfo);
    FAutoRotate      := Ini.ReadBool(SEC_VIEW, KEY_AUTO_ROTATE, FAutoRotate);
    FDiskWarning     := Ini.ReadBool(SEC_VIEW, KEY_DISK_WARNING, FDiskWarning);
    FPanelOpacity    := Ini.ReadInteger(SEC_VIEW, KEY_PANEL_OPACITY, FPanelOpacity);
    FOverlaySolid    := Ini.ReadBool(SEC_VIEW, KEY_OVERLAY_SOLID, FOverlaySolid);
    FOverlayColor    := Trim(Ini.ReadString(SEC_VIEW, KEY_OVERLAY_COLOR, FOverlayColor));
    FPreviewStrip    := Ini.ReadBool(SEC_VIEW, KEY_PREVIEW_STRIP, FPreviewStrip);
    FSmallImageZoom  := Ini.ReadInteger(SEC_VIEW, KEY_SMALL_IMAGE_ZOOM, FSmallImageZoom);

    FSortMode   := StringToSortMode(Ini.ReadString(SEC_NAVIGATION, KEY_SORT_MODE, ''), FSortMode);
    FRecursive  := Ini.ReadBool(SEC_NAVIGATION, KEY_RECURSIVE, FRecursive);
    FWrapAround := Ini.ReadBool(SEC_NAVIGATION, KEY_WRAP_AROUND, FWrapAround);
    FClimbUp    := Ini.ReadBool(SEC_NAVIGATION, KEY_CLIMB_UP, FClimbUp);
    FRecurseFromRoot := Ini.ReadBool(SEC_NAVIGATION, KEY_RECURSE_FROM_ROOT, FRecurseFromRoot);
    FGuardUnsaved    := Ini.ReadBool(SEC_NAVIGATION, KEY_GUARD_UNSAVED, FGuardUnsaved);
    FWrapScope  := StringToWrapScope(Ini.ReadString(SEC_NAVIGATION, KEY_WRAP_SCOPE, ''), FWrapScope);
    FPlaceholderForBadImages := Ini.ReadBool(SEC_NAVIGATION, KEY_PLACEHOLDER, FPlaceholderForBadImages);
    FArchives := Ini.ReadBool(SEC_NAVIGATION, KEY_ARCHIVES, FArchives);

    FPreloadCount   := Ini.ReadInteger(SEC_PERFORMANCE, KEY_PRELOAD_COUNT, FPreloadCount);
    FPreloadBehind  := Ini.ReadInteger(SEC_PERFORMANCE, KEY_PRELOAD_BEHIND, FPreloadBehind);
    FDecodeThreads  := Ini.ReadInteger(SEC_PERFORMANCE, KEY_DECODE_THREADS, FDecodeThreads);
    FUseWic         := Ini.ReadBool(SEC_PERFORMANCE, KEY_USE_WIC, FUseWic);
    FUseWicQuickView := Ini.ReadBool(SEC_PERFORMANCE, KEY_USE_WIC_QUICK, FUseWicQuickView);
    FRefineDelayMs  := Ini.ReadInteger(SEC_PERFORMANCE, KEY_REFINE_DELAY, FRefineDelayMs);
    FCacheSizeMB    := Ini.ReadInteger(SEC_PERFORMANCE, KEY_CACHE_SIZE_MB, FCacheSizeMB);
    FBackgroundScan := Ini.ReadBool(SEC_PERFORMANCE, KEY_BACKGROUND_SCAN, FBackgroundScan);
    FPreviewAhead   := Ini.ReadInteger(SEC_PERFORMANCE, KEY_PREVIEW_AHEAD, FPreviewAhead);
    FSkimEnterMs    := Ini.ReadInteger(SEC_PERFORMANCE, KEY_SKIM_ENTER, FSkimEnterMs);
    FSkimRate       := Ini.ReadInteger(SEC_PERFORMANCE, KEY_SKIM_RATE, FSkimRate);
    FSkimExitMs     := Ini.ReadInteger(SEC_PERFORMANCE, KEY_SKIM_EXIT, FSkimExitMs);

    FMouseProfile  := Ini.ReadString(SEC_MOUSE, KEY_MOUSE_PROFILE, FMouseProfile);
    FMouseHideTime := Ini.ReadInteger(SEC_MOUSE, KEY_MOUSE_HIDE_TIME, FMouseHideTime);
    FZonesEnabled  := Ini.ReadBool(SEC_MOUSE, KEY_ZONES_ENABLED, FZonesEnabled);
    FTutorMode     := Ini.ReadBool(SEC_MOUSE, KEY_TUTOR_MODE, FTutorMode);
    FEdgeWidth     := EnsureRange(Ini.ReadInteger(SEC_MOUSE, KEY_EDGE_WIDTH, FEdgeWidth), 2, 60);
    FZoneMenuSort  := Trim(Ini.ReadString(SEC_MOUSE, KEY_ZONE_MENU_SORT, FZoneMenuSort));
    FBottomEdgeMs  := EnsureRange(Ini.ReadInteger(SEC_MOUSE, KEY_BOTTOM_EDGE_MS, FBottomEdgeMs), 0, 10000);
    FTopEdgeMs     := EnsureRange(Ini.ReadInteger(SEC_MOUSE, KEY_TOP_EDGE_MS, FTopEdgeMs), 0, 10000);

    FUseMipMaps      := Ini.ReadBool(SEC_RENDERER, KEY_USE_MIPMAPS, FUseMipMaps);
    FUseGPU          := Ini.ReadBool(SEC_RENDERER, KEY_USE_GPU, FUseGPU);
    FZoomStepPercent := Ini.ReadInteger(SEC_RENDERER, KEY_ZOOM_STEP, Round(FZoomStepPercent));

    FDecodeDelayMs   := Ini.ReadInteger(SEC_DEBUG, KEY_DECODE_DELAY, FDecodeDelayMs);
    FShowDiagnostics := Ini.ReadBool(SEC_DEBUG, KEY_SHOW_FPS, FShowDiagnostics);
    FTimingLog       := Ini.ReadBool(SEC_DEBUG, KEY_TIMING_LOG, FTimingLog);
    FSaveImageDir    := ReadDirKey(Ini, KEY_DEBUG_IMAGE_DIR, SEC_DEBUG, KEY_SAVE_IMAGE_DIR, FSaveImageDir);
    FArchiveDir      := ExcludeTrailingPathDelimiter(Trim(Ini.ReadString(DirectoriesSection,
      KEY_ARCHIVE_DIR, FArchiveDir)));
    if FArchiveDir = '' then
      FArchiveDir := ExcludeTrailingPathDelimiter(UserPicturesDirectory);

    FSortEdgeDelayMs := Ini.ReadInteger(SortSection, KEY_SORT_EDGE_DELAY, FSortEdgeDelayMs);
    FSortEdgeWidth   := Ini.ReadInteger(SortSection, KEY_SORT_EDGE_WIDTH, FSortEdgeWidth);
    FSortPanelLines  := Ini.ReadInteger(SortSection, KEY_SORT_PANEL_LINES, FSortPanelLines);
    FSortPinned      := Ini.ReadBool(SortSection, KEY_SORT_PINNED, FSortPinned);
    FManagerTransparency := EnsureRange(Ini.ReadInteger(SortSection,
      KEY_MANAGER_TRANSPARENCY, FManagerTransparency), 0, 80);
    FDeletedFolder   := Trim(ReadDirKey(Ini, KEY_DELETED_FOLDER, SortSection, KEY_DELETED_FOLDER, FDeletedFolder));
    FIconFolder      := Trim(ReadDirKey(Ini, KEY_ICON_FOLDER, SortSection, KEY_ICON_FOLDER, FIconFolder));
    FImageFolder     := ExcludeTrailingPathDelimiter(Trim(ReadDirKey(Ini, KEY_IMAGE_FOLDER,
      SortSection, KEY_IMAGE_FOLDER, FImageFolder)));
    if FImageFolder = '' then
      FImageFolder := ExcludeTrailingPathDelimiter(UserPicturesDirectory);
    FShowDirHint     := Ini.ReadBool(SortSection, KEY_SHOW_DIR_HINT, FShowDirHint);
    FTotalCommander  := Trim(ReadDirKey(Ini, KEY_TOTAL_COMMANDER, FMSection(Ini, KEY_TOTAL_COMMANDER),
      KEY_TOTAL_COMMANDER, FTotalCommander));
    FDoubleCommander := Trim(ReadDirKey(Ini, KEY_DOUBLE_COMMANDER, FMSection(Ini, KEY_DOUBLE_COMMANDER),
      KEY_DOUBLE_COMMANDER, FDoubleCommander));
    FDirManager      := EnsureRange(Ini.ReadInteger(FMSection(Ini, KEY_DIR_MANAGER), KEY_DIR_MANAGER, FDirManager), dmNone, dmTotalCommander);
    { Has an effect only until the file manager object is made (the
      start); a change in the ini waits for the next start. }
    SelectFileManager(FDirManager);
    FFollowTC        := StrToIntDef(ReadRenamed(Ini, KEY_FOLLOW_TC, KEY_FOLLOW_TC_OLD,
      IntToStr(FFollowTC)), FFollowTC);
    FShowInFM        := EnsureRange(Ini.ReadInteger(FMSection(Ini, KEY_SHOW_IN_FM), KEY_SHOW_IN_FM, FShowInFM), 0, 2);
    FDCThumbnails    := EnsureRange(Ini.ReadInteger(FileManagerSection, KEY_DC_THUMBNAILS, FDCThumbnails), 0, 2);
    { 0 = off, else 100..3000 ms (below 100 every skimmed image would
      go across, above 3 s it no longer feels connected). }
    FCursorSyncMs    := Ini.ReadInteger(FileManagerSection, KEY_CURSOR_SYNC, FCursorSyncMs);
    if FCursorSyncMs > 0 then
      FCursorSyncMs := EnsureRange(FCursorSyncMs, 100, 3000)
    else
      FCursorSyncMs := 0;
    { The program for the file manager in use (1.4, Day 40: Double
      Commander without one is not connected to at all). }
    SetFileManagerProgram(FileManagerProgram);
    FDirPreviewFiles := Max(0, Ini.ReadInteger(FMSection(Ini, KEY_DIR_PREVIEW_FILES), KEY_DIR_PREVIEW_FILES, FDirPreviewFiles));
    FDirPreviewDelay := EnsureRange(Ini.ReadInteger(FMSection(Ini, KEY_DIR_PREVIEW_DELAY), KEY_DIR_PREVIEW_DELAY, FDirPreviewDelay),
      0, 60000);
    FDirPreviewStep  := EnsureRange(Ini.ReadInteger(FMSection(Ini, KEY_DIR_PREVIEW_STEP), KEY_DIR_PREVIEW_STEP, FDirPreviewStep),
      10, 10000);
    FTCSlideShow     := Trim(ReadRenamed(Ini, KEY_TC_SLIDE_SHOW, KEY_TC_SLIDE_SHOW_OLD,
      IntToStr(Ord(FTCSlideShow)))) = '1';
    for I := 0 to High(FRapidFolders) do
      FRapidFolders[I] := Trim(Ini.ReadString(SortSection,
        KEY_RAPID_FOLDER + IntToStr((I + 1) mod 10), FRapidFolders[I]));
    if (FFollowTC < 0) or (FFollowTC > 2) then
      FFollowTC := 1;
    FSortFolders.LoadFromIni(Ini);

    FFilterPinned    := Ini.ReadBool(SEC_FILTERS, KEY_FILTER_PINNED, FFilterPinned);
    FAutoFilter      := Ini.ReadBool(SEC_FILTERS, KEY_AUTO_FILTER, FAutoFilter);

    FLensMagPercent  := Ini.ReadInteger(SEC_MAGNIFIER, KEY_LENS_MAG, FLensMagPercent);
    FLensSize        := Ini.ReadInteger(SEC_MAGNIFIER, KEY_LENS_SIZE, FLensSize);
    FLensSharpen     := Ini.ReadInteger(SEC_MAGNIFIER, KEY_LENS_SHARPEN, FLensSharpen);
    FAimLoupe        := Ini.ReadBool(SEC_MAGNIFIER, KEY_AIM_LOUPE, FAimLoupe);
    FAimRestMs       := EnsureRange(Ini.ReadInteger(SEC_MAGNIFIER, KEY_AIM_REST, FAimRestMs), 100, 3000);
    if (FLensMagPercent < 125) or (FLensMagPercent > 3200) then
      FLensMagPercent := 300;
    if (FLensSize < 80) or (FLensSize > 4000) then
      FLensSize := 300;
    if (FLensSharpen < 0) or (FLensSharpen > 2) then
      FLensSharpen := 0;

    ReadInfoLine(Ini);
  finally
    Ini.Free;
  end;

  Validate;
end;

{ An edition's own keys that are missing, with their defaults (1.1:
  [Fiji] Path in the Lab), so the settings screen shows them. }
procedure WriteEditionKeys(AIni: TCustomIniFile);
var
  I: Integer;
  Section, Key, Default: string;
  DoWrite: Boolean;
begin
  for I := 0 to EditionKeyCount - 1 do
  begin
    EditionKey(I, Section, Key, Default, DoWrite);
    if DoWrite and not AIni.ValueExists(Section, Key) then
      AIni.WriteString(Section, Key, Default);
  end;
end;

procedure TConfig.SetDirManager(AValue: Integer);
begin
  FDirManager := EnsureRange(AValue, dmNone, dmTotalCommander);
end;

procedure TConfig.Save;
var
  Ini: TMemIniFile;
  I: Integer;
begin
  { In memory (one read), and written only when something differs from
    the file (user, Day 25: "settings should be written when changes
    occur") - usually only the last file and folder. }
  Ini := OpenIniFile(FIniFileName);
  try
    Ini.WriteBool(SEC_STARTUP, KEY_OPEN_LAST_SESSION, FOpenLastSession);
    Ini.WriteString(SEC_STARTUP, KEY_LAST_DIRECTORY, FLastDirectory);
    Ini.WriteString(SEC_STARTUP, KEY_LAST_FILE, FLastFile);
    Ini.WriteInteger(SEC_STARTUP, KEY_START_MODE, FStartMode);
    Ini.DeleteKey(SEC_STARTUP, KEY_START_FULLSCREEN);
    Ini.WriteBool(SEC_STARTUP, KEY_ONLY_ONE_INSTANCE, FOnlyOneInstance);

    if FWidth > 0 then
    begin
      Ini.WriteInteger(SEC_WINDOW, KEY_LEFT, FLeft);
      Ini.WriteInteger(SEC_WINDOW, KEY_TOP, FTop);
      Ini.WriteInteger(SEC_WINDOW, KEY_WIDTH, FWidth);
      Ini.WriteInteger(SEC_WINDOW, KEY_HEIGHT, FHeight);
    end;
    Ini.WriteBool(SEC_WINDOW, KEY_CLOSE_MINIMIZES, FCloseMinimizes);
    Ini.WriteInteger(SEC_WINDOW, KEY_SIDE_SCREENS, FSideScreens);

    Ini.WriteBool(SEC_VIEW, KEY_SHOW_INFO, FShowInfo);
    Ini.WriteBool(SEC_VIEW, KEY_AUTO_ROTATE, FAutoRotate);
    Ini.WriteBool(SEC_VIEW, KEY_DISK_WARNING, FDiskWarning);
    Ini.WriteInteger(SEC_VIEW, KEY_PANEL_OPACITY, FPanelOpacity);
    Ini.WriteBool(SEC_VIEW, KEY_OVERLAY_SOLID, FOverlaySolid);
    Ini.WriteString(SEC_VIEW, KEY_OVERLAY_COLOR, FOverlayColor);
    Ini.WriteBool(SEC_VIEW, KEY_PREVIEW_STRIP, FPreviewStrip);
    Ini.WriteInteger(SEC_VIEW, KEY_SMALL_IMAGE_ZOOM, FSmallImageZoom);

    Ini.WriteString(SEC_NAVIGATION, KEY_SORT_MODE, SortModeToString(FSortMode));
    Ini.WriteBool(SEC_NAVIGATION, KEY_RECURSIVE, FRecursive);
    Ini.WriteBool(SEC_NAVIGATION, KEY_WRAP_AROUND, FWrapAround);
    Ini.WriteBool(SEC_NAVIGATION, KEY_CLIMB_UP, FClimbUp);
    Ini.WriteBool(SEC_NAVIGATION, KEY_RECURSE_FROM_ROOT, FRecurseFromRoot);
    Ini.WriteBool(SEC_NAVIGATION, KEY_GUARD_UNSAVED, FGuardUnsaved);
    Ini.WriteString(SEC_NAVIGATION, KEY_WRAP_SCOPE, WrapScopeToString(FWrapScope));
    Ini.WriteBool(SEC_NAVIGATION, KEY_PLACEHOLDER, FPlaceholderForBadImages);
    Ini.WriteBool(SEC_NAVIGATION, KEY_ARCHIVES, FArchives);

    Ini.WriteInteger(SEC_PERFORMANCE, KEY_PRELOAD_COUNT, FPreloadCount);
    Ini.WriteInteger(SEC_PERFORMANCE, KEY_PRELOAD_BEHIND, FPreloadBehind);
    Ini.WriteInteger(SEC_PERFORMANCE, KEY_DECODE_THREADS, FDecodeThreads);
    Ini.WriteBool(SEC_PERFORMANCE, KEY_USE_WIC, FUseWic);
    Ini.WriteBool(SEC_PERFORMANCE, KEY_USE_WIC_QUICK, FUseWicQuickView);
    Ini.WriteInteger(SEC_PERFORMANCE, KEY_REFINE_DELAY, FRefineDelayMs);
    Ini.WriteInteger(SEC_PERFORMANCE, KEY_CACHE_SIZE_MB, FCacheSizeMB);
    Ini.WriteBool(SEC_PERFORMANCE, KEY_BACKGROUND_SCAN, FBackgroundScan);
    Ini.WriteInteger(SEC_PERFORMANCE, KEY_PREVIEW_AHEAD, FPreviewAhead);
    Ini.WriteInteger(SEC_PERFORMANCE, KEY_SKIM_ENTER, FSkimEnterMs);
    Ini.WriteInteger(SEC_PERFORMANCE, KEY_SKIM_RATE, FSkimRate);
    Ini.WriteInteger(SEC_PERFORMANCE, KEY_SKIM_EXIT, FSkimExitMs);

    Ini.WriteString(SEC_MOUSE, KEY_MOUSE_PROFILE, FMouseProfile);
    Ini.WriteInteger(SEC_MOUSE, KEY_MOUSE_HIDE_TIME, FMouseHideTime);
    Ini.WriteBool(SEC_MOUSE, KEY_ZONES_ENABLED, FZonesEnabled);
    Ini.WriteInteger(SEC_MOUSE, KEY_EDGE_WIDTH, FEdgeWidth);
    Ini.WriteString(SEC_MOUSE, KEY_ZONE_MENU_SORT, FZoneMenuSort);
    Ini.WriteInteger(SEC_MOUSE, KEY_BOTTOM_EDGE_MS, FBottomEdgeMs);
    Ini.WriteInteger(SEC_MOUSE, KEY_TOP_EDGE_MS, FTopEdgeMs);
    Ini.WriteBool(SEC_MOUSE, KEY_TUTOR_MODE, FTutorMode);

    Ini.WriteBool(SEC_RENDERER, KEY_USE_MIPMAPS, FUseMipMaps);
    Ini.WriteBool(SEC_RENDERER, KEY_USE_GPU, FUseGPU);
    Ini.WriteInteger(SEC_RENDERER, KEY_ZOOM_STEP, Round(FZoomStepPercent));

    Ini.WriteInteger(SEC_DEBUG, KEY_DECODE_DELAY, FDecodeDelayMs);
    Ini.WriteBool(SEC_DEBUG, KEY_SHOW_FPS, FShowDiagnostics);
    Ini.WriteBool(SEC_DEBUG, KEY_TIMING_LOG, FTimingLog);

    WriteSort(Ini);
    Ini.WriteBool(SEC_FILTERS, KEY_FILTER_PINNED, FFilterPinned);
    Ini.WriteBool(SEC_FILTERS, KEY_AUTO_FILTER, FAutoFilter);

    Ini.WriteInteger(SEC_MAGNIFIER, KEY_LENS_MAG, FLensMagPercent);
    Ini.WriteInteger(SEC_MAGNIFIER, KEY_LENS_SIZE, FLensSize);
    Ini.WriteInteger(SEC_MAGNIFIER, KEY_LENS_SHARPEN, FLensSharpen);
    Ini.WriteBool(SEC_MAGNIFIER, KEY_AIM_LOUPE, FAimLoupe);
    Ini.WriteInteger(SEC_MAGNIFIER, KEY_AIM_REST, FAimRestMs);

    { The info line: a key already there keeps its place (the order is
      the user's); a new one goes at the end. }
    Ini.WriteString(SEC_INFOLINE, KEY_INFO_FONT, FInfoFont);
    Ini.WriteInteger(SEC_INFOLINE, KEY_INFO_FONT_SIZE, FInfoFontSize);
    for I := 0 to High(FInfoAll) do
      Ini.WriteBool(SEC_INFOLINE, InfoItemKeys[FInfoAll[I]], FInfoOn[FInfoAll[I]]);
    WriteEditionKeys(Ini);
    CommitIni(Ini, FIniFileName, True);
  finally
    Ini.Free;
  end;
end;

{ [InfoLine]: the font, and the parts in the order of their lines (user,
  Day 24). A part whose line is missing is on, after the others. }
procedure TConfig.ReadInfoLine(AIni: TCustomIniFile);
var
  Keys: TStringList;
  Seen: array[TInfoItem] of Boolean;
  It: TInfoItem;
  I: Integer;

  procedure AddItem(AItem: TInfoItem);
  begin
    SetLength(FInfoAll, Length(FInfoAll) + 1);
    FInfoAll[High(FInfoAll)] := AItem;
    Seen[AItem] := True;
  end;

begin
  FInfoFont := Trim(AIni.ReadString(SEC_INFOLINE, KEY_INFO_FONT, FInfoFont));
  FInfoFontSize := AIni.ReadInteger(SEC_INFOLINE, KEY_INFO_FONT_SIZE, FInfoFontSize);
  if (FInfoFontSize < 0) or (FInfoFontSize > 72) then
    FInfoFontSize := 0;
  if (FInfoFontSize > 0) and (FInfoFontSize < 6) then
    FInfoFontSize := 6;
  for It := Low(TInfoItem) to High(TInfoItem) do
    Seen[It] := False;
  SetLength(FInfoAll, 0);
  Keys := TStringList.Create;
  try
    AIni.ReadSection(SEC_INFOLINE, Keys);
    for I := 0 to Keys.Count - 1 do
      for It := Low(TInfoItem) to High(TInfoItem) do
        if (not Seen[It]) and SameText(Trim(Keys[I]), InfoItemKeys[It]) then
        begin
          AddItem(It);
          FInfoOn[It] := AIni.ReadBool(SEC_INFOLINE, InfoItemKeys[It], True);
        end;
  finally
    Keys.Free;
  end;
  for It := Low(TInfoItem) to High(TInfoItem) do
    if not Seen[It] then
    begin
      AddItem(It);
      FInfoOn[It] := True;
    end;
end;

function TConfig.InfoItems: TInfoItems;
var
  I: Integer;
begin
  Result := nil;
  for I := 0 to High(FInfoAll) do
    if FInfoOn[FInfoAll[I]] then
    begin
      SetLength(Result, Length(Result) + 1);
      Result[High(Result)] := FInfoAll[I];
    end;
end;

{ [Directories] (Dec 23 2026, user): the folders and programs; their old
  places' keys go. }
procedure TConfig.WriteDirectories(AIni: TCustomIniFile);
begin
  AIni.WriteString(DirectoriesSection, KEY_DOUBLE_COMMANDER, FDoubleCommander);
  AIni.WriteString(DirectoriesSection, KEY_TOTAL_COMMANDER, FTotalCommander);
  AIni.WriteString(DirectoriesSection, KEY_DELETED_FOLDER, FDeletedFolder);
  AIni.WriteString(DirectoriesSection, KEY_ICON_FOLDER, FIconFolder);
  AIni.WriteString(DirectoriesSection, KEY_IMAGE_FOLDER, FImageFolder);
  AIni.WriteString(DirectoriesSection, KEY_DEBUG_IMAGE_DIR, FSaveImageDir);
  AIni.WriteString(DirectoriesSection, KEY_ARCHIVE_DIR, FArchiveDir);
  if AIni.ValueExists(SortSection, KEY_DELETED_FOLDER) then
    AIni.DeleteKey(SortSection, KEY_DELETED_FOLDER);
  if AIni.ValueExists(SortSection, KEY_ICON_FOLDER) then
    AIni.DeleteKey(SortSection, KEY_ICON_FOLDER);
  if AIni.ValueExists(SortSection, KEY_IMAGE_FOLDER) then
    AIni.DeleteKey(SortSection, KEY_IMAGE_FOLDER);
  if AIni.ValueExists(FileManagerSection, KEY_DOUBLE_COMMANDER) then
    AIni.DeleteKey(FileManagerSection, KEY_DOUBLE_COMMANDER);
  if AIni.ValueExists(FileManagerSection, KEY_TOTAL_COMMANDER) then
    AIni.DeleteKey(FileManagerSection, KEY_TOTAL_COMMANDER);
  if AIni.ValueExists(SEC_DEBUG, KEY_SAVE_IMAGE_DIR) then
    AIni.DeleteKey(SEC_DEBUG, KEY_SAVE_IMAGE_DIR);
end;

procedure TConfig.WriteSort(AIni: TCustomIniFile);
const
  MovedToFileManager: array[0..8] of string = (
    KEY_DIR_MANAGER, KEY_DOUBLE_COMMANDER, KEY_TOTAL_COMMANDER, KEY_FOLLOW_TC_OLD,
    KEY_SHOW_IN_FM, KEY_DIR_PREVIEW_FILES, KEY_DIR_PREVIEW_DELAY, KEY_DIR_PREVIEW_STEP,
    KEY_TC_SLIDE_SHOW_OLD);
var
  I: Integer;
  S: string;
begin
  AIni.WriteInteger(SortSection, KEY_SORT_EDGE_DELAY, FSortEdgeDelayMs);
  AIni.WriteInteger(SortSection, KEY_SORT_EDGE_WIDTH, FSortEdgeWidth);
  AIni.WriteInteger(SortSection, KEY_SORT_PANEL_LINES, FSortPanelLines);
  AIni.WriteBool(SortSection, KEY_SORT_PINNED, FSortPinned);
  AIni.WriteInteger(SortSection, KEY_MANAGER_TRANSPARENCY, FManagerTransparency);
  WriteDirectories(AIni);
  for I := 0 to High(FRapidFolders) do
    AIni.WriteString(SortSection, KEY_RAPID_FOLDER + IntToStr((I + 1) mod 10), FRapidFolders[I]);
  AIni.WriteBool(SortSection, KEY_SHOW_DIR_HINT, FShowDirHint);
  { 1.4 (Day 39): the file manager's keys in [FileManager]; an older
    ini's copies in [Sort] go. }
  AIni.WriteInteger(FileManagerSection, KEY_DIR_MANAGER, FDirManager);
  AIni.WriteInteger(FileManagerSection, KEY_FOLLOW_TC, FFollowTC);
  AIni.WriteInteger(FileManagerSection, KEY_SHOW_IN_FM, FShowInFM);
  AIni.WriteInteger(FileManagerSection, KEY_DC_THUMBNAILS, FDCThumbnails);
  AIni.WriteInteger(FileManagerSection, KEY_CURSOR_SYNC, FCursorSyncMs);
  AIni.WriteInteger(FileManagerSection, KEY_DIR_PREVIEW_FILES, FDirPreviewFiles);
  AIni.WriteInteger(FileManagerSection, KEY_DIR_PREVIEW_DELAY, FDirPreviewDelay);
  AIni.WriteInteger(FileManagerSection, KEY_DIR_PREVIEW_STEP, FDirPreviewStep);
  AIni.WriteBool(FileManagerSection, KEY_TC_SLIDE_SHOW, FTCSlideShow);
  for S in MovedToFileManager do
    if AIni.ValueExists(SortSection, S) then
      AIni.DeleteKey(SortSection, S);
  { The old names of the renamed keys (1.4) go from [FileManager] too. }
  if AIni.ValueExists(FileManagerSection, KEY_FOLLOW_TC_OLD) then
    AIni.DeleteKey(FileManagerSection, KEY_FOLLOW_TC_OLD);
  if AIni.ValueExists(FileManagerSection, KEY_TC_SLIDE_SHOW_OLD) then
    AIni.DeleteKey(FileManagerSection, KEY_TC_SLIDE_SHOW_OLD);
  FSortFolders.SaveToIni(AIni);
  { Containers are never kept (Day 25, user: transient in the panel);
    an old [Containers] section of the first Lab builds goes. }
  if AIni.SectionExists(ContainersSection) then
    AIni.EraseSection(ContainersSection);
end;

procedure TConfig.SetDirPreviewDelayMs(AMs: Integer);
begin
  FDirPreviewDelay := EnsureRange(AMs, 0, 60000);
end;

function TConfig.RapidFolder(ASlot: Integer): string;
var
  Name, Base: string;
begin
  Base := IncludeTrailingPathDelimiter(FImageFolder);
  if (ASlot < 0) or (ASlot > High(FRapidFolders)) then
    Exit(ExcludeTrailingPathDelimiter(Base));
  Name := ExcludeTrailingPathDelimiter(FRapidFolders[ASlot]);
  if Name = '' then
    Result := Base + 'Selection' + IntToStr((ASlot + 1) mod 10)
  { A full path (C:\..., \\server\..., /...) as it is; a name (or a
    relative path) in DefaultImageFolder. }
  else if (ExtractFileDrive(Name) <> '') or (Copy(Name, 1, 1) = PathDelim) then
    Result := Name
  else
    Result := Base + Name;
end;

procedure TConfig.SaveSort;
var
  Ini: TMemIniFile;
begin
  try
    { In memory, then one safe write (uSafeFile). }
    Ini := OpenIniFile(FIniFileName);
    try
      WriteSort(Ini);
      CommitIni(Ini, FIniFileName, False);
    finally
      Ini.Free;
    end;
  except
    { A read-only folder: the slots hold for this session only. }
  end;
end;

procedure TConfig.SaveFilters;
var
  Ini: TMemIniFile;
begin
  try
    { In memory, then one safe write (uSafeFile). }
    Ini := OpenIniFile(FIniFileName);
    try
      Ini.WriteBool(SEC_FILTERS, KEY_FILTER_PINNED, FFilterPinned);
      CommitIni(Ini, FIniFileName, False);
    finally
      Ini.Free;
    end;
  except
    { A read-only folder: the pin holds for this session only. }
  end;
end;

function TConfig.StartFullscreen: Boolean;
begin
  Result := FStartMode = 1;
end;

function TConfig.StartsViewer: Boolean;
begin
  Result := FStartMode in [1, 2];
end;

function TConfig.DeletedFilesFolder: string;
begin
  if FDeletedFolder <> '' then
    Result := ExcludeTrailingPathDelimiter(FDeletedFolder)
  else
  begin
    { 1.1: named for VersariteViewer; one made before the rename stays
      in use (its files, and no second folder). }
    Result := UserDocumentsDirectory + 'MView deleted files';
    if not DirectoryExists(Result) then
      Result := UserDocumentsDirectory + EditionTitle + ' deleted files';
  end;
end;

function TConfig.IconFilesFolder: string;
begin
  if FIconFolder <> '' then
    Result := IncludeTrailingPathDelimiter(FIconFolder)
  else
    Result := ExtractFilePath(ParamStr(0)) + 'icons' + PathDelim;
end;

type
  TKeyHelp = record
    Section: string;
    Key: string;
    Text: string;
  end;

const
  KeyHelpTable: array[0..48] of TKeyHelp = (
    (Section: SEC_STARTUP; Key: KEY_OPEN_LAST_SESSION;
     Text: 'Not used any more: started without a file or folder, VersariteViewer shows this editor; "View images" opens the last session.'),
    (Section: SEC_STARTUP; Key: KEY_LAST_DIRECTORY;
     Text: 'Folder of the last session (written by VersariteViewer on exit).'),
    (Section: SEC_STARTUP; Key: KEY_LAST_FILE;
     Text: 'Image of the last session (written by VersariteViewer on exit).'),
    (Section: SEC_STARTUP; Key: KEY_START_MODE;
     Text: 'How VersariteViewer starts:' + LineEnding +
           '  0  without a file this settings screen, with a file the viewer in a window' + LineEnding +
           '  1  (default) the viewer fullscreen; without a file in the last session''s folder (none: VersariteViewer''s own folder)' + LineEnding +
           '  2  like 1, side by side with Total Commander (VersariteViewer left, Total Commander right, in that folder)' + LineEnding +
           'Enter switches fullscreen; Esc in the viewer comes back here.'),
    (Section: SEC_WINDOW; Key: KEY_LEFT;
     Text: 'Window position when not fullscreen (written by VersariteViewer when the window is moved or closed).'),
    (Section: SEC_WINDOW; Key: KEY_TOP;
     Text: 'Window position when not fullscreen (written by VersariteViewer).'),
    (Section: SEC_WINDOW; Key: KEY_WIDTH;
     Text: 'Window width when not fullscreen (written by VersariteViewer when the window is resized or closed).'),
    (Section: SEC_WINDOW; Key: KEY_HEIGHT;
     Text: 'Window height when not fullscreen (written by VersariteViewer).'),
    (Section: SEC_VIEW; Key: KEY_SHOW_INFO;
     Text: '1 = show the info bar (file name, size, zoom). The mouse profile command Info switches it.'),
    (Section: SEC_VIEW; Key: KEY_AUTO_ROTATE;
     Text: '1 = turn photos upright by their EXIF orientation.'),
    (Section: SEC_VIEW; Key: KEY_DISK_WARNING;
     Text: '1 = a flashing red notice when a drive VersariteViewer works with (the image''s, the sort '
       + 'folders'', the deleted-files folder''s) has less than 100 MB free (default). 0 = off.'),
    (Section: SEC_NAVIGATION; Key: KEY_ARCHIVES;
     Text: '1 = .zip and .cbz archives are browsed like folders: their pictures are listed in the side panel '
       + 'and the wheel walks through them, nothing is unpacked to the disk (default). 0 = archives are passed over.'),
    (Section: SEC_VIEW; Key: KEY_PANEL_OPACITY;
     Text: 'How solid the panels are, in percent: the side panels, the filter panel and the scan bar '
       + 'together. 80 = default; 100 = solid; lower = more of the image shows through (20 .. 100).'),
    (Section: SEC_NAVIGATION; Key: KEY_SORT_MODE;
     Text: 'Order of the images in a folder. Values:' + LineEnding +
           '  DateDescending  newest first (default)' + LineEnding +
           '  DateAscending  oldest first' + LineEnding +
           '  FileNameAscending  by name, A to Z (Image2 before Image10)' + LineEnding +
           '  FileNameDescending  by name, Z to A' + LineEnding +
           '  Random  shuffled (the right-click menu: Random again shuffles anew)' + LineEnding +
           'The zones of the mouse profile can browse in their own order (by date / by name).'),
    (Section: SEC_NAVIGATION; Key: KEY_RECURSIVE;
     Text: '1 = include the subfolders (the whole tree under the start folder).'),
    (Section: SEC_NAVIGATION; Key: KEY_WRAP_AROUND;
     Text: '1 = after the last image comes the first again.'),
    (Section: SEC_NAVIGATION; Key: KEY_WRAP_SCOPE;
     Text: 'What comes after the last image of a folder (with WrapAround=1). Values:' + LineEnding +
           '  Dir  the first image of the same folder: you stay in the folder;' + LineEnding +
           '       only the gestures, the tilt wheel and the Left / Right keys change folders' + LineEnding +
           '  Tree  the first image of the next folder with images (default)'),
    (Section: SEC_NAVIGATION; Key: KEY_CLIMB_UP;
     Text: '1 = at the end of the folder tree (next / previous folder, or next / previous image with' + LineEnding +
           '    WrapScope=Tree) VersariteViewer browses on one level higher, into the neighbouring folders,' + LineEnding +
           '    instead of starting again at the beginning; again and again, up to one level below' + LineEnding +
           '    the drive. Also leaves a folder opened from the sort panel. Needs Recursive=1.' + LineEnding +
           '    0 = stay in the tree (default).'),
    (Section: SEC_NAVIGATION; Key: KEY_PLACEHOLDER;
     Text: '1 = show a message for images that can''t be read; 0 = skip them.'),
    (Section: SEC_PERFORMANCE; Key: KEY_PRELOAD_COUNT;
     Text: 'Images decoded ahead in the direction of travel (0..20).'),
    (Section: SEC_PERFORMANCE; Key: KEY_PRELOAD_BEHIND;
     Text: 'Images kept / decoded behind (0..10).'),
    (Section: SEC_PERFORMANCE; Key: KEY_DECODE_THREADS;
     Text: 'Decode threads; 0 = automatic (cores - 1, 1..4).'),
    (Section: SEC_PERFORMANCE; Key: KEY_USE_WIC;
     Text: '1 = full-size JPEGs with the Windows Imaging Component (fast); 0 = VersariteViewer''s own decoder.'),
    (Section: SEC_PERFORMANCE; Key: KEY_USE_WIC_QUICK;
     Text: '1 = quick views of large JPEGs scaled by the Windows codec (fast); 0 = VersariteViewer''s own decoder. Compare in timing.csv.'),
    (Section: SEC_PERFORMANCE; Key: KEY_REFINE_DELAY;
     Text: 'ms an image must be shown before its full size is decoded (at once when zooming). 0 = at once.'),
    (Section: SEC_PERFORMANCE; Key: KEY_CACHE_SIZE_MB;
     Text: 'Image cache in MB; 0 = automatic (25 % of RAM, 256..4096).'),
    (Section: SEC_PERFORMANCE; Key: KEY_BACKGROUND_SCAN;
     Text: 'Not used yet.'),
    (Section: SEC_PERFORMANCE; Key: KEY_PREVIEW_AHEAD;
     Text: 'Embedded thumbnails read ahead (tiny, instant; shown until the real image is there). 0 = none.'),
    (Section: SEC_PERFORMANCE; Key: KEY_SKIM_ENTER;
     Text: 'Skim mode (only thumbnails, no decoding) while the last this-many ms averaged SkimRate images per second or more. 0 = never skim.'),
    (Section: SEC_PERFORMANCE; Key: KEY_SKIM_RATE;
     Text: 'Average images per second (over SkimEnterMs) that count as fast browsing (1..50). With 4 and 1500 ms: 6 steps within 1.5 s.'),
    (Section: SEC_PERFORMANCE; Key: KEY_SKIM_EXIT;
     Text: 'ms without browsing that end Skim mode: then the real image is decoded.'),
    (Section: SEC_MOUSE; Key: KEY_MOUSE_PROFILE;
     Text: 'The mouse profile file, next to VersariteViewer.ini: which button does what in which zone of the screen. Edit it on the "Mouse & keys" page.'),
    (Section: SEC_MOUSE; Key: KEY_MOUSE_HIDE_TIME;
     Text: 'ms without mouse movement until the cursor hides in the viewer; 0 = never.'),
    (Section: SEC_MOUSE; Key: KEY_ZONES_ENABLED;
     Text: '1 = the four zones of the mouse profile work (default).' + LineEnding
       + '0 = the zones are off: every button does its Anywhere command everywhere.'
       + LineEnding + 'Also the green / red button on the "Mouse & keys" page.'),
    (Section: SEC_MOUSE; Key: KEY_EDGE_WIDTH;
     Text: 'How close to the top / bottom edge of the view the mouse must rest, in pixels '
       + '(default 12, scaled for the screen; 2 .. 60).'),
    (Section: SEC_MOUSE; Key: KEY_ZONE_MENU_SORT;
     Text: 'Browsing order of the zones set to "context menu" on the "Mouse & keys" page '
       + '(written by VersariteViewer when an order is picked from the context menu in such '
       + 'a zone; can be edited here). Four digits, one per zone:' + LineEnding
       + '  1st = top left, 2nd = top right, 3rd = bottom left, 4th = bottom right' + LineEnding
       + 'Each digit:' + LineEnding
       + '  1 = by date, newest first' + LineEnding
       + '  2 = by date, oldest first' + LineEnding
       + '  3 = by name, A - Z' + LineEnding
       + '  4 = by name, Z - A' + LineEnding
       + '  5 = random' + LineEnding
       + 'Default 3333. Zones set to by date / by name / random use that order; with the zones '
       + 'off, the order picked in the context menu ([Navigation] SortMode) counts everywhere.'),
    (Section: SEC_MOUSE; Key: KEY_BOTTOM_EDGE_MS;
     Text: 'With the zones off: the mouse resting this long (ms) at the bottom edge switches '
       + 'zoom mode on / off (the wheel zooms at the mouse instead of going to the next / '
       + 'previous image). Default 1000; 0 = off.'),
    (Section: SEC_MOUSE; Key: KEY_TOP_EDGE_MS;
     Text: 'The mouse resting this long (ms) at the top edge opens the preview strip (the '
       + 'folder''s images; a click opens one). Default 500; 0 = off (the mouse profile '
       + 'command TogglePreview still opens it).'),
    (Section: SEC_MOUSE; Key: KEY_TUTOR_MODE;
     Text: '1 = tutor mode (default): tap Alt twice and point at something - a popup says '
       + 'what a click, double-click, the wheel or a drag does there, and the bottom line how '
       + 'to change it. Alt again (or any other key): gone.' + LineEnding + '0 = off.'),
    (Section: SEC_VIEW; Key: KEY_OVERLAY_SOLID;
     Text: '0 = info and diagnostics lines straight over the image (default).' + LineEnding
       + '1 = on a solid black bar (easier to read on busy images).'),
    (Section: SEC_VIEW; Key: KEY_OVERLAY_COLOR;
     Text: 'Colour of the texts over the image:' + LineEnding
       + 'White   (default)' + LineEnding + 'Yellow' + LineEnding + 'Red'),
    (Section: SEC_VIEW; Key: KEY_PREVIEW_STRIP;
     Text: '1 = the preview strip (the folder''s images along the top) stays open, also after a '
       + 'restart. Written by VersariteViewer when it is switched on / off (right-click menu, '
       + 'Esc, the PreviewStrip command).'),
    (Section: SEC_VIEW; Key: KEY_SMALL_IMAGE_ZOOM;
     Text: 'Small images (icons, tiny pictures): an image smaller than this percentage of the window''s '
       + 'height opens at that size instead of filling the window, where it looks blocky. '
       + '33 = a third of the height (default); 0 = off, small images fill the window as before '
       + '(0 .. 90). The fit command (or the toggle''s second press) still fills the window.'),
    (Section: SEC_RENDERER; Key: KEY_USE_MIPMAPS;
     Text: '1 = smooth reduced images on the GPU (mipmaps).'),
    (Section: SEC_RENDERER; Key: KEY_USE_GPU;
     Text: '1 = draw with OpenGL; 0 = always the CPU renderer.'),
    (Section: SEC_RENDERER; Key: KEY_ZOOM_STEP;
     Text: 'Zoom step per wheel notch (and of the ZoomIn / ZoomOut commands), in percent (1..200).'),
    (Section: SEC_DEBUG; Key: KEY_DECODE_DELAY;
     Text: 'Testing only: every decode waits this many ms first. 0 = off.'),
    (Section: SEC_DEBUG; Key: KEY_SHOW_FPS;
     Text: '1 = show the diagnostics line (key D switches).'),
    (Section: SEC_DEBUG; Key: KEY_TIMING_LOG;
     Text: '1 = one line per displayed image in timing.csv next to VersariteViewer.exe.')
  );

{ The help as written (with "VersariteViewer"); ConfigKeyHelp says it
  for the edition. }
function KeyHelpText(const ASection, AKey: string): string;
var
  I: Integer;
  It: TInfoItem;
  IsPart: Boolean;
begin
  Result := '';
  { [Directories] (Dec 23 2026): the keys' help from their old sections. }
  if SameText(ASection, DirectoriesSection) then
  begin
    if SameText(AKey, KEY_ARCHIVE_DIR) then
      Exit('Archive mode (right-click menu, with Double Commander): the numbered folders '
        + '(00001, 00002 ...) for the archived image series are made in this folder, by Double '
        + 'Commander. Empty = your Pictures folder.');
    if SameText(AKey, KEY_DEBUG_IMAGE_DIR) then
      Exit(KeyHelpText(SEC_DEBUG, KEY_SAVE_IMAGE_DIR));
    Exit(KeyHelpText(SortSection, AKey));
  end;
  if SameText(ASection, SEC_DEBUG) and SameText(AKey, KEY_SAVE_IMAGE_DIR) then
    Exit('Folder for "Save image" (context menu). Empty: your Documents folder, written here at the first save. '
      + 'If the folder can''t be used (wrong path, missing drive), the image goes to your Documents folder.');
  if SameText(ASection, SEC_FILTERS) and SameText(AKey, KEY_FILTER_PINNED) then
    Exit('1 = the filter panel (left edge) stays open (its pin). Written by VersariteViewer. '
      + 'It opens when the mouse rests at the left edge ([Sort] EdgeDelayMs and EdgeWidth), '
      + 'or with the menu entry "Filters".');
  if SameText(ASection, SEC_WINDOW) and SameText(AKey, KEY_CLOSE_MINIMIZES) then
    Exit('1 = the window''s close button (X, top right) and Alt+F4 send VersariteViewer to the '
      + 'taskbar instead of ending it (default; against closing it by accident). "Exit" in the '
      + 'right-click menu, the Exit command of the mouse profile and the settings screen''s '
      + 'Exit still end it. 0 = the close button ends VersariteViewer.');
  if SameText(ASection, SEC_WINDOW) and SameText(AKey, KEY_SIDE_SCREENS) then
    Exit('"Side by side with Total Commander" (right-click menu) with more than one screen: '
      + '0 = both on the screen VersariteViewer is on, each a half (default). 1 = Total '
      + 'Commander goes to another screen, VersariteViewer stays as it is (also fullscreen). '
      + '2 = VersariteViewer goes to another screen, Total Commander stays. With 1 and 2 the '
      + 'windows keep their size (a maximised one is maximised there); already on two screens: '
      + 'nothing moves. Back (the menu entry again): VersariteViewer returns to where it was; '
      + 'Total Commander stays. With one screen: the halves.');
  if SameText(ASection, SEC_STARTUP) and SameText(AKey, KEY_ONLY_ONE_INSTANCE) then
    Exit('1 = only one VersariteViewer (default): an image or folder opened while VersariteViewer runs (e.g. from '
      + 'Total Commander) opens in the running VersariteViewer, which comes to the front. 0 = a new VersariteViewer '
      + 'each time. Read when VersariteViewer starts.');
  if SameText(ASection, SEC_NAVIGATION) and SameText(AKey, KEY_GUARD_UNSAVED) then
    Exit('1 = an image not saved yet (a crop, a pasted image, "Apply filters to a copy", an '
      + 'image from Fiji) is not left by the first step to another image: the info line says '
      + 'so, and the wheel (or key) again after a short pause leaves it (default; against '
      + 'losing it to a wheel turned by accident). 0 = the next step leaves it at once.');
  if SameText(ASection, SEC_NAVIGATION) and SameText(AKey, KEY_RECURSE_FROM_ROOT) then
    Exit('0 = a drive root (C:\, also a network share''s root) is opened without its subfolders, '
      + 'even with Recursive=1: only the images directly in it (default; a whole drive would '
      + 'otherwise be scanned for images). 1 = with its subfolders, like any other folder.');
  if SameText(ASection, SEC_INFOLINE) then
  begin
    IsPart := False;
    for It := Low(TInfoItem) to High(TInfoItem) do
      if SameText(AKey, InfoItemKeys[It]) then
        IsPart := True;
    if SameText(AKey, KEY_INFO_FONT) then
      Exit('The info line''s font, e.g. Segoe UI, Consolas, Arial. Empty = the standard font.');
    if SameText(AKey, KEY_INFO_FONT_SIZE) then
      Exit('The info line''s font size in points (6 .. 72). 0 = the standard size.');
    if IsPart then
      Exit('A part of the info line (bottom): 1 = shown, 0 = left out. The parts appear in the '
      + 'order of these lines: move a line up or down to change the order.' + LineEnding
      + 'FileName, Dimensions (W x H), Folder, Position (12 / 40), Videos (in the folder), '
      + 'Sorting (by date / by name), Zoom (52 % = size on screen, angle), State (loading, '
      + 'skimming, scanning), Animation (frames), Filters ([filtered, auto ...]), Messages '
      + '(what VersariteViewer just did).');
  end;
  if SameText(ASection, SEC_MAGNIFIER) then
  begin
    if SameText(AKey, KEY_LENS_MAG) then
      Exit('The magnifier''s magnification, in percent of what the screen shows (300 = 3 x; '
        + '125 .. 3200). Left drag sideways changes it; written by VersariteViewer on exit.');
    if SameText(AKey, KEY_LENS_SIZE) then
      Exit('The magnifier''s diameter in pixels (80 .. 4000). Left drag up / down changes it; '
        + 'written by VersariteViewer on exit.');
    if SameText(AKey, KEY_LENS_SHARPEN) then
      Exit('The magnifier''s sharpening: 0 off (default), 1 low, 2 high. The wheel changes it; '
        + 'written by VersariteViewer on exit.');
    if SameText(AKey, KEY_AIM_REST) then
      Exit('The aiming loupe: how long the mouse must rest, in milliseconds, until it shows '
        + '(default 500; 100 .. 3000). Shorter = sooner, longer = only when you really stop.');
    if SameText(AKey, KEY_AIM_LOUPE) then
      Exit('The aiming loupe: 1 = on (default), 0 = off. While a frame is drawn in edit mode (and, '
        + 'in the Image Lab, while a measuring line, a reference measurement or a scale bar is '
        + 'placed), resting the mouse for half a second shows a small lens around the pointer, '
        + 'with a cross on the exact point; it follows the mouse and goes a second after the '
        + 'button is released, or when the mouse moves on quickly.');
  end;
  if SameText(ASection, SEC_FILTERS) and SameText(AKey, KEY_AUTO_FILTER) then
    Exit('1 = Auto black / white point for every image from the start (default): each image is '
      + 'stretched to its own range, "[auto]" in the info line. 0 = off at the start. '
      + 'Double-click Auto on the filter panel switches it for the session.');
  if SameText(ASection, SortSection) or SameText(ASection, FileManagerSection) then
  begin
    if SameText(AKey, KEY_SORT_EDGE_DELAY) then
      Exit('ms the mouse rests at the right edge of the window until the sort panel opens (default 500). '
        + '0 = never (the menu entry "Sort panel (side menu)" and the mouse profile command SortPanel '
        + 'still open it).');
    if SameText(AKey, KEY_SORT_EDGE_WIDTH) then
      Exit('How close to the right edge the mouse must rest to open the sort panel, in pixels '
        + '(default 12, scaled for the screen; 2..60). Larger = easier to hit in a window.');
    if SameText(AKey, KEY_SORT_PANEL_LINES) then
      Exit('How many folder rows the sort panel is laid out for (the rows grow to fill it); '
        + 'more folders: the wheel scrolls. 0 = elastic (default: the rows shrink to fit, down to '
        + 'a small font). At most as many as fit at the smallest row (about 30 on a full-HD '
        + 'screen); a smaller window scrolls sooner. Try 20.');
    if SameText(AKey, KEY_SORT_PINNED) then
      Exit('1 = the sort panel stays open after a copy / move (its pin). Written by VersariteViewer.');
    if SameText(AKey, KEY_MANAGER_TRANSPARENCY) then
      Exit('How see-through the "Folder lists" window is (right double-click on the sort panel''s '
        + 'title), in percent: 0 = opaque, 15 = default, at most 80. Read each time the window opens.');
    if SameText(AKey, KEY_DELETED_FOLDER) then
      Exit('Where "Delete current image" moves files (VersariteViewer never really deletes). '
        + 'Empty = "VersariteViewer deleted files" in your Documents folder.');
    if SameText(AKey, KEY_IMAGE_FOLDER) then
      Exit('Rapid sorting (right-click menu) sorts into Selection1 .. Selection9 and '
        + 'Selection0 in this folder (made when missing); keys 1 .. 0 move the image there. '
        + 'Filled in with your Pictures folder. RapidFolder1 .. RapidFolder0 can name other '
        + 'folders, one per key.');
    if (Pos(LowerCase(KEY_RAPID_FOLDER), LowerCase(AKey)) = 1)
      and (Length(AKey) = Length(KEY_RAPID_FOLDER) + 1) then
      Exit('Rapid sorting: the folder key ' + Copy(AKey, Length(KEY_RAPID_FOLDER) + 1, 1)
        + ' moves the image into. A full path (D:\Sorted\Good), or a name, which is a folder in '
        + 'DefaultImageFolder. Empty = Selection' + Copy(AKey, Length(KEY_RAPID_FOLDER) + 1, 1)
        + ' in DefaultImageFolder (default). Made when missing; read when Rapid sorting is '
        + 'switched on.');
    if SameText(AKey, KEY_TC_SLIDE_SHOW) then
      Exit('Dir preview: 1 = the folder''s images keep playing also with '
        + 'VersariteViewer in front (it has the focus: the keys and buttons work on it, e.g. '
        + 'DirPreviewLonger / DirPreviewShorter) - a slide show, until the dir preview is '
        + 'switched off in the right-click menu. 0 = the preview waits while VersariteViewer has '
        + 'the focus, and goes on when the file manager is in front again (default). The command '
        + 'SlideShowMode (on the "Mouse & keys" page) switches it; written by VersariteViewer.');
    if SameText(AKey, KEY_DIR_PREVIEW_STEP) then
      Exit('Dir preview: how many milliseconds the commands DirPreviewLonger / '
        + 'DirPreviewShorter (assign them to a key or mouse button on the "Mouse & keys" page) '
        + 'add to or take from DirPreviewDelayMs (default 100; 10 .. 10000). Shorter goes down '
        + 'to 0 = paused; longer goes on (the slide show from the image shown, the dir preview '
        + 'with the folder''s next). The new time is written to DirPreviewDelayMs at once.');
    if SameText(AKey, KEY_SHOW_DIR_HINT) then
      Exit('1 = a hint in the middle of the view for 3 s when a new, empty folder list comes up '
        + 'or Rapid sorting is switched on / off. 0 = none (default).');
    if SameText(AKey, KEY_LIST) then
      Exit('The folder list shown (1 = [DirList1], ...). The arrows in the panel''s top line '
        + 'go through the lists; after the last one comes a new, empty list. Written by VersariteViewer.');
    if SameText(AKey, KEY_ICON_FOLDER) then
      Exit('Folder with .ico / .png icons for the sort panel. Empty = "icons" next to VersariteViewer.exe.');
    if SameText(AKey, KEY_FOLLOW_TC) then
      Exit('Follow the file manager (DirManager): 0 = no (default); 1 = when its active panel '
        + 'changes folder, VersariteViewer opens that folder; 2 = also the image under its cursor '
        + '(VersariteViewer as the file manager''s viewer). Also in the right-click menu.');
    if SameText(AKey, KEY_SHOW_IN_FM) then
      Exit('A click on a sort button shows its folder in the file manager (Double Commander; '
        + 'Total Commander can''t be told): 0 = no; 1 = in its inactive panel (default: the active '
        + 'one, which VersariteViewer may follow, stays); 2 = in its active panel. '
        + 'Only while it runs.');
    if SameText(AKey, KEY_TOTAL_COMMANDER) then
      Exit('Total Commander (TOTALCMD64.EXE) for "Side by side". Empty = found by VersariteViewer.');
    if SameText(AKey, KEY_DOUBLE_COMMANDER) then
      Exit('Double Commander (doublecmd.exe, the build with the remote control patch). Needed: '
        + 'empty (or not there), VersariteViewer does not connect to Double Commander at all and '
        + 'shows a notice instead.');
    if SameText(AKey, KEY_DC_THUMBNAILS) then
      Exit('Double Commander''s thumbnail view, switched on once when a freshly started Double '
        + 'Commander connects: 0 = no (default); 1 = in its inactive panel; 2 = in its active panel.');
    if SameText(AKey, KEY_CURSOR_SYNC) then
      Exit('Following Double Commander in mode 2 (FollowDirManager=2): the image VersariteViewer shows goes '
        + 'under Double Commander''s cursor (its folder too) once it has stayed this many '
        + 'milliseconds, so skimming doesn''t make it jump. 0 = never, else 100 to 3000. Default 300. Not during a '
        + 'slide show or the dir preview.');
    if SameText(AKey, KEY_DIR_MANAGER) then
      Exit('The file manager VersariteViewer works with (side by side, follow, sort buttons): '
        + '0 = none (default: no file manager features, no notices); 1 = Double Commander '
        + '(its remote control must be on); 2 = Total Commander (Windows only). Each needs its '
        + 'program''s path in [Directories] (DoubleCommander= / TotalCommander=); no installation is '
        + 'looked for. Takes effect at the next start.');
    if SameText(AKey, KEY_DIR_PREVIEW_FILES) then
      Exit('Dir preview (right-click menu): with the file manager''s cursor on a '
        + 'folder, its first images play as a slide show, round and round, in the order of the '
        + 'images (name / date / random). How many: default 3; 0 = all.');
    if SameText(AKey, KEY_DIR_PREVIEW_DELAY) then
      Exit('Slide show and dir preview: how long each image stays, in '
        + 'milliseconds (default 1000; 0 .. 60000; 0 = paused: the image stays until '
        + 'DirPreviewLonger). The dir preview shows the quick views (speed first), the full size '
        + 'only with DirPreviewFiles=0 and more than 1000 ms, or paused.');
    if Pos('Slot', AKey) = 1 then
      Exit('A sort panel folder (Folder, Name, Color, Icon). Set on the panel: drop a folder on it, '
        + 'or its "..." menu. Colors: Green, Blue, Red, Yellow, Orange, Purple, Cyan, Grey.');
    if Pos('Recent', AKey) = 1 then
      Exit('A folder used recently for the sort panel (written by VersariteViewer).');
  end;
  for I := Low(KeyHelpTable) to High(KeyHelpTable) do
    if SameText(KeyHelpTable[I].Section, ASection)
      and SameText(KeyHelpTable[I].Key, AKey) then
      Exit(KeyHelpTable[I].Text);
end;

function ConfigKeyHelp(const ASection, AKey: string): string;
begin
  Result := EditionText(KeyHelpText(ASection, AKey));
  { An edition's own key (1.1, uEdition). }
  if Result = '' then
    Result := EditionKeyHelp(ASection, AKey);
end;

{$IFDEF WINDOWS}
function MViewSHGetFolderPathW(hwnd: PtrUInt; csidl: LongInt; hToken: PtrUInt;
  dwFlags: LongWord; pszPath: PWideChar): LongInt; stdcall;
  external 'shell32.dll' name 'SHGetFolderPathW';
{$ENDIF}

{ The user's Documents folder (also when it was moved, e.g. to
  OneDrive), with a trailing delimiter. }
function UserDocumentsDirectory: string;
{$IFDEF WINDOWS}
const
  CSIDL_PERSONAL_FOLDER = 5;
var
  Buf: array[0..1023] of WideChar;
{$ENDIF}
begin
  Result := '';
  {$IFDEF WINDOWS}
  FillChar(Buf, SizeOf(Buf), 0);
  if MViewSHGetFolderPathW(0, CSIDL_PERSONAL_FOLDER, 0, 0, @Buf[0]) = 0 then
    Result := string(UTF8Encode(UnicodeString(PWideChar(@Buf[0]))));
  {$ENDIF}
  if Result = '' then
    Result := IncludeTrailingPathDelimiter(GetUserDir) + 'Documents';
  Result := IncludeTrailingPathDelimiter(Result);
end;

function UserPicturesDirectory: string;
{$IFDEF WINDOWS}
const
  CSIDL_MYPICTURES_FOLDER = $27;
var
  Buf: array[0..1023] of WideChar;
{$ENDIF}
begin
  Result := '';
  {$IFDEF WINDOWS}
  FillChar(Buf, SizeOf(Buf), 0);
  if MViewSHGetFolderPathW(0, CSIDL_MYPICTURES_FOLDER, 0, 0, @Buf[0]) = 0 then
    Result := string(UTF8Encode(UnicodeString(PWideChar(@Buf[0]))));
  {$ENDIF}
  if Result = '' then
    Result := IncludeTrailingPathDelimiter(GetUserDir) + 'Pictures';
  Result := IncludeTrailingPathDelimiter(Result);
end;

function TConfig.FileManagerProgram: string;
begin
  case FDirManager of
    dmTotalCommander:  Result := FTotalCommander;
    dmDoubleCommander: Result := FDoubleCommander;
  else
    Result := '';
  end;
end;

function TConfig.SaveDirectory: string;
var
  Ini: TMemIniFile;
begin
  if Trim(FSaveImageDir) <> '' then
    Exit(IncludeTrailingPathDelimiter(Trim(FSaveImageDir)));
  FSaveImageDir := UserDocumentsDirectory;
  Result := FSaveImageDir;
  try
    { In memory, then one safe write (uSafeFile). }
    Ini := OpenIniFile(FIniFileName);
    try
      WriteDirectories(Ini);
      CommitIni(Ini, FIniFileName, False);
    finally
      Ini.Free;
    end;
  except
    { Read-only folder: used for this session only. }
  end;
end;

function TConfig.MouseProfileFileName: string;
var
  Name: string;
begin
  Name := Trim(FMouseProfile);
  if Name = '' then
    Name := 'Default.mouse';
  if ExtractFilePath(Name) = '' then
    Result := ExtractFilePath(FIniFileName) + Name
  else
    Result := Name;
end;

procedure TConfig.SaveWindowBounds;
var
  Ini: TMemIniFile;
begin
  if FWidth <= 0 then
    Exit;
  try
    { In memory, then one safe write (uSafeFile). }
    Ini := OpenIniFile(FIniFileName);
    try
      Ini.WriteInteger(SEC_WINDOW, KEY_LEFT, FLeft);
      Ini.WriteInteger(SEC_WINDOW, KEY_TOP, FTop);
      Ini.WriteInteger(SEC_WINDOW, KEY_WIDTH, FWidth);
      Ini.WriteInteger(SEC_WINDOW, KEY_HEIGHT, FHeight);
      CommitIni(Ini, FIniFileName, False);
    finally
      Ini.Free;
    end;
  except
    { A read-only folder: the window just opens at its default place. }
  end;
end;

function TConfig.ZoneMenuSort(AZone: Integer): TSortMode;
var
  Digit: Integer;
begin
  Digit := 0;
  if (AZone >= 0) and (AZone < 4) and (Length(FZoneMenuSort) > AZone) then
    Digit := Ord(FZoneMenuSort[AZone + 1]) - Ord('0');
  if (Digit < 1) or (Digit > Ord(High(TSortMode)) + 1) then
    Digit := 3;
  Result := TSortMode(Digit - 1);
end;

procedure TConfig.SetZoneMenuSort(AZone: Integer; AMode: TSortMode);
var
  S: string;
  I: Integer;
  Ini: TMemIniFile;
begin
  if (AZone < 0) or (AZone > 3) then
    Exit;
  { Four valid digits first (a hand-edited or short value). }
  SetLength(S, 4);
  for I := 0 to 3 do
    S[I + 1] := Chr(Ord('1') + Ord(ZoneMenuSort(I)));
  S[AZone + 1] := Chr(Ord('1') + Ord(AMode));
  if S = FZoneMenuSort then
    Exit;
  FZoneMenuSort := S;
  try
    Ini := OpenIniFile(FIniFileName);
    try
      Ini.WriteString(SEC_MOUSE, KEY_ZONE_MENU_SORT, FZoneMenuSort);
      CommitIni(Ini, FIniFileName, False);
    finally
      Ini.Free;
    end;
  except
    { A read-only folder: it just isn't remembered. }
  end;
end;

procedure TConfig.SavePreviewStrip;
var
  Ini: TMemIniFile;
begin
  try
    Ini := OpenIniFile(FIniFileName);
    try
      Ini.WriteBool(SEC_VIEW, KEY_PREVIEW_STRIP, FPreviewStrip);
      CommitIni(Ini, FIniFileName, False);
    finally
      Ini.Free;
    end;
  except
    { A read-only folder: it just isn't remembered. }
  end;
end;

procedure TConfig.Validate;
begin
  FPanelOpacity := EnsureRange(FPanelOpacity, 20, 100);
  if FSortEdgeDelayMs < 0 then
    FSortEdgeDelayMs := 0;
  if (FSortEdgeDelayMs > 0) and (FSortEdgeDelayMs < 200) then
    FSortEdgeDelayMs := 200;
  if FSortEdgeWidth < 2 then
    FSortEdgeWidth := 2;
  if FSortEdgeWidth > 60 then
    FSortEdgeWidth := 60;
  if FSortPanelLines < 0 then
    FSortPanelLines := 0;
  if FSortPanelLines > 200 then
    FSortPanelLines := 200;
  if FPreloadCount < 0 then
    FPreloadCount := 0;
  if FPreloadCount > 20 then
    FPreloadCount := 20;
  if FPreloadBehind < 0 then
    FPreloadBehind := 0;
  if FPreloadBehind > 10 then
    FPreloadBehind := 10;

  if (FDecodeThreads < 0) or (FDecodeThreads > 16) then
    FDecodeThreads := 0;
  if FRefineDelayMs < 0 then
    FRefineDelayMs := 0;
  if FRefineDelayMs > 60000 then
    FRefineDelayMs := 60000;

  { 0 = automatic; otherwise at least 32 MB. }
  if FCacheSizeMB < 0 then
    FCacheSizeMB := 0;
  if (FCacheSizeMB > 0) and (FCacheSizeMB < 32) then
    FCacheSizeMB := 32;

  if FPreviewAhead < 0 then
    FPreviewAhead := 0;
  if FPreviewAhead > 50 then
    FPreviewAhead := 50;
  { 0 = never skim. }
  if FSkimEnterMs < 0 then
    FSkimEnterMs := 0;
  if FSkimEnterMs > 60000 then
    FSkimEnterMs := 60000;
  if (FSkimRate < 1) or (FSkimRate > 50) then
    FSkimRate := 4;
  if (FSkimExitMs < 50) or (FSkimExitMs > 10000) then
    FSkimExitMs := 250;

  if FMouseHideTime < 0 then
    FMouseHideTime := 0;

  if (FZoomStepPercent < 1) or (FZoomStepPercent > 200) then
    FZoomStepPercent := 20;
  if (FSmallImageZoom < 0) or (FSmallImageZoom > 90) then
    FSmallImageZoom := 33;

  if FDecodeDelayMs < 0 then
    FDecodeDelayMs := 0;
  if FDecodeDelayMs > 60000 then
    FDecodeDelayMs := 60000;
end;

end.
