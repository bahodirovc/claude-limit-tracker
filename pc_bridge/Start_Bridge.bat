@echo off
title Claude Bridge
cd /d "%~dp0"
powershell -ExecutionPolicy Bypass -File "%~dp0start_bridge.ps1"
pause
