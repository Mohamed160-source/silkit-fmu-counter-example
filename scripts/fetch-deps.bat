@echo off
setlocal
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0fetch-deps.ps1" %*
exit /b %ERRORLEVEL%
