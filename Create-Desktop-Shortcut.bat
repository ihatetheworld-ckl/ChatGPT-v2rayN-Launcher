@echo off
setlocal
set "SCRIPT_DIR=%~dp0"

title Install Codex / ChatGPT v2rayN launcher
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%SCRIPT_DIR%Create-Desktop-Shortcut.ps1"
set "EXIT_CODE=%ERRORLEVEL%"

echo.
if "%EXIT_CODE%"=="0" (
  echo Done. The shortcut "ChatGPT (v2rayN)" is now on your desktop.
) else (
  echo Shortcut creation failed. See the message above.
)
pause
exit /b %EXIT_CODE%
