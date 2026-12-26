@echo off
rem Collects the sotf-dlssg logs into one zip on the desktop: runs
rem ..\scripts\collect-logs.ps1 of this package.
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass -File "%~dp0..\scripts\collect-logs.ps1" %*
exit /b %ERRORLEVEL%
