@echo off
setlocal
title CrabForge Updater
cd /d "%~dp0"

echo CrabForge Updater
echo -----------------

echo [1/3] Closing running CrabForge instances...
taskkill /IM crabforge_gui.exe /F >nul 2>&1
timeout /t 1 /nobreak >nul

echo [2/3] Pulling latest changes from Git...
git pull --ff-only
if errorlevel 1 (
    echo.
    echo [!] Git pull failed.
    pause
    exit /b 1
)

echo [3/3] Building with goose...
goose build crabforge_gui.goose -o crabforge_gui.exe && goose build crabforge.goose -o crabforge.exe
if errorlevel 1 (
    echo.
    echo [!] Build failed.
    pause
    exit /b 1
)

echo Done. Starting CrabForge...
start "" "%~dp0crabforge_gui.exe"
endlocal
