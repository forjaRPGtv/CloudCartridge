@echo off
chcp 65001 >nul
title CloudCartridge - Monitor Silencioso no Logon
cls

echo =================================================================
echo     CloudCartridge - Monitor Silencioso para RetroArch Padrao
echo =================================================================
echo.
echo [1] Ativar monitor silencioso ao iniciar o Windows (Recomendado)
echo [2] Ver status atual do monitor
echo [3] Desativar e remover monitor silencioso
echo [0] Sair
echo.
set /p choice=Escolha uma opcao: 

if "%choice%"=="1" (
    powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Setup_Background_Watcher.ps1" -Apply
    pause
    exit /b %ERRORLEVEL%
)
if "%choice%"=="2" (
    powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Setup_Background_Watcher.ps1" -Status
    pause
    exit /b %ERRORLEVEL%
)
if "%choice%"=="3" (
    powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Setup_Background_Watcher.ps1" -Uninstall
    pause
    exit /b %ERRORLEVEL%
)
exit /b 0
