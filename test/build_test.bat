@echo off
rem Builds and runs the VersariteViewer tests (TestNavigation.lpr, TestExif.lpr,
rem TestMouse.lpr, TestSort.lpr, TestFilters.lpr, TestLif.lpr, TestNd2.lpr,
rem TestCalibrations.lpr, TestFileManager.lpr, TestGif.lpi, TestExtensions.lpi, TestStl.lpi, TestGifJoin.lpi).
rem Double-click this file, or run it from a command prompt.
rem It uses the Free Pascal compiler that comes with Lazarus, so fpc
rem does not need to be on the PATH.

setlocal
set FPC=C:\lazarus\fpc\3.2.2\bin\x86_64-win64\fpc.exe
rem TestGif, TestExtensions and TestStl need BGRABitmap, so they are built by
rem lazbuild (packages).
set LAZBUILD=C:\lazarus\lazbuild.exe

rem Work in the folder this .bat file is in (test\).
cd /d "%~dp0"

if not exist "%FPC%" (
  echo Free Pascal compiler not found at:
  echo   %FPC%
  echo Edit the FPC line at the top of this file to point to your fpc.exe.
  pause
  exit /b 1
)

echo Compiling TestNavigation.lpr ...
"%FPC%" -FU. -Fu..\source\core -Fu..\source\imaging -Fu..\source\utility TestNavigation.lpr
if errorlevel 1 goto failed

echo Compiling TestExif.lpr ...
"%FPC%" -FU. -Fu..\source\imaging TestExif.lpr
if errorlevel 1 goto failed

echo Compiling TestMouse.lpr ...
"%FPC%" -FU. -Fu..\source\mouse -Fu..\source\core TestMouse.lpr
if errorlevel 1 goto failed

echo Compiling TestSort.lpr ...
"%FPC%" -FU. -Fu..\source\utility -Fu..\source\config TestSort.lpr
if errorlevel 1 goto failed

echo Compiling TestFilters.lpr ...
"%FPC%" -FU. -Fu..\source\utility TestFilters.lpr
if errorlevel 1 goto failed

echo Compiling TestLif.lpr ...
"%FPC%" -FU. -Fu..\source\microscopy -Fu..\source\core -Fu..\source\utility TestLif.lpr
if errorlevel 1 goto failed

echo Compiling TestNd2.lpr ...
"%FPC%" -FU. -Fu..\source\microscopy -Fu..\source\core -Fu..\source\utility TestNd2.lpr
if errorlevel 1 goto failed

echo Compiling TestCalibrations.lpr ...
"%FPC%" -FU. -Fu..\source\microscopy -Fu..\source\utility TestCalibrations.lpr
if errorlevel 1 goto failed

echo Compiling TestFileManager.lpr ...
"%FPC%" -FU. -Fu..\source\utility TestFileManager.lpr
if errorlevel 1 goto failed

set GIFTEST=0
if exist "%LAZBUILD%" (
  echo Building TestGif.lpi with lazbuild ...
  "%LAZBUILD%" -q TestGif.lpi
  if errorlevel 1 goto failed
  echo Building TestExtensions.lpi with lazbuild ...
  "%LAZBUILD%" -q TestExtensions.lpi
  if errorlevel 1 goto failed
  echo Building TestStl.lpi with lazbuild ...
  "%LAZBUILD%" -q TestStl.lpi
  if errorlevel 1 goto failed
  echo Building TestGifJoin.lpi with lazbuild ...
  "%LAZBUILD%" -q TestGifJoin.lpi
  if errorlevel 1 goto failed
  set GIFTEST=1
) else (
  echo lazbuild not found at %LAZBUILD%: TestGif, TestExtensions and TestStl skipped.
  echo Edit the LAZBUILD line at the top of this file, or build TestGif.lpi in Lazarus.
)

echo.
TestNavigation.exe
echo.
TestExif.exe
echo.
TestMouse.exe
echo.
TestSort.exe
echo.
TestFilters.exe
echo.
TestLif.exe
echo.
TestNd2.exe
echo.
TestCalibrations.exe
echo.
TestFileManager.exe
echo.
if "%GIFTEST%"=="1" TestGif.exe
echo.
if "%GIFTEST%"=="1" TestExtensions.exe
echo.
if "%GIFTEST%"=="1" TestStl.exe
echo.
if "%GIFTEST%"=="1" TestGifJoin.exe
echo.
pause
exit /b 0

:failed
echo.
echo Compilation failed, see the messages above.
pause
exit /b 1
