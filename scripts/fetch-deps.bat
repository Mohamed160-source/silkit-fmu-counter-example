@echo off
setlocal EnableExtensions EnableDelayedExpansion
rem Download 64-bit SIL Kit and the x64 FMU Importer into third_party\dist.
rem Re-runnable: existing tools are left in place.
rem
rem SIL Kit:      SilKit-5.0.8-Win-x86_64-VS2019.zip
rem FMU Importer: SilKitFmuImporter-1.8.1-xPlatform-x64.zip
rem That importer package already contains the 64-bit SilKit.dll next to FmuImporter.exe.

set "ROOT=%~dp0.."
pushd "%ROOT%" || exit /b 1
set "ROOT=%CD%"
set "DEST=%ROOT%\third_party\dist"
set "SILKIT_VERSION=5.0.8"
set "IMPORTER_VERSION=1.8.1"
set "WORK=%TEMP%\silkit-fmu-deps-%RANDOM%"
mkdir "%DEST%" 2>nul
mkdir "%WORK%" || exit /b 1

where curl.exe >nul 2>&1
if errorlevel 1 (
  echo curl.exe was not found. Windows 10 and later include it.
  goto :fail
)
where tar >nul 2>&1
if errorlevel 1 (
  echo tar.exe was not found. Windows 10 and later include it.
  goto :fail
)

call :have_file "%DEST%\sil-kit" sil-kit-registry.exe
if errorlevel 1 (
  set "ZIP=%WORK%\silkit.zip"
  set "URL=https://github.com/vectorgrp/sil-kit/releases/download/v%SILKIT_VERSION%/SilKit-%SILKIT_VERSION%-Win-x86_64-VS2019.zip"
  set "SHA=80b4e34f7f322805f83ada410b25672bc74ec5c96871cf9865fde0cb8b114412"
  echo Downloading !URL!
  curl.exe -fL --retry 3 --retry-delay 2 -o "!ZIP!" "!URL!"
  if errorlevel 1 goto :fail
  call :checksha "!ZIP!" "!SHA!"
  if errorlevel 1 goto :fail
  if exist "%DEST%\sil-kit" rmdir /s /q "%DEST%\sil-kit"
  mkdir "%DEST%\sil-kit"
  tar -xf "!ZIP!" -C "%DEST%\sil-kit"
  if errorlevel 1 goto :fail
)

call :have_file "%DEST%\fmu-importer" FmuImporter.exe
if errorlevel 1 (
  set "ZIP=%WORK%\importer.zip"
  set "URL=https://github.com/vectorgrp/sil-kit-fmu-importer/releases/download/v%IMPORTER_VERSION%/SilKitFmuImporter-%IMPORTER_VERSION%-xPlatform-x64.zip"
  set "SHA=6e65344db0e85bbc4ba6ff55c8bf68a0e415270187b4c5422ce4f9d1d00bafd7"
  echo Downloading !URL!
  curl.exe -fL --retry 3 --retry-delay 2 -o "!ZIP!" "!URL!"
  if errorlevel 1 goto :fail
  call :checksha "!ZIP!" "!SHA!"
  if errorlevel 1 goto :fail
  if exist "%DEST%\fmu-importer" rmdir /s /q "%DEST%\fmu-importer"
  mkdir "%DEST%\fmu-importer"
  tar -xf "!ZIP!" -C "%DEST%\fmu-importer"
  if errorlevel 1 goto :fail
)

echo SIL Kit registry:
call :first_file "%DEST%\sil-kit" sil-kit-registry.exe REGISTRY_EXE
echo   !REGISTRY_EXE!
echo FMU Importer:
call :first_file "%DEST%\fmu-importer" FmuImporter.exe IMPORTER_EXE
echo   !IMPORTER_EXE!
echo.
echo FmuImporter.exe in the xPlatform x64 package needs the .NET 10 runtime:
echo   https://dotnet.microsoft.com/download/dotnet/10.0
echo Check with:  dotnet --list-runtimes
rmdir /s /q "%WORK%" 2>nul
popd
exit /b 0

:fail
rmdir /s /q "%WORK%" 2>nul
popd
exit /b 1

:have_file
dir /s /b "%~1\%~2" >nul 2>&1
exit /b %ERRORLEVEL%

:first_file
set "%~3="
for /f "delims=" %%F in ('dir /s /b "%~1\%~2" 2^>nul') do (
  if not defined %~3 set "%~3=%%F"
)
exit /b 0

:checksha
set "GOT="
for /f "skip=1 delims=" %%H in ('certutil -hashfile "%~1" SHA256') do (
  if not defined GOT set "GOT=%%H"
)
set "GOT=!GOT: =!"
if /I not "!GOT!"=="%~2" (
  echo Checksum mismatch for %~1
  echo   expected %~2
  echo   got      !GOT!
  exit /b 1
)
exit /b 0
