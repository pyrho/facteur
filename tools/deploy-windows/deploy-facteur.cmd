@echo off
rem Drag a Facteur release zip onto this file, or pass its path:
rem   deploy-facteur.cmd "C:\path\Facteur-0.29.33-abc1234.zip"
setlocal
if "%~1"=="" (
  echo Usage: drag the zip onto this file, or:
  echo   deploy-facteur.cmd "C:\path\Facteur-0.29.33-abc1234.zip"
  exit /b 2
)
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0deploy-facteur.ps1" -Zip "%~1"
exit /b %ERRORLEVEL%
