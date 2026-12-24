unit uArchiveFolder;

{
  Unit: uArchiveFolder

  Purpose
  -------
  Archive mode's folders (Dec 23 2026, user): the next free number in
  ArchiveDir (00001, 00002, ...: one more than the highest five-digit
  folder there, so a renamed one doesn't count), and the new folder's
  date set to the first archived image's: Windows its creation time,
  elsewhere (no creation time to set) its modification time.

  Threads
  -------
  Any.

  Uses (MView units)
  ------------------
  none
  Libraries: SysUtils (Windows: kernel32)

  Used by
  -------
  uMView (Archive mode)
}

{$mode ObjFPC}{$H+}

interface

uses
  SysUtils;

type
  { A file's date as the folder gets it. }
  TArchiveTime = record
    Valid: Boolean;
    {$IFDEF WINDOWS}
    Creation: Int64;              { FILETIME, UTC }
    {$ENDIF}
    Modified: TDateTime;          { local }
  end;

{ '00001' if ADir has no numbered folder, else the highest + 1. }
function NextArchiveName(const ADir: string): string;
{ AFile's creation time (Windows; elsewhere its modification time). }
function ReadArchiveTime(const AFile: string): TArchiveTime;
{ AFolder gets it (Windows: creation time; elsewhere: modification time). }
function ApplyArchiveTime(const AFolder: string; const ATime: TArchiveTime): Boolean;

implementation

{$IFDEF WINDOWS}
uses
  Windows;
{$ENDIF}

const
  NameDigits = 5;

function IsNumberName(const AName: string): Boolean;
var
  C: Char;
begin
  Result := Length(AName) = NameDigits;
  if Result then
    for C in AName do
      if not (C in ['0'..'9']) then
        Exit(False);
end;

function NextArchiveName(const ADir: string): string;
var
  Info: TSearchRec;
  Highest: Integer;
begin
  Highest := 0;
  if FindFirst(IncludeTrailingPathDelimiter(ADir) + AllFilesMask, faDirectory, Info) = 0 then
  try
    repeat
      if ((Info.Attr and faDirectory) <> 0) and IsNumberName(Info.Name) then
        if StrToInt(Info.Name) > Highest then
          Highest := StrToInt(Info.Name);
    until FindNext(Info) <> 0;
  finally
    SysUtils.FindClose(Info);
  end;
  Result := Format('%.*d', [NameDigits, Highest + 1]);
end;

function ReadArchiveTime(const AFile: string): TArchiveTime;
{$IFDEF WINDOWS}
var
  Data: TWin32FileAttributeData;
{$ENDIF}
var
  Age: LongInt;
begin
  Result := Default(TArchiveTime);
  Age := FileAge(AFile);
  if Age <> -1 then
  begin
    Result.Modified := FileDateToDateTime(Age);
    Result.Valid := True;
  end;
  {$IFDEF WINDOWS}
  Data := Default(TWin32FileAttributeData);
  if GetFileAttributesExW(PWideChar(UnicodeString(AFile)), GetFileExInfoStandard, @Data) then
  begin
    Result.Creation := Int64(Data.ftCreationTime);
    Result.Valid := True;
  end;
  {$ENDIF}
end;

function ApplyArchiveTime(const AFolder: string; const ATime: TArchiveTime): Boolean;
{$IFDEF WINDOWS}
const
  FILE_WRITE_ATTRIBUTES = $0100;
var
  H: THandle;
  Creation: TFileTime;
{$ENDIF}
begin
  Result := False;
  if not ATime.Valid then
    Exit;
  {$IFDEF WINDOWS}
  if ATime.Creation = 0 then
    Exit;
  { A folder opens only with FILE_FLAG_BACKUP_SEMANTICS. }
  H := CreateFileW(PWideChar(UnicodeString(ExcludeTrailingPathDelimiter(AFolder))),
    FILE_WRITE_ATTRIBUTES, FILE_SHARE_READ or FILE_SHARE_WRITE or FILE_SHARE_DELETE, nil,
    OPEN_EXISTING, FILE_FLAG_BACKUP_SEMANTICS, 0);
  if H = INVALID_HANDLE_VALUE then
    Exit;
  try
    Creation := TFileTime(ATime.Creation);
    Result := SetFileTime(H, @Creation, nil, nil);
  finally
    CloseHandle(H);
  end;
  {$ELSE}
  Result := FileSetDate(ExcludeTrailingPathDelimiter(AFolder), DateTimeToFileDate(ATime.Modified)) = 0;
  {$ENDIF}
end;

end.
