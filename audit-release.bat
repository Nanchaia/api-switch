@echo off
setlocal
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0tools\Audit-Release.ps1" %*
set "RC=%ERRORLEVEL%"
if not "%RC%"=="0" if /i not "%~1"=="--no-pause" pause
exit /b %RC%