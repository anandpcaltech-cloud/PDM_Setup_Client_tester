@echo off
rem Admin tool: runs the automated tests. Double-click this file.
rem Runs tests\Run-Tests.ps1 with -ExecutionPolicy Bypass for this run only,
rem so the "not digitally signed" error does not appear. Changes no settings.
rem No parenthesised blocks below: a ")" in the folder path would break them.
setlocal
if not exist "%~dp0tests\Run-Tests.ps1" goto missing
echo Running the tests. This takes about 3 minutes.
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0tests\Run-Tests.ps1" %*
set RC=%ERRORLEVEL%
echo.
echo Finished. Press any key to close this window.
pause >nul
exit /b %RC%

:missing
echo tests\Run-Tests.ps1 was not found next to this file.
echo Run this from the project folder (a full copy of the repository).
pause >nul
exit /b 1
