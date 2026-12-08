@echo off
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0..\..\scripts\build-windows.ps1"
exit /b %errorlevel%
