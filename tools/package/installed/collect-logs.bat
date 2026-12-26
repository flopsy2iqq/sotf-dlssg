@echo off
rem Collects the sotf-dlssg logs of the game folder this file is in into one zip on
rem the desktop: runs scripts\collect-logs.ps1 next to it, which only reads files
rem and writes that zip. Arguments are passed on.
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\collect-logs.ps1" -GameDir "%~dp0.." %*
exit /b %ERRORLEVEL%
