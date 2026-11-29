@echo off
rem start.bat - launcher for ANTIRISK PRO (ASCII-only file to avoid codepage issues)
setlocal

cd /d "%~dp0"

if not exist "server.ps1" goto missing
if not exist "web\start.html" goto missing

rem Start the local server in the background.
rem "-NoProfile" avoids profile interference; server binds http://127.0.0.1:8690
start "" powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0server.ps1"

rem Wait briefly so the server can bind the port, then open the start page.
timeout /t 2 /nobreak >nul
start "" "http://127.0.0.1:8690/"

rem Print status through powershell so Cyrillic renders correctly on any codepage.
powershell.exe -NoProfile -Command "Write-Host ''; Write-Host 'ANTIRISK PRO - server is running.' -ForegroundColor Green; Write-Host 'The start page is opening in your browser.'; Write-Host 'Close this window to stop the server.' -ForegroundColor Yellow; Write-Host ''"

rem Keep the console open until the user closes it.
pause >nul
exit /b 0

:missing
echo Error: server.ps1 or web\start.html not found.
echo Make sure the archive is unpacked and run start.bat from the ANTIRISK_PRO folder.
pause
exit /b 1

endlocal