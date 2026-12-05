@echo off
rem Double-click to open the 3alShebbak stats dashboard. Close this window to stop it.
cd /d "%~dp0.."
start "" /b cmd /c "timeout /t 2 /nobreak >nul & start http://127.0.0.1:4545"
node dashboard\server.mjs
