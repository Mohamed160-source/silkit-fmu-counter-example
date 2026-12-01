@echo off
setlocal EnableExtensions EnableDelayedExpansion
rem Start sil-kit-registry, both 64-bit FMU Importer processes, and
rem sil-kit-system-controller. StopTime in the importer YAML ends the run.
rem Logs are written to logs\.
rem
rem On the way out this script stops sil-kit-registry.exe,
rem sil-kit-system-controller.exe, and FmuImporter.exe by image name.
rem Do not run it while another SIL Kit session you care about is using
rem those same executables.

set "ROOT=%~dp0.."
pushd "%ROOT%" || exit /b 1
set "ROOT=%CD%"

if not defined SENDER_CONFIG set "SENDER_CONFIG=%ROOT%\config\Sender.importer.yaml"
if not defined RECEIVER_CONFIG set "RECEIVER_CONFIG=%ROOT%\config\Receiver.importer.yaml"
if not defined SENDER_SYNC set "SENDER_SYNC=synchronized"
if not defined RECEIVER_SYNC set "RECEIVER_SYNC=synchronized"
if not defined EXTRA_RECEIVER set "EXTRA_RECEIVER=0"
if not defined EXTRA_RECEIVER_CONFIG set "EXTRA_RECEIVER_CONFIG=%RECEIVER_CONFIG%"
if not defined EXTRA_RECEIVER_SYNC set "EXTRA_RECEIVER_SYNC=%RECEIVER_SYNC%"
if not defined REGISTRY_PORT set "REGISTRY_PORT=8500"
if not defined LOG_DIR set "LOG_DIR=%ROOT%\logs"
if not defined WAIT_SECONDS set "WAIT_SECONDS=45"

call :pick_fmu CounterSender "%SENDER_FMU%" SENDER_FMU_PATH
if errorlevel 1 goto :fail
call :pick_fmu CounterReceiver "%RECEIVER_FMU%" RECEIVER_FMU_PATH
if errorlevel 1 goto :fail

set "REGISTRY="
set "CONTROLLER="
set "IMPORTER="
if defined SILKIT_REGISTRY set "REGISTRY=%SILKIT_REGISTRY%"
if defined SILKIT_SYSTEM_CONTROLLER set "CONTROLLER=%SILKIT_SYSTEM_CONTROLLER%"
if defined FMU_IMPORTER set "IMPORTER=%FMU_IMPORTER%"
if not defined REGISTRY call :search_tool sil-kit-registry.exe REGISTRY
if not defined CONTROLLER call :search_tool sil-kit-system-controller.exe CONTROLLER
if not defined IMPORTER call :search_tool FmuImporter.exe IMPORTER
if not defined REGISTRY (
  echo Could not find sil-kit-registry.exe.
  echo Run scripts\fetch-deps.bat, or set SILKIT_HOME or SILKIT_REGISTRY.
  goto :fail
)
if not defined CONTROLLER (
  echo Could not find sil-kit-system-controller.exe.
  echo Run scripts\fetch-deps.bat, or set SILKIT_HOME or SILKIT_SYSTEM_CONTROLLER.
  goto :fail
)
if not defined IMPORTER (
  echo Could not find FmuImporter.exe.
  echo Run scripts\fetch-deps.bat, or set FMU_IMPORTER to the x64 FmuImporter.exe.
  goto :fail
)

if not exist "%LOG_DIR%" mkdir "%LOG_DIR%"
del /q "%LOG_DIR%\*.log" "%LOG_DIR%\Config.silkit.yaml" "%LOG_DIR%\start-*.cmd" 2>nul

netstat -an | findstr /C:":%REGISTRY_PORT% " | findstr "LISTENING" >nul
if not errorlevel 1 (
  echo Port %REGISTRY_PORT% is already in use. Set REGISTRY_PORT to a free port.
  goto :fail
)

call :write_silkit_config
if errorlevel 1 goto :fail

echo Registry:   %REGISTRY%
echo Controller: %CONTROLLER%
echo Importer:   %IMPORTER%
echo Sender FMU: %SENDER_FMU_PATH%
echo Receiver:   %RECEIVER_FMU_PATH%
echo Logs:       %LOG_DIR%

call :spawn_registry

set /a TRIES=0
:wait_port
netstat -an | findstr /C:":%REGISTRY_PORT% " | findstr "LISTENING" >nul
if not errorlevel 1 goto :port_ready
set /a TRIES+=1
if !TRIES! GEQ 50 (
  echo Registry did not open port %REGISTRY_PORT%. See %LOG_DIR%\registry.log
  goto :cleanup_fail
)
ping -n 2 127.0.0.1 >nul
goto :wait_port
:port_ready

set "REQUIRED="
if /I "%SENDER_SYNC%"=="synchronized" set "REQUIRED=!REQUIRED! CounterSender"
if /I "%RECEIVER_SYNC%"=="synchronized" set "REQUIRED=!REQUIRED! CounterReceiver"
if "%EXTRA_RECEIVER%"=="1" if /I "%EXTRA_RECEIVER_SYNC%"=="synchronized" set "REQUIRED=!REQUIRED! CounterReceiver2"
if defined REQUIRED (
  call :spawn_controller
) else (
  echo No synchronized participants; not starting sil-kit-system-controller.
)

call :spawn_importer CounterSender "%SENDER_FMU_PATH%" "%SENDER_CONFIG%" "%SENDER_SYNC%" "%LOG_DIR%\sender.log"
call :spawn_importer CounterReceiver "%RECEIVER_FMU_PATH%" "%RECEIVER_CONFIG%" "%RECEIVER_SYNC%" "%LOG_DIR%\receiver.log"
if "%EXTRA_RECEIVER%"=="1" (
  call :spawn_importer CounterReceiver2 "%RECEIVER_FMU_PATH%" "%EXTRA_RECEIVER_CONFIG%" "%EXTRA_RECEIVER_SYNC%" "%LOG_DIR%\receiver2.log"
)

set /a ELAPSED=0
:wait_importers
tasklist /FI "IMAGENAME eq FmuImporter.exe" 2>nul | find /I "FmuImporter.exe" >nul
if errorlevel 1 goto :importers_done
if !ELAPSED! GEQ !WAIT_SECONDS! (
  echo Timed out after %WAIT_SECONDS%s waiting for FmuImporter.exe.
  set "FAIL=1"
  goto :importers_done
)
set /a ELAPSED+=1
ping -n 2 127.0.0.1 >nul
goto :wait_importers
:importers_done

call :stop_tools

echo.
echo ----- [Sender] lines -----
findstr /R /C:"^\[Sender\]" "%LOG_DIR%\sender.log"
echo ----- [Receiver] lines -----
findstr /R /C:"^\[Receiver\]" "%LOG_DIR%\receiver.log"
if exist "%LOG_DIR%\receiver2.log" (
  echo ----- [Receiver] lines ^(second process^) -----
  findstr /R /C:"^\[Receiver\]" "%LOG_DIR%\receiver2.log"
)

findstr /R /C:"^\[Sender\]" "%LOG_DIR%\sender.log" >nul
if errorlevel 1 set "FAIL=1"
findstr /R /C:"^\[Receiver\]" "%LOG_DIR%\receiver.log" >nul
if errorlevel 1 set "FAIL=1"
if defined FAIL (
  echo The run did not produce both [Sender] and [Receiver] lines. See %LOG_DIR%.
  popd
  exit /b 1
)
popd
exit /b 0

:cleanup_fail
call :stop_tools
:fail
popd
exit /b 1

:stop_tools
taskkill /IM FmuImporter.exe /F >nul 2>&1
taskkill /IM sil-kit-system-controller.exe /F >nul 2>&1
taskkill /IM sil-kit-registry.exe /F >nul 2>&1
exit /b 0

:pick_fmu
set "%~3="
if not "%~2"=="" if exist "%~2" (
  set "%~3=%~2"
  exit /b 0
)
if exist "%ROOT%\build\%~1.fmu" (
  set "%~3=%ROOT%\build\%~1.fmu"
  exit /b 0
)
if exist "%ROOT%\build\Release\%~1.fmu" (
  set "%~3=%ROOT%\build\Release\%~1.fmu"
  exit /b 0
)
if exist "%ROOT%\prebuilt\%~1.fmu" (
  set "%~3=%ROOT%\prebuilt\%~1.fmu"
  exit /b 0
)
echo %~1.fmu was not found. Run scripts\build.bat or use prebuilt\.
exit /b 1

:search_tool
set "%~2="
if defined SILKIT_HOME (
  if exist "%SILKIT_HOME%\bin\%~1" set "%~2=%SILKIT_HOME%\bin\%~1"
  if not defined %~2 if exist "%SILKIT_HOME%\%~1" set "%~2=%SILKIT_HOME%\%~1"
)
if not defined %~2 (
  for /f "delims=" %%F in ('dir /s /b "%ROOT%\third_party\dist\%~1" 2^>nul') do (
    if not defined %~2 set "%~2=%%F"
  )
)
if not defined %~2 (
  for /f "delims=" %%F in ('where %~1 2^>nul') do (
    if not defined %~2 set "%~2=%%F"
  )
)
exit /b 0

:write_silkit_config
if "%REGISTRY_PORT%"=="8500" (
  copy /y "%ROOT%\config\Config.silkit.yaml" "%LOG_DIR%\Config.silkit.yaml" >nul
  exit /b 0
)
if exist "%LOG_DIR%\Config.silkit.yaml" del /q "%LOG_DIR%\Config.silkit.yaml"
for /f "usebackq delims=" %%L in ("%ROOT%\config\Config.silkit.yaml") do (
  set "LINE=%%L"
  set "LINE=!LINE:>=^>!"
  set "LINE=!LINE:silkit://localhost:8500=silkit://localhost:%REGISTRY_PORT%!"
  >> "%LOG_DIR%\Config.silkit.yaml" echo(!LINE!
)
exit /b 0

:spawn_registry
> "%LOG_DIR%\start-registry.cmd" echo @echo off
>> "%LOG_DIR%\start-registry.cmd" echo "%REGISTRY%" --listen-uri silkit://0.0.0.0:%REGISTRY_PORT% ^> "%LOG_DIR%\registry.log" 2^>^&1
start "registry" /b cmd /c "%LOG_DIR%\start-registry.cmd"
exit /b 0

:spawn_controller
> "%LOG_DIR%\start-controller.cmd" echo @echo off
>> "%LOG_DIR%\start-controller.cmd" echo "%CONTROLLER%" -u silkit://localhost:%REGISTRY_PORT% -l info %REQUIRED% ^> "%LOG_DIR%\system-controller.log" 2^>^&1
start "controller" /b cmd /c "%LOG_DIR%\start-controller.cmd"
exit /b 0

:spawn_importer
> "%LOG_DIR%\start-%~1.cmd" echo @echo off
>> "%LOG_DIR%\start-%~1.cmd" echo "%IMPORTER%" -f "%~2" -s "%LOG_DIR%\Config.silkit.yaml" -c "%~3" -p %~1 --time-sync-mode %~4 ^> "%~5" 2^>^&1
start "fmu-%~1" /b cmd /c "%LOG_DIR%\start-%~1.cmd"
exit /b 0
