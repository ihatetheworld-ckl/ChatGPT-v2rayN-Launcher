@echo off
setlocal
set "SCRIPT_DIR=%~dp0"

title Codex / ChatGPT - v2rayN proxy launcher
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%SCRIPT_DIR%Launcher.ps1" %*
set "EXIT_CODE=%ERRORLEVEL%"

if not "%EXIT_CODE%"=="0" (
  echo.
  echo Launch failed. See the message above.
  echo Diagnostic logs: "%SCRIPT_DIR%logs"
  pause
)

exit /b %EXIT_CODE%
