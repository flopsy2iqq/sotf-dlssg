@echo off
rem Installs sotf-dlssg into Sons Of The Forest: runs scripts\install.ps1 of the
rem folder this file is in. Arguments are passed on, for example:
rem install.bat -GameDir "D:\Games\Sons Of The Forest"
if not exist "%~dp0scripts\install.ps1" (
  echo The folder "scripts" is not next to install.bat. Unpack the whole zip first
  echo ^(right-click it, Extract All^), then run install.bat from the unpacked folder.
  pause
  exit /b 1
)
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\install.ps1" %*
exit /b %ERRORLEVEL%
