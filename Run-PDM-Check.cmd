@echo off
rem PDM Client Readiness Checker launcher. Double-click this file.
rem No parenthesised blocks below: a ")" in the folder path would break them.
setlocal
if not exist "%~dp0src\Start-Checks.ps1" goto notextracted
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0src\Start-Checks.ps1"
echo.
echo The checker has finished. Press any key to close this window.
pause >nul
goto :eof

:notextracted
echo.
echo Extract the whole folder first.
echo.
echo This file was started without the rest of the checker, usually because
echo it was opened from inside the ZIP. In File Explorer, right-click
echo PDM-Checker.zip, choose "Extract All...", open the extracted
echo PDM-Checker folder, and double-click Run-PDM-Check.cmd there.
echo.
echo Press any key to close this window.
pause >nul
