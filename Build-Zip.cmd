@echo off
rem Admin tool: builds dist\PDM-Checker.zip. Double-click this file.
rem Runs build\Build-Zip.ps1 with -ExecutionPolicy Bypass for this run only,
rem so the "not digitally signed" error does not appear. Changes no settings.
rem No parenthesised blocks below: a ")" in the folder path would break them.
setlocal
if not exist "%~dp0build\Build-Zip.ps1" goto missing
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0build\Build-Zip.ps1" %*
set RC=%ERRORLEVEL%
echo.
echo Finished. Press any key to close this window.
pause >nul
exit /b %RC%

:missing
echo build\Build-Zip.ps1 was not found next to this file.
echo Run this from the project folder (a full copy of the repository).
pause >nul
exit /b 1
