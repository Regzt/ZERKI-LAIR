@echo off
chcp 65001 >nul
setlocal

net session >nul 2>&1
if not "%errorlevel%"=="0" (
    echo.
    echo Запусти этот файл от имени администратора:
    echo правая кнопка мыши - "Запуск от имени администратора".
    echo.
    pause
    exit /b 1
)

set "GAME_EXE=%~dp0zerki town32.exe"

echo Разрешаю игре входящие подключения в брандмауэре Windows...
netsh advfirewall firewall delete rule name="ZERKI TOWN LAN UDP" >nul 2>&1
netsh advfirewall firewall delete rule name="ZERKI TOWN LAN APP" >nul 2>&1
netsh advfirewall firewall add rule name="ZERKI TOWN LAN UDP" dir=in action=allow protocol=UDP localport=8910,8912 profile=any
netsh advfirewall firewall add rule name="ZERKI TOWN LAN APP" dir=in action=allow program="%GAME_EXE%" profile=any enable=yes

echo.
echo Готово. Теперь можно играть по кабелю без Radmin VPN.
echo Если игра запускается из Godot, правило для портов 8910/8912 уже добавлено.
echo.
pause
