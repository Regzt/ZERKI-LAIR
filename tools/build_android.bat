@echo off
rem Быстрая сборка Android APK. Двойной клик или: tools\build_android.bat
cd /d "%~dp0.."
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0export_android.ps1" %*
if errorlevel 1 (
  echo.
  echo Сборка завершилась с ошибкой. Смотри сообщения выше.
)
pause
