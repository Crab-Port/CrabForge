@echo off
setlocal
title RageForge Updater
cd /d "%~dp0"

echo RageForge Updater
echo -----------------

echo [1/3] Closing running RageForge instances...
taskkill /IM RageForge.Gui.exe /F >nul 2>&1
timeout /t 1 /nobreak >nul

echo [2/3] Pulling latest changes from Git (legacy branch)...
rem The C# edition lives on the legacy branch; main is the Goose edition.
git pull --ff-only origin legacy
if errorlevel 1 (
    echo.
    echo [!] Git pull failed.
    pause
    exit /b 1
)

echo [3/3] Building Release...
dotnet build RageForge.slnx -c Release
if errorlevel 1 (
    echo.
    echo [!] Build failed.
    pause
    exit /b 1
)

echo Done. Starting RageForge...
start "" "%~dp0src\RageForge.Gui\bin\Release\net10.0\RageForge.Gui.exe"
endlocal
