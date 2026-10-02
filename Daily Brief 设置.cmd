@echo off
rem Daily Brief settings (Issue #18): double-click to open the settings window.
rem Starts a local-only helper (127.0.0.1) that exits when the window is closed.
where pwsh >nul 2>nul
if errorlevel 1 (
  echo Daily Brief settings needs PowerShell 7 ^(pwsh^): https://aka.ms/powershell
  pause
  exit /b 1
)
start "" pwsh -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "%~dp0scripts\settings\settings-server.ps1"
