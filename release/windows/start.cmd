@echo off
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0..\..\scripts\run-release.ps1"
exit /b %errorlevel%
