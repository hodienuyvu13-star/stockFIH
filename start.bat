@echo off
cd /d "%~dp0"

where pwsh >nul 2>nul
if not errorlevel 1 (
  pwsh -NoProfile -ExecutionPolicy Bypass -File "%~dp0server.ps1"
) else (
  powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0server.ps1"
)

if errorlevel 1 (
  where node >nul 2>nul
  if not errorlevel 1 (
    echo.
    echo The PowerShell version failed, trying the Node.js version...
    start "" http://localhost:8787
    node server.js
  )
)

pause
