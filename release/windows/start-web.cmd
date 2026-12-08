@echo off
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0..\..\scripts\run-release.ps1" -Web
exit /b %errorlevel%
