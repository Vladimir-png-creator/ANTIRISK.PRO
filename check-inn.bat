@echo off
chcp 65001 >nul
cd /d "%~dp0"
set /p INN=Enter INN or company name: 
powershell -NoProfile -ExecutionPolicy Bypass -File "check.ps1" -Query "%INN%" -Pdf
pause
