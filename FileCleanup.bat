@echo off
setlocal DisableDelayedExpansion
REM FileCleanup.bat - launcher for FileCleanup.ps1 (Windows PowerShell 5.1+)
REM Pass named KEY=VALUE arguments. Quote each entire argument containing spaces.
REM Example:
REM FileCleanup.bat "TARGET_DIRECTORY=C:\Temp" "FILE_PATTERNS=*.log;*.tmp" AGE=3 AGE_UNIT=MONTHS DRY_RUN=Y LOG_MODE=DETAILED "LOG_DIRECTORY=C:\Temp\Logs"
if not exist "%~dp0FileCleanup.ps1" (
  echo ERROR: FileCleanup.ps1 must be in the same directory as this batch file.
  exit /b 2
)
powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "%~dp0FileCleanup.ps1" %*
exit /b %ERRORLEVEL%
