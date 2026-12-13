@echo off
rem One-click deploy: double-click this, or run "deploy" from the mod folder.
cd /d "%~dp0"
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0deploy.ps1" %*
if "%~1"=="" pause
