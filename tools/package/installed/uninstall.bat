@echo off
rem Removes sotf-dlssg from the game folder this file is in: runs
rem scripts\uninstall.ps1 next to it, which works on this game folder only.
rem Arguments are passed on, for example: uninstall.bat -KeepData
rem At its end that script also deletes this file and the scripts folder. cmd.exe
rem reads a batch file one line at a time, so everything after the PowerShell run
rem is on its line: the folder change first (so that sotf-dlssg can be deleted),
rem and on exit code 0 "(goto)", which ends this batch file without reading it
rem again, so there is no "The batch file cannot be found".
cd /d "%~dp0.." & "%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\uninstall.ps1" -InstalledCopy %* & if not errorlevel 1 ((goto) 2>nul & (call ))
exit /b %ERRORLEVEL%
