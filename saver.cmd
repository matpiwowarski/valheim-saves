@echo off
rem Windows shortcut: saver.cmd status ^| load ^| save ^| release
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\saver.ps1" %*
exit /b %ERRORLEVEL%
