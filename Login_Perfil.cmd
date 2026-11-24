@echo off
chcp 65001 >nul
title CloudCartridge - Login e Perfis de Saves (BETA)
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0CloudCartridge.Login.ps1"
