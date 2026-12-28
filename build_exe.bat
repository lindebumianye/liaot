@echo off
setlocal
echo ========================================
echo   AI Chat Helper - Windows EXE packaging
echo ========================================

if "%FLUTTER_HOME%"=="" (set "FLUTTER=D:\flutter_sdk\bin\flutter.bat") else (set "FLUTTER=%FLUTTER_HOME%\bin\flutter.bat")
if not exist "%FLUTTER%" (
  echo [ERROR] Flutter SDK not found at %FLUTTER%
  echo         Set FLUTTER_HOME to your Flutter SDK root, or install it to D:\flutter_sdk
  pause
  exit /b 1
)

set "PROJ=%~dp0ai_chat_starter"
if "%AICS_BUILD_WORK%"=="" (set "WORK=D:\aics_build\ai_chat_starter") else (set "WORK=%AICS_BUILD_WORK%")
if not exist "%WORK%" mkdir "%WORK%"

echo [1/4] Sync source to ASCII build path (%WORK%) ...
robocopy "%PROJ%" "%WORK%" /MIR /XD build .dart_tool /NFL /NDL /NJH /NJS /NP >nul
if errorlevel 8 (
  echo [ERROR] Source sync failed (robocopy). Check path / permissions.
  pause
  exit /b 1
)

echo [2/4] flutter pub get ...
pushd "%WORK%"
call "%FLUTTER%" pub get
if errorlevel 1 goto :fail

echo [3/4] flutter build windows --release ...
call "%FLUTTER%" build windows --release
if errorlevel 1 goto :fail
popd

echo [4/4] Collect portable bundle and zip ...
set "REL=%WORK%\build\windows\x64\runner\Release"
set "DIST=%~dp0ai_chat_starter\desktop\dist\AIChat_Portable"
if exist "%DIST%" rmdir /s /q "%DIST%"
mkdir "%DIST%"
xcopy "%REL%\*" "%DIST%\" /E /I /Y >nul
copy /Y "%~dp0ai_chat_starter\desktop\Run.bat" "%DIST%\" >nul
copy /Y "%~dp0ai_chat_starter\desktop\README.md" "%DIST%\" >nul
powershell -NoProfile -Command "Compress-Archive -Path '%DIST%' -DestinationPath '%~dp0ai_chat_starter\desktop\AIChat_Portable.zip' -Force"
copy /Y "%~dp0ai_chat_starter\desktop\AIChat_Portable.zip" "%~dp0AIChat_Portable.zip" >nul

echo.
echo [OK] Done.
echo EXE: %WORK%\build\windows\x64\runner\Release\ai_chat_starter.exe
echo Portable: %DIST%
echo Zip: %~dp0ai_chat_starter\desktop\AIChat_Portable.zip
pause
exit /b 0

:fail
popd
echo [ERROR] Build failed.
pause
exit /b 1
