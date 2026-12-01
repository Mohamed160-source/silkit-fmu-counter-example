@echo off
setlocal EnableExtensions EnableDelayedExpansion
rem Build 64-bit CounterSender.fmu and CounterReceiver.fmu.
rem Visual Studio: cmake -A x64. If that generator is unavailable and
rem x86_64-w64-mingw32-gcc is on PATH, configure with cmake\mingw-w64-x86_64.cmake.
rem A Linux .so already stored in prebuilt\ is kept in the new FMU.

set "ROOT=%~dp0.."
pushd "%ROOT%" || exit /b 1
set "ROOT=%CD%"
set "BUILD=%ROOT%\build"

where cmake >nul 2>&1
if errorlevel 1 (
  echo cmake was not found on PATH.
  popd
  exit /b 1
)

if not exist "%BUILD%\CMakeCache.txt" (
  cmake -S "%ROOT%" -B "%BUILD%" -A x64 -DCMAKE_BUILD_TYPE=Release
  if errorlevel 1 (
    where x86_64-w64-mingw32-gcc >nul 2>&1
    if errorlevel 1 (
      echo.
      echo Configure with -A x64 failed, and x86_64-w64-mingw32-gcc was not found.
      echo Install Visual Studio with the C++ workload, or MinGW-w64 x86_64, then delete the build folder and run this script again.
      echo MinGW command:
      echo   cmake -S . -B build -G "MinGW Makefiles" -DCMAKE_TOOLCHAIN_FILE=cmake/mingw-w64-x86_64.cmake -DCMAKE_BUILD_TYPE=Release
      popd
      exit /b 1
    )
    echo -A x64 failed. Retrying with the x86_64 MinGW toolchain.
    rmdir /s /q "%BUILD%" 2>nul
    cmake -S "%ROOT%" -B "%BUILD%" -G "MinGW Makefiles" -DCMAKE_TOOLCHAIN_FILE="%ROOT%\cmake\mingw-w64-x86_64.cmake" -DCMAKE_BUILD_TYPE=Release
    if errorlevel 1 (
      popd
      exit /b 1
    )
  )
)

cmake --build "%BUILD%" --config Release --parallel
if errorlevel 1 (
  echo Build failed.
  popd
  exit /b 1
)

call :find_dll CounterSender SENDER_DLL
call :find_dll CounterReceiver RECEIVER_DLL
if not defined SENDER_DLL (
  echo Could not find CounterSender.dll under build\.
  popd
  exit /b 1
)
if not defined RECEIVER_DLL (
  echo Could not find CounterReceiver.dll under build\.
  popd
  exit /b 1
)

call :extract_linux CounterSender SENDER_SO
call :extract_linux CounterReceiver RECEIVER_SO

call :package CounterSender "fmus\CounterSender\sender.c" "!SENDER_DLL!" "!SENDER_SO!"
if errorlevel 1 (
  popd
  exit /b 1
)
call :package CounterReceiver "fmus\CounterReceiver\receiver.c" "!RECEIVER_DLL!" "!RECEIVER_SO!"
if errorlevel 1 (
  popd
  exit /b 1
)

echo.
echo FMUs:
dir /b "%ROOT%\prebuilt\*.fmu" "%BUILD%\*.fmu"
popd
exit /b 0

:find_dll
set "%~2="
for /f "delims=" %%F in ('dir /s /b "%BUILD%\%~1.dll" 2^>nul') do (
  echo %%F | findstr /I /C:"\staging\" >nul
  if errorlevel 1 set "%~2=%%F"
)
exit /b 0

:extract_linux
set "%~2="
set "STAGE=%BUILD%\linux-from-prebuilt\%~1"
if not exist "%ROOT%\prebuilt\%~1.fmu" exit /b 0
where tar >nul 2>&1
if errorlevel 1 (
  echo tar was not found. The new FMU will not keep the Linux binary from prebuilt\%~1.fmu.
  exit /b 0
)
rmdir /s /q "%STAGE%" 2>nul
mkdir "%STAGE%" 2>nul
tar -xf "%ROOT%\prebuilt\%~1.fmu" -C "%STAGE%" binaries/x86_64-linux/%~1.so
if exist "%STAGE%\binaries\x86_64-linux\%~1.so" set "%~2=%STAGE%\binaries\x86_64-linux\%~1.so"
exit /b 0

:package
set "PKG_NAME=%~1"
set "PKG_SRC=%~2"
set "PKG_DLL=%~3"
set "PKG_SO=%~4"
if not exist "%PKG_DLL%" (
  echo Missing DLL for %PKG_NAME%: %PKG_DLL%
  exit /b 1
)
if exist "%PKG_SO%" (
  call :package_one "%ROOT%\build\%PKG_NAME%.fmu" -DLIB_LINUX="%PKG_SO%"
  if errorlevel 1 exit /b 1
  call :package_one "%ROOT%\prebuilt\%PKG_NAME%.fmu" -DLIB_LINUX="%PKG_SO%"
  exit /b !ERRORLEVEL!
)
call :package_one "%ROOT%\build\%PKG_NAME%.fmu"
if errorlevel 1 exit /b 1
call :package_one "%ROOT%\prebuilt\%PKG_NAME%.fmu"
exit /b !ERRORLEVEL!

:package_one
cmake -DNAME="%PKG_NAME%" -DXML="%ROOT%\fmus\%PKG_NAME%\modelDescription.xml" -DSTAGING="%BUILD%\staging-merge\%PKG_NAME%" -DSOURCE_DIR="%ROOT%" -DMODEL_SOURCE="%ROOT%\%PKG_SRC%" -DLIB_WINDOWS="%PKG_DLL%" %~2 -DOUT="%~1" -P "%ROOT%\cmake\package_fmu.cmake"
exit /b %ERRORLEVEL%
