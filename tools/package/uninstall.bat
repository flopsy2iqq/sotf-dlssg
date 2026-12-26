@echo off
rem Removes sotf-dlssg from the game: runs ..\scripts\uninstall.ps1 of this package.
rem Arguments are passed on, for example: uninstall.bat -KeepData
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass -File "%~dp0..\scripts\uninstall.ps1" %*
exit /b %ERRORLEVEL%
