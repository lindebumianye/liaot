@echo off
chcp 65001 >nul
cd /d "%~dp0"
if not exist "ai_chat_starter.exe" (
  echo Cannot find ai_chat_starter.exe in this folder.
  pause
  exit /b 1
)
start "" "ai_chat_starter.exe"
