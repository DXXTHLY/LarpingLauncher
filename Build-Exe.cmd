@echo off
title Building LarpingLauncher.exe
cd /d "%~dp0"
echo.
echo  Building LarpingLauncher.exe - this takes about a minute.
echo  If it asks to install anything, that is normal (free tool called ps2exe).
echo.
powershell -NoProfile -ExecutionPolicy Bypass -Command "Get-ChildItem -Path . | Unblock-File; if (-not (Get-Module -ListAvailable -Name ps2exe)) { Install-Module ps2exe -Scope CurrentUser -Force }; Invoke-ps2exe -inputFile .\LarpingLauncher.ps1 -outputFile .\LarpingLauncher.exe -noConsole -STA -x64 -iconFile .\LarpingLauncher.ico -title 'LarpingLauncher' -product 'LarpingLauncher' -version '1.0.0.0'"
echo.
if exist LarpingLauncher.exe (
  echo  DONE! LarpingLauncher.exe is now in this folder.
  echo  Move it into your Larp folder and double-click it.
) else (
  echo  Something went wrong - take a screenshot of the messages above and open an issue on the GitHub page.
)
echo.
pause
